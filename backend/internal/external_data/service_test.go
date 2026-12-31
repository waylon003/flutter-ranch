package external_data

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	p "moxton-ranch/backend/internal/platform"
)

func TestWeatherParsingAndRainWarnings(t *testing.T) {
	current := parseCurrent(map[string]any{"temperature": map[string]any{"degrees": 22.5}, "feelsLikeTemperature": map[string]any{"degrees": 24.0}, "relativeHumidity": 61.0, "wind": map[string]any{"speed": map[string]any{"value": 14.0}}, "weatherCondition": map[string]any{"type": "RAINY", "description": map[string]any{"text": "Light rain"}}})
	if *current.TemperatureC != 22.5 || current.ConditionCode != "RAINY" || current.Description != "Light rain" {
		t.Fatalf("unexpected current weather: %#v", current)
	}
	var payload map[string]any
	if err := json.Unmarshal([]byte(`{"forecastDays":[
		{"daytimeForecast":{"precipitation":{"probability":{"percent":30},"qpf":{"quantity":1}}},
		 "nighttimeForecast":{"precipitation":{"probability":{"percent":60},"qpf":{"quantity":2}}}},
		{"daytimeForecast":{"precipitation":{"probability":{"percent":20},"qpf":{"quantity":2.5}}},
		 "nighttimeForecast":{"precipitation":{"probability":{"percent":10},"qpf":{"quantity":2.5}}}},
		{"fullDayForecast":{"precipitation":{"probability":{"percent":55},"qpf":{"quantity":6}}}},
		{"daytimeForecast":{"precipitation":{"probability":{"percent":0}}},
		 "fullDayForecast":{"precipitation":{"probability":{"percent":90},"qpf":{"quantity":1}}}},
		{"nighttimeForecast":{"precipitation":{"qpf":{"quantity":0}}},
		 "fullDayForecast":{"precipitation":{"probability":{"percent":12},"qpf":{"quantity":8}}}},
		{"precipitation":{"probability":{"percent":100},"qpf":{"quantity":99}}},{},{}
	]}`), &payload); err != nil {
		t.Fatal(err)
	}
	days := parseForecast(payload)
	if len(days) != 7 {
		t.Fatalf("got %d days", len(days))
	}
	for i, want := range []struct {
		prob, mm float64
		warning  bool
	}{
		{60, 3, true}, {20, 5, true}, {55, 6, true}, {0, 1, false}, {12, 0, false},
	} {
		got := days[i]
		if got.PrecipitationProbability == nil || *got.PrecipitationProbability != want.prob ||
			got.RainMM == nil || *got.RainMM != want.mm || got.RainWarning != want.warning {
			t.Errorf("day %d: %+v, want %+v", i, got, want)
		}
	}
	if d := days[5]; d.RainMM != nil || d.PrecipitationProbability != nil || d.RainWarning {
		t.Fatal(d)
	}
}

func TestWeatherFetchUsesMockAndDegradesOnFailure(t *testing.T) {
	requests := 0
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests++
		if !strings.Contains(r.URL.RawQuery, "unitsSystem=METRIC") {
			t.Errorf("missing metric query: %s", r.URL.RawQuery)
		}
		if strings.Contains(r.URL.Path, "forecast") && (r.URL.Query().Get("days") != "7" || r.URL.Query().Get("pageSize") != "7") {
			t.Errorf("forecast pagination not set to seven days")
		}
		if strings.Contains(r.URL.Path, "currentConditions") {
			_, _ = w.Write([]byte(`{"temperature":{"degrees":18}}`))
			return
		}
		_, _ = w.Write([]byte(`{"forecastDays":[]}`))
	}))
	defer upstream.Close()
	s := New(nil, "test-key", upstream.URL, "")
	v, err := s.fetchWeather(context.Background(), -30, 151)
	if err != nil || v.Current.TemperatureC == nil || *v.Current.TemperatureC != 18 || requests != 2 {
		t.Fatalf("fetch result=%#v requests=%d err=%v", v, requests, err)
	}
	failed := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(500) }))
	defer failed.Close()
	s.WeatherBaseURL = failed.URL
	if _, err = s.fetchWeather(context.Background(), -30, 151); err == nil {
		t.Fatal("expected upstream failure")
	}
	delayed := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-time.After(50 * time.Millisecond)
		_, _ = w.Write([]byte(`{"forecastDays":[]}`))
	}))
	defer delayed.Close()
	s.WeatherBaseURL = delayed.URL
	s.Client = &http.Client{Timeout: 5 * time.Millisecond}
	if _, err = s.fetchWeather(context.Background(), -30, 151); err == nil {
		t.Fatal("expected upstream timeout")
	}
}

func TestMarketCacheTTLAndSpeciesFilter(t *testing.T) {
	gin.SetMode(gin.TestMode)
	var calls atomic.Int32
	allReportsStarted := make(chan struct{})
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		n := calls.Add(1)
		if r.URL.Path == "/indicator" {
			_, _ = w.Write([]byte(`{"data":[{"indicator_id":7,"indicator_desc":"National Trade Lamb Indicator"},{"indicator_id":8,"indicator_desc":"National Heavy Lamb Indicator"},{"indicator_id":11,"indicator_desc":"National Mutton Indicator"},{"indicator_id":0,"indicator_desc":"Eastern Young Cattle Indicator"}]}`))
			return
		}
		if r.URL.Path != "/report/5" {
			t.Errorf("unexpected MLA path %q", r.URL.Path)
		}
		if r.URL.Query().Get("fromDate") != "2025-12-01" || r.URL.Query().Get("toDate") != "2025-12-31" {
			t.Errorf("unexpected report date range %q to %q", r.URL.Query().Get("fromDate"), r.URL.Query().Get("toDate"))
		}
		// 目录请求之后，四个报表必须全部到达才能开始响应。
		if n == 5 {
			close(allReportsStarted)
		}
		select {
		case <-allReportsStarted:
		case <-time.After(2 * time.Second):
			t.Error("expected four concurrent MLA reports")
			http.Error(w, "timeout", http.StatusGatewayTimeout)
			return
		}
		value := 680.0
		if r.URL.Query().Get("indicatorID") == "7" {
			value = 820
		}
		_, _ = w.Write([]byte(`{"data":[{"calendar_date":"2025-12-22","indicator_value":` + fmt.Sprint(value-4) + `},{"calendar_date":"2025-12-25","indicator_value":null},{"calendar_date":"2025-12-20","indicator_value":` + fmt.Sprint(value-8) + `}]}`))
	}))
	defer upstream.Close()
	now := time.Date(2026, 1, 2, 1, 0, 0, 0, time.FixedZone("AEDT", 11*60*60))
	s := New(nil, "", "", upstream.URL)
	if s.Client.Timeout != 12*time.Second {
		t.Errorf("unexpected default HTTP timeout %v", s.Client.Timeout)
	}
	s.Now = func() time.Time { return now }
	call := func(species string) MarketResponse {
		recorder := httptest.NewRecorder()
		c, _ := gin.CreateTestContext(recorder)
		c.Request = httptest.NewRequest(http.MethodGet, "/api/v1/market/livestock-indicators?species="+species, nil)
		result, err := s.marketHandler(&p.Request{C: c})
		if err != nil {
			t.Fatal(err)
		}
		var value MarketResponse
		encoded, err := json.Marshal(result)
		if err != nil {
			t.Fatal(err)
		}
		if err := json.Unmarshal(encoded, &value); err != nil {
			t.Fatal(err)
		}
		if recorder.Code != http.StatusOK {
			t.Fatalf("market status %d", recorder.Code)
		}
		return value
	}
	first := call("SHEEP")
	if !first.Available || len(first.Indicators) != 3 || first.Indicators[0].Code != "TRADE_LAMB" || first.Indicators[0].Date != "2025-12-22" || first.Indicators[0].PriceCentsPerKgCWT == nil || *first.Indicators[0].PriceCentsPerKgCWT != 816 || first.Indicators[0].ChangeCentsPerKgCWT == nil || *first.Indicators[0].ChangeCentsPerKgCWT != 4 {
		t.Fatalf("species filter or daily change: %#v", first)
	}
	second := call("CATTLE")
	if !second.Available || len(second.Indicators) != 1 || second.Indicators[0].Code != "EYCI" {
		t.Fatalf("cached cattle response: %#v", second)
	}
	if now.Sub(s.market.fetched) >= marketTTL {
		t.Fatal("cache unexpectedly expired")
	}
	all := call("ALL")
	if len(all.Indicators) != 4 {
		t.Fatalf("unexpected indicators: %#v", all.Indicators)
	}
	for i, code := range []string{"TRADE_LAMB", "HEAVY_LAMB", "MUTTON", "EYCI"} {
		if all.Indicators[i].Code != code {
			t.Fatalf("indicator %d: got %q, want %q", i, all.Indicators[i].Code, code)
		}
	}
	if got := calls.Load(); got != 5 {
		t.Fatalf("upstream called %d times", got)
	}
}

type fakeRow struct{ noLocation bool }

func (r fakeRow) Scan(dest ...any) error {
	if r.noLocation {
		return nil
	}
	lat, lon := float64(-30), float64(151)
	*(dest[0].(**float64)) = &lat
	*(dest[1].(**float64)) = &lon
	return nil
}

type fakeDB struct{ noLocation bool }

func (fakeDB) Exec(context.Context, string, ...any) (pgconn.CommandTag, error) {
	return pgconn.CommandTag{}, nil
}
func (fakeDB) Query(context.Context, string, ...any) (pgx.Rows, error) { return nil, nil }
func (db fakeDB) QueryRow(context.Context, string, ...any) pgx.Row {
	return fakeRow{noLocation: db.noLocation}
}

var _ p.DB = fakeDB{}

func TestWeatherUnavailableReasonsAndRanchCache(t *testing.T) {
	gin.SetMode(gin.TestMode)
	noLocation := New(nil, "key", "", "")
	c, _ := gin.CreateTestContext(httptest.NewRecorder())
	c.Request = httptest.NewRequest(http.MethodGet, "/api/v1/ranches/ranch/weather", nil)
	value, err := noLocation.weatherHandler(&p.Request{C: c, DB: fakeDB{noLocation: true}, RanchID: "ranch"})
	if err != nil || value.(WeatherResponse).Reason != "NO_LOCATION" {
		t.Fatalf("no location response=%#v err=%v", value, err)
	}
	noKey := New(nil, "", "", "")
	value, err = noKey.weatherHandler(&p.Request{C: c, DB: fakeDB{}, RanchID: "ranch"})
	if err != nil || value.(WeatherResponse).Reason != "NOT_CONFIGURED" {
		t.Fatalf("no key response=%#v err=%v", value, err)
	}
	calls := 0
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls++
		if strings.Contains(r.URL.Path, "currentConditions") {
			_, _ = w.Write([]byte(`{"temperature":{"degrees":10}}`))
			return
		}
		_, _ = w.Write([]byte(`{"forecastDays":[]}`))
	}))
	defer upstream.Close()
	s := New(nil, "key", upstream.URL, "")
	for range 2 {
		_, err = s.weatherHandler(&p.Request{C: c, DB: fakeDB{}, RanchID: "cached-ranch"})
		if err != nil {
			t.Fatal(err)
		}
	}
	if calls != 2 {
		t.Fatalf("weather cache missed: got %d upstream requests, want 2", calls)
	}
	failed := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusInternalServerError) }))
	defer failed.Close()
	s.WeatherBaseURL = failed.URL
	value, err = s.weatherHandler(&p.Request{C: c, DB: fakeDB{}, RanchID: "new-ranch"})
	if err != nil || value.(WeatherResponse).Reason != "UPSTREAM_UNAVAILABLE" {
		t.Fatalf("upstream failure response=%#v err=%v", value, err)
	}
	old := time.Now().Add(-weatherTTL - time.Minute)
	s.weather["stale-ranch"] = weatherEntry{value: WeatherResponse{Available: true, Current: &CurrentWeather{Description: "cached"}}, fetched: old}
	value, err = s.weatherHandler(&p.Request{C: c, DB: fakeDB{}, RanchID: "stale-ranch"})
	if err != nil || !value.(WeatherResponse).Available || value.(WeatherResponse).Current.Description != "cached" {
		t.Fatalf("stale fallback response=%#v err=%v", value, err)
	}
}

package external_data

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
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
	days := parseForecast(map[string]any{"forecastDays": []any{
		map[string]any{"interval": map[string]any{"startTime": "2026-01-01"}, "precipitation": map[string]any{"probability": map[string]any{"percent": 60.0}, "qpf": map[string]any{"quantity": 1.0}}},
		map[string]any{"interval": map[string]any{"startTime": "2026-01-02"}, "precipitation": map[string]any{"probability": map[string]any{"percent": 20.0}, "qpf": map[string]any{"quantity": 5.0}}},
	}})
	if len(days) != 2 || !days[0].RainWarning || !days[1].RainWarning {
		t.Fatalf("rain warning thresholds not applied: %#v", days)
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
	calls := 0
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls++
		if r.URL.Path == "/indicator" {
			_, _ = w.Write([]byte(`{"data":[{"indicator_id":7,"indicator_desc":"National Trade Lamb Indicator"},{"indicator_id":8,"indicator_desc":"National Heavy Lamb Indicator"},{"indicator_id":11,"indicator_desc":"National Mutton Indicator"},{"indicator_id":0,"indicator_desc":"Eastern Young Cattle Indicator"}]}`))
			return
		}
		if r.URL.Query().Get("fromDate") != "2025-12-02" || r.URL.Query().Get("toDate") != "2026-01-01" {
			t.Errorf("unexpected report date range %q to %q", r.URL.Query().Get("fromDate"), r.URL.Query().Get("toDate"))
		}
		value := 680.0
		if r.URL.Query().Get("indicatorID") == "7" {
			value = 820
		}
		_, _ = w.Write([]byte(`{"data":[{"calendar_date":"2026-01-22","indicator_value":` + fmt.Sprint(value-4) + `},{"calendar_date":"2026-01-25","indicator_value":null},{"calendar_date":"2026-01-20","indicator_value":` + fmt.Sprint(value-8) + `}]}`))
	}))
	defer upstream.Close()
	now := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	s := New(nil, "", "", upstream.URL)
	s.Now = func() time.Time { return now }
	call := func(species string) MarketResponse {
		recorder := httptest.NewRecorder()
		c, _ := gin.CreateTestContext(recorder)
		c.Request = httptest.NewRequest(http.MethodGet, "/api/v2/market/livestock-indicators?species="+species, nil)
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
	if !first.Available || len(first.Indicators) != 3 || first.Indicators[0].Code != "TRADE_LAMB" || first.Indicators[0].Date != "2026-01-22" || first.Indicators[0].PriceCentsPerKgCWT == nil || *first.Indicators[0].PriceCentsPerKgCWT != 816 || first.Indicators[0].ChangeCentsPerKgCWT == nil || *first.Indicators[0].ChangeCentsPerKgCWT != 4 {
		t.Fatalf("species filter or daily change: %#v", first)
	}
	second := call("CATTLE")
	if !second.Available || len(second.Indicators) != 1 || second.Indicators[0].Code != "EYCI" {
		t.Fatalf("cached cattle response: %#v", second)
	}
	if now.Sub(s.market.fetched) >= marketTTL {
		t.Fatal("cache unexpectedly expired")
	}
	if calls != 5 {
		t.Fatalf("upstream called %d times", calls)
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
	c.Request = httptest.NewRequest(http.MethodGet, "/api/v2/ranches/ranch/weather", nil)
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

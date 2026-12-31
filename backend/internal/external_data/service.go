package external_data

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

const weatherTTL = 30 * time.Minute
const marketTTL = 6 * time.Hour
const defaultHTTPTimeout = 12 * time.Second

type Service struct {
	App                *p.App
	WeatherKey         string
	WeatherBaseURL     string
	MLABaseURL         string
	Client             *http.Client
	Now                func() time.Time
	mu                 sync.Mutex
	weather            map[string]weatherEntry
	market             *marketEntry
	lastWeatherRefresh map[string]time.Time
	lastMarketRefresh  time.Time
}

type weatherEntry struct {
	value   WeatherResponse
	fetched time.Time
}
type marketEntry struct {
	value   MarketResponse
	fetched time.Time
}

type WeatherResponse struct {
	Available bool            `json:"available"`
	Reason    string          `json:"reason,omitempty"`
	Current   *CurrentWeather `json:"current,omitempty"`
	Forecast  []ForecastDay   `json:"forecast,omitempty"`
	FetchedAt *time.Time      `json:"fetched_at,omitempty"`
}
type CurrentWeather struct {
	TemperatureC    *float64 `json:"temperature_c"`
	FeelsLikeC      *float64 `json:"feels_like_c"`
	HumidityPercent *float64 `json:"humidity_percent"`
	WindSpeedKPH    *float64 `json:"wind_speed_kph"`
	ConditionCode   string   `json:"condition_code"`
	Description     string   `json:"description"`
}
type ForecastDay struct {
	Date                     string   `json:"date"`
	HighC                    *float64 `json:"high_c"`
	LowC                     *float64 `json:"low_c"`
	PrecipitationProbability *float64 `json:"precipitation_probability"`
	RainMM                   *float64 `json:"rain_mm"`
	RainWarning              bool     `json:"rain_warning"`
}
type MarketResponse struct {
	Available  bool        `json:"available"`
	Indicators []Indicator `json:"indicators"`
	Source     string      `json:"source"`
	FetchedAt  *time.Time  `json:"fetched_at"`
}
type Indicator struct {
	Code                string   `json:"code"`
	Name                string   `json:"name"`
	Species             string   `json:"species"`
	PriceCentsPerKgCWT  *float64 `json:"price_c_kg_cwt"`
	ChangeCentsPerKgCWT *float64 `json:"change_c_kg_cwt"`
	Date                string   `json:"date,omitempty"`
}

func New(app *p.App, weatherKey, weatherBase, mlaBase string) *Service {
	return &Service{App: app, WeatherKey: weatherKey, WeatherBaseURL: strings.TrimRight(weatherBase, "/"), MLABaseURL: strings.TrimRight(mlaBase, "/"), Client: &http.Client{Timeout: defaultHTTPTimeout}, Now: time.Now, weather: map[string]weatherEntry{}, lastWeatherRefresh: map[string]time.Time{}}
}

func (s *Service) Register(g *gin.RouterGroup) {
	g.GET("/ranches/:ranchId/weather", s.App.HandlePerm("", 200, p.PermReq{Module: "asset", MinLevel: "read"}, s.weatherHandler))
	g.GET("/market/livestock-indicators", s.App.Handle("", 200, nil, s.marketHandler))
}

func (s *Service) weatherHandler(r *p.Request) (any, error) {
	if r.C.Query("refresh") != "" && r.C.Query("refresh") != "true" && r.C.Query("refresh") != "false" {
		return nil, p.Validation()
	}
	var lat, lon *float64
	if err := r.DB.QueryRow(r.Context(), "SELECT latitude, longitude FROM ranches WHERE id=$1", r.RanchID).Scan(&lat, &lon); err != nil {
		return nil, err
	}
	if lat == nil || lon == nil {
		return WeatherResponse{Available: false, Reason: "NO_LOCATION"}, nil
	}
	if strings.TrimSpace(s.WeatherKey) == "" {
		return WeatherResponse{Available: false, Reason: "NOT_CONFIGURED"}, nil
	}
	now := s.Now()
	s.mu.Lock()
	entry, found := s.weather[r.RanchID]
	refresh := r.C.Query("refresh") == "true"
	if found && now.Sub(entry.fetched) < weatherTTL && !refresh {
		s.mu.Unlock()
		return entry.value, nil
	}
	if refresh && now.Sub(s.lastWeatherRefresh[r.RanchID]) < time.Minute {
		s.mu.Unlock()
		if found {
			return entry.value, nil
		}
		return WeatherResponse{Available: false, Reason: "RATE_LIMITED"}, nil
	}
	if refresh {
		s.lastWeatherRefresh[r.RanchID] = now
	}
	s.mu.Unlock()
	value, err := s.fetchWeather(r.Context(), *lat, *lon)
	if err != nil {
		if found {
			return entry.value, nil
		}
		return WeatherResponse{Available: false, Reason: "UPSTREAM_UNAVAILABLE"}, nil
	}
	value.Available = true
	fetched := s.Now()
	value.FetchedAt = &fetched
	s.mu.Lock()
	s.weather[r.RanchID] = weatherEntry{value: value, fetched: fetched}
	s.mu.Unlock()
	return value, nil
}

func (s *Service) weatherURL(path string, lat, lon float64) string {
	base := s.WeatherBaseURL
	if base == "" {
		base = "https://weather.googleapis.com/v1"
	}
	u, _ := url.Parse(base + path)
	q := u.Query()
	q.Set("key", s.WeatherKey)
	q.Set("location.latitude", strconv.FormatFloat(lat, 'f', -1, 64))
	q.Set("location.longitude", strconv.FormatFloat(lon, 'f', -1, 64))
	q.Set("unitsSystem", "METRIC")
	if strings.Contains(path, "forecast") {
		q.Set("days", "7")
		q.Set("pageSize", "7")
	}
	u.RawQuery = q.Encode()
	return u.String()
}
func (s *Service) fetchWeather(ctx context.Context, lat, lon float64) (WeatherResponse, error) {
	var current map[string]any
	if err := s.getJSON(ctx, s.weatherURL("/currentConditions:lookup", lat, lon), &current); err != nil {
		return WeatherResponse{}, err
	}
	var forecast map[string]any
	if err := s.getJSON(ctx, s.weatherURL("/forecast/days:lookup", lat, lon), &forecast); err != nil {
		return WeatherResponse{}, err
	}
	out := WeatherResponse{Current: parseCurrent(current), Forecast: parseForecast(forecast)}
	return out, nil
}
func parseCurrent(m map[string]any) *CurrentWeather {
	condition, _ := m["weatherCondition"].(map[string]any)
	desc := ""
	if d, ok := condition["description"].(map[string]any); ok {
		desc, _ = d["text"].(string)
	}
	code, _ := condition["type"].(string)
	return &CurrentWeather{TemperatureC: nestedNum(m, "temperature", "degrees"), FeelsLikeC: nestedNum(m, "feelsLikeTemperature", "degrees"), HumidityPercent: numPtr(m["relativeHumidity"]), WindSpeedKPH: nestedNum(m, "wind", "speed", "value"), ConditionCode: code, Description: desc}
}
func parseForecast(m map[string]any) []ForecastDay {
	items, _ := m["forecastDays"].([]any)
	out := make([]ForecastDay, 0, len(items))
	if len(items) > 7 {
		items = items[:7]
	}
	for _, item := range items {
		d, ok := item.(map[string]any)
		if !ok {
			continue
		}
		date, _ := d["interval"].(map[string]any)
		day := ForecastDay{Date: stringAt(date, "startTime"), HighC: nestedNum(d, "maxTemperature", "degrees"), LowC: nestedNum(d, "minTemperature", "degrees")}
		for _, period := range []string{"daytimeForecast", "nighttimeForecast"} {
			if prob := nestedNum(d, period, "precipitation", "probability", "percent"); prob != nil && (day.PrecipitationProbability == nil || *prob > *day.PrecipitationProbability) {
				day.PrecipitationProbability = prob
			}
			if mm := nestedNum(d, period, "precipitation", "qpf", "quantity"); mm != nil {
				if day.RainMM == nil {
					day.RainMM = mm
				} else {
					*day.RainMM += *mm
				}
			}
		}
		if day.PrecipitationProbability == nil {
			day.PrecipitationProbability = nestedNum(d, "fullDayForecast", "precipitation", "probability", "percent")
		}
		if day.RainMM == nil {
			day.RainMM = nestedNum(d, "fullDayForecast", "precipitation", "qpf", "quantity")
		}
		day.RainWarning = (day.PrecipitationProbability != nil && *day.PrecipitationProbability >= 60) || (day.RainMM != nil && *day.RainMM >= 5)
		out = append(out, day)
	}
	return out
}
func stringAt(m map[string]any, k string) string { v, _ := m[k].(string); return v }
func nestedNum(m map[string]any, keys ...string) *float64 {
	var v any = m
	for _, k := range keys {
		x, ok := v.(map[string]any)
		if !ok {
			return nil
		}
		v = x[k]
	}
	return numPtr(v)
}
func numPtr(v any) *float64 {
	switch n := v.(type) {
	case float64:
		return &n
	case json.Number:
		x, e := n.Float64()
		if e == nil {
			return &x
		}
	case int:
		x := float64(n)
		return &x
	}
	return nil
}

func (s *Service) marketHandler(r *p.Request) (any, error) {
	species := strings.ToUpper(r.C.Query("species"))
	if species == "" {
		species = "ALL"
	}
	if species != "ALL" && species != "SHEEP" && species != "CATTLE" {
		return nil, p.Validation()
	}
	now := s.Now()
	s.mu.Lock()
	entry := s.market
	if entry != nil && now.Sub(entry.fetched) < marketTTL {
		value := filterMarket(entry.value, species)
		s.mu.Unlock()
		return value, nil
	}
	if !s.lastMarketRefresh.IsZero() && now.Sub(s.lastMarketRefresh) < time.Minute {
		if entry != nil {
			value := filterMarket(entry.value, species)
			s.mu.Unlock()
			return value, nil
		}
		s.mu.Unlock()
		return MarketResponse{Available: false, Indicators: []Indicator{}, Source: "Meat & Livestock Australia (MLA)"}, nil
	}
	s.lastMarketRefresh = now
	s.mu.Unlock()
	value, err := s.fetchMarket(r.Context())
	if err != nil {
		if entry != nil {
			return filterMarket(entry.value, species), nil
		}
		return MarketResponse{Available: false, Indicators: []Indicator{}, Source: "Meat & Livestock Australia (MLA)"}, nil
	}
	fetched := s.Now()
	value.Available = true
	value.Source = "Meat & Livestock Australia (MLA)"
	value.FetchedAt = &fetched
	s.mu.Lock()
	s.market = &marketEntry{value: value, fetched: fetched}
	s.mu.Unlock()
	return filterMarket(value, species), nil
}
func filterMarket(v MarketResponse, species string) MarketResponse {
	if species == "ALL" {
		return v
	}
	items := []Indicator{}
	for _, i := range v.Indicators {
		if i.Species == species {
			items = append(items, i)
		}
	}
	v.Indicators = items
	return v
}
func (s *Service) fetchMarket(ctx context.Context) (MarketResponse, error) {
	base := s.MLABaseURL
	if base == "" {
		base = "https://api-mlastatistics.mla.com.au"
	}
	var directory struct {
		Data []struct {
			ID      int    `json:"indicator_id"`
			Name    string `json:"indicator_desc"`
			Species string `json:"species_id"`
			Units   string `json:"indicator_units"`
		} `json:"data"`
	}
	if err := s.getJSON(ctx, base+"/indicator", &directory); err != nil {
		return MarketResponse{}, err
	}
	requested := []struct{ match, code, name, species string }{{"National Trade Lamb Indicator", "TRADE_LAMB", "Trade Lamb", "SHEEP"}, {"National Heavy Lamb Indicator", "HEAVY_LAMB", "Heavy Lamb", "SHEEP"}, {"National Mutton Indicator", "MUTTON", "Mutton", "SHEEP"}, {"Eastern Young Cattle Indicator", "EYCI", "EYCI / Young Cattle", "CATTLE"}}
	byName := make(map[string]int, len(directory.Data))
	for _, item := range directory.Data {
		byName[item.Name] = item.ID
	}
	// MLA 拒绝包含当天的日期范围。
	toDate := s.Now().UTC().AddDate(0, 0, -1)
	fromDate := toDate.AddDate(0, 0, -30)
	reports := make([]struct {
		Data []marketObservation `json:"data"`
		err  error
	}, len(requested))
	var wg sync.WaitGroup
	for i, wanted := range requested {
		id, ok := byName[wanted.match]
		if !ok {
			continue
		}
		query := url.Values{}
		query.Set("indicatorID", strconv.Itoa(id))
		query.Set("fromDate", fromDate.Format("2006-01-02"))
		query.Set("toDate", toDate.Format("2006-01-02"))
		target := base + "/report/5?" + query.Encode()
		wg.Go(func() {
			reports[i].err = s.getJSON(ctx, target, &reports[i])
		})
	}
	wg.Wait()

	// 按指标配置顺序处理结果，保留部分成功和首个错误的原有语义。
	items := make([]Indicator, 0, len(requested))
	var firstErr error
	for i, report := range reports {
		if report.err != nil {
			if firstErr == nil {
				firstErr = report.err
			}
			continue
		}
		latest, previous := latestTwo(report.Data)
		if latest == nil {
			continue
		}
		wanted := requested[i]
		item := Indicator{Code: wanted.code, Name: wanted.name, Species: wanted.species, PriceCentsPerKgCWT: latest.Value, Date: latest.Date}
		if previous != nil && latest.Value != nil && previous.Value != nil {
			change := *latest.Value - *previous.Value
			item.ChangeCentsPerKgCWT = &change
		}
		items = append(items, item)
	}
	if len(items) == 0 && firstErr != nil {
		return MarketResponse{}, firstErr
	}
	return MarketResponse{Indicators: items}, nil
}

type marketObservation struct {
	Date    string   `json:"calendar_date"`
	Species string   `json:"species_id"`
	Name    string   `json:"indicator_desc"`
	Value   *float64 `json:"indicator_value"`
}

func latestTwo(rows []marketObservation) (*marketObservation, *marketObservation) {
	valid := make([]marketObservation, 0, len(rows))
	for _, row := range rows {
		if row.Value == nil || math.IsNaN(*row.Value) || math.IsInf(*row.Value, 0) {
			continue
		}
		if _, err := time.Parse("2006-01-02", row.Date); err != nil {
			continue
		}
		valid = append(valid, row)
	}
	sort.Slice(valid, func(i, j int) bool { return valid[i].Date > valid[j].Date })
	if len(valid) == 0 {
		return nil, nil
	}
	if len(valid) == 1 {
		return &valid[0], nil
	}
	return &valid[0], &valid[1]
}
func (s *Service) getJSON(ctx context.Context, target string, dst any) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		return err
	}
	client := s.Client
	if client == nil {
		client = &http.Client{Timeout: defaultHTTPTimeout}
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("upstream status %d", resp.StatusCode)
	}
	dec := json.NewDecoder(io.LimitReader(resp.Body, 4<<20))
	dec.UseNumber()
	return dec.Decode(dst)
}

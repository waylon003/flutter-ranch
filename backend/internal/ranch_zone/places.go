package ranch_zone

import (
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

const defaultGooglePlacesBaseURL = "https://maps.googleapis.com/maps/api"

var (
	validCountryCode = regexp.MustCompile(`^[a-z]{2}$`)
	validPlaceID     = regexp.MustCompile(`^[A-Za-z0-9_\-]{1,256}$`)
	auStateTimeZones = map[string]string{
		"ACT": "Australia/Sydney",
		"NSW": "Australia/Sydney",
		"NT":  "Australia/Darwin",
		"QLD": "Australia/Brisbane",
		"SA":  "Australia/Adelaide",
		"TAS": "Australia/Hobart",
		"VIC": "Australia/Melbourne",
		"WA":  "Australia/Perth",
	}
)

type placesCacheEntry struct {
	value   any
	expires time.Time
}

type placesCache struct {
	mu      sync.Mutex
	entries map[string]placesCacheEntry
}

func (c *placesCache) get(key string, now time.Time) (any, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.entries == nil {
		return nil, false
	}
	entry, ok := c.entries[key]
	if !ok || !entry.expires.After(now) {
		delete(c.entries, key)
		return nil, false
	}
	return entry.value, true
}

func (c *placesCache) set(key string, value any, ttl time.Duration, now time.Time) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.entries == nil {
		c.entries = map[string]placesCacheEntry{}
	}
	if len(c.entries) >= 500 {
		for k, v := range c.entries {
			if !v.expires.After(now) {
				delete(c.entries, k)
			}
		}
		if len(c.entries) >= 500 {
			for k := range c.entries {
				delete(c.entries, k)
				break
			}
		}
	}
	c.entries[key] = placesCacheEntry{value: value, expires: now.Add(ttl)}
}

func (s *Service) placesHTTPClient() *http.Client {
	if s.HTTPClient != nil {
		return s.HTTPClient
	}
	return &http.Client{Timeout: 8 * time.Second}
}

func (s *Service) placesBaseURL() string {
	base := strings.TrimRight(strings.TrimSpace(s.PlacesBaseURL), "/")
	if base == "" {
		return defaultGooglePlacesBaseURL
	}
	return base
}

func (s *Service) rateLimitPlaces(r *p.Request) error {
	if s.State == nil {
		return nil
	}
	for _, limit := range []struct {
		key string
		max int
	}{
		{"places:user:" + r.Identity.UserID, 60},
		{"places:ip:" + r.C.ClientIP(), 120},
	} {
		if err := s.State.Rate(limit.key, limit.max, time.Minute); err != nil {
			r.C.Header("Retry-After", "60")
			return err
		}
	}
	return nil
}

func (s *Service) addressAutocomplete(r *p.Request) (any, error) {
	q := strings.TrimSpace(r.C.Query("q"))
	qLen := utf8.RuneCountInString(q)
	if qLen < 2 || qLen > 100 {
		return nil, p.Validation()
	}
	country := strings.ToLower(strings.TrimSpace(r.C.DefaultQuery("country", "au")))
	if !validCountryCode.MatchString(country) {
		return nil, p.Validation()
	}
	language := strings.TrimSpace(r.C.DefaultQuery("language", "en"))
	if language != "en" && language != "en-AU" && language != "zh-CN" {
		return nil, p.Validation()
	}
	sessionToken := strings.TrimSpace(r.C.Query("session_token"))
	if utf8.RuneCountInString(sessionToken) > 128 {
		return nil, p.Validation()
	}

	apiKey := strings.TrimSpace(s.GoogleMapsAPIKey)
	if apiKey == "" {
		return gin.H{"configured": false, "suggestions": []any{}}, nil
	}
	if err := s.rateLimitPlaces(r); err != nil {
		return nil, err
	}

	now := r.App.Now()
	cacheKey := "ac|" + country + "|" + language + "|" + strings.ToLower(q)
	if cached, ok := s.places.get(cacheKey, now); ok {
		return cached, nil
	}

	params := url.Values{
		"input":      {q},
		"components": {"country:" + country},
		"language":   {language},
		"types":      {"geocode"},
		"key":        {apiKey},
	}
	if sessionToken != "" {
		params.Set("sessiontoken", sessionToken)
	}

	var payload struct {
		Status      string `json:"status"`
		Predictions []struct {
			PlaceID              string `json:"place_id"`
			Description          string `json:"description"`
			StructuredFormatting struct {
				MainText      string `json:"main_text"`
				SecondaryText string `json:"secondary_text"`
			} `json:"structured_formatting"`
		} `json:"predictions"`
	}
	if err := s.fetchGoogleJSON(r.Context(), s.placesBaseURL()+"/place/autocomplete/json?"+params.Encode(), &payload); err != nil {
		return nil, err
	}
	if payload.Status != "OK" && payload.Status != "ZERO_RESULTS" {
		return nil, apierror.New(503, "ADDRESS_SERVICE_UNAVAILABLE", "地址联想服务暂时不可用。")
	}

	suggestions := make([]gin.H, 0, min(len(payload.Predictions), 6))
	for _, item := range payload.Predictions {
		if item.PlaceID == "" || item.Description == "" {
			continue
		}
		mainText := item.StructuredFormatting.MainText
		if mainText == "" {
			mainText = item.Description
		}
		suggestions = append(suggestions, gin.H{
			"place_id":       item.PlaceID,
			"description":    item.Description,
			"main_text":      mainText,
			"secondary_text": item.StructuredFormatting.SecondaryText,
		})
		if len(suggestions) == 6 {
			break
		}
	}
	out := gin.H{"configured": true, "suggestions": suggestions}
	s.places.set(cacheKey, out, 15*time.Minute, now)
	return out, nil
}

func (s *Service) addressDetails(r *p.Request) (any, error) {
	placeID := strings.TrimSpace(r.C.Query("place_id"))
	if !validPlaceID.MatchString(placeID) {
		return nil, p.Validation()
	}
	language := strings.TrimSpace(r.C.DefaultQuery("language", "en"))
	if language != "en" && language != "en-AU" && language != "zh-CN" {
		return nil, p.Validation()
	}
	sessionToken := strings.TrimSpace(r.C.Query("session_token"))
	if utf8.RuneCountInString(sessionToken) > 128 {
		return nil, p.Validation()
	}

	apiKey := strings.TrimSpace(s.GoogleMapsAPIKey)
	if apiKey == "" {
		return nil, apierror.New(503, "ADDRESS_SERVICE_UNAVAILABLE", "地址联想服务未配置。")
	}
	if err := s.rateLimitPlaces(r); err != nil {
		return nil, err
	}

	now := r.App.Now()
	cacheKey := "dt|" + language + "|" + placeID
	if cached, ok := s.places.get(cacheKey, now); ok {
		return cached, nil
	}

	params := url.Values{
		"place_id": {placeID},
		"fields":   {"place_id,formatted_address,address_components,geometry"},
		"language": {language},
		"key":      {apiKey},
	}
	if sessionToken != "" {
		params.Set("sessiontoken", sessionToken)
	}

	var payload struct {
		Status string `json:"status"`
		Result *struct {
			PlaceID           string `json:"place_id"`
			FormattedAddress  string `json:"formatted_address"`
			AddressComponents []struct {
				LongName  string   `json:"long_name"`
				ShortName string   `json:"short_name"`
				Types     []string `json:"types"`
			} `json:"address_components"`
			Geometry struct {
				Location struct {
					Lat *float64 `json:"lat"`
					Lng *float64 `json:"lng"`
				} `json:"location"`
			} `json:"geometry"`
		} `json:"result"`
	}
	if err := s.fetchGoogleJSON(r.Context(), s.placesBaseURL()+"/place/details/json?"+params.Encode(), &payload); err != nil {
		return nil, err
	}
	if payload.Status == "NOT_FOUND" || payload.Status == "ZERO_RESULTS" || payload.Result == nil {
		return nil, p.NotFound()
	}
	if payload.Status != "OK" {
		return nil, apierror.New(503, "ADDRESS_SERVICE_UNAVAILABLE", "地址详情服务暂时不可用。")
	}

	res := payload.Result
	var subpremise, streetNumber, route, locality, postalTown, sublocality, admin2, stateCode, postcode, countryCode string
	for _, comp := range res.AddressComponents {
		for _, typ := range comp.Types {
			switch typ {
			case "subpremise":
				if subpremise == "" {
					subpremise = comp.LongName
				}
			case "street_number":
				if streetNumber == "" {
					streetNumber = comp.LongName
				}
			case "route":
				if route == "" {
					route = comp.LongName
				}
			case "locality":
				if locality == "" {
					locality = comp.LongName
				}
			case "postal_town":
				if postalTown == "" {
					postalTown = comp.LongName
				}
			case "sublocality", "sublocality_level_1":
				if sublocality == "" {
					sublocality = comp.LongName
				}
			case "administrative_area_level_2":
				if admin2 == "" {
					admin2 = comp.LongName
				}
			case "administrative_area_level_1":
				if stateCode == "" {
					stateCode = strings.ToUpper(strings.TrimSpace(comp.ShortName))
				}
			case "postal_code":
				if postcode == "" {
					postcode = comp.LongName
				}
			case "country":
				if countryCode == "" {
					countryCode = strings.ToUpper(strings.TrimSpace(comp.ShortName))
				}
			}
		}
	}

	if locality == "" {
		switch {
		case postalTown != "":
			locality = postalTown
		case sublocality != "":
			locality = sublocality
		default:
			locality = admin2
		}
	}

	street := strings.TrimSpace(strings.TrimSpace(streetNumber) + " " + strings.TrimSpace(route))
	addressLine1 := street
	if subpremise != "" && street != "" {
		addressLine1 = subpremise + "/" + street
	} else if addressLine1 == "" && res.FormattedAddress != "" {
		addressLine1 = strings.TrimSpace(strings.Split(res.FormattedAddress, ",")[0])
	}

	timeZone := ""
	if tz, ok := auStateTimeZones[stateCode]; ok {
		timeZone = tz
	} else {
		stateCode = ""
	}

	out := gin.H{
		"place_id":          res.PlaceID,
		"formatted_address": res.FormattedAddress,
		"address_line1":     addressLine1,
		"locality":          locality,
		"state_code":        stateCode,
		"postcode":          postcode,
		"country_code":      countryCode,
		"latitude":          res.Geometry.Location.Lat,
		"longitude":         res.Geometry.Location.Lng,
		"time_zone":         timeZone,
	}
	s.places.set(cacheKey, out, 24*time.Hour, now)
	return out, nil
}

func (s *Service) fetchGoogleJSON(ctx context.Context, target string, dest any) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		return err
	}
	resp, err := s.placesHTTPClient().Do(req)
	if err != nil {
		return apierror.New(503, "ADDRESS_SERVICE_UNAVAILABLE", "地址服务连接失败。")
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return apierror.New(503, "ADDRESS_SERVICE_UNAVAILABLE", "地址服务响应异常。")
	}
	if err := json.NewDecoder(resp.Body).Decode(dest); err != nil {
		return apierror.New(503, "ADDRESS_SERVICE_UNAVAILABLE", "地址服务返回格式无效。")
	}
	return nil
}

package ranch_zone

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/apierror"
	"moxton-ranch/backend/internal/contract"
	p "moxton-ranch/backend/internal/platform"
)

func newPlacesRouter(t *testing.T, apiKey, baseURL string) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)
	validator, err := contract.New()
	if err != nil {
		t.Fatal(err)
	}
	now := func() time.Time { return time.Date(2026, 12, 16, 12, 0, 0, 0, time.UTC) }
	app := &p.App{Contract: validator, Now: now}
	state := p.NewState(now)
	r := gin.New()
	r.Use(apierror.RequestIDMiddleware(), apierror.Middleware())
	g := r.Group("/api/v1")
	g.Use(func(c *gin.Context) {
		c.Set("identity", p.Identity{UserID: "11111111-1111-1111-1111-111111111111", SessionID: "22222222-2222-2222-2222-222222222222"})
		c.Next()
	})
	svc := &Service{
		App:              app,
		State:            state,
		GoogleMapsAPIKey: apiKey,
		PlacesBaseURL:    baseURL,
	}
	wrap := func(fn p.Endpoint) gin.HandlerFunc {
		return func(c *gin.Context) {
			id, _ := c.Get("identity")
			out, err := fn(&p.Request{C: c, App: app, Identity: id.(p.Identity)})
			if err != nil {
				p.Fail(c, err)
				return
			}
			c.JSON(http.StatusOK, out)
		}
	}
	g.GET("/system/address-autocomplete", wrap(svc.addressAutocomplete))
	g.GET("/system/address-details", wrap(svc.addressDetails))
	return r
}

func TestAddressAutocompleteUnconfiguredDegradesGracefully(t *testing.T) {
	r := newPlacesRouter(t, "", "")
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/api/v1/system/address-autocomplete?q=Armidale", nil)
	r.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", w.Code, w.Body.String())
	}
	var body map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if body["configured"] != false {
		t.Fatalf("expected configured=false, got %v", body)
	}
	if items, ok := body["suggestions"].([]any); !ok || len(items) != 0 {
		t.Fatalf("expected empty suggestions, got %v", body["suggestions"])
	}

	w2 := httptest.NewRecorder()
	r.ServeHTTP(w2, httptest.NewRequest(http.MethodGet, "/api/v1/system/address-details?place_id=ChIJ123", nil))
	if w2.Code != http.StatusServiceUnavailable {
		t.Fatalf("expected 503 when unconfigured, got %d: %s", w2.Code, w2.Body.String())
	}
}

func TestAddressAutocompleteAndDetailsWithMockGoogle(t *testing.T) {
	var autocompleteHits, detailsHits int
	mockGoogle := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/place/autocomplete/json":
			autocompleteHits++
			if r.URL.Query().Get("key") != "test-key" || r.URL.Query().Get("components") != "country:au" {
				t.Errorf("unexpected autocomplete query: %s", r.URL.RawQuery)
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"status": "OK",
				"predictions": []map[string]any{
					{
						"place_id":    "ChIJ_Armidale_01",
						"description": "123 Waterfall Way, Armidale NSW 2350, Australia",
						"structured_formatting": map[string]any{
							"main_text":      "123 Waterfall Way",
							"secondary_text": "Armidale NSW 2350, Australia",
						},
					},
				},
			})
		case "/place/details/json":
			detailsHits++
			if r.URL.Query().Get("place_id") != "ChIJ_Armidale_01" {
				t.Errorf("unexpected place_id: %s", r.URL.Query().Get("place_id"))
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"status": "OK",
				"result": map[string]any{
					"place_id":          "ChIJ_Armidale_01",
					"formatted_address": "123 Waterfall Way, Armidale NSW 2350, Australia",
					"address_components": []map[string]any{
						{"long_name": "123", "short_name": "123", "types": []string{"street_number"}},
						{"long_name": "Waterfall Way", "short_name": "Waterfall Way", "types": []string{"route"}},
						{"long_name": "Armidale", "short_name": "Armidale", "types": []string{"locality"}},
						{"long_name": "New South Wales", "short_name": "NSW", "types": []string{"administrative_area_level_1"}},
						{"long_name": "2350", "short_name": "2350", "types": []string{"postal_code"}},
						{"long_name": "Australia", "short_name": "AU", "types": []string{"country"}},
					},
					"geometry": map[string]any{
						"location": map[string]any{"lat": -30.5035714, "lng": 151.6523371},
					},
				},
			})
		default:
			http.NotFound(w, r)
		}
	}))
	defer mockGoogle.Close()

	r := newPlacesRouter(t, "test-key", mockGoogle.URL)

	// 1. Validation rejects short query
	wShort := httptest.NewRecorder()
	r.ServeHTTP(wShort, httptest.NewRequest(http.MethodGet, "/api/v1/system/address-autocomplete?q=a", nil))
	if wShort.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for 1-char query, got %d", wShort.Code)
	}

	// 2. Autocomplete hit + cache hit
	for i := 0; i < 2; i++ {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/api/v1/system/address-autocomplete?q=Waterfall%20Way&session_token=tok-1", nil))
		if w.Code != http.StatusOK {
			t.Fatalf("autocomplete failed: %d %s", w.Code, w.Body.String())
		}
	}
	if autocompleteHits != 1 {
		t.Fatalf("expected cached autocomplete (1 hit), got %d", autocompleteHits)
	}

	// 3. Details hit + structured AU ranch mapping
	wDet := httptest.NewRecorder()
	r.ServeHTTP(wDet, httptest.NewRequest(http.MethodGet, "/api/v1/system/address-details?place_id=ChIJ_Armidale_01&session_token=tok-1", nil))
	if wDet.Code != http.StatusOK {
		t.Fatalf("details failed: %d %s", wDet.Code, wDet.Body.String())
	}
	var detail map[string]any
	if err := json.Unmarshal(wDet.Body.Bytes(), &detail); err != nil {
		t.Fatal(err)
	}
	if detail["state_code"] != "NSW" || detail["locality"] != "Armidale" || detail["time_zone"] != "Australia/Sydney" || detail["address_line1"] != "123 Waterfall Way" {
		t.Fatalf("unexpected mapped details: %+v", detail)
	}
	if detailsHits != 1 {
		t.Fatalf("expected 1 details hit, got %d", detailsHits)
	}
}

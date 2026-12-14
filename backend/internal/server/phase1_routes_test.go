package server

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestPhase1PublicLegalAndProtectedRoutes(t *testing.T) {
	r := NewRouter()
	for _, locale := range []string{"zh-CN", "en-AU"} {
		w := get(r, "/api/v1/system/legal?locale="+locale)
		if w.Code != 200 || !strings.Contains(w.Body.String(), "privacy_markdown") {
			t.Fatalf("legal %s: %d %s", locale, w.Code, w.Body)
		}
	}
	const root = "/api/v1/ranches/00000000-0000-0000-0000-000000000001"
	for _, path := range []string{"/api/v1/me", "/api/v1/ranches", root, root + "/zones", root + "/flocks", root + "/sheep", root + "/devices", root + "/wool-batches", root + "/wool-records", root + "/members", "/api/v1/me/ranch-invitations", "/api/v1/system/au-localities"} {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, path, nil))
		if w.Code != 401 {
			t.Errorf("%s: %d %s, want 401", path, w.Code, w.Body)
		}
	}
}

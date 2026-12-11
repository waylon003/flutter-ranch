package server

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
)

func TestHealthzReturnsOK(t *testing.T) {
	router := NewRouter()
	recorder := httptest.NewRecorder()
	request := httptest.NewRequest(http.MethodGet, "/healthz", nil)

	router.ServeHTTP(recorder, request)

	if recorder.Code != http.StatusOK {
		t.Fatalf("expected status %d, got %d", http.StatusOK, recorder.Code)
	}

	var response struct {
		Status string `json:"status"`
	}
	if err := json.NewDecoder(recorder.Body).Decode(&response); err != nil {
		t.Fatalf("decode health response: %v", err)
	}
	if response.Status != "ok" {
		t.Fatalf("expected status body %q, got %q", "ok", response.Status)
	}
}

func TestAppVersion(t *testing.T) {
	settings := map[string]string{
		"APP_LATEST_VERSION": "1.2.3+4", "APP_FORCE_UPDATE": "false",
		"APP_ANDROID_DOWNLOAD_URL": "https://downloads.example.com/ranch.apk",
		"APP_ANDROID_SHA256":       strings.Repeat("ab", 32),
		"APP_IOS_STORE_URL":        "https://apps.apple.com/au/app/id123456789",
	}
	for name, value := range settings {
		t.Setenv(name, value)
	}

	t.Run("public contract", func(t *testing.T) {
		response := get(NewRouter(), "/api/v1/system/app-version")
		var body map[string]any
		want := map[string]any{
			"latest_version": settings["APP_LATEST_VERSION"], "force_update": false,
			"android_download_url": settings["APP_ANDROID_DOWNLOAD_URL"],
			"android_sha256":       settings["APP_ANDROID_SHA256"], "ios_store_url": settings["APP_IOS_STORE_URL"],
		}
		if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil || response.Code != http.StatusOK || !reflect.DeepEqual(body, want) {
			t.Fatalf("got %d %s, want 200 with %v", response.Code, response.Body, want)
		}
	})

	for _, test := range []struct{ name, setting, value string }{
		{"missing version", "APP_LATEST_VERSION", ""},
		{"version too long", "APP_LATEST_VERSION", strings.Repeat("1", 65)},
		{"missing force setting", "APP_FORCE_UPDATE", ""},
		{"invalid boolean", "APP_FORCE_UPDATE", "force"},
		{"HTTP download", "APP_ANDROID_DOWNLOAD_URL", "http://downloads.example.com/ranch.apk"},
		{"missing host", "APP_ANDROID_DOWNLOAD_URL", "https:///ranch.apk"},
		{"embedded credentials", "APP_ANDROID_DOWNLOAD_URL", "https://secret@example.com/ranch.apk"},
		{"uppercase hash", "APP_ANDROID_SHA256", strings.Repeat("AB", 32)},
		{"missing hash", "APP_ANDROID_SHA256", ""},
		{"custom iOS scheme", "APP_IOS_STORE_URL", "itms-apps://apps.apple.com/au/app/id123456789"},
	} {
		t.Run(test.name, func(t *testing.T) {
			t.Setenv(test.setting, test.value)
			assertErrorResponse(t, get(NewRouter(), "/api/v1/system/app-version"), http.StatusServiceUnavailable, "APP_VERSION_UNAVAILABLE")
		})
	}
	t.Run("force update", func(t *testing.T) {
		t.Setenv("APP_FORCE_UPDATE", "true")
		response := get(NewRouter(), "/api/v1/system/app-version")
		if response.Code != http.StatusOK || !strings.Contains(response.Body.String(), `"force_update":true`) {
			t.Fatalf("got %d %s, want force_update true", response.Code, response.Body)
		}
	})
}

func TestRouterErrorsUseApiError(t *testing.T) {
	router := NewRouter()
	assertErrorResponse(t, get(router, "/missing"), http.StatusNotFound, "NOT_FOUND")
	response := httptest.NewRecorder()
	router.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/v1/system/app-version", nil))
	assertErrorResponse(t, response, http.StatusMethodNotAllowed, "METHOD_NOT_ALLOWED")
}

func get(router http.Handler, path string) *httptest.ResponseRecorder {
	response := httptest.NewRecorder()
	router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, path, nil))
	return response
}

func assertErrorResponse(t *testing.T, response *httptest.ResponseRecorder, status int, code string) {
	t.Helper()
	var body map[string]string
	if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil || response.Code != status || len(body) != 3 || body["code"] != code || body["message"] == "" || body["request_id"] == "" {
		t.Fatalf("got %d %s, want ApiError %d %s", response.Code, response.Body, status, code)
	}
}

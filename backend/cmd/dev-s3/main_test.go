package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestBrowserUploadPreflight(t *testing.T) {
	const origin = "http://localhost:5173"
	handler := withCORS(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "OPTIONS" {
			t.Fatal("OPTIONS forwarded to bucket")
		}
		w.WriteHeader(200)
	}), []string{origin})
	for _, method := range []string{"OPTIONS", "PUT", "GET"} {
		req := httptest.NewRequest(method, "/bucket/staging/key", nil)
		req.Header.Set("Origin", origin)
		req.Header.Set("Access-Control-Request-Headers", "content-type,x-amz-checksum-sha256")
		out := httptest.NewRecorder()
		handler.ServeHTTP(out, req)
		if out.Header().Get("Access-Control-Allow-Origin") != origin || !strings.Contains(out.Header().Get("Access-Control-Allow-Headers"), "X-Amz-Checksum-Sha256") || !strings.Contains(out.Header().Get("Access-Control-Allow-Methods"), "PUT") || (method == "OPTIONS" && out.Code != 204) {
			t.Fatal(out.Result())
		}
	}
}

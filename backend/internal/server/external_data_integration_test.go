package server

import (
	"testing"

	p "moxton-ranch/backend/internal/platform"
)

func TestRanchWeatherGETWithoutBodyReturnsOK(t *testing.T) {
	h := newHarness(t)
	owner := h.login("weather-route@example.com")
	ranchID := h.ranch(owner)
	response := h.call("GET", "/api/v2"+root(ranchID)+"/weather", owner.token, nil, 200)
	if response["available"] != false || p.S(response, "reason") != "NOT_CONFIGURED" {
		t.Fatalf("expected an unavailable weather response without an API key, got %#v", response)
	}
}

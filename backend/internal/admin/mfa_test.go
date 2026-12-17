package admin

import (
	"testing"
	"time"
)

func TestRFC6238TimeBasedOneTimePasswordVector(t *testing.T) {
	seed := []byte("12345678901234567890")
	if got := totp(seed, time.Unix(59, 0).Unix()/30); got != "287082" {
		t.Fatalf("TOTP=%s; want RFC 6238 vector 287082", got)
	}
}

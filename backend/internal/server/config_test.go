package server

import (
	"encoding/base64"
	"testing"
)

func TestEnvironmentConfigurationRequiresStableKeyStorageAndSender(t *testing.T) {
	values := map[string]string{"API_SIGNING_KEY": "01234567890123456789012345678901", "S3_ENDPOINT": "localhost:9000", "S3_ACCESS_KEY_ID": "local-access", "S3_SECRET_ACCESS_KEY": "local-secret", "S3_BUCKET": "private-photos", "S3_USE_TLS": "false", "S3_PATH_STYLE": "true", "AUTH_CODE_SENDER": "development", "DEVICE_CLAIM_PUBLIC_KEYS": ""}
	for k, v := range values {
		t.Setenv(k, v)
	}
	if opts, err := OptionsFromEnvironment(nil); err != nil || opts.Storage == nil || opts.CodeSender == nil {
		t.Fatalf("valid development configuration rejected: %v", err)
	}
	for _, tc := range []struct{ key, value string }{{"API_SIGNING_KEY", "short"}, {"S3_BUCKET", ""}, {"S3_USE_TLS", "yes"}, {"S3_PATH_STYLE", ""}, {"AUTH_CODE_SENDER", ""}, {"DEVICE_CLAIM_PUBLIC_KEYS", `{"WOOL-001":"bad-key"}`}} {
		t.Run(tc.key, func(t *testing.T) {
			t.Setenv(tc.key, tc.value)
			if _, err := OptionsFromEnvironment(nil); err == nil {
				t.Fatal("invalid configuration accepted")
			}
		})
	}
	key := base64.StdEncoding.EncodeToString(make([]byte, 32))
	t.Setenv("DEVICE_CLAIM_PUBLIC_KEYS", `{"WOOL-001":"`+key+`"}`)
	opts, err := OptionsFromEnvironment(nil)
	if err != nil || len(opts.DevicePublicKeys["WOOL-001"]) != 32 {
		t.Fatal("public key configuration rejected", err)
	}
	t.Setenv("AUTH_CODE_SENDER", "webhook")
	t.Setenv("AUTH_DELIVERY_URL", "http://example.com/notify")
	t.Setenv("AUTH_DELIVERY_BEARER", "secret")
	if _, err := OptionsFromEnvironment(nil); err == nil {
		t.Fatal("HTTP notification gateway accepted")
	}
	t.Setenv("AUTH_DELIVERY_URL", "https://example.com/notify")
	if _, err := OptionsFromEnvironment(nil); err != nil {
		t.Fatal("HTTPS notification gateway rejected", err)
	}
}

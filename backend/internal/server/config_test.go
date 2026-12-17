package server

import (
	"encoding/base64"
	"testing"
)

func TestLoginDeploymentWithoutObjectStorage(t *testing.T) {
	t.Setenv("API_SIGNING_KEY", "01234567890123456789012345678901")
	t.Setenv("AUTH_CODE_SENDER", "resend")
	t.Setenv("RESEND_FROM", "Moxton Ranch <ranch@example.test>")
	t.Setenv("RESEND_API_KEY", "re_test")
	t.Setenv("S3_ENDPOINT", "")
	t.Setenv("ENABLE_OBJECT_STORAGE", "false")
	opts, err := OptionsFromEnvironment(nil)
	if err != nil || opts.Storage != nil || opts.CodeSender == nil || opts.RefreshDays != 90 {
		t.Fatalf("邮箱部署配置异常: %v", err)
	}
	for _, value := range []string{"true", "invalid"} {
		t.Setenv("ENABLE_OBJECT_STORAGE", value)
		if _, err := OptionsFromEnvironment(nil); err == nil {
			t.Fatalf("对象存储配置不完整时不应启动: %q", value)
		}
	}
}

func TestEnvironmentConfigurationRequiresStableKeyStorageAndSender(t *testing.T) {
	t.Setenv("APP_ENV", "development")
	t.Setenv("GIN_MODE", "debug")
	t.Setenv("AUTH_DEV_INBOX", t.TempDir())
	values := map[string]string{"API_SIGNING_KEY": "01234567890123456789012345678901", "S3_ENDPOINT": "localhost:9000", "S3_ACCESS_KEY_ID": "local-access", "S3_SECRET_ACCESS_KEY": "local-secret", "S3_BUCKET": "private-photos", "S3_USE_TLS": "false", "S3_PATH_STYLE": "true", "AUTH_CODE_SENDER": "development", "DEVICE_CLAIM_PUBLIC_KEYS": "", "ENABLE_ADMIN_API": "true", "REQUIRE_DEVICE_REGISTRY": "true", "CORS_ALLOWED_ORIGINS": "https://ranch.example.com, https://ops.example.com"}
	for k, v := range values {
		t.Setenv(k, v)
	}
	if opts, err := OptionsFromEnvironment(nil); err != nil || opts.Storage == nil || opts.CodeSender == nil || !opts.RequireDeviceRegistry || !opts.EnableAdminAPI || len(opts.CORSAllowedOrigins) != 2 {
		t.Fatalf("valid development configuration rejected: %v", err)
	}
	for _, tc := range []struct{ key, value string }{{"SOCIAL_API_ORIGIN", "https://api.example.com"}, {"APP_ENV", "production"}, {"GIN_MODE", "release"}, {"AUTH_REFRESH_DAYS", "89"}, {"CORS_ALLOWED_ORIGINS", "*"}, {"ENABLE_ADMIN_API", "yes"}, {"REQUIRE_DEVICE_REGISTRY", "1"}, {"API_SIGNING_KEY", "short"}, {"S3_BUCKET", ""}, {"S3_USE_TLS", "yes"}, {"S3_PATH_STYLE", ""}, {"AUTH_CODE_SENDER", ""}, {"DEVICE_CLAIM_PUBLIC_KEYS", `{"WOOL-001":"bad-key"}`}} {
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

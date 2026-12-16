package platform

import (
	"context"
	"net/url"
	"strings"
	"time"

	"moxton-ranch/backend/internal/apierror"
)

func IsHTTPSURL(value string) bool {
	u, err := url.ParseRequestURI(value)
	return err == nil && strings.HasPrefix(value, "https://") && u.Scheme == "https" && u.Hostname() != "" && u.User == nil && !strings.Contains(value, "#")
}

func APKURL(ctx context.Context, storage ObjectStorage, key *string, external string) (string, error) {
	if key != nil {
		if storage == nil || !strings.HasPrefix(*key, "verified/releases/") {
			return "", VersionUnavailable()
		}
		signed, err := storage.PresignGet(ctx, *key, 15*time.Minute)
		if err != nil {
			return "", VersionUnavailable()
		}
		external = signed
	}
	if !IsHTTPSURL(external) {
		return "", VersionUnavailable()
	}
	return external, nil
}

func VersionUnavailable() error {
	return apierror.New(503, "APP_VERSION_UNAVAILABLE", "Application version information is not configured.")
}

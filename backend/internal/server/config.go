package server

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/mail"
	"net/url"
	"os"
	"strconv"
	"strings"

	"github.com/jackc/pgx/v5/pgxpool"
	"moxton-ranch/backend/internal/auth_system"
	p "moxton-ranch/backend/internal/platform"
)

func OptionsFromEnvironment(db *pgxpool.Pool) (Options, error) {
	opts := Options{DB: db, SigningKey: []byte(os.Getenv("API_SIGNING_KEY")), DevicePublicKeys: map[string]ed25519.PublicKey{}}
	if len(opts.SigningKey) < 32 {
		return opts, errors.New("API_SIGNING_KEY must contain at least 32 bytes and remain stable across restarts")
	}
	var err error
	opts.Social, err = auth_system.ConfigureSocial(os.Getenv, nil)
	if err != nil {
		return opts, err
	}
	if opts.RequireDeviceRegistry, err = envBool("REQUIRE_DEVICE_REGISTRY", false); err != nil {
		return opts, err
	}
	if opts.EnableAdminAPI, err = envBool("ENABLE_ADMIN_API", false); err != nil {
		return opts, err
	}
	if opts.CORSAllowedOrigins, err = p.ParseOrigins(os.Getenv("CORS_ALLOWED_ORIGINS")); err != nil {
		return opts, err
	}
	opts.GoogleMapsAPIKey = strings.TrimSpace(os.Getenv("GOOGLE_MAPS_API_KEY"))
	opts.GooglePlacesBaseURL = strings.TrimSpace(os.Getenv("GOOGLE_PLACES_BASE_URL"))
	opts.GoogleWeatherAPIKey = strings.TrimSpace(os.Getenv("GOOGLE_WEATHER_API_KEY"))
	opts.GoogleWeatherBaseURL = strings.TrimSpace(os.Getenv("GOOGLE_WEATHER_BASE_URL"))
	opts.MLAStatisticsBaseURL = strings.TrimSpace(os.Getenv("MLA_STATISTICS_BASE_URL"))
	secure, err := envBool("S3_USE_TLS", true)
	if err != nil {
		return opts, err
	}
	pathStyle, err := envBool("S3_PATH_STYLE", true)
	if err != nil {
		return opts, err
	}
	region := os.Getenv("S3_REGION")
	if region == "" {
		region = "ap-southeast-2"
	}
	storageEnabled, err := envBool("ENABLE_OBJECT_STORAGE", true)
	if err != nil {
		return opts, err
	}
	if storageEnabled {
		opts.Storage, err = p.NewS3(p.S3Config{Endpoint: os.Getenv("S3_ENDPOINT"), AccessKey: os.Getenv("S3_ACCESS_KEY_ID"), SecretKey: os.Getenv("S3_SECRET_ACCESS_KEY"), SessionToken: os.Getenv("S3_SESSION_TOKEN"), Region: region, Bucket: os.Getenv("S3_BUCKET"), Secure: secure, PathStyle: pathStyle})
		if err != nil {
			return opts, err
		}
	}
	opts.RefreshDays = 90
	if raw := os.Getenv("AUTH_REFRESH_DAYS"); raw != "" {
		opts.RefreshDays, err = strconv.Atoi(raw)
		if err != nil || opts.RefreshDays < 90 || opts.RefreshDays > 180 {
			return opts, errors.New("AUTH_REFRESH_DAYS must be 90 to 180")
		}
	}
	switch os.Getenv("AUTH_CODE_SENDER") {
	case "resend":
		from, key := strings.TrimSpace(os.Getenv("RESEND_FROM")), strings.TrimSpace(os.Getenv("RESEND_API_KEY"))
		if _, err := mail.ParseAddress(from); err != nil || key == "" {
			return opts, errors.New("resend requires RESEND_API_KEY and a valid RESEND_FROM")
		}
		opts.CodeSender = auth_system.WebhookSender{ResendFrom: from, Bearer: key}
	case "development":
		if os.Getenv("APP_ENV") != "development" || os.Getenv("GIN_MODE") == "release" || os.Getenv("AUTH_DEV_INBOX") == "" {
			return opts, errors.New("development delivery requires explicit local environment and AUTH_DEV_INBOX")
		}
		opts.CodeSender = auth_system.DevelopmentSender{Directory: os.Getenv("AUTH_DEV_INBOX")}
	case "webhook":
		endpoint := os.Getenv("AUTH_DELIVERY_URL")
		u, err := url.ParseRequestURI(endpoint)
		if err != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil || u.Fragment != "" || os.Getenv("AUTH_DELIVERY_BEARER") == "" {
			return opts, errors.New("webhook sender requires an HTTPS AUTH_DELIVERY_URL and AUTH_DELIVERY_BEARER")
		}
		opts.CodeSender = auth_system.WebhookSender{URL: endpoint, Bearer: os.Getenv("AUTH_DELIVERY_BEARER")}
	default:
		return opts, errors.New("AUTH_CODE_SENDER must be resend, webhook or development")
	}
	if raw := os.Getenv("DEVICE_CLAIM_PUBLIC_KEYS"); raw != "" {
		var keys map[string]string
		if err := json.Unmarshal([]byte(raw), &keys); err != nil {
			return opts, errors.New("DEVICE_CLAIM_PUBLIC_KEYS must be a JSON object mapping device SN to base64 Ed25519 public key")
		}
		for sn, value := range keys {
			key, err := base64.StdEncoding.DecodeString(value)
			if err != nil || len(key) != ed25519.PublicKeySize {
				return opts, errors.New("invalid Ed25519 public key in DEVICE_CLAIM_PUBLIC_KEYS")
			}
			opts.DevicePublicKeys[sn] = ed25519.PublicKey(key)
		}
	}
	return opts, nil
}
func envBool(name string, fallback bool) (bool, error) {
	value, exists := os.LookupEnv(name)
	if !exists {
		return fallback, nil
	}
	if value != "true" && value != "false" {
		return false, errors.New(name + " must be true or false")
	}
	return strconv.ParseBool(value)
}

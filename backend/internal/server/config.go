package server

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"log"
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
	opts.Storage, err = p.NewS3(p.S3Config{Endpoint: os.Getenv("S3_ENDPOINT"), AccessKey: os.Getenv("S3_ACCESS_KEY_ID"), SecretKey: os.Getenv("S3_SECRET_ACCESS_KEY"), SessionToken: os.Getenv("S3_SESSION_TOKEN"), Region: region, Bucket: os.Getenv("S3_BUCKET"), Secure: secure, PathStyle: pathStyle})
	if err != nil {
		return opts, err
	}
	switch os.Getenv("AUTH_CODE_SENDER") {
	case "development":
		opts.CodeSender = auth_system.DevelopmentSender{Logger: log.New(os.Stdout, "", log.LstdFlags)}
	case "webhook":
		endpoint := os.Getenv("AUTH_DELIVERY_URL")
		u, err := url.ParseRequestURI(endpoint)
		if err != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil || u.Fragment != "" || os.Getenv("AUTH_DELIVERY_BEARER") == "" {
			return opts, errors.New("webhook sender requires an HTTPS AUTH_DELIVERY_URL and AUTH_DELIVERY_BEARER")
		}
		opts.CodeSender = auth_system.WebhookSender{URL: endpoint, Bearer: os.Getenv("AUTH_DELIVERY_BEARER")}
	default:
		return opts, errors.New("AUTH_CODE_SENDER must be development or webhook")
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

package server

import (
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/gin-gonic/gin"

	"moxton-ranch/backend/internal/apierror"
)

var validAndroidSHA256 = regexp.MustCompile(`^[a-f0-9]{64}$`)

type appVersion struct {
	LatestVersion      string `json:"latest_version"`
	ForceUpdate        bool   `json:"force_update"`
	AndroidDownloadURL string `json:"android_download_url"`
	AndroidSHA256      string `json:"android_sha256"`
	IOSStoreURL        string `json:"ios_store_url"`
}

func NewRouter(options ...Options) *gin.Engine {
	router := gin.New()
	_ = router.SetTrustedProxies(nil)
	router.Use(apierror.RequestIDMiddleware(), apierror.Middleware(), gin.CustomRecovery(func(c *gin.Context, _ any) {
		apierror.Abort(c, apierror.New(http.StatusInternalServerError, "INTERNAL_ERROR", "The request could not be completed."))
	}))
	router.HandleMethodNotAllowed = true
	router.GET("/healthz", func(context *gin.Context) {
		context.JSON(http.StatusOK, gin.H{"status": "ok"})
	})
	router.GET("/api/v1/system/app-version", func(c *gin.Context) {
		settings, ok := appVersionFromEnvironment()
		if !ok {
			apierror.Abort(c, apierror.New(http.StatusServiceUnavailable, "APP_VERSION_UNAVAILABLE", "Application version information is not configured."))
			return
		}
		c.JSON(http.StatusOK, settings)
	})
	router.NoRoute(func(c *gin.Context) {
		apierror.Abort(c, apierror.New(http.StatusNotFound, "NOT_FOUND", "The requested resource was not found."))
	})
	router.NoMethod(func(c *gin.Context) {
		apierror.Abort(c, apierror.New(http.StatusMethodNotAllowed, "METHOD_NOT_ALLOWED", "The request method is not supported."))
	})
	var opts Options
	if len(options) > 0 {
		opts = options[0]
	}
	registerPhase1(router, opts)
	return router
}

func appVersionFromEnvironment() (appVersion, bool) {
	version := os.Getenv("APP_LATEST_VERSION")
	forceText := os.Getenv("APP_FORCE_UPDATE")
	androidURL := os.Getenv("APP_ANDROID_DOWNLOAD_URL")
	androidHash := os.Getenv("APP_ANDROID_SHA256")
	iosURL := os.Getenv("APP_IOS_STORE_URL")

	if version == "" || utf8.RuneCountInString(version) > 64 || strings.TrimSpace(version) != version || androidHash == "" || !validAndroidSHA256.MatchString(androidHash) {
		return appVersion{}, false
	}
	forceUpdate, err := strconv.ParseBool(forceText)
	if err != nil || (forceText != "true" && forceText != "false") {
		return appVersion{}, false
	}
	if !isHTTPSURL(androidURL) || !isHTTPSURL(iosURL) {
		return appVersion{}, false
	}
	return appVersion{
		LatestVersion: version, ForceUpdate: forceUpdate,
		AndroidDownloadURL: androidURL, AndroidSHA256: androidHash, IOSStoreURL: iosURL,
	}, true
}

func isHTTPSURL(value string) bool {
	parsed, err := url.ParseRequestURI(value)
	return err == nil && parsed.Scheme == "https" && parsed.Hostname() != "" && parsed.User == nil && parsed.Fragment == ""
}

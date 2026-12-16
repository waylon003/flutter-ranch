package server

import (
	"errors"
	"net/http"
	"os"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	p "moxton-ranch/backend/internal/platform"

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
	var opts Options
	if len(options) > 0 {
		opts = options[0]
	}
	router := gin.New()
	_ = router.SetTrustedProxies(nil)
	router.Use(apierror.RequestIDMiddleware(), apierror.Middleware(), func(c *gin.Context) {
		if p.CORS(c.Writer, c.Request, opts.CORSAllowedOrigins, false) {
			c.AbortWithStatus(204)
		}
	}, gin.CustomRecovery(func(c *gin.Context, _ any) {
		apierror.Abort(c, apierror.New(http.StatusInternalServerError, "INTERNAL_ERROR", "The request could not be completed."))
	}))
	router.HandleMethodNotAllowed = true
	router.GET("/healthz", func(context *gin.Context) {
		context.JSON(http.StatusOK, gin.H{"status": "ok"})
	})
	router.GET("/api/v1/system/app-version", func(c *gin.Context) {
		c.Header("Cache-Control", "no-store")
		if opts.DB != nil {
			var v appVersion
			var key *string
			err := opts.DB.QueryRow(c.Request.Context(), `SELECT version,force_update,android_object_key,android_download_url,android_sha256,ios_store_url FROM app_releases WHERE is_active`).Scan(&v.LatestVersion, &v.ForceUpdate, &key, &v.AndroidDownloadURL, &v.AndroidSHA256, &v.IOSStoreURL)
			if err == nil {
				v.AndroidDownloadURL, err = p.APKURL(c.Request.Context(), opts.Storage, key, v.AndroidDownloadURL)
				if err != nil || !p.IsHTTPSURL(v.IOSStoreURL) || !validAndroidSHA256.MatchString(v.AndroidSHA256) {
					p.Fail(c, p.VersionUnavailable())
					return
				}
				c.JSON(200, v)
				return
			}
			if !errors.Is(err, pgx.ErrNoRows) {
				p.Fail(c, p.VersionUnavailable())
				return
			}
		}
		settings, ok := appVersionFromEnvironment()
		if !ok {
			p.Fail(c, p.VersionUnavailable())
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
	if !p.IsHTTPSURL(androidURL) || !p.IsHTTPSURL(iosURL) {
		return appVersion{}, false
	}
	return appVersion{
		LatestVersion: version, ForceUpdate: forceUpdate,
		AndroidDownloadURL: androidURL, AndroidSHA256: androidHash, IOSStoreURL: iosURL,
	}, true
}

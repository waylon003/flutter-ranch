package apierror

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
)

func TestMiddlewareRendersSafeApiErrorAndRequestID(t *testing.T) {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(RequestIDMiddleware(), Middleware())
	router.GET("/typed", func(c *gin.Context) {
		Abort(c, New(http.StatusForbidden, "FORBIDDEN", "Not allowed."))
	})
	router.GET("/internal", func(c *gin.Context) {
		_ = c.Error(errors.New("database password must never appear"))
		c.Abort()
	})

	for _, test := range []struct {
		path    string
		status  int
		code    string
		message string
	}{
		{"/typed", http.StatusForbidden, "FORBIDDEN", "Not allowed."},
		{"/internal", http.StatusInternalServerError, "INTERNAL_ERROR", "The request could not be completed."},
	} {
		t.Run(test.path, func(t *testing.T) {
			response := httptest.NewRecorder()
			router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, test.path, nil))
			var body Error
			if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
				t.Fatal("decode ApiError", err)
			}
			if response.Code != test.status || body.Code != test.code || body.Message != test.message || body.RequestID == "" || body.RequestID != response.Header().Get("X-Request-ID") {
				t.Fatalf("got %d %+v X-Request-ID=%q", response.Code, body, response.Header().Get("X-Request-ID"))
			}
			if strings.Contains(response.Body.String(), "password") {
				t.Fatal("response leaks internal error details")
			}
		})
	}
}

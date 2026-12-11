package apierror

import (
	"crypto/rand"
	"encoding/hex"
	"net/http"

	"github.com/gin-gonic/gin"
)

func RequestIDMiddleware() gin.HandlerFunc {
	return func(c *gin.Context) {
		var bytes [16]byte
		if _, err := rand.Read(bytes[:]); err != nil {
			c.Header("X-Request-ID", "unavailable")
			c.AbortWithStatusJSON(http.StatusInternalServerError, &Error{
				Status: http.StatusInternalServerError, Code: "INTERNAL_ERROR",
				Message: "The request could not be completed.", RequestID: "unavailable",
			})
			return
		}
		requestID := hex.EncodeToString(bytes[:])
		c.Set(contextRequestID, requestID)
		c.Header("X-Request-ID", requestID)
		c.Next()
	}
}

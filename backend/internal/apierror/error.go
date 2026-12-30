package apierror

import (
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"
)

const contextRequestID = "apierror.request_id"

type Error struct {
	Status    int            `json:"-"`
	Code      string         `json:"code"`
	Message   string         `json:"message"`
	RequestID string         `json:"request_id"`
	Details   map[string]any `json:"details,omitempty"`
}

func (failure *Error) Error() string {
	return failure.Code + ": " + failure.Message
}

func New(status int, code, message string) *Error {
	return &Error{Status: status, Code: code, Message: message}
}

func Abort(c *gin.Context, failure *Error) {
	_ = c.Error(failure)
	c.Abort()
}

func Middleware() gin.HandlerFunc {
	return func(c *gin.Context) {
		c.Next()
		if c.Writer.Written() {
			return
		}

		var failure *Error
		for _, entry := range c.Errors {
			if errors.As(entry.Err, &failure) {
				response := *failure
				response.RequestID = requestID(c)
				c.JSON(response.Status, response)
				return
			}
		}
		if len(c.Errors) > 0 {
			failure = New(http.StatusInternalServerError, "INTERNAL_ERROR", "The request could not be completed.")
			failure.RequestID = requestID(c)
			c.JSON(failure.Status, failure)
		}
	}
}

func requestID(c *gin.Context) string {
	value, _ := c.Get(contextRequestID)
	id, _ := value.(string)
	return id
}

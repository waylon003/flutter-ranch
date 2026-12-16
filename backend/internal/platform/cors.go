package platform

import (
	"errors"
	"net/http"
	"net/url"
	"strings"
)

func ParseOrigins(raw string) ([]string, error) {
	var origins []string
	if strings.TrimSpace(raw) == "" {
		return nil, nil
	}
	for _, value := range strings.Split(raw, ",") {
		origin := strings.TrimSpace(value)
		u, err := url.Parse(origin)
		if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Hostname() == "" || u.User != nil || origin != u.Scheme+"://"+u.Host || strings.Contains(origin, "*") {
			return nil, errors.New("CORS_ALLOWED_ORIGINS 仅允许逗号分隔的 HTTP(S) Origin")
		}
		origins = append(origins, origin)
	}
	return origins, nil
}

// 调用方在允许的预检请求结束后直接返回，不向浏览器授予 Cookie 权限。
func CORS(w http.ResponseWriter, r *http.Request, origins []string, storage bool) bool {
	h := w.Header()
	h.Add("Vary", "Origin")
	origin := r.Header.Get("Origin")
	for _, allowed := range origins {
		if origin == "" || origin != allowed || allowed == "*" {
			continue
		}
		h.Set("Access-Control-Allow-Origin", origin)
		if storage {
			h.Set("Access-Control-Allow-Methods", "GET, PUT, OPTIONS")
			h.Set("Access-Control-Allow-Headers", "Content-Type, X-Amz-Checksum-Sha256")
			h.Set("Access-Control-Expose-Headers", "ETag, Content-Length, Content-Range")
		} else {
			h.Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
			h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Request-ID")
			h.Set("Access-Control-Expose-Headers", "X-Request-ID, Retry-After")
		}
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return true
		}
		break
	}
	return false
}

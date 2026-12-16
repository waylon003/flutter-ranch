// dev-s3 是独立的本机 S3 契约测试服务，不进入生产 API 进程。
package main

import (
	"log"
	p "moxton-ranch/backend/internal/platform"
	"net/http"
	"os"
	"time"

	"github.com/johannesboyne/gofakes3"
	"github.com/johannesboyne/gofakes3/backend/s3mem"
)

func main() {
	addr := os.Getenv("DEV_S3_ADDR")
	if addr == "" {
		addr = "127.0.0.1:19000"
	}
	s3 := gofakes3.New(s3mem.New(), gofakes3.WithAutoBucket(true))
	origins, err := p.ParseOrigins(os.Getenv("CORS_ALLOWED_ORIGINS"))
	if err != nil {
		log.Fatal(err)
	}
	handler := withCORS(s3.Server(), origins)
	server := &http.Server{Addr: addr, Handler: handler, ReadHeaderTimeout: 10 * time.Second}
	log.Printf("本机 S3 测试服务监听 %s；数据仅保存在进程内存", addr)
	log.Fatal(server.ListenAndServe())
}
func withCORS(next http.Handler, origins []string) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if p.CORS(w, r, origins, true) {
			return
		}
		next.ServeHTTP(w, r)
	})
}

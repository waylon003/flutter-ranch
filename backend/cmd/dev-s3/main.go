// dev-s3 是独立的本机 S3 契约测试服务，不进入生产 API 进程。
package main

import (
	"log"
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
	server := &http.Server{Addr: addr, Handler: s3.Server(), ReadHeaderTimeout: 10 * time.Second}
	log.Printf("本机 S3 测试服务监听 %s；数据仅保存在进程内存", addr)
	log.Fatal(server.ListenAndServe())
}

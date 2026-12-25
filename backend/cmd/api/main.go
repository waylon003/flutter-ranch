package main

import (
	"context"
	"errors"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"time"

	"moxton-ranch/backend/internal/admin"
	"moxton-ranch/backend/internal/database"
	"moxton-ranch/backend/internal/server"
)

func main() {
	loadEnvFile()
	pool, err := database.Open(context.Background(), os.Getenv("DATABASE_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer pool.Close()
	if err := database.Migrate(context.Background(), pool); err != nil {
		log.Fatal(err)
	}

	address := os.Getenv("HTTP_ADDR")
	if address == "" {
		address = ":8080"
	}
	options, err := server.OptionsFromEnvironment(pool)
	if err != nil {
		log.Fatal(err)
	}
	if options.EnableAdminAPI {
		if err := admin.Bootstrap(context.Background(), pool, os.Getenv("ADMIN_BOOTSTRAP_EMAIL"), os.Getenv("ADMIN_BOOTSTRAP_PASSWORD")); err != nil {
			log.Fatal(err)
		}
	}
	router := server.NewRouter(options)
	if proxies := os.Getenv("TRUSTED_PROXIES"); proxies != "" {
		if err := router.SetTrustedProxies(strings.Split(proxies, ",")); err != nil {
			log.Fatal("invalid TRUSTED_PROXIES")
		}
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	httpServer := &http.Server{Addr: address, Handler: router, ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 30 * time.Second, WriteTimeout: 120 * time.Second, IdleTimeout: 60 * time.Second}
	go func() {
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		_ = httpServer.Shutdown(shutdown)
	}()
	log.Printf("后端正在监听 %s", address)
	if err := httpServer.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}

// loadEnvFile loads the first existing dotenv file. Existing process variables
// always win, which keeps service-manager and hosting-panel configuration authoritative.
func loadEnvFile() {
	paths := []string{}
	if configured := strings.TrimSpace(os.Getenv("ENV_FILE")); configured != "" {
		paths = append(paths, configured)
	}
	paths = append(paths, "./.env", "./backend/.env")
	for _, path := range paths {
		if err := loadEnvPath(path); err == nil {
			return
		} else if !errors.Is(err, os.ErrNotExist) {
			log.Printf("无法读取环境配置文件 %s: %v", path, err)
			return
		}
	}
}

func loadEnvPath(path string) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(strings.TrimPrefix(strings.TrimSpace(line), "export "))
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		key, value, ok := strings.Cut(line, "=")
		key = strings.TrimSpace(key)
		if !ok || key == "" || strings.ContainsAny(key, " \t") {
			continue
		}
		if _, exists := os.LookupEnv(key); exists {
			continue
		}
		value = strings.TrimSpace(value)
		if len(value) >= 2 && ((value[0] == '"' && value[len(value)-1] == '"') || (value[0] == '\'' && value[len(value)-1] == '\'')) {
			value = value[1 : len(value)-1]
		}
		if err := os.Setenv(key, value); err != nil {
			return err
		}
	}
	return nil
}

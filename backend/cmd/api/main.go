package main

import (
	"context"
	"log"
	"os"

	"moxton-ranch/backend/internal/database"
	"moxton-ranch/backend/internal/server"
)

func main() {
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
	if err := server.NewRouter().Run(address); err != nil {
		log.Fatal(err)
	}
}

package main

import (
	"log"
	"os"

	"moxton-ranch/backend/internal/server"
)

func main() {
	address := os.Getenv("HTTP_ADDR")
	if address == "" {
		address = ":8080"
	}
	if err := server.NewRouter().Run(address); err != nil {
		log.Fatal(err)
	}
}

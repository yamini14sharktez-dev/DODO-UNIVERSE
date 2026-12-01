package main

import (
	"context"
	"database/sql"
	"flag"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"time"

	"dodo-universe-backend/internal/config"
	_ "github.com/lib/pq"
)

func main() {
	fileFlag := flag.String("file", "supabase/migrations/20261121120000_simplified_pricing_and_change_requests.sql", "Path to SQL migration file")
	flag.Parse()

	if err := config.LoadEnv(); err != nil {
		log.Printf("Notice: could not load .env: %v", err)
	}

	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("Configuration error: %v", err)
	}

	if cfg.DatabaseURL == "" {
		log.Fatalf("DATABASE_URL is not set.")
	}

	sqlPath := *fileFlag
	if !filepath.IsAbs(sqlPath) {
		cwd, _ := os.Getwd()
		sqlPath = filepath.Join(cwd, sqlPath)
		if _, err := os.Stat(sqlPath); os.IsNotExist(err) {
			// Try looking from root if in backend dir
			sqlPath = filepath.Join(cwd, "..", *fileFlag)
		}
	}

	content, err := os.ReadFile(sqlPath)
	if err != nil {
		log.Fatalf("Failed to read migration file %s: %v", sqlPath, err)
	}

	db, err := sql.Open("postgres", cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("Failed to open postgres connection: %v", err)
	}
	defer db.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	if err := db.PingContext(ctx); err != nil {
		log.Fatalf("Failed to ping postgres database: %v", err)
	}

	fmt.Printf("Applying migration: %s\n", filepath.Base(sqlPath))
	_, err = db.ExecContext(ctx, string(content))
	if err != nil {
		log.Fatalf("Migration execution failed: %v", err)
	}

	fmt.Println("Migration applied successfully!")
}

package main

import (
	"context"
	"database/sql"
	"fmt"
	"log"

	"dodo-universe-backend/internal/config"
	_ "github.com/lib/pq"
)

func main() {
	if err := config.LoadEnv(); err != nil {
		log.Printf("Notice: could not load .env: %v", err)
	}
	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("Config error: %v", err)
	}

	db, err := sql.Open("postgres", cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("DB error: %v", err)
	}
	defer db.Close()

	ctx := context.Background()

	// 1. Services & Categories
	rows, err := db.QueryContext(ctx, "SELECT id, name, parent_id, is_active FROM public.service_categories ORDER BY name")
	if err != nil {
		log.Fatalf("Query error: %v", err)
	}
	defer rows.Close()

	fmt.Println("=== SERVICES & CATEGORIES ===")
	for rows.Next() {
		var id, name string
		var parentID sql.NullString
		var isActive bool
		if err := rows.Scan(&id, &name, &parentID, &isActive); err != nil {
			log.Fatal(err)
		}
		p := "ROOT"
		if parentID.Valid {
			p = parentID.String
		}
		fmt.Printf("ID: %s | Name: %-30s | Parent: %s | Active: %v\n", id, name, p, isActive)
	}

	// 2. Service Components
	compRows, err := db.QueryContext(ctx, "SELECT id, component_key, display_name, pricing_type, is_active FROM public.service_components ORDER BY sort_order")
	if err == nil {
		defer compRows.Close()
		fmt.Println("\n=== SERVICE COMPONENTS ===")
		for compRows.Next() {
			var id, key, name, pricing string
			var active bool
			compRows.Scan(&id, &key, &name, &pricing, &active)
			fmt.Printf("ID: %s | Key: %-15s | Name: %-25s | Pricing: %s | Active: %v\n", id, key, name, pricing, active)
		}
	}

	// 3. Product Listings
	listingRows, err := db.QueryContext(ctx, "SELECT id, title, category_id, approval_status, is_active, unit_price FROM public.product_listings")
	if err == nil {
		defer listingRows.Close()
		fmt.Println("\n=== PRODUCT LISTINGS ===")
		for listingRows.Next() {
			var id, title, catID, status string
			var active bool
			var price float64
			listingRows.Scan(&id, &title, &catID, &status, &active, &price)
			fmt.Printf("ID: %s | Title: %-30s | Status: %-10s | Active: %v | Price: %.2f\n", id, title, status, active, price)
		}
	}
	// 4. Vendors
	vRows, err := db.QueryContext(ctx, "SELECT user_id, legal_name, business_name, status FROM public.global_vendor_registrations")
	if err != nil {
		fmt.Printf("\nError querying global_vendor_registrations: %v\n", err)
	} else {
		defer vRows.Close()
		fmt.Println("\n=== GLOBAL VENDOR REGISTRATIONS ===")
		for vRows.Next() {
			var uid, lName, bName, status string
			vRows.Scan(&uid, &lName, &bName, &status)
			fmt.Printf("UID: %s | Legal: %-15s | Business: %-20s | Status: %s\n", uid, lName, bName, status)
		}
	}

	// 5. Vendor Listing Components
	vlcRows, err := db.QueryContext(ctx, "SELECT listing_id, count(*), string_agg(offering_mode, ', ') FROM public.vendor_listing_components GROUP BY listing_id")
	if err == nil {
		defer vlcRows.Close()
		fmt.Println("\n=== VENDOR LISTING COMPONENTS ===")
		for vlcRows.Next() {
			var lid, modes string
			var count int
			vlcRows.Scan(&lid, &count, &modes)
			fmt.Printf("Listing %s | Count: %d | Modes: %s\n", lid, count, modes)
		}
	}
}

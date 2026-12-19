package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"os"
	"time"

	"dodo-universe-backend/internal/config"
	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
)

func main() {
	asJSON := flag.Bool("json", false, "Output audit report as JSON")
	flag.Parse()

	if err := config.LoadEnv(); err != nil {
		log.Printf("Notice: could not load .env: %v", err)
	}

	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("Configuration error: %v", err)
	}
	if cfg.DatabaseURL == "" {
		log.Fatal("DATABASE_URL is not set; read-only Postgres connection required")
	}

	store, err := database.NewPostgresStore(cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("Failed to connect to PostgreSQL: %v", err)
	}
	defer store.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	report, err := store.Inventory().AuditInventoryData(ctx)
	if err != nil {
		log.Fatalf("Read-only inventory audit failed: %v", err)
	}

	if *asJSON {
		enc := json.NewEncoder(os.Stdout)
		enc.SetIndent("", "  ")
		if err := enc.Encode(report); err != nil {
			log.Fatalf("Failed to encode JSON report: %v", err)
		}
		return
	}

	printHumanReport(report)
}

func printHumanReport(r *models.InventoryDataAuditReport) {
	fmt.Printf("=== INVENTORY DATA PRESERVATION & AUDIT REPORT (%s) ===\n", r.GeneratedAt.Format(time.RFC3339))
	fmt.Printf("Listings: total=%d | active=%d | soft_deleted=%d\n", r.TotalListings, r.ActiveListings, r.SoftDeletedListings)
	fmt.Printf("Orders: total=%d | MasterOrders=%d | ServiceBookings=%d | RentalReservations=%d | LedgerEntries=%d\n",
		r.TotalOrders, r.TotalMasterOrders, r.TotalServiceBookings, r.TotalRentalReservations, r.TotalInventoryLedgerEntries)
	fmt.Printf("Order Listing Integrity: orphan_listing_refs=%d | soft_deleted_listing_refs=%d\n",
		r.OrphanOrderListings, r.OrdersOnSoftDeletedListings)

	fmt.Println("\n--- Listing Groups (Active + Soft-Deleted, All Types) ---")
	for _, g := range r.ListingGroups {
		fmt.Printf("  deleted=%v | type=%s | mode=%s | unit=%s | approval=%s | count=%d | negStock=%d | nullStock=%d | zeroStock=%d | badMoq=%d | zeroMax=%d | max<moq=%d | negPrice=%d | negReserved=%d | badStep=%d | badThreshold=%d\n",
			g.IsDeleted, g.ListingType, g.StockTrackingMode, g.PricingUnit, g.ApprovalStatus,
			g.Count, g.NegativeStock, g.NullStock, g.ZeroStock, g.InvalidMOQ,
			g.ZeroMaxOrderQty, g.MaxLessThanMOQ, g.NegativePrice, g.NegativeReserved, g.InvalidStep, g.InvalidThreshold)
	}

	fmt.Println("\n--- Preserved Listing Baseline Snapshots ---")
	for _, l := range r.Listings {
		maxStr := "<null>"
		if l.MaxOrderQuantity != nil {
			maxStr = fmt.Sprintf("%.2f", *l.MaxOrderQuantity)
		}
		availStr := "<null>"
		if l.AvailableStock != nil {
			availStr = fmt.Sprintf("%.2f", *l.AvailableStock)
		}
		threshStr := "<auto>"
		if l.LowStockThreshold != nil {
			threshStr = fmt.Sprintf("%.2f", *l.LowStockThreshold)
		}
		fmt.Printf("  %s | %q | deleted=%v | active=%v | type=%s | mode=%s | unit=%s | price=%.2f | moq=%.2f | max=%s | avail=%s | reserved=%.2f | step=%.2f | threshold=%s | ver=%d\n",
			l.ID, l.Title, l.IsDeleted, l.IsActive, l.ListingType, l.StockTrackingMode, l.PricingUnit,
			l.UnitPrice, l.MinOrderQuantity, maxStr, availStr, l.ReservedStock, l.QuantityStep, threshStr, l.StockVersion)
	}

	fmt.Println("\n--- Orders Status & stock_state Breakdown ---")
	for _, ob := range r.OrderBreakdown {
		fmt.Printf("  status=%-14s | stock_state=%-10s | count=%d | with_listing=%d | without_listing=%d\n",
			ob.Status, ob.StockState, ob.Count, ob.WithListing, ob.WithoutListing)
	}

	fmt.Println("\n--- PostgreSQL Check Constraints & Validation Status ---")
	for _, c := range r.Constraints {
		fmt.Printf("  %-26s | %-50s | validated=%v | %s\n",
			c.TableName, c.Name, c.Validated, c.Definition)
	}
}

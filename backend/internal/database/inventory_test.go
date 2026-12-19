package database

import (
	"context"
	"testing"

	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
)

func TestMemoryInventoryLedgerIdempotencyAndListing(t *testing.T) {
	store := NewMemoryStore()
	repo := store.Inventory()
	ctx := context.Background()

	listingID := uuid.New()
	vendorID := uuid.New()
	availBefore := 100.0
	availAfter := 90.0

	entry := &models.InventoryLedgerEntry{
		ListingID:         listingID,
		VendorID:          vendorID,
		ActorType:         "customer",
		ChangeType:        models.LedgerChangeOrderReserve,
		StockTrackingMode: models.StockModeTracked,
		Unit:              "piece",
		DeltaAvailable:    -10,
		DeltaReserved:     10,
		AvailableBefore:   &availBefore,
		AvailableAfter:    &availAfter,
		ReservedBefore:    0,
		ReservedAfter:     10,
		Reason:            "test reservation",
		IdempotencyKey:    "order-123-reserve",
	}

	if err := repo.AppendLedgerEntry(ctx, entry); err != nil {
		t.Fatalf("first append failed: %v", err)
	}
	// Duplicate idempotency key for same (listing_id, change_type) must be a no-op
	if err := repo.AppendLedgerEntry(ctx, entry); err != nil {
		t.Fatalf("idempotent append failed: %v", err)
	}

	list, err := repo.ListLedgerEntries(ctx, listingID, 10, 0)
	if err != nil {
		t.Fatalf("list failed: %v", err)
	}
	if len(list) != 1 {
		t.Fatalf("expected exactly 1 ledger entry after idempotent retry, got %d", len(list))
	}
	if list[0].DeltaAvailable != -10 || list[0].DeltaReserved != 10 {
		t.Fatalf("unexpected deltas: %+v", list[0])
	}
}

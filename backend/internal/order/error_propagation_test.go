package order_test

import (
	"context"
	"encoding/json"
	"errors"
	"testing"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/order"
	"github.com/google/uuid"
)

type failingInventoryRepo struct {
	database.InventoryRepository
	commitErr  error
	restoreErr error
}

func (f *failingInventoryRepo) CommitOrderStock(_ context.Context, _ uuid.UUID, _ string, _ *uuid.UUID, _ string) error {
	return f.commitErr
}

func (f *failingInventoryRepo) RestoreOrderStock(_ context.Context, _ uuid.UUID, _ string, _ *uuid.UUID, _, _, _ string) (bool, error) {
	return false, f.restoreErr
}

type failingPackageRepo struct {
	database.PackageRepository
	updateStageErr error
}

func (f *failingPackageRepo) UpdateOrderStageStatus(_ context.Context, _ uuid.UUID, _ string, _ *uuid.UUID, _ json.RawMessage) error {
	return f.updateStageErr
}

type failingOrderTestStore struct {
	database.Store
	invRepo database.InventoryRepository
	pkgRepo database.PackageRepository
}

func (s *failingOrderTestStore) Inventory() database.InventoryRepository {
	if s.invRepo != nil {
		return s.invRepo
	}
	return s.Store.Inventory()
}

func (s *failingOrderTestStore) Packages() database.PackageRepository {
	if s.pkgRepo != nil {
		return s.pkgRepo
	}
	return s.Store.Packages()
}

func (s *failingOrderTestStore) WithTx(ctx context.Context, fn func(tx database.Store) error) error {
	return s.Store.WithTx(ctx, func(tx database.Store) error {
		return fn(&failingOrderTestStore{
			Store:   tx,
			invRepo: s.invRepo,
			pkgRepo: s.pkgRepo,
		})
	})
}

func seedPendingOrderForErrorTest(t *testing.T, ctx context.Context, store database.Store) (custID, vendorID, orderID uuid.UUID) {
	t.Helper()
	custID = uuid.New()
	vendorID = uuid.New()
	catID := uuid.New()
	listingID := uuid.New()
	avail := 20.0

	if err := store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID: catID, Name: "ErrProp Cat", Slug: "errprop-" + catID.String()[:6], CategoryType: "direct_order", IsActive: true,
	}); err != nil {
		t.Fatalf("CreateCategory failed: %v", err)
	}
	if err := store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID: vendorID, BusinessName: "ErrProp Vendor", Status: "approved",
	}); err != nil {
		t.Fatalf("SaveGlobalVendorDraft failed: %v", err)
	}
	if err := store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID: listingID, VendorID: vendorID, CategoryID: catID, Title: "Test Item",
		ListingType: "direct_order", PricingUnit: "piece", UnitPrice: 100, FinalPrice: 100,
		MinOrderQuantity: 1, AvailableStock: &avail, StockTrackingMode: models.StockModeTracked,
		IsActive: true, ApprovalStatus: "approved",
	}); err != nil {
		t.Fatalf("CreateListing failed: %v", err)
	}

	svc := order.NewService(store)
	ord, err := svc.PlaceProductOrder(ctx, custID, &order.ProductOrderRequest{
		ListingID: listingID,
		Quantity:  2,
	})
	if err != nil {
		t.Fatalf("PlaceProductOrder failed: %v", err)
	}
	return custID, vendorID, ord.ID
}

func TestTransitionStatus_PropagatesStockCommitError(t *testing.T) {
	ctx := context.Background()
	base := database.NewMemoryStore()
	_, vendorID, orderID := seedPendingOrderForErrorTest(t, ctx, base)

	sentinel := errors.New("stock commit db failure")
	wrapped := &failingOrderTestStore{
		Store:   base,
		invRepo: &failingInventoryRepo{InventoryRepository: base.Inventory(), commitErr: sentinel},
	}

	svc := order.NewService(wrapped)
	err := svc.TransitionStatus(ctx, vendorID, "vendor", orderID, &order.TransitionStatusRequest{
		FromStatus: "pending",
		ToStatus:   "confirmed",
	})
	if !errors.Is(err, sentinel) {
		t.Fatalf("expected stock commit error %v to propagate, got %v", sentinel, err)
	}
}

func TestTransitionStatus_PropagatesStockRestoreError(t *testing.T) {
	ctx := context.Background()
	base := database.NewMemoryStore()
	_, vendorID, orderID := seedPendingOrderForErrorTest(t, ctx, base)

	sentinel := errors.New("stock restore db failure")
	wrapped := &failingOrderTestStore{
		Store:   base,
		invRepo: &failingInventoryRepo{InventoryRepository: base.Inventory(), restoreErr: sentinel},
	}

	svc := order.NewService(wrapped)
	err := svc.TransitionStatus(ctx, vendorID, "vendor", orderID, &order.TransitionStatusRequest{
		FromStatus: "pending",
		ToStatus:   "rejected",
		Reason:     "out of stock",
	})
	if !errors.Is(err, sentinel) {
		t.Fatalf("expected stock restore error %v to propagate, got %v", sentinel, err)
	}
}

func TestTransitionStatus_PropagatesStageSyncError(t *testing.T) {
	ctx := context.Background()
	base := database.NewMemoryStore()
	_, vendorID, orderID := seedPendingOrderForErrorTest(t, ctx, base)

	if err := base.Packages().CreateOrderStageInstances(ctx, []*models.OrderStageInstance{
		{
			ID:       uuid.New(),
			OrderID:  orderID,
			StageKey: "CONFIRMED",
			Status:   models.StageStatusPending,
		},
	}); err != nil {
		t.Fatalf("CreateOrderStageInstances failed: %v", err)
	}

	sentinel := errors.New("stage update db failure")
	wrapped := &failingOrderTestStore{
		Store:   base,
		pkgRepo: &failingPackageRepo{PackageRepository: base.Packages(), updateStageErr: sentinel},
	}

	svc := order.NewService(wrapped)
	err := svc.TransitionStatus(ctx, vendorID, "vendor", orderID, &order.TransitionStatusRequest{
		FromStatus: "pending",
		ToStatus:   "confirmed",
	})
	if !errors.Is(err, sentinel) {
		t.Fatalf("expected stage sync error %v to propagate, got %v", sentinel, err)
	}
}

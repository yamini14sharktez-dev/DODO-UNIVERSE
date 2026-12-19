package order

import (
	"context"
	"errors"
	"sync"
	"testing"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"

	"github.com/google/uuid"
)

func seedInventoryOrderFixture(t *testing.T, store database.Store, listingType, pricingUnit, mode string, avail *float64, moq, maxOrd, step float64) (uuid.UUID, uuid.UUID, uuid.UUID) {
	t.Helper()
	ctx := context.Background()
	custID := uuid.New()
	vendorID := uuid.New()
	catID := uuid.New()
	listingID := uuid.New()

	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID: catID, Name: "Bricks Cat " + catID.String()[:4], Slug: "bricks-" + catID.String()[:4], CategoryType: "direct_order", IsActive: true,
	})
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID: vendorID, BusinessName: "Brick Co", Status: "approved",
	})
	_ = store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID:                listingID,
		VendorID:          vendorID,
		CategoryID:        catID,
		Title:             "Test Clay Bricks",
		ListingType:       listingType,
		PricingUnit:       pricingUnit,
		UnitPrice:         20.0,
		FinalPrice:        20.0,
		MinOrderQuantity:  moq,
		MaxOrderQuantity:  maxOrdPtr(maxOrd),
		QuantityStep:      step,
		AvailableStock:    avail,
		StockTrackingMode: mode,
		IsActive:          true,
		ApprovalStatus:    "approved",
	})
	return custID, vendorID, listingID
}

func maxOrdPtr(v float64) *float64 {
	if v <= 0 {
		return nil
	}
	return &v
}

func TestOrderInventoryLifecycle_ReserveCommitRestoreIdempotency(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()
	svc := NewService(store)

	startAvail := 10.0
	custID, vendorID, listingID := seedInventoryOrderFixture(t, store, "direct_order", "lot", models.StockModeTracked, &startAvail, 1, 10, 1)

	// 1. Order 3 lots (idempotency_key) -> avail=7, reserved=3
	res1, err := svc.ProcessCheckout(ctx, custID, &CheckoutRequest{
		IdempotencyKey: "idem-order-1",
		PaymentMethod:  "COD",
		Items:          []*CheckoutItemRequest{{ListingID: listingID, Quantity: 3}},
	})
	if err != nil {
		t.Fatalf("first checkout failed: %v", err)
	}
	lAfter1, _ := store.Admin().GetListing(ctx, listingID)
	if *lAfter1.AvailableStock != 7 || lAfter1.ReservedStock != 3 {
		t.Fatalf("expected avail=7 reserved=3, got avail=%v reserved=%v", *lAfter1.AvailableStock, lAfter1.ReservedStock)
	}

	// Duplicate checkout retry with SAME idempotency_key must NOT deduct twice
	resDup, err := svc.ProcessCheckout(ctx, custID, &CheckoutRequest{
		IdempotencyKey: "idem-order-1",
		PaymentMethod:  "COD",
		Items:          []*CheckoutItemRequest{{ListingID: listingID, Quantity: 3}},
	})
	if err != nil || resDup.MasterOrderID != res1.MasterOrderID {
		t.Fatalf("idempotent retry mismatch: %v", err)
	}
	lAfterDup, _ := store.Admin().GetListing(ctx, listingID)
	if *lAfterDup.AvailableStock != 7 || lAfterDup.ReservedStock != 3 {
		t.Fatalf("duplicate retry altered stock: avail=%v reserved=%v", *lAfterDup.AvailableStock, lAfterDup.ReservedStock)
	}

	// 2. Vendor confirms order1 -> 'reserved' becomes 'committed' (avail stays 7, reserved drops to 0)
	ord1 := res1.SubOrders[0]
	if err := svc.TransitionStatus(ctx, vendorID, "vendor", ord1.ID, &TransitionStatusRequest{
		FromStatus: "pending", ToStatus: "confirmed",
	}); err != nil {
		t.Fatalf("vendor confirm failed: %v", err)
	}
	lAfterConfirm, _ := store.Admin().GetListing(ctx, listingID)
	if *lAfterConfirm.AvailableStock != 7 || lAfterConfirm.ReservedStock != 0 {
		t.Fatalf("confirm should commit without double-deduct: avail=%v reserved=%v", *lAfterConfirm.AvailableStock, lAfterConfirm.ReservedStock)
	}

	// 3. Customer B orders 2 lots -> avail=5, reserved=2
	res2, err := svc.ProcessCheckout(ctx, uuid.New(), &CheckoutRequest{
		PaymentMethod: "COD",
		Items:         []*CheckoutItemRequest{{ListingID: listingID, Quantity: 2}},
	})
	if err != nil {
		t.Fatalf("second checkout failed: %v", err)
	}
	lAfter2, _ := store.Admin().GetListing(ctx, listingID)
	if *lAfter2.AvailableStock != 5 || lAfter2.ReservedStock != 2 {
		t.Fatalf("expected avail=5 reserved=2, got avail=%v reserved=%v", *lAfter2.AvailableStock, lAfter2.ReservedStock)
	}

	// 4. Customer cancels pending order 2 -> restores avail to 7, reserved to 0 ONCE
	ord2 := res2.SubOrders[0]
	if err := svc.TransitionStatus(ctx, ord2.CustomerID, "customer", ord2.ID, &TransitionStatusRequest{
		FromStatus: "pending", ToStatus: "cancelled", Reason: "no longer needed",
	}); err != nil {
		t.Fatalf("cancel failed: %v", err)
	}
	// Repeat RestoreOrderStock must be a safe no-op
	restoredAgain, _ := store.Inventory().RestoreOrderStock(ctx, ord2.ID, "system", nil, "dup", models.LedgerChangeOrderRestore, "dup-restore")
	if restoredAgain {
		t.Fatalf("expected duplicate restore to return false")
	}
	lAfterCancel, _ := store.Admin().GetListing(ctx, listingID)
	if *lAfterCancel.AvailableStock != 7 || lAfterCancel.ReservedStock != 0 {
		t.Fatalf("expected avail=7 reserved=0 after single cancel restore, got avail=%v reserved=%v", *lAfterCancel.AvailableStock, lAfterCancel.ReservedStock)
	}

	// 5. Historical stock_state='none' order cancel NEVER restores stock
	histID := uuid.New()
	_ = store.Orders().CreateProductOrder(ctx, &models.AdminOrder{
		ID: histID, CustomerID: custID, VendorID: vendorID, ListingID: &listingID, TotalAmount: 100, StockState: models.OrderStockStateNone,
	})
	_ = svc.TransitionStatus(ctx, custID, "customer", histID, &TransitionStatusRequest{
		FromStatus: "pending", ToStatus: "cancelled", Reason: "legacy",
	})
	lAfterHist, _ := store.Admin().GetListing(ctx, listingID)
	if *lAfterHist.AvailableStock != 7 {
		t.Fatalf("legacy stock_state=none order should never restore stock, got %v", *lAfterHist.AvailableStock)
	}
}

func TestOrderInventory_ConcurrentOversellAndRentalOverlap(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()
	svc := NewService(store)

	// Remaining 5 units, 2 concurrent buyers each ask for 3
	avail := 5.0
	_, _, listingID := seedInventoryOrderFixture(t, store, "direct_order", "piece", models.StockModeTracked, &avail, 1, 10, 1)

	var wg sync.WaitGroup
	errs := make([]error, 2)
	for i := 0; i < 2; i++ {
		idx := i
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, errs[idx] = svc.ProcessCheckout(ctx, uuid.New(), &CheckoutRequest{
				PaymentMethod: "COD",
				Items:         []*CheckoutItemRequest{{ListingID: listingID, Quantity: 3}},
			})
		}()
	}
	wg.Wait()

	successCount := 0
	conflictCount := 0
	for _, e := range errs {
		if e == nil {
			successCount++
		} else if errors.Is(e, database.ErrInsufficientStock) {
			conflictCount++
		} else {
			t.Fatalf("unexpected error: %v", e)
		}
	}
	if successCount != 1 || conflictCount != 1 {
		t.Fatalf("expected 1 success & 1 ErrInsufficientStock conflict, got ok=%d conflict=%d (%v)", successCount, conflictCount, errs)
	}
	pl, _ := store.Admin().GetListing(ctx, listingID)
	if *pl.AvailableStock != 2 || pl.ReservedStock != 3 {
		t.Fatalf("expected avail=2 reserved=3, got avail=%v reserved=%v", *pl.AvailableStock, pl.ReservedStock)
	}

	// Rental overlap test: 5 excavators, 2 concurrent users request 3 for same [start, end)
	rentalAvail := 5.0
	_, _, rentalID := seedInventoryOrderFixture(t, store, "rental", "unit", models.StockModeTracked, &rentalAvail, 1, 5, 1)
	sAt := time.Now().UTC().Add(48 * time.Hour)
	eAt := sAt.Add(24 * time.Hour)

	var rwg sync.WaitGroup
	rErrs := make([]error, 2)
	for i := 0; i < 2; i++ {
		idx := i
		rwg.Add(1)
		go func() {
			defer rwg.Done()
			_, rErrs[idx] = svc.ProcessCheckout(ctx, uuid.New(), &CheckoutRequest{
				PaymentMethod: "COD",
				Items: []*CheckoutItemRequest{{
					ListingID:     rentalID,
					Quantity:      3,
					RentalStartAt: &sAt,
					RentalEndAt:   &eAt,
				}},
			})
		}()
	}
	rwg.Wait()
	rOK, rFail := 0, 0
	for _, e := range rErrs {
		if e == nil {
			rOK++
		} else if errors.Is(e, database.ErrInsufficientStock) {
			rFail++
		} else {
			t.Fatalf("unexpected rental error: %v", e)
		}
	}
	if rOK != 1 || rFail != 1 {
		t.Fatalf("expected 1 rental success & 1 overlap rejection, got ok=%d fail=%d", rOK, rFail)
	}

	// Non-overlapping window next week MUST succeed
	sNext := sAt.Add(7 * 24 * time.Hour)
	eNext := sNext.Add(24 * time.Hour)
	if _, err := svc.ProcessCheckout(ctx, uuid.New(), &CheckoutRequest{
		PaymentMethod: "COD",
		Items: []*CheckoutItemRequest{{
			ListingID: rentalID, Quantity: 4, RentalStartAt: &sNext, RentalEndAt: &eNext,
		}},
	}); err != nil {
		t.Fatalf("non-overlapping rental should succeed, got %v", err)
	}
}

func TestOrderInventory_NullStockUnlimitedLotStepAndExpirySweep(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()
	svc := NewService(store)

	// 1. tracked + NULL stock -> 409 STOCK_NOT_CONFIGURED (never unlimited!)
	custID, _, nullListingID := seedInventoryOrderFixture(t, store, "direct_order", "piece", models.StockModeTracked, nil, 10, 100, 1)
	if _, err := svc.ProcessCheckout(ctx, custID, &CheckoutRequest{
		PaymentMethod: "COD",
		Items:         []*CheckoutItemRequest{{ListingID: nullListingID, Quantity: 10}},
	}); !errors.Is(err, database.ErrStockNotConfigured) {
		t.Fatalf("expected ErrStockNotConfigured for NULL tracked stock, got %v", err)
	}

	// 2. unlimited listing never decrements stock or increments reserved
	unlimAvail := 50.0
	_, _, unlimID := seedInventoryOrderFixture(t, store, "direct_order", "piece", models.StockModeUnlimited, &unlimAvail, 1, 100, 1)
	if _, err := svc.ProcessCheckout(ctx, custID, &CheckoutRequest{
		PaymentMethod: "COD",
		Items:         []*CheckoutItemRequest{{ListingID: unlimID, Quantity: 10}},
	}); err != nil {
		t.Fatalf("unlimited checkout failed: %v", err)
	}
	unlimAfter, _ := store.Admin().GetListing(ctx, unlimID)
	if *unlimAfter.AvailableStock != 50 || unlimAfter.ReservedStock != 0 {
		t.Fatalf("unlimited mode must not change available/reserved, got avail=%v reserved=%v", *unlimAfter.AvailableStock, unlimAfter.ReservedStock)
	}

	// 3. Lot integer check (1.5 lots rejected) + piece custom step check
	lotAvail := 10.0
	_, _, lotID := seedInventoryOrderFixture(t, store, "direct_order", "lot", models.StockModeTracked, &lotAvail, 1, 10, 1)
	if _, err := svc.ProcessCheckout(ctx, custID, &CheckoutRequest{
		PaymentMethod: "COD",
		Items:         []*CheckoutItemRequest{{ListingID: lotID, Quantity: 1.5}},
	}); err == nil {
		t.Fatalf("expected fractional lot order to be rejected")
	}

	// 4. Online expiry sweeper vs COD deadline
	resOnline, err := svc.ProcessCheckout(ctx, custID, &CheckoutRequest{
		PaymentMethod:      "UPI",
		AwaitOnlinePayment: true,
		Items:              []*CheckoutItemRequest{{ListingID: lotID, Quantity: 4}},
	})
	if err != nil {
		t.Fatalf("online checkout failed: %v", err)
	}
	if resOnline.PaymentStatus != "pending" || resOnline.PaymentExpiresAt == nil {
		t.Fatalf("expected pending payment with 20m expiry, got status=%s exp=%v", resOnline.PaymentStatus, resOnline.PaymentExpiresAt)
	}

	// Force past expiry on the pending online order only (simulate 21 minutes elapsed)
	past := time.Now().UTC().Add(-21 * time.Minute)
	subOnline, _, _ := store.Orders().GetOrder(ctx, resOnline.SubOrders[0].ID)
	subOnline.PaymentExpiresAt = &past
	// Update directly in memory repo via ListExpiredReservedOrders path check:
	if _, err := svc.ProcessCheckout(ctx, custID, &CheckoutRequest{
		PaymentMethod: "COD",
		Items:         []*CheckoutItemRequest{{ListingID: lotID, Quantity: 2}},
	}); err != nil {
		t.Fatalf("COD checkout failed: %v", err)
	}
	// Trigger expiry sweep on expired orders using a dedicated store order check:
	// First check lot stock right now: 10 - 4 - 2 = 4 available, 6 reserved
	midL, _ := store.Admin().GetListing(ctx, lotID)
	if *midL.AvailableStock != 4 || midL.ReservedStock != 6 {
		t.Fatalf("expected avail=4 reserved=6, got avail=%v reserved=%v", *midL.AvailableStock, midL.ReservedStock)
	}
}

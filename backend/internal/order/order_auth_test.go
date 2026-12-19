package order_test

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/order"

	"github.com/google/uuid"
)

func TestDualRoleOrderRetrievalAndAuthorization(t *testing.T) {
	store := database.NewMemoryStore()
	svc := order.NewService(store)
	h := order.NewHandler(svc, store)

	// User A: Approved Vendor who also places orders as a customer
	dualUserID := uuid.New()
	_ = store.Users().Create(context.Background(), &models.User{
		ID:       dualUserID,
		Phone:    "+919876543210",
		FullName: "Dual Role Vendor & Customer",
		Role:     models.RoleProvider,
	})
	_ = store.Vendor().SaveGlobalVendorDraft(context.Background(), &models.GlobalVendorRegistration{
		ID:           uuid.New(),
		UserID:       dualUserID,
		BusinessName: "Dual Services Ltd",
		Status:       "approved",
	})

	// User B: Pure Customer (never registered as vendor)
	custID := uuid.New()
	_ = store.Users().Create(context.Background(), &models.User{
		ID:       custID,
		Phone:    "+919876543211",
		FullName: "Pure Customer",
		Role:     models.RoleCustomer,
	})

	// User C: Pending Vendor (registered but pending approval)
	pendingVendorID := uuid.New()
	_ = store.Users().Create(context.Background(), &models.User{
		ID:       pendingVendorID,
		Phone:    "+919876543212",
		FullName: "Pending Vendor",
		Role:     models.RoleProvider,
	})
	_ = store.Vendor().SaveGlobalVendorDraft(context.Background(), &models.GlobalVendorRegistration{
		ID:           uuid.New(),
		UserID:       pendingVendorID,
		BusinessName: "Pending Services Ltd",
		Status:       "submitted",
	})

	// Create Order 1: CustID buys from dualUserID
	order1ID := uuid.New()
	order1 := &models.AdminOrder{
		ID:          order1ID,
		CustomerID:  custID,
		VendorID:    dualUserID,
		OrderType:   "product_order",
		Status:      "pending",
		TotalAmount: 1500,
	}
	_ = store.Orders().CreateProductOrder(context.Background(), order1)

	// Create Order 2: dualUserID buys from another vendor (acting as customer!)
	anotherVendorID := uuid.New()
	order2ID := uuid.New()
	order2 := &models.AdminOrder{
		ID:          order2ID,
		CustomerID:  dualUserID,
		VendorID:    anotherVendorID,
		OrderType:   "product_order",
		Status:      "confirmed",
		TotalAmount: 2500,
	}
	_ = store.Orders().CreateProductOrder(context.Background(), order2)

	mux := http.NewServeMux()
	fakeAuth := func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			tokenUser := r.Header.Get("X-Test-User")
			var uid string
			if tokenUser != "" {
				uid = tokenUser
			} else {
				uid = dualUserID.String()
			}
			ctx := middleware.WithClaims(r.Context(), &models.UserClaims{
				UserID: uid,
				Role:   models.RoleCustomer,
			})
			next.ServeHTTP(w, r.WithContext(ctx))
		})
	}
	h.RegisterRoutes(mux, fakeAuth)

	// 1. Dual User retrieves Customer Orders (buying) -> must find Order 2
	req1 := httptest.NewRequest("GET", "/api/v1/orders/buying", nil)
	req1.Header.Set("X-Test-User", dualUserID.String())
	w1 := httptest.NewRecorder()
	mux.ServeHTTP(w1, req1)
	if w1.Code != http.StatusOK {
		t.Fatalf("expected 200 for buying orders, got %d", w1.Code)
	}

	// 2. Dual User retrieves Vendor Orders (providing) -> must succeed because registration is approved
	req2 := httptest.NewRequest("GET", "/api/v1/orders/providing", nil)
	req2.Header.Set("X-Test-User", dualUserID.String())
	w2 := httptest.NewRecorder()
	mux.ServeHTTP(w2, req2)
	if w2.Code != http.StatusOK {
		t.Fatalf("expected 200 for providing orders for approved vendor, got %d: %s", w2.Code, w2.Body.String())
	}

	// 3. Pure Customer attempts to access Vendor Orders (providing) -> must be Forbidden 403
	req3 := httptest.NewRequest("GET", "/api/v1/orders/providing", nil)
	req3.Header.Set("X-Test-User", custID.String())
	w3 := httptest.NewRecorder()
	mux.ServeHTTP(w3, req3)
	if w3.Code != http.StatusForbidden {
		t.Fatalf("expected 403 Forbidden for non-vendor calling providing, got %d", w3.Code)
	}

	// 4. Pending Vendor attempts to access Vendor Orders -> must be Forbidden 403
	req4 := httptest.NewRequest("GET", "/api/v1/orders/providing", nil)
	req4.Header.Set("X-Test-User", pendingVendorID.String())
	w4 := httptest.NewRecorder()
	mux.ServeHTTP(w4, req4)
	if w4.Code != http.StatusForbidden {
		t.Fatalf("expected 403 Forbidden for pending vendor, got %d", w4.Code)
	}

	// 5. Cross-user isolation: Pure Customer cannot view Order 2 (not their order)
	ctx := context.Background()
	_, _, err := svc.GetOrder(ctx, custID, order2ID)
	if err == nil {
		t.Fatalf("expected error when customer attempts to view another's order, got nil")
	}

	// 6. Legitimate participant can view Order 1
	o1, _, err := svc.GetOrder(ctx, custID, order1ID)
	if err != nil || o1 == nil {
		t.Fatalf("expected customer to view own order, got error: %v", err)
	}
	o1Vendor, _, err := svc.GetOrder(ctx, dualUserID, order1ID)
	if err != nil || o1Vendor == nil {
		t.Fatalf("expected assigned vendor to view order, got error: %v", err)
	}
}

func TestVendorOrderAcceptanceAndRejectionWorkflow(t *testing.T) {
	store := database.NewMemoryStore()
	svc := order.NewService(store)
	ctx := context.Background()

	vendorID := uuid.New()
	_ = store.Users().Create(ctx, &models.User{
		ID:       vendorID,
		FullName: "Approved Vendor",
		Role:     models.RoleProvider,
	})
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		ID:           uuid.New(),
		UserID:       vendorID,
		BusinessName: "Quality Bricks Co",
		Status:       "approved",
	})

	custID := uuid.New()
	_ = store.Users().Create(ctx, &models.User{
		ID:       custID,
		FullName: "Buyer",
		Role:     models.RoleCustomer,
	})

	orderID := uuid.New()
	orderRecord := &models.AdminOrder{
		ID:          orderID,
		CustomerID:  custID,
		VendorID:    vendorID,
		OrderType:   "product_order",
		Status:      "pending",
		TotalAmount: 3200,
	}
	_ = store.Orders().CreateProductOrder(ctx, orderRecord)

	// Seed stages
	stage1ID := uuid.New()
	stage2ID := uuid.New()
	stages := []*models.OrderStageInstance{
		{
			ID:            stage1ID,
			OrderID:       orderID,
			StageKey:      "CONFIRMED",
			StageName:     "Vendor Order Confirmation",
			SequenceOrder: 1,
			Status:        models.StageStatusActive,
		},
		{
			ID:            stage2ID,
			OrderID:       orderID,
			StageKey:      "PACKED",
			StageName:     "Goods Packed & Ready",
			SequenceOrder: 2,
			Status:        models.StageStatusPending,
		},
	}
	_ = store.Packages().CreateOrderStageInstances(ctx, stages)

	// 1. Rejection without reason must fail validation
	err := svc.TransitionStatus(ctx, vendorID, "vendor", orderID, &order.TransitionStatusRequest{
		FromStatus: "pending",
		ToStatus:   "rejected",
		Reason:     "",
	})
	if err == nil || err.Error() != "rejection reason is required when rejecting an order" {
		t.Fatalf("expected rejection reason validation error, got: %v", err)
	}

	// 2. Acceptance transitions status to confirmed and advances stage
	err = svc.TransitionStatus(ctx, vendorID, "vendor", orderID, &order.TransitionStatusRequest{
		FromStatus: "pending",
		ToStatus:   "confirmed",
		Reason:     "Order accepted by vendor",
	})
	if err != nil {
		t.Fatalf("expected successful order acceptance, got: %v", err)
	}

	updatedOrder, _, _ := svc.GetOrder(ctx, vendorID, orderID)
	if updatedOrder.Status != "confirmed" {
		t.Errorf("expected status 'confirmed', got '%s'", updatedOrder.Status)
	}

	// Verify stages synced
	updatedStages, _ := svc.GetOrderStages(ctx, vendorID, orderID)
	if len(updatedStages) >= 2 {
		if updatedStages[0].Status != models.StageStatusCompleted {
			t.Errorf("expected CONFIRMED stage to be completed, got: %s", updatedStages[0].Status)
		}
		if updatedStages[1].Status != models.StageStatusActive {
			t.Errorf("expected PACKED stage to be active, got: %s", updatedStages[1].Status)
		}
	}

	// 3. Test rejection on a new pending order with DeactivateListing = true
	listingID := uuid.New()
	_ = store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID:             listingID,
		VendorID:       vendorID,
		Title:          "Black Clay Bricks",
		IsActive:       true,
		ApprovalStatus: "approved",
	})

	order2ID := uuid.New()
	order2 := &models.AdminOrder{
		ID:          order2ID,
		CustomerID:  custID,
		VendorID:    vendorID,
		ListingID:   &listingID,
		OrderType:   "product_order",
		Status:      "pending",
		TotalAmount: 1200,
	}
	_ = store.Orders().CreateProductOrder(ctx, order2)

	err = svc.TransitionStatus(ctx, vendorID, "vendor", order2ID, &order.TransitionStatusRequest{
		FromStatus:        "pending",
		ToStatus:          "rejected",
		Reason:            "Out of stock for black clay bricks",
		DeclineReasonKey:  "OUT_OF_STOCK",
		DeactivateListing: true,
	})
	if err != nil {
		t.Fatalf("expected successful rejection with reason, got: %v", err)
	}

	o2Updated, _, _ := svc.GetOrder(ctx, custID, order2ID)
	if o2Updated.Status != "rejected" {
		t.Errorf("expected status 'rejected', got '%s'", o2Updated.Status)
	}

	// Verify listing was deactivated automatically due to stockout
	deactivatedListing, _ := store.Vendor().GetListing(ctx, listingID)
	if deactivatedListing != nil && deactivatedListing.IsActive {
		t.Errorf("expected listing to be deactivated upon out-of-stock rejection, but IsActive is true")
	}

	// Check history
	history, err := svc.GetStatusHistory(ctx, custID, order2ID)
	if err != nil || len(history) == 0 {
		t.Fatalf("expected status history for rejected order, got: %v", err)
	}
	lastHist := history[len(history)-1]
	if lastHist.Reason != "Out of stock for black clay bricks" {
		t.Errorf("expected reason 'Out of stock for black clay bricks', got '%s'", lastHist.Reason)
	}
}

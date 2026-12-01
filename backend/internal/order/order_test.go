package order_test

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/order"

	"github.com/google/uuid"
)

func setupOrderTest(t *testing.T) (*order.Handler, database.Store, uuid.UUID, uuid.UUID, *models.ProductListing) {
	store := database.NewMemoryStore()
	svc := order.NewService(store)
	h := order.NewHandler(svc)

	custID := uuid.New()
	cust := &models.User{
		ID:                     custID,
		Phone:                  "+919876543201",
		FullName:               "Test Customer",
		Role:                   models.RoleCustomer,
		IsRegistrationComplete: true,
	}
	_ = store.Users().Create(context.Background(), cust)

	vendorID := uuid.New()
	vendor := &models.User{
		ID:                     vendorID,
		Phone:                  "+919876543202",
		FullName:               "Test Vendor Pro",
		Role:                   models.RoleProvider,
		IsRegistrationComplete: true,
	}
	_ = store.Users().Create(context.Background(), vendor)

	catID := uuid.New()
	cat := &models.ServiceCategory{
		ID:           catID,
		Name:         "Plumbing Services",
		Slug:         "plumbing-services",
		CategoryType: "bookable_service",
		IsActive:     true,
	}
	_ = store.Admin().CreateCategory(context.Background(), cat)

	_ = store.Vendor().SaveGlobalVendorDraft(context.Background(), &models.GlobalVendorRegistration{
		ID:           uuid.New(),
		UserID:       vendorID,
		BusinessName: "Test Vendor Pro",
		Status:       "approved",
	})

	listing := &models.ProductListing{
		ID:                uuid.New(),
		VendorID:          vendorID,
		CategoryID:        catID,
		Title:             "Pipe Repair Service",
		ListingType:       "service",
		UnitPrice:         500.0,
		PricingUnit:       "hr",
		MinOrderQuantity:  1.0,
		HasTransportation: false,
		IsActive:          true,
	}
	_ = store.Vendor().CreateListing(context.Background(), listing)

	return h, store, custID, vendorID, listing
}

func authMiddleware(userID uuid.UUID, role models.UserRole) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			ctx := middleware.WithClaims(r.Context(), &models.UserClaims{
				UserID: userID.String(),
				Role:   role,
			})
			next.ServeHTTP(w, r.WithContext(ctx))
		})
	}
}

func TestOrder_ProductOrderPlacement(t *testing.T) {
	h, store, custID, vendorID, listing := setupOrderTest(t)
	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(custID, models.RoleCustomer))

	// Attempt order below MOQ (MOQ = 1.0, quantity = 0.5)
	invalidReq := map[string]interface{}{
		"vendor_id":        vendorID.String(),
		"listing_id":       listing.ID.String(),
		"quantity":         0.5,
		"delivery_address": "45 Green Park, Hyderabad",
	}
	bodyBytes, _ := json.Marshal(invalidReq)
	req := httptest.NewRequest(http.MethodPost, "/api/v1/orders/product", bytes.NewReader(bodyBytes))
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for order below MOQ, got %d: %s", w.Code, w.Body.String())
	}

	// Valid order
	validReq := map[string]interface{}{
		"vendor_id":        vendorID.String(),
		"listing_id":       listing.ID.String(),
		"quantity":         3.0,
		"delivery_address": "45 Green Park, Hyderabad",
	}
	bodyBytes, _ = json.Marshal(validReq)
	req = httptest.NewRequest(http.MethodPost, "/api/v1/orders/product", bytes.NewReader(bodyBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusCreated {
		t.Fatalf("expected 201 for valid order, got %d: %s", w.Code, w.Body.String())
	}

	// Verify order totals
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	data := resp["data"].(map[string]interface{})
	if data["total_amount"].(float64) != 1500.0 { // 3 * 500
		t.Fatalf("expected total amount 1500.0, got %v", data["total_amount"])
	}

	// Check append-only status history in database
	orderID, _ := uuid.Parse(data["id"].(string))
	history, err := store.Orders().GetStatusHistory(context.Background(), orderID)
	if err != nil || len(history) == 0 {
		t.Fatalf("expected status history record, got %v", err)
	}
	if history[0].NewStatus != "pending" {
		t.Fatalf("expected initial status history to be 'pending', got %s", history[0].NewStatus)
	}
}

func TestOrder_ServiceAppointment_And_Conflict(t *testing.T) {
	h, _, custID, vendorID, listing := setupOrderTest(t)
	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(custID, models.RoleCustomer))

	startTime := time.Now().UTC().Add(24 * time.Hour).Truncate(time.Hour)
	endTime := startTime.Add(2 * time.Hour)

	bookingReq := map[string]interface{}{
		"vendor_id":        vendorID.String(),
		"listing_id":       listing.ID.String(),
		"start_at":         startTime.Format(time.RFC3339),
		"end_at":           endTime.Format(time.RFC3339),
		"service_location": "Flat 302, Lakeview Apts, Hyderabad",
	}
	bodyBytes, _ := json.Marshal(bookingReq)

	// 1. First booking succeeds
	req := httptest.NewRequest(http.MethodPost, "/api/v1/orders/booking", bytes.NewReader(bodyBytes))
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusCreated {
		t.Fatalf("expected 201 for service booking, got %d: %s", w.Code, w.Body.String())
	}

	// 2. Second booking overlapping the exact same vendor and slot -> Must return 409 Conflict
	cust2ID := uuid.New()
	mux2 := http.NewServeMux()
	h.RegisterRoutes(mux2, authMiddleware(cust2ID, models.RoleCustomer))

	req2 := httptest.NewRequest(http.MethodPost, "/api/v1/orders/booking", bytes.NewReader(bodyBytes))
	w2 := httptest.NewRecorder()
	mux2.ServeHTTP(w2, req2)
	if w2.Code != http.StatusConflict {
		t.Fatalf("expected 409 Conflict for overlapping slot, got %d: %s", w2.Code, w2.Body.String())
	}
}

func TestOrder_StatusTransition_StateCheck(t *testing.T) {
	h, _, custID, vendorID, listing := setupOrderTest(t)
	muxCust := http.NewServeMux()
	h.RegisterRoutes(muxCust, authMiddleware(custID, models.RoleCustomer))

	muxVendor := http.NewServeMux()
	h.RegisterRoutes(muxVendor, authMiddleware(vendorID, models.RoleProvider))

	// 1. Create order
	validReq := map[string]interface{}{
		"vendor_id":        vendorID.String(),
		"listing_id":       listing.ID.String(),
		"quantity":         1.0,
		"delivery_address": "45 Green Park",
	}
	bodyBytes, _ := json.Marshal(validReq)
	req := httptest.NewRequest(http.MethodPost, "/api/v1/orders/product", bytes.NewReader(bodyBytes))
	w := httptest.NewRecorder()
	muxCust.ServeHTTP(w, req)
	if w.Code != http.StatusCreated {
		t.Fatalf("expected 201 on order creation, got %d: %s", w.Code, w.Body.String())
	}
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	orderID := resp["data"].(map[string]interface{})["id"].(string)

	// 2. Vendor confirms order
	confirmReq := map[string]interface{}{
		"from_status": "pending",
		"to_status":   "confirmed",
		"reason":      "Confirmed by vendor",
	}
	bodyBytes, _ = json.Marshal(confirmReq)
	req = httptest.NewRequest(http.MethodPost, "/api/v1/orders/"+orderID+"/status", bytes.NewReader(bodyBytes))
	w = httptest.NewRecorder()
	muxVendor.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on valid confirmation, got %d: %s", w.Code, w.Body.String())
	}

	// 3. Customer tries illegal transition to 'completed' -> Must fail
	illegalReq := map[string]interface{}{
		"from_status": "confirmed",
		"to_status":   "completed",
		"reason":      "Trying to jump state",
	}
	bodyBytes, _ = json.Marshal(illegalReq)
	req = httptest.NewRequest(http.MethodPost, "/api/v1/orders/"+orderID+"/status", bytes.NewReader(bodyBytes))
	w = httptest.NewRecorder()
	muxCust.ServeHTTP(w, req)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 on illegal status transition, got %d: %s", w.Code, w.Body.String())
	}
}

func TestOrder_SuspendedOrRejectedVendor_Blocked(t *testing.T) {
	h, store, custID, vendorID, listing := setupOrderTest(t)
	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(custID, models.RoleCustomer))

	// Suspend the vendor
	_ = store.Vendor().SaveGlobalVendorDraft(context.Background(), &models.GlobalVendorRegistration{
		ID:           uuid.New(),
		UserID:       vendorID,
		BusinessName: "Test Vendor Pro",
		Status:       "suspended",
	})

	orderReq := map[string]interface{}{
		"vendor_id":        vendorID.String(),
		"listing_id":       listing.ID.String(),
		"quantity":         2.0,
		"delivery_address": "45 Green Park, Hyderabad",
	}
	bodyBytes, _ := json.Marshal(orderReq)
	req := httptest.NewRequest(http.MethodPost, "/api/v1/orders/product", bytes.NewReader(bodyBytes))
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when ordering from suspended vendor, got %d: %s", w.Code, w.Body.String())
	}
}

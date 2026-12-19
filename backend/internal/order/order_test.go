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

func TestOrderNotificationMetadata(t *testing.T) {
	orderID := uuid.New()
	masterID := uuid.New()

	raw := order.OrderNotificationMetadata(orderID, &masterID, "customer")
	var decoded map[string]string
	if err := json.Unmarshal(raw, &decoded); err != nil {
		t.Fatalf("failed to unmarshal metadata: %v", err)
	}
	if decoded["order_id"] != orderID.String() {
		t.Fatalf("expected order_id %s, got %s", orderID.String(), decoded["order_id"])
	}
	if decoded["master_order_id"] != masterID.String() {
		t.Fatalf("expected master_order_id %s, got %s", masterID.String(), decoded["master_order_id"])
	}
	if decoded["recipient_role"] != "customer" {
		t.Fatalf("expected recipient_role customer, got %s", decoded["recipient_role"])
	}

	rawNoMaster := order.OrderNotificationMetadata(orderID, nil, "vendor")
	var decodedNoMaster map[string]string
	if err := json.Unmarshal(rawNoMaster, &decodedNoMaster); err != nil {
		t.Fatalf("failed to unmarshal metadata without master: %v", err)
	}
	if _, exists := decodedNoMaster["master_order_id"]; exists {
		t.Fatalf("did not expect master_order_id when nil")
	}
	if decodedNoMaster["recipient_role"] != "vendor" {
		t.Fatalf("expected recipient_role vendor, got %s", decodedNoMaster["recipient_role"])
	}
}

func TestOrder_InactiveMainService_Blocked(t *testing.T) {
	h, store, custID, vendorID, listing := setupOrderTest(t)
	ctx := context.Background()

	rootID := uuid.New()
	subID := listing.CategoryID
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:           rootID,
		Name:         "Construction",
		Slug:         "construction-inactive-test-" + rootID.String()[:8],
		IsActive:     false,
		CategoryType: "container",
	})
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:            subID,
		ParentID:      &rootID,
		Name:          "Red Bricks",
		Slug:          "red-bricks-inactive-test-" + subID.String()[:8],
		IsActive:      true,
		CategoryType:  "direct_order",
		AllowListings: true,
	})

	active, err := store.Vendor().IsCategoryChainActive(ctx, subID)
	if err != nil {
		t.Fatalf("unexpected error checking category chain: %v", err)
	}
	if active {
		t.Fatalf("expected inactive root Main Service to mark chain inactive")
	}

	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(custID, models.RoleCustomer))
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
		t.Fatalf("expected 400 when Main Service is inactive, got %d: %s", w.Code, w.Body.String())
	}
}

func TestOrder_CustomerOrdersAndDetails_HonestMetadata(t *testing.T) {
	h, store, custID, vendorID, listing := setupOrderTest(t)
	ctx := context.Background()

	// Set registered business name & product images on existing test fixtures.
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:       vendorID,
		Status:       "approved",
		LegalName:    "Yamini Legal",
		BusinessName: "Yamini Traders",
	})
	listing.Images = []string{"https://cdn.example/bricks-primary.jpg"}
	listing.PricingUnit = "piece"
	listing.UnitPrice = 12.50
	_ = store.Admin().UpdateListing(ctx, listing.ID, listing)

	flyAshStock := 1000.0
	listing2 := &models.ProductListing{
		ID:               uuid.New(),
		VendorID:         vendorID,
		VendorName:       "Yamini Traders",
		CategoryID:       listing.CategoryID,
		Title:            "Fly Ash Bricks",
		ListingType:      "direct_order",
		UnitPrice:        9.00,
		FinalPrice:       9.00,
		PricingUnit:      "piece",
		MinOrderQuantity: 10,
		AvailableStock:   &flyAshStock,
		Images:           []string{"https://cdn.example/fly-ash.jpg"},
		IsActive:         true,
		ApprovalStatus:   "approved",
	}
	_ = store.Admin().CreateListing(ctx, listing2)

	// Checkout 2 items from the same vendor using UPI.
	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(custID, models.RoleCustomer))
	checkoutPayload := map[string]interface{}{
		"payment_method": "UPI",
		"customer_notes": "Unload near gate",
		"delivery_address": map[string]interface{}{
			"full_address": "Plot 42, Madhapur, Hyderabad",
			"city":         "Hyderabad",
			"postal_code":  "500081",
		},
		"items": []map[string]interface{}{
			{"listing_id": listing.ID.String(), "quantity": 100.0},
			{"listing_id": listing2.ID.String(), "quantity": 50.0},
		},
	}
	cBytes, _ := json.Marshal(checkoutPayload)
	cReq := httptest.NewRequest(http.MethodPost, "/api/v1/orders/checkout", bytes.NewReader(cBytes))
	cRec := httptest.NewRecorder()
	mux.ServeHTTP(cRec, cReq)
	if cRec.Code != http.StatusCreated {
		t.Fatalf("expected 201 checkout, got %d: %s", cRec.Code, cRec.Body.String())
	}

	// List customer orders and verify business name, image, selected payment_method, and honest unverified payment_status.
	lReq := httptest.NewRequest(http.MethodGet, "/api/v1/orders/buying", nil)
	lRec := httptest.NewRecorder()
	mux.ServeHTTP(lRec, lReq)
	if lRec.Code != http.StatusOK {
		t.Fatalf("expected 200 buying orders, got %d: %s", lRec.Code, lRec.Body.String())
	}
	var listWrap struct {
		Data []*models.AdminOrder `json:"data"`
	}
	if err := json.Unmarshal(lRec.Body.Bytes(), &listWrap); err != nil {
		t.Fatalf("unmarshal orders: %v", err)
	}
	if len(listWrap.Data) == 0 {
		t.Fatalf("expected at least 1 order")
	}
	gotOrder := listWrap.Data[0]
	if gotOrder.VendorBusinessName != "Yamini Traders" || gotOrder.VendorName != "Yamini Traders" {
		t.Fatalf("expected business name 'Yamini Traders', got name=%q biz=%q", gotOrder.VendorName, gotOrder.VendorBusinessName)
	}
	if gotOrder.ListingImage != "https://cdn.example/bricks-primary.jpg" {
		t.Fatalf("expected primary image URL, got %q", gotOrder.ListingImage)
	}
	if gotOrder.PaymentMethod != "UPI" {
		t.Fatalf("expected persisted PaymentMethod='UPI', got %q", gotOrder.PaymentMethod)
	}
	if gotOrder.PaymentVerified || gotOrder.PaymentStatus != "not_recorded" || gotOrder.PaidAmount != 0 {
		t.Fatalf("expected PaymentVerified=false & PaymentStatus='not_recorded' without payment_records, got verified=%v status=%q paid=%.2f",
			gotOrder.PaymentVerified, gotOrder.PaymentStatus, gotOrder.PaidAmount)
	}

	var snapMap map[string]interface{}
	if err := json.Unmarshal(gotOrder.ConfigurationSnapshot, &snapMap); err != nil {
		t.Fatalf("unmarshal snapshot: %v", err)
	}
	snapItems, ok := snapMap["items"].([]interface{})
	if !ok || len(snapItems) != 2 {
		t.Fatalf("expected 2 items in configuration_snapshot.items, got %v", snapMap["items"])
	}
	if _, hasHardcodedPaid := snapMap["payment_status"]; hasHardcodedPaid {
		t.Fatalf("configuration_snapshot must not hardcode unverified payment_status=paid")
	}

	// Book a service appointment and verify list API includes Booking and vendor rejection syncs safely.
	start := time.Now().UTC().Add(4 * time.Hour).Truncate(time.Hour)
	end := start.Add(1 * time.Hour)
	bBytes, _ := json.Marshal(map[string]interface{}{
		"listing_id":      listing.ID.String(),
		"service_date":    start.Format("2006-01-02"),
		"timezone":        "Asia/Kolkata",
		"start_at":        start.Format(time.RFC3339),
		"end_at":          end.Format(time.RFC3339),
		"service_address": map[string]string{"full_address": "Flat 202, KPHB, Hyderabad"},
	})
	bReq := httptest.NewRequest(http.MethodPost, "/api/v1/orders/booking", bytes.NewReader(bBytes))
	bRec := httptest.NewRecorder()
	mux.ServeHTTP(bRec, bReq)
	if bRec.Code != http.StatusCreated {
		t.Fatalf("expected 201 booking, got %d: %s", bRec.Code, bRec.Body.String())
	}

	lReq2 := httptest.NewRequest(http.MethodGet, "/api/v1/orders/buying", nil)
	lRec2 := httptest.NewRecorder()
	mux.ServeHTTP(lRec2, lReq2)
	var listWrap2 struct {
		Data []*models.AdminOrder `json:"data"`
	}
	_ = json.Unmarshal(lRec2.Body.Bytes(), &listWrap2)
	var bookingOrder *models.AdminOrder
	for _, o := range listWrap2.Data {
		if o.OrderType == "service_booking" {
			bookingOrder = o
			break
		}
	}
	if bookingOrder == nil || bookingOrder.Booking == nil {
		t.Fatalf("expected ListCustomerOrders to include populated Booking for service_booking")
	}

	// Vendor transitions booking confirmed -> in_service -> completed (both order & booking stay synced).
	vendorMux := http.NewServeMux()
	h.RegisterRoutes(vendorMux, authMiddleware(vendorID, models.RoleProvider))
	for _, step := range []struct {
		from string
		to   string
	}{
		{bookingOrder.Booking.BookingStatus, "in_service"},
		{"in_service", "completed"},
	} {
		trBytes, _ := json.Marshal(map[string]interface{}{
			"booking_id":  bookingOrder.Booking.ID.String(),
			"from_status": step.from,
			"to_status":   step.to,
			"reason":      "Vendor service step",
		})
		rReq := httptest.NewRequest(http.MethodPost, "/api/v1/orders/"+bookingOrder.ID.String()+"/status", bytes.NewReader(trBytes))
		rRec := httptest.NewRecorder()
		vendorMux.ServeHTTP(rRec, rReq)
		if rRec.Code != http.StatusOK {
			t.Fatalf("expected 200 vendor booking %s->%s, got %d: %s", step.from, step.to, rRec.Code, rRec.Body.String())
		}
	}
	updatedOrder, updatedBooking, err := store.Orders().GetOrder(ctx, bookingOrder.ID)
	if err != nil {
		t.Fatalf("GetOrder after booking completion: %v", err)
	}
	if updatedOrder.Status != "completed" || updatedBooking.BookingStatus != "completed" {
		t.Fatalf("expected order.Status=completed & booking.BookingStatus=completed, got %q & %q", updatedOrder.Status, updatedBooking.BookingStatus)
	}

	// Rejecting a pending product order succeeds and updates status to rejected.
	pBytes, _ := json.Marshal(map[string]interface{}{
		"listing_id":       listing.ID.String(),
		"quantity":         10.0,
		"delivery_address": map[string]string{"full_address": "KPHB, Hyderabad"},
	})
	pReq := httptest.NewRequest(http.MethodPost, "/api/v1/orders/product", bytes.NewReader(pBytes))
	pRec := httptest.NewRecorder()
	mux.ServeHTTP(pRec, pReq)
	if pRec.Code != http.StatusCreated {
		t.Fatalf("expected 201 direct product order, got %d: %s", pRec.Code, pRec.Body.String())
	}
	var pWrap struct {
		Data models.AdminOrder `json:"data"`
	}
	_ = json.Unmarshal(pRec.Body.Bytes(), &pWrap)
	rejBytes, _ := json.Marshal(map[string]interface{}{
		"from_status": "pending",
		"to_status":   "rejected",
		"reason":      "Out of stock",
	})
	rReq := httptest.NewRequest(http.MethodPost, "/api/v1/orders/"+pWrap.Data.ID.String()+"/status", bytes.NewReader(rejBytes))
	rRec := httptest.NewRecorder()
	vendorMux.ServeHTTP(rRec, rReq)
	if rRec.Code != http.StatusOK {
		t.Fatalf("expected 200 vendor reject, got %d: %s", rRec.Code, rRec.Body.String())
	}
}

func TestOrder_VendorCategorySnapshotPreservedAcrossRenameAndDelete(t *testing.T) {
	h, store, custID, vendorID, serviceListing := setupOrderTest(t)
	ctx := context.Background()

	bricksRootID := uuid.New()
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:           bricksRootID,
		Name:         "Bricks",
		Slug:         "bricks",
		CategoryType: "product",
		IsActive:     true,
	})

	parentVC := &models.VendorCategory{
		ID:            uuid.New(),
		VendorID:      vendorID,
		MainServiceID: bricksRootID,
		Name:          "Red Bricks",
		IsActive:      true,
	}
	leafVC := &models.VendorCategory{
		ID:            uuid.New(),
		VendorID:      vendorID,
		MainServiceID: bricksRootID,
		ParentID:      &parentVC.ID,
		Name:          "Premium Bricks",
		IsActive:      true,
	}
	_ = store.Vendor().CreateVendorCategory(ctx, parentVC)
	_ = store.Vendor().CreateVendorCategory(ctx, leafVC)

	productListing := &models.ProductListing{
		ID:               uuid.New(),
		VendorID:         vendorID,
		CategoryID:       bricksRootID,
		VendorCategoryID: &leafVC.ID,
		Title:            "Kiln Premium Bricks",
		ListingType:      "product",
		UnitPrice:        15,
		PricingUnit:      "piece",
		MinOrderQuantity: 1,
		ApprovalStatus:   "approved",
		IsActive:         true,
	}
	_ = store.Vendor().CreateListing(ctx, productListing)

	// Attach vendor category to the service listing as well
	serviceListing.VendorCategoryID = &leafVC.ID
	_ = store.Vendor().AssignListingVendorCategory(ctx, vendorID, serviceListing.ID, &leafVC.ID)

	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(custID, models.RoleCustomer))

	// 1. Place direct product order
	pBytes, _ := json.Marshal(map[string]interface{}{
		"listing_id":       productListing.ID.String(),
		"quantity":         5.0,
		"delivery_address": map[string]string{"full_address": "Madhapur, Hyderabad"},
	})
	pReq := httptest.NewRequest(http.MethodPost, "/api/v1/orders/product", bytes.NewReader(pBytes))
	pRec := httptest.NewRecorder()
	mux.ServeHTTP(pRec, pReq)
	if pRec.Code != http.StatusCreated {
		t.Fatalf("expected 201 product order, got %d: %s", pRec.Code, pRec.Body.String())
	}
	var prodOrderResp struct {
		Data models.AdminOrder `json:"data"`
	}
	_ = json.Unmarshal(pRec.Body.Bytes(), &prodOrderResp)

	// 2. Book service appointment
	start := time.Now().UTC().Add(48 * time.Hour).Truncate(time.Hour)
	end := start.Add(1 * time.Hour)
	sBytes, _ := json.Marshal(map[string]interface{}{
		"listing_id":      serviceListing.ID.String(),
		"service_date":    start.Format("2006-01-02"),
		"timezone":        "Asia/Kolkata",
		"start_at":        start.Format(time.RFC3339),
		"end_at":          end.Format(time.RFC3339),
		"service_address": map[string]string{"full_address": "KPHB, Hyderabad"},
	})
	sReq := httptest.NewRequest(http.MethodPost, "/api/v1/orders/booking", bytes.NewReader(sBytes))
	sRec := httptest.NewRecorder()
	mux.ServeHTTP(sRec, sReq)
	if sRec.Code != http.StatusCreated {
		t.Fatalf("expected 201 service booking, got %d: %s", sRec.Code, sRec.Body.String())
	}
	var svcOrderResp struct {
		Data struct {
			Order models.AdminOrder `json:"order"`
		} `json:"data"`
	}
	_ = json.Unmarshal(sRec.Body.Bytes(), &svcOrderResp)

	// 3. Cart checkout
	cBytes, _ := json.Marshal(map[string]interface{}{
		"items": []map[string]interface{}{
			{"listing_id": productListing.ID.String(), "quantity": 4.0},
		},
		"payment_method":   "UPI",
		"delivery_address": map[string]string{"full_address": "Jubilee Hills, Hyderabad"},
	})
	cReq := httptest.NewRequest(http.MethodPost, "/api/v1/orders/checkout", bytes.NewReader(cBytes))
	cRec := httptest.NewRecorder()
	mux.ServeHTTP(cRec, cReq)
	if cRec.Code != http.StatusCreated {
		t.Fatalf("expected 201 cart checkout, got %d: %s", cRec.Code, cRec.Body.String())
	}
	var cartResp struct {
		Data order.CheckoutResponse `json:"data"`
	}
	_ = json.Unmarshal(cRec.Body.Bytes(), &cartResp)

	// Rename & delete the vendor category afterwards — historical snapshots must stay intact!
	leafVC.Name = "Renamed Category"
	_ = store.Vendor().UpdateVendorCategory(ctx, leafVC)
	_ = store.Vendor().DeleteVendorCategory(ctx, vendorID, leafVC.ID)

	// Check direct product order snapshot
	savedProd, _, _ := store.Orders().GetOrder(ctx, prodOrderResp.Data.ID)
	var prodDetails map[string]interface{}
	_ = json.Unmarshal(savedProd.OrderDetails, &prodDetails)
	if prodDetails["vendor_category_id"] != leafVC.ID.String() ||
		prodDetails["vendor_category_name"] != "Premium Bricks" ||
		prodDetails["vendor_category_path"] != "Red Bricks › Premium Bricks" {
		t.Fatalf("product order snapshot altered or missing: %+v", prodDetails)
	}

	// Check service booking snapshot
	savedSvc, _, _ := store.Orders().GetOrder(ctx, svcOrderResp.Data.Order.ID)
	var svcDetails map[string]interface{}
	_ = json.Unmarshal(savedSvc.OrderDetails, &svcDetails)
	if svcDetails["vendor_category_id"] != leafVC.ID.String() ||
		svcDetails["vendor_category_name"] != "Premium Bricks" ||
		svcDetails["vendor_category_path"] != "Red Bricks › Premium Bricks" {
		t.Fatalf("service booking snapshot altered or missing: %+v", svcDetails)
	}

	// Check cart checkout configuration_snapshot
	if len(cartResp.Data.SubOrders) != 1 {
		t.Fatalf("expected 1 cart suborder, got %d", len(cartResp.Data.SubOrders))
	}
	savedCartSub, _, _ := store.Orders().GetOrder(ctx, cartResp.Data.SubOrders[0].ID)
	var snap struct {
		Items []order.ItemizedPriceBreakdown `json:"items"`
	}
	_ = json.Unmarshal(savedCartSub.ConfigurationSnapshot, &snap)
	if len(snap.Items) != 1 || snap.Items[0].VendorCategoryID == nil ||
		*snap.Items[0].VendorCategoryID != leafVC.ID ||
		snap.Items[0].VendorCategoryName != "Premium Bricks" ||
		snap.Items[0].VendorCategoryPath != "Red Bricks › Premium Bricks" {
		t.Fatalf("cart checkout snapshot altered or missing: %+v", snap.Items)
	}
}

func TestOrder_ServiceBooking_DynamicAdminComponents_PricingAndValidation(t *testing.T) {
	h, store, custID, _, serviceListing := setupOrderTest(t)
	ctx := context.Background()

	// Seed 4 Admin service components: INCLUDED_IN_BASE, OPTIONAL_ADDON, CUSTOMER_ARRANGED, NOT_OFFERED
	incID := uuid.New()
	optID := uuid.New()
	custArrID := uuid.New()
	notOffID := uuid.New()

	for _, sc := range []*models.ServiceComponent{
		{ID: incID, ComponentKey: "site_inspection", DisplayName: "Site Inspection", PricingType: models.PricingTypeFixedFlat, IsActive: true},
		{ID: optID, ComponentKey: "express_wiring", DisplayName: "Express Wiring Check", PricingType: models.PricingTypeUnitMultiplier, IsActive: true},
		{ID: custArrID, ComponentKey: "site_ladder", DisplayName: "Ladder Access", PricingType: models.PricingTypeFixedFlat, IsActive: true},
		{ID: notOffID, ComponentKey: "heavy_crane", DisplayName: "Heavy Crane", PricingType: models.PricingTypeFixedFlat, IsActive: true},
	} {
		if err := store.Packages().CreateServiceComponent(ctx, sc); err != nil {
			t.Fatalf("CreateServiceComponent %s: %v", sc.ComponentKey, err)
		}
	}

	maxRad := 15.0
	for _, vlc := range []*models.VendorListingComponent{
		{
			ID:            uuid.New(),
			ListingID:     serviceListing.ID,
			ComponentID:   incID,
			IsEnabled:     true,
			OfferingMode:  models.OfferingModeIncludedInBase,
			ProvisionMode: models.ProvisionModeVendorProvided,
		},
		{
			ID:              uuid.New(),
			ListingID:       serviceListing.ID,
			ComponentID:     optID,
			IsEnabled:       true,
			OfferingMode:    models.OfferingModeOptionalAddon,
			ProvisionMode:   models.ProvisionModeVendorProvided,
			PricingConfig:   json.RawMessage(`{"base_fee":250,"unit_rate":50}`),
			ServiceRadiusKM: &maxRad,
		},
		{
			ID:            uuid.New(),
			ListingID:     serviceListing.ID,
			ComponentID:   custArrID,
			IsEnabled:     true,
			OfferingMode:  models.OfferingModeCustomerArranged,
			ProvisionMode: models.ProvisionModeCustomerArranged,
		},
		{
			ID:            uuid.New(),
			ListingID:     serviceListing.ID,
			ComponentID:   notOffID,
			IsEnabled:     false,
			OfferingMode:  models.OfferingModeNotOffered,
			ProvisionMode: models.ProvisionModeNotApplicable,
		},
	} {
		if err := store.Packages().SaveVendorListingComponent(ctx, vlc); err != nil {
			t.Fatalf("SaveVendorListingComponent: %v", err)
		}
	}

	// Required field on OPTIONAL_ADDON (only required when selected!)
	_ = store.Packages().CreateRequirementField(ctx, &models.ComponentRequirementField{
		ID:          uuid.New(),
		ComponentID: optID,
		FieldKey:    "panel_type",
		FieldLabel:  "Electrical Panel Type",
		FieldType:   "text",
		AppliesTo:   models.AppliesToWhenVendorProvides,
		IsRequired:  true,
	})
	// Required boolean field on CUSTOMER_ARRANGED
	_ = store.Packages().CreateRequirementField(ctx, &models.ComponentRequirementField{
		ID:          uuid.New(),
		ComponentID: custArrID,
		FieldKey:    "ladder_ready",
		FieldLabel:  "Ladder Available On Site",
		FieldType:   "boolean",
		AppliesTo:   models.AppliesToWhenCustomerArranges,
		IsRequired:  true,
	})

	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(custID, models.RoleCustomer))

	postBooking := func(slotOffsetHours int, body map[string]interface{}) *httptest.ResponseRecorder {
		start := time.Now().UTC().Add(time.Duration(slotOffsetHours) * time.Hour).Truncate(time.Hour)
		end := start.Add(2 * time.Hour)
		payload := map[string]interface{}{
			"listing_id":      serviceListing.ID.String(),
			"service_date":    start.Format("2006-01-02"),
			"timezone":        "Asia/Kolkata",
			"start_at":        start.Format(time.RFC3339),
			"end_at":          end.Format(time.RFC3339),
			"service_address": map[string]string{"full_address": "Madhapur, Hyderabad"},
		}
		for k, v := range body {
			payload[k] = v
		}
		b, _ := json.Marshal(payload)
		req := httptest.NewRequest(http.MethodPost, "/api/v1/orders/booking", bytes.NewReader(b))
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, req)
		return rec
	}

	// 1. Missing required CUSTOMER_ARRANGED boolean field -> rejected (400)
	if rec := postBooking(24, map[string]interface{}{}); rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when customer-arranged required boolean is missing, got %d: %s", rec.Code, rec.Body.String())
	}

	// 2. Submitting NOT_OFFERED component ID -> rejected (400)
	if rec := postBooking(24, map[string]interface{}{
		"selected_component_ids": []string{notOffID.String()},
		"customer_inputs":        map[string]interface{}{"ladder_ready": true},
	}); rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when selecting NOT_OFFERED component, got %d: %s", rec.Code, rec.Body.String())
	}

	// 3. Skipping OPTIONAL_ADDON succeeds at base price (₹500), does NOT require panel_type, persists INCLUDED + CUSTOMER_ARRANGED
	recSkip := postBooking(24, map[string]interface{}{
		"customer_inputs": map[string]interface{}{"ladder_ready": true},
	})
	if recSkip.Code != http.StatusCreated {
		t.Fatalf("expected 201 skipping optional add-on, got %d: %s", recSkip.Code, recSkip.Body.String())
	}
	var skipResp struct {
		Data struct {
			Order   models.AdminOrder     `json:"order"`
			Booking models.ServiceBooking `json:"booking"`
		} `json:"data"`
	}
	_ = json.Unmarshal(recSkip.Body.Bytes(), &skipResp)
	if skipResp.Data.Order.TotalAmount != 500.0 || skipResp.Data.Order.CommissionAmount != 50.0 {
		t.Fatalf("expected base total=500 commission=50 when skipping optional add-on, got total=%.2f comm=%.2f",
			skipResp.Data.Order.TotalAmount, skipResp.Data.Order.CommissionAmount)
	}
	if skipResp.Data.Order.Status == "" || skipResp.Data.Booking.BookingStatus == "" {
		t.Fatalf("expected non-empty order/booking status, got %q/%q", skipResp.Data.Order.Status, skipResp.Data.Booking.BookingStatus)
	}
	skipComps, _ := store.Packages().ListOrderSelectedComponents(ctx, skipResp.Data.Order.ID)
	if len(skipComps) != 2 {
		t.Fatalf("expected 2 persisted components (included + customer_arranged), got %d", len(skipComps))
	}

	// 4. Selecting OPTIONAL_ADDON without its required panel_type -> rejected (400)
	if rec := postBooking(30, map[string]interface{}{
		"selected_component_ids": []string{optID.String()},
		"customer_inputs":        map[string]interface{}{"ladder_ready": true},
	}); rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when optional add-on required field missing, got %d: %s", rec.Code, rec.Body.String())
	}

	// 5. Selecting OPTIONAL_ADDON exceeding ServiceRadiusKM (20 > 15) -> rejected (400)
	if rec := postBooking(30, map[string]interface{}{
		"selected_component_ids": []string{optID.String()},
		"delivery_distance_km":   20.0,
		"customer_inputs": map[string]interface{}{
			"ladder_ready":                 true,
			optID.String() + "_panel_type": "3-Phase MCB",
		},
	}); rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when distance exceeds component service_radius_km, got %d: %s", rec.Code, rec.Body.String())
	}

	// 6. Selecting OPTIONAL_ADDON with valid inputs -> total = 500 + (250 + 50) = 800, commission = 80, snapshot & components saved
	recOpt := postBooking(36, map[string]interface{}{
		"selected_component_ids": []string{optID.String()},
		"delivery_distance_km":   10.0,
		"customer_inputs": map[string]interface{}{
			"ladder_ready":                 true,
			optID.String() + "_panel_type": "3-Phase MCB",
		},
	})
	if recOpt.Code != http.StatusCreated {
		t.Fatalf("expected 201 with optional add-on, got %d: %s", recOpt.Code, recOpt.Body.String())
	}
	var optResp struct {
		Data struct {
			Order models.AdminOrder `json:"order"`
		} `json:"data"`
	}
	_ = json.Unmarshal(recOpt.Body.Bytes(), &optResp)
	if optResp.Data.Order.TotalAmount != 800.0 || optResp.Data.Order.CommissionAmount != 80.0 {
		t.Fatalf("expected total=800 commission=80 with optional add-on, got total=%.2f comm=%.2f",
			optResp.Data.Order.TotalAmount, optResp.Data.Order.CommissionAmount)
	}
	optComps, _ := store.Packages().ListOrderSelectedComponents(ctx, optResp.Data.Order.ID)
	if len(optComps) != 3 {
		t.Fatalf("expected 3 persisted components (included + optional + customer_arranged), got %d", len(optComps))
	}
	var details map[string]interface{}
	_ = json.Unmarshal(optResp.Data.Order.OrderDetails, &details)
	if details["base_amount"] != 500.0 || details["components_total"] != 300.0 {
		t.Fatalf("expected base_amount=500 components_total=300 in OrderDetails snapshot, got %+v", details)
	}
}

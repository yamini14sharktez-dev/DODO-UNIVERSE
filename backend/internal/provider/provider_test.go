package provider_test

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/provider"
	"github.com/google/uuid"
)

func setupProviderTest(t *testing.T) (*provider.Handler, database.Store, uuid.UUID) {
	store := database.NewMemoryStore()
	svc := provider.NewService(store)
	h := provider.NewHandler(svc, store)

	userID := uuid.New()
	user := &models.User{
		ID:                     userID,
		Phone:                  "+919876543210",
		FullName:               "Test Vendor",
		Role:                   models.RoleProvider,
		IsRegistrationComplete: true,
	}
	if err := store.Users().Create(context.Background(), user); err != nil {
		t.Fatalf("failed to create test user: %v", err)
	}

	return h, store, userID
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

func TestProvider_GlobalVendorDraftAndSubmit(t *testing.T) {
	h, store, userID := setupProviderTest(t)
	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(userID, models.RoleProvider))

	// 1. Initial status should be "not_started"
	req := httptest.NewRequest(http.MethodGet, "/api/v1/vendor/global-status", nil)
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", w.Code, w.Body.String())
	}
	var statusResp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &statusResp)
	data := statusResp["data"].(map[string]interface{})
	if data["status"] != "not_started" {
		t.Fatalf("expected not_started, got %v", data["status"])
	}

	// 2. Save partial draft
	draftBody := map[string]interface{}{
		"legal_name":    "Acme Services LLP",
		"business_name": "Acme Services LLP",
		"pan_number":    "ABCDE1234F",
	}
	bodyBytes, _ := json.Marshal(draftBody)
	req = httptest.NewRequest(http.MethodPost, "/api/v1/vendor/global-register/draft", bytes.NewReader(bodyBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on draft save, got %d: %s", w.Code, w.Body.String())
	}

	// Verify draft status in database
	reg, err := store.Vendor().GetGlobalVendorRegistration(context.Background(), userID)
	if err != nil || reg == nil {
		t.Fatalf("draft not saved in store: %v", err)
	}
	if reg.Status != "draft" {
		t.Fatalf("expected draft status, got %s", reg.Status)
	}
	if reg.LegalName != "Acme Services LLP" {
		t.Fatalf("expected Acme Services LLP, got %s", reg.LegalName)
	}

	// 3. Submit incomplete registration (missing operating city/address) -> Must fail validation
	submitBody := map[string]interface{}{
		"legal_name":    "Acme Services LLP",
		"business_name": "Acme Services LLP",
		"pan_number":    "ABCDE1234F",
		// missing city, state, pincode, contact_phone
	}
	bodyBytes, _ = json.Marshal(submitBody)
	req = httptest.NewRequest(http.MethodPost, "/api/v1/vendor/global-register/submit", bytes.NewReader(bodyBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for incomplete submit, got %d: %s", w.Code, w.Body.String())
	}

	// 4a. Submit missing map coordinates -> Must fail with 400
	noCoordsBody := map[string]interface{}{
		"legal_name":    "Acme Services LLP",
		"business_name": "Acme Services LLP",
		"business_type": "private_limited",
		"pan_number":    "ABCDE1234F",
		"operating_address": map[string]interface{}{
			"street":             "123 Market St",
			"city":               "Hyderabad",
			"coverage_radius_km": 10.0,
		},
		"contact_phone": "+919876543210",
	}
	bodyBytes, _ = json.Marshal(noCoordsBody)
	req = httptest.NewRequest(http.MethodPost, "/api/v1/vendor/global-register/submit", bytes.NewReader(bodyBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for missing map coordinates, got %d", w.Code)
	}

	// 4b. Submit missing coverage radius -> Must fail with 400
	noRadiusBody := map[string]interface{}{
		"legal_name":    "Acme Services LLP",
		"business_name": "Acme Services LLP",
		"business_type": "private_limited",
		"pan_number":    "ABCDE1234F",
		"operating_address": map[string]interface{}{
			"street":    "123 Market St",
			"city":      "Hyderabad",
			"latitude":  17.4401,
			"longitude": 78.3489,
		},
		"contact_phone": "+919876543210",
	}
	bodyBytes, _ = json.Marshal(noRadiusBody)
	req = httptest.NewRequest(http.MethodPost, "/api/v1/vendor/global-register/submit", bytes.NewReader(bodyBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for missing coverage radius, got %d", w.Code)
	}

	// 4c. Submit complete registration with valid map location & coverage radius -> Must succeed and transition to pending_review
	completeBody := map[string]interface{}{
		"legal_name":    "Acme Services LLP",
		"business_name": "Acme Services LLP",
		"business_type": "private_limited",
		"pan_number":    "ABCDE1234F",
		"operating_address": map[string]interface{}{
			"street":             "123 Market St",
			"city":               "Hyderabad",
			"latitude":           17.4401,
			"longitude":          78.3489,
			"coverage_radius_km": 10.0,
		},
		"operating_locations": []string{"Hyderabad"},
		"contact_phone":       "+919876543210",
		"contact_email":       "contact@acme.com",
		"documents":           []map[string]interface{}{{"doc_type": "pan", "url": "vault/pan.pdf"}},
	}
	bodyBytes, _ = json.Marshal(completeBody)
	req = httptest.NewRequest(http.MethodPost, "/api/v1/vendor/global-register/submit", bytes.NewReader(bodyBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 for complete submit, got %d: %s", w.Code, w.Body.String())
	}

	reg, _ = store.Vendor().GetGlobalVendorRegistration(context.Background(), userID)
	if reg.Status != "pending_review" {
		t.Fatalf("expected pending_review status after submit, got %s", reg.Status)
	}
}

func TestProvider_GlobalVendorGate_Enforced(t *testing.T) {
	h, store, userID := setupProviderTest(t)
	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(userID, models.RoleProvider))

	// Attempting to access Stage 2 (Available Services) before global approval must return 403 Forbidden
	req := httptest.NewRequest(http.MethodGet, "/api/v1/vendor/services/available", nil)
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusForbidden {
		t.Fatalf("expected 403 Forbidden for unapproved vendor, got %d: %s", w.Code, w.Body.String())
	}

	// Now simulate Admin approval of global vendor registration
	_ = store.Vendor().SaveGlobalVendorDraft(context.Background(), &models.GlobalVendorRegistration{
		UserID:       userID,
		LegalName:    "Approved Vendor Co",
		BusinessName: "Approved Vendor Co",
		Status:       "approved",
	})

	// After approval, Stage 2 access must succeed
	req = httptest.NewRequest(http.MethodGet, "/api/v1/vendor/services/available", nil)
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 OK after approval, got %d: %s", w.Code, w.Body.String())
	}
}

func TestProvider_DualGateListingAuthorization(t *testing.T) {
	h, store, userID := setupProviderTest(t)
	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(userID, models.RoleProvider))

	// Setup taxonomy: Main Service A and Subcategory A1
	mainServiceID := uuid.New()
	mainService := &models.ServiceCategory{
		ID:           mainServiceID,
		Name:         "Home Cleaning",
		Slug:         "home-cleaning",
		CategoryType: "bookable_service",
		IsActive:     true,
	}
	_ = store.Admin().CreateCategory(context.Background(), mainService)

	subCatID := uuid.New()
	subCat := &models.ServiceCategory{
		ID:           subCatID,
		ParentID:     &mainServiceID,
		Name:         "Deep Kitchen Cleaning",
		Slug:         "deep-kitchen-cleaning",
		CategoryType: "bookable_service",
		IsActive:     true,
	}
	_ = store.Admin().CreateCategory(context.Background(), subCat)

	// Step 1: Global registration is approved
	_ = store.Vendor().SaveGlobalVendorDraft(context.Background(), &models.GlobalVendorRegistration{
		UserID:       userID,
		LegalName:    "CleanPro Services",
		BusinessName: "CleanPro Services",
		Status:       "approved",
	})

	// Step 2: Try creating listing without Service Qualification approval -> Must fail
	listingPayload := map[string]interface{}{
		"category_id":        subCatID.String(),
		"title":              "Standard Kitchen Deep Clean",
		"listing_type":       "appointment_booking",
		"unit_price":         1499.0,
		"pricing_unit":       "job",
		"min_order_quantity": 1.0,
	}
	bodyBytes, _ := json.Marshal(listingPayload)
	req := httptest.NewRequest(http.MethodPost, "/api/v1/vendor/listings", bytes.NewReader(bodyBytes))
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 rejection when service qualification is missing, got %d: %s", w.Code, w.Body.String())
	}

	// Step 3: Now approve Service Qualification for Home Cleaning
	_ = store.Vendor().CreateServiceApplication(context.Background(), &models.VendorApplication{
		ID:           uuid.New(),
		UserID:       userID,
		CategoryID:   &mainServiceID,
		BusinessName: "CleanPro Services",
		Status:       "approved",
	})

	// Step 4: Now creating listing should succeed
	req = httptest.NewRequest(http.MethodPost, "/api/v1/vendor/listings", bytes.NewReader(bodyBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 OK after dual-gate approval, got %d: %s", w.Code, w.Body.String())
	}
}

func TestProvider_AdminCategoryTypeEnforcement(t *testing.T) {
	h, store, userID := setupProviderTest(t)
	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(userID, models.RoleProvider))

	mainID := uuid.New()
	_ = store.Admin().CreateCategory(context.Background(), &models.ServiceCategory{
		ID:           mainID,
		Name:         "Construction Materials",
		Slug:         "construction-materials",
		CategoryType: "container",
		IsActive:     true,
	})
	prodID := uuid.New()
	_ = store.Admin().CreateCategory(context.Background(), &models.ServiceCategory{
		ID:           prodID,
		ParentID:     &mainID,
		Name:         "White Cement",
		Slug:         "white-cement",
		CategoryType: "product_category",
		IsActive:     true,
	})
	bookID := uuid.New()
	_ = store.Admin().CreateCategory(context.Background(), &models.ServiceCategory{
		ID:           bookID,
		ParentID:     &mainID,
		Name:         "Civil Masonry",
		Slug:         "civil-masonry",
		CategoryType: "bookable_service",
		IsActive:     true,
	})
	rentalID := uuid.New()
	_ = store.Admin().CreateCategory(context.Background(), &models.ServiceCategory{
		ID:           rentalID,
		ParentID:     &mainID,
		Name:         "Mixer Rental",
		Slug:         "mixer-rental",
		CategoryType: "rental",
		IsActive:     true,
	})

	_ = store.Vendor().SaveGlobalVendorDraft(context.Background(), &models.GlobalVendorRegistration{
		UserID:       userID,
		LegalName:    "Builder Supply",
		BusinessName: "Builder Supply",
		Status:       "approved",
	})
	_ = store.Vendor().CreateServiceApplication(context.Background(), &models.VendorApplication{
		ID:           uuid.New(),
		UserID:       userID,
		CategoryID:   &mainID,
		BusinessName: "Builder Supply",
		Status:       "approved",
	})

	// 1. Container node cannot be listed
	cBytes, _ := json.Marshal(map[string]interface{}{
		"category_id": mainID.String(),
		"title":       "Container Attempt",
		"unit_price":  100.0,
	})
	req := httptest.NewRequest(http.MethodPost, "/api/v1/vendor/listings", bytes.NewReader(cBytes))
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when listing a container node, got %d", w.Code)
	}

	// 2. Incompatible listing_type on product_category must be rejected
	badProdBytes, _ := json.Marshal(map[string]interface{}{
		"category_id":  prodID.String(),
		"title":        "White Cement 50kg",
		"listing_type": "appointment_booking",
		"unit_price":   450.0,
	})
	req = httptest.NewRequest(http.MethodPost, "/api/v1/vendor/listings", bytes.NewReader(badProdBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for incompatible listing_type on product_category, got %d: %s", w.Code, w.Body.String())
	}

	// 2b. Omitted or permitted listing_type on product_category resolves to direct_order
	pBytes, _ := json.Marshal(map[string]interface{}{
		"category_id": prodID.String(),
		"title":       "White Cement 50kg",
		"unit_price":  450.0,
	})
	req = httptest.NewRequest(http.MethodPost, "/api/v1/vendor/listings", bytes.NewReader(pBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 for product listing, got %d: %s", w.Code, w.Body.String())
	}
	var prodWrap struct {
		Data models.ProductListing `json:"data"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &prodWrap)
	if prodWrap.Data.ListingType != "direct_order" {
		t.Errorf("expected enforced listing_type direct_order, got %s", prodWrap.Data.ListingType)
	}
	if prodWrap.Data.ApprovalStatus != "pending" || prodWrap.Data.IsActive {
		t.Errorf("expected pending & inactive on submit, got status=%s active=%v", prodWrap.Data.ApprovalStatus, prodWrap.Data.IsActive)
	}

	// 3. Permitted listing_type on bookable_service resolves to appointment_booking
	bBytes, _ := json.Marshal(map[string]interface{}{
		"category_id":  bookID.String(),
		"title":        "Masonry Crew",
		"listing_type": "appointment_booking",
		"unit_price":   1200.0,
	})
	req = httptest.NewRequest(http.MethodPost, "/api/v1/vendor/listings", bytes.NewReader(bBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 for bookable listing, got %d: %s", w.Code, w.Body.String())
	}
	var bookWrap struct {
		Data models.ProductListing `json:"data"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &bookWrap)
	if bookWrap.Data.ListingType != "appointment_booking" {
		t.Errorf("expected enforced listing_type appointment_booking, got %s", bookWrap.Data.ListingType)
	}

	// 4. Rental category enforces rental listing_type
	rBytes, _ := json.Marshal(map[string]interface{}{
		"category_id":  rentalID.String(),
		"title":        "Concrete Mixer",
		"listing_type": "rental",
		"unit_price":   800.0,
	})
	req = httptest.NewRequest(http.MethodPost, "/api/v1/vendor/listings", bytes.NewReader(rBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 for rental listing, got %d: %s", w.Code, w.Body.String())
	}
	var rentalWrap struct {
		Data models.ProductListing `json:"data"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &rentalWrap)
	if rentalWrap.Data.ListingType != "rental" {
		t.Errorf("expected enforced listing_type rental, got %s", rentalWrap.Data.ListingType)
	}
}

func TestProvider_MultiPermittedTypesAndApprovalSecurity(t *testing.T) {
	h, store, userID := setupProviderTest(t)
	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(userID, models.RoleProvider))

	mainID := uuid.New()
	_ = store.Admin().CreateCategory(context.Background(), &models.ServiceCategory{
		ID:           mainID,
		Name:         "Equipment & Tools",
		Slug:         "equipment-tools",
		CategoryType: "container",
		IsActive:     true,
	})
	multiID := uuid.New()
	_ = store.Admin().CreateCategory(context.Background(), &models.ServiceCategory{
		ID:                    multiID,
		ParentID:              &mainID,
		Name:                  "Power Drills",
		Slug:                  "power-drills",
		CategoryType:          "product_category",
		PermittedListingTypes: []string{"direct_order", "rental"},
		AllowListings:         true,
		IsActive:              true,
	})

	_ = store.Vendor().SaveGlobalVendorDraft(context.Background(), &models.GlobalVendorRegistration{
		UserID: userID, LegalName: "ToolCo", BusinessName: "ToolCo", Status: "approved",
	})
	_ = store.Vendor().CreateServiceApplication(context.Background(), &models.VendorApplication{
		ID: uuid.New(), UserID: userID, CategoryID: &mainID, BusinessName: "ToolCo", Status: "approved",
	})

	// 1. Save Draft creates draft & inactive listing even if client tries passing approval_status=approved
	draftBytes, _ := json.Marshal(map[string]interface{}{
		"category_id":     multiID.String(),
		"title":           "Bosch Hammer Drill",
		"listing_type":    "rental",
		"action":          "save_draft",
		"approval_status": "approved",
		"unit_price":      350.0,
	})
	req := httptest.NewRequest(http.MethodPost, "/api/v1/vendor/listings", bytes.NewReader(draftBytes))
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 for draft listing, got %d: %s", w.Code, w.Body.String())
	}
	var draftWrap struct {
		Data models.ProductListing `json:"data"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &draftWrap)
	if draftWrap.Data.ApprovalStatus != "draft" || draftWrap.Data.IsActive {
		t.Fatalf("expected draft & inactive, got status=%s active=%v", draftWrap.Data.ApprovalStatus, draftWrap.Data.IsActive)
	}
	if draftWrap.Data.ListingType != "rental" {
		t.Fatalf("expected rental listing_type, got %s", draftWrap.Data.ListingType)
	}

	// 2. Unpermitted type (direct_enquiry) must be rejected
	badBytes, _ := json.Marshal(map[string]interface{}{
		"category_id":  multiID.String(),
		"title":        "Drill Enquiry",
		"listing_type": "direct_enquiry",
		"unit_price":   100.0,
	})
	req = httptest.NewRequest(http.MethodPost, "/api/v1/vendor/listings", bytes.NewReader(badBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for unpermitted type, got %d", w.Code)
	}

	// 3. Approved listing must remain approved & active even if vendor sends action=save_draft on update
	_ = store.Admin().UpdateListingApprovalWithNotes(context.Background(), draftWrap.Data.ID, "approved", "")
	updBytes, _ := json.Marshal(map[string]interface{}{
		"title":  "Bosch Hammer Drill Pro",
		"action": "save_draft",
	})
	req = httptest.NewRequest(http.MethodPut, "/api/v1/vendor/listings/"+draftWrap.Data.ID.String(), bytes.NewReader(updBytes))
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on update, got %d: %s", w.Code, w.Body.String())
	}
	var updWrap struct {
		Data models.ProductListing `json:"data"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &updWrap)
	if updWrap.Data.ApprovalStatus != "approved" || !updWrap.Data.IsActive {
		t.Fatalf("expected approved listing to stay approved & active, got status=%s active=%v", updWrap.Data.ApprovalStatus, updWrap.Data.IsActive)
	}
}

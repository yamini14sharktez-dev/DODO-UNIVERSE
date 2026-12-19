package provider_test

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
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

	// Verify draft status in database and via GET /api/v1/vendor/global-status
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

	req = httptest.NewRequest(http.MethodGet, "/api/v1/vendor/global-status", nil)
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on global-status after draft, got %d: %s", w.Code, w.Body.String())
	}
	var draftStatusResp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &draftStatusResp)
	draftData := draftStatusResp["data"].(map[string]interface{})
	if draftData["status"] != "draft" || draftData["legal_name"] != "Acme Services LLP" || draftData["pan_number"] != "ABCDE1234F" {
		t.Fatalf("unexpected draft retrieval payload: %v", draftData)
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

	// Verify submitted registration data is retrieved via GET /api/v1/vendor/global-status
	req = httptest.NewRequest(http.MethodGet, "/api/v1/vendor/global-status", nil)
	w = httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 on global-status after submit, got %d: %s", w.Code, w.Body.String())
	}
	var submittedStatusResp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &submittedStatusResp)
	submittedData := submittedStatusResp["data"].(map[string]interface{})
	if submittedData["legal_name"] != "Acme Services LLP" || submittedData["business_type"] != "pvt_ltd" || submittedData["contact_email"] != "contact@acme.com" {
		t.Fatalf("unexpected retrieved registration payload after submit: %v", submittedData)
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

func TestProvider_VendorCategories_HierarchyIsolationAndSafeDeletion(t *testing.T) {
	h, store, vendorAID := setupProviderTest(t)
	ctx := context.Background()

	vendorBID := uuid.New()
	_ = store.Users().Create(ctx, &models.User{
		ID:                     vendorBID,
		Phone:                  "+919876543999",
		FullName:               "Vendor B",
		Role:                   models.RoleProvider,
		IsRegistrationComplete: true,
	})

	bricksRootID := uuid.New()
	claySubID := uuid.New()
	cementRootID := uuid.New()
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:                    bricksRootID,
		Name:                  "Bricks",
		Slug:                  "bricks",
		PermittedListingTypes: []string{"direct_order"},
		IsActive:              true,
	})
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:                    claySubID,
		ParentID:              &bricksRootID,
		Name:                  "Clay Bricks",
		Slug:                  "clay-bricks",
		PermittedListingTypes: []string{"direct_order"},
		IsActive:              true,
	})
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:                    cementRootID,
		Name:                  "Cement",
		Slug:                  "cement",
		PermittedListingTypes: []string{"direct_order"},
		IsActive:              true,
	})

	// Approve Vendor A for Bricks only; approve Vendor B for Bricks & Cement
	for _, vid := range []uuid.UUID{vendorAID, vendorBID} {
		_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
			ID:           uuid.New(),
			UserID:       vid,
			BusinessName: "Vendor " + vid.String()[:4],
			Status:       "approved",
		})
		_ = store.Vendor().CreateServiceApplication(ctx, &models.VendorApplication{
			ID:           uuid.New(),
			UserID:       vid,
			CategoryID:   &bricksRootID,
			BusinessName: "Vendor " + vid.String()[:4],
			Status:       "approved",
		})
	}
	_ = store.Vendor().CreateServiceApplication(ctx, &models.VendorApplication{
		ID:           uuid.New(),
		UserID:       vendorBID,
		CategoryID:   &cementRootID,
		BusinessName: "Vendor " + vendorBID.String()[:4],
		Status:       "approved",
	})

	muxA := http.NewServeMux()
	h.RegisterRoutes(muxA, authMiddleware(vendorAID, models.RoleProvider))
	muxB := http.NewServeMux()
	h.RegisterRoutes(muxB, authMiddleware(vendorBID, models.RoleProvider))

	doJSON := func(mux *http.ServeMux, method, path string, body interface{}) *httptest.ResponseRecorder {
		var r *bytes.Reader
		if body != nil {
			b, _ := json.Marshal(body)
			r = bytes.NewReader(b)
		} else {
			r = bytes.NewReader(nil)
		}
		req := httptest.NewRequest(method, path, r)
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, req)
		return rec
	}

	// 1. Reject unapproved Main Service & non-root Admin subcategory
	if rec := doJSON(muxA, http.MethodPost, "/api/v1/vendor/categories", map[string]interface{}{
		"main_service_id": cementRootID.String(),
		"name":            "OPC Cement",
	}); rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for unapproved Main Service, got %d: %s", rec.Code, rec.Body.String())
	}
	if rec := doJSON(muxA, http.MethodPost, "/api/v1/vendor/categories", map[string]interface{}{
		"main_service_id": claySubID.String(),
		"name":            "Invalid Anchor",
	}); rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when anchoring under Admin subcategory, got %d: %s", rec.Code, rec.Body.String())
	}

	// 2. Create 4-level nested hierarchy for Vendor A
	createCat := func(mux *http.ServeMux, mainID uuid.UUID, parentID *uuid.UUID, name string) models.VendorCategory {
		payload := map[string]interface{}{
			"main_service_id": mainID.String(),
			"name":            name,
		}
		if parentID != nil {
			payload["parent_id"] = parentID.String()
		}
		rec := doJSON(mux, http.MethodPost, "/api/v1/vendor/categories", payload)
		if rec.Code != http.StatusOK {
			t.Fatalf("create vendor category %q failed (%d): %s", name, rec.Code, rec.Body.String())
		}
		var resp struct {
			Data models.VendorCategory `json:"data"`
		}
		_ = json.Unmarshal(rec.Body.Bytes(), &resp)
		return resp.Data
	}

	redBricks := createCat(muxA, bricksRootID, nil, "Red Bricks")
	flyAsh := createCat(muxA, bricksRootID, nil, "Fly Ash Bricks")
	kilnFired := createCat(muxA, bricksRootID, &redBricks.ID, "Kiln Fired")
	standardBricks := createCat(muxA, bricksRootID, &kilnFired.ID, "Standard Bricks")
	gradeA := createCat(muxA, bricksRootID, &standardBricks.ID, "Grade A 9-inch")

	// 3. Duplicate sibling name rejected
	if rec := doJSON(muxA, http.MethodPost, "/api/v1/vendor/categories", map[string]interface{}{
		"main_service_id": bricksRootID.String(),
		"parent_id":       redBricks.ID.String(),
		"name":            "kiln fired",
	}); rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for duplicate sibling name, got %d: %s", rec.Code, rec.Body.String())
	}

	// 4. Reorder root groups
	if rec := doJSON(muxA, http.MethodPut, "/api/v1/vendor/categories/reorder", map[string]interface{}{
		"items": []map[string]interface{}{
			{"id": flyAsh.ID.String(), "sort_order": 0},
			{"id": redBricks.ID.String(), "sort_order": 1},
		},
	}); rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on reorder, got %d: %s", rec.Code, rec.Body.String())
	}

	// 5. Move Grade A under Fly Ash, and reject cycle when moving Red Bricks under Standard Bricks
	if rec := doJSON(muxA, http.MethodPut, "/api/v1/vendor/categories/"+gradeA.ID.String(), map[string]interface{}{
		"main_service_id": bricksRootID.String(),
		"parent_id":       flyAsh.ID.String(),
		"name":            "Grade A 9-inch",
	}); rec.Code != http.StatusOK {
		t.Fatalf("expected 200 moving Grade A under Fly Ash, got %d: %s", rec.Code, rec.Body.String())
	}
	if rec := doJSON(muxA, http.MethodPut, "/api/v1/vendor/categories/"+redBricks.ID.String(), map[string]interface{}{
		"main_service_id": bricksRootID.String(),
		"parent_id":       standardBricks.ID.String(),
		"name":            "Red Bricks",
	}); rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 on cycle move, got %d: %s", rec.Code, rec.Body.String())
	}

	// 6. Cross-vendor isolation
	if rec := doJSON(muxB, http.MethodPost, "/api/v1/vendor/categories", map[string]interface{}{
		"main_service_id": bricksRootID.String(),
		"parent_id":       redBricks.ID.String(),
		"name":            "Hijacked Child",
	}); rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 creating child under another vendor's category, got %d: %s", rec.Code, rec.Body.String())
	}
	if rec := doJSON(muxB, http.MethodDelete, "/api/v1/vendor/categories/"+gradeA.ID.String(), nil); rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 deleting another vendor's category, got %d", rec.Code)
	}

	// Vendor B listing creation + assignment checks
	listingBBricks := &models.ProductListing{
		ID:             uuid.New(),
		VendorID:       vendorBID,
		CategoryID:     claySubID,
		Title:          "Vendor B Bricks",
		ListingType:    "direct_order",
		UnitPrice:      12,
		ApprovalStatus: "approved",
		IsActive:       true,
	}
	listingBCement := &models.ProductListing{
		ID:             uuid.New(),
		VendorID:       vendorBID,
		CategoryID:     cementRootID,
		Title:          "Vendor B Cement",
		ListingType:    "direct_order",
		UnitPrice:      380,
		ApprovalStatus: "approved",
		IsActive:       true,
	}
	vendorBCatBricks := createCat(muxB, bricksRootID, nil, "Solid Bricks")
	_ = store.Vendor().CreateListing(ctx, listingBBricks)
	_ = store.Vendor().CreateListing(ctx, listingBCement)

	// Vendor B cannot attach Vendor A's category to Vendor B's listing
	if rec := doJSON(muxB, http.MethodPut, "/api/v1/vendor/listings/"+listingBBricks.ID.String()+"/vendor-category", map[string]interface{}{
		"vendor_category_id": gradeA.ID.String(),
	}); rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 attaching another vendor's category to listing, got %d: %s", rec.Code, rec.Body.String())
	}
	// Vendor B cannot attach Bricks vendor category to Cement listing
	if rec := doJSON(muxB, http.MethodPut, "/api/v1/vendor/listings/"+listingBCement.ID.String()+"/vendor-category", map[string]interface{}{
		"vendor_category_id": vendorBCatBricks.ID.String(),
	}); rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 attaching cross-Main-Service category to listing, got %d: %s", rec.Code, rec.Body.String())
	}

	// 7. Vendor A creates approved listing, assigns Grade A, checks path, and verifies safe deletion
	listingA := &models.ProductListing{
		ID:             uuid.New(),
		VendorID:       vendorAID,
		CategoryID:     claySubID,
		Title:          "Premium Wire Cut",
		ListingType:    "direct_order",
		UnitPrice:      14,
		ApprovalStatus: "approved",
		IsActive:       true,
	}
	_ = store.Vendor().CreateListing(ctx, listingA)
	assignRec := doJSON(muxA, http.MethodPut, "/api/v1/vendor/listings/"+listingA.ID.String()+"/vendor-category", map[string]interface{}{
		"vendor_category_id": gradeA.ID.String(),
	})
	if assignRec.Code != http.StatusOK {
		t.Fatalf("expected 200 assigning own vendor category, got %d: %s", assignRec.Code, assignRec.Body.String())
	}
	var assignedResp struct {
		Data models.ProductListing `json:"data"`
	}
	_ = json.Unmarshal(assignRec.Body.Bytes(), &assignedResp)
	if assignedResp.Data.VendorCategoryID == nil || *assignedResp.Data.VendorCategoryID != gradeA.ID {
		t.Fatalf("expected assigned vendor_category_id %s, got %+v", gradeA.ID, assignedResp.Data.VendorCategoryID)
	}
	if assignedResp.Data.VendorCategoryPath != "Fly Ash Bricks › Grade A 9-inch" {
		t.Fatalf("expected VendorCategoryPath 'Fly Ash Bricks › Grade A 9-inch', got %q", assignedResp.Data.VendorCategoryPath)
	}

	// Deleting parent with children must fail (no unexpected cascade deletion)
	if rec := doJSON(muxA, http.MethodDelete, "/api/v1/vendor/categories/"+redBricks.ID.String(), nil); rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 deleting parent with children, got %d: %s", rec.Code, rec.Body.String())
	}

	// Deleting leaf ungroups listing without deleting the listing
	if rec := doJSON(muxA, http.MethodDelete, "/api/v1/vendor/categories/"+gradeA.ID.String(), nil); rec.Code != http.StatusOK {
		t.Fatalf("expected 200 deleting leaf vendor category, got %d: %s", rec.Code, rec.Body.String())
	}
	afterDel, err := store.Vendor().GetListing(ctx, listingA.ID)
	if err != nil || afterDel == nil || !afterDel.IsActive || afterDel.ApprovalStatus != "approved" {
		t.Fatalf("listing damaged after category deletion: %+v err=%v", afterDel, err)
	}
	if afterDel.VendorCategoryID != nil {
		t.Fatalf("expected listing vendor_category_id to be nil after group delete, got %v", afterDel.VendorCategoryID)
	}
}

func TestProvider_CreateAndEditListingDirectlyInVendorCategory(t *testing.T) {
	h, store, vendorAID := setupProviderTest(t)
	ctx := context.Background()

	vendorBID := uuid.New()
	_ = store.Users().Create(ctx, &models.User{
		ID:                     vendorBID,
		Phone:                  "+919876543888",
		FullName:               "Vendor B",
		Role:                   models.RoleProvider,
		IsRegistrationComplete: true,
	})

	bricksRootID := uuid.New()
	claySubID := uuid.New()
	cementRootID := uuid.New()
	for _, c := range []*models.ServiceCategory{
		{ID: bricksRootID, Name: "Bricks", Slug: "bricks-direct", PermittedListingTypes: []string{"direct_order"}, IsActive: true},
		{ID: claySubID, ParentID: &bricksRootID, Name: "Clay Bricks", Slug: "clay-direct", PermittedListingTypes: []string{"direct_order"}, AllowListings: true, IsActive: true},
		{ID: cementRootID, Name: "Cement", Slug: "cement-direct", PermittedListingTypes: []string{"direct_order"}, AllowListings: true, IsActive: true},
	} {
		_ = store.Admin().CreateCategory(ctx, c)
	}

	for _, vid := range []uuid.UUID{vendorAID, vendorBID} {
		_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
			ID: uuid.New(), UserID: vid, BusinessName: "Vendor", Status: "approved",
		})
		_ = store.Vendor().CreateServiceApplication(ctx, &models.VendorApplication{
			ID: uuid.New(), UserID: vid, CategoryID: &bricksRootID, BusinessName: "Vendor", Status: "approved",
		})
	}
	_ = store.Vendor().CreateServiceApplication(ctx, &models.VendorApplication{
		ID: uuid.New(), UserID: vendorAID, CategoryID: &cementRootID, BusinessName: "Vendor", Status: "approved",
	})

	rootVC := &models.VendorCategory{ID: uuid.New(), VendorID: vendorAID, MainServiceID: bricksRootID, Name: "Red Bricks", IsActive: true}
	midVC := &models.VendorCategory{ID: uuid.New(), VendorID: vendorAID, MainServiceID: bricksRootID, ParentID: &rootVC.ID, Name: "Kiln Fired", IsActive: true}
	deepVC := &models.VendorCategory{ID: uuid.New(), VendorID: vendorAID, MainServiceID: bricksRootID, ParentID: &midVC.ID, Name: "Grade A", IsActive: true}
	cementVC := &models.VendorCategory{ID: uuid.New(), VendorID: vendorAID, MainServiceID: cementRootID, Name: "OPC 53", IsActive: true}
	foreignVC := &models.VendorCategory{ID: uuid.New(), VendorID: vendorBID, MainServiceID: bricksRootID, Name: "Foreign Bricks", IsActive: true}
	for _, vc := range []*models.VendorCategory{rootVC, midVC, deepVC, cementVC, foreignVC} {
		_ = store.Vendor().CreateVendorCategory(ctx, vc)
	}

	muxA := http.NewServeMux()
	h.RegisterRoutes(muxA, authMiddleware(vendorAID, models.RoleProvider))

	doJSON := func(method, path string, body interface{}) *httptest.ResponseRecorder {
		b, _ := json.Marshal(body)
		req := httptest.NewRequest(method, path, bytes.NewReader(b))
		rec := httptest.NewRecorder()
		muxA.ServeHTTP(rec, req)
		return rec
	}

	// 1. Create listing directly inside root vendor category
	recRoot := doJSON(http.MethodPost, "/api/v1/vendor/listings", map[string]interface{}{
		"category_id":        claySubID.String(),
		"vendor_category_id": rootVC.ID.String(),
		"title":              "Standard Clay Brick",
		"listing_type":       "direct_order",
		"unit_price":         11.0,
	})
	if recRoot.Code != http.StatusOK {
		t.Fatalf("expected 200 creating listing in root vendor category, got %d: %s", recRoot.Code, recRoot.Body.String())
	}
	var rootResp struct {
		Data models.ProductListing `json:"data"`
	}
	_ = json.Unmarshal(recRoot.Body.Bytes(), &rootResp)
	if rootResp.Data.VendorCategoryID == nil || *rootResp.Data.VendorCategoryID != rootVC.ID || rootResp.Data.VendorCategoryPath != "Red Bricks" {
		t.Fatalf("expected root vendor category path 'Red Bricks', got id=%v path=%q", rootResp.Data.VendorCategoryID, rootResp.Data.VendorCategoryPath)
	}

	// 2. Create listing directly inside deeply nested 3-level vendor category
	recDeep := doJSON(http.MethodPost, "/api/v1/vendor/listings", map[string]interface{}{
		"category_id":        claySubID.String(),
		"vendor_category_id": deepVC.ID.String(),
		"title":              "Premium Kiln Brick",
		"listing_type":       "direct_order",
		"unit_price":         14.0,
	})
	if recDeep.Code != http.StatusOK {
		t.Fatalf("expected 200 creating listing in deep vendor category, got %d: %s", recDeep.Code, recDeep.Body.String())
	}
	var deepResp struct {
		Data models.ProductListing `json:"data"`
	}
	_ = json.Unmarshal(recDeep.Body.Bytes(), &deepResp)
	if deepResp.Data.VendorCategoryPath != "Red Bricks › Kiln Fired › Grade A" {
		t.Fatalf("expected deep path 'Red Bricks › Kiln Fired › Grade A', got %q", deepResp.Data.VendorCategoryPath)
	}

	// 3. Edit listing to change vendor category and then clear it
	recEdit := doJSON(http.MethodPut, "/api/v1/vendor/listings/"+deepResp.Data.ID.String(), map[string]interface{}{
		"vendor_category_id": midVC.ID.String(),
		"title":              "Premium Kiln Brick Updated",
	})
	if recEdit.Code != http.StatusOK {
		t.Fatalf("expected 200 changing assigned vendor category, got %d: %s", recEdit.Code, recEdit.Body.String())
	}
	var editResp struct {
		Data models.ProductListing `json:"data"`
	}
	_ = json.Unmarshal(recEdit.Body.Bytes(), &editResp)
	if editResp.Data.VendorCategoryPath != "Red Bricks › Kiln Fired" {
		t.Fatalf("expected updated path 'Red Bricks › Kiln Fired', got %q", editResp.Data.VendorCategoryPath)
	}

	recClear := doJSON(http.MethodPut, "/api/v1/vendor/listings/"+deepResp.Data.ID.String(), map[string]interface{}{
		"clear_vendor_category": true,
	})
	if recClear.Code != http.StatusOK {
		t.Fatalf("expected 200 clearing vendor category, got %d: %s", recClear.Code, recClear.Body.String())
	}
	var clearResp struct {
		Data models.ProductListing `json:"data"`
	}
	_ = json.Unmarshal(recClear.Body.Bytes(), &clearResp)
	if clearResp.Data.VendorCategoryID != nil {
		t.Fatalf("expected cleared vendor_category_id=nil, got %v", clearResp.Data.VendorCategoryID)
	}

	// 4. Reject direct creation with another vendor's category or cross-Main-Service category
	if rec := doJSON(http.MethodPost, "/api/v1/vendor/listings", map[string]interface{}{
		"category_id":        claySubID.String(),
		"vendor_category_id": foreignVC.ID.String(),
		"title":              "Foreign Category Attempt",
		"listing_type":       "direct_order",
		"unit_price":         10.0,
	}); rec.Code == http.StatusOK {
		t.Fatalf("expected rejection when creating listing with foreign vendor category, got 200")
	}
	if rec := doJSON(http.MethodPost, "/api/v1/vendor/listings", map[string]interface{}{
		"category_id":        claySubID.String(),
		"vendor_category_id": cementVC.ID.String(),
		"title":              "Cross-Service Category Attempt",
		"listing_type":       "direct_order",
		"unit_price":         10.0,
	}); rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when creating Bricks listing inside Cement vendor category, got %d: %s", rec.Code, rec.Body.String())
	}
}

func TestProvider_UpdateBusinessLocation(t *testing.T) {
	h, store, userID := setupProviderTest(t)
	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(userID, models.RoleProvider))

	// 1. Seed a pending registration -> update location must be rejected (not approved yet)
	ctx := context.Background()
	err := store.Vendor().SubmitGlobalVendorRegistration(ctx, &models.GlobalVendorRegistration{
		UserID:             userID,
		LegalName:          "Apex Traders",
		BusinessName:       "Apex Bricks",
		BusinessType:       "sole_proprietorship",
		BusinessAddress:    json.RawMessage(`{"street":"Old Yard","city":"Hyderabad","latitude":17.4401,"longitude":78.3489,"coverage_radius_km":5}`),
		OperatingLocations: []string{"Hyderabad"},
		ContactPhone:       "+919876543210",
	})
	if err != nil {
		t.Fatalf("failed to seed registration: %v", err)
	}

	doPut := func(payload map[string]interface{}) *httptest.ResponseRecorder {
		b, _ := json.Marshal(payload)
		req := httptest.NewRequest(http.MethodPut, "/api/v1/vendor/business-location", bytes.NewReader(b))
		w := httptest.NewRecorder()
		mux.ServeHTTP(w, req)
		return w
	}

	if w := doPut(map[string]interface{}{
		"business_address": map[string]interface{}{
			"street":             "New Road",
			"city":               "Hyderabad",
			"latitude":           17.4948,
			"longitude":          78.3996,
			"coverage_radius_km": 15.0,
		},
	}); w.Code == http.StatusOK {
		t.Fatalf("expected unapproved vendor location update to be blocked, got 200")
	}

	// 2. Approve the registration
	reg, err := store.Vendor().GetGlobalVendorRegistration(ctx, userID)
	if err != nil {
		t.Fatalf("failed to fetch seeded registration: %v", err)
	}
	reg.Status = "approved"

	// 3. Invalid radius (0) must return 400
	if w := doPut(map[string]interface{}{
		"business_address": map[string]interface{}{
			"street":             "KPHB Phase 3",
			"city":               "Hyderabad",
			"latitude":           17.4948,
			"longitude":          78.3996,
			"coverage_radius_km": 0,
		},
	}); w.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for zero coverage radius, got %d: %s", w.Code, w.Body.String())
	}

	// 4. Valid update succeeds and preserves approved status
	w := doPut(map[string]interface{}{
		"business_address": map[string]interface{}{
			"shop_building":      "Plot 42",
			"street":             "KPHB Phase 3",
			"city":               "Kukatpally",
			"state":              "Telangana",
			"pin_code":           "500072",
			"latitude":           17.4948,
			"longitude":          78.3996,
			"coverage_radius_km": 18.5,
		},
	})
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200 updating vendor location, got %d: %s", w.Code, w.Body.String())
	}

	var resp struct {
		Success bool                            `json:"success"`
		Data    models.GlobalVendorRegistration `json:"data"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	if resp.Data.Status != "approved" {
		t.Fatalf("expected status to remain 'approved', got %q", resp.Data.Status)
	}
	var updatedAddr map[string]interface{}
	_ = json.Unmarshal(resp.Data.BusinessAddress, &updatedAddr)
	if updatedAddr["city"] != "Kukatpally" || updatedAddr["coverage_radius_km"] != 18.5 {
		t.Fatalf("unexpected updated business_address: %v", updatedAddr)
	}
	if len(resp.Data.OperatingLocations) != 1 || resp.Data.OperatingLocations[0] != "Kukatpally" {
		t.Fatalf("expected operating_locations=['Kukatpally'], got %v", resp.Data.OperatingLocations)
	}
}

func TestProvider_ComponentInheritanceAndExclusion(t *testing.T) {
	h, store, userID := setupProviderTest(t)
	ctx := context.Background()

	// Seed Main Service + Child Leaf Category
	mainID := uuid.New()
	childID := uuid.New()
	if err := store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:           mainID,
		Name:         "Construction",
		Slug:         "construction-inherit-test",
		CategoryType: "container",
		IsActive:     true,
	}); err != nil {
		t.Fatalf("create main category: %v", err)
	}

	transportID := uuid.New()
	unloadingID := uuid.New()
	for _, c := range []*models.ServiceComponent{
		{ID: transportID, ComponentKey: "transport", DisplayName: "Transport", PricingType: models.PricingTypeDistanceMatrix, IsActive: true},
		{ID: unloadingID, ComponentKey: "unloading", DisplayName: "Unloading", PricingType: models.PricingTypeUnitMultiplier, IsActive: true},
	} {
		if err := store.Packages().CreateServiceComponent(ctx, c); err != nil {
			t.Fatalf("create component: %v", err)
		}
		if err := store.Packages().MapComponentToService(ctx, &models.ServiceComponentMapping{
			ID:                    uuid.New(),
			MainServiceID:         mainID,
			ComponentID:           c.ID,
			AllowVendorInclusion:  true,
			AllowVendorOptional:   true,
			AllowCustomerArranged: true,
			AllowExclusion:        true,
		}); err != nil {
			t.Fatalf("map component: %v", err)
		}
	}

	// Child excludes Unloading via excluded_component_ids in booking_rules
	if err := store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:                    childID,
		ParentID:              &mainID,
		Name:                  "Design Consult",
		Slug:                  "design-consult-inherit-test",
		CategoryType:          "direct_order",
		PermittedListingTypes: []string{"direct_order"},
		AllowListings:         true,
		BookingRules:          json.RawMessage(fmt.Sprintf(`{"excluded_component_ids":[%q]}`, unloadingID.String())),
		IsActive:              true,
	}); err != nil {
		t.Fatalf("create child category: %v", err)
	}

	// Approve vendor so globalGate allows GET permitted-components
	_ = store.Vendor().SubmitGlobalVendorRegistration(ctx, &models.GlobalVendorRegistration{
		UserID:             userID,
		LegalName:          "Test Co",
		BusinessName:       "Test Co",
		BusinessType:       "sole_proprietorship",
		BusinessAddress:    json.RawMessage(`{"street":"Road 1","city":"Hyderabad","latitude":17.44,"longitude":78.34,"coverage_radius_km":10}`),
		OperatingLocations: []string{"Hyderabad"},
		ContactPhone:       "+919876543210",
	})
	reg, _ := store.Vendor().GetGlobalVendorRegistration(ctx, userID)
	reg.Status = "approved"

	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(userID, models.RoleProvider))

	req := httptest.NewRequest(http.MethodGet, "/api/v1/vendor/services/"+childID.String()+"/permitted-components", nil)
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", w.Code, w.Body.String())
	}

	var resp struct {
		Data struct {
			Items []models.ServiceComponentMapping `json:"items"`
		} `json:"data"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	if len(resp.Data.Items) != 1 || resp.Data.Items[0].ComponentID != transportID {
		t.Fatalf("expected only Transport after child exclusion, got %+v", resp.Data.Items)
	}
}

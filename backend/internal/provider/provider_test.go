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

	// 4. Submit complete registration -> Must succeed and transition to pending_review
	completeBody := map[string]interface{}{
		"legal_name":          "Acme Services LLP",
		"business_name":       "Acme Services LLP",
		"business_type":       "private_limited",
		"pan_number":          "ABCDE1234F",
		"operating_address":   map[string]interface{}{"street": "123 Market St", "city": "Hyderabad"},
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
		"listing_type":       "service",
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

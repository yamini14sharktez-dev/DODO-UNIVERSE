package admin_test

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"dodo-universe-backend/internal/admin"
	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/servicemgmt"
	"dodo-universe-backend/internal/storage"

	"github.com/google/uuid"
)

func TestHomeServiceSections_AdminConfigAndCustomerEligibility(t *testing.T) {
	store := database.NewMemoryStore()
	ctx := context.Background()

	mainBricks := uuid.New()
	mainCement := uuid.New()
	mainEmpty := uuid.New()
	subRedBricks := uuid.New()
	archivedMain := uuid.New()
	now := time.Now().UTC()

	for _, c := range []*models.ServiceCategory{
		{ID: mainBricks, Name: "Bricks", Slug: "bricks-hs", IconURL: "https://cdn.example/bricks.webp", IsActive: true},
		{ID: mainCement, Name: "Cement", Slug: "cement-hs", IconURL: "https://cdn.example/cement.webp", IsActive: true},
		{ID: mainEmpty, Name: "Labour", Slug: "labour-hs", IconURL: "https://cdn.example/labour.webp", IsActive: true},
		{ID: subRedBricks, ParentID: &mainBricks, Name: "Red Bricks", Slug: "red-bricks-hs", IsActive: true},
		{ID: archivedMain, Name: "Archived Svc", Slug: "archived-hs", IsActive: true, ArchivedAt: &now},
	} {
		if err := store.Admin().CreateCategory(ctx, c); err != nil {
			t.Fatalf("CreateCategory: %v", err)
		}
	}

	// Approved vendors: Bricks vendor at (17.44, 78.39, r=10km), Cement vendor far at (17.75, 78.39, r=10km).
	nearVendor := uuid.New()
	farVendor := uuid.New()
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:          nearVendor,
		Status:          "approved",
		LegalName:       "Near Bricks",
		BusinessName:    "Near Bricks",
		BusinessAddress: json.RawMessage(`{"city":"Hyderabad","latitude":17.44,"longitude":78.39,"coverage_radius_km":10}`),
	})
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:          farVendor,
		Status:          "approved",
		LegalName:       "Far Cement",
		BusinessName:    "Far Cement",
		BusinessAddress: json.RawMessage(`{"city":"Medchal","latitude":17.75,"longitude":78.39,"coverage_radius_km":10}`),
	})

	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID:             uuid.New(),
		VendorID:       nearVendor,
		VendorName:     "Near Bricks",
		CategoryID:     subRedBricks,
		Title:          "Red Clay Units",
		ListingType:    "direct_order",
		UnitPrice:      12,
		IsActive:       true,
		ApprovalStatus: "approved",
	})
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID:             uuid.New(),
		VendorID:       farVendor,
		VendorName:     "Far Cement",
		CategoryID:     mainCement,
		Title:          "OPC Bags",
		ListingType:    "direct_order",
		UnitPrice:      380,
		IsActive:       true,
		ApprovalStatus: "approved",
	})

	const jwtSecret = "test-admin-secret-home-sections-32b!"
	svc := admin.NewServiceWithStorages(store, storage.NewMemoryDocumentStorage(), storage.NewMemoryImageStorage(), jwtSecret, 60, 7)
	mux := http.NewServeMux()
	admin.NewHandler(svc).RegisterRoutes(mux, func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			next.ServeHTTP(w, r)
		})
	})
	servicemgmt.NewHandler(servicemgmt.NewService(store)).RegisterRoutes(mux)

	// 1. Reject adding subcategory or archived Main Service
	badSubReq := httptest.NewRequest(http.MethodPut, "/api/v1/admin/home-sections/our_services", bytes.NewReader([]byte(
		`{"items":[{"category_id":"`+subRedBricks.String()+`","is_active":true}]}`,
	)))
	badSubRec := httptest.NewRecorder()
	mux.ServeHTTP(badSubRec, badSubReq)
	if badSubRec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 rejecting subcategory, got %d: %s", badSubRec.Code, badSubRec.Body.String())
	}

	badArchReq := httptest.NewRequest(http.MethodPut, "/api/v1/admin/home-sections/popular_services", bytes.NewReader([]byte(
		`{"items":[{"category_id":"`+archivedMain.String()+`","is_active":true}]}`,
	)))
	badArchRec := httptest.NewRecorder()
	mux.ServeHTTP(badArchRec, badArchReq)
	if badArchRec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 rejecting archived main service, got %d: %s", badArchRec.Code, badArchRec.Body.String())
	}

	// 2. Configure Our Services: [Labour (0 vendors, active), Bricks (active), Cement (inactive)]
	ourReq := httptest.NewRequest(http.MethodPut, "/api/v1/admin/home-sections/our_services", bytes.NewReader([]byte(
		`{"items":[
			{"category_id":"`+mainEmpty.String()+`","is_active":true},
			{"category_id":"`+mainBricks.String()+`","is_active":true},
			{"category_id":"`+mainCement.String()+`","is_active":false}
		]}`,
	)))
	ourRec := httptest.NewRecorder()
	mux.ServeHTTP(ourRec, ourReq)
	if ourRec.Code != http.StatusOK {
		t.Fatalf("expected 200 saving our_services, got %d: %s", ourRec.Code, ourRec.Body.String())
	}

	// 3. Configure Popular Services: [Cement (active, far vendor), Bricks (active, near vendor), Labour (active, 0 vendors)]
	popReq := httptest.NewRequest(http.MethodPut, "/api/v1/admin/home-sections/popular_services", bytes.NewReader([]byte(
		`{"items":[
			{"category_id":"`+mainCement.String()+`","is_active":true},
			{"category_id":"`+mainBricks.String()+`","is_active":true},
			{"category_id":"`+mainEmpty.String()+`","is_active":true}
		]}`,
	)))
	popRec := httptest.NewRecorder()
	mux.ServeHTTP(popRec, popReq)
	if popRec.Code != http.StatusOK {
		t.Fatalf("expected 200 saving popular_services, got %d: %s", popRec.Code, popRec.Body.String())
	}

	// 4. Customer Home WITH coordinates (17.44, 78.39):
	//    - Our Services: [Labour (0 options), Bricks (1 option)] -> Cement excluded because inactive; Labour shown despite 0 options!
	//    - Popular Services: [Cement, Bricks, Labour] -> displays ALL active Admin-configured Main Services regardless of vendor count or delivery radius!
	custNear := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/home-sections?lat=17.44&lng=78.39", nil)
	custNearRec := httptest.NewRecorder()
	mux.ServeHTTP(custNearRec, custNear)
	if custNearRec.Code != http.StatusOK {
		t.Fatalf("expected 200 customer home-sections, got %d: %s", custNearRec.Code, custNearRec.Body.String())
	}
	var nearWrap struct {
		Data models.HomeServiceSectionsResponse `json:"data"`
	}
	_ = json.Unmarshal(custNearRec.Body.Bytes(), &nearWrap)
	if !nearWrap.Data.LocationVerified {
		t.Fatalf("expected LocationVerified=true")
	}
	if len(nearWrap.Data.OurServices) != 2 || nearWrap.Data.OurServices[0].CategoryID != mainEmpty || nearWrap.Data.OurServices[1].CategoryID != mainBricks {
		t.Fatalf("unexpected OurServices order/items: %+v", nearWrap.Data.OurServices)
	}
	if len(nearWrap.Data.PopularServices) != 3 ||
		nearWrap.Data.PopularServices[0].CategoryID != mainCement ||
		nearWrap.Data.PopularServices[1].CategoryID != mainBricks ||
		nearWrap.Data.PopularServices[2].CategoryID != mainEmpty {
		t.Fatalf("expected all 3 active Admin PopularServices in configured order for near address, got %+v", nearWrap.Data.PopularServices)
	}
	for _, p := range nearWrap.Data.PopularServices {
		if p.WithinRadius != nil {
			t.Fatalf("PopularServices must not depend on or attach WithinRadius: %+v", p)
		}
	}

	// 5. Customer Home WITHOUT coordinates (and with far coordinates):
	//    - Popular Services still shows the exact same 3 Admin-configured active Main Services [Cement, Bricks, Labour].
	custUnver := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/home-sections", nil)
	custUnverRec := httptest.NewRecorder()
	mux.ServeHTTP(custUnverRec, custUnver)
	var unverWrap struct {
		Data models.HomeServiceSectionsResponse `json:"data"`
	}
	_ = json.Unmarshal(custUnverRec.Body.Bytes(), &unverWrap)
	if unverWrap.Data.LocationVerified || unverWrap.Data.LocationNotice != "address_required" {
		t.Fatalf("expected unverified notice without coords, got verified=%v notice=%q", unverWrap.Data.LocationVerified, unverWrap.Data.LocationNotice)
	}
	if len(unverWrap.Data.PopularServices) != 3 ||
		unverWrap.Data.PopularServices[0].CategoryID != mainCement ||
		unverWrap.Data.PopularServices[1].CategoryID != mainBricks ||
		unverWrap.Data.PopularServices[2].CategoryID != mainEmpty {
		t.Fatalf("expected 3 PopularServices without coords, got %+v", unverWrap.Data.PopularServices)
	}

	// 6. Provider discovery still enforces vendor delivery radius strictly.
	discFar := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/vendors?category_id="+mainBricks.String()+"&lat=17.2474&lng=78.9586", nil)
	discFarRec := httptest.NewRecorder()
	mux.ServeHTTP(discFarRec, discFar)
	if discFarRec.Code != http.StatusOK {
		t.Fatalf("expected 200 catalog vendors, got %d", discFarRec.Code)
	}
	var discWrap struct {
		Data struct {
			Total int `json:"total"`
		} `json:"data"`
	}
	_ = json.Unmarshal(discFarRec.Body.Bytes(), &discWrap)
	if discWrap.Data.Total != 0 {
		t.Fatalf("expected 0 eligible Bricks vendors for Panthangi out-of-radius coords, got %d", discWrap.Data.Total)
	}
}

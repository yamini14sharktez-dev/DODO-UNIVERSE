package servicemgmt_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/servicemgmt"

	"github.com/google/uuid"
)

func seedCatalogTestStore(t *testing.T) (database.Store, uuid.UUID, uuid.UUID, uuid.UUID) {
	t.Helper()
	store := database.NewMemoryStore()
	ctx := context.Background()

	rootCatID := uuid.New()
	subCatID := uuid.New()
	otherCatID := uuid.New()

	for _, c := range []*models.ServiceCategory{
		{ID: rootCatID, Name: "Electrician Services", Slug: "electrician-services", IsActive: true},
		{ID: subCatID, ParentID: &rootCatID, Name: "Wiring & Switches", Slug: "wiring-switches", IsActive: true},
		{ID: otherCatID, Name: "Cleaning Services", Slug: "cleaning-services", IsActive: true},
	} {
		if err := store.Admin().CreateCategory(ctx, c); err != nil {
			t.Fatalf("CreateCategory failed: %v", err)
		}
	}

	approvedVendor1 := uuid.New()
	approvedVendor2 := uuid.New()
	pendingVendor := uuid.New()

	// Globally approved vendor 1 (has sensitive PII that must NOT leak publicly)
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:          approvedVendor1,
		Status:          "approved",
		LegalName:       "Mandula Electricals Pvt Ltd",
		BusinessName:    "Mandula Electricals",
		BusinessType:    "pvt_ltd",
		BusinessAddress: json.RawMessage(`{"line1":"Plot 9","city":"Hyderabad","state":"Telangana"}`),
		ContactPhone:    "+919876500001",
		ContactEmail:    "secret@mandula.example",
		PANNumber:       "ABCDE1234F",
		GSTNumber:       "36ABCDE1234F1Z5",
		AadhaarLast4:    "4321",
	})

	// Globally approved vendor 2
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:          approvedVendor2,
		Status:          "approved",
		LegalName:       "Silver Home Pros",
		BusinessName:    "Silver Home Pros",
		BusinessType:    "individual",
		BusinessAddress: json.RawMessage(`{"city":"Bengaluru"}`),
		ContactPhone:    "+919876500002",
	})

	// Unapproved (pending) vendor — must NEVER appear
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:       pendingVendor,
		Status:       "pending_review",
		LegalName:    "Unverified Co",
		BusinessName: "Unverified Co",
	})

	listings := []*models.ProductListing{
		// Vendor 1 has TWO listings in Electrician Services (root + child) -> still counts as 1 unique vendor!
		{
			ID:             uuid.New(),
			VendorID:       approvedVendor1,
			VendorName:     "Mandula Electricals",
			CategoryID:     rootCatID,
			CategoryName:   "Electrician Services",
			Title:          "MCB Board Inspection",
			ListingType:    "appointment_booking",
			UnitPrice:      499,
			ApprovalStatus: "approved",
			IsActive:       true,
		},
		{
			ID:             uuid.New(),
			VendorID:       approvedVendor1,
			VendorName:     "Mandula Electricals",
			CategoryID:     subCatID,
			CategoryName:   "Wiring & Switches",
			Title:          "Switchboard Replacement",
			ListingType:    "appointment_booking",
			UnitPrice:      799,
			ApprovalStatus: "approved",
			IsActive:       true,
		},
		// Vendor 1 inactive listing in Cleaning Services — must NOT count Vendor 1 in Cleaning!
		{
			ID:             uuid.New(),
			VendorID:       approvedVendor1,
			VendorName:     "Mandula Electricals",
			CategoryID:     otherCatID,
			CategoryName:   "Cleaning Services",
			Title:          "Paused Cleaning",
			ListingType:    "appointment_booking",
			UnitPrice:      999,
			ApprovalStatus: "approved",
			IsActive:       false,
		},
		// Vendor 2 active approved listing in Electrician Services
		{
			ID:             uuid.New(),
			VendorID:       approvedVendor2,
			VendorName:     "Silver Home Pros",
			CategoryID:     rootCatID,
			CategoryName:   "Electrician Services",
			Title:          "Ceiling Fan Installation",
			ListingType:    "appointment_booking",
			UnitPrice:      250,
			ApprovalStatus: "approved",
			IsActive:       true,
		},
		// Pending vendor listing — must be excluded even if listing is marked approved/active
		{
			ID:             uuid.New(),
			VendorID:       pendingVendor,
			VendorName:     "Unverified Co",
			CategoryID:     rootCatID,
			CategoryName:   "Electrician Services",
			Title:          "Unverified Listing",
			ListingType:    "appointment_booking",
			UnitPrice:      199,
			ApprovalStatus: "approved",
			IsActive:       true,
		},
	}
	for _, l := range listings {
		if err := store.Admin().CreateListing(ctx, l); err != nil {
			t.Fatalf("CreateListing failed: %v", err)
		}
	}

	return store, rootCatID, subCatID, otherCatID
}

func TestListCatalogVendors_UniqueApprovedCountsFiltersAndPrivacy(t *testing.T) {
	store, rootCatID, subCatID, otherCatID := seedCatalogTestStore(t)
	mux := http.NewServeMux()
	servicemgmt.NewHandler(servicemgmt.NewService(store)).RegisterRoutes(mux)

	// 1. All vendors across categories
	req := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/vendors", nil)
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", rec.Code, rec.Body.String())
	}

	bodyStr := rec.Body.String()
	// Privacy assertions: no PII/KYC fields leaked
	for _, forbidden := range []string{
		"ABCDE1234F", "36ABCDE1234F1Z5", "4321",
		"+919876500001", "secret@mandula.example", "Plot 9",
		"Unverified Co",
	} {
		if strings.Contains(bodyStr, forbidden) {
			t.Fatalf("public vendor catalog leaked sensitive/unapproved value %q in %s", forbidden, bodyStr)
		}
	}

	var resp struct {
		Success bool                              `json:"success"`
		Data    servicemgmt.VendorCatalogResponse `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode failed: %v", err)
	}
	if resp.Data.Total != 2 {
		t.Fatalf("expected 2 unique globally approved vendors, got %d", resp.Data.Total)
	}
	if got := resp.Data.CategoryVendorCounts[rootCatID.String()]; got != 2 {
		t.Fatalf("expected 2 unique vendors in root Electrician Services, got %d", got)
	}
	if got := resp.Data.CategoryVendorCounts[subCatID.String()]; got != 1 {
		t.Fatalf("expected 1 unique vendor in Wiring & Switches, got %d", got)
	}
	if got := resp.Data.CategoryVendorCounts[otherCatID.String()]; got != 0 {
		t.Fatalf("expected 0 vendors in Cleaning Services (only inactive listing), got %d", got)
	}

	// 2. Price filter (< 300) should return only Silver Home Pros (250)
	reqPrice := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/vendors?category_id="+rootCatID.String()+"&max_price=300", nil)
	recPrice := httptest.NewRecorder()
	mux.ServeHTTP(recPrice, reqPrice)
	if recPrice.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d", recPrice.Code)
	}
	var priceResp struct {
		Data servicemgmt.VendorCatalogResponse `json:"data"`
	}
	_ = json.Unmarshal(recPrice.Body.Bytes(), &priceResp)
	if priceResp.Data.Total != 1 || priceResp.Data.Vendors[0].BusinessName != "Silver Home Pros" {
		t.Fatalf("expected only Silver Home Pros under ₹300, got %+v", priceResp.Data.Vendors)
	}
}

func TestSearchCatalog_ReturnsCategoriesListingsAndVendors(t *testing.T) {
	store := database.NewMemoryStore()
	ctx := context.Background()
	catID := uuid.New()
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:       catID,
		Name:     "Solar Panels SearchCat",
		Slug:     "solar-panels-searchcat",
		IsActive: true,
	})
	vendorID := uuid.New()
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:       vendorID,
		Status:       "approved",
		LegalName:    "SunGrid Energy",
		BusinessName: "SunGrid Energy",
		BusinessType: "pvt_ltd",
	})
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID:             uuid.New(),
		VendorID:       vendorID,
		VendorName:     "SunGrid Energy",
		CategoryID:     catID,
		CategoryName:   "Solar Panels SearchCat",
		Title:          "3kW Rooftop Solar Kit",
		ListingType:    "product_installation",
		UnitPrice:      125000,
		ApprovalStatus: "approved",
		IsActive:       true,
	})

	mux := http.NewServeMux()
	servicemgmt.NewHandler(servicemgmt.NewService(store)).RegisterRoutes(mux)

	// Search by vendor keyword "SunGrid"
	req := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/search?q=SunGrid", nil)
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", rec.Code, rec.Body.String())
	}
	var resp struct {
		Data servicemgmt.CatalogSearchResponse `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode failed: %v", err)
	}
	if len(resp.Data.Vendors) != 1 || resp.Data.Vendors[0].BusinessName != "SunGrid Energy" {
		t.Fatalf("expected SunGrid Energy vendor match, got %+v", resp.Data.Vendors)
	}
	if len(resp.Data.Listings) != 1 {
		t.Fatalf("expected 1 active approved listing for SunGrid, got %d", len(resp.Data.Listings))
	}

	// Search by category keyword "Solar Panels SearchCat"
	reqCat := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/search?q=Solar%20Panels%20SearchCat", nil)
	recCat := httptest.NewRecorder()
	mux.ServeHTTP(recCat, reqCat)
	var catResp struct {
		Data servicemgmt.CatalogSearchResponse `json:"data"`
	}
	_ = json.Unmarshal(recCat.Body.Bytes(), &catResp)
	if len(catResp.Data.Categories) != 1 {
		t.Fatalf("expected 1 Solar Panels SearchCat category match, got %d", len(catResp.Data.Categories))
	}
}

func TestListPublicBanners_FilteringOrderingConfigAndHierarchy(t *testing.T) {
	store := database.NewMemoryStore()
	ctx := context.Background()

	rootID := uuid.New()
	archivedRootID := uuid.New()
	archivedChildID := uuid.New()
	predefID := uuid.New()
	sfx := uuid.NewString()[:6]

	for _, c := range []*models.ServiceCategory{
		{ID: rootID, Name: "PubMain " + sfx, Slug: "pubmain-" + sfx, IsActive: true, CategoryType: "container"},
		{ID: predefID, ParentID: &rootID, Name: "PubPredef " + sfx, Slug: "pubpredef-" + sfx, IsActive: true, CategoryType: "bookable_service", AllowListings: true},
		{ID: archivedRootID, Name: "ArchRoot " + sfx, Slug: "archroot-" + sfx, IsActive: true, CategoryType: "container"},
		{ID: archivedChildID, ParentID: &archivedRootID, Name: "ArchChild " + sfx, Slug: "archchild-" + sfx, IsActive: true, CategoryType: "bookable_service", AllowListings: true},
	} {
		if err := store.Admin().CreateCategory(ctx, c); err != nil {
			t.Fatalf("CreateCategory failed: %v", err)
		}
	}
	if err := store.Admin().ArchiveMainService(ctx, archivedRootID); err != nil {
		t.Fatalf("ArchiveMainService failed: %v", err)
	}

	now := time.Now().UTC()
	past := now.Add(-2 * time.Hour)
	future := now.Add(2 * time.Hour)
	creatorID := uuid.New()

	// Configure carousel settings via system_settings
	if err := store.Admin().UpdateSetting(ctx, models.BannerCarouselConfigSettingKey, models.BannerCarouselConfig{
		AutoRotateEnabled:       false,
		RotationIntervalSeconds: 9,
		ManualNavigationEnabled: true,
	}, creatorID); err != nil {
		t.Fatalf("UpdateSetting failed: %v", err)
	}

	seedBanners := []*models.PromotionalBanner{
		{
			ID:                    uuid.New(),
			Name:                  "Order 2 Predef",
			ImageURL:              "https://example.com/b2.png",
			Title:                 "Second Slide",
			DestinationType:       models.BannerDestinationPredefinedService,
			DestinationCategoryID: &predefID,
			DisplayOrder:          2,
			StartsAt:              &past,
			EndsAt:                &future,
			IsActive:              true,
			IsPublished:           true,
			CreatedBy:             &creatorID,
		},
		{
			ID:              uuid.New(),
			Name:            "Order 1 Static",
			ImageURL:        "https://example.com/b1.png",
			Title:           "First Slide",
			DestinationType: models.BannerDestinationNone,
			DisplayOrder:    1,
			IsActive:        true,
			IsPublished:     true,
		},
		{
			ID:              uuid.New(),
			Name:            "Draft Unpublished",
			ImageURL:        "https://example.com/draft.png",
			DestinationType: models.BannerDestinationNone,
			DisplayOrder:    0,
			IsActive:        true,
			IsPublished:     false,
		},
		{
			ID:              uuid.New(),
			Name:            "Inactive",
			ImageURL:        "https://example.com/inactive.png",
			DestinationType: models.BannerDestinationNone,
			DisplayOrder:    0,
			IsActive:        false,
			IsPublished:     true,
		},
		{
			ID:              uuid.New(),
			Name:            "Future Scheduled",
			ImageURL:        "https://example.com/future.png",
			DestinationType: models.BannerDestinationNone,
			DisplayOrder:    0,
			StartsAt:        &future,
			IsActive:        true,
			IsPublished:     true,
		},
		{
			ID:              uuid.New(),
			Name:            "Expired",
			ImageURL:        "https://example.com/expired.png",
			DestinationType: models.BannerDestinationNone,
			DisplayOrder:    0,
			EndsAt:          &past,
			IsActive:        true,
			IsPublished:     true,
		},
		{
			ID:                    uuid.New(),
			Name:                  "Archived Target Chain",
			ImageURL:              "https://example.com/archived.png",
			DestinationType:       models.BannerDestinationPredefinedService,
			DestinationCategoryID: &archivedChildID,
			DisplayOrder:          0,
			IsActive:              true,
			IsPublished:           true,
		},
	}

	for _, b := range seedBanners {
		if err := store.Admin().CreatePromotionalBanner(ctx, b); err != nil {
			t.Fatalf("CreatePromotionalBanner failed: %v", err)
		}
	}

	mux := http.NewServeMux()
	servicemgmt.NewHandler(servicemgmt.NewService(store)).RegisterRoutes(mux)

	req := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/banners", nil)
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 OK, got %d: %s", rec.Code, rec.Body.String())
	}
	if cc := rec.Header().Get("Cache-Control"); cc != "no-store" {
		t.Fatalf("expected Cache-Control: no-store, got %q", cc)
	}
	if strings.Contains(rec.Body.String(), creatorID.String()) {
		t.Fatalf("public banners payload must not expose admin CreatedBy UUID")
	}

	var resp struct {
		Data models.PublicPromotionalBannersResponse `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode failed: %v", err)
	}
	if len(resp.Data.Banners) != 2 {
		t.Fatalf("expected exactly 2 eligible banners, got %d: %+v", len(resp.Data.Banners), resp.Data.Banners)
	}
	if resp.Data.Banners[0].Name != "Order 1 Static" || resp.Data.Banners[1].Name != "Order 2 Predef" {
		t.Fatalf("unexpected banner ordering: %+v -> %+v", resp.Data.Banners[0].Name, resp.Data.Banners[1].Name)
	}
	if resp.Data.CarouselConfig.AutoRotateEnabled || resp.Data.CarouselConfig.RotationIntervalSeconds != 9 || !resp.Data.CarouselConfig.ManualNavigationEnabled {
		t.Fatalf("unexpected carousel_config in public response: %+v", resp.Data.CarouselConfig)
	}
}

func float64Ptr(v float64) *float64 { return &v }

func TestBusinessFirstSearch_RadiusPrecedenceAvailabilityAndSecurity(t *testing.T) {
	store := database.NewMemoryStore()
	ctx := context.Background()

	bricksID := uuid.New()
	redBricksID := uuid.New()
	archivedBricksID := uuid.New()
	cementID := uuid.New()
	plumbingID := uuid.New()

	archTime := time.Now().UTC().Add(-time.Hour)
	for _, c := range []*models.ServiceCategory{
		{ID: bricksID, Name: "Bricks", Slug: "bricks", IsActive: true},
		{ID: redBricksID, ParentID: &bricksID, Name: "Red Clay Bricks", Slug: "red-clay-bricks", IsActive: true},
		{ID: archivedBricksID, ParentID: &bricksID, Name: "Archived Bricks", Slug: "archived-bricks", IsActive: true, ArchivedAt: &archTime},
		{ID: cementID, Name: "Cement", Slug: "cement", IsActive: true},
		{ID: plumbingID, Name: "Plumbing", Slug: "plumbing", IsActive: true},
	} {
		if err := store.Admin().CreateCategory(ctx, c); err != nil {
			t.Fatalf("CreateCategory failed: %v", err)
		}
	}

	yaminiID := uuid.New()
	farVendorID := uuid.New()
	serviceVendorID := uuid.New()
	suspendedVendorID := uuid.New()

	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:          yaminiID,
		Status:          "approved",
		LegalName:       "Yamini Traders Pvt Ltd",
		BusinessName:    "Yamini Traders",
		BusinessType:    "individual",
		BusinessAddress: json.RawMessage(`{"city":"Hyderabad","latitude":17.44,"longitude":78.39,"coverage_radius_km":10}`),
	})
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:          farVendorID,
		Status:          "approved",
		LegalName:       "Far Bricks Co",
		BusinessName:    "Far Bricks Co",
		BusinessType:    "individual",
		BusinessAddress: json.RawMessage(`{"city":"Medchal","latitude":17.70,"longitude":78.39,"coverage_radius_km":15}`),
	})
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:          serviceVendorID,
		Status:          "approved",
		LegalName:       "QuickFix Plumbers",
		BusinessName:    "QuickFix Plumbers",
		BusinessType:    "individual",
		BusinessAddress: json.RawMessage(`{"city":"Hyderabad","latitude":17.44,"longitude":78.39,"coverage_radius_km":10}`),
	})
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:          suspendedVendorID,
		Status:          "suspended",
		LegalName:       "Suspended Bricks",
		BusinessName:    "Suspended Bricks",
		BusinessType:    "individual",
		BusinessAddress: json.RawMessage(`{"city":"Hyderabad","latitude":17.44,"longitude":78.39,"coverage_radius_km":10}`),
	})

	for _, l := range []*models.ProductListing{
		// Yamini eligible brick listing (listing tries to set service_radius_km=50, must NOT expand global 10km!)
		{
			ID:               uuid.New(),
			VendorID:         yaminiID,
			VendorName:       "Yamini Traders",
			CategoryID:       redBricksID,
			CategoryName:     "Red Clay Bricks",
			Title:            "Kiln Fired Units",
			ListingType:      "direct_order",
			UnitPrice:        12,
			FinalPrice:       12,
			PricingUnit:      "piece",
			AvailableStock:   float64Ptr(500),
			ApprovalStatus:   "approved",
			IsActive:         true,
			ReviewNotes:      "INTERNAL_ADMIN_NOTE_SECRET",
			ServiceRules:     json.RawMessage(`{"is_available":true,"service_radius_km":50}`),
		},
		// Yamini zero stock product -> must be excluded
		{
			ID:             uuid.New(),
			VendorID:       yaminiID,
			VendorName:     "Yamini Traders",
			CategoryID:     redBricksID,
			CategoryName:   "Red Clay Bricks",
			Title:          "Out of Stock Bricks",
			ListingType:    "direct_order",
			UnitPrice:      10,
			AvailableStock: float64Ptr(0),
			ApprovalStatus: "approved",
			IsActive:       true,
		},
		// Yamini explicitly unavailable product -> must be excluded
		{
			ID:             uuid.New(),
			VendorID:       yaminiID,
			VendorName:     "Yamini Traders",
			CategoryID:     redBricksID,
			CategoryName:   "Red Clay Bricks",
			Title:          "Paused Bricks",
			ListingType:    "direct_order",
			UnitPrice:      11,
			AvailableStock: float64Ptr(100),
			ApprovalStatus: "approved",
			IsActive:       true,
			ServiceRules:   json.RawMessage(`{"is_available":false}`),
		},
		// Yamini other category listing (Cement) -> present in complete business catalogue
		{
			ID:             uuid.New(),
			VendorID:       yaminiID,
			VendorName:     "Yamini Traders",
			CategoryID:     cementID,
			CategoryName:   "Cement",
			Title:          "OPC 53 Cement",
			ListingType:    "direct_order",
			UnitPrice:      380,
			AvailableStock: float64Ptr(200),
			ApprovalStatus: "approved",
			IsActive:       true,
		},
		// Yamini archived subcategory listing -> must be excluded
		{
			ID:             uuid.New(),
			VendorID:       yaminiID,
			VendorName:     "Yamini Traders",
			CategoryID:     archivedBricksID,
			CategoryName:   "Archived Bricks",
			Title:          "Legacy Brick",
			ListingType:    "direct_order",
			UnitPrice:      9,
			AvailableStock: float64Ptr(50),
			ApprovalStatus: "approved",
			IsActive:       true,
		},
		// Far vendor ~29km away from (17.44, 78.39)
		{
			ID:             uuid.New(),
			VendorID:       farVendorID,
			VendorName:     "Far Bricks Co",
			CategoryID:     redBricksID,
			CategoryName:   "Red Clay Bricks",
			Title:          "Highway Red Bricks",
			ListingType:    "direct_order",
			UnitPrice:      14,
			AvailableStock: float64Ptr(900),
			ApprovalStatus: "approved",
			IsActive:       true,
		},
		// Bookable service with zero stock -> must remain eligible
		{
			ID:             uuid.New(),
			VendorID:       serviceVendorID,
			VendorName:     "QuickFix Plumbers",
			CategoryID:     plumbingID,
			CategoryName:   "Plumbing",
			Title:          "Pipe Leak Repair",
			ListingType:    "appointment_booking",
			UnitPrice:      499,
			AvailableStock: float64Ptr(0),
			ApprovalStatus: "approved",
			IsActive:       true,
			ServiceRules:   json.RawMessage(`{"is_available":true}`),
		},
		// Suspended vendor -> always excluded
		{
			ID:             uuid.New(),
			VendorID:       suspendedVendorID,
			VendorName:     "Suspended Bricks",
			CategoryID:     redBricksID,
			CategoryName:   "Red Clay Bricks",
			Title:          "Blocked Bricks",
			ListingType:    "direct_order",
			UnitPrice:      8,
			AvailableStock: float64Ptr(100),
			ApprovalStatus: "approved",
			IsActive:       true,
		},
	} {
		if err := store.Admin().CreateListing(ctx, l); err != nil {
			t.Fatalf("CreateListing failed: %v", err)
		}
	}

	mux := http.NewServeMux()
	servicemgmt.NewHandler(servicemgmt.NewService(store)).RegisterRoutes(mux)

	// 1. Search "Bricks" WITH customer coordinates (~8km from Yamini? Wait: 17.51, 78.39 is ~7.78km from 17.44, 78.39, inside Yamini 10km, outside Far 15km (~21km))
	// And check 17.56, 78.39 (~13.3km from Yamini -> exceeds Yamini global 10km even though listing service_radius_km=50!)
	reqNearYamini := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/search?q=Bricks&lat=17.45&lng=78.39", nil)
	recNearYamini := httptest.NewRecorder()
	mux.ServeHTTP(recNearYamini, reqNearYamini)
	if recNearYamini.Code != http.StatusOK {
		t.Fatalf("search failed: %d %s", recNearYamini.Code, recNearYamini.Body.String())
	}
	if strings.Contains(recNearYamini.Body.String(), "INTERNAL_ADMIN_NOTE_SECRET") {
		t.Fatalf("public search leaked admin ReviewNotes")
	}
	var searchNear struct {
		Data servicemgmt.CatalogSearchResponse `json:"data"`
	}
	_ = json.Unmarshal(recNearYamini.Body.Bytes(), &searchNear)
	if !searchNear.Data.LocationVerified || len(searchNear.Data.Vendors) != 1 || searchNear.Data.Vendors[0].VendorID != yaminiID {
		t.Fatalf("expected only Yamini Traders inside radius for Bricks, got verified=%v vendors=%+v", searchNear.Data.LocationVerified, searchNear.Data.Vendors)
	}
	if len(searchNear.Data.Listings) != 1 || searchNear.Data.Listings[0].Title != "Kiln Fired Units" {
		t.Fatalf("expected only active available stocked Kiln Fired Units, got %+v", searchNear.Data.Listings)
	}

	// 2. Global radius cap check: at 17.56, 78.39 (~13.3km from Yamini 10km global, despite listing radius=50), Yamini must be excluded!
	reqCap := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/search?q=Bricks&lat=17.56&lng=78.39", nil)
	recCap := httptest.NewRecorder()
	mux.ServeHTTP(recCap, reqCap)
	var searchCap struct {
		Data servicemgmt.CatalogSearchResponse `json:"data"`
	}
	_ = json.Unmarshal(recCap.Body.Bytes(), &searchCap)
	for _, v := range searchCap.Data.Vendors {
		if v.VendorID == yaminiID {
			t.Fatalf("listing service_radius_km must never expand approved global coverage_radius_km")
		}
	}

	// 3. Search WITHOUT coordinates returns both approved Brick vendors as location_verified=false (never claiming within_radius)
	reqNoCoords := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/search?q=Bricks", nil)
	recNoCoords := httptest.NewRecorder()
	mux.ServeHTTP(recNoCoords, reqNoCoords)
	var searchNoCoords struct {
		Data servicemgmt.CatalogSearchResponse `json:"data"`
	}
	_ = json.Unmarshal(recNoCoords.Body.Bytes(), &searchNoCoords)
	if searchNoCoords.Data.LocationVerified || searchNoCoords.Data.LocationNotice != "address_required" {
		t.Fatalf("expected unverified location state without coords, got verified=%v notice=%q", searchNoCoords.Data.LocationVerified, searchNoCoords.Data.LocationNotice)
	}
	if len(searchNoCoords.Data.Vendors) != 2 {
		t.Fatalf("expected 2 unverified approved Brick vendors without coords, got %+v", searchNoCoords.Data.Vendors)
	}
	for _, v := range searchNoCoords.Data.Vendors {
		if v.WithinRadius != nil || v.DistanceKM != nil {
			t.Fatalf("must not claim distance eligibility without customer coordinates: %+v", v)
		}
	}

	// 4. Bookable service with stock=0 remains eligible
	reqSvc := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/search?q=Plumbing&lat=17.45&lng=78.39", nil)
	recSvc := httptest.NewRecorder()
	mux.ServeHTTP(recSvc, reqSvc)
	var searchSvc struct {
		Data servicemgmt.CatalogSearchResponse `json:"data"`
	}
	_ = json.Unmarshal(recSvc.Body.Bytes(), &searchSvc)
	if len(searchSvc.Data.Vendors) != 1 || searchSvc.Data.Vendors[0].VendorID != serviceVendorID {
		t.Fatalf("expected QuickFix Plumbers despite stock=0 on bookable service, got %+v", searchSvc.Data.Vendors)
	}

	// 5. Business catalogue endpoint returns ONLY Yamini's eligible listings (both Bricks AND Cement) with backend vendor_id enforcement
	reqBiz := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/vendors/"+yaminiID.String()+"/listings?q=Bricks&lat=17.45&lng=78.39", nil)
	recBiz := httptest.NewRecorder()
	mux.ServeHTTP(recBiz, reqBiz)
	if recBiz.Code != http.StatusOK {
		t.Fatalf("expected 200 for Yamini catalogue, got %d: %s", recBiz.Code, recBiz.Body.String())
	}
	var bizResp struct {
		Data servicemgmt.VendorPublicCatalogueResponse `json:"data"`
	}
	_ = json.Unmarshal(recBiz.Body.Bytes(), &bizResp)
	if len(bizResp.Data.Listings) != 2 {
		t.Fatalf("expected 2 complete eligible listings for Yamini (Bricks + Cement), got %+v", bizResp.Data.Listings)
	}
	if len(bizResp.Data.MatchedListingIDs) != 1 {
		t.Fatalf("expected 1 Bricks-matched listing ID highlighted, got %+v", bizResp.Data.MatchedListingIDs)
	}
	for _, l := range bizResp.Data.Listings {
		if l.VendorID != yaminiID {
			t.Fatalf("business catalogue leaked foreign vendor listing %s", l.VendorID)
		}
	}

	// 6. Out-of-radius business catalogue still shows catalogue but explicitly marks within_radius=false
	reqFarBiz := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/vendors/"+farVendorID.String()+"/listings?lat=17.44&lng=78.39", nil)
	recFarBiz := httptest.NewRecorder()
	mux.ServeHTTP(recFarBiz, reqFarBiz)
	var farBizResp struct {
		Data servicemgmt.VendorPublicCatalogueResponse `json:"data"`
	}
	_ = json.Unmarshal(recFarBiz.Body.Bytes(), &farBizResp)
	if !farBizResp.Data.LocationVerified || farBizResp.Data.Vendor.WithinRadius == nil || *farBizResp.Data.Vendor.WithinRadius {
		t.Fatalf("expected Far Bricks Co catalogue to indicate within_radius=false for far address, got %+v", farBizResp.Data.Vendor)
	}
	if len(farBizResp.Data.Listings) != 1 {
		t.Fatalf("expected Far Bricks Co complete catalogue still displayed, got %+v", farBizResp.Data.Listings)
	}

	// 7. Suspended vendor catalogue returns 404
	reqSusp := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/vendors/"+suspendedVendorID.String()+"/listings", nil)
	recSusp := httptest.NewRecorder()
	mux.ServeHTTP(recSusp, reqSusp)
	if recSusp.Code != http.StatusNotFound {
		t.Fatalf("expected 404 for suspended vendor catalogue, got %d", recSusp.Code)
	}
}

func TestCatalog_VendorSpecificCategoriesIsolationAndSearch(t *testing.T) {
	store := database.NewMemoryStore()
	ctx := context.Background()

	bricksRootID := uuid.New()
	claySubID := uuid.New()
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:       bricksRootID,
		Name:     "Bricks",
		Slug:     "bricks",
		IsActive: true,
	})
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:       claySubID,
		ParentID: &bricksRootID,
		Name:     "Construction Bricks",
		Slug:     "construction-bricks",
		IsActive: true,
	})

	yaminiID := uuid.New()
	abcID := uuid.New()
	plainVendorID := uuid.New()

	for _, v := range []struct {
		id   uuid.UUID
		name string
	}{
		{yaminiID, "Yamini Traders"},
		{abcID, "ABC Traders"},
		{plainVendorID, "Plain Bricks Co"},
	} {
		_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
			ID:              uuid.New(),
			UserID:          v.id,
			Status:          "approved",
			LegalName:       v.name,
			BusinessName:    v.name,
			BusinessType:    "proprietorship",
			BusinessAddress: json.RawMessage(`{"city":"Hyderabad","latitude":17.44,"longitude":78.39,"coverage_radius_km":25}`),
		})
	}

	// Yamini hierarchy: Red Bricks -> Standard Bricks; Fly Ash Bricks (empty)
	yaminiRed := &models.VendorCategory{ID: uuid.New(), VendorID: yaminiID, MainServiceID: bricksRootID, Name: "Red Bricks", SortOrder: 0, IsActive: true}
	yaminiStd := &models.VendorCategory{ID: uuid.New(), VendorID: yaminiID, MainServiceID: bricksRootID, ParentID: &yaminiRed.ID, Name: "Standard Bricks", SortOrder: 0, IsActive: true}
	yaminiEmpty := &models.VendorCategory{ID: uuid.New(), VendorID: yaminiID, MainServiceID: bricksRootID, Name: "Fly Ash Bricks", SortOrder: 1, IsActive: true}

	// ABC hierarchy: Hollow Bricks -> 4-inch Bricks; 6-inch Bricks (only has pending listing -> must be hidden)
	abcHollow := &models.VendorCategory{ID: uuid.New(), VendorID: abcID, MainServiceID: bricksRootID, Name: "Hollow Bricks", SortOrder: 0, IsActive: true}
	abcFourInch := &models.VendorCategory{ID: uuid.New(), VendorID: abcID, MainServiceID: bricksRootID, ParentID: &abcHollow.ID, Name: "4-inch Bricks", SortOrder: 0, IsActive: true}
	abcSixInch := &models.VendorCategory{ID: uuid.New(), VendorID: abcID, MainServiceID: bricksRootID, ParentID: &abcHollow.ID, Name: "6-inch Bricks", SortOrder: 1, IsActive: true}

	for _, vc := range []*models.VendorCategory{yaminiRed, yaminiStd, yaminiEmpty, abcHollow, abcFourInch, abcSixInch} {
		if err := store.Vendor().CreateVendorCategory(ctx, vc); err != nil {
			t.Fatalf("CreateVendorCategory failed: %v", err)
		}
	}

	for _, l := range []*models.ProductListing{
		{
			ID:               uuid.New(),
			VendorID:         yaminiID,
			VendorName:       "Yamini Traders",
			CategoryID:       claySubID,
			VendorCategoryID: &yaminiStd.ID,
			Title:            "Kiln Masonry Block",
			ListingType:      "direct_order",
			UnitPrice:        10,
			AvailableStock:   float64Ptr(100),
			ApprovalStatus:   "approved",
			IsActive:         true,
		},
		{
			ID:             uuid.New(),
			VendorID:       yaminiID,
			VendorName:     "Yamini Traders",
			CategoryID:     claySubID,
			Title:          "Wire Cut Clay Unit",
			ListingType:    "direct_order",
			UnitPrice:      12,
			AvailableStock: float64Ptr(50),
			ApprovalStatus: "approved",
			IsActive:       true,
		},
		{
			ID:               uuid.New(),
			VendorID:         abcID,
			VendorName:       "ABC Traders",
			CategoryID:       claySubID,
			VendorCategoryID: &abcFourInch.ID,
			Title:            "Compact Concrete Masonry",
			ListingType:      "direct_order",
			UnitPrice:        45,
			AvailableStock:   float64Ptr(100),
			ApprovalStatus:   "approved",
			IsActive:         true,
		},
		{
			ID:               uuid.New(),
			VendorID:         abcID,
			VendorName:       "ABC Traders",
			CategoryID:       claySubID,
			VendorCategoryID: &abcSixInch.ID,
			Title:            "Unapproved Heavy Block",
			ListingType:      "direct_order",
			UnitPrice:        60,
			AvailableStock:   float64Ptr(100),
			ApprovalStatus:   "pending",
			IsActive:         true,
		},
		{
			ID:             uuid.New(),
			VendorID:       plainVendorID,
			VendorName:     "Plain Bricks Co",
			CategoryID:     claySubID,
			Title:          "Direct Clay Unit",
			ListingType:    "direct_order",
			UnitPrice:      9,
			AvailableStock: float64Ptr(100),
			ApprovalStatus: "approved",
			IsActive:       true,
		},
	} {
		if err := store.Admin().CreateListing(ctx, l); err != nil {
			t.Fatalf("CreateListing failed: %v", err)
		}
	}

	mux := http.NewServeMux()
	servicemgmt.NewHandler(servicemgmt.NewService(store)).RegisterRoutes(mux)

	// 1. Yamini catalogue contains ONLY Yamini's active non-empty vendor categories (Red Bricks & Standard Bricks), plus ungrouped listing
	reqY := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/vendors/"+yaminiID.String()+"/listings?lat=17.45&lng=78.39", nil)
	recY := httptest.NewRecorder()
	mux.ServeHTTP(recY, reqY)
	if recY.Code != http.StatusOK {
		t.Fatalf("Yamini catalogue failed (%d): %s", recY.Code, recY.Body.String())
	}
	var respY struct {
		Data servicemgmt.VendorPublicCatalogueResponse `json:"data"`
	}
	_ = json.Unmarshal(recY.Body.Bytes(), &respY)
	if len(respY.Data.VendorCategories) != 2 {
		t.Fatalf("expected 2 non-empty Yamini vendor categories (Red Bricks, Standard Bricks), got %+v", respY.Data.VendorCategories)
	}
	for _, vc := range respY.Data.VendorCategories {
		if vc.VendorID != yaminiID || vc.Name == "Hollow Bricks" || vc.Name == "Fly Ash Bricks" {
			t.Fatalf("unexpected category in Yamini catalogue: %+v", vc)
		}
	}
	var sawGrouped, sawUngrouped bool
	for _, l := range respY.Data.Listings {
		if l.Title == "Kiln Masonry Block" {
			sawGrouped = true
			if l.VendorCategoryID == nil || *l.VendorCategoryID != yaminiStd.ID || l.VendorCategoryPath != "Red Bricks › Standard Bricks" {
				t.Fatalf("expected vendor category path on grouped listing, got %+v", l)
			}
		}
		if l.Title == "Wire Cut Clay Unit" && l.VendorCategoryID == nil {
			sawUngrouped = true
		}
	}
	if !sawGrouped || !sawUngrouped {
		t.Fatalf("expected both grouped and ungrouped listings for Yamini, sawGrouped=%v sawUngrouped=%v", sawGrouped, sawUngrouped)
	}

	// 2. Customer global search matches custom vendor subgroup name ("4-inch") even though listing title does not contain it
	reqSearch := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/search?q=4-inch&lat=17.45&lng=78.39", nil)
	recSearch := httptest.NewRecorder()
	mux.ServeHTTP(recSearch, reqSearch)
	if recSearch.Code != http.StatusOK {
		t.Fatalf("search failed: %d %s", recSearch.Code, recSearch.Body.String())
	}
	var searchResp struct {
		Data servicemgmt.CatalogSearchResponse `json:"data"`
	}
	_ = json.Unmarshal(recSearch.Body.Bytes(), &searchResp)
	if len(searchResp.Data.Listings) != 1 || searchResp.Data.Listings[0].Title != "Compact Concrete Masonry" {
		t.Fatalf("expected custom subgroup search to match ABC's 4-inch Bricks listing only, got %+v", searchResp.Data.Listings)
	}
	if len(searchResp.Data.Vendors) != 1 || searchResp.Data.Vendors[0].VendorID != abcID {
		t.Fatalf("expected vendor search result to include ABC Traders only, got %+v", searchResp.Data.Vendors)
	}

	// 3. ABC catalogue query highlights matched vendor category IDs and omits empty/pending 6-inch Bricks
	reqA := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/vendors/"+abcID.String()+"/listings?q=4-inch&lat=17.45&lng=78.39", nil)
	recA := httptest.NewRecorder()
	mux.ServeHTTP(recA, reqA)
	var respA struct {
		Data servicemgmt.VendorPublicCatalogueResponse `json:"data"`
	}
	_ = json.Unmarshal(recA.Body.Bytes(), &respA)
	if len(respA.Data.VendorCategories) != 2 || len(respA.Data.Listings) != 1 {
		t.Fatalf("expected 2 ABC categories (Hollow + 4-inch) & 1 approved listing, got cats=%+v listings=%+v", respA.Data.VendorCategories, respA.Data.Listings)
	}
	if len(respA.Data.MatchedVendorCategoryIDs) == 0 || len(respA.Data.MatchedListingIDs) != 1 {
		t.Fatalf("expected matched vendor category & listing IDs for query '4-inch', got catMatches=%+v listingMatches=%+v", respA.Data.MatchedVendorCategoryIDs, respA.Data.MatchedListingIDs)
	}

	// 4. Vendor with no custom categories returns empty VendorCategories and intact direct listings
	reqP := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/vendors/"+plainVendorID.String()+"/listings?lat=17.45&lng=78.39", nil)
	recP := httptest.NewRecorder()
	mux.ServeHTTP(recP, reqP)
	var respP struct {
		Data servicemgmt.VendorPublicCatalogueResponse `json:"data"`
	}
	_ = json.Unmarshal(recP.Body.Bytes(), &respP)
	if len(respP.Data.VendorCategories) != 0 || len(respP.Data.Listings) != 1 || respP.Data.Listings[0].VendorCategoryID != nil {
		t.Fatalf("expected plain vendor fallback without custom groups, got cats=%+v listings=%+v", respP.Data.VendorCategories, respP.Data.Listings)
	}
}

func TestCatalog_ArchiveAndRestoreParentVendorCategory(t *testing.T) {
	store := database.NewMemoryStore()
	ctx := context.Background()

	bricksRootID := uuid.New()
	claySubID := uuid.New()
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID: bricksRootID, Name: "Bricks", Slug: "bricks-arch", IsActive: true,
	})
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID: claySubID, ParentID: &bricksRootID, Name: "Clay Bricks", Slug: "clay-arch", IsActive: true,
	})

	vendorID := uuid.New()
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		ID:              uuid.New(),
		UserID:          vendorID,
		Status:          "approved",
		LegalName:       "Yamini Traders",
		BusinessName:    "Yamini Traders",
		BusinessType:    "proprietorship",
		BusinessAddress: json.RawMessage(`{"city":"Hyderabad","latitude":17.44,"longitude":78.39,"coverage_radius_km":25}`),
	})

	parentVC := &models.VendorCategory{ID: uuid.New(), VendorID: vendorID, MainServiceID: bricksRootID, Name: "Red Bricks", IsActive: true}
	childVC := &models.VendorCategory{ID: uuid.New(), VendorID: vendorID, MainServiceID: bricksRootID, ParentID: &parentVC.ID, Name: "Standard Bricks", IsActive: true}
	_ = store.Vendor().CreateVendorCategory(ctx, parentVC)
	_ = store.Vendor().CreateVendorCategory(ctx, childVC)

	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID:               uuid.New(),
		VendorID:         vendorID,
		VendorName:       "Yamini Traders",
		CategoryID:       claySubID,
		VendorCategoryID: &childVC.ID,
		Title:            "Kiln Masonry Unit",
		ListingType:      "direct_order",
		UnitPrice:        12,
		AvailableStock:   float64Ptr(100),
		ApprovalStatus:   "approved",
		IsActive:         true,
	})

	mux := http.NewServeMux()
	servicemgmt.NewHandler(servicemgmt.NewService(store)).RegisterRoutes(mux)

	fetch := func() servicemgmt.VendorPublicCatalogueResponse {
		req := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/vendors/"+vendorID.String()+"/listings?lat=17.45&lng=78.39", nil)
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("catalogue failed (%d): %s", rec.Code, rec.Body.String())
		}
		var out struct {
			Data servicemgmt.VendorPublicCatalogueResponse `json:"data"`
		}
		_ = json.Unmarshal(rec.Body.Bytes(), &out)
		return out.Data
	}

	// 1. Before archive: both parent and child visible, listing carries full path
	before := fetch()
	if len(before.VendorCategories) != 2 || len(before.Listings) != 1 || before.Listings[0].VendorCategoryPath != "Red Bricks › Standard Bricks" {
		t.Fatalf("expected 2 active categories and full path before archive, got cats=%+v listings=%+v", before.VendorCategories, before.Listings)
	}

	// 2. Archive parent (is_active = false): parent AND descendant hidden from customer categories, listing remains intact
	parentVC.IsActive = false
	_ = store.Vendor().UpdateVendorCategory(ctx, parentVC)
	archived := fetch()
	if len(archived.VendorCategories) != 0 {
		t.Fatalf("expected archived parent and its descendant to be hidden from customer catalogue, got %+v", archived.VendorCategories)
	}
	if len(archived.Listings) != 1 || archived.Listings[0].VendorCategoryPath != "" {
		t.Fatalf("expected listing to remain intact without archived group path, got %+v", archived.Listings)
	}

	// 3. Restore parent (is_active = true): both parent and descendant reappear
	parentVC.IsActive = true
	_ = store.Vendor().UpdateVendorCategory(ctx, parentVC)
	restored := fetch()
	if len(restored.VendorCategories) != 2 || restored.Listings[0].VendorCategoryPath != "Red Bricks › Standard Bricks" {
		t.Fatalf("expected restored categories and path to reappear, got cats=%+v listings=%+v", restored.VendorCategories, restored.Listings)
	}
}

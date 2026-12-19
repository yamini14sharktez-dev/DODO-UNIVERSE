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

	avail1 := 1000.0
	avail2 := 1000.0
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID:             uuid.New(),
		VendorID:       nearVendor,
		VendorName:     "Near Bricks",
		CategoryID:     subRedBricks,
		Title:          "Red Clay Units",
		ListingType:    "direct_order",
		UnitPrice:      12,
		AvailableStock: &avail1,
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
		AvailableStock: &avail2,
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
	//    - Popular Services: 0 bookings yet, but Bricks vendor serves (17.44, 78.39) -> shows nearby [Bricks] via nearby_platform_popular!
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
	if nearWrap.Data.PopularSource != "nearby_platform_popular" ||
		len(nearWrap.Data.PopularServices) != 1 ||
		nearWrap.Data.PopularServices[0].CategoryID != mainBricks {
		t.Fatalf("expected nearby [Bricks] for near address with 0 bookings, got source=%q items=%+v", nearWrap.Data.PopularSource, nearWrap.Data.PopularServices)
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

func TestHomeServiceSections_PopularRankedByLocationBookingsAndFallback(t *testing.T) {
	store := database.NewMemoryStore()
	ctx := context.Background()

	mainBricks := uuid.New()
	mainCement := uuid.New()
	mainPlumbing := uuid.New()
	subRedBricks := uuid.New()
	subOPC := uuid.New()
	subPipe := uuid.New()

	for _, c := range []*models.ServiceCategory{
		{ID: mainBricks, Name: "Bricks", Slug: "bricks-pop", IsActive: true},
		{ID: mainCement, Name: "Cement", Slug: "cement-pop", IsActive: true},
		{ID: mainPlumbing, Name: "Plumbing", Slug: "plumbing-pop", IsActive: true},
		{ID: subRedBricks, ParentID: &mainBricks, Name: "Red Bricks", Slug: "red-bricks-pop", IsActive: true},
		{ID: subOPC, ParentID: &mainCement, Name: "OPC Cement", Slug: "opc-cement-pop", IsActive: true},
		{ID: subPipe, ParentID: &mainPlumbing, Name: "Pipe Repair", Slug: "pipe-repair-pop", IsActive: true},
	} {
		if err := store.Admin().CreateCategory(ctx, c); err != nil {
			t.Fatalf("CreateCategory: %v", err)
		}
	}

	// Vendors in Hyderabad (17.44, 78.39, r=20km) and Mumbai (19.07, 72.87, r=20km)
	hydVendor := uuid.New()
	mumVendor := uuid.New()
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:          hydVendor,
		Status:          "approved",
		LegalName:       "Hyd Supplier",
		BusinessName:    "Hyd Supplier",
		BusinessAddress: json.RawMessage(`{"city":"Hyderabad","latitude":17.44,"longitude":78.39,"coverage_radius_km":20}`),
	})
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:          mumVendor,
		Status:          "approved",
		LegalName:       "Mumbai Plumbers",
		BusinessName:    "Mumbai Plumbers",
		BusinessAddress: json.RawMessage(`{"city":"Mumbai","latitude":19.07,"longitude":72.87,"coverage_radius_km":20}`),
	})

	bricksListingID := uuid.New()
	cementListingID := uuid.New()
	plumbingListingID := uuid.New()
	availB := 1000.0
	availC := 1000.0
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID: bricksListingID, VendorID: hydVendor, VendorName: "Hyd Supplier",
		CategoryID: subRedBricks, Title: "Red Bricks", ListingType: "direct_order",
		UnitPrice: 12, AvailableStock: &availB, IsActive: true, ApprovalStatus: "approved",
	})
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID: cementListingID, VendorID: hydVendor, VendorName: "Hyd Supplier",
		CategoryID: subOPC, Title: "OPC 50kg", ListingType: "direct_order",
		UnitPrice: 380, AvailableStock: &availC, IsActive: true, ApprovalStatus: "approved",
	})
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID: plumbingListingID, VendorID: mumVendor, VendorName: "Mumbai Plumbers",
		CategoryID: subPipe, Title: "Pipe Fix", ListingType: "service_booking",
		UnitPrice: 500, IsActive: true, ApprovalStatus: "approved",
	})

	// Admin curated fallback list: [Plumbing, Bricks]
	_ = store.Admin().ReplaceHomeServiceSection(ctx, models.HomeSectionPopularServices, []*models.HomeServiceSectionItem{
		{ID: uuid.New(), SectionType: models.HomeSectionPopularServices, CategoryID: mainPlumbing, DisplayOrder: 0, IsActive: true},
		{ID: uuid.New(), SectionType: models.HomeSectionPopularServices, CategoryID: mainBricks, DisplayOrder: 1, IsActive: true},
	})

	// Create real orders:
	// - 2 confirmed Cement orders in Hyderabad
	// - 1 completed Bricks order in Hyderabad + 2 cancelled Bricks orders (cancelled must be ignored!)
	// - 5 completed Plumbing orders in Mumbai (must NOT appear for Hyderabad!)
	custID := uuid.New()
	for i := 0; i < 2; i++ {
		_ = store.Orders().CreateProductOrder(ctx, &models.AdminOrder{
			ID: uuid.New(), OrderType: "product_order", CustomerID: custID, VendorID: hydVendor,
			ListingID: &cementListingID, Status: "confirmed", TotalAmount: 380,
			OrderDetails: json.RawMessage(`{"delivery_lat":17.44,"delivery_lng":78.39}`),
		})
	}
	_ = store.Orders().CreateProductOrder(ctx, &models.AdminOrder{
		ID: uuid.New(), OrderType: "product_order", CustomerID: custID, VendorID: hydVendor,
		ListingID: &bricksListingID, Status: "completed", TotalAmount: 120,
		OrderDetails: json.RawMessage(`{"delivery_lat":17.44,"delivery_lng":78.39}`),
	})
	for i := 0; i < 2; i++ {
		cancelledID := uuid.New()
		_ = store.Orders().CreateProductOrder(ctx, &models.AdminOrder{
			ID: cancelledID, OrderType: "product_order", CustomerID: custID, VendorID: hydVendor,
			ListingID: &bricksListingID, Status: "pending", TotalAmount: 120,
			OrderDetails: json.RawMessage(`{"delivery_lat":17.44,"delivery_lng":78.39}`),
		})
		_ = store.Orders().TransitionOrderStatus(ctx, cancelledID, "pending", "cancelled", "customer", &custID, "changed mind")
	}
	for i := 0; i < 5; i++ {
		_ = store.Orders().CreateProductOrder(ctx, &models.AdminOrder{
			ID: uuid.New(), OrderType: "service_booking", CustomerID: custID, VendorID: mumVendor,
			ListingID: &plumbingListingID, Status: "completed", TotalAmount: 500,
			OrderDetails: json.RawMessage(`{"delivery_lat":19.07,"delivery_lng":72.87}`),
		})
	}

	mux := http.NewServeMux()
	servicemgmt.NewHandler(servicemgmt.NewService(store)).RegisterRoutes(mux)

	// 1. Hyderabad (17.44, 78.39): Cement (2 bookings) first, Bricks (1 booking) second; Mumbai Plumbing excluded!
	hydReq := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/home-sections?lat=17.44&lng=78.39", nil)
	hydRec := httptest.NewRecorder()
	mux.ServeHTTP(hydRec, hydReq)
	if hydRec.Code != http.StatusOK {
		t.Fatalf("expected 200 for Hyderabad, got %d: %s", hydRec.Code, hydRec.Body.String())
	}
	var hydWrap struct {
		Data models.HomeServiceSectionsResponse `json:"data"`
	}
	_ = json.Unmarshal(hydRec.Body.Bytes(), &hydWrap)
	if hydWrap.Data.PopularSource != "location_bookings" {
		t.Fatalf("expected popular_source=location_bookings, got %q", hydWrap.Data.PopularSource)
	}
	if len(hydWrap.Data.PopularServices) != 2 ||
		hydWrap.Data.PopularServices[0].CategoryID != mainCement || hydWrap.Data.PopularServices[0].BookingCount != 2 ||
		hydWrap.Data.PopularServices[1].CategoryID != mainBricks || hydWrap.Data.PopularServices[1].BookingCount != 1 {
		b, _ := json.Marshal(hydWrap.Data.PopularServices)
		t.Fatalf("expected [Cement(2), Bricks(1)] for Hyderabad, got %s", string(b))
	}

	// 2. Bangalore (12.97, 77.59) — 0 local bookings, but nearby vendors exist for Bricks & Plumbing!
	//    Must show only nearby available services ranked by overall platform bookings: Plumbing (5) first, Bricks (1) second.
	blrVendor := uuid.New()
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:          blrVendor,
		Status:          "approved",
		LegalName:       "BLR Multi",
		BusinessName:    "BLR Multi",
		BusinessAddress: json.RawMessage(`{"city":"Bangalore","latitude":12.97,"longitude":77.59,"coverage_radius_km":20}`),
	})
	availBlr := 1000.0
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID: uuid.New(), VendorID: blrVendor, VendorName: "BLR Multi",
		CategoryID: subRedBricks, Title: "BLR Bricks", ListingType: "direct_order",
		UnitPrice: 12, AvailableStock: &availBlr, IsActive: true, ApprovalStatus: "approved",
	})
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID: uuid.New(), VendorID: blrVendor, VendorName: "BLR Multi",
		CategoryID: subPipe, Title: "BLR Pipe", ListingType: "service_booking",
		UnitPrice: 500, IsActive: true, ApprovalStatus: "approved",
	})

	blrReq := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/home-sections?lat=12.97&lng=77.59", nil)
	blrRec := httptest.NewRecorder()
	mux.ServeHTTP(blrRec, blrReq)
	if blrRec.Code != http.StatusOK {
		t.Fatalf("expected 200 for Bangalore, got %d: %s", blrRec.Code, blrRec.Body.String())
	}
	var blrWrap struct {
		Data models.HomeServiceSectionsResponse `json:"data"`
	}
	_ = json.Unmarshal(blrRec.Body.Bytes(), &blrWrap)
	if blrWrap.Data.PopularSource != "nearby_platform_popular" {
		t.Fatalf("expected popular_source=nearby_platform_popular for Bangalore, got %q", blrWrap.Data.PopularSource)
	}
	if len(blrWrap.Data.PopularServices) != 2 ||
		blrWrap.Data.PopularServices[0].CategoryID != mainPlumbing ||
		blrWrap.Data.PopularServices[1].CategoryID != mainBricks ||
		blrWrap.Data.PopularServices[0].BookingCount != 0 {
		b, _ := json.Marshal(blrWrap.Data.PopularServices)
		t.Fatalf("expected nearby platform-popular [Plumbing, Bricks] with booking_count=0 for Bangalore, got %s", string(b))
	}

	// 3. Delhi (28.61, 77.20) — 0 bookings AND 0 nearby vendors: falls back cleanly to Admin's curated Popular Services!
	delhiReq := httptest.NewRequest(http.MethodGet, "/api/v1/catalog/home-sections?lat=28.61&lng=77.20", nil)
	delhiRec := httptest.NewRecorder()
	mux.ServeHTTP(delhiRec, delhiReq)
	if delhiRec.Code != http.StatusOK {
		t.Fatalf("expected 200 for Delhi, got %d: %s", delhiRec.Code, delhiRec.Body.String())
	}
	var delhiWrap struct {
		Data models.HomeServiceSectionsResponse `json:"data"`
	}
	_ = json.Unmarshal(delhiRec.Body.Bytes(), &delhiWrap)
	if delhiWrap.Data.PopularSource != "admin_curated" {
		t.Fatalf("expected fallback popular_source=admin_curated for Delhi, got %q", delhiWrap.Data.PopularSource)
	}
	if len(delhiWrap.Data.PopularServices) != 2 ||
		delhiWrap.Data.PopularServices[0].CategoryID != mainPlumbing ||
		delhiWrap.Data.PopularServices[1].CategoryID != mainBricks {
		t.Fatalf("expected Admin curated fallback [Plumbing, Bricks] for Delhi, got %+v", delhiWrap.Data.PopularServices)
	}
}

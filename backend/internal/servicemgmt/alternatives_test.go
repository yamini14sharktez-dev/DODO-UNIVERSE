package servicemgmt_test

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/servicemgmt"
	"github.com/google/uuid"
)

func TestAlternativeVendors_AllSevenGatesAndPartialSeparation(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()

	mainBricksID := uuid.New()
	leafBurntID := uuid.New()
	otherLeafID := uuid.New()

	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID: mainBricksID, Name: "Bricks Alt", Slug: "bricks-alt", CategoryType: "container", IsActive: true,
	})
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID: leafBurntID, ParentID: &mainBricksID, Name: "Burnt Clay Bricks", Slug: "burnt-clay-alt", CategoryType: "direct_order", IsActive: true,
	})
	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID: otherLeafID, ParentID: &mainBricksID, Name: "AAC Blocks", Slug: "aac-alt", CategoryType: "direct_order", IsActive: true,
	})

	refVendor := uuid.New()
	goodVendor := uuid.New()
	partialVendor := uuid.New()
	nullStockVendor := uuid.New()
	unapprovedServiceVendor := uuid.New()
	farVendor := uuid.New()

	seedVendor := func(uid uuid.UUID, name string, lat, lng, radius float64, serviceApproved bool) {
		addr, _ := json.Marshal(map[string]interface{}{
			"city": "Hyderabad", "latitude": lat, "longitude": lng, "coverage_radius_km": radius,
		})
		_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
			UserID: uid, BusinessName: name, LegalName: name, Status: "approved", BusinessAddress: addr,
		})
		status := "pending"
		if serviceApproved {
			status = "approved"
		}
		_ = store.Vendor().CreateServiceApplication(ctx, &models.VendorApplication{
			ID: uuid.New(), UserID: uid, CategoryID: &mainBricksID, BusinessName: name, Status: status,
		})
	}

	seedVendor(refVendor, "Ref Bricks", 17.44, 78.39, 25, true)
	seedVendor(goodVendor, "Good Bricks Co", 17.45, 78.40, 25, true)
	seedVendor(partialVendor, "Partial Bricks Co", 17.44, 78.39, 25, true)
	seedVendor(nullStockVendor, "Unknown Stock Co", 17.44, 78.39, 25, true)
	seedVendor(unapprovedServiceVendor, "NoServiceApp Co", 17.44, 78.39, 25, false)
	seedVendor(farVendor, "Mumbai Far Bricks", 19.07, 72.87, 10, true)

	availLow := 20.0
	availFull := 500.0
	availPart := 40.0
	refListingID := uuid.New()
	goodListingID := uuid.New()
	partialListingID := uuid.New()

	listings := []*models.ProductListing{
		{ID: refListingID, VendorID: refVendor, CategoryID: leafBurntID, Title: "First Class Burnt Clay Bricks", ListingType: "direct_order", PricingUnit: "piece", UnitPrice: 12, FinalPrice: 12, MinOrderQuantity: 10, AvailableStock: &availLow, StockTrackingMode: models.StockModeTracked, IsActive: true, ApprovalStatus: "approved"},
		// Passes all 7 gates (exact product + sufficient stock + dual-gate approved + nearby)
		{ID: goodListingID, VendorID: goodVendor, CategoryID: leafBurntID, Title: "First Class Burnt Clay Bricks", ListingType: "direct_order", PricingUnit: "piece", UnitPrice: 13, FinalPrice: 13, MinOrderQuantity: 10, AvailableStock: &availFull, StockTrackingMode: models.StockModeTracked, IsActive: true, ApprovalStatus: "approved"},
		// Same leaf & dual approved, but ONLY 40 available (< 100 requested) -> must appear ONLY in PartialStockOnly
		{ID: partialListingID, VendorID: partialVendor, CategoryID: leafBurntID, Title: "First Class Burnt Clay Bricks", ListingType: "direct_order", PricingUnit: "piece", UnitPrice: 11, FinalPrice: 11, MinOrderQuantity: 10, AvailableStock: &availPart, StockTrackingMode: models.StockModeTracked, IsActive: true, ApprovalStatus: "approved"},
		// Wrong pricing unit ("lot" != "piece") -> excluded
		{ID: uuid.New(), VendorID: goodVendor, CategoryID: leafBurntID, Title: "First Class Burnt Clay Bricks", ListingType: "direct_order", PricingUnit: "lot", UnitPrice: 5000, FinalPrice: 5000, MinOrderQuantity: 1, AvailableStock: &availFull, StockTrackingMode: models.StockModeTracked, IsActive: true, ApprovalStatus: "approved"},
		// Wrong subcategory -> excluded (not matching solely on main category!)
		{ID: uuid.New(), VendorID: goodVendor, CategoryID: otherLeafID, Title: "First Class Burnt Clay Bricks", ListingType: "direct_order", PricingUnit: "piece", UnitPrice: 10, FinalPrice: 10, MinOrderQuantity: 10, AvailableStock: &availFull, StockTrackingMode: models.StockModeTracked, IsActive: true, ApprovalStatus: "approved"},
		// NULL stock on tracked listing -> excluded (never treated as unlimited)
		{ID: uuid.New(), VendorID: nullStockVendor, CategoryID: leafBurntID, Title: "First Class Burnt Clay Bricks", ListingType: "direct_order", PricingUnit: "piece", UnitPrice: 10, FinalPrice: 10, MinOrderQuantity: 10, AvailableStock: nil, StockTrackingMode: models.StockModeTracked, IsActive: true, ApprovalStatus: "approved"},
		// Missing VendorApplication approval -> excluded
		{ID: uuid.New(), VendorID: unapprovedServiceVendor, CategoryID: leafBurntID, Title: "First Class Burnt Clay Bricks", ListingType: "direct_order", PricingUnit: "piece", UnitPrice: 10, FinalPrice: 10, MinOrderQuantity: 10, AvailableStock: &availFull, StockTrackingMode: models.StockModeTracked, IsActive: true, ApprovalStatus: "approved"},
		// Outside radius -> excluded
		{ID: uuid.New(), VendorID: farVendor, CategoryID: leafBurntID, Title: "First Class Burnt Clay Bricks", ListingType: "direct_order", PricingUnit: "piece", UnitPrice: 10, FinalPrice: 10, MinOrderQuantity: 10, AvailableStock: &availFull, StockTrackingMode: models.StockModeTracked, IsActive: true, ApprovalStatus: "approved"},
	}
	for _, l := range listings {
		_ = store.Admin().CreateListing(ctx, l)
		lid := l.ID
		t.Cleanup(func() { _ = store.Admin().DeleteListing(context.Background(), lid) })
	}
	t.Cleanup(func() {
		for _, vid := range []uuid.UUID{refVendor, goodVendor, partialVendor, nullStockVendor, unapprovedServiceVendor, farVendor} {
			_ = store.Vendor().SaveGlobalVendorDraft(context.Background(), &models.GlobalVendorRegistration{
				UserID: vid, Status: "suspended",
			})
		}
	})

	mux := http.NewServeMux()
	servicemgmt.NewHandler(servicemgmt.NewService(store)).RegisterRoutes(mux)

	lat, lng := 17.44, 78.39
	reqBody, _ := json.Marshal(servicemgmt.AlternativeVendorsRequest{
		ListingID:    refListingID,
		RequestedQty: 100,
		Lat:          &lat,
		Lng:          &lng,
	})
	req := httptest.NewRequest(http.MethodPost, "/api/v1/catalog/alternative-vendors", bytes.NewReader(reqBody))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d: %s", rec.Code, rec.Body.String())
	}

	var wrap struct {
		Data servicemgmt.AlternativeVendorsResponse `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &wrap); err != nil {
		t.Fatalf("decode failed: %v", err)
	}
	if len(wrap.Data.FullFulfillment) != 1 || wrap.Data.FullFulfillment[0].Listing.ID != goodListingID || !wrap.Data.FullFulfillment[0].CanFulfillFullOrder {
		t.Fatalf("expected only Good Bricks Co in FullFulfillment, got %+v", wrap.Data.FullFulfillment)
	}
	if len(wrap.Data.PartialStockOnly) != 1 || wrap.Data.PartialStockOnly[0].Listing.ID != partialListingID || wrap.Data.PartialStockOnly[0].CanFulfillFullOrder {
		t.Fatalf("expected only Partial Bricks Co (CanFulfill=false) in PartialStockOnly, got %+v", wrap.Data.PartialStockOnly)
	}
}

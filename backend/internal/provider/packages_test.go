package provider

import (
	"context"
	"encoding/json"
	"testing"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
)

func TestProviderService_ListingComponents(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()
	svc := NewService(store)

	vendorID := uuid.New()
	mainServiceID := uuid.New()
	compID := uuid.New()

	// 1. Setup service component & mapping in store
	_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
		ID:           compID,
		ComponentKey: "transportation",
		DisplayName:  "Vendor Transportation",
		PricingType:  models.PricingTypeDistanceMatrix,
		IsActive:     true,
	})
	_ = store.Packages().MapComponentToService(ctx, &models.ServiceComponentMapping{
		MainServiceID:         mainServiceID,
		ComponentID:           compID,
		IsMandatory:           false,
		IsDefaultSelected:     true,
		AllowVendorInclusion:  true,
		AllowVendorOptional:   true,
		AllowCustomerArranged: true,
		AllowExclusion:        true,
	})

	// Test ListPermittedComponentsForService
	permitted, err := svc.ListPermittedComponentsForService(ctx, mainServiceID)
	if err != nil {
		t.Fatalf("failed to list permitted components: %v", err)
	}
	if len(permitted) != 1 || permitted[0].ComponentID != compID {
		t.Fatalf("expected 1 permitted component with ID %s", compID)
	}

	// 2. Setup a vendor listing
	listingID := uuid.New()
	listing := &models.ProductListing{
		ID:          listingID,
		VendorID:    vendorID,
		CategoryID:  mainServiceID,
		Title:       "Red Clay Bricks Grade A",
		UnitPrice:   0.45,
		PricingUnit: "brick",
		IsActive:    true,
	}
	if err := store.Vendor().CreateListing(ctx, listing); err != nil {
		t.Fatalf("failed to create listing: %v", err)
	}

	// 3. Save listing components
	rad := 20.0
	pricing := json.RawMessage(`{"base_fee": 30.0, "per_km_rate": 2.5}`)
	vlc := &models.VendorListingComponent{
		ListingID:       listingID,
		ComponentID:     compID,
		IsEnabled:       true,
		PricingConfig:   pricing,
		ServiceRadiusKM: &rad,
	}

	if err := svc.SaveListingComponents(ctx, vendorID, listingID, []*models.VendorListingComponent{vlc}); err != nil {
		t.Fatalf("failed to save listing components: %v", err)
	}

	// 4. Retrieve listing components
	saved, err := svc.ListComponentsForListing(ctx, vendorID, listingID)
	if err != nil {
		t.Fatalf("failed to list components for listing: %v", err)
	}
	if len(saved) != 1 {
		t.Fatalf("expected 1 saved component, got %d", len(saved))
	}
	if saved[0].ComponentID != compID || saved[0].ServiceRadiusKM == nil || *saved[0].ServiceRadiusKM != 20.0 {
		t.Errorf("unexpected component data: %+v", saved[0])
	}

	// 5. Unauthorized vendor attempt
	otherVendorID := uuid.New()
	_, err = svc.ListComponentsForListing(ctx, otherVendorID, listingID)
	if err == nil {
		t.Fatalf("expected error for unauthorized vendor access")
	}

	err = svc.SaveListingComponents(ctx, otherVendorID, listingID, []*models.VendorListingComponent{vlc})
	if err == nil {
		t.Fatalf("expected error for unauthorized vendor save")
	}

	// 6. Test Offering Modes validation: INCLUDED_IN_BASE zeroes out checkout pricing
	vlcIncluded := &models.VendorListingComponent{
		ListingID:     listingID,
		ComponentID:   compID,
		OfferingMode:  models.OfferingModeIncludedInBase,
		PricingConfig: json.RawMessage(`{"base_fee": 50.0, "per_km_rate": 10.0}`),
	}
	if err := svc.SaveListingComponents(ctx, vendorID, listingID, []*models.VendorListingComponent{vlcIncluded}); err != nil {
		t.Fatalf("failed to save included component: %v", err)
	}
	savedIncluded, _ := svc.ListComponentsForListing(ctx, vendorID, listingID)
	var cfg map[string]interface{}
	_ = json.Unmarshal(savedIncluded[0].PricingConfig, &cfg)
	if cfg["base_fee"] != 0.0 || cfg["per_km_rate"] != 0.0 {
		t.Errorf("expected 0 checkout rate for INCLUDED_IN_BASE, got: %+v", cfg)
	}

	// 7. Test Mandatory Component cannot be NOT_OFFERED
	mandCompID := uuid.New()
	_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
		ID:           mandCompID,
		ComponentKey: "material",
		DisplayName:  "Material",
		PricingType:  models.PricingTypeUnitMultiplier,
		IsActive:     true,
	})
	_ = store.Packages().MapComponentToService(ctx, &models.ServiceComponentMapping{
		MainServiceID: mainServiceID,
		ComponentID:   mandCompID,
		IsMandatory:   true,
	})
	vlcExcluded := &models.VendorListingComponent{
		ListingID:    listingID,
		ComponentID:  mandCompID,
		OfferingMode: models.OfferingModeNotOffered,
	}
	if err := svc.SaveListingComponents(ctx, vendorID, listingID, []*models.VendorListingComponent{vlcExcluded}); err == nil {
		t.Fatalf("expected error when excluding mandatory component, got nil")
	}

	// 8. Vendor B configures an independent listing on the same Admin service without affecting Vendor A
	vendorB := uuid.New()
	listingBID := uuid.New()
	if err := store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID:          listingBID,
		VendorID:    vendorB,
		CategoryID:  mainServiceID,
		Title:       "Vendor B Bookable Service",
		ListingType: "appointment_booking",
		UnitPrice:   500.0,
		PricingUnit: "session",
		IsActive:    true,
	}); err != nil {
		t.Fatalf("failed to create Vendor B listing: %v", err)
	}
	vlcVendorB := &models.VendorListingComponent{
		ListingID:     listingBID,
		ComponentID:   compID,
		OfferingMode:  models.OfferingModeOptionalAddon,
		IsEnabled:     true,
		PricingConfig: json.RawMessage(`{"base_fee": 99.0}`),
	}
	if err := svc.SaveListingComponents(ctx, vendorB, listingBID, []*models.VendorListingComponent{vlcVendorB}); err != nil {
		t.Fatalf("failed saving Vendor B component: %v", err)
	}
	savedA, _ := svc.ListComponentsForListing(ctx, vendorID, listingID)
	savedB, _ := svc.ListComponentsForListing(ctx, vendorB, listingBID)
	if len(savedA) != 1 || savedA[0].OfferingMode != models.OfferingModeIncludedInBase {
		t.Errorf("expected Vendor A offering to remain INCLUDED_IN_BASE, got %+v", savedA)
	}
	if len(savedB) != 1 || savedB[0].OfferingMode != models.OfferingModeOptionalAddon {
		t.Errorf("expected Vendor B offering to be OPTIONAL_ADDON, got %+v", savedB)
	}

	// 9. Unmapped component cannot be attached by vendor
	unmappedCompID := uuid.New()
	if err := svc.SaveListingComponents(ctx, vendorB, listingBID, []*models.VendorListingComponent{{
		ListingID:    listingBID,
		ComponentID:  unmappedCompID,
		OfferingMode: models.OfferingModeOptionalAddon,
	}}); err == nil {
		t.Fatalf("expected error when saving unmapped component, got nil")
	}

	// 10. Vendor cannot create new global categories/services
	appID := uuid.New()
	if _, err := svc.SuggestCategory(ctx, vendorID, &SuggestCategoryRequest{
		ApplicationID: &appID,
		MainServiceID: mainServiceID,
		Name:          "Unauthorized Vendor Service",
	}); err == nil {
		t.Fatalf("expected error when vendor attempts to create a new global category/service")
	}
}

func TestProviderService_ListingVariations(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()
	svc := NewService(store)

	vendorID := uuid.New()
	otherVendorID := uuid.New()
	listingID := uuid.New()
	if err := store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID:          listingID,
		VendorID:    vendorID,
		CategoryID:  uuid.New(),
		Title:       "AAC Block Bricks",
		ListingType: "product_material",
		UnitPrice:   25.0,
		PricingUnit: "piece",
		IsActive:    true,
	}); err != nil {
		t.Fatalf("failed to create listing: %v", err)
	}

	stock4 := 5000.0
	stock6 := 3000.0
	saved, err := svc.SaveListingVariations(ctx, vendorID, listingID, []*models.ListingVariation{
		{
			VariationName:    "4 inch",
			UnitPrice:        22.0,
			MinOrderQuantity: 100,
			AvailableStock:   &stock4,
			IsActive:         true,
		},
		{
			VariationName:    "6 inch",
			UnitPrice:        28.0,
			MinOrderQuantity: 100,
			AvailableStock:   &stock6,
			IsActive:         true,
		},
	})
	if err != nil {
		t.Fatalf("SaveListingVariations failed: %v", err)
	}
	if len(saved) != 2 || saved[0].VariationName != "4 inch" || saved[1].UnitPrice != 28.0 {
		t.Fatalf("unexpected saved variations: %+v", saved)
	}

	// Unauthorized vendor cannot read or overwrite variations
	if _, err := svc.ListListingVariations(ctx, otherVendorID, listingID); err == nil {
		t.Fatalf("expected unauthorized error for another vendor")
	}

	// Batch lookup returns variations keyed by listing ID
	batch, err := store.Packages().ListVariationsForListings(ctx, []uuid.UUID{listingID})
	if err != nil || len(batch[listingID]) != 2 {
		t.Fatalf("expected 2 variations from batch query, got %+v (err=%v)", batch, err)
	}
}

package order

import (
	"context"
	"encoding/json"
	"testing"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
)

func TestOrderService_CartAndCheckoutSplit(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()
	svc := NewService(store)

	customerID := uuid.New()
	vendor1ID := uuid.New()
	vendor2ID := uuid.New()
	mainServiceID := uuid.New()

	// 1. Approve both vendors in Global Vendor Registrations
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:       vendor1ID,
		BusinessName: "Vendor 1 Brick Works",
		Status:       "approved",
	})
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:       vendor2ID,
		BusinessName: "Vendor 2 Sand Quarry",
		Status:       "approved",
	})

	// 2. Setup Service Components (Material, Transportation, Unloading)
	transportCompID := uuid.New()
	_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
		ID:           transportCompID,
		ComponentKey: "transportation",
		DisplayName:  "Logistics Transportation",
		PricingType:  models.PricingTypeDistanceMatrix,
		IsActive:     true,
	})

	unloadingCompID := uuid.New()
	_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
		ID:           unloadingCompID,
		ComponentKey: "unloading",
		DisplayName:  "Site Unloading",
		PricingType:  models.PricingTypeTieredSlab,
		IsActive:     true,
	})

	// 3. Setup Vendor 1 Listing (Red Bricks)
	listing1ID := uuid.New()
	_ = store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID:             listing1ID,
		VendorID:       vendor1ID,
		CategoryID:     mainServiceID,
		Title:          "Red Clay Bricks",
		UnitPrice:      0.45,
		PricingUnit:    "brick",
		IsActive:       true,
		ApprovalStatus: "approved",
	})

	rad1 := 30.0
	_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
		ListingID:       listing1ID,
		ComponentID:     transportCompID,
		IsEnabled:       true,
		PricingConfig:   json.RawMessage(`{"base_fee": 30.0, "per_km_rate": 2.5}`),
		ServiceRadiusKM: &rad1,
	})
	_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
		ListingID:     listing1ID,
		ComponentID:   unloadingCompID,
		IsEnabled:     true,
		PricingConfig: json.RawMessage(`{"base_fee": 40.0, "unit_rate": 0.05}`),
	})

	// 4. Setup Vendor 2 Listing (River Sand)
	listing2ID := uuid.New()
	_ = store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID:             listing2ID,
		VendorID:       vendor2ID,
		CategoryID:     mainServiceID,
		Title:          "River Sand Coarse",
		UnitPrice:      120.0,
		PricingUnit:    "ton",
		IsActive:       true,
		ApprovalStatus: "approved",
	})

	rad2 := 20.0
	_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
		ListingID:       listing2ID,
		ComponentID:     transportCompID,
		IsEnabled:       true,
		PricingConfig:   json.RawMessage(`{"base_fee": 50.0, "per_km_rate": 3.0}`),
		ServiceRadiusKM: &rad2,
	})

	// -------------------------------------------------------------------------
	// Test A: Quote Calculation with Surcharges
	// -------------------------------------------------------------------------
	t.Run("CalculateQuote_WithSurcharges", func(t *testing.T) {
		quoteReq := &CartItemQuoteRequest{
			ListingID:            listing1ID,
			Quantity:             1000,
			SelectedComponentIDs: []uuid.UUID{transportCompID, unloadingCompID},
			CustomerInputs: map[string]interface{}{
				"floor_level": 3,     // Floor 3 > 2
				"has_lift":    false, // No lift -> stair climbing surcharge applies
			},
			DeliveryDistanceKM: 10.0,
		}

		quote, err := svc.CalculateQuote(ctx, quoteReq)
		if err != nil {
			t.Fatalf("failed to calculate quote: %v", err)
		}

		if quote.BaseMaterialPrice != 450.0 {
			t.Errorf("expected base material price 450.0, got %f", quote.BaseMaterialPrice)
		}
		// Transport: 30 base + (10 * 2.5) = 55.0
		if quote.ComponentCosts["transportation"] != 55.0 {
			t.Errorf("expected transport cost 55.0, got %f", quote.ComponentCosts["transportation"])
		}
		// Unloading: 40 base + (1000 * 0.05) = 90.0
		if quote.ComponentCosts["unloading"] != 90.0 {
			t.Errorf("expected unloading cost 90.0, got %f", quote.ComponentCosts["unloading"])
		}
		// Surcharge: 1 extra floor * 15.0 = 15.0
		if quote.Surcharges["stair_climbing_surcharge"] != 15.0 {
			t.Errorf("expected surcharge 15.0, got %f", quote.Surcharges["stair_climbing_surcharge"])
		}
		if quote.GrandTotal <= 0 {
			t.Errorf("expected positive grand total")
		}
	})

	// -------------------------------------------------------------------------
	// Test B: Cart Revalidation
	// -------------------------------------------------------------------------
	t.Run("RevalidateCart_ValidAndSuspended", func(t *testing.T) {
		items := []*CartItemQuoteRequest{
			{
				ListingID:            listing1ID,
				Quantity:             500,
				SelectedComponentIDs: []uuid.UUID{transportCompID},
				DeliveryDistanceKM:   12.0,
			},
			{
				ListingID:            listing2ID,
				Quantity:             2,
				SelectedComponentIDs: []uuid.UUID{transportCompID},
				DeliveryDistanceKM:   8.0,
			},
		}

		// Initially both vendors valid
		resp, err := svc.RevalidateCart(ctx, items)
		if err != nil {
			t.Fatalf("revalidation failed: %v", err)
		}
		if !resp.IsValid || len(resp.Issues) != 0 {
			t.Fatalf("expected cart to be valid, got issues: %v", resp.Issues)
		}

		// Suspend Vendor 2 in Global Registration
		_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
			UserID:       vendor2ID,
			BusinessName: "Vendor 2 Sand Quarry",
			Status:       "suspended",
		})

		respSuspended, err := svc.RevalidateCart(ctx, items)
		if err != nil {
			t.Fatalf("revalidation failed: %v", err)
		}
		if respSuspended.IsValid {
			t.Fatalf("expected cart to be INVALID due to suspended vendor")
		}
		if len(respSuspended.Issues) != 1 || respSuspended.Issues[0].Code != "VENDOR_SUSPENDED" {
			t.Errorf("expected VENDOR_SUSPENDED issue, got %v", respSuspended.Issues)
		}

		// Restore Vendor 2
		_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
			UserID:       vendor2ID,
			BusinessName: "Vendor 2 Sand Quarry",
			Status:       "approved",
		})
	})

	// -------------------------------------------------------------------------
	// Test C: Multi-Vendor Checkout Split & Immutable Snapshot
	// -------------------------------------------------------------------------
	t.Run("ProcessCheckout_MultiVendorSplit_AndSnapshots", func(t *testing.T) {
		checkoutReq := &CheckoutRequest{
			PaymentReference: "PAY_TEST_MULTI_999",
			PaymentMethod:    "UPI",
			CustomerNotes:    "Deliver near construction gate 2",
			DeliveryAddress:  json.RawMessage(`{"city":"Hyderabad","address":"Gachibowli Plot 10"}`),
			Items: []*CheckoutItemRequest{
				{
					ListingID:            listing1ID,
					Quantity:             1000,
					SelectedComponentIDs: []uuid.UUID{transportCompID, unloadingCompID},
					DeliveryDistanceKM:   15.0,
					CustomerInputs: map[string]interface{}{
						"floor_level": 1,
					},
				},
				{
					ListingID:            listing2ID,
					Quantity:             5,
					SelectedComponentIDs: []uuid.UUID{transportCompID},
					DeliveryDistanceKM:   10.0,
				},
			},
		}

		resp, err := svc.ProcessCheckout(ctx, customerID, checkoutReq)
		if err != nil {
			t.Fatalf("checkout failed: %v", err)
		}

		if resp.MasterOrderID == uuid.Nil {
			t.Fatalf("expected master order ID to be populated")
		}
		if resp.PaymentStatus != "paid" {
			t.Errorf("expected payment status 'paid', got %s", resp.PaymentStatus)
		}
		if len(resp.SubOrders) != 2 {
			t.Fatalf("expected 2 independent sub-orders, got %d", len(resp.SubOrders))
		}

		// Verify Sub-Orders are split per vendor
		order1 := resp.SubOrders[0]
		order2 := resp.SubOrders[1]

		if order1.VendorID == order2.VendorID {
			t.Errorf("expected different vendor IDs for sub-orders")
		}
		if order1.MasterOrderID == nil || *order1.MasterOrderID != resp.MasterOrderID {
			t.Errorf("expected sub-order 1 to link to master order ID")
		}

		// Verify Immutable Configuration Snapshot
		if len(order1.ConfigurationSnapshot) == 0 {
			t.Fatalf("expected configuration snapshot to be frozen on sub-order 1")
		}
		var snap map[string]interface{}
		_ = json.Unmarshal(order1.ConfigurationSnapshot, &snap)
		if snap["snapshot_version"] != 1.0 {
			t.Errorf("expected snapshot_version 1, got %v", snap["snapshot_version"])
		}

		// Verify Dynamic Stages generated for each Sub-Order
		for _, o := range resp.SubOrders {
			st, err := store.Packages().ListOrderStageInstances(ctx, o.ID)
			if err != nil || len(st) == 0 {
				t.Fatalf("expected stages for order %s, got %v", o.ID, st)
			}
			if o.VendorID == vendor1ID {
				// Placed, Confirmed, Packed, Driver Assigned, In Transit, Arrived, Unloaded, Delivered, Completed = 9 stages
				if len(st) != 9 {
					t.Errorf("expected 9 stages for vendor 1 order with transport & unloading, got %d", len(st))
				}
			} else if o.VendorID == vendor2ID {
				// Placed, Confirmed, Packed, Driver Assigned, In Transit, Arrived, Delivered, Completed = 8 stages
				if len(st) != 8 {
					t.Errorf("expected 8 stages for vendor 2 order with transport only, got %d", len(st))
				}
			}
		}

		// Test GetMasterOrder
		mo, err := svc.GetMasterOrder(ctx, customerID, resp.MasterOrderID)
		if err != nil {
			t.Fatalf("failed to get master order: %v", err)
		}
		if len(mo.SubOrders) != 2 {
			t.Errorf("expected 2 sub-orders populated in master order, got %d", len(mo.SubOrders))
		}
	})

	// -------------------------------------------------------------------------
	// Test D: Decoupled Offering Modes (INCLUDED, OPTIONAL, CUSTOMER_ARRANGED, NOT_OFFERED)
	// -------------------------------------------------------------------------
	t.Run("DecoupledOfferingModes_QuoteCalculation", func(t *testing.T) {
		listing3ID := uuid.New()
		_ = store.Vendor().CreateListing(ctx, &models.ProductListing{
			ID:          listing3ID,
			VendorID:    vendor1ID,
			CategoryID:  mainServiceID,
			Title:       "Granite Cobblestones",
			UnitPrice:   50.0,
			PricingUnit: "sqft",
			IsActive:    true,
		})

		includedCompID := uuid.New()
		_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
			ID:           includedCompID,
			ComponentKey: "transport_included",
			DisplayName:  "Included Transportation",
			PricingType:  models.PricingTypeDistanceMatrix,
			IsActive:     true,
		})
		_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
			ListingID:     listing3ID,
			ComponentID:   includedCompID,
			OfferingMode:  models.OfferingModeIncludedInBase,
			IsEnabled:     true,
			PricingConfig: json.RawMessage(`{"base_fee": 100.0, "per_km_rate": 20.0}`),
		})

		optionalCompID := uuid.New()
		_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
			ID:           optionalCompID,
			ComponentKey: "masonry_optional",
			DisplayName:  "Optional Laying & Masonry",
			PricingType:  models.PricingTypeUnitMultiplier,
			IsActive:     true,
		})
		_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
			ListingID:     listing3ID,
			ComponentID:   optionalCompID,
			OfferingMode:  models.OfferingModeOptionalAddon,
			IsEnabled:     true,
			PricingConfig: json.RawMessage(`{"unit_rate": 15.0}`),
		})

		customerArrangedCompID := uuid.New()
		_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
			ID:           customerArrangedCompID,
			ComponentKey: "loading_self",
			DisplayName:  "Customer Arranged Loading",
			PricingType:  models.PricingTypeFixedFlat,
			IsActive:     true,
		})
		_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
			ListingID:     listing3ID,
			ComponentID:   customerArrangedCompID,
			OfferingMode:  models.OfferingModeCustomerArranged,
			IsEnabled:     true,
			PricingConfig: json.RawMessage(`{"base_fee": 500.0}`),
		})

		notOfferedCompID := uuid.New()
		_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
			ID:           notOfferedCompID,
			ComponentKey: "custom_scaffolding",
			DisplayName:  "Custom Scaffolding",
			PricingType:  models.PricingTypeFixedFlat,
			IsActive:     true,
		})
		_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
			ListingID:    listing3ID,
			ComponentID:  notOfferedCompID,
			OfferingMode: models.OfferingModeNotOffered,
			IsEnabled:    false,
		})

		// 1. Verify GetListingComponentsWithRequirements excludes NOT_OFFERED
		details, err := svc.GetListingComponentsWithRequirements(ctx, listing3ID)
		if err != nil {
			t.Fatalf("failed to get listing components: %v", err)
		}
		for _, d := range details {
			if d.OfferingMode == models.OfferingModeNotOffered {
				t.Errorf("NOT_OFFERED component %s must not be returned to customer", d.ComponentID)
			}
		}
		if len(details) != 3 {
			t.Errorf("expected 3 customer-visible components, got %d", len(details))
		}

		// 2. Quote WITHOUT selecting optional add-on:
		// Base: 10 * 50 = 500.
		// transport_included: 0 (INCLUDED)
		// loading_self: 0 (CUSTOMER_ARRANGED)
		// masonry_optional: not selected -> 0
		quoteReq1 := &CartItemQuoteRequest{
			ListingID:            listing3ID,
			Quantity:             10,
			SelectedComponentIDs: []uuid.UUID{includedCompID, customerArrangedCompID},
			DeliveryDistanceKM:   15.0,
		}
		quote1, err := svc.CalculateQuote(ctx, quoteReq1)
		if err != nil {
			t.Fatalf("quote 1 failed: %v", err)
		}
		if quote1.BaseMaterialPrice != 500.0 {
			t.Errorf("expected base price 500.0, got %f", quote1.BaseMaterialPrice)
		}
		if quote1.ComponentCosts["transport_included"] != 0.0 {
			t.Errorf("expected ₹0 for INCLUDED_IN_BASE transport, got %f", quote1.ComponentCosts["transport_included"])
		}
		if quote1.ComponentCosts["loading_self"] != 0.0 {
			t.Errorf("expected ₹0 for CUSTOMER_ARRANGED loading, got %f", quote1.ComponentCosts["loading_self"])
		}
		if _, ok := quote1.ComponentCosts["masonry_optional"]; ok {
			t.Errorf("unselected optional add-on must not be in component costs")
		}

		// 3. Quote WITH selecting optional add-on:
		// masonry_optional: 10 * 15 = 150
		// Subtotal: 500 + 150 = 650
		quoteReq2 := &CartItemQuoteRequest{
			ListingID:            listing3ID,
			Quantity:             10,
			SelectedComponentIDs: []uuid.UUID{includedCompID, customerArrangedCompID, optionalCompID},
			DeliveryDistanceKM:   15.0,
		}
		quote2, err := svc.CalculateQuote(ctx, quoteReq2)
		if err != nil {
			t.Fatalf("quote 2 failed: %v", err)
		}
		if quote2.ComponentCosts["masonry_optional"] != 150.0 {
			t.Errorf("expected 150.0 for optional add-on, got %f", quote2.ComponentCosts["masonry_optional"])
		}
		if quote2.SubTotal != 650.0 {
			t.Errorf("expected subtotal 650.0, got %f", quote2.SubTotal)
		}
	})

	t.Run("MandatoryEnforcement_And_UnselectedInputExclusion", func(t *testing.T) {
		catID := uuid.New()
		listingID := uuid.New()
		mandatoryCompID := uuid.New()
		optionalUnloadCompID := uuid.New()

		_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
			ID:           mandatoryCompID,
			ComponentKey: "mandatory_safety",
			DisplayName:  "Safety Inspection",
			PricingType:  models.PricingTypeFixedFlat,
			IsActive:     true,
		})
		_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
			ID:           optionalUnloadCompID,
			ComponentKey: "optional_unloading",
			DisplayName:  "Unloading",
			PricingType:  models.PricingTypeFixedFlat,
			IsActive:     true,
		})

		// Map mandatory component to category
		_ = store.Packages().MapComponentToService(ctx, &models.ServiceComponentMapping{
			ID:            uuid.New(),
			MainServiceID: catID,
			ComponentID:   mandatoryCompID,
			IsMandatory:   true,
		})
		// Add floor_level requirement field to optional unloading
		_ = store.Packages().CreateRequirementField(ctx, &models.ComponentRequirementField{
			ID:          uuid.New(),
			ComponentID: optionalUnloadCompID,
			FieldKey:    "floor_level",
			FieldLabel:  "Floor Level",
			FieldType:   "number",
			IsRequired:  true,
			AppliesTo:   models.AppliesToWhenVendorProvides,
		})

		_ = store.Vendor().CreateListing(ctx, &models.ProductListing{
			ID:          listingID,
			VendorID:    vendor1ID,
			CategoryID:  catID,
			Title:       "Ceiling Fan Installation",
			ListingType: "bookable_service",
			PricingUnit: "visit",
			UnitPrice:   500.0,
			IsActive:    true,
		})
		_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
			ID:            uuid.New(),
			ListingID:     listingID,
			ComponentID:   mandatoryCompID,
			OfferingMode:  models.OfferingModeOptionalAddon,
			IsEnabled:     true,
			PricingConfig: json.RawMessage(`{"base_fee": 100.0}`),
		})
		_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
			ID:            uuid.New(),
			ListingID:     listingID,
			ComponentID:   optionalUnloadCompID,
			OfferingMode:  models.OfferingModeOptionalAddon,
			IsEnabled:     true,
			PricingConfig: json.RawMessage(`{"base_fee": 80.0}`),
		})

		// Client omits mandatoryCompID and sends stale floor_level for unselected optionalUnloadCompID
		q, err := svc.CalculateQuote(ctx, &CartItemQuoteRequest{
			ListingID:            listingID,
			Quantity:             1,
			SelectedComponentIDs: []uuid.UUID{}, // mandatory omitted!
			CustomerInputs: map[string]any{
				"floor_level": 5.0,
				"has_lift":    false,
			},
		})
		if err != nil {
			t.Fatalf("quote failed: %v", err)
		}
		// Mandatory component MUST be enforced (100.0)
		if q.ComponentCosts["mandatory_safety"] != 100.0 {
			t.Errorf("expected mandatory component to be enforced at 100.0, got %v", q.ComponentCosts["mandatory_safety"])
		}
		// Unselected optional component MUST NOT be charged and its stale floor_level MUST NOT trigger stair surcharge
		if _, ok := q.ComponentCosts["optional_unloading"]; ok {
			t.Errorf("expected unselected optional_unloading not to be charged")
		}
		if q.Surcharges["stair_climbing_surcharge"] != 0 {
			t.Errorf("expected stale floor_level from unselected component to be ignored, got surcharge %v", q.Surcharges["stair_climbing_surcharge"])
		}
		if q.SubTotal != 600.0 {
			t.Errorf("expected subtotal 600.0 (500 + 100 mandatory), got %v", q.SubTotal)
		}
	})

	t.Run("CategorySelfArrangedFallback_PassesRevalidateAndQuote", func(t *testing.T) {
		catID := uuid.New()
		listingID := uuid.New()
		fallbackCompID := uuid.New()
		notAllowedFallbackCompID := uuid.New()

		_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
			ID:           catID,
			Name:         "Fallback Bricks",
			Slug:         "fallback-bricks-" + catID.String()[:6],
			CategoryType: "direct_order",
			IsActive:     true,
		})
		_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
			ID:           fallbackCompID,
			ComponentKey: "loading_component",
			DisplayName:  "Loading Services",
			PricingType:  models.PricingTypeFixedFlat,
			IsActive:     true,
		})
		_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
			ID:           notAllowedFallbackCompID,
			ComponentKey: "discontinued_extra",
			DisplayName:  "Discontinued Extra",
			PricingType:  models.PricingTypeFixedFlat,
			IsActive:     true,
		})
		_ = store.Packages().MapComponentToService(ctx, &models.ServiceComponentMapping{
			ID:                    uuid.New(),
			MainServiceID:         catID,
			ComponentID:           fallbackCompID,
			AllowCustomerArranged: true,
		})
		stockAvail := 1000.0
		_ = store.Vendor().CreateListing(ctx, &models.ProductListing{
			ID:             listingID,
			VendorID:       vendor1ID,
			CategoryID:     catID,
			Title:          "Normal Burnt Clay bricks",
			ListingType:    "direct_order",
			PricingUnit:    "piece",
			UnitPrice:      19.0,
			FinalPrice:     19.0,
			AvailableStock: &stockAvail,
			ApprovalStatus: "approved",
			IsActive:       true,
		})

		// Customer UI gets synthesized CUSTOMER_ARRANGED component for unconfigured mapping
		details, err := svc.GetListingComponentsWithRequirements(ctx, listingID)
		if err != nil {
			t.Fatalf("GetListingComponentsWithRequirements failed: %v", err)
		}
		if len(details) != 1 || details[0].ComponentID != fallbackCompID || details[0].OfferingMode != models.OfferingModeCustomerArranged {
			t.Fatalf("expected 1 synthesized CUSTOMER_ARRANGED fallback component, got %+v", details)
		}

		// RevalidateCart MUST accept the synthesized fallback component cleanly
		revalOk, err := svc.RevalidateCart(ctx, []*CartItemQuoteRequest{{
			ListingID:            listingID,
			Quantity:             100,
			SelectedComponentIDs: []uuid.UUID{fallbackCompID},
		}})
		if err != nil {
			t.Fatalf("RevalidateCart failed: %v", err)
		}
		if !revalOk.IsValid || len(revalOk.Issues) != 0 {
			t.Fatalf("expected cart to be valid for CUSTOMER_ARRANGED fallback component, got issues: %+v", revalOk.Issues)
		}

		// Real disabled/unoffered non-self-arranged component MUST still fail revalidation
		revalBad, err := svc.RevalidateCart(ctx, []*CartItemQuoteRequest{{
			ListingID:            listingID,
			Quantity:             100,
			SelectedComponentIDs: []uuid.UUID{notAllowedFallbackCompID},
		}})
		if err != nil {
			t.Fatalf("RevalidateCart failed: %v", err)
		}
		if revalBad.IsValid || len(revalBad.Issues) != 1 || revalBad.Issues[0].Code != "COMPONENT_DISABLED" {
			t.Fatalf("expected COMPONENT_DISABLED for unoffered non-self-arranged component, got valid=%v issues=%+v", revalBad.IsValid, revalBad.Issues)
		}
	})
}

func TestOrderService_PerOrderCustomerSelfArrangementOnOptionalAddon(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()
	svc := NewService(store)

	catID := uuid.New()
	listingID := uuid.New()
	custID := uuid.New()
	vendorID := uuid.New()

	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:       vendorID,
		BusinessName: "Premium Brick Works",
		Status:       "approved",
	})
	loadingCompID := uuid.New()
	if existing, gerr := store.Packages().GetServiceComponentByKey(ctx, "loading_component"); gerr == nil && existing != nil {
		loadingCompID = existing.ID
	} else if err := store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
		ID:           loadingCompID,
		ComponentKey: "loading_component",
		DisplayName:  "Loading Services",
		PricingType:  models.PricingTypeFixedFlat,
		IsActive:     true,
	}); err != nil {
		t.Fatalf("CreateServiceComponent failed: %v", err)
	}
	lockedCompID := uuid.New()
	if err := store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
		ID:           lockedCompID,
		ComponentKey: "special_crane",
		DisplayName:  "Special Crane",
		PricingType:  models.PricingTypeFixedFlat,
		IsActive:     true,
	}); err != nil {
		t.Fatalf("CreateServiceComponent failed: %v", err)
	}
	_ = store.Packages().MapComponentToService(ctx, &models.ServiceComponentMapping{
		ID:                    uuid.New(),
		MainServiceID:         catID,
		ComponentID:           loadingCompID,
		AllowVendorOptional:   true,
		AllowCustomerArranged: true,
		AllowExclusion:        true,
	})
	_ = store.Packages().MapComponentToService(ctx, &models.ServiceComponentMapping{
		ID:                    uuid.New(),
		MainServiceID:         catID,
		ComponentID:           lockedCompID,
		AllowVendorOptional:   true,
		AllowCustomerArranged: false,
		AllowExclusion:        true,
	})
	_ = store.Packages().CreateRequirementField(ctx, &models.ComponentRequirementField{
		ID:          uuid.New(),
		ComponentID: loadingCompID,
		FieldKey:    "driver_name",
		FieldLabel:  "Driver Name",
		FieldType:   "text",
		IsRequired:  true,
		AppliesTo:   models.AppliesToResponsibleParty,
	})

	stockAvail := 500.0
	_ = store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID:             listingID,
		VendorID:       vendorID,
		CategoryID:     catID,
		Title:          "Premium Bricks",
		ListingType:    "direct_order",
		PricingUnit:    "piece",
		UnitPrice:      20.0,
		FinalPrice:     20.0,
		AvailableStock: &stockAvail,
		ApprovalStatus: "approved",
		IsActive:       true,
	})
	_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
		ID:            uuid.New(),
		ListingID:     listingID,
		ComponentID:   loadingCompID,
		IsEnabled:     true,
		OfferingMode:  models.OfferingModeOptionalAddon,
		ProvisionMode: models.ProvisionModeVendorProvided,
		PricingConfig: []byte(`{"base_fee": 350}`),
	})
	_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
		ID:            uuid.New(),
		ListingID:     listingID,
		ComponentID:   lockedCompID,
		IsEnabled:     true,
		OfferingMode:  models.OfferingModeOptionalAddon,
		ProvisionMode: models.ProvisionModeVendorProvided,
		PricingConfig: []byte(`{"base_fee": 500}`),
	})

	// 1. GetListingComponentsWithRequirements exposes permission flags cleanly
	details, err := svc.GetListingComponentsWithRequirements(ctx, listingID)
	if err != nil {
		t.Fatalf("GetListingComponentsWithRequirements failed: %v", err)
	}
	if len(details) != 2 {
		t.Fatalf("expected 2 component details, got %d", len(details))
	}
	var foundLoadingAllow bool
	for _, d := range details {
		if d.ComponentID == loadingCompID && d.AllowCustomerArranged {
			foundLoadingAllow = true
		}
	}
	if !foundLoadingAllow {
		t.Fatalf("expected AllowCustomerArranged=true on loading component")
	}

	// 2. Customer selects loading as Self-Arranged -> ₹0 cost, display name populated, requires driver_name
	q, err := svc.CalculateQuote(ctx, &CartItemQuoteRequest{
		ListingID:                    listingID,
		Quantity:                     10,
		CustomerArrangedComponentIDs: []uuid.UUID{loadingCompID},
	})
	if err != nil {
		t.Fatalf("CalculateQuote failed: %v", err)
	}
	if q.ComponentCosts["loading_component"] != 0 {
		t.Fatalf("expected 0 vendor fee when customer self-arranges loading, got %.2f", q.ComponentCosts["loading_component"])
	}
	if q.ComponentDisplayNames["loading_component"] != "Loading Services" {
		t.Fatalf("expected ComponentDisplayNames['loading_component']=='Loading Services', got %q", q.ComponentDisplayNames["loading_component"])
	}

	revalMissing, _ := svc.RevalidateCart(ctx, []*CartItemQuoteRequest{{
		ListingID:                    listingID,
		Quantity:                     10,
		CustomerArrangedComponentIDs: []uuid.UUID{loadingCompID},
	}})
	if revalMissing.IsValid {
		t.Fatalf("expected REQUIRED_FIELD_MISSING when driver_name omitted for self-arranged component")
	}

	// 3. Passing AllowCustomerArranged=false component in CustomerArrangedComponentIDs must fail revalidation
	revalDisallowed, _ := svc.RevalidateCart(ctx, []*CartItemQuoteRequest{{
		ListingID:                    listingID,
		Quantity:                     10,
		CustomerArrangedComponentIDs: []uuid.UUID{lockedCompID},
	}})
	if revalDisallowed.IsValid {
		t.Fatalf("expected validation failure when self-arranging disallowed component")
	}

	// 4. Checkout with valid driver_name saves ProvisionMode=CUSTOMER_ARRANGED and skips vendor loading cost
	coResp, err := svc.ProcessCheckout(ctx, custID, &CheckoutRequest{
		PaymentMethod: "COD",
		Items: []*CheckoutItemRequest{{
			ListingID:                    listingID,
			Quantity:                     10,
			CustomerArrangedComponentIDs: []uuid.UUID{loadingCompID},
			CustomerInputs:               map[string]interface{}{"driver_name": "Ramesh"},
		}},
	})
	if err != nil {
		t.Fatalf("ProcessCheckout failed: %v", err)
	}
	if len(coResp.SubOrders) != 1 {
		t.Fatalf("expected 1 suborder, got %d", len(coResp.SubOrders))
	}
	savedComps, _ := store.Packages().ListOrderSelectedComponents(ctx, coResp.SubOrders[0].ID)
	if len(savedComps) != 1 || savedComps[0].ProvisionMode != models.ProvisionModeCustomerArranged || savedComps[0].TotalPrice != 0 {
		t.Fatalf("expected saved CUSTOMER_ARRANGED component at 0 cost, got %+v", savedComps)
	}
}

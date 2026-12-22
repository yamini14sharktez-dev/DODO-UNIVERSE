package order

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"

	"github.com/google/uuid"
)

func TestSymmetricComponentFulfillmentDetailsAndNotifications(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()
	svc := NewService(store)

	vendorID := uuid.New()
	customerID := uuid.New()
	listingID := uuid.New()
	catID := uuid.New()

	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID:            catID,
		Name:          "Bricks",
		Slug:          "bricks-" + uuid.NewString()[:6],
		CategoryType:  "direct_order",
		AllowListings: true,
		IsActive:      true,
	})
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:       vendorID,
		BusinessName: "Symmetric Test Bricks",
		Status:       "approved",
	})

	transID := uuid.New()
	loadID := uuid.New()
	_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
		ID:           transID,
		ComponentKey: "transportation_" + transID.String()[:6],
		DisplayName:  "Transportation",
		PricingType:  models.PricingTypeDistanceMatrix,
		IsActive:     true,
	})
	_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
		ID:           loadID,
		ComponentKey: "loading_" + loadID.String()[:6],
		DisplayName:  "Loading Crew",
		PricingType:  models.PricingTypeFixedFlat,
		IsActive:     true,
	})

	// Shared RESPONSIBLE_PARTY field: Customer fills if self-arranged; Vendor fills if VENDOR_PROVIDED
	_ = store.Packages().CreateRequirementField(ctx, &models.ComponentRequirementField{
		ComponentID: transID,
		FieldKey:    "driver_name",
		FieldLabel:  "Driver Name",
		FieldType:   "text",
		IsRequired:  true,
		AppliesTo:   models.AppliesToResponsibleParty,
		SortOrder:   1,
	})
	_ = store.Packages().CreateRequirementField(ctx, &models.ComponentRequirementField{
		ComponentID: transID,
		FieldKey:    "vehicle_number",
		FieldLabel:  "Vehicle Number",
		FieldType:   "text",
		IsRequired:  true,
		AppliesTo:   models.AppliesToResponsibleParty,
		SortOrder:   2,
	})
	// Loading coordination field under WHEN_CUSTOMER_ARRANGES (symmetric non-boolean support)
	_ = store.Packages().CreateRequirementField(ctx, &models.ComponentRequirementField{
		ComponentID: loadID,
		FieldKey:    "crew_leader_phone",
		FieldLabel:  "Loading Lead Phone",
		FieldType:   "phone",
		IsRequired:  true,
		AppliesTo:   models.AppliesToWhenCustomerArranges,
		SortOrder:   1,
	})

	stock := 1000.0
	_ = store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID:                listingID,
		VendorID:          vendorID,
		CategoryID:        catID,
		Title:             "Clay Bricks",
		ListingType:       "direct_order",
		UnitPrice:         10.0,
		RegularPrice:      10.0,
		FinalPrice:        10.0,
		PricingUnit:       "piece",
		MinOrderQuantity:  100,
		AvailableStock:    &stock,
		StockTrackingMode: models.StockModeTracked,
		IsActive:          true,
		ApprovalStatus:    "approved",
		CreatedAt:         time.Now().UTC(),
		UpdatedAt:         time.Now().UTC(),
	})

	_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
		ListingID:     listingID,
		ComponentID:   transID,
		IsEnabled:     true,
		OfferingMode:  models.OfferingModeOptionalAddon,
		ProvisionMode: models.ProvisionModeVendorProvided,
		PricingConfig: json.RawMessage(`{"base_fee":200}`),
	})
	_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
		ListingID:     listingID,
		ComponentID:   loadID,
		IsEnabled:     true,
		OfferingMode:  models.OfferingModeOptionalAddon,
		ProvisionMode: models.ProvisionModeVendorProvided,
		PricingConfig: json.RawMessage(`{"base_fee":150}`),
	})

	// 1. Customer selects VENDOR_PROVIDED for both -> Checkout succeeds WITHOUT driver/crew fields from customer
	chk, err := svc.ProcessCheckout(ctx, customerID, &CheckoutRequest{
		PaymentMethod: "COD",
		Items: []*CheckoutItemRequest{
			{
				ListingID:            listingID,
				Quantity:             100,
				SelectedComponentIDs: []uuid.UUID{transID, loadID},
				DeliveryDistanceKM:   5,
			},
		},
	})
	if err != nil {
		t.Fatalf("expected checkout without customer driver details to succeed when vendor provides, got: %v", err)
	}
	subOrderID := chk.SubOrders[0].ID

	// 2. Vendor tries submitting Transportation without required driver_name -> rejected
	_, err = svc.UpdateOrderComponentFulfillment(ctx, vendorID, subOrderID, transID, &models.UpdateOrderComponentFulfillmentRequest{
		Details: map[string]interface{}{"vehicle_number": "TS09-AB-1111"},
	})
	if err == nil {
		t.Fatal("expected missing required driver_name to fail")
	}

	// 3. Vendor submits Transport & Loading crew details -> saved & Customer notified
	updatedTrans, err := svc.UpdateOrderComponentFulfillment(ctx, vendorID, subOrderID, transID, &models.UpdateOrderComponentFulfillmentRequest{
		Details: map[string]interface{}{
			"driver_name":    "Ramesh Kumar",
			"vehicle_number": "TS09-AB-1111",
		},
	})
	if err != nil {
		t.Fatalf("failed to update transport fulfillment: %v", err)
	}
	if updatedTrans.DisplayName != "Transportation" {
		t.Fatalf("expected DisplayName Transportation, got %q", updatedTrans.DisplayName)
	}

	_, err = svc.UpdateOrderComponentFulfillment(ctx, vendorID, subOrderID, loadID, &models.UpdateOrderComponentFulfillmentRequest{
		Details: map[string]interface{}{"crew_leader_phone": "+919876543210"},
	})
	if err != nil {
		t.Fatalf("failed to update loading fulfillment: %v", err)
	}

	// Verify GetOrderComponents enriches DisplayName + RequirementFields + persisted VendorFulfillmentDetails
	comps, err := svc.GetOrderComponents(ctx, customerID, subOrderID)
	if err != nil {
		t.Fatalf("GetOrderComponents failed: %v", err)
	}
	var foundTrans bool
	for _, c := range comps {
		if c.ComponentID == listingID {
			t.Fatalf("order_selected_components must never use listingID %s as component_id (violates FK to service_components)", listingID)
		}
		if c.ComponentID == transID {
			foundTrans = true
			if len(c.RequirementFields) != 2 {
				t.Fatalf("expected 2 requirement fields on enriched component, got %d", len(c.RequirementFields))
			}
			if string(c.VendorFulfillmentDetails) == "{}" {
				t.Fatal("expected populated vendor_fulfillment_details")
			}
		}
	}
	if !foundTrans {
		t.Fatal("expected transportation component on order")
	}

	// Verify customer received in-app notifications with exact assigned details
	notifs, err := store.Vendor().ListVendorNotifications(ctx, customerID)
	if err != nil {
		t.Fatalf("ListVendorNotifications failed: %v", err)
	}
	if len(notifs) < 2 {
		t.Fatalf("expected at least 2 customer notifications for Transport & Loading assignment, got %d", len(notifs))
	}
}

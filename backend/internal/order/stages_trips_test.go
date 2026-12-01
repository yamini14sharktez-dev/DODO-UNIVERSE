package order_test

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/order"
	"github.com/google/uuid"
)

func setupStageAndTripTest(t *testing.T) (database.Store, order.Service, uuid.UUID, uuid.UUID, uuid.UUID, uuid.UUID, uuid.UUID, uuid.UUID) {
	store := database.NewMemoryStore()
	svc := order.NewService(store)
	ctx := context.Background()

	customerID := uuid.New()
	vendorID := uuid.New()
	categoryID := uuid.New()
	listingID := uuid.New()
	transportCompID := uuid.New()
	unloadingCompID := uuid.New()

	// 1. Create vendor
	err := store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:       vendorID,
		BusinessName: "Supreme Build Supplies",
		Status:       "approved",
	})
	if err != nil {
		t.Fatalf("failed to create vendor: %v", err)
	}

	// 2. Setup components
	_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
		ID:           transportCompID,
		ComponentKey: "transportation",
		DisplayName:  "Logistics Transportation",
		PricingType:  models.PricingTypeDistanceMatrix,
		IsActive:     true,
	})
	_ = store.Packages().CreateServiceComponent(ctx, &models.ServiceComponent{
		ID:           unloadingCompID,
		ComponentKey: "unloading",
		DisplayName:  "Site Unloading",
		PricingType:  models.PricingTypeTieredSlab,
		IsActive:     true,
	})

	// 3. Create listing
	err = store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID:               listingID,
		VendorID:         vendorID,
		CategoryID:       categoryID,
		Title:            "Premium Clay Red Bricks",
		ListingType:      "product",
		UnitPrice:        20.0,
		PricingUnit:      "piece",
		MinOrderQuantity: 100,
		ApprovalStatus:   "approved",
		IsActive:         true,
	})
	if err != nil {
		t.Fatalf("failed to create listing: %v", err)
	}

	rad := 30.0
	_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
		ListingID:       listingID,
		ComponentID:     transportCompID,
		Component:       &models.ServiceComponent{ComponentKey: "transportation", PricingType: models.PricingTypeDistanceMatrix},
		IsEnabled:       true,
		PricingConfig:   json.RawMessage(`{"base_fee": 30.0, "per_km_rate": 2.5}`),
		ServiceRadiusKM: &rad,
	})
	_ = store.Packages().SaveVendorListingComponent(ctx, &models.VendorListingComponent{
		ListingID:     listingID,
		ComponentID:   unloadingCompID,
		Component:     &models.ServiceComponent{ComponentKey: "unloading", PricingType: models.PricingTypeTieredSlab},
		IsEnabled:     true,
		PricingConfig: json.RawMessage(`{"base_fee": 40.0, "unit_rate": 0.05}`),
	})

	return store, svc, customerID, vendorID, categoryID, listingID, transportCompID, unloadingCompID
}

func TestOrder_DynamicStages(t *testing.T) {
	_, svc, customerID, vendorID, _, listingID, transportCompID, unloadingCompID := setupStageAndTripTest(t)
	ctx := context.Background()

	// 1. Place order via checkout to generate dynamic stages
	chkReq := &order.CheckoutRequest{
		Items: []*order.CheckoutItemRequest{
			{
				ListingID:            listingID,
				Quantity:             500,
				SelectedComponentIDs: []uuid.UUID{transportCompID, unloadingCompID},
				DeliveryDistanceKM:   12.0,
			},
		},
		DeliveryAddress: json.RawMessage(`{"city":"Hyderabad","address":"Madhapur"}`),
		PaymentMethod:   "UPI",
	}

	chkResp, err := svc.ProcessCheckout(ctx, customerID, chkReq)
	if err != nil {
		t.Fatalf("checkout failed: %v", err)
	}
	if len(chkResp.SubOrders) != 1 {
		t.Fatalf("expected 1 sub-order, got %d", len(chkResp.SubOrders))
	}
	orderID := chkResp.SubOrders[0].ID

	// 2. Fetch stages
	stages, err := svc.GetOrderStages(ctx, customerID, orderID)
	if err != nil {
		t.Fatalf("failed to get stages: %v", err)
	}
	if len(stages) != 9 {
		t.Fatalf("expected 9 dynamic stages for transport + unloading, got %d", len(stages))
	}

	// 3. Out-of-order completion should fail
	_, err = svc.CompleteOrderStage(ctx, vendorID, "VENDOR", orderID, "IN_TRANSIT", nil)
	if err == nil {
		t.Fatalf("expected error when completing stage out of order, got nil")
	}

	// 4. Complete stages in order
	st1, err := svc.CompleteOrderStage(ctx, vendorID, "VENDOR", orderID, "CONFIRMED", nil)
	if err != nil {
		t.Fatalf("failed to complete CONFIRMED: %v", err)
	}
	if st1.Status != models.StageStatusCompleted {
		t.Fatalf("expected COMPLETED status, got %s", st1.Status)
	}

	st2, err := svc.CompleteOrderStage(ctx, vendorID, "VENDOR", orderID, "PACKED", nil)
	if err != nil {
		t.Fatalf("failed to complete PACKED: %v", err)
	}
	if st2.Status != models.StageStatusCompleted {
		t.Fatalf("expected COMPLETED status, got %s", st2.Status)
	}

	// Idempotent test
	st2Again, err := svc.CompleteOrderStage(ctx, vendorID, "VENDOR", orderID, "PACKED", nil)
	if err != nil {
		t.Fatalf("idempotent stage completion failed: %v", err)
	}
	if st2Again.Status != models.StageStatusCompleted {
		t.Fatalf("expected COMPLETED status, got %s", st2Again.Status)
	}
}

func TestOrder_FulfillmentTrips(t *testing.T) {
	store, svc, customerID, vendorID, _, listingID, transportCompID, _ := setupStageAndTripTest(t)
	ctx := context.Background()

	// 1. Checkout an order with 1,000 units
	chkReq := &order.CheckoutRequest{
		Items: []*order.CheckoutItemRequest{
			{
				ListingID:            listingID,
				Quantity:             1000,
				SelectedComponentIDs: []uuid.UUID{transportCompID},
				DeliveryDistanceKM:   15.0,
			},
		},
		DeliveryAddress: json.RawMessage(`{"city":"Hyderabad"}`),
		PaymentMethod:   "UPI",
	}

	chkResp, err := svc.ProcessCheckout(ctx, customerID, chkReq)
	if err != nil {
		t.Fatalf("checkout failed: %v", err)
	}
	orderID := chkResp.SubOrders[0].ID

	// 2. Create Trip 1 (500 units)
	driverID := uuid.New()
	trip1, err := svc.CreateFulfillmentTrip(ctx, vendorID, orderID, &models.CreateFulfillmentTripRequest{
		DispatchedQuantity:  500,
		DriverID:            &driverID,
		DriverName:          "Ramesh Kumar",
		DriverPhone:         "+91-9876543210",
		VehicleRegistration: "TS09-EA-1234",
		VerificationPin:     "885522",
	})
	if err != nil {
		t.Fatalf("failed to create trip 1: %v", err)
	}
	if trip1.TripNumber != 1 {
		t.Fatalf("expected trip number 1, got %d", trip1.TripNumber)
	}
	if trip1.TripStatus != models.TripStatusAssigned {
		t.Fatalf("expected trip status ASSIGNED, got %s", trip1.TripStatus)
	}
	if trip1.VerificationPin != "885522" {
		t.Fatalf("expected PIN 885522, got %s", trip1.VerificationPin)
	}

	// 3. Dispatch Trip 1
	dispatchedTrip, err := svc.DispatchTrip(ctx, vendorID, trip1.ID)
	if err != nil {
		t.Fatalf("failed to dispatch trip 1: %v", err)
	}
	if dispatchedTrip.TripStatus != models.TripStatusInTransit {
		t.Fatalf("expected status IN_TRANSIT, got %s", dispatchedTrip.TripStatus)
	}
	if dispatchedTrip.DepartedAt == nil {
		t.Fatalf("expected non-nil DepartedAt timestamp")
	}

	// 4. Verify Trip 1 Delivery with incorrect OTP -> Should fail
	_, err = svc.VerifyTripDelivery(ctx, driverID, trip1.ID, &models.VerifyFulfillmentTripRequest{
		VerificationPin: "000000",
	})
	if err == nil {
		t.Fatalf("expected error for incorrect OTP, got nil")
	}
	if !strings.Contains(err.Error(), "INVALID_OTP") {
		t.Fatalf("expected INVALID_OTP in error, got %v", err)
	}

	// 5. Verify Trip 1 Delivery with correct OTP
	deliveredTrip, err := svc.VerifyTripDelivery(ctx, driverID, trip1.ID, &models.VerifyFulfillmentTripRequest{
		VerificationPin: "885522",
		ProofPhotos:     []string{"https://storage.dodouniverse.com/pod/trip1_photo.jpg"},
		Notes:           "Safely unloaded at gate 2",
	})
	if err != nil {
		t.Fatalf("failed to verify delivery: %v", err)
	}
	if deliveredTrip.TripStatus != models.TripStatusDelivered {
		t.Fatalf("expected status DELIVERED, got %s", deliveredTrip.TripStatus)
	}
	if deliveredTrip.DeliveredAt == nil {
		t.Fatalf("expected non-nil DeliveredAt timestamp")
	}

	// 6. Create & Deliver Trip 2 (remaining 500 units)
	trip2, err := svc.CreateFulfillmentTrip(ctx, vendorID, orderID, &models.CreateFulfillmentTripRequest{
		DispatchedQuantity:  500,
		DriverName:          "Suresh Rao",
		DriverPhone:         "+91-9123456780",
		VehicleRegistration: "TS09-EB-5678",
	})
	if err != nil {
		t.Fatalf("failed to create trip 2: %v", err)
	}
	if trip2.TripNumber != 2 {
		t.Fatalf("expected trip number 2, got %d", trip2.TripNumber)
	}
	if trip2.VerificationPin == "" {
		t.Fatalf("expected auto-generated PIN for trip 2, got empty")
	}

	_, err = svc.DispatchTrip(ctx, vendorID, trip2.ID)
	if err != nil {
		t.Fatalf("failed to dispatch trip 2: %v", err)
	}

	_, err = svc.VerifyTripDelivery(ctx, driverID, trip2.ID, &models.VerifyFulfillmentTripRequest{
		VerificationPin: trip2.VerificationPin,
	})
	if err != nil {
		t.Fatalf("failed to verify trip 2 delivery: %v", err)
	}

	// 7. Verify overall order transitioned to completed now that all consignments are delivered
	completedOrder, _, err := store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		t.Fatalf("failed to get completed order: %v", err)
	}
	if completedOrder.Status != "completed" {
		t.Fatalf("expected order status completed, got %s", completedOrder.Status)
	}
}

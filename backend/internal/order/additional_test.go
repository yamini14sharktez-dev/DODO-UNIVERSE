package order_test

import (
	"context"
	"encoding/json"
	"testing"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/order"
	"github.com/google/uuid"
)

func TestOrder_AdditionalSupportRequests_BreakdownAndCustomerDecision(t *testing.T) {
	store := database.NewMemoryStore()
	svc := order.NewService(store)
	ctx := context.Background()

	customerID := uuid.New()
	vendorID := uuid.New()
	categoryID := uuid.New()
	listingID := uuid.New()

	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID:       vendorID,
		BusinessName: "Supreme Build Supplies",
		Status:       "approved",
	})
	_ = store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID:             listingID,
		VendorID:       vendorID,
		CategoryID:     categoryID,
		Title:          "Coarse River Sand",
		UnitPrice:      1500.0,
		PricingUnit:    "ton",
		ApprovalStatus: "approved",
		IsActive:       true,
	})

	chkReq := &order.CheckoutRequest{
		Items: []*order.CheckoutItemRequest{
			{
				ListingID: listingID,
				Quantity:  2,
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

	// Create and dispatch a fulfillment trip
	driverID := uuid.New()
	trip, err := svc.CreateFulfillmentTrip(ctx, vendorID, orderID, &models.CreateFulfillmentTripRequest{
		TripNumber:          1,
		DispatchedQuantity:  2.0,
		DriverID:            &driverID,
		DriverName:          "Ramesh Kumar",
		DriverPhone:         "+919876543210",
		VehicleRegistration: "TS09EA1234",
	})
	if err != nil {
		t.Fatalf("failed to create trip: %v", err)
	}

	dispatchedTrip, err := svc.DispatchTrip(ctx, vendorID, trip.ID)
	if err != nil {
		t.Fatalf("failed to dispatch trip: %v", err)
	}
	if dispatchedTrip.TripStatus != models.TripStatusInTransit {
		t.Fatalf("expected trip in transit, got %s", dispatchedTrip.TripStatus)
	}

	// 1. Driver reports vehicle breakdown incident
	lat := 17.4435
	lng := 78.3772
	createReq := &models.CreateAdditionalSupportRequest{
		TripID:         &trip.ID,
		RequestType:    models.RequestTypeBreakdownAssistance,
		Description:    "Truck tire burst and axle damage near ring road",
		ResolutionMode: models.ResolutionModePlatformDispatch,
		Latitude:       &lat,
		Longitude:      &lng,
	}

	addReq, err := svc.CreateAdditionalRequest(ctx, driverID, orderID, createReq)
	if err != nil {
		t.Fatalf("failed to create additional support request: %v", err)
	}
	if addReq.Status != models.RequestStatusRequested {
		t.Fatalf("expected REQUESTED status, got %s", addReq.Status)
	}

	// Verify trip is now put ON_HOLD_BREAKDOWN
	tripsAfterIncident, _ := svc.ListFulfillmentTrips(ctx, customerID, orderID)
	if len(tripsAfterIncident) == 0 || tripsAfterIncident[0].TripStatus != models.TripStatusOnHold {
		t.Fatalf("expected trip to be ON_HOLD_BREAKDOWN, got %+v", tripsAfterIncident)
	}

	// 2. Vendor resolves with an extra fee of $750 requiring customer approval
	auxVendorID := uuid.New()
	resolveReq := &models.ResolveAdditionalSupportRequest{
		Status:            models.RequestStatusResolved,
		ResolutionMode:    models.ResolutionModePlatformDispatch,
		AdditionalFee:     750.0,
		AuxiliaryVendorID: &auxVendorID,
	}

	resolved, err := svc.ResolveAdditionalRequest(ctx, vendorID, addReq.ID, resolveReq)
	if err != nil {
		t.Fatalf("failed to resolve request: %v", err)
	}
	// Because additional fee > 0, status must become PENDING_CUSTOMER_APPROVAL
	if resolved.Status != models.RequestStatusPendingCustomerApproval {
		t.Fatalf("expected PENDING_CUSTOMER_APPROVAL, got %s", resolved.Status)
	}

	// Verify unauthorized user cannot approve fee
	attackerID := uuid.New()
	_, err = svc.CustomerIncidentDecision(ctx, attackerID, addReq.ID, &models.CustomerIncidentDecisionRequest{
		Action: "APPROVE",
	})
	if err == nil {
		t.Fatalf("expected error when non-customer tries to approve fee")
	}

	// 3. Customer approves fee -> status becomes CUSTOMER_APPROVED and trip resumes
	decisionResp, err := svc.CustomerIncidentDecision(ctx, customerID, addReq.ID, &models.CustomerIncidentDecisionRequest{
		Action: "APPROVE",
		Notes:  "Approved for quick turnaround",
	})
	if err != nil {
		t.Fatalf("failed customer incident decision: %v", err)
	}
	if decisionResp.Status != models.RequestStatusCustomerApproved {
		t.Fatalf("expected CUSTOMER_APPROVED, got %s", decisionResp.Status)
	}

	// Verify trip resumed back to IN_TRANSIT
	tripsAfterApproval, _ := svc.ListFulfillmentTrips(ctx, customerID, orderID)
	if tripsAfterApproval[0].TripStatus != models.TripStatusInTransit {
		t.Fatalf("expected trip to resume to IN_TRANSIT, got %s", tripsAfterApproval[0].TripStatus)
	}

	// 4. Test Customer Decline Workflow in separate incident
	createReq2 := &models.CreateAdditionalSupportRequest{
		TripID:         &trip.ID,
		RequestType:    models.RequestTypeExtraLabour,
		Description:    "Additional unloader requested at destination",
		ResolutionMode: models.ResolutionModeSelfResolve,
	}
	addReq2, err := svc.CreateAdditionalRequest(ctx, vendorID, orderID, createReq2)
	if err != nil {
		t.Fatalf("failed to create second additional request: %v", err)
	}

	resolveReq2 := &models.ResolveAdditionalSupportRequest{
		Status:         models.RequestStatusResolved,
		ResolutionMode: models.ResolutionModeSelfResolve,
		AdditionalFee:  250.0,
	}
	resolved2, err := svc.ResolveAdditionalRequest(ctx, vendorID, addReq2.ID, resolveReq2)
	if err != nil {
		t.Fatalf("failed to resolve request 2: %v", err)
	}
	if resolved2.Status != models.RequestStatusPendingCustomerApproval {
		t.Fatalf("expected PENDING_CUSTOMER_APPROVAL, got %s", resolved2.Status)
	}

	// Customer declines
	decisionResp2, err := svc.CustomerIncidentDecision(ctx, customerID, addReq2.ID, &models.CustomerIncidentDecisionRequest{
		Action: "DECLINE",
		Notes:  "Unloading already arranged locally",
	})
	if err != nil {
		t.Fatalf("failed to decline additional fee: %v", err)
	}
	if decisionResp2.Status != models.RequestStatusCustomerDeclined {
		t.Fatalf("expected CUSTOMER_DECLINED, got %s", decisionResp2.Status)
	}
}

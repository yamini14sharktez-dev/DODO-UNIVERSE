package database

import (
	"context"
	"encoding/json"
	"testing"

	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
)

func TestPackageRepository_Lifecycle(t *testing.T) {
	ctx := context.Background()
	store := NewMemoryStore()
	pkgRepo := store.Packages()

	// 1. Service Component Creation & Retrieval
	t.Run("ServiceComponent CRUD", func(t *testing.T) {
		comp := &models.ServiceComponent{
			ComponentKey:     "transportation",
			DisplayName:      "Vendor Transportation",
			Description:      "Safe on-road freight and delivery",
			PricingType:      models.PricingTypeDistanceMatrix,
			IsActive:         true,
			RequiresApproval: false,
			SortOrder:        2,
		}

		err := pkgRepo.CreateServiceComponent(ctx, comp)
		if err != nil {
			t.Fatalf("failed to create service component: %v", err)
		}
		if comp.ID == uuid.Nil {
			t.Fatalf("expected component ID to be populated")
		}

		// Prevent duplicate key
		duplicate := &models.ServiceComponent{
			ComponentKey: "transportation",
			DisplayName:  "Duplicate",
			PricingType:  models.PricingTypeFixedFlat,
		}
		if err := pkgRepo.CreateServiceComponent(ctx, duplicate); err != ErrAlreadyExists {
			t.Fatalf("expected ErrAlreadyExists on duplicate key, got %v", err)
		}

		// Retrieve by ID
		fetched, err := pkgRepo.GetServiceComponent(ctx, comp.ID)
		if err != nil {
			t.Fatalf("failed to get component by ID: %v", err)
		}
		if fetched.DisplayName != "Vendor Transportation" {
			t.Errorf("expected display name 'Vendor Transportation', got %s", fetched.DisplayName)
		}

		// Retrieve by Key
		byKey, err := pkgRepo.GetServiceComponentByKey(ctx, "transportation")
		if err != nil {
			t.Fatalf("failed to get component by key: %v", err)
		}
		if byKey.ID != comp.ID {
			t.Errorf("expected matching ID, got %s vs %s", byKey.ID, comp.ID)
		}

		// Update
		comp.DisplayName = "Vendor Express Transportation"
		if err := pkgRepo.UpdateServiceComponent(ctx, comp); err != nil {
			t.Fatalf("failed to update component: %v", err)
		}
		updated, _ := pkgRepo.GetServiceComponent(ctx, comp.ID)
		if updated.DisplayName != "Vendor Express Transportation" {
			t.Errorf("expected updated name, got %s", updated.DisplayName)
		}

		// List
		list, err := pkgRepo.ListServiceComponents(ctx, true)
		if err != nil {
			t.Fatalf("failed to list components: %v", err)
		}
		if len(list) == 0 {
			t.Fatalf("expected at least 1 component in list")
		}
	})

	// 2. Service Component Mapping
	t.Run("ServiceComponentMapping", func(t *testing.T) {
		mainServiceID := uuid.New()
		compID := uuid.New()

		// Seed component first
		_ = pkgRepo.CreateServiceComponent(ctx, &models.ServiceComponent{
			ID:           compID,
			ComponentKey: "unloading",
			DisplayName:  "Site Unloading",
			PricingType:  models.PricingTypeTieredSlab,
			IsActive:     true,
		})

		rules := json.RawMessage(`{"requires_any":["transportation"]}`)
		mapping := &models.ServiceComponentMapping{
			MainServiceID:     mainServiceID,
			ComponentID:       compID,
			IsMandatory:       false,
			IsDefaultSelected: true,
			DependencyRules:   rules,
		}

		if err := pkgRepo.MapComponentToService(ctx, mapping); err != nil {
			t.Fatalf("failed to map component to service: %v", err)
		}

		mappings, err := pkgRepo.ListComponentsForService(ctx, mainServiceID)
		if err != nil {
			t.Fatalf("failed to list service mappings: %v", err)
		}
		if len(mappings) != 1 {
			t.Fatalf("expected 1 mapping, got %d", len(mappings))
		}
		if mappings[0].Component == nil || mappings[0].Component.DisplayName != "Site Unloading" {
			t.Errorf("expected attached component metadata in mapping")
		}

		// Remove mapping
		if err := pkgRepo.RemoveComponentFromService(ctx, mainServiceID, compID); err != nil {
			t.Fatalf("failed to remove mapping: %v", err)
		}
		afterDelete, _ := pkgRepo.ListComponentsForService(ctx, mainServiceID)
		if len(afterDelete) != 0 {
			t.Errorf("expected 0 mappings after delete, got %d", len(afterDelete))
		}
	})

	// 3. Dynamic Requirement Fields
	t.Run("ComponentRequirementField", func(t *testing.T) {
		compID := uuid.New()
		opts := json.RawMessage(`["Ground Floor", "Floor 1-3", "Floor 4+"]`)
		valRules := json.RawMessage(`{"min": 0, "max": 20}`)

		field := &models.ComponentRequirementField{
			ComponentID:     compID,
			FieldKey:        "floor_level",
			FieldLabel:      "Delivery Floor Level",
			FieldType:       "number",
			IsRequired:      true,
			Options:         opts,
			ValidationRules: valRules,
			SortOrder:       1,
		}

		if err := pkgRepo.CreateRequirementField(ctx, field); err != nil {
			t.Fatalf("failed to create requirement field: %v", err)
		}

		fields, err := pkgRepo.ListRequirementFields(ctx, compID)
		if err != nil {
			t.Fatalf("failed to list requirement fields: %v", err)
		}
		if len(fields) != 1 || fields[0].FieldKey != "floor_level" {
			t.Errorf("expected field 'floor_level' in list")
		}

		if err := pkgRepo.DeleteRequirementField(ctx, field.ID); err != nil {
			t.Fatalf("failed to delete requirement field: %v", err)
		}
		afterDelete, _ := pkgRepo.ListRequirementFields(ctx, compID)
		if len(afterDelete) != 0 {
			t.Errorf("expected 0 fields after delete")
		}
	})

	// 4. Vendor Listing Components
	t.Run("VendorListingComponent", func(t *testing.T) {
		listingID := uuid.New()
		compID := uuid.New()
		_ = pkgRepo.CreateServiceComponent(ctx, &models.ServiceComponent{
			ID:           compID,
			ComponentKey: "material",
			DisplayName:  "Red Clay Bricks",
			PricingType:  models.PricingTypeUnitMultiplier,
			IsActive:     true,
		})

		pricing := json.RawMessage(`{"unit_price": 0.45, "pricing_unit": "brick"}`)
		rad := 25.0
		vlc := &models.VendorListingComponent{
			ListingID:       listingID,
			ComponentID:     compID,
			IsEnabled:       true,
			PricingConfig:   pricing,
			ServiceRadiusKM: &rad,
		}

		if err := pkgRepo.SaveVendorListingComponent(ctx, vlc); err != nil {
			t.Fatalf("failed to save vendor listing component: %v", err)
		}

		list, err := pkgRepo.ListComponentsForListing(ctx, listingID)
		if err != nil {
			t.Fatalf("failed to list components for listing: %v", err)
		}
		if len(list) != 1 {
			t.Fatalf("expected 1 listing component, got %d", len(list))
		}
		if list[0].Component == nil || list[0].Component.ComponentKey != "material" {
			t.Errorf("expected joined component metadata in listing component")
		}
	})

	// 5. Master Orders (Multi-Vendor Checkout Grouping)
	t.Run("MasterOrders", func(t *testing.T) {
		customerID := uuid.New()
		mo := &models.MasterOrder{
			CustomerID:       customerID,
			CustomerName:     "Arun Kumar",
			CustomerPhone:    "+919876543210",
			PaymentReference: "PAY_TEST_12345",
			PaymentStatus:    "paid",
			GrandTotal:       1250.50,
		}

		if err := pkgRepo.CreateMasterOrder(ctx, mo); err != nil {
			t.Fatalf("failed to create master order: %v", err)
		}

		fetched, err := pkgRepo.GetMasterOrder(ctx, mo.ID)
		if err != nil {
			t.Fatalf("failed to get master order: %v", err)
		}
		if fetched.GrandTotal != 1250.50 {
			t.Errorf("expected grand total 1250.50, got %f", fetched.GrandTotal)
		}

		userOrders, err := pkgRepo.ListCustomerMasterOrders(ctx, customerID)
		if err != nil {
			t.Fatalf("failed to list customer master orders: %v", err)
		}
		if len(userOrders) != 1 {
			t.Errorf("expected 1 master order for customer, got %d", len(userOrders))
		}
	})

	// 6. Order Selected Components
	t.Run("OrderSelectedComponents", func(t *testing.T) {
		orderID := uuid.New()
		inputs := json.RawMessage(`{"floor_level": 2, "has_lift": true}`)
		comps := []*models.OrderSelectedComponent{
			{
				ComponentID:    uuid.New(),
				ComponentKey:   "material",
				UnitPrice:      0.45,
				TotalPrice:     450.00,
				CustomerInputs: json.RawMessage(`{"quantity": 1000}`),
			},
			{
				ComponentID:    uuid.New(),
				ComponentKey:   "unloading",
				UnitPrice:      40.00,
				TotalPrice:     50.00,
				CustomerInputs: inputs,
			},
		}

		if err := pkgRepo.SaveOrderSelectedComponents(ctx, orderID, comps); err != nil {
			t.Fatalf("failed to save order selected components: %v", err)
		}

		saved, err := pkgRepo.ListOrderSelectedComponents(ctx, orderID)
		if err != nil {
			t.Fatalf("failed to list order selected components: %v", err)
		}
		if len(saved) != 2 {
			t.Fatalf("expected 2 selected components, got %d", len(saved))
		}
		if saved[1].TotalPrice != 50.00 {
			t.Errorf("expected 50.00 for unloading component total, got %f", saved[1].TotalPrice)
		}
	})

	// 7. Order Dynamic Stage Instances
	t.Run("OrderStageInstances", func(t *testing.T) {
		orderID := uuid.New()
		stages := []*models.OrderStageInstance{
			{
				OrderID:       orderID,
				StageKey:      "PLACED",
				StageName:     "Order Placed",
				SequenceOrder: 1,
				Status:        models.StageStatusCompleted,
				AssignedRole:  models.StageRoleCustomer,
			},
			{
				OrderID:       orderID,
				StageKey:      "CONFIRMED",
				StageName:     "Vendor Confirmed",
				SequenceOrder: 2,
				Status:        models.StageStatusActive,
				AssignedRole:  models.StageRoleVendor,
			},
			{
				OrderID:       orderID,
				StageKey:      "IN_TRANSIT",
				StageName:     "Goods in Transit",
				SequenceOrder: 3,
				Status:        models.StageStatusPending,
				AssignedRole:  models.StageRoleDriver,
			},
		}

		if err := pkgRepo.CreateOrderStageInstances(ctx, stages); err != nil {
			t.Fatalf("failed to create order stage instances: %v", err)
		}

		list, err := pkgRepo.ListOrderStageInstances(ctx, orderID)
		if err != nil {
			t.Fatalf("failed to list order stages: %v", err)
		}
		if len(list) != 3 {
			t.Fatalf("expected 3 stages, got %d", len(list))
		}

		// Advance stage 2 to completed
		vendorID := uuid.New()
		meta := json.RawMessage(`{"note": "Packed and dispatched"}`)
		if err := pkgRepo.UpdateOrderStageStatus(ctx, list[1].ID, models.StageStatusCompleted, &vendorID, meta); err != nil {
			t.Fatalf("failed to update order stage status: %v", err)
		}

		updatedStages, _ := pkgRepo.ListOrderStageInstances(ctx, orderID)
		if updatedStages[1].Status != models.StageStatusCompleted {
			t.Errorf("expected stage 2 to be COMPLETED, got %s", updatedStages[1].Status)
		}
		if updatedStages[1].CompletedBy == nil || *updatedStages[1].CompletedBy != vendorID {
			t.Errorf("expected CompletedBy to be vendorID")
		}
	})

	// 8. Fulfillment Trips (Multi-Trip Delivery)
	t.Run("OrderFulfillmentTrips", func(t *testing.T) {
		orderID := uuid.New()
		driverID := uuid.New()
		trip := &models.OrderFulfillmentTrip{
			OrderID:             orderID,
			TripNumber:          1,
			DispatchedQuantity:  3500.0,
			DriverID:            &driverID,
			DriverName:          "Ramesh Kumar",
			DriverPhone:         "+919876500001",
			VehicleRegistration: "TS 09 UB 1234",
			TripStatus:          models.TripStatusAssigned,
			VerificationPinHash: "hashed_pin_123456",
		}

		if err := pkgRepo.CreateFulfillmentTrip(ctx, trip); err != nil {
			t.Fatalf("failed to create fulfillment trip: %v", err)
		}

		fetched, err := pkgRepo.GetFulfillmentTrip(ctx, trip.ID)
		if err != nil {
			t.Fatalf("failed to get fulfillment trip: %v", err)
		}
		if fetched.DispatchedQuantity != 3500.0 {
			t.Errorf("expected 3500 dispatched quantity, got %f", fetched.DispatchedQuantity)
		}

		// Transition to In Transit
		if err := pkgRepo.UpdateFulfillmentTripStatus(ctx, trip.ID, models.TripStatusInTransit, nil); err != nil {
			t.Fatalf("failed to transition trip to in-transit: %v", err)
		}
		inTransit, _ := pkgRepo.GetFulfillmentTrip(ctx, trip.ID)
		if inTransit.TripStatus != models.TripStatusInTransit || inTransit.DepartedAt == nil {
			t.Errorf("expected IN_TRANSIT with DepartedAt timestamp populated")
		}

		// Transition to Delivered with PoD photos
		photos := json.RawMessage(`["https://storage.dodouniverse.com/pod1.jpg"]`)
		if err := pkgRepo.UpdateFulfillmentTripStatus(ctx, trip.ID, models.TripStatusDelivered, photos); err != nil {
			t.Fatalf("failed to transition trip to delivered: %v", err)
		}
		delivered, _ := pkgRepo.GetFulfillmentTrip(ctx, trip.ID)
		if delivered.TripStatus != models.TripStatusDelivered || delivered.DeliveredAt == nil {
			t.Errorf("expected DELIVERED with DeliveredAt timestamp populated")
		}
	})

	// 9. Additional Support Requests (Foundations for Phase 6)
	t.Run("OrderAdditionalRequests", func(t *testing.T) {
		orderID := uuid.New()
		driverID := uuid.New()
		lat, lng := 17.4485, 78.3742

		req := &models.OrderAdditionalRequest{
			OrderID:        orderID,
			RequestedBy:    driverID,
			RequestType:    models.RequestTypeBreakdownAssistance,
			Description:    "Rear tire puncture on Outer Ring Road, requires mobile mechanic",
			Status:         models.RequestStatusRequested,
			Latitude:       &lat,
			Longitude:      &lng,
		}

		if err := pkgRepo.CreateAdditionalRequest(ctx, req); err != nil {
			t.Fatalf("failed to create additional request: %v", err)
		}

		fetched, err := pkgRepo.GetAdditionalRequest(ctx, req.ID)
		if err != nil {
			t.Fatalf("failed to get additional request: %v", err)
		}
		if fetched.RequestType != models.RequestTypeBreakdownAssistance {
			t.Errorf("expected breakdown assistance, got %s", fetched.RequestType)
		}

		// Resolve request with platform auxiliary vendor and fee
		auxVendorID := uuid.New()
		if err := pkgRepo.UpdateAdditionalRequestStatus(ctx, req.ID, models.RequestStatusResolved, models.ResolutionModePlatformDispatch, 75.00, &auxVendorID); err != nil {
			t.Fatalf("failed to update additional request status: %v", err)
		}

		resolved, _ := pkgRepo.GetAdditionalRequest(ctx, req.ID)
		if resolved.Status != models.RequestStatusResolved || resolved.AdditionalFee != 75.00 || resolved.ResolvedAt == nil {
			t.Errorf("expected resolved request with fee and resolved timestamp populated")
		}
	})
}

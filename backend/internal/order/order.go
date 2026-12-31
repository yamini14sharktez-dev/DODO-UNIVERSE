package order

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"math"
	"net/http"
	"strings"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/pkg/response"

	"github.com/google/uuid"
)

func OrderNotificationMetadata(orderID uuid.UUID, masterOrderID *uuid.UUID, recipientRole string) json.RawMessage {
	meta := map[string]interface{}{
		"order_id":       orderID.String(),
		"recipient_role": recipientRole,
	}
	if masterOrderID != nil && *masterOrderID != uuid.Nil {
		meta["master_order_id"] = masterOrderID.String()
	}
	b, _ := json.Marshal(meta)
	return b
}

type Service interface {
	PlaceProductOrder(ctx context.Context, customerID uuid.UUID, req *ProductOrderRequest) (*models.AdminOrder, error)
	BookServiceAppointment(ctx context.Context, customerID uuid.UUID, req *BookingRequest) (*models.AdminOrder, *models.ServiceBooking, error)
	GetOrder(ctx context.Context, userID uuid.UUID, orderID uuid.UUID) (*models.AdminOrder, *models.ServiceBooking, error)
	ListLinkedStackOrders(ctx context.Context, order *models.AdminOrder) ([]*models.AdminOrder, error)
	ListCustomerOrders(ctx context.Context, customerID uuid.UUID) ([]*models.AdminOrder, error)
	ListVendorOrders(ctx context.Context, vendorID uuid.UUID) ([]*models.AdminOrder, error)
	TransitionStatus(ctx context.Context, actorID uuid.UUID, actorType string, orderID uuid.UUID, req *TransitionStatusRequest) error
	RescheduleBooking(ctx context.Context, actorID uuid.UUID, actorType string, bookingID uuid.UUID, req *RescheduleRequest) error
	GetStatusHistory(ctx context.Context, userID uuid.UUID, orderID uuid.UUID) ([]*models.OrderStatusHistory, error)
	GetOrderComponents(ctx context.Context, userID, orderID uuid.UUID) ([]*models.OrderSelectedComponent, error)
	UpdateOrderComponentFulfillment(ctx context.Context, vendorID, orderID, componentID uuid.UUID, req *models.UpdateOrderComponentFulfillmentRequest) (*models.OrderSelectedComponent, error)
	UpdateOrderDeliveryAddress(ctx context.Context, customerID, orderID uuid.UUID, newAddress json.RawMessage) (*models.AdminOrder, error)
	ReplaceOrderVendor(ctx context.Context, customerID, orderID, newListingID uuid.UUID) (*ReplaceOrderVendorResponse, error)
	RunExpirySweep(ctx context.Context) (int, error)

	// Cart & Dynamic Packages (Phase 4)
	CalculateQuote(ctx context.Context, item *CartItemQuoteRequest) (*ItemizedPriceBreakdown, error)
	RevalidateCart(ctx context.Context, items []*CartItemQuoteRequest) (*CartRevalidationResponse, error)
	ProcessCheckout(ctx context.Context, customerID uuid.UUID, req *CheckoutRequest) (*CheckoutResponse, error)
	GetMasterOrder(ctx context.Context, customerID, masterOrderID uuid.UUID) (*models.MasterOrder, error)
	GetListingComponentsWithRequirements(ctx context.Context, listingID uuid.UUID) ([]*ListingComponentDetail, error)

	// Dynamic Stages & Fulfillment Trips (Phase 5)
	GetOrderStages(ctx context.Context, userID, orderID uuid.UUID) ([]*models.OrderStageInstance, error)
	CompleteOrderStage(ctx context.Context, actorID uuid.UUID, actorRole string, orderID uuid.UUID, stageKey string, req *models.CompleteOrderStageRequest) (*models.OrderStageInstance, error)
	CreateFulfillmentTrip(ctx context.Context, vendorID, orderID uuid.UUID, req *models.CreateFulfillmentTripRequest) (*models.OrderFulfillmentTrip, error)
	ListFulfillmentTrips(ctx context.Context, userID, orderID uuid.UUID) ([]*models.OrderFulfillmentTrip, error)
	DispatchTrip(ctx context.Context, vendorID, tripID uuid.UUID) (*models.OrderFulfillmentTrip, error)
	VerifyTripDelivery(ctx context.Context, actorID, tripID uuid.UUID, req *models.VerifyFulfillmentTripRequest) (*models.OrderFulfillmentTrip, error)

	// Additional Support & Incident Requests (Phase 6)
	CreateAdditionalRequest(ctx context.Context, userID, orderID uuid.UUID, req *models.CreateAdditionalSupportRequest) (*models.OrderAdditionalRequest, error)
	ListAdditionalRequests(ctx context.Context, userID, orderID uuid.UUID) ([]*models.OrderAdditionalRequest, error)
	ResolveAdditionalRequest(ctx context.Context, actorID, reqID uuid.UUID, req *models.ResolveAdditionalSupportRequest) (*models.OrderAdditionalRequest, error)
	CustomerIncidentDecision(ctx context.Context, customerID, reqID uuid.UUID, req *models.CustomerIncidentDecisionRequest) (*models.OrderAdditionalRequest, error)
}

type orderService struct {
	store database.Store
}

func NewService(store database.Store) Service {
	return &orderService{store: store}
}

// Request and Response DTOs
type ProductOrderRequest struct {
	ListingID       uuid.UUID       `json:"listing_id"`
	Quantity        float64         `json:"quantity"`
	DeliveryAddress json.RawMessage `json:"delivery_address"`
	CustomerNotes   string          `json:"customer_notes"`
	RentalStartAt   *time.Time      `json:"rental_start_at,omitempty"`
	RentalEndAt     *time.Time      `json:"rental_end_at,omitempty"`
	IdempotencyKey  string          `json:"idempotency_key,omitempty"`
}

type BookingRequest struct {
	ListingID            uuid.UUID              `json:"listing_id"`
	ServiceDate          string                 `json:"service_date"` // YYYY-MM-DD
	Timezone             string                 `json:"timezone"`     // e.g. "Asia/Kolkata"
	StartAt              time.Time              `json:"start_at"`
	EndAt                time.Time              `json:"end_at"`
	ServiceAddress       json.RawMessage        `json:"service_address"`
	SpecialInstructions  string                 `json:"special_instructions"`
	SelectedComponentIDs []uuid.UUID            `json:"selected_component_ids,omitempty"`
	CustomerInputs       map[string]interface{} `json:"customer_inputs,omitempty"`
	DeliveryDistanceKM   float64                `json:"delivery_distance_km,omitempty"`
}

type RescheduleRequest struct {
	NewDate  string    `json:"new_date"` // YYYY-MM-DD
	NewStart time.Time `json:"new_start"`
	NewEnd   time.Time `json:"new_end"`
	Timezone string    `json:"timezone"`
	Reason   string    `json:"reason"`
}

type TransitionStatusRequest struct {
	BookingID         *uuid.UUID `json:"booking_id,omitempty"`
	FromStatus        string     `json:"from_status"`
	ToStatus          string     `json:"to_status"`
	Reason            string     `json:"reason"`
	DeclineReasonKey  string     `json:"decline_reason_key,omitempty"`
	DeactivateListing bool       `json:"deactivate_listing,omitempty"`
}

func (s *orderService) PlaceProductOrder(ctx context.Context, customerID uuid.UUID, req *ProductOrderRequest) (*models.AdminOrder, error) {
	if req.ListingID == uuid.Nil {
		return nil, errors.New("listing_id is required")
	}

	// 1. Fetch listing and validate MOQ
	listing, err := s.getListing(ctx, req.ListingID)
	if err != nil {
		return nil, fmt.Errorf("listing not found: %w", err)
	}
	if !listing.IsActive || listing.ApprovalStatus != "approved" {
		return nil, errors.New("this listing is currently inactive or not approved for orders")
	}

	// 1b. Centralized Availability Control: Verify vendor global registration is approved
	gvr, err := s.store.Vendor().GetGlobalVendorRegistration(ctx, listing.VendorID)
	if err != nil || gvr == nil || gvr.Status != "approved" {
		return nil, errors.New("vendor is currently inactive or suspended and cannot accept new orders")
	}

	// 1c. Verify the listing's Admin service & parent Main Service chain are active
	if listing.CategoryID != uuid.Nil {
		if active, err := s.store.Vendor().IsCategoryChainActive(ctx, listing.CategoryID); err == nil && !active {
			return nil, errors.New("this service or its parent Main Service is currently inactive and cannot accept new orders")
		}
	}

	if req.Quantity < listing.MinOrderQuantity {
		return nil, fmt.Errorf("ordered quantity (%.2f) is below the minimum order quantity (%.2f)", req.Quantity, listing.MinOrderQuantity)
	}
	if err := models.ValidateListingQuantityRules(listing, req.Quantity); err != nil {
		return nil, err
	}

	// Calculate prices strictly in Go backend using approved final_price
	effectivePrice := listing.FinalPrice
	if effectivePrice <= 0 {
		effectivePrice = listing.UnitPrice
	}
	subtotal := req.Quantity * effectivePrice
	transportFee := 0.00
	if listing.HasTransportation {
		transportFee = listing.TransportationFee
	}
	totalAmount := subtotal + transportFee
	commissionRate := 0.10 // 10% default platform commission
	commissionAmount := totalAmount * commissionRate

	categoryName := ""
	if listing.CategoryID != uuid.Nil {
		if cat, catErr := s.store.Vendor().GetServiceCategoryByID(ctx, listing.CategoryID); catErr == nil && cat != nil {
			categoryName = cat.Name
		}
	}

	vcID, vcName, vcPath := s.resolveVendorCategorySnapshot(ctx, listing)

	orderID := uuid.New()
	detailsMap := map[string]interface{}{
		"category_id":        listing.CategoryID.String(),
		"category_name":      categoryName,
		"regular_price":      listing.RegularPrice,
		"discount_type":      listing.DiscountType,
		"discount_value":     listing.DiscountValue,
		"final_price":        effectivePrice,
		"unit_price":         effectivePrice,
		"pricing_unit":       listing.PricingUnit,
		"quantity":           req.Quantity,
		"subtotal":           subtotal,
		"has_transportation": listing.HasTransportation,
		"transportation_fee": transportFee,
		"delivery_address":   req.DeliveryAddress,
		"customer_notes":     req.CustomerNotes,
	}
	if vcID != nil {
		detailsMap["vendor_category_id"] = vcID.String()
		if vcName != "" {
			detailsMap["vendor_category_name"] = vcName
		}
		if vcPath != "" {
			detailsMap["vendor_category_path"] = vcPath
		}
	}
	detailsPayload, _ := json.Marshal(detailsMap)

	dueAt := time.Now().UTC().Add(s.vendorResponseDeadlineDuration(ctx))
	order := &models.AdminOrder{
		ID:                  orderID,
		OrderType:           "product_order",
		CustomerID:          customerID,
		VendorID:            listing.VendorID,
		ListingID:           &listing.ID,
		ListingTitle:        listing.Title,
		Status:              "pending",
		TotalAmount:         totalAmount,
		CommissionAmount:    commissionAmount,
		OrderDetails:        detailsPayload,
		StockState:          models.OrderStockStateNone,
		VendorResponseDueAt: &dueAt,
		IdempotencyKey:      strings.TrimSpace(req.IdempotencyKey),
	}

	var reserveOutcomes []database.StockReservationOutcome
	if err := s.store.WithTx(ctx, func(txStore database.Store) error {
		if err := txStore.Orders().CreateProductOrder(ctx, order); err != nil {
			return err
		}
		if txStore.Inventory() != nil {
			ocs, rerr := txStore.Inventory().ReserveOrderStock(ctx, []database.StockReservationItem{
				{
					OrderID:        orderID,
					CustomerID:     customerID,
					ListingID:      listing.ID,
					Quantity:       req.Quantity,
					RentalStartAt:  req.RentalStartAt,
					RentalEndAt:    req.RentalEndAt,
					IdempotencyKey: fmt.Sprintf("direct:%s", orderID),
					Reason:         "Reserved on direct product order placement",
				},
			})
			if rerr != nil {
				return rerr
			}
			reserveOutcomes = ocs
			if len(ocs) > 0 && ocs[0].StockState == models.OrderStockStateReserved {
				order.StockState = models.OrderStockStateReserved
			}
		}
		return nil
	}); err != nil {
		return nil, err
	}
	s.notifyStockCrossings(ctx, map[uuid.UUID]*models.ProductListing{listing.ID: listing}, reserveOutcomes)
	return order, nil
}

func (s *orderService) BookServiceAppointment(ctx context.Context, customerID uuid.UUID, req *BookingRequest) (*models.AdminOrder, *models.ServiceBooking, error) {
	if req.ListingID == uuid.Nil {
		return nil, nil, errors.New("listing_id is required")
	}

	// 1. Fetch listing
	listing, err := s.getListing(ctx, req.ListingID)
	if err != nil {
		return nil, nil, fmt.Errorf("listing not found: %w", err)
	}
	if !listing.IsActive || listing.ApprovalStatus != "approved" {
		return nil, nil, errors.New("this listing is currently inactive or not approved for bookings")
	}

	// 1b. Centralized Availability Control: Verify vendor global registration is approved
	gvr, err := s.store.Vendor().GetGlobalVendorRegistration(ctx, listing.VendorID)
	if err != nil || gvr == nil || gvr.Status != "approved" {
		return nil, nil, errors.New("vendor is currently inactive or suspended and cannot accept new bookings")
	}

	// 1c. Verify the listing's Admin service & parent Main Service chain are active
	if listing.CategoryID != uuid.Nil {
		if active, err := s.store.Vendor().IsCategoryChainActive(ctx, listing.CategoryID); err == nil && !active {
			return nil, nil, errors.New("this service or its parent Main Service is currently inactive and cannot accept new bookings")
		}
	}

	// 2. Validate Timezone
	tz := req.Timezone
	if tz == "" {
		tz = "Asia/Kolkata"
	}
	loc, err := time.LoadLocation(tz)
	if err != nil {
		return nil, nil, fmt.Errorf("invalid timezone '%s': %w", tz, err)
	}

	// 3. Validate start_at < end_at & positive duration
	startUTC := req.StartAt.UTC()
	endUTC := req.EndAt.UTC()
	if !endUTC.After(startUTC) {
		return nil, nil, errors.New("booking end time must be after start time")
	}
	durationMinutes := int(endUTC.Sub(startUTC).Minutes())
	if durationMinutes <= 0 || durationMinutes > 1440 {
		return nil, nil, errors.New("booking duration must be between 1 minute and 24 hours")
	}

	// 4. Validate Minimum 30-minute lead time & max 90-day advance window
	nowUTC := time.Now().UTC()
	if startUTC.Before(nowUTC.Add(30 * time.Minute)) {
		return nil, nil, errors.New("bookings require at least 30 minutes advance notice")
	}
	if startUTC.After(nowUTC.AddDate(0, 0, 90)) {
		return nil, nil, errors.New("bookings cannot be made more than 90 days in advance")
	}

	// 5. Validate service_date matches local date of start_at
	localStart := startUTC.In(loc)
	expectedDate := localStart.Format("2006-01-02")
	if req.ServiceDate != "" && req.ServiceDate != expectedDate {
		req.ServiceDate = expectedDate
	}
	if req.ServiceDate == "" {
		req.ServiceDate = expectedDate
	}

	// 5b. Separate capacity check for bookable services (never uses product unit stock)
	if s.store != nil && s.store.Inventory() != nil {
		maxPerSlot := 1
		dailyLimit := 0
		if len(listing.ServiceRules) > 0 {
			var rules map[string]interface{}
			if json.Unmarshal(listing.ServiceRules, &rules) == nil {
				if v, ok := rules["max_bookings_per_slot"].(float64); ok && int(v) > 0 {
					maxPerSlot = int(v)
				}
				if v, ok := rules["daily_booking_limit"].(float64); ok && int(v) > 0 {
					dailyLimit = int(v)
				}
			}
		}
		slotUsed, dailyUsed, cErr := s.store.Inventory().CountBookingSlotUsage(ctx, listing.ID, listing.VendorID, req.ServiceDate, startUTC, endUTC)
		if cErr == nil {
			if slotUsed >= maxPerSlot {
				return nil, nil, database.ErrSlotUnavailable
			}
			if dailyLimit > 0 && dailyUsed >= dailyLimit {
				return nil, nil, errors.New("SLOT_UNAVAILABLE: daily booking limit reached for this service. Please select another date")
			}
		}
	}

	orderID := uuid.New()
	bookingID := uuid.New()

	// 6. Validate and price optional/included/customer-arranged Admin service components
	effectiveInputs := make(map[string]interface{}, len(req.CustomerInputs)+2)
	for k, v := range req.CustomerInputs {
		effectiveInputs[k] = v
	}
	if addrText := extractDeliveryAddressText(req.ServiceAddress); addrText != "" {
		if _, exists := effectiveInputs["delivery_address"]; !exists {
			effectiveInputs["delivery_address"] = addrText
		}
		if _, exists := effectiveInputs["service_address"]; !exists {
			effectiveInputs["service_address"] = addrText
		}
	}

	compDetails, compErr := s.GetListingComponentsWithRequirements(ctx, listing.ID)
	compByID := make(map[uuid.UUID]*ListingComponentDetail, len(compDetails))
	if compErr == nil {
		for _, cd := range compDetails {
			if cd != nil && cd.VendorListingComponent != nil {
				compByID[cd.ComponentID] = cd
			}
		}
	}

	selectedSet := make(map[uuid.UUID]bool, len(req.SelectedComponentIDs))
	for _, selID := range req.SelectedComponentIDs {
		if selID == uuid.Nil {
			continue
		}
		cd, exists := compByID[selID]
		if !exists || !cd.IsEnabled || cd.OfferingMode == models.OfferingModeNotOffered {
			return nil, nil, errors.New("selected service component is unavailable or not offered by the vendor")
		}
		if cd.ProvisionMode != models.ProvisionModeCustomerArranged &&
			cd.ServiceRadiusKM != nil && *cd.ServiceRadiusKM > 0 &&
			req.DeliveryDistanceKM > *cd.ServiceRadiusKM {
			return nil, nil, fmt.Errorf("service distance (%.1f km) exceeds vendor component radius (%.1f km)", req.DeliveryDistanceKM, *cd.ServiceRadiusKM)
		}
		selectedSet[selID] = true
	}

	var componentsTotal float64
	var persistedComponents []*models.OrderSelectedComponent
	var componentSnapshots []map[string]interface{}
	inputsJSON, _ := json.Marshal(effectiveInputs)

	if compErr == nil && len(compDetails) > 0 {
		for _, cd := range compDetails {
			if cd == nil || cd.VendorListingComponent == nil {
				continue
			}
			vlc := cd.VendorListingComponent
			if !vlc.IsEnabled ||
				vlc.OfferingMode == models.OfferingModeNotOffered ||
				vlc.ProvisionMode == models.ProvisionModeNotApplicable {
				continue
			}

			isCustomerArranged := vlc.OfferingMode == models.OfferingModeCustomerArranged ||
				vlc.ProvisionMode == models.ProvisionModeCustomerArranged
			isIncluded := vlc.OfferingMode == models.OfferingModeIncludedInBase
			isSelected := selectedSet[vlc.ComponentID]

			// Optional add-ons are never compulsory: skip if not selected by customer.
			if !isCustomerArranged && !isIncluded && !isSelected {
				continue
			}

			compKey := "component"
			displayName := "Service Component"
			pricingType := models.PricingTypeUnitMultiplier
			if vlc.Component != nil {
				if vlc.Component.ComponentKey != "" {
					compKey = vlc.Component.ComponentKey
				}
				if vlc.Component.DisplayName != "" {
					displayName = vlc.Component.DisplayName
				}
				if vlc.Component.PricingType != "" {
					pricingType = vlc.Component.PricingType
				}
			} else if comp, err := s.store.Packages().GetServiceComponent(ctx, vlc.ComponentID); err == nil && comp != nil {
				if comp.ComponentKey != "" {
					compKey = comp.ComponentKey
				}
				if comp.DisplayName != "" {
					displayName = comp.DisplayName
				}
				if comp.PricingType != "" {
					pricingType = comp.PricingType
				}
			}

			// Validate required Admin requirement fields for this component
			for _, f := range cd.RequirementFields {
				if f == nil || !f.IsRequired {
					continue
				}
				applies := false
				if isCustomerArranged {
					applies = f.AppliesTo == models.AppliesToWhenCustomerArranges ||
						f.AppliesTo == models.AppliesToAlways ||
						f.AppliesTo == models.AppliesToResponsibleParty
				} else {
					applies = f.AppliesTo == models.AppliesToWhenVendorProvides || f.AppliesTo == models.AppliesToAlways
				}
				if !applies {
					continue
				}
				val1, ok1 := effectiveInputs[f.FieldKey]
				val2, ok2 := effectiveInputs[fmt.Sprintf("%s_%s", vlc.ComponentID, f.FieldKey)]
				var rawVal interface{}
				hasKey := false
				if ok2 {
					rawVal = val2
					hasKey = true
				} else if ok1 {
					rawVal = val1
					hasKey = true
				}
				validVal := false
				if hasKey && rawVal != nil {
					if strings.EqualFold(f.FieldType, "boolean") {
						if bVal, ok := rawVal.(bool); ok && bVal {
							validVal = true
						}
					} else if strings.TrimSpace(fmt.Sprintf("%v", rawVal)) != "" {
						validVal = true
					}
				}
				if !validVal {
					return nil, nil, fmt.Errorf("required field '%s' is missing for %s", f.FieldLabel, displayName)
				}
			}

			// Server-side component charge (included & customer-arranged = ₹0)
			var compCost float64
			if !isIncluded && !isCustomerArranged {
				var pConf struct {
					BaseFee   float64 `json:"base_fee"`
					UnitRate  float64 `json:"unit_rate"`
					PerKmRate float64 `json:"per_km_rate"`
				}
				if len(vlc.PricingConfig) > 0 {
					_ = json.Unmarshal(vlc.PricingConfig, &pConf)
				}
				compCost = pConf.BaseFee
				switch pricingType {
				case models.PricingTypeDistanceMatrix:
					if req.DeliveryDistanceKM > 0 && pConf.PerKmRate > 0 {
						compCost += req.DeliveryDistanceKM * pConf.PerKmRate
					}
				case models.PricingTypeTieredSlab, models.PricingTypeUnitMultiplier:
					if pConf.UnitRate > 0 {
						compCost += pConf.UnitRate
					}
				}
				compCost = math.Round(compCost*100) / 100
				componentsTotal += compCost
			}

			provMode := vlc.ProvisionMode
			if provMode == "" {
				if isCustomerArranged {
					provMode = models.ProvisionModeCustomerArranged
				} else {
					provMode = models.ProvisionModeVendorProvided
				}
			}
			persistedComponents = append(persistedComponents, &models.OrderSelectedComponent{
				ID:             uuid.New(),
				OrderID:        orderID,
				ComponentID:    vlc.ComponentID,
				ComponentKey:   compKey,
				ProvisionMode:  provMode,
				UnitPrice:      compCost,
				TotalPrice:     compCost,
				CustomerInputs: inputsJSON,
			})
			componentSnapshots = append(componentSnapshots, map[string]interface{}{
				"component_id":   vlc.ComponentID.String(),
				"component_key":  compKey,
				"display_name":   displayName,
				"offering_mode":  vlc.OfferingMode,
				"provision_mode": provMode,
				"price":          compCost,
			})
		}
	}

	// Amount calculation: Base unit price + applicable optional component charges
	componentsTotal = math.Round(componentsTotal*100) / 100
	totalAmount := math.Round((listing.UnitPrice+componentsTotal)*100) / 100
	commissionAmount := math.Round(totalAmount*0.10*100) / 100 // 10% platform fee

	categoryName := ""
	if listing.CategoryID != uuid.Nil {
		if cat, catErr := s.store.Vendor().GetServiceCategoryByID(ctx, listing.CategoryID); catErr == nil && cat != nil {
			categoryName = cat.Name
		}
	}

	vcID, vcName, vcPath := s.resolveVendorCategorySnapshot(ctx, listing)

	detailsMap := map[string]interface{}{
		"category_id":          listing.CategoryID.String(),
		"category_name":        categoryName,
		"unit_price":           listing.UnitPrice,
		"pricing_unit":         listing.PricingUnit,
		"duration_minutes":     durationMinutes,
		"service_date":         req.ServiceDate,
		"timezone":             tz,
		"start_at":             startUTC.Format(time.RFC3339),
		"end_at":               endUTC.Format(time.RFC3339),
		"special_instructions": req.SpecialInstructions,
	}
	if len(componentSnapshots) > 0 {
		detailsMap["base_amount"] = listing.UnitPrice
		detailsMap["components_total"] = componentsTotal
		detailsMap["selected_components"] = componentSnapshots
		if len(req.CustomerInputs) > 0 {
			detailsMap["customer_inputs"] = req.CustomerInputs
		}
	}
	if vcID != nil {
		detailsMap["vendor_category_id"] = vcID.String()
		if vcName != "" {
			detailsMap["vendor_category_name"] = vcName
		}
		if vcPath != "" {
			detailsMap["vendor_category_path"] = vcPath
		}
	}
	detailsPayload, _ := json.Marshal(detailsMap)

	order := &models.AdminOrder{
		ID:               orderID,
		OrderType:        "service_booking",
		CustomerID:       customerID,
		VendorID:         listing.VendorID,
		ListingID:        &listing.ID,
		ListingTitle:     listing.Title,
		Status:           "pending",
		TotalAmount:      totalAmount,
		CommissionAmount: commissionAmount,
		OrderDetails:     detailsPayload,
	}

	booking := &models.ServiceBooking{
		ID:                  bookingID,
		OrderID:             orderID,
		CustomerID:          customerID,
		VendorID:            listing.VendorID,
		ServiceDate:         req.ServiceDate,
		Timezone:            tz,
		StartAt:             startUTC,
		EndAt:               endUTC,
		DurationMinutes:     durationMinutes,
		ServiceAddress:      req.ServiceAddress,
		BookingStatus:       "requested",
		SpecialInstructions: req.SpecialInstructions,
	}

	if err := s.store.Orders().CreateServiceBooking(ctx, order, booking); err != nil {
		if errors.Is(err, database.ErrSlotUnavailable) {
			return nil, nil, errors.New("SLOT_UNAVAILABLE: this time slot has just been booked by another customer. Please select another slot")
		}
		return nil, nil, err
	}

	if len(persistedComponents) > 0 {
		if err := s.store.Packages().SaveOrderSelectedComponents(ctx, orderID, persistedComponents); err != nil {
			return nil, nil, fmt.Errorf("booking created but failed to save selected components for order %s: %w", orderID, err)
		}
	}

	return order, booking, nil
}

func (s *orderService) GetOrder(ctx context.Context, userID uuid.UUID, orderID uuid.UUID) (*models.AdminOrder, *models.ServiceBooking, error) {
	order, booking, err := s.store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		return nil, nil, err
	}
	// Verify user is either the customer or the vendor of the order
	if order.CustomerID != userID && order.VendorID != userID {
		return nil, nil, errors.New("unauthorized to view this order")
	}
	return order, booking, nil
}

func (s *orderService) ListLinkedStackOrders(ctx context.Context, order *models.AdminOrder) ([]*models.AdminOrder, error) {
	if order == nil || order.MasterOrderID == nil || *order.MasterOrderID == uuid.Nil {
		return nil, nil
	}
	subs, err := s.store.Orders().ListSubOrdersByMasterOrderID(ctx, *order.MasterOrderID)
	if err != nil {
		return nil, err
	}
	linked := make([]*models.AdminOrder, 0, len(subs))
	for _, sub := range subs {
		if sub == nil || sub.ID == order.ID {
			continue
		}
		linked = append(linked, sub)
	}
	return linked, nil
}

func (s *orderService) ListCustomerOrders(ctx context.Context, customerID uuid.UUID) ([]*models.AdminOrder, error) {
	return s.store.Orders().ListCustomerOrders(ctx, customerID)
}

func (s *orderService) ListVendorOrders(ctx context.Context, vendorID uuid.UUID) ([]*models.AdminOrder, error) {
	return s.store.Orders().ListVendorIncomingOrders(ctx, vendorID)
}

func (s *orderService) TransitionStatus(ctx context.Context, actorID uuid.UUID, actorType string, orderID uuid.UUID, req *TransitionStatusRequest) error {
	order, booking, err := s.store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		return err
	}

	// Dynamically determine effective role based on relationship with this specific order
	effectiveActor := actorType
	if order.VendorID == actorID {
		effectiveActor = "vendor"
	} else if order.CustomerID == actorID {
		effectiveActor = "customer"
	} else if actorType == "admin" {
		effectiveActor = "admin"
	} else {
		return errors.New("unauthorized: actor is not associated with this order")
	}

	// Validate vendor is globally approved when acting as vendor
	if effectiveActor == "vendor" && s.store != nil && s.store.Vendor() != nil {
		reg, err := s.store.Vendor().GetGlobalVendorRegistration(ctx, actorID)
		if err != nil || reg == nil || reg.Status != "approved" {
			return errors.New("unauthorized: vendor is not approved to perform vendor operations")
		}
	}

	// Validate business status transition state machine
	if booking != nil {
		if err := validateBookingAwareTransition(effectiveActor, req.FromStatus, req.ToStatus); err != nil {
			return err
		}
	} else {
		if err := validateTransition(effectiveActor, req.FromStatus, req.ToStatus); err != nil {
			return err
		}
	}

	if req.ToStatus == "rejected" && strings.TrimSpace(req.Reason) == "" {
		return errors.New("rejection reason is required when rejecting an order")
	}

	err = s.store.WithTx(ctx, func(txStore database.Store) error {
		if booking != nil {
			bID := booking.ID
			if req.BookingID != nil && *req.BookingID != uuid.Nil {
				bID = *req.BookingID
			}
			fromBookingStatus := strings.ToLower(strings.TrimSpace(req.FromStatus))
			if fromBookingStatus == "" || (fromBookingStatus == "pending" && booking.BookingStatus == "requested") {
				fromBookingStatus = booking.BookingStatus
			}
			if terr := txStore.Orders().TransitionBookingStatus(ctx, bID, fromBookingStatus, req.ToStatus, effectiveActor, &actorID, req.Reason); terr != nil {
				return terr
			}
		} else {
			if terr := txStore.Orders().TransitionOrderStatus(ctx, orderID, req.FromStatus, req.ToStatus, effectiveActor, &actorID, req.Reason); terr != nil {
				return terr
			}
		}

		if txStore.Inventory() != nil {
			toLower := strings.ToLower(strings.TrimSpace(req.ToStatus))
			switch toLower {
			case "confirmed":
				actorPtr := actorID
				if ierr := txStore.Inventory().CommitOrderStock(ctx, orderID, effectiveActor, &actorPtr, fmt.Sprintf("commit:%s", orderID)); ierr != nil {
					return fmt.Errorf("failed to commit stock for order %s: %w", orderID, ierr)
				}
			case "rejected", "cancelled":
				actorPtr := actorID
				if _, ierr := txStore.Inventory().RestoreOrderStock(ctx, orderID, effectiveActor, &actorPtr, req.Reason, models.LedgerChangeOrderRestore, fmt.Sprintf("restore:%s:%s", toLower, orderID)); ierr != nil {
					return fmt.Errorf("failed to restore stock for order %s: %w", orderID, ierr)
				}
			}
		}

		if req.ToStatus == "rejected" && req.DeactivateListing && order.ListingID != nil && txStore.Admin() != nil {
			if lerr := txStore.Admin().UpdateListingActiveStatus(ctx, *order.ListingID, false); lerr != nil {
				return fmt.Errorf("failed to deactivate listing %s: %w", *order.ListingID, lerr)
			}
		}

		if serr := syncStagesOnOrderTransitionWithStore(ctx, txStore, orderID, req.ToStatus, actorID); serr != nil {
			return fmt.Errorf("failed to sync fulfillment stages for order %s: %w", orderID, serr)
		}

		return nil
	})
	if err != nil {
		return err
	}

	shortID := orderID.String()
	if len(shortID) > 8 {
		shortID = shortID[:8]
	}

	// Best-effort post-commit notifications (always logged if delivery fails)
	if req.ToStatus == "confirmed" {
		if s.store != nil && s.store.Vendor() != nil {
			if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
				ID:               uuid.New(),
				UserID:           order.CustomerID,
				NotificationType: "order_accepted",
				Title:            "Order Accepted!",
				Message:          fmt.Sprintf("Your order #%s has been accepted by the vendor and is preparing for fulfillment.", shortID),
				Category:         "customer",
				ActionType:       "order_tracking",
				Metadata:         OrderNotificationMetadata(orderID, order.MasterOrderID, "customer"),
				CreatedAt:        time.Now().UTC(),
			}); nerr != nil {
				log.Printf("order: failed to create order_accepted notification for order %s (user %s): %v", orderID, order.CustomerID, nerr)
			}
		}
	} else if req.ToStatus == "rejected" {
		reasonText := strings.TrimSpace(req.Reason)
		if reasonText == "" {
			reasonText = "Vendor cannot fulfill this order at this time"
		}
		if s.store != nil && s.store.Vendor() != nil {
			if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
				ID:               uuid.New(),
				UserID:           order.CustomerID,
				NotificationType: "order_rejected",
				Title:            "Order Declined",
				Message:          fmt.Sprintf("Your order #%s was declined by the vendor: %s", shortID, reasonText),
				Category:         "customer",
				ActionType:       "order_details",
				Metadata:         OrderNotificationMetadata(orderID, order.MasterOrderID, "customer"),
				CreatedAt:        time.Now().UTC(),
			}); nerr != nil {
				log.Printf("order: failed to create order_rejected notification for order %s (user %s): %v", orderID, order.CustomerID, nerr)
			}
		}
	}

	s.syncOrderStackOnTransition(ctx, order, req.ToStatus, actorID, req.Reason)
	return nil
}

func (s *orderService) syncOrderStackOnTransition(ctx context.Context, order *models.AdminOrder, toStatus string, actorID uuid.UUID, reason string) {
	if order == nil || order.MasterOrderID == nil || *order.MasterOrderID == uuid.Nil || s.store == nil || s.store.Orders() == nil {
		return
	}
	subs, err := s.store.Orders().ListSubOrdersByMasterOrderID(ctx, *order.MasterOrderID)
	if err != nil || len(subs) <= 1 {
		return
	}

	role := strings.ToLower(strings.TrimSpace(order.StackRole))
	if role == "" && len(order.OrderDetails) > 0 {
		var details map[string]interface{}
		if json.Unmarshal(order.OrderDetails, &details) == nil {
			role = strings.ToLower(strings.TrimSpace(fmt.Sprintf("%v", details["stack_role"])))
		}
	}
	if role == "" {
		role = "primary"
	}

	normStatus := strings.ToLower(strings.TrimSpace(toStatus))
	shortID := order.ID.String()
	if len(shortID) > 8 {
		shortID = shortID[:8]
	}

	// 0. Sequential Acceptance: when Primary Vendor (Vendor 1) accepts ("confirmed"),
	// release linked partner orders from "awaiting_primary_acceptance" -> "pending" and notify Partner Vendors.
	if role == "primary" && normStatus == "confirmed" {
		for _, sub := range subs {
			if sub == nil || sub.ID == order.ID {
				continue
			}
			if !strings.EqualFold(strings.TrimSpace(sub.Status), "awaiting_primary_acceptance") {
				continue
			}
			releaseReason := fmt.Sprintf("Primary order #%s accepted by Vendor 1; dispatching to partner vendor.", shortID)
			if terr := s.store.Orders().TransitionOrderStatus(ctx, sub.ID, sub.Status, "pending", "system", &actorID, releaseReason); terr == nil {
				if s.store.Vendor() != nil && sub.VendorID != uuid.Nil {
					_ = s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
						ID:               uuid.New(),
						UserID:           sub.VendorID,
						NotificationType: "order_received",
						Title:            "New Partner Order Stack Ready",
						Message:          fmt.Sprintf("Primary vendor confirmed order #%s. Please accept your linked partner dispatch.", shortID),
						Category:         "vendor",
						ActionType:       "vendor_orders",
						Metadata:         OrderNotificationMetadata(sub.ID, sub.MasterOrderID, "vendor"),
						CreatedAt:        time.Now().UTC(),
					})
				}
			}
		}
		return
	}

	// 1. Stack Safety Rule: if Primary Vendor (Vendor 1) rejects/cancels, auto-cancel linked pending/confirmed partner sub-orders
	if role == "primary" && (normStatus == "cancelled" || normStatus == "rejected") {
		for _, sub := range subs {
			if sub == nil || sub.ID == order.ID {
				continue
			}
			subRole := strings.ToLower(strings.TrimSpace(sub.StackRole))
			if subRole == "" && len(sub.OrderDetails) > 0 {
				var d map[string]interface{}
				if json.Unmarshal(sub.OrderDetails, &d) == nil {
					subRole = strings.ToLower(strings.TrimSpace(fmt.Sprintf("%v", d["stack_role"])))
				}
			}
			if subRole != "addon_partner" {
				continue
			}
			st := strings.ToLower(strings.TrimSpace(sub.Status))
			if st == "cancelled" || st == "rejected" || st == "completed" {
				continue
			}
			cancelReason := fmt.Sprintf("Primary order #%s was %s; linked partner dispatch auto-cancelled.", shortID, normStatus)
			if terr := s.store.Orders().TransitionOrderStatus(ctx, sub.ID, sub.Status, "cancelled", "system", &actorID, cancelReason); terr == nil {
				if s.store.Vendor() != nil && sub.VendorID != uuid.Nil {
					_ = s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
						ID:               uuid.New(),
						UserID:           sub.VendorID,
						NotificationType: "order_stack_cancelled",
						Title:            "Linked Order Cancelled",
						Message:          cancelReason,
						Category:         "vendor",
						ActionType:       "vendor_orders",
						Metadata:         OrderNotificationMetadata(sub.ID, sub.MasterOrderID, "vendor"),
						CreatedAt:        time.Now().UTC(),
					})
				}
			}
		}
		return
	}

	// 2. Synced Transit/Delivery Notification: when Partner Vendor (Vendor 2) updates status, notify Primary Vendor (Vendor 1)
	if role == "addon_partner" && (normStatus == "confirmed" || normStatus == "out_for_delivery" || normStatus == "shipped" || normStatus == "completed") {
		statusLabel := map[string]string{
			"confirmed":        "accepted the pickup",
			"out_for_delivery": "is in transit to the customer drop location",
			"shipped":          "is in transit to the customer drop location",
			"completed":        "delivered the order to the customer",
		}[normStatus]
		for _, sub := range subs {
			if sub == nil || sub.ID == order.ID || sub.VendorID == uuid.Nil {
				continue
			}
			subRole := strings.ToLower(strings.TrimSpace(sub.StackRole))
			if subRole != "" && subRole != "primary" {
				continue
			}
			if s.store.Vendor() != nil {
				_ = s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
					ID:               uuid.New(),
					UserID:           sub.VendorID,
					NotificationType: "order_stack_update",
					Title:            "Partner Delivery Update",
					Message:          fmt.Sprintf("Partner vendor for linked order #%s %s.", shortID, statusLabel),
					Category:         "vendor",
					ActionType:       "vendor_orders",
					Metadata:         OrderNotificationMetadata(sub.ID, sub.MasterOrderID, "vendor"),
					CreatedAt:        time.Now().UTC(),
				})
			}
		}
	}
}

type ReplaceOrderVendorResponse struct {
	Order           *models.AdminOrder `json:"order"`
	PreviousTotal   float64            `json:"previous_total"`
	NewTotal        float64            `json:"new_total"`
	PriceDifference float64            `json:"price_difference"`
	SettlementNote  string             `json:"settlement_note"`
}

func (s *orderService) ReplaceOrderVendor(ctx context.Context, customerID, orderID, newListingID uuid.UUID) (*ReplaceOrderVendorResponse, error) {
	if newListingID == uuid.Nil {
		return nil, errors.New("new_listing_id is required")
	}
	order, _, err := s.store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		return nil, fmt.Errorf("order not found: %w", err)
	}
	if order.CustomerID != customerID {
		return nil, errors.New("unauthorized: you do not own this order")
	}
	st := strings.ToLower(strings.TrimSpace(order.Status))
	if st != "rejected" && st != "cancelled" && st != "expired" && st != "pending" {
		return nil, fmt.Errorf("cannot replace vendor when order status is %q", order.Status)
	}

	newListing, err := s.getListing(ctx, newListingID)
	if err != nil || newListing == nil {
		return nil, errors.New("replacement listing not found")
	}
	if !newListing.IsActive || !strings.EqualFold(newListing.ApprovalStatus, "approved") {
		return nil, errors.New("replacement listing is not currently active and approved")
	}
	if newListing.VendorID == order.VendorID {
		return nil, errors.New("please choose a different vendor to replace this order")
	}

	oldTotal := order.TotalAmount
	newUnitPrice := newListing.FinalPrice
	if newUnitPrice <= 0 {
		newUnitPrice = newListing.UnitPrice
	}
	if newUnitPrice <= 0 {
		newUnitPrice = newListing.RegularPrice
	}
	newTotal := newUnitPrice
	// Preserve quantity multiplier if stored in load_summary or order_details
	if len(order.LoadSummary) > 0 {
		var ls map[string]interface{}
		if json.Unmarshal(order.LoadSummary, &ls) == nil {
			if q, ok := ls["quantity"].(float64); ok && q > 0 && strings.ToLower(strings.TrimSpace(order.StackRole)) != "addon_partner" {
				newTotal = newUnitPrice * q
			}
		}
	}
	if newTotal <= 0 {
		newTotal = oldTotal
	}
	priceDiff := newTotal - oldTotal

	var detailsMap map[string]interface{}
	if len(order.OrderDetails) > 0 {
		_ = json.Unmarshal(order.OrderDetails, &detailsMap)
	}
	if detailsMap == nil {
		detailsMap = map[string]interface{}{}
	}
	detailsMap["replaced_from_vendor_id"] = order.VendorID.String()
	detailsMap["price_difference"] = priceDiff
	detailsMap["replaced_at"] = time.Now().UTC().Format(time.RFC3339)
	newDetailsJSON, _ := json.Marshal(detailsMap)

	nextStatus := "pending"
	if err := s.store.Orders().ReplaceOrderVendor(ctx, orderID, newListing.VendorID, newListing.ID, newTotal, nextStatus, newDetailsJSON); err != nil {
		return nil, err
	}

	_ = s.store.Orders().TransitionOrderStatus(ctx, orderID, order.Status, nextStatus, "customer", &customerID, "Customer replaced vendor on unaccepted order")

	if s.store.Vendor() != nil && newListing.VendorID != uuid.Nil {
		shortID := orderID.String()
		if len(shortID) > 8 {
			shortID = shortID[:8]
		}
		_ = s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
			ID:               uuid.New(),
			UserID:           newListing.VendorID,
			NotificationType: "order_received",
			Title:            "New Order Assigned",
			Message:          fmt.Sprintf("Customer assigned order #%s (%s) to you. Please review and accept.", shortID, newListing.Title),
			Category:         "vendor",
			ActionType:       "vendor_orders",
			Metadata:         OrderNotificationMetadata(orderID, order.MasterOrderID, "vendor"),
			CreatedAt:        time.Now().UTC(),
		})
	}

	updatedOrder, _, _ := s.store.Orders().GetOrder(ctx, orderID)
	if updatedOrder == nil {
		order.VendorID = newListing.VendorID
		order.ListingID = &newListing.ID
		order.ListingTitle = newListing.Title
		order.TotalAmount = newTotal
		order.Status = nextStatus
		updatedOrder = order
	}

	note := "Vendor replaced with no extra charge."
	if priceDiff > 0.01 {
		note = fmt.Sprintf("Additional ₹%.2f payable for the new vendor.", priceDiff)
	} else if priceDiff < -0.01 {
		note = fmt.Sprintf("₹%.2f difference will be refunded to your original payment method.", -priceDiff)
	}

	return &ReplaceOrderVendorResponse{
		Order:           updatedOrder,
		PreviousTotal:   oldTotal,
		NewTotal:        newTotal,
		PriceDifference: priceDiff,
		SettlementNote:  note,
	}, nil
}

func (s *orderService) UpdateOrderDeliveryAddress(ctx context.Context, customerID, orderID uuid.UUID, newAddress json.RawMessage) (*models.AdminOrder, error) {
	order, _, err := s.store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		return nil, fmt.Errorf("order not found: %w", err)
	}
	if order.CustomerID != customerID {
		return nil, errors.New("unauthorized: you do not own this order")
	}
	if order.Status != "pending" {
		return nil, errors.New("delivery address can only be changed while the order is pending")
	}

	var currentDetails map[string]interface{}
	if len(order.OrderDetails) > 0 {
		_ = json.Unmarshal(order.OrderDetails, &currentDetails)
	}
	if currentDetails == nil {
		currentDetails = make(map[string]interface{})
	}

	var addrObj interface{}
	_ = json.Unmarshal(newAddress, &addrObj)
	currentDetails["delivery_address"] = addrObj

	updatedDetailsBytes, _ := json.Marshal(currentDetails)
	order.OrderDetails = updatedDetailsBytes

	if err := s.store.Orders().UpdateOrderDeliveryAddress(ctx, orderID, updatedDetailsBytes, newAddress); err != nil {
		return nil, err
	}

	// Append-only transition trail
	if herr := s.store.Orders().TransitionOrderStatus(ctx, orderID, "pending", "pending", "customer", &customerID, "Customer modified delivery address"); herr != nil {
		log.Printf("order: failed to append delivery address history for order %s: %v", orderID, herr)
	}

	// Notice: order.ConfigurationSnapshot is explicitly UNTOUCHED, maintaining 100% frozen historical integrity!
	return order, nil
}

func (s *orderService) syncStagesOnOrderTransition(ctx context.Context, orderID uuid.UUID, toStatus string, actorID uuid.UUID) error {
	return syncStagesOnOrderTransitionWithStore(ctx, s.store, orderID, toStatus, actorID)
}

func syncStagesOnOrderTransitionWithStore(ctx context.Context, store database.Store, orderID uuid.UUID, toStatus string, actorID uuid.UUID) error {
	if store == nil || store.Packages() == nil {
		return nil
	}
	stages, err := store.Packages().ListOrderStageInstances(ctx, orderID)
	if err != nil {
		return fmt.Errorf("failed to list stage instances: %w", err)
	}
	if len(stages) == 0 {
		return nil
	}

	var errs []error
	updateStage := func(stageID uuid.UUID, status string, completedBy *uuid.UUID) {
		if uerr := store.Packages().UpdateOrderStageStatus(ctx, stageID, status, completedBy, nil); uerr != nil {
			errs = append(errs, fmt.Errorf("stage %s -> %s: %w", stageID, status, uerr))
		}
	}

	toStatus = strings.ToLower(strings.TrimSpace(toStatus))
	switch toStatus {
	case "confirmed":
		for i, st := range stages {
			if strings.EqualFold(st.StageKey, "CONFIRMED") {
				updateStage(st.ID, models.StageStatusCompleted, &actorID)
				if i+1 < len(stages) && stages[i+1].Status == models.StageStatusPending {
					updateStage(stages[i+1].ID, models.StageStatusActive, nil)
				}
				break
			}
		}

	case "processing", "in_service":
		for _, st := range stages {
			if strings.EqualFold(st.StageKey, "CONFIRMED") && st.Status != models.StageStatusCompleted {
				updateStage(st.ID, models.StageStatusCompleted, &actorID)
			}
			if strings.EqualFold(st.StageKey, "PACKED") || strings.EqualFold(st.StageKey, "LOADING") {
				if st.Status == models.StageStatusPending {
					updateStage(st.ID, models.StageStatusActive, nil)
				}
			}
		}

	case "ready_for_delivery":
		for _, st := range stages {
			if strings.EqualFold(st.StageKey, "CONFIRMED") || strings.EqualFold(st.StageKey, "PACKED") || strings.EqualFold(st.StageKey, "LOADING") {
				if st.Status != models.StageStatusCompleted {
					updateStage(st.ID, models.StageStatusCompleted, &actorID)
				}
			}
			if strings.EqualFold(st.StageKey, "DRIVER_ASSIGNED") || strings.EqualFold(st.StageKey, "READY_FOR_PICKUP") {
				updateStage(st.ID, models.StageStatusActive, nil)
			}
		}

	case "out_for_delivery", "shipped":
		for _, st := range stages {
			if strings.EqualFold(st.StageKey, "CONFIRMED") || strings.EqualFold(st.StageKey, "PACKED") || strings.EqualFold(st.StageKey, "LOADING") || strings.EqualFold(st.StageKey, "DRIVER_ASSIGNED") {
				if st.Status != models.StageStatusCompleted {
					updateStage(st.ID, models.StageStatusCompleted, &actorID)
				}
			}
			if strings.EqualFold(st.StageKey, "IN_TRANSIT") {
				updateStage(st.ID, models.StageStatusActive, nil)
			}
		}

	case "completed":
		for _, st := range stages {
			if st.Status != models.StageStatusCompleted && st.Status != models.StageStatusSkipped {
				updateStage(st.ID, models.StageStatusCompleted, &actorID)
			}
		}

	case "rejected", "cancelled":
		for _, st := range stages {
			if st.Status != models.StageStatusCompleted {
				updateStage(st.ID, "CANCELLED", &actorID)
			}
		}
	}
	return errors.Join(errs...)
}

func validateTransition(actorType, from, to string) error {
	from = strings.ToLower(strings.TrimSpace(from))
	to = strings.ToLower(strings.TrimSpace(to))

	switch actorType {
	case "customer":
		// Customers can only cancel pending or confirmed orders
		if (from == "pending" || from == "confirmed") && to == "cancelled" {
			return nil
		}
		return fmt.Errorf("customers cannot transition order from '%s' to '%s'", from, to)
	case "vendor":
		// Vendors can accept (confirm), reject, process, ready for delivery, dispatch/out for delivery, complete, or cancel
		if from == "pending" && (to == "confirmed" || to == "rejected" || to == "cancelled") {
			return nil
		}
		if from == "confirmed" && (to == "processing" || to == "in_service" || to == "ready_for_delivery" || to == "out_for_delivery" || to == "shipped" || to == "completed" || to == "cancelled") {
			return nil
		}
		if (from == "processing" || from == "in_service") && (to == "ready_for_delivery" || to == "out_for_delivery" || to == "shipped" || to == "completed" || to == "cancelled") {
			return nil
		}
		if from == "ready_for_delivery" && (to == "out_for_delivery" || to == "shipped" || to == "completed" || to == "cancelled") {
			return nil
		}
		if (from == "out_for_delivery" || from == "shipped") && to == "completed" {
			return nil
		}
		return fmt.Errorf("vendors cannot transition order from '%s' to '%s'", from, to)
	case "admin":
		return nil
	default:
		return fmt.Errorf("unknown actor type '%s'", actorType)
	}
}

func validateBookingAwareTransition(actorType, from, to string) error {
	from = strings.ToLower(strings.TrimSpace(from))
	to = strings.ToLower(strings.TrimSpace(to))
	if from == "requested" {
		from = "pending"
	}
	if from == "rescheduled" && actorType == "customer" && to == "cancelled" {
		return nil
	}
	if from == "rescheduled" && actorType == "vendor" && (to == "confirmed" || to == "in_service" || to == "completed" || to == "cancelled") {
		return nil
	}
	return validateTransition(actorType, from, to)
}

func (s *orderService) RescheduleBooking(ctx context.Context, actorID uuid.UUID, actorType string, bookingID uuid.UUID, req *RescheduleRequest) error {
	tz := req.Timezone
	if tz == "" {
		tz = "Asia/Kolkata"
	}
	loc, err := time.LoadLocation(tz)
	if err != nil {
		return fmt.Errorf("invalid timezone: %w", err)
	}

	startUTC := req.NewStart.UTC()
	endUTC := req.NewEnd.UTC()
	if !endUTC.After(startUTC) {
		return errors.New("rescheduled end time must be after start time")
	}
	if startUTC.Before(time.Now().UTC().Add(30 * time.Minute)) {
		return errors.New("rescheduled bookings require at least 30 minutes advance notice")
	}

	localStart := startUTC.In(loc)
	newDate := localStart.Format("2006-01-02")
	if req.NewDate != "" {
		newDate = req.NewDate
	}

	return s.store.Orders().RescheduleBooking(ctx, bookingID, newDate, startUTC, endUTC, tz, actorType, &actorID, req.Reason)
}

func (s *orderService) GetStatusHistory(ctx context.Context, userID uuid.UUID, orderID uuid.UUID) ([]*models.OrderStatusHistory, error) {
	order, _, err := s.store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		return nil, err
	}
	if order.CustomerID != userID && order.VendorID != userID {
		return nil, errors.New("unauthorized to view history")
	}
	return s.store.Orders().GetStatusHistory(ctx, orderID)
}

func (s *orderService) GetOrderComponents(ctx context.Context, userID, orderID uuid.UUID) ([]*models.OrderSelectedComponent, error) {
	order, _, err := s.store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		return nil, err
	}
	if order.CustomerID != userID && order.VendorID != userID {
		return nil, errors.New("unauthorized to view order components")
	}
	comps, err := s.store.Packages().ListOrderSelectedComponents(ctx, orderID)
	if err != nil || s.store.Packages() == nil {
		return comps, err
	}
	for _, c := range comps {
		if c == nil || c.ComponentID == uuid.Nil || strings.EqualFold(c.ComponentKey, "material") {
			continue
		}
		if sc, scErr := s.store.Packages().GetServiceComponent(ctx, c.ComponentID); scErr == nil && sc != nil {
			c.DisplayName = sc.DisplayName
		}
		if fields, fErr := s.store.Packages().ListRequirementFields(ctx, c.ComponentID); fErr == nil {
			c.RequirementFields = fields
		}
	}
	return comps, nil
}

// isVendorFulfillmentField returns true if an Admin requirement field applies to the Vendor
// when the Vendor fulfills a VENDOR_PROVIDED component (either explicitly marked RESPONSIBLE_PARTY
// or configured as a coordination field under WHEN_CUSTOMER_ARRANGES, excluding customer-only waivers).
func isVendorFulfillmentField(f *models.ComponentRequirementField) bool {
	if f == nil {
		return false
	}
	if f.AppliesTo == models.AppliesToResponsibleParty {
		return true
	}
	if f.AppliesTo == models.AppliesToWhenCustomerArranges {
		if strings.EqualFold(f.FieldType, "boolean") {
			return false
		}
		lk := strings.ToLower(f.FieldKey)
		if strings.Contains(lk, "agreement") || strings.Contains(lk, "liability") {
			return false
		}
		return true
	}
	return false
}

func (s *orderService) UpdateOrderComponentFulfillment(ctx context.Context, vendorID, orderID, componentID uuid.UUID, req *models.UpdateOrderComponentFulfillmentRequest) (*models.OrderSelectedComponent, error) {
	if req == nil || req.Details == nil {
		return nil, errors.New("fulfillment details are required")
	}
	order, _, err := s.store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		return nil, fmt.Errorf("order not found: %w", err)
	}
	if order.VendorID != vendorID {
		return nil, errors.New("forbidden: only the assigned vendor can submit fulfillment details")
	}

	comps, err := s.store.Packages().ListOrderSelectedComponents(ctx, orderID)
	if err != nil {
		return nil, fmt.Errorf("failed to inspect order components: %w", err)
	}
	var target *models.OrderSelectedComponent
	for _, c := range comps {
		if c.ComponentID == componentID {
			target = c
			break
		}
	}
	if target == nil {
		return nil, database.ErrNotFound
	}
	if strings.EqualFold(target.ProvisionMode, models.ProvisionModeCustomerArranged) {
		return nil, errors.New("this component is customer-arranged; vendor fulfillment details do not apply")
	}

	fields, _ := s.store.Packages().ListRequirementFields(ctx, componentID)
	for _, f := range fields {
		if !f.IsRequired || !isVendorFulfillmentField(f) {
			continue
		}
		raw, ok := req.Details[f.FieldKey]
		if !ok || strings.TrimSpace(fmt.Sprintf("%v", raw)) == "" || raw == nil {
			return nil, fmt.Errorf("required fulfillment field '%s' is missing", f.FieldLabel)
		}
	}

	detailsJSON, err := json.Marshal(req.Details)
	if err != nil {
		return nil, fmt.Errorf("invalid fulfillment details payload: %w", err)
	}
	updated, err := s.store.Packages().UpdateOrderComponentFulfillment(ctx, orderID, componentID, detailsJSON, vendorID)
	if err != nil {
		return nil, fmt.Errorf("failed to save component fulfillment details: %w", err)
	}

	displayName := target.ComponentKey
	if sc, scErr := s.store.Packages().GetServiceComponent(ctx, componentID); scErr == nil && sc != nil && sc.DisplayName != "" {
		displayName = sc.DisplayName
	}
	updated.DisplayName = displayName
	updated.RequirementFields = fields

	// Build concise customer notification summary using Admin field labels when available
	labelByKey := make(map[string]string, len(fields))
	for _, f := range fields {
		labelByKey[f.FieldKey] = f.FieldLabel
	}
	var summaryParts []string
	for k, v := range req.Details {
		valStr := strings.TrimSpace(fmt.Sprintf("%v", v))
		if valStr == "" {
			continue
		}
		lbl := labelByKey[k]
		if lbl == "" {
			lbl = strings.ReplaceAll(k, "_", " ")
		}
		summaryParts = append(summaryParts, fmt.Sprintf("%s: %s", lbl, valStr))
	}
	msg := fmt.Sprintf("Vendor shared %s details for order #%s.", displayName, orderID.String()[:8])
	if len(summaryParts) > 0 {
		msg = fmt.Sprintf("%s assigned (%s)", displayName, strings.Join(summaryParts, " • "))
	}
	s.notifyCustomerOrderEvent(ctx, order, "component_fulfillment_updated", fmt.Sprintf("%s Assigned", displayName), msg)
	return updated, nil
}

func (s *orderService) getListing(ctx context.Context, listingID uuid.UUID) (*models.ProductListing, error) {
	if l, err := s.store.Vendor().GetListing(ctx, listingID); err == nil && l != nil {
		return l, nil
	}
	listings, _, err := s.store.Admin().ListListings(ctx, "", 500, 0)
	if err != nil {
		return nil, err
	}
	for _, l := range listings {
		if l.ID == listingID {
			return l, nil
		}
	}
	return nil, database.ErrNotFound
}

// Handler handles customer order and booking HTTP requests.
type Handler struct {
	service Service
	store   database.Store
}

func NewHandler(service Service, store ...database.Store) *Handler {
	var s database.Store
	if len(store) > 0 {
		s = store[0]
	}
	return &Handler{service: service, store: s}
}

func (h *Handler) RegisterRoutes(mux *http.ServeMux, authMiddleware func(http.Handler) http.Handler) {
	var vendorGate func(http.Handler) http.Handler
	if h.store != nil {
		vendorGate = middleware.RequireGlobalVendorApproved(h.store)
	} else {
		vendorGate = func(next http.Handler) http.Handler { return next }
	}

	mux.Handle("POST /api/v1/orders/product", authMiddleware(http.HandlerFunc(h.HandlePlaceProductOrder)))
	mux.Handle("POST /api/v1/orders/booking", authMiddleware(http.HandlerFunc(h.HandleBookServiceAppointment)))
	mux.Handle("GET /api/v1/orders/buying", authMiddleware(http.HandlerFunc(h.HandleGetCustomerOrders)))
	mux.Handle("GET /api/v1/orders/providing", authMiddleware(vendorGate(http.HandlerFunc(h.HandleGetVendorOrders))))
	mux.Handle("GET /api/v1/orders/{id}", authMiddleware(http.HandlerFunc(h.HandleGetOrder)))
	mux.Handle("PATCH /api/v1/orders/{id}/address", authMiddleware(http.HandlerFunc(h.HandleUpdateOrderDeliveryAddress)))
	mux.Handle("POST /api/v1/orders/{id}/replace-vendor", authMiddleware(http.HandlerFunc(h.HandleReplaceOrderVendor)))
	mux.Handle("POST /api/v1/orders/{id}/status", authMiddleware(http.HandlerFunc(h.HandleTransitionStatus)))
	mux.Handle("POST /api/v1/bookings/{id}/reschedule", authMiddleware(http.HandlerFunc(h.HandleRescheduleBooking)))
	mux.Handle("GET /api/v1/orders/{id}/history", authMiddleware(http.HandlerFunc(h.HandleGetStatusHistory)))

	// Cart & Checkout Endpoints (Phase 4)
	// Read-only quote preview & listing components are public so guest shoppers
	// can preview optional component toggles before signing in to checkout.
	mux.Handle("POST /api/v1/cart/quote", http.HandlerFunc(h.HandleCalculateQuote))
	mux.Handle("POST /api/v1/cart/revalidate", authMiddleware(http.HandlerFunc(h.HandleRevalidateCart)))
	mux.Handle("POST /api/v1/orders/checkout", authMiddleware(http.HandlerFunc(h.HandleProcessCheckout)))
	mux.Handle("GET /api/v1/orders/{id}/components", authMiddleware(http.HandlerFunc(h.HandleGetOrderComponents)))
	mux.Handle("POST /api/v1/orders/{id}/components/{componentId}/fulfillment", authMiddleware(http.HandlerFunc(h.HandleUpdateOrderComponentFulfillment)))
	mux.Handle("GET /api/v1/master-orders/{id}", authMiddleware(http.HandlerFunc(h.HandleGetMasterOrder)))
	mux.Handle("GET /api/v1/listings/{id}/components", http.HandlerFunc(h.HandleGetListingComponentsWithRequirements))

	// Dynamic Stages & Fulfillment Trips (Phase 5)
	mux.Handle("GET /api/v1/orders/{id}/stages", authMiddleware(http.HandlerFunc(h.HandleGetOrderStages)))
	mux.Handle("POST /api/v1/orders/{id}/stages/{stageKey}/complete", authMiddleware(http.HandlerFunc(h.HandleCompleteOrderStage)))
	mux.Handle("POST /api/v1/orders/{id}/trips", authMiddleware(http.HandlerFunc(h.HandleCreateFulfillmentTrip)))
	mux.Handle("GET /api/v1/orders/{id}/trips", authMiddleware(http.HandlerFunc(h.HandleListFulfillmentTrips)))
	mux.Handle("POST /api/v1/trips/{tripId}/dispatch", authMiddleware(http.HandlerFunc(h.HandleDispatchTrip)))
	mux.Handle("POST /api/v1/trips/{tripId}/verify-delivery", authMiddleware(http.HandlerFunc(h.HandleVerifyTripDelivery)))

	// Additional Support & Incident Requests (Phase 6)
	mux.Handle("POST /api/v1/orders/{id}/additional-requests", authMiddleware(http.HandlerFunc(h.HandleCreateAdditionalRequest)))
	mux.Handle("GET /api/v1/orders/{id}/additional-requests", authMiddleware(http.HandlerFunc(h.HandleListAdditionalRequests)))
	mux.Handle("POST /api/v1/additional-requests/{reqId}/resolve", authMiddleware(http.HandlerFunc(h.HandleResolveAdditionalRequest)))
	mux.Handle("POST /api/v1/additional-requests/{reqId}/customer-decision", authMiddleware(http.HandlerFunc(h.HandleCustomerIncidentDecision)))
}

func (h *Handler) HandlePlaceProductOrder(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req ProductOrderRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid order payload", "INVALID_REQUEST")
		return
	}
	order, err := h.service.PlaceProductOrder(r.Context(), uid, &req)
	if err != nil {
		writeOrderInventoryError(w, err, "ORDER_CREATION_FAILED")
		return
	}
	response.Created(w, order)
}

func (h *Handler) HandleBookServiceAppointment(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req BookingRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid booking payload", "INVALID_REQUEST")
		return
	}
	order, booking, err := h.service.BookServiceAppointment(r.Context(), uid, &req)
	if err != nil {
		if errors.Is(err, database.ErrSlotUnavailable) || (err != nil && err.Error() == "SLOT_UNAVAILABLE: this time slot has just been booked by another customer. Please select another slot") {
			response.Error(w, http.StatusConflict, "SLOT_UNAVAILABLE", err.Error())
			return
		}
		response.BadRequest(w, err.Error(), "BOOKING_FAILED")
		return
	}
	response.Created(w, map[string]interface{}{
		"order":   order,
		"booking": booking,
	})
}

func (h *Handler) HandleGetCustomerOrders(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	orders, err := h.service.ListCustomerOrders(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, orders)
}

func (h *Handler) HandleGetVendorOrders(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	if h.store != nil && h.store.Vendor() != nil {
		reg, err := h.store.Vendor().GetGlobalVendorRegistration(r.Context(), uid)
		if err != nil || reg == nil || reg.Status != "approved" {
			response.Error(w, http.StatusForbidden, "GLOBAL_VENDOR_NOT_APPROVED", "You must obtain Admin approval for your Global Vendor Registration before accessing vendor orders.")
			return
		}
	}
	orders, err := h.service.ListVendorOrders(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, orders)
}

func (h *Handler) HandleGetOrder(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	oidStr := r.PathValue("id")
	oid, err := uuid.Parse(oidStr)
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ID")
		return
	}
	order, booking, err := h.service.GetOrder(r.Context(), uid, oid)
	if err != nil {
		response.NotFound(w, err.Error())
		return
	}
	comps, _ := h.service.GetOrderComponents(r.Context(), uid, oid)
	stages, _ := h.service.GetOrderStages(r.Context(), uid, oid)
	history, _ := h.service.GetStatusHistory(r.Context(), uid, oid)
	linkedStackOrders, _ := h.service.ListLinkedStackOrders(r.Context(), order)

	response.OK(w, map[string]interface{}{
		"order":               order,
		"booking":             booking,
		"components":          comps,
		"stages":              stages,
		"history":             history,
		"linked_stack_orders": linkedStackOrders,
	})
}

func (h *Handler) HandleUpdateOrderDeliveryAddress(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	oid, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ORDER_ID")
		return
	}

	var req struct {
		DeliveryAddress json.RawMessage `json:"delivery_address"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || len(req.DeliveryAddress) == 0 {
		response.BadRequest(w, "delivery_address is required", "INVALID_ADDRESS")
		return
	}

	order, err := h.service.UpdateOrderDeliveryAddress(r.Context(), uid, oid, req.DeliveryAddress)
	if err != nil {
		if strings.Contains(err.Error(), "unauthorized") {
			response.Forbidden(w, err.Error())
			return
		}
		response.BadRequest(w, err.Error(), "UPDATE_ADDRESS_FAILED")
		return
	}
	response.OK(w, order)
}

func (h *Handler) HandleReplaceOrderVendor(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	oid, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ORDER_ID")
		return
	}
	var req struct {
		NewListingID uuid.UUID `json:"new_listing_id"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.NewListingID == uuid.Nil {
		response.BadRequest(w, "new_listing_id is required", "INVALID_PAYLOAD")
		return
	}
	res, err := h.service.ReplaceOrderVendor(r.Context(), uid, oid, req.NewListingID)
	if err != nil {
		if strings.Contains(err.Error(), "unauthorized") {
			response.Forbidden(w, err.Error())
			return
		}
		response.BadRequest(w, err.Error(), "REPLACE_VENDOR_FAILED")
		return
	}
	response.OK(w, res)
}

func (h *Handler) HandleGetOrderComponents(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	oid, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ID")
		return
	}
	comps, err := h.service.GetOrderComponents(r.Context(), uid, oid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items":      comps,
		"components": comps,
	})
}

func (h *Handler) HandleUpdateOrderComponentFulfillment(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, err := uuid.Parse(claims.UserID)
	if err != nil {
		response.Unauthorized(w, "Invalid user ID")
		return
	}
	oid, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ID")
		return
	}
	cid, err := uuid.Parse(r.PathValue("componentId"))
	if err != nil {
		response.BadRequest(w, "Invalid component ID", "INVALID_COMPONENT_ID")
		return
	}
	var req models.UpdateOrderComponentFulfillmentRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_PAYLOAD")
		return
	}
	updated, err := h.service.UpdateOrderComponentFulfillment(r.Context(), uid, oid, cid, &req)
	if err != nil {
		if strings.Contains(err.Error(), "forbidden") {
			response.Forbidden(w, err.Error())
			return
		}
		if errors.Is(err, database.ErrNotFound) {
			response.NotFound(w, "Order component not found")
			return
		}
		response.BadRequest(w, err.Error(), "FULFILLMENT_UPDATE_FAILED")
		return
	}
	response.OK(w, updated)
}

func (h *Handler) HandleTransitionStatus(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	oidStr := r.PathValue("id")
	oid, err := uuid.Parse(oidStr)
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ID")
		return
	}
	var req TransitionStatusRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid transition payload", "INVALID_REQUEST")
		return
	}

	actorType := ""
	if claims.Role == models.RoleAdmin || claims.Role == "super_admin" {
		actorType = "admin"
	}

	if err := h.service.TransitionStatus(r.Context(), uid, actorType, oid, &req); err != nil {
		response.BadRequest(w, err.Error(), "TRANSITION_FAILED")
		return
	}
	response.OK(w, map[string]string{"status": "updated"})
}

func (h *Handler) HandleRescheduleBooking(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	bidStr := r.PathValue("id")
	bid, err := uuid.Parse(bidStr)
	if err != nil {
		response.BadRequest(w, "Invalid booking ID", "INVALID_ID")
		return
	}
	var req RescheduleRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid reschedule payload", "INVALID_REQUEST")
		return
	}

	actorType := "customer"
	if claims.Role == models.RoleProvider {
		actorType = "vendor"
	}

	if err := h.service.RescheduleBooking(r.Context(), uid, actorType, bid, &req); err != nil {
		response.BadRequest(w, err.Error(), "RESCHEDULE_FAILED")
		return
	}
	response.OK(w, map[string]string{"status": "rescheduled"})
}

func (h *Handler) HandleGetStatusHistory(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	oidStr := r.PathValue("id")
	oid, err := uuid.Parse(oidStr)
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ID")
		return
	}
	hist, err := h.service.GetStatusHistory(r.Context(), uid, oid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, hist)
}

// -----------------------------------------------------------------------------
// Cart & Checkout Handlers (Phase 4)
// -----------------------------------------------------------------------------

func (h *Handler) HandleCalculateQuote(w http.ResponseWriter, r *http.Request) {
	var req CartItemQuoteRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_REQUEST")
		return
	}
	quote, err := h.service.CalculateQuote(r.Context(), &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "QUOTE_FAILED")
		return
	}
	response.OK(w, quote)
}

func (h *Handler) HandleRevalidateCart(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Items []*CartItemQuoteRequest `json:"items"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_REQUEST")
		return
	}
	resp, err := h.service.RevalidateCart(r.Context(), req.Items)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, resp)
}

func (h *Handler) HandleProcessCheckout(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req CheckoutRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_REQUEST")
		return
	}
	resp, err := h.service.ProcessCheckout(r.Context(), uid, &req)
	if err != nil {
		writeOrderInventoryError(w, err, "CHECKOUT_FAILED")
		return
	}
	response.Created(w, resp)
}

func writeOrderInventoryError(w http.ResponseWriter, err error, fallbackCode string) {
	var stockErr *database.InsufficientStockError
	switch {
	case errors.As(err, &stockErr):
		response.Error(w, http.StatusConflict, "INSUFFICIENT_STOCK", stockErr.Error(), map[string]interface{}{
			"listing_id":    stockErr.Detail.ListingID,
			"listing_title": stockErr.Detail.ListingTitle,
			"requested_qty": stockErr.Detail.RequestedQty,
			"available_qty": stockErr.Detail.AvailableQty,
			"unit":          stockErr.Detail.Unit,
		})
	case errors.Is(err, database.ErrStockNotConfigured):
		response.Error(w, http.StatusConflict, "STOCK_NOT_CONFIGURED", err.Error())
	case errors.Is(err, database.ErrRentalWindowOverlap):
		response.Error(w, http.StatusConflict, "RENTAL_WINDOW_UNAVAILABLE", err.Error())
	default:
		response.BadRequest(w, err.Error(), fallbackCode)
	}
}

func (h *Handler) HandleGetMasterOrder(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid master order ID", "INVALID_ID")
		return
	}
	mo, err := h.service.GetMasterOrder(r.Context(), uid, id)
	if err != nil {
		response.NotFound(w, "Master order not found")
		return
	}
	response.OK(w, mo)
}

type ListingComponentDetail struct {
	*models.VendorListingComponent
	RequirementFields     []*models.ComponentRequirementField `json:"requirement_fields"`
	IsMandatory           bool                                `json:"is_mandatory"`
	IsDefaultSelected     bool                                `json:"is_default_selected"`
	AllowCustomerArranged bool                                `json:"allow_customer_arranged"`
	AllowExclusion        bool                                `json:"allow_exclusion"`
	AllowPartnerVendor    bool                                `json:"allow_partner_vendor"`
	LinkedServiceID       *uuid.UUID                          `json:"linked_service_id,omitempty"`
}

func (s *orderService) GetListingComponentsWithRequirements(ctx context.Context, listingID uuid.UUID) ([]*ListingComponentDetail, error) {
	comps, err := s.resolveEffectiveListingComponents(ctx, listingID, uuid.Nil)
	if err != nil {
		return nil, err
	}

	mappingByCompID := make(map[uuid.UUID]*models.ServiceComponentMapping)
	var orderedMappings []*models.ServiceComponentMapping
	if listing, lerr := s.getListing(ctx, listingID); lerr == nil && listing != nil && listing.CategoryID != uuid.Nil {
		if mappings, merr := database.ResolveActiveComponentsForCategory(ctx, s.store, listing.CategoryID); merr == nil {
			orderedMappings = mappings
			for _, m := range mappings {
				if m != nil {
					mappingByCompID[m.ComponentID] = m
				}
			}
		}
	}

	res := make([]*ListingComponentDetail, 0, len(comps))
	seenCompIDs := make(map[uuid.UUID]bool, len(comps))
	for _, c := range comps {
		seenCompIDs[c.ComponentID] = true
		fields, _ := s.store.Packages().ListRequirementFields(ctx, c.ComponentID)
		isMandatory := false
		isDefault := false
		allowCust := c.OfferingMode == models.OfferingModeCustomerArranged || c.ProvisionMode == models.ProvisionModeCustomerArranged
		allowExcl := c.OfferingMode != models.OfferingModeIncludedInBase
		allowPartner := true
		var linkedSvcID *uuid.UUID
		if c.Component != nil && c.Component.LinkedServiceID != nil {
			linkedSvcID = c.Component.LinkedServiceID
		}
		if m, ok := mappingByCompID[c.ComponentID]; ok && m != nil {
			isMandatory = m.IsMandatory
			isDefault = m.IsDefaultSelected
			allowCust = m.AllowCustomerArranged
			allowExcl = m.AllowExclusion && !m.IsMandatory
			allowPartner = m.AllowPartnerVendor
			if linkedSvcID == nil && m.Component != nil {
				linkedSvcID = m.Component.LinkedServiceID
			}
		}
		res = append(res, &ListingComponentDetail{
			VendorListingComponent: c,
			RequirementFields:      fields,
			IsMandatory:            isMandatory,
			IsDefaultSelected:      isDefault,
			AllowCustomerArranged:  allowCust,
			AllowExclusion:         allowExcl,
			AllowPartnerVendor:     allowPartner,
			LinkedServiceID:        linkedSvcID,
		})
	}

	// Include any Admin-linked Add-on Services that Vendor 1 left unconfigured as NOT_OFFERED
	// so customers can book a Partner Vendor or Self-Arrange.
	for _, m := range orderedMappings {
		if m == nil || seenCompIDs[m.ComponentID] {
			continue
		}
		fields, _ := s.store.Packages().ListRequirementFields(ctx, m.ComponentID)
		var linkedSvcID *uuid.UUID
		if m.Component != nil {
			linkedSvcID = m.Component.LinkedServiceID
		}
		res = append(res, &ListingComponentDetail{
			VendorListingComponent: &models.VendorListingComponent{
				ListingID:     listingID,
				ComponentID:   m.ComponentID,
				Component:     m.Component,
				IsEnabled:     false,
				OfferingMode:  models.OfferingModeNotOffered,
				ProvisionMode: models.ProvisionModeNotApplicable,
			},
			RequirementFields:     fields,
			IsMandatory:           m.IsMandatory,
			IsDefaultSelected:     m.IsDefaultSelected,
			AllowCustomerArranged: m.AllowCustomerArranged,
			AllowExclusion:        m.AllowExclusion && !m.IsMandatory,
			AllowPartnerVendor:    m.AllowPartnerVendor,
			LinkedServiceID:       linkedSvcID,
		})
	}
	return res, nil
}

func (h *Handler) HandleGetListingComponentsWithRequirements(w http.ResponseWriter, r *http.Request) {
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}
	comps, err := h.service.GetListingComponentsWithRequirements(r.Context(), listingID)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items":      comps,
		"components": comps,
	})
}

func (s *orderService) resolveVendorCategorySnapshot(ctx context.Context, listing *models.ProductListing) (*uuid.UUID, string, string) {
	if listing == nil || listing.VendorCategoryID == nil || *listing.VendorCategoryID == uuid.Nil {
		return nil, "", ""
	}
	vcID := *listing.VendorCategoryID
	byID := make(map[uuid.UUID]*models.VendorCategory)
	if cats, err := s.store.Vendor().ListVendorCategories(ctx, listing.VendorID, nil); err == nil {
		for _, c := range cats {
			if c != nil {
				byID[c.ID] = c
			}
		}
	}
	if _, ok := byID[vcID]; !ok {
		if single, err := s.store.Vendor().GetVendorCategoryByID(ctx, vcID); err == nil && single != nil {
			byID[vcID] = single
		}
	}
	leaf, ok := byID[vcID]
	if !ok {
		return &vcID, listing.VendorCategoryName, listing.VendorCategoryPath
	}
	var names []string
	visited := make(map[uuid.UUID]bool)
	curr := leaf
	for curr != nil && !visited[curr.ID] {
		visited[curr.ID] = true
		if curr.Name != "" {
			names = append(names, curr.Name)
		}
		if curr.ParentID == nil || *curr.ParentID == uuid.Nil {
			break
		}
		parent := byID[*curr.ParentID]
		if parent == nil {
			if p, err := s.store.Vendor().GetVendorCategoryByID(ctx, *curr.ParentID); err == nil && p != nil {
				parent = p
				byID[p.ID] = p
			}
		}
		curr = parent
	}
	for i, j := 0, len(names)-1; i < j; i, j = i+1, j-1 {
		names[i], names[j] = names[j], names[i]
	}
	return &vcID, leaf.Name, strings.Join(names, " › ")
}

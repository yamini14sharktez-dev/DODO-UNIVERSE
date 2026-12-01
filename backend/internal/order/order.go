package order

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/pkg/response"

	"github.com/google/uuid"
)

type Service interface {
	PlaceProductOrder(ctx context.Context, customerID uuid.UUID, req *ProductOrderRequest) (*models.AdminOrder, error)
	BookServiceAppointment(ctx context.Context, customerID uuid.UUID, req *BookingRequest) (*models.AdminOrder, *models.ServiceBooking, error)
	GetOrder(ctx context.Context, userID uuid.UUID, orderID uuid.UUID) (*models.AdminOrder, *models.ServiceBooking, error)
	ListCustomerOrders(ctx context.Context, customerID uuid.UUID) ([]*models.AdminOrder, error)
	ListVendorOrders(ctx context.Context, vendorID uuid.UUID) ([]*models.AdminOrder, error)
	TransitionStatus(ctx context.Context, actorID uuid.UUID, actorType string, orderID uuid.UUID, req *TransitionStatusRequest) error
	RescheduleBooking(ctx context.Context, actorID uuid.UUID, actorType string, bookingID uuid.UUID, req *RescheduleRequest) error
	GetStatusHistory(ctx context.Context, userID uuid.UUID, orderID uuid.UUID) ([]*models.OrderStatusHistory, error)
	GetOrderComponents(ctx context.Context, userID, orderID uuid.UUID) ([]*models.OrderSelectedComponent, error)
	UpdateOrderDeliveryAddress(ctx context.Context, customerID, orderID uuid.UUID, newAddress json.RawMessage) (*models.AdminOrder, error)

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
}

type BookingRequest struct {
	ListingID           uuid.UUID       `json:"listing_id"`
	ServiceDate         string          `json:"service_date"` // YYYY-MM-DD
	Timezone            string          `json:"timezone"`     // e.g. "Asia/Kolkata"
	StartAt             time.Time       `json:"start_at"`
	EndAt               time.Time       `json:"end_at"`
	ServiceAddress      json.RawMessage `json:"service_address"`
	SpecialInstructions string          `json:"special_instructions"`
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

	if req.Quantity < listing.MinOrderQuantity {
		return nil, fmt.Errorf("ordered quantity (%.2f) is below the minimum order quantity (%.2f)", req.Quantity, listing.MinOrderQuantity)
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

	orderID := uuid.New()
	detailsPayload, _ := json.Marshal(map[string]interface{}{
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
	})

	order := &models.AdminOrder{
		ID:               orderID,
		OrderType:        "product_order",
		CustomerID:       customerID,
		VendorID:         listing.VendorID,
		ListingID:        &listing.ID,
		ListingTitle:     listing.Title,
		Status:           "pending",
		TotalAmount:      totalAmount,
		CommissionAmount: commissionAmount,
		OrderDetails:     detailsPayload,
	}

	if err := s.store.Orders().CreateProductOrder(ctx, order); err != nil {
		return nil, err
	}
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

	// Amount calculation: Base unit price (or hourly if hourly pricing)
	totalAmount := listing.UnitPrice
	commissionAmount := totalAmount * 0.10 // 10% platform fee

	orderID := uuid.New()
	bookingID := uuid.New()

	detailsPayload, _ := json.Marshal(map[string]interface{}{
		"unit_price":           listing.UnitPrice,
		"pricing_unit":         listing.PricingUnit,
		"duration_minutes":     durationMinutes,
		"service_date":         req.ServiceDate,
		"timezone":             tz,
		"start_at":             startUTC.Format(time.RFC3339),
		"end_at":               endUTC.Format(time.RFC3339),
		"special_instructions": req.SpecialInstructions,
	})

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
	if err := validateTransition(effectiveActor, req.FromStatus, req.ToStatus); err != nil {
		return err
	}

	if req.ToStatus == "rejected" && strings.TrimSpace(req.Reason) == "" {
		return errors.New("rejection reason is required when rejecting an order")
	}

	if req.BookingID != nil && *req.BookingID != uuid.Nil && booking != nil {
		err = s.store.Orders().TransitionBookingStatus(ctx, *req.BookingID, req.FromStatus, req.ToStatus, effectiveActor, &actorID, req.Reason)
	} else {
		err = s.store.Orders().TransitionOrderStatus(ctx, orderID, req.FromStatus, req.ToStatus, effectiveActor, &actorID, req.Reason)
	}

	if err == nil {
		s.syncStagesOnOrderTransition(ctx, orderID, req.ToStatus, actorID)

		shortID := orderID.String()
		if len(shortID) > 8 {
			shortID = shortID[:8]
		}

		if req.ToStatus == "confirmed" {
			if s.store != nil && s.store.Vendor() != nil {
				_ = s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
					ID:               uuid.New(),
					UserID:           order.CustomerID,
					NotificationType: "order_accepted",
					Title:            "Order Accepted!",
					Message:          fmt.Sprintf("Your order #%s has been accepted by the vendor and is preparing for fulfillment.", shortID),
					Category:         "customer",
					ActionType:       "order_tracking",
					CreatedAt:        time.Now().UTC(),
				})
			}
		} else if req.ToStatus == "rejected" {
			reasonText := strings.TrimSpace(req.Reason)
			if reasonText == "" {
				reasonText = "Vendor cannot fulfill this order at this time"
			}

			// If out-of-stock or requested to deactivate listing, mark product listing inactive
			if req.DeactivateListing && order.ListingID != nil && s.store != nil && s.store.Admin() != nil {
				_ = s.store.Admin().UpdateListingActiveStatus(ctx, *order.ListingID, false)
			}

			if s.store != nil && s.store.Vendor() != nil {
				_ = s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
					ID:               uuid.New(),
					UserID:           order.CustomerID,
					NotificationType: "order_rejected",
					Title:            "Order Declined",
					Message:          fmt.Sprintf("Your order #%s was declined by the vendor: %s", shortID, reasonText),
					Category:         "customer",
					ActionType:       "order_details",
					CreatedAt:        time.Now().UTC(),
				})
			}
		}
	}
	return err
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
	_ = s.store.Orders().TransitionOrderStatus(ctx, orderID, "pending", "pending", "customer", &customerID, "Customer modified delivery address")

	// Notice: order.ConfigurationSnapshot is explicitly UNTOUCHED, maintaining 100% frozen historical integrity!
	return order, nil
}

func (s *orderService) syncStagesOnOrderTransition(ctx context.Context, orderID uuid.UUID, toStatus string, actorID uuid.UUID) {
	if s.store == nil || s.store.Packages() == nil {
		return
	}
	stages, err := s.store.Packages().ListOrderStageInstances(ctx, orderID)
	if err != nil || len(stages) == 0 {
		return
	}

	toStatus = strings.ToLower(strings.TrimSpace(toStatus))
	switch toStatus {
	case "confirmed":
		for i, st := range stages {
			if strings.EqualFold(st.StageKey, "CONFIRMED") {
				_ = s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, models.StageStatusCompleted, &actorID, nil)
				if i+1 < len(stages) && stages[i+1].Status == models.StageStatusPending {
					_ = s.store.Packages().UpdateOrderStageStatus(ctx, stages[i+1].ID, models.StageStatusActive, nil, nil)
				}
				break
			}
		}

	case "processing", "in_service":
		for _, st := range stages {
			if strings.EqualFold(st.StageKey, "CONFIRMED") && st.Status != models.StageStatusCompleted {
				_ = s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, models.StageStatusCompleted, &actorID, nil)
			}
			if strings.EqualFold(st.StageKey, "PACKED") || strings.EqualFold(st.StageKey, "LOADING") {
				if st.Status == models.StageStatusPending {
					_ = s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, models.StageStatusActive, nil, nil)
				}
			}
		}

	case "ready_for_delivery":
		for _, st := range stages {
			if strings.EqualFold(st.StageKey, "CONFIRMED") || strings.EqualFold(st.StageKey, "PACKED") || strings.EqualFold(st.StageKey, "LOADING") {
				if st.Status != models.StageStatusCompleted {
					_ = s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, models.StageStatusCompleted, &actorID, nil)
				}
			}
			if strings.EqualFold(st.StageKey, "DRIVER_ASSIGNED") || strings.EqualFold(st.StageKey, "READY_FOR_PICKUP") {
				_ = s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, models.StageStatusActive, nil, nil)
			}
		}

	case "out_for_delivery", "shipped":
		for _, st := range stages {
			if strings.EqualFold(st.StageKey, "CONFIRMED") || strings.EqualFold(st.StageKey, "PACKED") || strings.EqualFold(st.StageKey, "LOADING") || strings.EqualFold(st.StageKey, "DRIVER_ASSIGNED") {
				if st.Status != models.StageStatusCompleted {
					_ = s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, models.StageStatusCompleted, &actorID, nil)
				}
			}
			if strings.EqualFold(st.StageKey, "IN_TRANSIT") {
				_ = s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, models.StageStatusActive, nil, nil)
			}
		}

	case "completed":
		for _, st := range stages {
			if st.Status != models.StageStatusCompleted && st.Status != models.StageStatusSkipped {
				_ = s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, models.StageStatusCompleted, &actorID, nil)
			}
		}

	case "rejected", "cancelled":
		for _, st := range stages {
			if st.Status != models.StageStatusCompleted {
				_ = s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, "CANCELLED", &actorID, nil)
			}
		}
	}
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
	return s.store.Packages().ListOrderSelectedComponents(ctx, orderID)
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
	mux.Handle("POST /api/v1/orders/{id}/status", authMiddleware(http.HandlerFunc(h.HandleTransitionStatus)))
	mux.Handle("POST /api/v1/bookings/{id}/reschedule", authMiddleware(http.HandlerFunc(h.HandleRescheduleBooking)))
	mux.Handle("GET /api/v1/orders/{id}/history", authMiddleware(http.HandlerFunc(h.HandleGetStatusHistory)))

	// Cart & Checkout Endpoints (Phase 4)
	mux.Handle("POST /api/v1/cart/quote", authMiddleware(http.HandlerFunc(h.HandleCalculateQuote)))
	mux.Handle("POST /api/v1/cart/revalidate", authMiddleware(http.HandlerFunc(h.HandleRevalidateCart)))
	mux.Handle("POST /api/v1/orders/checkout", authMiddleware(http.HandlerFunc(h.HandleProcessCheckout)))
	mux.Handle("GET /api/v1/orders/{id}/components", authMiddleware(http.HandlerFunc(h.HandleGetOrderComponents)))
	mux.Handle("GET /api/v1/master-orders/{id}", authMiddleware(http.HandlerFunc(h.HandleGetMasterOrder)))
	mux.Handle("GET /api/v1/listings/{id}/components", authMiddleware(http.HandlerFunc(h.HandleGetListingComponentsWithRequirements)))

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
		response.BadRequest(w, err.Error(), "ORDER_CREATION_FAILED")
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

	response.OK(w, map[string]interface{}{
		"order":      order,
		"booking":    booking,
		"components": comps,
		"stages":     stages,
		"history":    history,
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
		response.BadRequest(w, err.Error(), "CHECKOUT_FAILED")
		return
	}
	response.Created(w, resp)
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
	RequirementFields []*models.ComponentRequirementField `json:"requirement_fields"`
}

func (s *orderService) GetListingComponentsWithRequirements(ctx context.Context, listingID uuid.UUID) ([]*ListingComponentDetail, error) {
	comps, err := s.store.Packages().ListComponentsForListing(ctx, listingID)
	if err != nil {
		return nil, err
	}
	var res []*ListingComponentDetail
	configuredCompIDs := make(map[uuid.UUID]bool)
	vendorCompNotOffered := make(map[uuid.UUID]bool)
	for _, c := range comps {
		configuredCompIDs[c.ComponentID] = true
		if c.OfferingMode == models.OfferingModeNotOffered || !c.IsEnabled {
			vendorCompNotOffered[c.ComponentID] = true
			continue // Do not show components the vendor does not offer directly
		}
		fields, _ := s.store.Packages().ListRequirementFields(ctx, c.ComponentID)
		res = append(res, &ListingComponentDetail{
			VendorListingComponent: c,
			RequirementFields:      fields,
		})
	}

	// If the listing's service category has mapped components (like Transport) that the vendor does not offer:
	// Automatically fallback to CUSTOMER_ARRANGED so the customer is notified and required to fill transport responsibility details!
	listing, err := s.store.Admin().GetListing(ctx, listingID)
	if err == nil && listing != nil && listing.CategoryID != uuid.Nil {
		mappings, _ := s.store.Packages().ListComponentsForService(ctx, listing.CategoryID)
		for _, m := range mappings {
			if !configuredCompIDs[m.ComponentID] || vendorCompNotOffered[m.ComponentID] {
				if m.AllowCustomerArranged {
					fields, _ := s.store.Packages().ListRequirementFields(ctx, m.ComponentID)
					res = append(res, &ListingComponentDetail{
						VendorListingComponent: &models.VendorListingComponent{
							ID:            uuid.New(),
							ListingID:     listingID,
							ComponentID:   m.ComponentID,
							Component:     m.Component,
							IsEnabled:     true,
							OfferingMode:  models.OfferingModeCustomerArranged,
							ProvisionMode: models.ProvisionModeCustomerArranged,
						},
						RequirementFields: fields,
					})
				}
			}
		}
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

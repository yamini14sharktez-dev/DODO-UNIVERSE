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
	NewDate   string    `json:"new_date"` // YYYY-MM-DD
	NewStart  time.Time `json:"new_start"`
	NewEnd    time.Time `json:"new_end"`
	Timezone  string    `json:"timezone"`
	Reason    string    `json:"reason"`
}

type TransitionStatusRequest struct {
	BookingID  *uuid.UUID `json:"booking_id,omitempty"`
	FromStatus string     `json:"from_status"`
	ToStatus   string     `json:"to_status"`
	Reason     string     `json:"reason"`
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

	if req.Quantity < listing.MinOrderQuantity {
		return nil, fmt.Errorf("ordered quantity (%.2f) is below the minimum order quantity (%.2f)", req.Quantity, listing.MinOrderQuantity)
	}

	// Calculate prices strictly in Go backend (never trust client calculations)
	subtotal := req.Quantity * listing.UnitPrice
	transportFee := 0.00
	if listing.HasTransportation {
		transportFee = listing.TransportationFee
	}
	totalAmount := subtotal + transportFee
	commissionRate := 0.10 // 10% default platform commission
	commissionAmount := totalAmount * commissionRate

	orderID := uuid.New()
	detailsPayload, _ := json.Marshal(map[string]interface{}{
		"unit_price":          listing.UnitPrice,
		"pricing_unit":        listing.PricingUnit,
		"quantity":            req.Quantity,
		"subtotal":            subtotal,
		"has_transportation":  listing.HasTransportation,
		"transportation_fee":  transportFee,
		"delivery_address":    req.DeliveryAddress,
		"customer_notes":      req.CustomerNotes,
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

	// Verify authorization
	if actorType == "customer" && order.CustomerID != actorID {
		return errors.New("unauthorized")
	}
	if actorType == "vendor" && order.VendorID != actorID {
		return errors.New("unauthorized")
	}

	// Validate business status transition state machine
	if err := validateTransition(actorType, req.FromStatus, req.ToStatus); err != nil {
		return err
	}

	if req.BookingID != nil && *req.BookingID != uuid.Nil && booking != nil {
		return s.store.Orders().TransitionBookingStatus(ctx, *req.BookingID, req.FromStatus, req.ToStatus, actorType, &actorID, req.Reason)
	}

	return s.store.Orders().TransitionOrderStatus(ctx, orderID, req.FromStatus, req.ToStatus, actorType, &actorID, req.Reason)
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
		// Vendors can confirm, reject, start service, deliver
		if from == "pending" && (to == "confirmed" || to == "rejected") {
			return nil
		}
		if from == "confirmed" && (to == "in_service" || to == "shipped" || to == "completed" || to == "cancelled") {
			return nil
		}
		if from == "in_service" && to == "completed" {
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

func (s *orderService) getListing(ctx context.Context, listingID uuid.UUID) (*models.ProductListing, error) {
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
}

func NewHandler(service Service) *Handler {
	return &Handler{service: service}
}

func (h *Handler) RegisterRoutes(mux *http.ServeMux, authMiddleware func(http.Handler) http.Handler) {
	mux.Handle("POST /api/v1/orders/product", authMiddleware(http.HandlerFunc(h.HandlePlaceProductOrder)))
	mux.Handle("POST /api/v1/orders/booking", authMiddleware(http.HandlerFunc(h.HandleBookServiceAppointment)))
	mux.Handle("GET /api/v1/orders/buying", authMiddleware(http.HandlerFunc(h.HandleGetCustomerOrders)))
	mux.Handle("GET /api/v1/orders/providing", authMiddleware(http.HandlerFunc(h.HandleGetVendorOrders)))
	mux.Handle("GET /api/v1/orders/{id}", authMiddleware(http.HandlerFunc(h.HandleGetOrder)))
	mux.Handle("POST /api/v1/orders/{id}/status", authMiddleware(http.HandlerFunc(h.HandleTransitionStatus)))
	mux.Handle("POST /api/v1/bookings/{id}/reschedule", authMiddleware(http.HandlerFunc(h.HandleRescheduleBooking)))
	mux.Handle("GET /api/v1/orders/{id}/history", authMiddleware(http.HandlerFunc(h.HandleGetStatusHistory)))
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
	response.OK(w, map[string]interface{}{
		"order":   order,
		"booking": booking,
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

	actorType := "customer"
	if claims.Role == models.RoleProvider {
		actorType = "vendor"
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

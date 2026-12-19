package order

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"math/big"
	"net/http"
	"strings"
	"time"

	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/pkg/response"

	"github.com/google/uuid"
)

func generate6DigitPIN() string {
	n, err := rand.Int(rand.Reader, big.NewInt(900000))
	if err != nil {
		return "123456"
	}
	return fmt.Sprintf("%06d", n.Int64()+100000)
}

func hashPIN(pin string) string {
	h := sha256.Sum256([]byte(strings.TrimSpace(pin)))
	return hex.EncodeToString(h[:])
}

// -------------------------------------------------------------
// Service Methods: Dynamic Stages
// -------------------------------------------------------------

func (s *orderService) GetOrderStages(ctx context.Context, userID, orderID uuid.UUID) ([]*models.OrderStageInstance, error) {
	// Verify access
	order, _, err := s.store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		return nil, fmt.Errorf("order not found: %w", err)
	}

	if order.CustomerID != userID && order.VendorID != userID {
		return nil, errors.New("unauthorized to view order stages")
	}

	stages, err := s.store.Packages().ListOrderStageInstances(ctx, orderID)
	if err != nil {
		return nil, fmt.Errorf("failed to list order stages: %w", err)
	}

	return stages, nil
}

func (s *orderService) CompleteOrderStage(ctx context.Context, actorID uuid.UUID, actorRole string, orderID uuid.UUID, stageKey string, req *models.CompleteOrderStageRequest) (*models.OrderStageInstance, error) {
	stages, err := s.store.Packages().ListOrderStageInstances(ctx, orderID)
	if err != nil {
		return nil, fmt.Errorf("failed to retrieve stages: %w", err)
	}

	var targetStage *models.OrderStageInstance
	var targetIdx int
	for i, st := range stages {
		if strings.EqualFold(st.StageKey, stageKey) {
			targetStage = st
			targetIdx = i
			break
		}
	}

	if targetStage == nil {
		return nil, fmt.Errorf("stage %s not found for order", stageKey)
	}

	if targetStage.Status == models.StageStatusCompleted {
		return targetStage, nil // Already completed, idempotent
	}

	// Verify preceding mandatory stages are completed
	for i := 0; i < targetIdx; i++ {
		if stages[i].Status != models.StageStatusCompleted && stages[i].Status != models.StageStatusSkipped {
			return nil, fmt.Errorf("cannot complete %s: prior stage %s is still %s", stageKey, stages[i].StageKey, stages[i].Status)
		}
	}

	// If stage requires OTP verification (e.g. delivery_verification)
	if strings.Contains(strings.ToLower(stageKey), "delivery") || strings.Contains(strings.ToLower(stageKey), "verification") {
		if req != nil && req.VerificationPin != "" {
			trips, terr := s.store.Packages().ListFulfillmentTrips(ctx, orderID)
			if terr != nil {
				return nil, fmt.Errorf("failed to load fulfillment trips for PIN verification: %w", terr)
			}
			validPin := false
			enteredHash := hashPIN(req.VerificationPin)
			for _, tr := range trips {
				if tr.VerificationPinHash == enteredHash || tr.VerificationPin == req.VerificationPin {
					validPin = true
					break
				}
			}
			// If no trips exist yet, allow or check fallback
			if len(trips) > 0 && !validPin {
				return nil, errors.New("INVALID_VERIFICATION_PIN: PIN does not match order delivery PIN")
			}
		}
	}

	var metaJSON json.RawMessage
	if req != nil && req.Metadata != nil {
		metaJSON, _ = json.Marshal(req.Metadata)
	}

	err = s.store.Packages().UpdateOrderStageStatus(ctx, targetStage.ID, models.StageStatusCompleted, &actorID, metaJSON)
	if err != nil {
		return nil, fmt.Errorf("failed to complete stage: %w", err)
	}

	now := time.Now().UTC()
	targetStage.Status = models.StageStatusCompleted
	targetStage.CompletedAt = &now
	targetStage.CompletedBy = &actorID
	targetStage.Metadata = metaJSON

	// Automatically advance next stage to ACTIVE if pending
	if targetIdx+1 < len(stages) && stages[targetIdx+1].Status == models.StageStatusPending {
		if err := s.store.Packages().UpdateOrderStageStatus(ctx, stages[targetIdx+1].ID, models.StageStatusActive, nil, nil); err != nil {
			return nil, fmt.Errorf("failed to activate next stage %s: %w", stages[targetIdx+1].ID, err)
		}
	}

	if order, _, gerr := s.store.Orders().GetOrder(ctx, orderID); gerr == nil && order != nil {
		if targetIdx+1 == len(stages) && order.Status != "completed" {
			normalizedActorType := strings.ToLower(strings.TrimSpace(actorRole))
			switch normalizedActorType {
			case "customer", "vendor", "admin", "system", "driver":
			default:
				normalizedActorType = "system"
			}
			if terr := s.store.Orders().TransitionOrderStatus(ctx, orderID, order.Status, "completed", normalizedActorType, &actorID, "All fulfillment stages completed"); terr != nil {
				return nil, fmt.Errorf("failed to mark order %s completed: %w", orderID, terr)
			}
		}
		stageName := targetStage.StageName
		if stageName == "" {
			stageName = targetStage.StageKey
		}
		msg := fmt.Sprintf("Order #%s update: %s completed.", orderID.String()[:8], stageName)
		if req != nil && len(req.Metadata) > 0 {
			var parts []string
			for k, v := range req.Metadata {
				if val := strings.TrimSpace(fmt.Sprintf("%v", v)); val != "" {
					parts = append(parts, fmt.Sprintf("%s: %s", strings.ReplaceAll(k, "_", " "), val))
				}
			}
			if len(parts) > 0 {
				msg = fmt.Sprintf("%s (%s)", msg, strings.Join(parts, " • "))
			}
		}
		s.notifyCustomerOrderEvent(ctx, order, "order_stage_updated", fmt.Sprintf("%s Completed", stageName), msg)
	}

	return targetStage, nil
}

func (s *orderService) notifyCustomerOrderEvent(ctx context.Context, order *models.AdminOrder, notifType, title, message string) {
	if s.store == nil || s.store.Vendor() == nil || order == nil || order.CustomerID == uuid.Nil {
		return
	}
	if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
		ID:               uuid.New(),
		UserID:           order.CustomerID,
		NotificationType: notifType,
		Title:            title,
		Message:          message,
		Category:         "customer",
		ActionType:       "order_tracking",
		Metadata:         OrderNotificationMetadata(order.ID, order.MasterOrderID, "customer"),
		CreatedAt:        time.Now().UTC(),
	}); nerr != nil {
		log.Printf("order: failed to notify customer for order %s: %v", order.ID, nerr)
	}
}

// -------------------------------------------------------------
// Service Methods: Fulfillment Trips
// -------------------------------------------------------------

func (s *orderService) CreateFulfillmentTrip(ctx context.Context, vendorID, orderID uuid.UUID, req *models.CreateFulfillmentTripRequest) (*models.OrderFulfillmentTrip, error) {
	order, _, err := s.store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		return nil, fmt.Errorf("order not found: %w", err)
	}

	if order.VendorID != vendorID {
		return nil, errors.New("forbidden: only assigned vendor can create fulfillment trips")
	}

	existingTrips, err := s.store.Packages().ListFulfillmentTrips(ctx, orderID)
	if err != nil {
		return nil, err
	}

	tripNum := req.TripNumber
	if tripNum <= 0 {
		tripNum = len(existingTrips) + 1
	}

	// Validate dispatched quantity
	var details struct {
		Quantity float64 `json:"quantity"`
	}
	if len(order.OrderDetails) > 0 {
		_ = json.Unmarshal(order.OrderDetails, &details)
	}
	targetQty := details.Quantity
	if targetQty <= 0 {
		targetQty = 100.0
	}

	var totalDispatched float64
	for _, t := range existingTrips {
		totalDispatched += t.DispatchedQuantity
	}
	if req.DispatchedQuantity <= 0 {
		req.DispatchedQuantity = targetQty - totalDispatched
		if req.DispatchedQuantity <= 0 {
			req.DispatchedQuantity = targetQty
		}
	}

	pin := strings.TrimSpace(req.VerificationPin)
	if pin == "" {
		pin = generate6DigitPIN()
	}
	pinHash := hashPIN(pin)

	trip := &models.OrderFulfillmentTrip{
		ID:                  uuid.New(),
		OrderID:             orderID,
		TripNumber:          tripNum,
		DispatchedQuantity:  req.DispatchedQuantity,
		DriverID:            req.DriverID,
		DriverName:          req.DriverName,
		DriverPhone:         req.DriverPhone,
		VehicleRegistration: req.VehicleRegistration,
		TripStatus:          models.TripStatusAssigned,
		VerificationPinHash: pinHash,
		VerificationPin:     pin,
		ProofPhotos:         json.RawMessage("[]"),
		CreatedAt:           time.Now().UTC(),
	}

	err = s.store.Packages().CreateFulfillmentTrip(ctx, trip)
	if err != nil {
		return nil, fmt.Errorf("failed to create fulfillment trip: %w", err)
	}

	// Advance vehicle assigned stage if present
	stages, serr := s.store.Packages().ListOrderStageInstances(ctx, orderID)
	if serr != nil {
		return nil, fmt.Errorf("trip created but failed to load stages for order %s: %w", orderID, serr)
	}
	for _, st := range stages {
		if (strings.EqualFold(st.StageKey, "vehicle_assigned") || strings.EqualFold(st.StageKey, "DRIVER_ASSIGNED")) &&
			(st.Status == models.StageStatusActive || st.Status == models.StageStatusPending) {
			if uerr := s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, models.StageStatusCompleted, &vendorID, nil); uerr != nil {
				return nil, fmt.Errorf("trip created but failed to update driver/vehicle stage: %w", uerr)
			}
			break
		}
	}

	if strings.TrimSpace(req.DriverName) != "" || strings.TrimSpace(req.VehicleRegistration) != "" {
		msg := fmt.Sprintf("Trip #%d assigned for order #%s: Driver %s (%s) • Vehicle %s",
			tripNum, orderID.String()[:8], strings.TrimSpace(req.DriverName), strings.TrimSpace(req.DriverPhone), strings.TrimSpace(req.VehicleRegistration))
		s.notifyCustomerOrderEvent(ctx, order, "trip_assigned", "Driver & Vehicle Assigned", msg)
	}

	return trip, nil
}

func (s *orderService) ListFulfillmentTrips(ctx context.Context, userID, orderID uuid.UUID) ([]*models.OrderFulfillmentTrip, error) {
	order, _, err := s.store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		return nil, fmt.Errorf("order not found: %w", err)
	}
	if order.CustomerID != userID && order.VendorID != userID {
		return nil, errors.New("unauthorized to view trips for this order")
	}

	trips, err := s.store.Packages().ListFulfillmentTrips(ctx, orderID)
	if err != nil {
		return nil, err
	}

	return trips, nil
}

func (s *orderService) DispatchTrip(ctx context.Context, vendorID, tripID uuid.UUID) (*models.OrderFulfillmentTrip, error) {
	trip, err := s.store.Packages().GetFulfillmentTrip(ctx, tripID)
	if err != nil {
		return nil, fmt.Errorf("trip not found: %w", err)
	}

	order, _, err := s.store.Orders().GetOrder(ctx, trip.OrderID)
	if err != nil {
		return nil, fmt.Errorf("order not found: %w", err)
	}
	if order.VendorID != vendorID {
		return nil, errors.New("forbidden: only assigned vendor can dispatch trip")
	}

	err = s.store.Packages().UpdateFulfillmentTripStatus(ctx, tripID, models.TripStatusInTransit, nil)
	if err != nil {
		return nil, fmt.Errorf("failed to dispatch trip: %w", err)
	}

	now := time.Now().UTC()
	trip.TripStatus = models.TripStatusInTransit
	trip.DepartedAt = &now

	// Advance in_transit stage
	stages, serr := s.store.Packages().ListOrderStageInstances(ctx, trip.OrderID)
	if serr != nil {
		return nil, fmt.Errorf("trip dispatched but failed to load stages for order %s: %w", trip.OrderID, serr)
	}
	for _, st := range stages {
		if strings.EqualFold(st.StageKey, "in_transit") {
			if uerr := s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, models.StageStatusActive, &vendorID, nil); uerr != nil {
				return nil, fmt.Errorf("trip dispatched but failed to activate in_transit stage: %w", uerr)
			}
			break
		}
	}

	msg := fmt.Sprintf("Trip #%d is out for delivery (Driver: %s %s • Vehicle: %s)",
		trip.TripNumber, trip.DriverName, trip.DriverPhone, trip.VehicleRegistration)
	s.notifyCustomerOrderEvent(ctx, order, "trip_dispatched", "Delivery Vehicle Dispatched", msg)

	return trip, nil
}

func (s *orderService) VerifyTripDelivery(ctx context.Context, actorID, tripID uuid.UUID, req *models.VerifyFulfillmentTripRequest) (*models.OrderFulfillmentTrip, error) {
	trip, err := s.store.Packages().GetFulfillmentTrip(ctx, tripID)
	if err != nil {
		return nil, fmt.Errorf("trip not found: %w", err)
	}

	if trip.TripStatus == models.TripStatusDelivered {
		return trip, nil // Idempotent
	}

	// Verify PIN / OTP
	enteredHash := hashPIN(req.VerificationPin)
	if trip.VerificationPinHash != "" && trip.VerificationPinHash != enteredHash && trip.VerificationPin != req.VerificationPin {
		return nil, errors.New("INVALID_OTP: incorrect delivery verification OTP provided by customer")
	}

	var photosJSON json.RawMessage = json.RawMessage("[]")
	if len(req.ProofPhotos) > 0 {
		photosJSON, _ = json.Marshal(req.ProofPhotos)
	}

	err = s.store.Packages().UpdateFulfillmentTripStatus(ctx, tripID, models.TripStatusDelivered, photosJSON)
	if err != nil {
		return nil, fmt.Errorf("failed to mark trip delivered: %w", err)
	}

	now := time.Now().UTC()
	trip.TripStatus = models.TripStatusDelivered
	trip.DeliveredAt = &now
	trip.ProofPhotos = photosJSON

	// Check if all trips for this order are delivered
	allTrips, _ := s.store.Packages().ListFulfillmentTrips(ctx, trip.OrderID)
	allDelivered := true
	for _, t := range allTrips {
		if t.ID != tripID && t.TripStatus != models.TripStatusDelivered {
			allDelivered = false
			break
		}
	}

	if allDelivered {
		// Advance delivery stages
		stages, serr := s.store.Packages().ListOrderStageInstances(ctx, trip.OrderID)
		if serr != nil {
			return nil, fmt.Errorf("trip delivered but failed to load stages for order %s: %w", trip.OrderID, serr)
		}
		for _, st := range stages {
			if strings.EqualFold(st.StageKey, "delivery_verification") || strings.EqualFold(st.StageKey, "handover_confirmed") {
				if uerr := s.store.Packages().UpdateOrderStageStatus(ctx, st.ID, models.StageStatusCompleted, &actorID, nil); uerr != nil {
					return nil, fmt.Errorf("trip delivered but failed to complete stage %s: %w", st.StageKey, uerr)
				}
			}
		}

		// Transition overall order status
		order, _, gerr := s.store.Orders().GetOrder(ctx, trip.OrderID)
		if gerr != nil {
			return nil, fmt.Errorf("trip delivered but failed to load order %s: %w", trip.OrderID, gerr)
		}
		if order != nil && order.Status != "completed" {
			if terr := s.store.Orders().TransitionOrderStatus(ctx, trip.OrderID, order.Status, "completed", "driver", &actorID, "All consignments delivered and verified"); terr != nil {
				return nil, fmt.Errorf("trip delivered but failed to complete order %s: %w", trip.OrderID, terr)
			}
		}
	}

	return trip, nil
}

// -------------------------------------------------------------
// HTTP Handlers: Dynamic Stages & Trips
// -------------------------------------------------------------

func (h *Handler) HandleGetOrderStages(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	orderID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ID")
		return
	}

	stages, err := h.service.GetOrderStages(r.Context(), uid, orderID)
	if err != nil {
		response.NotFound(w, err.Error())
		return
	}
	response.OK(w, stages)
}

func (h *Handler) HandleCompleteOrderStage(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	orderID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ID")
		return
	}
	stageKey := r.PathValue("stageKey")
	if stageKey == "" {
		response.BadRequest(w, "Stage key is required", "MISSING_STAGE_KEY")
		return
	}

	var req models.CompleteOrderStageRequest
	_ = json.NewDecoder(r.Body).Decode(&req)

	stage, err := h.service.CompleteOrderStage(r.Context(), uid, string(claims.Role), orderID, stageKey, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "STAGE_TRANSITION_FAILED")
		return
	}
	response.OK(w, stage)
}

func (h *Handler) HandleCreateFulfillmentTrip(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	orderID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ID")
		return
	}

	var req models.CreateFulfillmentTripRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_JSON")
		return
	}

	trip, err := h.service.CreateFulfillmentTrip(r.Context(), uid, orderID, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "CREATE_TRIP_FAILED")
		return
	}
	response.Created(w, trip)
}

func (h *Handler) HandleListFulfillmentTrips(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	orderID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ID")
		return
	}

	trips, err := h.service.ListFulfillmentTrips(r.Context(), uid, orderID)
	if err != nil {
		response.BadRequest(w, err.Error(), "LIST_TRIPS_FAILED")
		return
	}
	response.OK(w, trips)
}

func (h *Handler) HandleDispatchTrip(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	tripID, err := uuid.Parse(r.PathValue("tripId"))
	if err != nil {
		response.BadRequest(w, "Invalid trip ID", "INVALID_ID")
		return
	}

	trip, err := h.service.DispatchTrip(r.Context(), uid, tripID)
	if err != nil {
		response.BadRequest(w, err.Error(), "DISPATCH_FAILED")
		return
	}
	response.OK(w, trip)
}

func (h *Handler) HandleVerifyTripDelivery(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	tripID, err := uuid.Parse(r.PathValue("tripId"))
	if err != nil {
		response.BadRequest(w, "Invalid trip ID", "INVALID_ID")
		return
	}

	var req models.VerifyFulfillmentTripRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_JSON")
		return
	}

	trip, err := h.service.VerifyTripDelivery(r.Context(), uid, tripID, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "VERIFY_DELIVERY_FAILED")
		return
	}
	response.OK(w, trip)
}

// -------------------------------------------------------------
// Service Methods: Additional Support & Emergency Incident Requests (Phase 6)
// -------------------------------------------------------------

func (s *orderService) CreateAdditionalRequest(ctx context.Context, userID, orderID uuid.UUID, req *models.CreateAdditionalSupportRequest) (*models.OrderAdditionalRequest, error) {
	order, _, err := s.store.Orders().GetOrder(ctx, orderID)
	if err != nil {
		return nil, fmt.Errorf("order not found: %w", err)
	}

	// Verify participant: customer, vendor, or assigned driver
	isAuthorized := order.CustomerID == userID || order.VendorID == userID
	if !isAuthorized {
		trips, _ := s.store.Packages().ListFulfillmentTrips(ctx, orderID)
		for _, tr := range trips {
			if tr.DriverID != nil && *tr.DriverID == userID {
				isAuthorized = true
				break
			}
		}
	}

	if !isAuthorized {
		return nil, errors.New("unauthorized to create additional request for this order")
	}

	rType := strings.ToUpper(strings.TrimSpace(req.RequestType))
	if rType == "" {
		rType = models.RequestTypeBreakdownAssistance
	}
	resMode := strings.ToUpper(strings.TrimSpace(req.ResolutionMode))
	if resMode == "" {
		resMode = models.ResolutionModePlatformDispatch
	}

	// If breakdown assistance requested for an active fulfillment trip, put trip on hold
	if req.TripID != nil && (rType == models.RequestTypeBreakdownAssistance || strings.Contains(strings.ToLower(req.Description), "breakdown")) {
		if uerr := s.store.Packages().UpdateFulfillmentTripStatus(ctx, *req.TripID, models.TripStatusOnHold, nil); uerr != nil {
			return nil, fmt.Errorf("failed to place trip %s on hold: %w", *req.TripID, uerr)
		}
	}

	addReq := &models.OrderAdditionalRequest{
		ID:             uuid.New(),
		OrderID:        orderID,
		TripID:         req.TripID,
		RequestedBy:    userID,
		RequestType:    rType,
		Description:    req.Description,
		Status:         models.RequestStatusRequested,
		ResolutionMode: resMode,
		Latitude:       req.Latitude,
		Longitude:      req.Longitude,
		CreatedAt:      time.Now().UTC(),
	}

	if err := s.store.Packages().CreateAdditionalRequest(ctx, addReq); err != nil {
		return nil, fmt.Errorf("failed to create additional request: %w", err)
	}

	// Send in-app notification to the counterparty
	notifRecipient := order.CustomerID
	notifCategory := "customer"
	notifTitle := "Delivery Incident / Support Reported"
	if userID == order.CustomerID {
		notifRecipient = order.VendorID
		notifCategory = "vendor"
		notifTitle = "Customer Requested Support Incident"
	}

	shortID := orderID.String()
	if len(shortID) > 8 {
		shortID = shortID[:8]
	}
	if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
		ID:               uuid.New(),
		UserID:           notifRecipient,
		NotificationType: "incident_reported",
		Title:            notifTitle,
		Message:          fmt.Sprintf("Incident reported on Order #%s: %s", shortID, req.Description),
		Category:         notifCategory,
		ActionType:       "order_tracking",
		Metadata:         OrderNotificationMetadata(orderID, order.MasterOrderID, notifCategory),
		CreatedAt:        time.Now().UTC(),
	}); nerr != nil {
		log.Printf("order: failed to create incident_reported notification for order %s: %v", orderID, nerr)
	}

	return addReq, nil
}

func (s *orderService) ListAdditionalRequests(ctx context.Context, userID, orderID uuid.UUID) ([]*models.OrderAdditionalRequest, error) {
	return s.store.Packages().ListAdditionalRequests(ctx, orderID)
}

func (s *orderService) ResolveAdditionalRequest(ctx context.Context, actorID, reqID uuid.UUID, req *models.ResolveAdditionalSupportRequest) (*models.OrderAdditionalRequest, error) {
	item, err := s.store.Packages().GetAdditionalRequest(ctx, reqID)
	if err != nil {
		return nil, fmt.Errorf("additional request not found: %w", err)
	}

	order, _, err := s.store.Orders().GetOrder(ctx, item.OrderID)
	if err != nil {
		return nil, fmt.Errorf("order not found: %w", err)
	}

	status := strings.ToUpper(strings.TrimSpace(req.Status))
	if status == "" {
		status = models.RequestStatusResolved
	}
	resMode := req.ResolutionMode
	if resMode == "" {
		resMode = item.ResolutionMode
	}

	shortID := order.ID.String()
	if len(shortID) > 8 {
		shortID = shortID[:8]
	}

	// Customer approval state machine for extra charges
	if req.AdditionalFee > 0 && item.Status != models.RequestStatusCustomerApproved {
		status = models.RequestStatusPendingCustomerApproval
		// Notify customer that extra fee requires approval
		if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
			ID:               uuid.New(),
			UserID:           order.CustomerID,
			NotificationType: "incident_fee_approval",
			Title:            "Additional Fee Approval Required",
			Message:          fmt.Sprintf("Vendor quoted $%.2f additional fee for incident resolution on Order #%s: %s. Please review and approve.", req.AdditionalFee, shortID, item.Description),
			Category:         "customer",
			ActionType:       "order_tracking",
			Metadata:         OrderNotificationMetadata(order.ID, order.MasterOrderID, "customer"),
			CreatedAt:        time.Now().UTC(),
		}); nerr != nil {
			log.Printf("order: failed to create incident_fee_approval notification for order %s: %v", order.ID, nerr)
		}
	} else if status == models.RequestStatusResolved {
		// If resolved and linked to trip, resume trip to in transit
		if item.TripID != nil {
			if uerr := s.store.Packages().UpdateFulfillmentTripStatus(ctx, *item.TripID, models.TripStatusInTransit, nil); uerr != nil {
				return nil, fmt.Errorf("failed to resume trip %s to in_transit: %w", *item.TripID, uerr)
			}
		}
		// Notify customer that incident is resolved
		if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
			ID:               uuid.New(),
			UserID:           order.CustomerID,
			NotificationType: "incident_resolved",
			Title:            "Incident Resolved",
			Message:          fmt.Sprintf("Incident on Order #%s has been resolved.", shortID),
			Category:         "customer",
			ActionType:       "order_tracking",
			Metadata:         OrderNotificationMetadata(order.ID, order.MasterOrderID, "customer"),
			CreatedAt:        time.Now().UTC(),
		}); nerr != nil {
			log.Printf("order: failed to create incident_resolved notification for order %s: %v", order.ID, nerr)
		}
	}

	err = s.store.Packages().UpdateAdditionalRequestStatus(ctx, reqID, status, resMode, req.AdditionalFee, req.AuxiliaryVendorID)
	if err != nil {
		return nil, fmt.Errorf("failed to update additional request: %w", err)
	}

	item.Status = status
	item.ResolutionMode = resMode
	if req.AdditionalFee > 0 {
		item.AdditionalFee = req.AdditionalFee
	}
	item.AuxiliaryVendorID = req.AuxiliaryVendorID
	if status == models.RequestStatusResolved {
		now := time.Now().UTC()
		item.ResolvedAt = &now
	}

	return item, nil
}

func (s *orderService) CustomerIncidentDecision(ctx context.Context, customerID, reqID uuid.UUID, req *models.CustomerIncidentDecisionRequest) (*models.OrderAdditionalRequest, error) {
	item, err := s.store.Packages().GetAdditionalRequest(ctx, reqID)
	if err != nil {
		return nil, fmt.Errorf("additional request not found: %w", err)
	}

	order, _, err := s.store.Orders().GetOrder(ctx, item.OrderID)
	if err != nil {
		return nil, fmt.Errorf("order not found: %w", err)
	}

	if order.CustomerID != customerID {
		return nil, errors.New("unauthorized: only customer can make decisions on additional fees")
	}

	action := strings.ToUpper(strings.TrimSpace(req.Action))
	var newStatus string
	shortID := order.ID.String()
	if len(shortID) > 8 {
		shortID = shortID[:8]
	}

	if action == "APPROVE" {
		newStatus = models.RequestStatusCustomerApproved
		// Resume trip to in transit if it was on hold
		if item.TripID != nil {
			if uerr := s.store.Packages().UpdateFulfillmentTripStatus(ctx, *item.TripID, models.TripStatusInTransit, nil); uerr != nil {
				return nil, fmt.Errorf("failed to resume trip %s to in_transit: %w", *item.TripID, uerr)
			}
		}
		// Notify vendor
		if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
			ID:               uuid.New(),
			UserID:           order.VendorID,
			NotificationType: "incident_fee_approved",
			Title:            "Additional Fee Approved",
			Message:          fmt.Sprintf("Customer approved $%.2f additional fee for Order #%s.", item.AdditionalFee, shortID),
			Category:         "vendor",
			ActionType:       "order_tracking",
			Metadata:         OrderNotificationMetadata(order.ID, order.MasterOrderID, "vendor"),
			CreatedAt:        time.Now().UTC(),
		}); nerr != nil {
			log.Printf("order: failed to create incident_fee_approved notification for order %s: %v", order.ID, nerr)
		}
	} else if action == "DECLINE" {
		newStatus = models.RequestStatusCustomerDeclined
		// Notify vendor
		if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
			ID:               uuid.New(),
			UserID:           order.VendorID,
			NotificationType: "incident_fee_declined",
			Title:            "Additional Fee Declined",
			Message:          fmt.Sprintf("Customer declined additional fee for Order #%s.", shortID),
			Category:         "vendor",
			ActionType:       "order_tracking",
			Metadata:         OrderNotificationMetadata(order.ID, order.MasterOrderID, "vendor"),
			CreatedAt:        time.Now().UTC(),
		}); nerr != nil {
			log.Printf("order: failed to create incident_fee_declined notification for order %s: %v", order.ID, nerr)
		}
	} else {
		return nil, fmt.Errorf("invalid action '%s': must be APPROVE or DECLINE", req.Action)
	}

	err = s.store.Packages().UpdateAdditionalRequestStatus(ctx, reqID, newStatus, item.ResolutionMode, item.AdditionalFee, item.AuxiliaryVendorID)
	if err != nil {
		return nil, fmt.Errorf("failed to update additional request decision: %w", err)
	}

	item.Status = newStatus
	return item, nil
}

// -------------------------------------------------------------
// HTTP Handlers: Additional Support & Emergency Incident Requests (Phase 6)
// -------------------------------------------------------------

func (h *Handler) HandleCreateAdditionalRequest(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	orderID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ID")
		return
	}

	var req models.CreateAdditionalSupportRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_JSON")
		return
	}

	created, err := h.service.CreateAdditionalRequest(r.Context(), uid, orderID, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "CREATE_ADDITIONAL_REQUEST_FAILED")
		return
	}
	response.Created(w, created)
}

func (h *Handler) HandleListAdditionalRequests(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	orderID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid order ID", "INVALID_ID")
		return
	}

	list, err := h.service.ListAdditionalRequests(r.Context(), uid, orderID)
	if err != nil {
		response.BadRequest(w, err.Error(), "LIST_ADDITIONAL_REQUESTS_FAILED")
		return
	}
	response.OK(w, list)
}

func (h *Handler) HandleResolveAdditionalRequest(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	reqID, err := uuid.Parse(r.PathValue("reqId"))
	if err != nil {
		response.BadRequest(w, "Invalid request ID", "INVALID_ID")
		return
	}

	var req models.ResolveAdditionalSupportRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_JSON")
		return
	}

	resolved, err := h.service.ResolveAdditionalRequest(r.Context(), uid, reqID, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "RESOLVE_ADDITIONAL_REQUEST_FAILED")
		return
	}
	response.OK(w, resolved)
}

func (h *Handler) HandleCustomerIncidentDecision(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	reqID, err := uuid.Parse(r.PathValue("reqId"))
	if err != nil {
		response.BadRequest(w, "Invalid request ID", "INVALID_ID")
		return
	}

	var req models.CustomerIncidentDecisionRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_JSON")
		return
	}

	updated, err := h.service.CustomerIncidentDecision(r.Context(), uid, reqID, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "INCIDENT_DECISION_FAILED")
		return
	}
	response.OK(w, updated)
}

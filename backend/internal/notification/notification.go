package notification

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/pkg/response"
	"github.com/google/uuid"
)

const (
	CategoryCustomer = "customer"
	CategoryVendor   = "vendor"
	CategoryAccount  = "account"
)

// ClassifyNotification classifies a notification into Customer, Vendor, or Account & General.
func ClassifyNotification(n *models.VendorNotification) string {
	if n == nil {
		return CategoryAccount
	}

	// 1. Check metadata if recipient_role is explicitly set
	if len(n.Metadata) > 0 {
		var meta map[string]interface{}
		if err := json.Unmarshal(n.Metadata, &meta); err == nil {
			if role, ok := meta["recipient_role"].(string); ok {
				switch strings.ToLower(strings.TrimSpace(role)) {
				case "customer", "buyer":
					return CategoryCustomer
				case "vendor", "provider":
					return CategoryVendor
				}
			}
		}
	}

	// 2. Classify by transaction notification type
	switch strings.ToLower(strings.TrimSpace(n.NotificationType)) {
	case "order_accepted", "order_rejected", "trip_dispatched", "order_delivered",
		"booking_confirmed", "booking_rescheduled", "booking_cancelled":
		return CategoryCustomer

	case "incoming_order", "booking_requested", "trip_assigned", "vendor_dispatch",
		"listing_approved", "listing_rejected", "listing_changes_requested":
		return CategoryVendor

	case "registration_approved", "registration_rejected", "registration_suspended",
		"registration_unsuspended", "registration_correction_requested",
		"correction_confirmed", "admin_direct_edit", "form_update_reverification":
		return CategoryAccount

	default:
		// Any uncertainty defaults to Account & General
		return CategoryAccount
	}
}

type Service interface {
	ListNotifications(ctx context.Context, userID uuid.UUID, category string) ([]*models.VendorNotification, error)
	GetNotificationSummary(ctx context.Context, userID uuid.UUID) (*models.NotificationSummary, error)
	MarkNotificationRead(ctx context.Context, userID, notificationID uuid.UUID) error
	MarkAllNotificationsRead(ctx context.Context, userID uuid.UUID) error
}

type notificationService struct {
	store database.Store
}

func NewService(store database.Store) Service {
	return &notificationService{store: store}
}

func (s *notificationService) ListNotifications(ctx context.Context, userID uuid.UUID, category string) ([]*models.VendorNotification, error) {
	if s.store == nil || s.store.Vendor() == nil {
		return []*models.VendorNotification{}, nil
	}

	rawList, err := s.store.Vendor().ListVendorNotifications(ctx, userID)
	if err != nil {
		return nil, err
	}

	filtered := make([]*models.VendorNotification, 0, len(rawList))
	targetCat := strings.ToLower(strings.TrimSpace(category))

	for _, n := range rawList {
		n.Category = ClassifyNotification(n)
		if targetCat == "" || targetCat == "all" || strings.EqualFold(n.Category, targetCat) {
			filtered = append(filtered, n)
		}
	}

	return filtered, nil
}

func (s *notificationService) GetNotificationSummary(ctx context.Context, userID uuid.UUID) (*models.NotificationSummary, error) {
	summary := &models.NotificationSummary{}
	if s.store == nil || s.store.Vendor() == nil {
		return summary, nil
	}

	rawList, err := s.store.Vendor().ListVendorNotifications(ctx, userID)
	if err != nil {
		return nil, err
	}

	for _, n := range rawList {
		if !n.IsRead {
			cat := ClassifyNotification(n)
			switch cat {
			case CategoryCustomer:
				summary.CustomerUnread++
			case CategoryVendor:
				summary.VendorUnread++
			case CategoryAccount:
				summary.AccountUnread++
			default:
				summary.AccountUnread++
			}
			summary.TotalUnread++
		}
	}

	return summary, nil
}

func (s *notificationService) MarkNotificationRead(ctx context.Context, userID, notificationID uuid.UUID) error {
	if s.store != nil && s.store.Vendor() != nil {
		return s.store.Vendor().MarkVendorNotificationRead(ctx, userID, notificationID)
	}
	return nil
}

func (s *notificationService) MarkAllNotificationsRead(ctx context.Context, userID uuid.UUID) error {
	if s.store != nil && s.store.Vendor() != nil {
		return s.store.Vendor().MarkAllVendorNotificationsRead(ctx, userID)
	}
	return nil
}

type Handler struct {
	service Service
}

func NewHandler(service Service) *Handler {
	return &Handler{service: service}
}

func (h *Handler) RegisterRoutes(mux *http.ServeMux, authMiddleware func(http.Handler) http.Handler) {
	mux.Handle("GET /api/v1/notifications", authMiddleware(http.HandlerFunc(h.HandleListNotifications)))
	mux.Handle("GET /api/v1/notifications/summary", authMiddleware(http.HandlerFunc(h.HandleGetNotificationSummary)))
	mux.Handle("POST /api/v1/notifications/{id}/read", authMiddleware(http.HandlerFunc(h.HandleMarkNotificationRead)))
	mux.Handle("POST /api/v1/notifications/read-all", authMiddleware(http.HandlerFunc(h.HandleMarkAllNotificationsRead)))
}

func (h *Handler) HandleListNotifications(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	category := r.URL.Query().Get("category")

	notifs, err := h.service.ListNotifications(r.Context(), uid, category)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, notifs)
}

func (h *Handler) HandleGetNotificationSummary(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)

	summary, err := h.service.GetNotificationSummary(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, summary)
}

func (h *Handler) HandleMarkNotificationRead(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	nidStr := r.PathValue("id")
	nid, err := uuid.Parse(nidStr)
	if err != nil {
		response.BadRequest(w, "Invalid notification ID", "INVALID_ID")
		return
	}
	if err := h.service.MarkNotificationRead(r.Context(), uid, nid); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"status": "marked_read"})
}

func (h *Handler) HandleMarkAllNotificationsRead(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)

	if err := h.service.MarkAllNotificationsRead(r.Context(), uid); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"status": "all_marked_read"})
}

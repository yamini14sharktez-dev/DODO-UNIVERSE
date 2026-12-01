package notification_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/notification"

	"github.com/google/uuid"
)

type memoryNotificationStore struct {
	database.Store
	vendorRepo *testVendorRepo
}

func (m *memoryNotificationStore) Vendor() database.VendorRepository {
	return m.vendorRepo
}

type testVendorRepo struct {
	database.VendorRepository
	notifs []*models.VendorNotification
}

func (r *testVendorRepo) ListVendorNotifications(ctx context.Context, userID uuid.UUID) ([]*models.VendorNotification, error) {
	var userNotifs []*models.VendorNotification
	for _, n := range r.notifs {
		if n.UserID == userID {
			userNotifs = append(userNotifs, n)
		}
	}
	return userNotifs, nil
}

func (r *testVendorRepo) MarkVendorNotificationRead(ctx context.Context, userID, notificationID uuid.UUID) error {
	for _, n := range r.notifs {
		if n.ID == notificationID && n.UserID == userID {
			n.IsRead = true
			now := time.Now().UTC()
			n.ReadAt = &now
			return nil
		}
	}
	return nil
}

func (r *testVendorRepo) MarkAllVendorNotificationsRead(ctx context.Context, userID uuid.UUID) error {
	now := time.Now().UTC()
	for _, n := range r.notifs {
		if n.UserID == userID && !n.IsRead {
			n.IsRead = true
			n.ReadAt = &now
		}
	}
	return nil
}

func setupNotificationTest() (*testVendorRepo, notification.Service, *notification.Handler, uuid.UUID) {
	userID := uuid.New()
	vRepo := &testVendorRepo{
		notifs: []*models.VendorNotification{
			{
				ID:               uuid.New(),
				UserID:           userID,
				NotificationType: "order_accepted",
				Title:            "Order Accepted",
				Message:          "Your order was accepted",
				IsRead:           false,
				CreatedAt:        time.Now().UTC().Add(-2 * time.Hour),
			},
			{
				ID:               uuid.New(),
				UserID:           userID,
				NotificationType: "incoming_order",
				Title:            "New Incoming Order",
				Message:          "You have received an order",
				IsRead:           false,
				CreatedAt:        time.Now().UTC().Add(-1 * time.Hour),
			},
			{
				ID:               uuid.New(),
				UserID:           userID,
				NotificationType: "registration_approved",
				Title:            "Registration Approved",
				Message:          "Your vendor registration was approved",
				IsRead:           false,
				CreatedAt:        time.Now().UTC().Add(-3 * time.Hour),
			},
			{
				ID:               uuid.New(),
				UserID:           userID,
				NotificationType: "unknown_custom_alert",
				Title:            "System Notice",
				Message:          "Uncertain alert",
				IsRead:           false,
				CreatedAt:        time.Now().UTC().Add(-4 * time.Hour),
			},
			{
				ID:               uuid.New(),
				UserID:           userID,
				NotificationType: "order_delivered",
				Title:            "Delivered",
				Message:          "Delivered",
				IsRead:           true, // Already read
				CreatedAt:        time.Now().UTC().Add(-5 * time.Hour),
			},
		},
	}

	store := &memoryNotificationStore{vendorRepo: vRepo}
	svc := notification.NewService(store)
	h := notification.NewHandler(svc)
	return vRepo, svc, h, userID
}

func TestClassifyNotification(t *testing.T) {
	tests := []struct {
		name     string
		n        *models.VendorNotification
		expected string
	}{
		{
			name: "order_accepted -> customer",
			n: &models.VendorNotification{
				NotificationType: "order_accepted",
			},
			expected: notification.CategoryCustomer,
		},
		{
			name: "order_rejected -> customer",
			n: &models.VendorNotification{
				NotificationType: "order_rejected",
			},
			expected: notification.CategoryCustomer,
		},
		{
			name: "incoming_order -> vendor",
			n: &models.VendorNotification{
				NotificationType: "incoming_order",
			},
			expected: notification.CategoryVendor,
		},
		{
			name: "registration_approved -> account",
			n: &models.VendorNotification{
				NotificationType: "registration_approved",
			},
			expected: notification.CategoryAccount,
		},
		{
			name: "registration_suspended -> account",
			n: &models.VendorNotification{
				NotificationType: "registration_suspended",
			},
			expected: notification.CategoryAccount,
		},
		{
			name: "uncertain type defaults to account",
			n: &models.VendorNotification{
				NotificationType: "platform_maintenance_alert",
			},
			expected: notification.CategoryAccount,
		},
		{
			name: "metadata override recipient_role vendor",
			n: &models.VendorNotification{
				NotificationType: "custom_order_event",
				Metadata:         []byte(`{"recipient_role": "vendor"}`),
			},
			expected: notification.CategoryVendor,
		},
		{
			name: "metadata override recipient_role customer",
			n: &models.VendorNotification{
				NotificationType: "custom_order_event",
				Metadata:         []byte(`{"recipient_role": "customer"}`),
			},
			expected: notification.CategoryCustomer,
		},
		{
			name: "listing_changes_requested routes to vendor",
			n: &models.VendorNotification{
				NotificationType: "listing_changes_requested",
			},
			expected: notification.CategoryVendor,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got := notification.ClassifyNotification(tt.n)
			if got != tt.expected {
				t.Errorf("ClassifyNotification() = %v, want %v", got, tt.expected)
			}
		})
	}
}

func TestListNotificationsAndFiltering(t *testing.T) {
	_, svc, _, userID := setupNotificationTest()
	ctx := context.Background()

	// 1. List all
	all, err := svc.ListNotifications(ctx, userID, "")
	if err != nil {
		t.Fatalf("ListNotifications error: %v", err)
	}
	if len(all) != 5 {
		t.Fatalf("expected 5 notifications, got %d", len(all))
	}

	// 2. Filter Customer
	custNotifs, err := svc.ListNotifications(ctx, userID, "customer")
	if err != nil {
		t.Fatalf("ListNotifications customer error: %v", err)
	}
	// order_accepted and order_delivered
	if len(custNotifs) != 2 {
		t.Fatalf("expected 2 customer notifications, got %d", len(custNotifs))
	}

	// 3. Filter Vendor
	vendorNotifs, err := svc.ListNotifications(ctx, userID, "vendor")
	if err != nil {
		t.Fatalf("ListNotifications vendor error: %v", err)
	}
	if len(vendorNotifs) != 1 {
		t.Fatalf("expected 1 vendor notification, got %d", len(vendorNotifs))
	}

	// 4. Filter Account & General
	acctNotifs, err := svc.ListNotifications(ctx, userID, "account")
	if err != nil {
		t.Fatalf("ListNotifications account error: %v", err)
	}
	// registration_approved + unknown_custom_alert
	if len(acctNotifs) != 2 {
		t.Fatalf("expected 2 account notifications, got %d", len(acctNotifs))
	}
}

func TestGetNotificationSummary(t *testing.T) {
	_, svc, _, userID := setupNotificationTest()
	ctx := context.Background()

	summary, err := svc.GetNotificationSummary(ctx, userID)
	if err != nil {
		t.Fatalf("GetNotificationSummary error: %v", err)
	}

	// Unread:
	// - order_accepted (customer, unread) = 1
	// - incoming_order (vendor, unread) = 1
	// - registration_approved (account, unread) = 1
	// - unknown_custom_alert (account, unread) = 1
	// Total unread = 4
	if summary.CustomerUnread != 1 {
		t.Errorf("expected customer_unread = 1, got %d", summary.CustomerUnread)
	}
	if summary.VendorUnread != 1 {
		t.Errorf("expected vendor_unread = 1, got %d", summary.VendorUnread)
	}
	if summary.AccountUnread != 2 {
		t.Errorf("expected account_unread = 2, got %d", summary.AccountUnread)
	}
	if summary.TotalUnread != 4 {
		t.Errorf("expected total_unread = 4, got %d", summary.TotalUnread)
	}
}

func TestMarkReadAndIsolation(t *testing.T) {
	vRepo, svc, _, userID := setupNotificationTest()
	ctx := context.Background()
	otherUser := uuid.New()

	targetID := vRepo.notifs[0].ID

	// Attempt mark read with another user (must not affect target)
	_ = svc.MarkNotificationRead(ctx, otherUser, targetID)
	if vRepo.notifs[0].IsRead {
		t.Fatalf("notification should NOT be marked read by another user")
	}

	// Mark read by legitimate owner
	err := svc.MarkNotificationRead(ctx, userID, targetID)
	if err != nil {
		t.Fatalf("MarkNotificationRead error: %v", err)
	}
	if !vRepo.notifs[0].IsRead {
		t.Fatalf("notification should be marked read")
	}

	// Verify unread count decreased
	summary, _ := svc.GetNotificationSummary(ctx, userID)
	if summary.CustomerUnread != 0 {
		t.Errorf("expected customer_unread = 0, got %d", summary.CustomerUnread)
	}
	if summary.TotalUnread != 3 {
		t.Errorf("expected total_unread = 3, got %d", summary.TotalUnread)
	}

	// Mark all read
	_ = svc.MarkAllNotificationsRead(ctx, userID)
	summaryAfter, _ := svc.GetNotificationSummary(ctx, userID)
	if summaryAfter.TotalUnread != 0 {
		t.Errorf("expected total_unread = 0 after mark-all, got %d", summaryAfter.TotalUnread)
	}
}

func TestNotificationEndpoints(t *testing.T) {
	_, _, h, userID := setupNotificationTest()
	mux := http.NewServeMux()
	fakeAuth := func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			ctx := middleware.WithClaims(r.Context(), &models.UserClaims{
				UserID: userID.String(),
				Role:   models.RoleCustomer,
			})
			next.ServeHTTP(w, r.WithContext(ctx))
		})
	}
	h.RegisterRoutes(mux, fakeAuth)

	// GET /api/v1/notifications/summary
	req := httptest.NewRequest("GET", "/api/v1/notifications/summary", nil)
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("summary endpoint expected 200, got %d", w.Code)
	}

	var resp struct {
		Success bool                       `json:"success"`
		Data    models.NotificationSummary `json:"data"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatalf("failed to decode summary response: %v", err)
	}
	if resp.Data.TotalUnread != 4 {
		t.Errorf("expected total_unread = 4, got %d", resp.Data.TotalUnread)
	}
}

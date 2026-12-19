package order

import (
	"context"
	"fmt"
	"log"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
)

// RunExpirySweep finds all reserved pending orders past their configured
// online_payment_expiry_minutes (Razorpay unpaid timeout) or vendor_response_deadline_hours
// (COD / vendor-confirm-first deadline), cancels them cleanly, and restores reserved stock
// exactly once per order.
func (s *orderService) RunExpirySweep(ctx context.Context) (int, error) {
	if s.store == nil || s.store.Orders() == nil || s.store.Inventory() == nil {
		return 0, nil
	}
	now := time.Now().UTC()
	candidates, err := s.store.Orders().ListExpiredReservedOrders(ctx, now)
	if err != nil {
		return 0, fmt.Errorf("failed to list expired reserved orders: %w", err)
	}

	expiredCount := 0
	for _, ord := range candidates {
		if ord == nil || ord.Status != "pending" || ord.StockState != models.OrderStockStateReserved {
			continue
		}

		var reason string
		var idemPrefix string
		isOnlineTimeout := ord.PaymentExpiresAt != nil && !ord.PaymentExpiresAt.After(now) && (ord.PaymentStatus == "pending" || ord.PaymentStatus == "failed")
		if isOnlineTimeout {
			reason = "Unpaid online payment expired automatically; reserved stock released"
			idemPrefix = "expire:online"
		} else if ord.VendorResponseDueAt != nil && !ord.VendorResponseDueAt.After(now) {
			reason = "Vendor response deadline expired automatically; reserved stock released"
			idemPrefix = "expire:vendor"
		} else {
			continue
		}

		var didRestore bool
		txErr := s.store.WithTx(ctx, func(txStore database.Store) error {
			if err := txStore.Orders().TransitionOrderStatus(ctx, ord.ID, "pending", "cancelled", "system", nil, reason); err != nil {
				return err
			}
			restored, rerr := txStore.Inventory().RestoreOrderStock(ctx, ord.ID, "system", nil, reason, models.LedgerChangeOrderExpire, fmt.Sprintf("%s:%s", idemPrefix, ord.ID))
			if rerr != nil {
				return rerr
			}
			didRestore = restored
			if isOnlineTimeout && ord.MasterOrderID != nil && txStore.Packages() != nil {
				if merr := txStore.Packages().UpdateMasterOrderPaymentStatus(ctx, *ord.MasterOrderID, "failed", ""); merr != nil {
					return fmt.Errorf("failed to mark master order %s failed during expiry: %w", *ord.MasterOrderID, merr)
				}
			}
			return nil
		})
		if txErr != nil {
			log.Printf("order: expiry sweep failed for order %s: %v", ord.ID, txErr)
			continue
		}

		if serr := s.syncStagesOnOrderTransition(ctx, ord.ID, "cancelled", uuid.Nil); serr != nil {
			log.Printf("order: failed to sync stages during expiry for order %s: %v", ord.ID, serr)
		}
		if didRestore {
			expiredCount++
			if s.store.Vendor() != nil {
				shortID := ord.ID.String()
				if len(shortID) > 8 {
					shortID = shortID[:8]
				}
				if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
					ID:               uuid.New(),
					UserID:           ord.CustomerID,
					NotificationType: "order_expired",
					Title:            "Order Expired Automatically",
					Message:          fmt.Sprintf("Order #%s was cancelled automatically (%s).", shortID, reason),
					Category:         "customer",
					ActionType:       "order_details",
					Metadata:         OrderNotificationMetadata(ord.ID, ord.MasterOrderID, "customer"),
					CreatedAt:        now,
				}); nerr != nil {
					log.Printf("order: failed to create order_expired notification for order %s: %v", ord.ID, nerr)
				}
			}
		}
	}

	return expiredCount, nil
}

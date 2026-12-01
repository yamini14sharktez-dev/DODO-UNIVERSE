package database

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
	"github.com/lib/pq"
)

var (
	ErrSlotUnavailable   = errors.New("the requested time slot is no longer available")
	ErrInvalidTransition = errors.New("the requested status transition is not permitted")
	ErrMaxReschedules    = errors.New("maximum number of reschedules (3) exceeded")
)

type pgOrderRepo struct {
	db *sql.DB
	tx *sql.Tx
}

func (p *PostgresStore) Orders() OrderRepository {
	return &pgOrderRepo{db: p.db, tx: p.tx}
}

func (r *pgOrderRepo) q() queryExec {
	return getExec(r.db, r.tx)
}

func (r *pgOrderRepo) CreateProductOrder(ctx context.Context, order *models.AdminOrder) error {
	now := time.Now().UTC()
	if order.ID == uuid.Nil {
		order.ID = uuid.New()
	}
	if order.OrderType == "" {
		order.OrderType = "product_order"
	}
	oDetails := order.OrderDetails
	if len(oDetails) == 0 {
		oDetails = []byte("{}")
	}

	cfgSnap := order.ConfigurationSnapshot
	if len(cfgSnap) == 0 {
		cfgSnap = []byte("{}")
	}
	fType := order.FulfillmentType
	if fType == "" {
		fType = "standard"
	}

	return r.withTx(ctx, func(tx *sql.Tx) error {
		query := `
			INSERT INTO public.orders (
				id, customer_id, vendor_id, listing_id, order_type,
				status, total_amount, commission_amount, order_details,
				master_order_id, configuration_snapshot, fulfillment_type,
				created_at, updated_at
			) VALUES ($1, $2, $3, $4, $5, 'pending', $6, $7, $8, $9, $10, $11, $12, $12)
		`
		_, err := tx.ExecContext(ctx, query,
			order.ID, order.CustomerID, order.VendorID, order.ListingID, order.OrderType,
			order.TotalAmount, order.CommissionAmount, oDetails,
			order.MasterOrderID, cfgSnap, fType, now,
		)
		if err != nil {
			return fmt.Errorf("failed to insert product order: %w", err)
		}

		// Insert initial status history record
		histQuery := `
			INSERT INTO public.order_status_history (
				id, order_id, entity_type, previous_status, new_status,
				changed_by_user_id, actor_type, reason, metadata, created_at
			) VALUES ($1, $2, 'order', 'none', 'pending', $3, 'customer', 'Order placed', $4, $5)
		`
		_, err = tx.ExecContext(ctx, histQuery,
			uuid.New(), order.ID, order.CustomerID, oDetails, now,
		)
		if err != nil {
			return fmt.Errorf("failed to record initial status history: %w", err)
		}

		// Insert incoming order notification for the assigned vendor
		if order.VendorID != uuid.Nil {
			nMeta, _ := json.Marshal(map[string]interface{}{
				"order_id": order.ID.String(),
				"status":   "pending",
			})
			msg := fmt.Sprintf("New incoming order received for %s", order.ListingTitle)
			_, _ = tx.ExecContext(ctx, `
				INSERT INTO public.vendor_notifications (
					id, user_id, notification_type, title, message, metadata, is_read, action_type, created_at
				) VALUES ($1, $2, 'incoming_order', 'New Order Received', $3, $4, false, 'view_order', $5)
			`, uuid.New(), order.VendorID, msg, nMeta, now)
		}

		return nil
	})
}

func (r *pgOrderRepo) CreateServiceBooking(ctx context.Context, order *models.AdminOrder, booking *models.ServiceBooking) error {
	now := time.Now().UTC()
	if order.ID == uuid.Nil {
		order.ID = uuid.New()
	}
	order.OrderType = "service_booking"
	oDetails := order.OrderDetails
	if len(oDetails) == 0 {
		oDetails = []byte("{}")
	}

	if booking.ID == uuid.Nil {
		booking.ID = uuid.New()
	}
	booking.OrderID = order.ID
	booking.CustomerID = order.CustomerID
	booking.VendorID = order.VendorID
	bAddr := booking.ServiceAddress
	if len(bAddr) == 0 {
		bAddr = []byte("{}")
	}

	return r.withTx(ctx, func(tx *sql.Tx) error {
		// 1. Insert master order record
		orderQuery := `
			INSERT INTO public.orders (
				id, customer_id, vendor_id, listing_id, order_type,
				status, total_amount, commission_amount, order_details,
				created_at, updated_at
			) VALUES ($1, $2, $3, $4, 'service_booking', 'pending', $5, $6, $7, $8, $8)
		`
		_, err := tx.ExecContext(ctx, orderQuery,
			order.ID, order.CustomerID, order.VendorID, order.ListingID,
			order.TotalAmount, order.CommissionAmount, oDetails, now,
		)
		if err != nil {
			return fmt.Errorf("failed to insert booking master order: %w", err)
		}

		// 2. Insert service booking record (PostgreSQL exclusion constraint checks for overlaps if confirmed/in_service)
		bookingQuery := `
			INSERT INTO public.service_bookings (
				id, order_id, customer_id, vendor_id, service_date, timezone,
				start_at, end_at, duration_minutes, service_address, booking_status,
				reschedule_count, special_instructions, created_at, updated_at
			) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, 'requested', 0, $11, $12, $12)
		`
		_, err = tx.ExecContext(ctx, bookingQuery,
			booking.ID, booking.OrderID, booking.CustomerID, booking.VendorID,
			booking.ServiceDate, booking.Timezone, booking.StartAt, booking.EndAt,
			booking.DurationMinutes, bAddr, booking.SpecialInstructions, now,
		)
		if err != nil {
			var pqErr *pq.Error
			if errors.As(err, &pqErr) && pqErr.Code == "23P01" {
				return ErrSlotUnavailable
			}
			return fmt.Errorf("failed to insert service booking: %w", err)
		}

		// 3. Insert initial status history records for both order and booking
		histQuery := `
			INSERT INTO public.order_status_history (
				id, order_id, booking_id, entity_type, previous_status, new_status,
				changed_by_user_id, actor_type, reason, metadata, created_at
			) VALUES ($1, $2, $3, 'booking', 'none', 'requested', $4, 'customer', 'Booking appointment requested', $5, $6)
		`
		meta, _ := json.Marshal(map[string]interface{}{
			"service_date": booking.ServiceDate,
			"start_at":     booking.StartAt.Format(time.RFC3339),
			"end_at":       booking.EndAt.Format(time.RFC3339),
			"timezone":     booking.Timezone,
		})
		_, err = tx.ExecContext(ctx, histQuery,
			uuid.New(), order.ID, booking.ID, order.CustomerID, meta, now,
		)
		if err != nil {
			return fmt.Errorf("failed to record initial booking status history: %w", err)
		}

		return nil
	})
}

func (r *pgOrderRepo) GetOrder(ctx context.Context, orderID uuid.UUID) (*models.AdminOrder, *models.ServiceBooking, error) {
	query := `
		SELECT o.id, COALESCE(o.order_type, 'product_order'), o.customer_id, cu.full_name, COALESCE(cu.phone, ''),
		       o.vendor_id, vu.full_name, COALESCE(vu.phone, ''),
		       o.listing_id, COALESCE(pl.title, ''), o.status, o.total_amount,
		       o.commission_amount, o.order_details, COALESCE(o.dispute_reason, ''),
		       COALESCE(o.dispute_resolution, ''), o.resolved_by, o.resolved_at,
		       o.master_order_id, COALESCE(o.configuration_snapshot, '{}'::jsonb), COALESCE(o.fulfillment_type, 'standard'),
		       o.created_at, o.updated_at
		FROM public.orders o
		JOIN public.app_users cu ON o.customer_id = cu.id
		JOIN public.app_users vu ON o.vendor_id = vu.id
		LEFT JOIN public.product_listings pl ON o.listing_id = pl.id
		WHERE o.id = $1
	`
	order := &models.AdminOrder{}
	var lID, resBy, mID *uuid.UUID
	var oDetails, cfgSnap []byte
	var fType string

	err := r.q().QueryRowContext(ctx, query, orderID).Scan(
		&order.ID, &order.OrderType, &order.CustomerID, &order.CustomerName, &order.CustomerPhone,
		&order.VendorID, &order.VendorName, &order.VendorPhone,
		&lID, &order.ListingTitle, &order.Status, &order.TotalAmount,
		&order.CommissionAmount, &oDetails, &order.DisputeReason,
		&order.DisputeResolution, &resBy, &order.ResolvedAt,
		&mID, &cfgSnap, &fType,
		&order.CreatedAt, &order.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, nil, ErrNotFound
		}
		return nil, nil, fmt.Errorf("failed to get order: %w", err)
	}
	order.ListingID = lID
	order.ResolvedBy = resBy
	order.OrderDetails = oDetails
	order.MasterOrderID = mID
	order.ConfigurationSnapshot = cfgSnap
	order.FulfillmentType = fType

	// Fetch attached booking if exists
	bQuery := `
		SELECT id, order_id, customer_id, vendor_id, service_date, timezone,
		       start_at, end_at, duration_minutes, service_address, booking_status,
		       reschedule_count, COALESCE(special_instructions, ''), created_at, updated_at
		FROM public.service_bookings
		WHERE order_id = $1
	`
	booking := &models.ServiceBooking{}
	var sAddr []byte
	bErr := r.q().QueryRowContext(ctx, bQuery, orderID).Scan(
		&booking.ID, &booking.OrderID, &booking.CustomerID, &booking.VendorID,
		&booking.ServiceDate, &booking.Timezone, &booking.StartAt, &booking.EndAt,
		&booking.DurationMinutes, &sAddr, &booking.BookingStatus,
		&booking.RescheduleCount, &booking.SpecialInstructions,
		&booking.CreatedAt, &booking.UpdatedAt,
	)
	if bErr != nil {
		if errors.Is(bErr, sql.ErrNoRows) {
			return order, nil, nil
		}
		return nil, nil, fmt.Errorf("failed to get booking for order: %w", bErr)
	}
	booking.ServiceAddress = sAddr
	booking.CustomerName = order.CustomerName
	booking.CustomerPhone = order.CustomerPhone
	booking.VendorName = order.VendorName
	booking.VendorPhone = order.VendorPhone
	order.Booking = booking

	return order, booking, nil
}

func (r *pgOrderRepo) ListCustomerOrders(ctx context.Context, customerID uuid.UUID) ([]*models.AdminOrder, error) {
	query := `
		SELECT o.id, COALESCE(o.order_type, 'product_order'), o.customer_id, cu.full_name, COALESCE(cu.phone, ''),
		       o.vendor_id, vu.full_name, COALESCE(vu.phone, ''),
		       o.listing_id, COALESCE(pl.title, ''), o.status, o.total_amount,
		       o.commission_amount, o.order_details,
		       o.master_order_id, COALESCE(o.configuration_snapshot, '{}'::jsonb), COALESCE(o.fulfillment_type, 'standard'),
		       o.created_at, o.updated_at
		FROM public.orders o
		JOIN public.app_users cu ON o.customer_id = cu.id
		JOIN public.app_users vu ON o.vendor_id = vu.id
		LEFT JOIN public.product_listings pl ON o.listing_id = pl.id
		WHERE o.customer_id = $1
		ORDER BY o.created_at DESC
	`
	rows, err := r.q().QueryContext(ctx, query, customerID)
	if err != nil {
		return nil, fmt.Errorf("failed to list customer orders: %w", err)
	}
	defer rows.Close()

	var list []*models.AdminOrder
	for rows.Next() {
		order := &models.AdminOrder{}
		var lID, mID *uuid.UUID
		var oDetails, cfgSnap []byte
		var fType string
		if err := rows.Scan(
			&order.ID, &order.OrderType, &order.CustomerID, &order.CustomerName, &order.CustomerPhone,
			&order.VendorID, &order.VendorName, &order.VendorPhone,
			&lID, &order.ListingTitle, &order.Status, &order.TotalAmount,
			&order.CommissionAmount, &oDetails,
			&mID, &cfgSnap, &fType,
			&order.CreatedAt, &order.UpdatedAt,
		); err != nil {
			return nil, err
		}
		order.ListingID = lID
		order.OrderDetails = oDetails
		order.MasterOrderID = mID
		order.ConfigurationSnapshot = cfgSnap
		order.FulfillmentType = fType
		list = append(list, order)
	}
	return list, nil
}

func (r *pgOrderRepo) ListVendorIncomingOrders(ctx context.Context, vendorID uuid.UUID) ([]*models.AdminOrder, error) {
	query := `
		SELECT o.id, COALESCE(o.order_type, 'product_order'), o.customer_id, cu.full_name, COALESCE(cu.phone, ''),
		       o.vendor_id, vu.full_name, COALESCE(vu.phone, ''),
		       o.listing_id, COALESCE(pl.title, ''), o.status, o.total_amount,
		       o.commission_amount, o.order_details,
		       o.master_order_id, COALESCE(o.configuration_snapshot, '{}'::jsonb), COALESCE(o.fulfillment_type, 'standard'),
		       o.created_at, o.updated_at
		FROM public.orders o
		JOIN public.app_users cu ON o.customer_id = cu.id
		JOIN public.app_users vu ON o.vendor_id = vu.id
		LEFT JOIN public.product_listings pl ON o.listing_id = pl.id
		WHERE o.vendor_id = $1
		ORDER BY o.created_at DESC
	`
	rows, err := r.q().QueryContext(ctx, query, vendorID)
	if err != nil {
		return nil, fmt.Errorf("failed to list vendor incoming orders: %w", err)
	}
	defer rows.Close()

	var list []*models.AdminOrder
	for rows.Next() {
		order := &models.AdminOrder{}
		var lID, mID *uuid.UUID
		var oDetails, cfgSnap []byte
		var fType string
		if err := rows.Scan(
			&order.ID, &order.OrderType, &order.CustomerID, &order.CustomerName, &order.CustomerPhone,
			&order.VendorID, &order.VendorName, &order.VendorPhone,
			&lID, &order.ListingTitle, &order.Status, &order.TotalAmount,
			&order.CommissionAmount, &oDetails,
			&mID, &cfgSnap, &fType,
			&order.CreatedAt, &order.UpdatedAt,
		); err != nil {
			return nil, err
		}
		order.ListingID = lID
		order.OrderDetails = oDetails
		order.MasterOrderID = mID
		order.ConfigurationSnapshot = cfgSnap
		order.FulfillmentType = fType
		list = append(list, order)
	}
	return list, nil
}

func (r *pgOrderRepo) UpdateOrderDeliveryAddress(ctx context.Context, orderID uuid.UUID, newDetails json.RawMessage, newBookingAddress json.RawMessage) error {
	now := time.Now().UTC()
	_, err := r.q().ExecContext(ctx, `
		UPDATE public.orders
		SET order_details = $1, updated_at = $2
		WHERE id = $3
	`, newDetails, now, orderID)
	if err != nil {
		return err
	}
	if len(newBookingAddress) > 0 {
		_, _ = r.q().ExecContext(ctx, `
			UPDATE public.service_bookings
			SET service_address = $1, updated_at = $2
			WHERE order_id = $3
		`, newBookingAddress, now, orderID)
	}
	return nil
}

func (r *pgOrderRepo) TransitionOrderStatus(ctx context.Context, orderID uuid.UUID, fromStatus, toStatus string, actorType string, actorID *uuid.UUID, reason string) error {
	now := time.Now().UTC()
	return r.withTx(ctx, func(tx *sql.Tx) error {
		res, err := tx.ExecContext(ctx, `
			UPDATE public.orders
			SET status = $2, updated_at = $3
			WHERE id = $1 AND status = $4
		`, orderID, toStatus, now, fromStatus)
		if err != nil {
			return fmt.Errorf("failed to transition order status: %w", err)
		}
		rows, _ := res.RowsAffected()
		if rows == 0 {
			return ErrInvalidTransition
		}

		histQuery := `
			INSERT INTO public.order_status_history (
				id, order_id, entity_type, previous_status, new_status,
				changed_by_user_id, actor_type, reason, created_at
			) VALUES ($1, $2, 'order', $3, $4, $5, $6, $7, $8)
		`
		_, err = tx.ExecContext(ctx, histQuery,
			uuid.New(), orderID, fromStatus, toStatus, actorID, actorType, reason, now,
		)
		if err != nil {
			return fmt.Errorf("failed to insert order status history: %w", err)
		}

		// Fetch customer_id to notify customer on vendor accept/reject
		var customerID uuid.UUID
		_ = tx.QueryRowContext(ctx, `SELECT customer_id FROM public.orders WHERE id = $1`, orderID).Scan(&customerID)

		if customerID != uuid.Nil {
			if toStatus == "confirmed" {
				nMeta, _ := json.Marshal(map[string]interface{}{
					"order_id": orderID.String(),
					"status":   "confirmed",
				})
				_, _ = tx.ExecContext(ctx, `
					INSERT INTO public.vendor_notifications (
						id, user_id, notification_type, title, message, metadata, is_read, action_type, created_at
					) VALUES ($1, $2, 'order_accepted', 'Order Accepted', 'Your order has been accepted by the vendor.', $3, false, 'view_order', $4)
				`, uuid.New(), customerID, nMeta, now)
			} else if toStatus == "rejected" {
				rejectMsg := "Your order has been rejected."
				trimmedReason := reason
				if trimmedReason != "" {
					rejectMsg = fmt.Sprintf("Your order has been rejected. Reason: %s", trimmedReason)
				}
				nMeta, _ := json.Marshal(map[string]interface{}{
					"order_id": orderID.String(),
					"status":   "rejected",
					"reason":   trimmedReason,
				})
				_, _ = tx.ExecContext(ctx, `
					INSERT INTO public.vendor_notifications (
						id, user_id, notification_type, title, message, metadata, is_read, action_type, created_at
					) VALUES ($1, $2, 'order_rejected', 'Order Rejected', $3, $4, false, 'view_order', $5)
				`, uuid.New(), customerID, rejectMsg, nMeta, now)
			}
		}

		return nil
	})
}

func (r *pgOrderRepo) TransitionBookingStatus(ctx context.Context, bookingID uuid.UUID, fromStatus, toStatus string, actorType string, actorID *uuid.UUID, reason string) error {
	now := time.Now().UTC()
	return r.withTx(ctx, func(tx *sql.Tx) error {
		var orderID uuid.UUID
		err := tx.QueryRowContext(ctx, `
			SELECT order_id FROM public.service_bookings WHERE id = $1
		`, bookingID).Scan(&orderID)
		if err != nil {
			return fmt.Errorf("booking not found: %w", err)
		}

		res, err := tx.ExecContext(ctx, `
			UPDATE public.service_bookings
			SET booking_status = $2, updated_at = $3
			WHERE id = $1 AND booking_status = $4
		`, bookingID, toStatus, now, fromStatus)
		if err != nil {
			var pqErr *pq.Error
			if errors.As(err, &pqErr) && pqErr.Code == "23P01" {
				return ErrSlotUnavailable
			}
			return fmt.Errorf("failed to transition booking status: %w", err)
		}
		rows, _ := res.RowsAffected()
		if rows == 0 {
			return ErrInvalidTransition
		}

		// Also synchronize master order status if booking completes or cancels
		if toStatus == "completed" {
			_, _ = tx.ExecContext(ctx, `UPDATE public.orders SET status = 'completed', updated_at = $2 WHERE id = $1`, orderID, now)
		} else if toStatus == "cancelled" {
			_, _ = tx.ExecContext(ctx, `UPDATE public.orders SET status = 'cancelled', updated_at = $2 WHERE id = $1`, orderID, now)
		}

		histQuery := `
			INSERT INTO public.order_status_history (
				id, order_id, booking_id, entity_type, previous_status, new_status,
				changed_by_user_id, actor_type, reason, created_at
			) VALUES ($1, $2, $3, 'booking', $4, $5, $6, $7, $8, $9)
		`
		_, err = tx.ExecContext(ctx, histQuery,
			uuid.New(), orderID, bookingID, fromStatus, toStatus, actorID, actorType, reason, now,
		)
		if err != nil {
			return fmt.Errorf("failed to insert booking status history: %w", err)
		}

		// Fetch customer_id to notify customer on booking accept/reject
		var customerID uuid.UUID
		_ = tx.QueryRowContext(ctx, `SELECT customer_id FROM public.orders WHERE id = $1`, orderID).Scan(&customerID)
		if customerID != uuid.Nil {
			if toStatus == "confirmed" {
				nMeta, _ := json.Marshal(map[string]interface{}{
					"order_id":   orderID.String(),
					"booking_id": bookingID.String(),
					"status":     "confirmed",
				})
				_, _ = tx.ExecContext(ctx, `
					INSERT INTO public.vendor_notifications (
						id, user_id, notification_type, title, message, metadata, is_read, action_type, created_at
					) VALUES ($1, $2, 'order_accepted', 'Appointment Confirmed', 'Your appointment has been accepted by the provider.', $3, false, 'view_order', $4)
				`, uuid.New(), customerID, nMeta, now)
			} else if toStatus == "rejected" || toStatus == "cancelled" {
				rejectMsg := "Your appointment was cancelled/rejected."
				if reason != "" {
					rejectMsg = fmt.Sprintf("Your appointment was rejected. Reason: %s", reason)
				}
				nMeta, _ := json.Marshal(map[string]interface{}{
					"order_id":   orderID.String(),
					"booking_id": bookingID.String(),
					"status":     toStatus,
					"reason":     reason,
				})
				_, _ = tx.ExecContext(ctx, `
					INSERT INTO public.vendor_notifications (
						id, user_id, notification_type, title, message, metadata, is_read, action_type, created_at
					) VALUES ($1, $2, 'order_rejected', 'Appointment Rejected', $3, $4, false, 'view_order', $5)
				`, uuid.New(), customerID, rejectMsg, nMeta, now)
			}
		}

		return nil
	})
}

func (r *pgOrderRepo) RescheduleBooking(ctx context.Context, bookingID uuid.UUID, newDate string, newStart, newEnd time.Time, timezone string, actorType string, actorID *uuid.UUID, reason string) error {
	now := time.Now().UTC()
	return r.withTx(ctx, func(tx *sql.Tx) error {
		var orderID uuid.UUID
		var currentStatus string
		var reschedCount int
		var oldStart, oldEnd time.Time
		err := tx.QueryRowContext(ctx, `
			SELECT order_id, booking_status, reschedule_count, start_at, end_at
			FROM public.service_bookings WHERE id = $1 FOR UPDATE
		`, bookingID).Scan(&orderID, &currentStatus, &reschedCount, &oldStart, &oldEnd)
		if err != nil {
			return fmt.Errorf("booking not found: %w", err)
		}

		if currentStatus != "requested" && currentStatus != "confirmed" {
			return errors.New("only requested or confirmed bookings can be rescheduled")
		}
		if reschedCount >= 3 {
			return ErrMaxReschedules
		}

		dur := int(newEnd.Sub(newStart).Minutes())
		res, err := tx.ExecContext(ctx, `
			UPDATE public.service_bookings
			SET service_date = $2, start_at = $3, end_at = $4, duration_minutes = $5,
			    timezone = $6, booking_status = 'rescheduled', reschedule_count = reschedule_count + 1,
			    updated_at = $7
			WHERE id = $1
		`, bookingID, newDate, newStart, newEnd, dur, timezone, now)
		if err != nil {
			var pqErr *pq.Error
			if errors.As(err, &pqErr) && pqErr.Code == "23P01" {
				return ErrSlotUnavailable
			}
			return fmt.Errorf("failed to reschedule booking: %w", err)
		}
		rows, _ := res.RowsAffected()
		if rows == 0 {
			return ErrInvalidTransition
		}

		meta, _ := json.Marshal(map[string]interface{}{
			"previous_start_at": oldStart.Format(time.RFC3339),
			"previous_end_at":   oldEnd.Format(time.RFC3339),
			"new_start_at":      newStart.Format(time.RFC3339),
			"new_end_at":        newEnd.Format(time.RFC3339),
			"reschedule_count":  reschedCount + 1,
		})

		histQuery := `
			INSERT INTO public.order_status_history (
				id, order_id, booking_id, entity_type, previous_status, new_status,
				changed_by_user_id, actor_type, reason, metadata, created_at
			) VALUES ($1, $2, $3, 'booking', $4, 'rescheduled', $5, $6, $7, $8, $9)
		`
		_, err = tx.ExecContext(ctx, histQuery,
			uuid.New(), orderID, bookingID, currentStatus, actorID, actorType, reason, meta, now,
		)
		if err != nil {
			return fmt.Errorf("failed to insert reschedule status history: %w", err)
		}
		return nil
	})
}

func (r *pgOrderRepo) GetStatusHistory(ctx context.Context, orderID uuid.UUID) ([]*models.OrderStatusHistory, error) {
	query := `
		SELECT id, order_id, booking_id, entity_type, previous_status, new_status,
		       changed_by_user_id, changed_by_admin_id, actor_type, COALESCE(reason, ''),
		       COALESCE(metadata, '{}'::jsonb), created_at
		FROM public.order_status_history
		WHERE order_id = $1
		ORDER BY created_at ASC
	`
	rows, err := r.q().QueryContext(ctx, query, orderID)
	if err != nil {
		return nil, fmt.Errorf("failed to get status history: %w", err)
	}
	defer rows.Close()

	var list []*models.OrderStatusHistory
	for rows.Next() {
		h := &models.OrderStatusHistory{}
		var bID, uID, aID *uuid.UUID
		var meta []byte
		if err := rows.Scan(
			&h.ID, &h.OrderID, &bID, &h.EntityType, &h.PreviousStatus, &h.NewStatus,
			&uID, &aID, &h.ActorType, &h.Reason, &meta, &h.CreatedAt,
		); err != nil {
			return nil, err
		}
		h.BookingID = bID
		h.ChangedByUserID = uID
		h.ChangedByAdminID = aID
		h.Metadata = meta
		list = append(list, h)
	}
	return list, nil
}

func (r *pgOrderRepo) withTx(ctx context.Context, fn func(tx *sql.Tx) error) error {
	if r.tx != nil {
		return fn(r.tx)
	}
	tx, err := r.db.BeginTx(ctx, &sql.TxOptions{Isolation: sql.LevelReadCommitted})
	if err != nil {
		return err
	}
	defer func() {
		if p := recover(); p != nil {
			_ = tx.Rollback()
			panic(p)
		}
	}()
	if err := fn(tx); err != nil {
		_ = tx.Rollback()
		return err
	}
	return tx.Commit()
}

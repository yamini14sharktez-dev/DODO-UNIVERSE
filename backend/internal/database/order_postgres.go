package database

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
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

	stockState := order.StockState
	if stockState == "" {
		stockState = models.OrderStockStateNone
	}
	var idemKey sql.NullString
	if trimmed := strings.TrimSpace(order.IdempotencyKey); trimmed != "" {
		idemKey = sql.NullString{String: trimmed, Valid: true}
	}

	stackRole := strings.TrimSpace(order.StackRole)
	if stackRole == "" {
		stackRole = "primary"
	}
	var pickupAddr interface{}
	if len(order.PickupAddress) > 0 {
		pickupAddr = []byte(order.PickupAddress)
	}
	var loadSum interface{}
	if len(order.LoadSummary) > 0 {
		loadSum = []byte(order.LoadSummary)
	}
	var varLabel sql.NullString
	if trimmed := strings.TrimSpace(order.VariationLabel); trimmed != "" {
		varLabel = sql.NullString{String: trimmed, Valid: true}
	}

	initialStatus := strings.TrimSpace(order.Status)
	if initialStatus == "" {
		initialStatus = "pending"
	}

	return r.withTx(ctx, func(tx *sql.Tx) error {
		query := `
			INSERT INTO public.orders (
				id, customer_id, vendor_id, listing_id, order_type,
				status, total_amount, commission_amount, order_details,
				master_order_id, configuration_snapshot, fulfillment_type,
				stock_state, payment_expires_at, vendor_response_due_at, idempotency_key,
				stack_role, parent_order_id, linked_component_id, pickup_address, load_summary,
				variation_id, variation_label,
				created_at, updated_at
			) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17, $18, $19, $20, $21, $22, $23, $24, $24)
		`
		_, err := tx.ExecContext(ctx, query,
			order.ID, order.CustomerID, order.VendorID, order.ListingID, order.OrderType,
			initialStatus, order.TotalAmount, order.CommissionAmount, oDetails,
			order.MasterOrderID, cfgSnap, fType,
			stockState, order.PaymentExpiresAt, order.VendorResponseDueAt, idemKey,
			stackRole, order.ParentOrderID, order.LinkedComponentID, pickupAddr, loadSum,
			order.VariationID, varLabel,
			now,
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

		// Insert incoming order notification for the assigned vendor (held until Vendor 1 accepts if awaiting_primary_acceptance)
		if order.VendorID != uuid.Nil && initialStatus != "awaiting_primary_acceptance" {
			metaMap := map[string]interface{}{
				"order_id":       order.ID.String(),
				"status":         "pending",
				"recipient_role": "vendor",
			}
			if order.MasterOrderID != nil && *order.MasterOrderID != uuid.Nil {
				metaMap["master_order_id"] = order.MasterOrderID.String()
			}
			nMeta, _ := json.Marshal(metaMap)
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

func extractOrderPaymentMethod(orderDetails, configSnapshot []byte) string {
	for _, raw := range [][]byte{configSnapshot, orderDetails} {
		if len(raw) == 0 {
			continue
		}
		var m map[string]interface{}
		if err := json.Unmarshal(raw, &m); err != nil {
			continue
		}
		if pm, ok := m["payment_method"].(string); ok {
			trimmed := strings.TrimSpace(pm)
			if trimmed != "" {
				return trimmed
			}
		}
	}
	return ""
}

func (r *pgOrderRepo) hydrateOrderDerivedFields(ctx context.Context, orders []*models.AdminOrder) {
	if len(orders) == 0 {
		return
	}

	// Collect listing IDs from snapshot items that are missing image or pricing_unit metadata.
	neededListingIDs := make([]uuid.UUID, 0)
	seenListings := make(map[uuid.UUID]bool)
	for _, o := range orders {
		if o == nil {
			continue
		}
		o.PaymentMethod = extractOrderPaymentMethod(o.OrderDetails, o.ConfigurationSnapshot)
		r.resolvePaymentForOrder(ctx, o)

		if len(o.ConfigurationSnapshot) > 0 {
			var snap map[string]interface{}
			if err := json.Unmarshal(o.ConfigurationSnapshot, &snap); err == nil {
				if rawItems, ok := snap["items"].([]interface{}); ok {
					for _, rawIt := range rawItems {
						itMap, ok := rawIt.(map[string]interface{})
						if !ok {
							continue
						}
						lidStr, _ := itMap["listing_id"].(string)
						if lid, err := uuid.Parse(strings.TrimSpace(lidStr)); err == nil && !seenListings[lid] {
							seenListings[lid] = true
							neededListingIDs = append(neededListingIDs, lid)
						}
					}
				}
			}
		}
	}

	if len(neededListingIDs) == 0 {
		return
	}

	type listingMeta struct {
		images      []string
		pricingUnit string
	}
	metaByID := make(map[uuid.UUID]listingMeta, len(neededListingIDs))
	lRows, err := r.q().QueryContext(ctx, `
		SELECT id, COALESCE(images, '{}'::text[]), COALESCE(pricing_unit, '')
		FROM public.product_listings
		WHERE id = ANY($1)
	`, pq.Array(neededListingIDs))
	if err == nil {
		for lRows.Next() {
			var lid uuid.UUID
			var imgs []string
			var pUnit string
			if scanErr := lRows.Scan(&lid, pq.Array(&imgs), &pUnit); scanErr == nil {
				metaByID[lid] = listingMeta{images: imgs, pricingUnit: pUnit}
			}
		}
		lRows.Close()
	}

	if len(metaByID) == 0 {
		return
	}

	for _, o := range orders {
		if o == nil || len(o.ConfigurationSnapshot) == 0 {
			continue
		}
		var snap map[string]interface{}
		if err := json.Unmarshal(o.ConfigurationSnapshot, &snap); err != nil {
			continue
		}
		rawItems, ok := snap["items"].([]interface{})
		if !ok || len(rawItems) == 0 {
			continue
		}
		changed := false
		for _, rawIt := range rawItems {
			itMap, ok := rawIt.(map[string]interface{})
			if !ok {
				continue
			}
			lidStr, _ := itMap["listing_id"].(string)
			lid, err := uuid.Parse(strings.TrimSpace(lidStr))
			if err != nil {
				continue
			}
			m, found := metaByID[lid]
			if !found {
				continue
			}
			if _, hasImg := itMap["listing_image"]; !hasImg && len(m.images) > 0 {
				itMap["listing_image"] = m.images[0]
				itMap["listing_images"] = m.images
				changed = true
			}
			if pu, _ := itMap["pricing_unit"].(string); strings.TrimSpace(pu) == "" && m.pricingUnit != "" {
				itMap["pricing_unit"] = m.pricingUnit
				changed = true
			}
			if up, ok := itMap["unit_price"].(float64); !ok || up == 0 {
				if base, bOK := itMap["base_material_price"].(float64); bOK {
					if qty, qOK := itMap["quantity"].(float64); qOK && qty > 0 {
						itMap["unit_price"] = base / qty
						changed = true
					}
				}
			}
		}
		if changed {
			if updated, mErr := json.Marshal(snap); mErr == nil {
				o.ConfigurationSnapshot = updated
			}
		}
	}
}

func (r *pgOrderRepo) resolvePaymentForOrder(ctx context.Context, o *models.AdminOrder) {
	o.PaymentStatus = "not_recorded"
	o.PaymentVerified = false
	o.PaidAmount = 0

	var rows *sql.Rows
	var err error
	if o.MasterOrderID != nil && *o.MasterOrderID != uuid.Nil {
		rows, err = r.q().QueryContext(ctx, `
			SELECT order_id, master_order_id, amount, payment_type, status
			FROM public.payment_records
			WHERE order_id = $1 OR master_order_id = $2
			ORDER BY CASE WHEN order_id = $1 THEN 0 ELSE 1 END, created_at DESC
		`, o.ID, *o.MasterOrderID)
	} else {
		rows, err = r.q().QueryContext(ctx, `
			SELECT order_id, master_order_id, amount, payment_type, status
			FROM public.payment_records
			WHERE order_id = $1
			ORDER BY created_at DESC
		`, o.ID)
	}
	if err != nil {
		return
	}
	defer rows.Close()

	type payRow struct {
		orderID       *uuid.UUID
		masterOrderID *uuid.UUID
		amount        float64
		payType       string
		status        string
	}
	var recs []payRow
	for rows.Next() {
		var p payRow
		if scanErr := rows.Scan(&p.orderID, &p.masterOrderID, &p.amount, &p.payType, &p.status); scanErr == nil {
			recs = append(recs, p)
		}
	}
	rows.Close()

	if len(recs) == 0 {
		return
	}

	// Priority 1: Direct successful refund for this individual order.
	for _, p := range recs {
		if p.orderID != nil && *p.orderID == o.ID && p.payType == "refund" && p.status == "successful" {
			o.PaymentStatus = "refunded"
			o.PaymentVerified = true
			o.PaidAmount = 0
			return
		}
	}

	// Priority 2: Direct successful payment for this individual order.
	for _, p := range recs {
		if p.orderID != nil && *p.orderID == o.ID && p.payType == "order_payment" && p.status == "successful" {
			o.PaymentStatus = "paid"
			o.PaymentVerified = true
			if p.amount < o.TotalAmount {
				o.PaidAmount = p.amount
			} else {
				o.PaidAmount = o.TotalAmount
			}
			return
		}
	}

	// Priority 3: Master-order payment verification without duplicating full master amount across vendor sub-orders.
	if o.MasterOrderID != nil && *o.MasterOrderID != uuid.Nil {
		var masterGrandTotal float64
		_ = r.q().QueryRowContext(ctx, `SELECT COALESCE(grand_total, 0) FROM public.master_orders WHERE id = $1`, *o.MasterOrderID).Scan(&masterGrandTotal)
		for _, p := range recs {
			if p.masterOrderID != nil && *p.masterOrderID == *o.MasterOrderID && p.payType == "order_payment" && p.status == "successful" {
				if masterGrandTotal > 0 && p.amount+0.01 >= masterGrandTotal {
					o.PaymentStatus = "paid"
					o.PaymentVerified = true
					o.PaidAmount = o.TotalAmount
					return
				}
				o.PaymentStatus = "pending"
				o.PaymentVerified = false
				o.PaidAmount = 0
				return
			}
		}
	}

	// Priority 4: Latest pending / failed gateway attempt.
	for _, p := range recs {
		if p.payType == "order_payment" {
			switch p.status {
			case "pending":
				o.PaymentStatus = "pending"
				return
			case "failed":
				o.PaymentStatus = "failed"
				return
			}
		}
	}
}

func (r *pgOrderRepo) GetOrder(ctx context.Context, orderID uuid.UUID) (*models.AdminOrder, *models.ServiceBooking, error) {
	query := `
		SELECT o.id, COALESCE(o.order_type, 'product_order'), o.customer_id, cu.full_name, COALESCE(cu.phone, ''),
		       o.vendor_id, COALESCE(NULLIF(gvr.business_name, ''), vu.full_name), COALESCE(vu.phone, ''),
		       o.listing_id, COALESCE(pl.title, ''), COALESCE(pl.images, '{}'::text[]), o.status, o.total_amount,
		       o.commission_amount, o.order_details, COALESCE(o.dispute_reason, ''),
		       COALESCE(o.dispute_resolution, ''), o.resolved_by, o.resolved_at,
		       o.master_order_id, COALESCE(o.configuration_snapshot, '{}'::jsonb), COALESCE(o.fulfillment_type, 'standard'),
		       COALESCE(o.stock_state, 'none'), o.payment_expires_at, o.vendor_response_due_at, COALESCE(o.idempotency_key, ''),
		       o.created_at, o.updated_at
		FROM public.orders o
		JOIN public.app_users cu ON o.customer_id = cu.id
		JOIN public.app_users vu ON o.vendor_id = vu.id
		LEFT JOIN public.global_vendor_registrations gvr ON o.vendor_id = gvr.user_id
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
		&lID, &order.ListingTitle, pq.Array(&order.ListingImages), &order.Status, &order.TotalAmount,
		&order.CommissionAmount, &oDetails, &order.DisputeReason,
		&order.DisputeResolution, &resBy, &order.ResolvedAt,
		&mID, &cfgSnap, &fType,
		&order.StockState, &order.PaymentExpiresAt, &order.VendorResponseDueAt, &order.IdempotencyKey,
		&order.CreatedAt, &order.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, nil, ErrNotFound
		}
		return nil, nil, fmt.Errorf("failed to get order: %w", err)
	}
	order.VendorBusinessName = order.VendorName
	if len(order.ListingImages) > 0 {
		order.ListingImage = order.ListingImages[0]
	}
	order.ListingID = lID
	order.ResolvedBy = resBy
	order.OrderDetails = oDetails
	order.MasterOrderID = mID
	order.ConfigurationSnapshot = cfgSnap
	order.FulfillmentType = fType

	r.hydrateOrderDerivedFields(ctx, []*models.AdminOrder{order})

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

func (r *pgOrderRepo) queryOrdersByColumn(ctx context.Context, whereCol string, filterID uuid.UUID) ([]*models.AdminOrder, error) {
	query := fmt.Sprintf(`
		SELECT o.id, COALESCE(o.order_type, 'product_order'), o.customer_id, cu.full_name, COALESCE(cu.phone, ''),
		       o.vendor_id, COALESCE(NULLIF(gvr.business_name, ''), vu.full_name), COALESCE(vu.phone, ''),
		       o.listing_id, COALESCE(pl.title, ''), COALESCE(pl.images, '{}'::text[]), o.status, o.total_amount,
		       o.commission_amount, o.order_details,
		       o.master_order_id, COALESCE(o.configuration_snapshot, '{}'::jsonb), COALESCE(o.fulfillment_type, 'standard'),
		       COALESCE(o.stock_state, 'none'), o.payment_expires_at, o.vendor_response_due_at, COALESCE(o.idempotency_key, ''),
		       o.created_at, o.updated_at,
		       sb.id, sb.service_date, sb.timezone, sb.start_at, sb.end_at, sb.duration_minutes,
		       sb.service_address, sb.booking_status, sb.reschedule_count, COALESCE(sb.special_instructions, ''),
		       sb.created_at, sb.updated_at
		FROM public.orders o
		JOIN public.app_users cu ON o.customer_id = cu.id
		JOIN public.app_users vu ON o.vendor_id = vu.id
		LEFT JOIN public.global_vendor_registrations gvr ON o.vendor_id = gvr.user_id
		LEFT JOIN public.product_listings pl ON o.listing_id = pl.id
		LEFT JOIN public.service_bookings sb ON sb.order_id = o.id
		WHERE %s = $1
		ORDER BY o.created_at DESC
	`, whereCol)
	rows, err := r.q().QueryContext(ctx, query, filterID)
	if err != nil {
		return nil, fmt.Errorf("failed to list orders: %w", err)
	}
	defer rows.Close()

	var list []*models.AdminOrder
	for rows.Next() {
		order := &models.AdminOrder{}
		var lID, mID, bID *uuid.UUID
		var oDetails, cfgSnap, bAddr []byte
		var fType string
		var bDate, bTz, bStatus, bNotes sql.NullString
		var bStart, bEnd, bCreated, bUpdated sql.NullTime
		var bDur, bResched sql.NullInt64

		if err := rows.Scan(
			&order.ID, &order.OrderType, &order.CustomerID, &order.CustomerName, &order.CustomerPhone,
			&order.VendorID, &order.VendorName, &order.VendorPhone,
			&lID, &order.ListingTitle, pq.Array(&order.ListingImages), &order.Status, &order.TotalAmount,
			&order.CommissionAmount, &oDetails,
			&mID, &cfgSnap, &fType,
			&order.StockState, &order.PaymentExpiresAt, &order.VendorResponseDueAt, &order.IdempotencyKey,
			&order.CreatedAt, &order.UpdatedAt,
			&bID, &bDate, &bTz, &bStart, &bEnd, &bDur,
			&bAddr, &bStatus, &bResched, &bNotes,
			&bCreated, &bUpdated,
		); err != nil {
			return nil, err
		}
		order.VendorBusinessName = order.VendorName
		if len(order.ListingImages) > 0 {
			order.ListingImage = order.ListingImages[0]
		}
		order.ListingID = lID
		order.OrderDetails = oDetails
		order.MasterOrderID = mID
		order.ConfigurationSnapshot = cfgSnap
		order.FulfillmentType = fType

		if bID != nil && *bID != uuid.Nil {
			order.Booking = &models.ServiceBooking{
				ID:                  *bID,
				OrderID:             order.ID,
				CustomerID:          order.CustomerID,
				CustomerName:        order.CustomerName,
				CustomerPhone:       order.CustomerPhone,
				VendorID:            order.VendorID,
				VendorName:          order.VendorName,
				VendorPhone:         order.VendorPhone,
				ServiceDate:         bDate.String,
				Timezone:            bTz.String,
				StartAt:             bStart.Time,
				EndAt:               bEnd.Time,
				DurationMinutes:     int(bDur.Int64),
				ServiceAddress:      bAddr,
				BookingStatus:       bStatus.String,
				RescheduleCount:     int(bResched.Int64),
				SpecialInstructions: bNotes.String,
				CreatedAt:           bCreated.Time,
				UpdatedAt:           bUpdated.Time,
			}
		}

		list = append(list, order)
	}
	rows.Close()

	r.hydrateOrderDerivedFields(ctx, list)
	return list, nil
}

func (r *pgOrderRepo) ListCustomerOrders(ctx context.Context, customerID uuid.UUID) ([]*models.AdminOrder, error) {
	return r.queryOrdersByColumn(ctx, "o.customer_id", customerID)
}

func (r *pgOrderRepo) ListVendorIncomingOrders(ctx context.Context, vendorID uuid.UUID) ([]*models.AdminOrder, error) {
	return r.queryOrdersByColumn(ctx, "o.vendor_id", vendorID)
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

func (r *pgOrderRepo) ReplaceOrderVendor(ctx context.Context, orderID, newVendorID, newListingID uuid.UUID, newTotalAmount float64, newStatus string, newDetails json.RawMessage) error {
	now := time.Now().UTC()
	if strings.TrimSpace(newStatus) == "" {
		newStatus = "pending"
	}
	res, err := r.q().ExecContext(ctx, `
		UPDATE public.orders
		SET vendor_id = $1,
		    listing_id = $2,
		    total_amount = $3,
		    status = $4,
		    order_details = COALESCE($5, order_details),
		    updated_at = $6
		WHERE id = $7
	`, newVendorID, newListingID, newTotalAmount, newStatus, newDetails, now, orderID)
	if err != nil {
		return err
	}
	if affected, _ := res.RowsAffected(); affected == 0 {
		return ErrNotFound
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

		bookingTarget := toStatus
		if toStatus == "rejected" {
			// service_bookings_booking_status_check permits:
			// ('requested', 'confirmed', 'rescheduled', 'in_service', 'completed', 'cancelled', 'no_show').
			// Declining a booking marks orders.status='rejected' and service_bookings.booking_status='cancelled'.
			bookingTarget = "cancelled"
		}

		res, err := tx.ExecContext(ctx, `
			UPDATE public.service_bookings
			SET booking_status = $2, updated_at = $3
			WHERE id = $1 AND booking_status = $4
		`, bookingID, bookingTarget, now, fromStatus)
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

		// Synchronize parent order status strictly using supported orders_status_check values.
		if toStatus == "confirmed" || toStatus == "in_service" || toStatus == "completed" || toStatus == "cancelled" || toStatus == "rejected" {
			if _, err := tx.ExecContext(ctx, `UPDATE public.orders SET status = $2, updated_at = $3 WHERE id = $1`, orderID, toStatus, now); err != nil {
				return fmt.Errorf("failed to sync parent order status on booking transition: %w", err)
			}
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

func (r *pgOrderRepo) ListSubOrdersByMasterOrderID(ctx context.Context, masterOrderID uuid.UUID) ([]*models.AdminOrder, error) {
	return r.queryOrdersByColumn(ctx, "o.master_order_id", masterOrderID)
}

func (r *pgOrderRepo) ListExpiredReservedOrders(ctx context.Context, now time.Time) ([]*models.AdminOrder, error) {
	query := `
		SELECT o.id, o.customer_id, o.vendor_id, o.listing_id, o.status,
		       COALESCE(o.stock_state, 'none'), o.master_order_id,
		       o.payment_expires_at, o.vendor_response_due_at,
		       COALESCE(mo.payment_status, 'pending')
		FROM public.orders o
		LEFT JOIN public.master_orders mo ON mo.id = o.master_order_id
		WHERE o.stock_state = 'reserved'
		  AND o.status = 'pending'
		  AND (
			(o.payment_expires_at IS NOT NULL AND o.payment_expires_at <= $1 AND COALESCE(mo.payment_status, 'pending') IN ('pending', 'failed'))
			OR
			(o.vendor_response_due_at IS NOT NULL AND o.vendor_response_due_at <= $1)
		  )
		ORDER BY o.created_at ASC
	`
	rows, err := r.q().QueryContext(ctx, query, now.UTC())
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []*models.AdminOrder
	for rows.Next() {
		o := &models.AdminOrder{}
		var payStatus string
		if err := rows.Scan(
			&o.ID, &o.CustomerID, &o.VendorID, &o.ListingID, &o.Status,
			&o.StockState, &o.MasterOrderID,
			&o.PaymentExpiresAt, &o.VendorResponseDueAt,
			&payStatus,
		); err != nil {
			return nil, err
		}
		o.PaymentStatus = payStatus
		out = append(out, o)
	}
	return out, rows.Err()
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

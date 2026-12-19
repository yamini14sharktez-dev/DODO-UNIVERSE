package database

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"sort"
	"strings"
	"time"

	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
)

type pgInventoryRepo struct {
	db *sql.DB
	tx *sql.Tx
}

func (p *PostgresStore) Inventory() InventoryRepository {
	return &pgInventoryRepo{db: p.db, tx: p.tx}
}

func (r *pgInventoryRepo) q() queryExec {
	return getExec(r.db, r.tx)
}

// AppendLedgerEntry inserts an immutable movement record into public.inventory_ledger.
// When idempotency_key is provided and already recorded for the same (listing_id, change_type),
// the conflict is ignored idempotently without duplicating history.
func (r *pgInventoryRepo) AppendLedgerEntry(ctx context.Context, entry *models.InventoryLedgerEntry) error {
	if entry == nil {
		return fmt.Errorf("ledger entry cannot be nil")
	}
	if entry.ListingID == uuid.Nil {
		return fmt.Errorf("ledger entry listing_id is required")
	}
	if entry.VendorID == uuid.Nil {
		return fmt.Errorf("ledger entry vendor_id is required")
	}
	if !models.IsValidStockTrackingMode(entry.StockTrackingMode) {
		return fmt.Errorf("invalid stock_tracking_mode %q", entry.StockTrackingMode)
	}
	if entry.ID == uuid.Nil {
		entry.ID = uuid.New()
	}
	if entry.CreatedAt.IsZero() {
		entry.CreatedAt = time.Now().UTC()
	}
	unit := strings.TrimSpace(entry.Unit)
	if unit == "" {
		unit = "unit"
	}
	meta := entry.Metadata
	if len(meta) == 0 {
		meta = json.RawMessage(`{}`)
	}

	var idemKey sql.NullString
	if trimmed := strings.TrimSpace(entry.IdempotencyKey); trimmed != "" {
		idemKey = sql.NullString{String: trimmed, Valid: true}
	}

	query := `
		INSERT INTO public.inventory_ledger (
			id, listing_id, vendor_id, order_id, master_order_id, rental_reservation_id,
			actor_type, actor_id, change_type, stock_tracking_mode, unit,
			delta_available, delta_reserved, available_before, available_after,
			reserved_before, reserved_after, reason, idempotency_key, metadata, created_at
		) VALUES (
			$1, $2, $3, $4, $5, $6,
			$7, $8, $9, $10, $11,
			$12, $13, $14, $15,
			$16, $17, $18, $19, $20, $21
		)
		ON CONFLICT (listing_id, change_type, idempotency_key)
		WHERE idempotency_key IS NOT NULL
		DO NOTHING
	`
	_, err := r.q().ExecContext(ctx, query,
		entry.ID, entry.ListingID, entry.VendorID, entry.OrderID, entry.MasterOrderID, entry.RentalReservationID,
		entry.ActorType, entry.ActorID, entry.ChangeType, entry.StockTrackingMode, unit,
		entry.DeltaAvailable, entry.DeltaReserved, entry.AvailableBefore, entry.AvailableAfter,
		entry.ReservedBefore, entry.ReservedAfter, entry.Reason, idemKey, meta, entry.CreatedAt,
	)
	if err != nil {
		return fmt.Errorf("failed to append inventory ledger entry: %w", err)
	}
	return nil
}

// ListLedgerEntries returns newest-first ledger entries for a listing.
func (r *pgInventoryRepo) ListLedgerEntries(ctx context.Context, listingID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error) {
	if limit <= 0 || limit > 200 {
		limit = 50
	}
	if offset < 0 {
		offset = 0
	}

	query := `
		SELECT id, listing_id, vendor_id, order_id, master_order_id, rental_reservation_id,
		       actor_type, actor_id, change_type, stock_tracking_mode, unit,
		       delta_available, delta_reserved, available_before, available_after,
		       reserved_before, reserved_after, COALESCE(reason, ''), COALESCE(idempotency_key, ''),
		       COALESCE(metadata, '{}'::jsonb), created_at
		FROM public.inventory_ledger
		WHERE listing_id = $1
		ORDER BY created_at DESC, id DESC
		LIMIT $2 OFFSET $3
	`
	rows, err := r.q().QueryContext(ctx, query, listingID, limit, offset)
	if err != nil {
		return nil, fmt.Errorf("failed to list inventory ledger entries: %w", err)
	}
	defer rows.Close()

	entries := make([]*models.InventoryLedgerEntry, 0)
	for rows.Next() {
		e := &models.InventoryLedgerEntry{}
		var availBefore, availAfter sql.NullFloat64
		var metaBytes []byte
		if err := rows.Scan(
			&e.ID, &e.ListingID, &e.VendorID, &e.OrderID, &e.MasterOrderID, &e.RentalReservationID,
			&e.ActorType, &e.ActorID, &e.ChangeType, &e.StockTrackingMode, &e.Unit,
			&e.DeltaAvailable, &e.DeltaReserved, &availBefore, &availAfter,
			&e.ReservedBefore, &e.ReservedAfter, &e.Reason, &e.IdempotencyKey,
			&metaBytes, &e.CreatedAt,
		); err != nil {
			return nil, fmt.Errorf("failed to scan ledger entry: %w", err)
		}
		if availBefore.Valid {
			v := availBefore.Float64
			e.AvailableBefore = &v
		}
		if availAfter.Valid {
			v := availAfter.Float64
			e.AvailableAfter = &v
		}
		e.Metadata = json.RawMessage(metaBytes)
		entries = append(entries, e)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("error iterating ledger entries: %w", err)
	}
	return entries, nil
}

// AuditInventoryData performs a strictly read-only inspection of listings (active + soft-deleted),
// constraints, historical orders, bookings, rental reservations, and ledger counts.
func (r *pgInventoryRepo) AuditInventoryData(ctx context.Context) (*models.InventoryDataAuditReport, error) {
	if r.db == nil {
		return nil, fmt.Errorf("postgres db pool is required for inventory audit")
	}

	tx, err := r.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, fmt.Errorf("failed to start read-only audit transaction: %w", err)
	}
	defer func() { _ = tx.Rollback() }()

	report := &models.InventoryDataAuditReport{
		GeneratedAt:    time.Now().UTC(),
		ListingGroups:  make([]models.ListingAuditGroup, 0),
		Listings:       make([]models.ListingAuditSnapshot, 0),
		Constraints:    make([]models.ConstraintStatus, 0),
		OrderBreakdown: make([]models.OrderAuditBreakdown, 0),
	}

	// 1. Listing totals (active vs soft-deleted)
	if err := tx.QueryRowContext(ctx, `
		SELECT
			COUNT(*),
			COUNT(*) FILTER (WHERE deleted_at IS NULL),
			COUNT(*) FILTER (WHERE deleted_at IS NOT NULL)
		FROM public.product_listings
	`).Scan(&report.TotalListings, &report.ActiveListings, &report.SoftDeletedListings); err != nil {
		return nil, fmt.Errorf("failed to count product_listings: %w", err)
	}

	// 2. Grouped integrity breakdown across active + soft-deleted + all types
	groupRows, err := tx.QueryContext(ctx, `
		SELECT
			(deleted_at IS NOT NULL) AS is_deleted,
			COALESCE(listing_type, '<null>'),
			COALESCE(stock_tracking_mode, '<null>'),
			COALESCE(pricing_unit, '<null>'),
			COALESCE(approval_status, '<null>'),
			COUNT(*),
			COUNT(*) FILTER (WHERE available_stock < 0),
			COUNT(*) FILTER (WHERE available_stock IS NULL),
			COUNT(*) FILTER (WHERE available_stock = 0),
			COUNT(*) FILTER (WHERE min_order_quantity IS NULL OR min_order_quantity <= 0),
			COUNT(*) FILTER (WHERE max_order_quantity IS NOT NULL AND max_order_quantity = 0),
			COUNT(*) FILTER (WHERE max_order_quantity IS NOT NULL AND min_order_quantity IS NOT NULL AND max_order_quantity > 0 AND max_order_quantity < min_order_quantity),
			COUNT(*) FILTER (WHERE unit_price < 0 OR final_price < 0),
			COUNT(*) FILTER (WHERE reserved_stock < 0),
			COUNT(*) FILTER (WHERE quantity_step <= 0),
			COUNT(*) FILTER (WHERE low_stock_threshold IS NOT NULL AND low_stock_threshold < 0)
		FROM public.product_listings
		GROUP BY 1, 2, 3, 4, 5
		ORDER BY 1, 2, 3, 4, 5
	`)
	if err != nil {
		return nil, fmt.Errorf("failed to query product_listings groups: %w", err)
	}
	for groupRows.Next() {
		var g models.ListingAuditGroup
		if err := groupRows.Scan(
			&g.IsDeleted, &g.ListingType, &g.StockTrackingMode, &g.PricingUnit, &g.ApprovalStatus,
			&g.Count, &g.NegativeStock, &g.NullStock, &g.ZeroStock, &g.InvalidMOQ,
			&g.ZeroMaxOrderQty, &g.MaxLessThanMOQ, &g.NegativePrice,
			&g.NegativeReserved, &g.InvalidStep, &g.InvalidThreshold,
		); err != nil {
			groupRows.Close()
			return nil, fmt.Errorf("failed to scan listing group: %w", err)
		}
		report.ListingGroups = append(report.ListingGroups, g)
	}
	groupRows.Close()

	// 3. Per-listing baseline snapshots (preserving before/after comparison evidence)
	listRows, err := tx.QueryContext(ctx, `
		SELECT id, vendor_id, COALESCE(title, ''), COALESCE(listing_type, ''),
		       COALESCE(stock_tracking_mode, ''), COALESCE(pricing_unit, ''),
		       COALESCE(approval_status, ''), is_active, (deleted_at IS NOT NULL),
		       unit_price, min_order_quantity, max_order_quantity, available_stock,
		       COALESCE(reserved_stock, 0), low_stock_threshold, COALESCE(quantity_step, 1),
		       COALESCE(stock_version, 1), deleted_at
		FROM public.product_listings
		ORDER BY deleted_at NULLS FIRST, created_at ASC, id ASC
	`)
	if err != nil {
		return nil, fmt.Errorf("failed to query listing snapshots: %w", err)
	}
	for listRows.Next() {
		var s models.ListingAuditSnapshot
		var maxOrd, avail, lowThresh sql.NullFloat64
		var delAt sql.NullTime
		if err := listRows.Scan(
			&s.ID, &s.VendorID, &s.Title, &s.ListingType,
			&s.StockTrackingMode, &s.PricingUnit, &s.ApprovalStatus,
			&s.IsActive, &s.IsDeleted, &s.UnitPrice, &s.MinOrderQuantity,
			&maxOrd, &avail, &s.ReservedStock, &lowThresh, &s.QuantityStep,
			&s.StockVersion, &delAt,
		); err != nil {
			listRows.Close()
			return nil, fmt.Errorf("failed to scan listing snapshot: %w", err)
		}
		if maxOrd.Valid {
			v := maxOrd.Float64
			s.MaxOrderQuantity = &v
		}
		if avail.Valid {
			v := avail.Float64
			s.AvailableStock = &v
		}
		if lowThresh.Valid {
			v := lowThresh.Float64
			s.LowStockThreshold = &v
		}
		if delAt.Valid {
			t := delAt.Time
			s.DeletedAt = &t
		}
		report.Listings = append(report.Listings, s)
	}
	listRows.Close()

	// 4. Constraint definitions & validation status
	conRows, err := tx.QueryContext(ctx, `
		SELECT c.conrelid::regclass::text, c.conname, c.convalidated, pg_get_constraintdef(c.oid)
		FROM pg_constraint c
		WHERE c.contype = 'c'
		  AND c.conrelid IN (
			'public.product_listings'::regclass,
			'public.orders'::regclass,
			'public.inventory_ledger'::regclass,
			'public.rental_reservations'::regclass
		  )
		ORDER BY 1, 2
	`)
	if err != nil {
		return nil, fmt.Errorf("failed to inspect constraints: %w", err)
	}
	for conRows.Next() {
		var cs models.ConstraintStatus
		if err := conRows.Scan(&cs.TableName, &cs.Name, &cs.Validated, &cs.Definition); err != nil {
			conRows.Close()
			return nil, fmt.Errorf("failed to scan constraint status: %w", err)
		}
		report.Constraints = append(report.Constraints, cs)
	}
	conRows.Close()

	// 5. Orders, master_orders, bookings, rental_reservations, ledger counts
	_ = tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM public.orders`).Scan(&report.TotalOrders)
	_ = tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM public.master_orders`).Scan(&report.TotalMasterOrders)
	_ = tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM public.service_bookings`).Scan(&report.TotalServiceBookings)
	_ = tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM public.rental_reservations`).Scan(&report.TotalRentalReservations)
	_ = tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM public.inventory_ledger`).Scan(&report.TotalInventoryLedgerEntries)
	_ = tx.QueryRowContext(ctx, `
		SELECT COUNT(*)
		FROM public.orders o
		LEFT JOIN public.product_listings p ON p.id = o.listing_id
		WHERE o.listing_id IS NOT NULL AND p.id IS NULL
	`).Scan(&report.OrphanOrderListings)
	_ = tx.QueryRowContext(ctx, `
		SELECT COUNT(*)
		FROM public.orders o
		JOIN public.product_listings p ON p.id = o.listing_id
		WHERE p.deleted_at IS NOT NULL
	`).Scan(&report.OrdersOnSoftDeletedListings)

	ordRows, err := tx.QueryContext(ctx, `
		SELECT
			COALESCE(status, '<null>'),
			COALESCE(stock_state, '<null>'),
			COUNT(*),
			COUNT(*) FILTER (WHERE listing_id IS NOT NULL),
			COUNT(*) FILTER (WHERE listing_id IS NULL)
		FROM public.orders
		GROUP BY 1, 2
		ORDER BY 1, 2
	`)
	if err != nil {
		return nil, fmt.Errorf("failed to query orders breakdown: %w", err)
	}
	for ordRows.Next() {
		var ob models.OrderAuditBreakdown
		if err := ordRows.Scan(&ob.Status, &ob.StockState, &ob.Count, &ob.WithListing, &ob.WithoutListing); err != nil {
			ordRows.Close()
			return nil, fmt.Errorf("failed to scan order breakdown: %w", err)
		}
		report.OrderBreakdown = append(report.OrderBreakdown, ob)
	}
	ordRows.Close()

	return report, nil
}

func (r *pgInventoryRepo) withTxRepo(ctx context.Context, fn func(txRepo *pgInventoryRepo) error) error {
	if r.tx != nil {
		return fn(r)
	}
	if r.db == nil {
		return fmt.Errorf("postgres db pool is not initialized")
	}
	return (&PostgresStore{db: r.db}).WithTx(ctx, func(s Store) error {
		return fn(&pgInventoryRepo{db: r.db, tx: s.(*PostgresStore).tx})
	})
}

func (r *pgInventoryRepo) ListVendorLedgerEntries(ctx context.Context, vendorID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error) {
	if limit <= 0 || limit > 200 {
		limit = 50
	}
	if offset < 0 {
		offset = 0
	}
	query := `
		SELECT id, listing_id, vendor_id, order_id, master_order_id, rental_reservation_id,
		       actor_type, actor_id, change_type, stock_tracking_mode, unit,
		       delta_available, delta_reserved, available_before, available_after,
		       reserved_before, reserved_after, COALESCE(reason, ''), COALESCE(idempotency_key, ''),
		       COALESCE(metadata, '{}'::jsonb), created_at
		FROM public.inventory_ledger
		WHERE vendor_id = $1
		ORDER BY created_at DESC, id DESC
		LIMIT $2 OFFSET $3
	`
	rows, err := r.q().QueryContext(ctx, query, vendorID, limit, offset)
	if err != nil {
		return nil, fmt.Errorf("failed to list vendor inventory ledger: %w", err)
	}
	defer rows.Close()

	var out []*models.InventoryLedgerEntry
	for rows.Next() {
		e := &models.InventoryLedgerEntry{}
		var availBefore, availAfter sql.NullFloat64
		var metaBytes []byte
		if err := rows.Scan(
			&e.ID, &e.ListingID, &e.VendorID, &e.OrderID, &e.MasterOrderID, &e.RentalReservationID,
			&e.ActorType, &e.ActorID, &e.ChangeType, &e.StockTrackingMode, &e.Unit,
			&e.DeltaAvailable, &e.DeltaReserved, &availBefore, &availAfter,
			&e.ReservedBefore, &e.ReservedAfter, &e.Reason, &e.IdempotencyKey,
			&metaBytes, &e.CreatedAt,
		); err != nil {
			return nil, fmt.Errorf("failed to scan vendor ledger entry: %w", err)
		}
		if availBefore.Valid {
			v := availBefore.Float64
			e.AvailableBefore = &v
		}
		if availAfter.Valid {
			v := availAfter.Float64
			e.AvailableAfter = &v
		}
		e.Metadata = json.RawMessage(metaBytes)
		out = append(out, e)
	}
	return out, rows.Err()
}

func (r *pgInventoryRepo) GetSystemSettingJSON(ctx context.Context, key string) (json.RawMessage, error) {
	var raw []byte
	err := r.q().QueryRowContext(ctx, `SELECT value::text FROM public.system_settings WHERE key = $1`, key).Scan(&raw)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	return json.RawMessage(raw), nil
}

func (r *pgInventoryRepo) loadLowStockPolicy(ctx context.Context) *models.LowStockDefaultsPolicy {
	raw, err := r.GetSystemSettingJSON(ctx, "low_stock_defaults_by_unit")
	if err != nil || len(raw) == 0 {
		return nil
	}
	p := models.DefaultLowStockPolicy()
	if err := json.Unmarshal(raw, &p); err != nil {
		return nil
	}
	return &p
}

func lockListingForUpdate(ctx context.Context, tx *sql.Tx, listingID uuid.UUID) (*models.ProductListing, error) {
	query := `
		SELECT id, vendor_id, category_id, title, listing_type, pricing_unit,
		       min_order_quantity, max_order_quantity, available_stock,
		       COALESCE(stock_tracking_mode, ''), COALESCE(reserved_stock, 0),
		       low_stock_threshold, COALESCE(quantity_step, 1.00), COALESCE(stock_version, 1),
		       is_active, approval_status
		FROM public.product_listings
		WHERE id = $1 AND deleted_at IS NULL
		FOR UPDATE
	`
	pl := &models.ProductListing{}
	var maxOrd, avail, thresh sql.NullFloat64
	if err := tx.QueryRowContext(ctx, query, listingID).Scan(
		&pl.ID, &pl.VendorID, &pl.CategoryID, &pl.Title, &pl.ListingType, &pl.PricingUnit,
		&pl.MinOrderQuantity, &maxOrd, &avail,
		&pl.StockTrackingMode, &pl.ReservedStock,
		&thresh, &pl.QuantityStep, &pl.StockVersion,
		&pl.IsActive, &pl.ApprovalStatus,
	); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	if maxOrd.Valid {
		v := maxOrd.Float64
		pl.MaxOrderQuantity = &v
	}
	if avail.Valid {
		v := avail.Float64
		pl.AvailableStock = &v
	}
	if thresh.Valid {
		v := thresh.Float64
		pl.LowStockThreshold = &v
	}
	pl.StockTrackingMode = models.EffectiveStockTrackingMode(pl)
	return pl, nil
}

// AdjustListingStock atomically modifies available_stock / tracking mode / threshold / quantity_step
// under SELECT ... FOR UPDATE without overwriting reserved_stock from concurrent orders.
func (r *pgInventoryRepo) AdjustListingStock(ctx context.Context, params AdjustListingStockParams) (*models.ProductListing, error) {
	var updatedID uuid.UUID
	err := r.withTxRepo(ctx, func(txRepo *pgInventoryRepo) error {
		pl, err := lockListingForUpdate(ctx, txRepo.tx, params.ListingID)
		if err != nil {
			return err
		}
		if strings.EqualFold(params.ActorType, "vendor") && pl.VendorID != params.ActorID {
			return ErrUnauthorizedStockAccess
		}
		if params.ExpectedVersion != nil && *params.ExpectedVersion > 0 && pl.StockVersion != *params.ExpectedVersion {
			return ErrStockVersionConflict
		}

		var availBefore *float64
		if pl.AvailableStock != nil {
			v := *pl.AvailableStock
			availBefore = &v
		}
		reservedBefore := pl.ReservedStock

		newMode := pl.StockTrackingMode
		if strings.TrimSpace(params.StockTrackingMode) != "" {
			reqMode := strings.ToLower(strings.TrimSpace(params.StockTrackingMode))
			if !models.IsValidStockTrackingMode(reqMode) {
				return ErrInvalidTrackingMode
			}
			lt := strings.ToLower(strings.TrimSpace(pl.ListingType))
			if (lt == "appointment_booking" || lt == "bookable_service" || lt == "direct_enquiry" || lt == "custom_quote") && reqMode != models.StockModeUntracked {
				return ErrInvalidTrackingMode
			}
			newMode = reqMode
		}

		newAvail := pl.AvailableStock
		modeOp := strings.ToLower(strings.TrimSpace(params.Mode))
		if modeOp == "" {
			if params.AvailableStock != nil {
				modeOp = "set_available"
			} else if params.Delta != 0 {
				modeOp = "delta"
			} else {
				modeOp = "config_only"
			}
		}

		switch modeOp {
		case "delta":
			base := 0.0
			if newAvail != nil {
				base = *newAvail
			}
			next := math.Round((base+params.Delta)*100) / 100
			if next < 0 {
				return ErrNegativeStock
			}
			newAvail = &next
		case "set_available":
			if params.AvailableStock == nil {
				return fmt.Errorf("available_stock is required for set_available mode")
			}
			if *params.AvailableStock < 0 {
				return ErrNegativeStock
			}
			next := math.Round((*params.AvailableStock)*100) / 100
			newAvail = &next
		case "config_only":
			// Only updates mode / threshold / step
		default:
			return fmt.Errorf("unsupported adjustment mode %q", params.Mode)
		}

		newThresh := pl.LowStockThreshold
		if params.ClearLowStockThreshold {
			newThresh = nil
		} else if params.LowStockThreshold != nil {
			if *params.LowStockThreshold < 0 {
				return fmt.Errorf("low_stock_threshold cannot be negative")
			}
			v := math.Round((*params.LowStockThreshold)*100) / 100
			newThresh = &v
		}

		newStep := pl.QuantityStep
		if params.QuantityStep != nil {
			if *params.QuantityStep <= 0 {
				return fmt.Errorf("quantity_step must be greater than zero")
			}
			newStep = math.Round((*params.QuantityStep)*100) / 100
		}

		_, err = txRepo.tx.ExecContext(ctx, `
			UPDATE public.product_listings
			SET available_stock = $2,
			    stock_tracking_mode = $3,
			    low_stock_threshold = $4,
			    quantity_step = $5,
			    stock_version = stock_version + 1,
			    updated_at = NOW()
			WHERE id = $1 AND deleted_at IS NULL
		`, pl.ID, newAvail, newMode, newThresh, newStep)
		if err != nil {
			return fmt.Errorf("failed to update listing inventory: %w", err)
		}

		deltaAvail := 0.0
		if newAvail != nil {
			if availBefore != nil {
				deltaAvail = math.Round((*newAvail-*availBefore)*100) / 100
			} else {
				deltaAvail = *newAvail
			}
		}
		changeType := models.LedgerChangeVendorAdjust
		if strings.EqualFold(params.ActorType, "admin") {
			changeType = models.LedgerChangeAdminAdjust
		} else if availBefore == nil && newAvail != nil {
			changeType = models.LedgerChangeInitialSet
		}
		reason := strings.TrimSpace(params.Reason)
		if reason == "" {
			reason = fmt.Sprintf("Stock adjustment (%s)", modeOp)
		}
		metaBytes, _ := json.Marshal(map[string]interface{}{
			"mode":          modeOp,
			"new_version":   pl.StockVersion + 1,
			"old_mode":      pl.StockTrackingMode,
			"new_mode":      newMode,
			"quantity_step": newStep,
		})

		var actorPtr *uuid.UUID
		if params.ActorID != uuid.Nil {
			a := params.ActorID
			actorPtr = &a
		}
		if err := txRepo.AppendLedgerEntry(ctx, &models.InventoryLedgerEntry{
			ListingID:         pl.ID,
			VendorID:          pl.VendorID,
			ActorType:         strings.ToLower(strings.TrimSpace(params.ActorType)),
			ActorID:           actorPtr,
			ChangeType:        changeType,
			StockTrackingMode: newMode,
			Unit:              pl.PricingUnit,
			DeltaAvailable:    deltaAvail,
			DeltaReserved:     0,
			AvailableBefore:   availBefore,
			AvailableAfter:    newAvail,
			ReservedBefore:    reservedBefore,
			ReservedAfter:     reservedBefore,
			Reason:            reason,
			IdempotencyKey:    params.IdempotencyKey,
			Metadata:          metaBytes,
		}); err != nil {
			return err
		}

		updatedID = pl.ID
		return nil
	})
	if err != nil {
		return nil, err
	}
	return (&PostgresStore{db: r.db, tx: r.tx}).Admin().GetListing(ctx, updatedID)
}

func (r *pgInventoryRepo) ReserveOrderStock(ctx context.Context, items []StockReservationItem) ([]StockReservationOutcome, error) {
	if len(items) == 0 {
		return nil, nil
	}

	var outcomes []StockReservationOutcome
	err := r.withTxRepo(ctx, func(txRepo *pgInventoryRepo) error {
		policy := txRepo.loadLowStockPolicy(ctx)

		// Lock unique listing rows in deterministic UUID order to prevent deadlocks.
		uniqueIDs := make([]uuid.UUID, 0, len(items))
		seen := make(map[uuid.UUID]bool, len(items))
		for _, it := range items {
			if it.ListingID != uuid.Nil && !seen[it.ListingID] {
				seen[it.ListingID] = true
				uniqueIDs = append(uniqueIDs, it.ListingID)
			}
		}
		sort.Slice(uniqueIDs, func(i, j int) bool { return uniqueIDs[i].String() < uniqueIDs[j].String() })

		locked := make(map[uuid.UUID]*models.ProductListing, len(uniqueIDs))
		for _, lid := range uniqueIDs {
			pl, lerr := lockListingForUpdate(ctx, txRepo.tx, lid)
			if lerr != nil {
				return lerr
			}
			locked[lid] = pl
		}

		outcomes = make([]StockReservationOutcome, 0, len(items))
		for _, it := range items {
			pl := locked[it.ListingID]
			if pl == nil {
				return ErrNotFound
			}
			mode := models.EffectiveStockTrackingMode(pl)

			switch mode {
			case models.StockModeUntracked:
				outcomes = append(outcomes, StockReservationOutcome{
					ListingID:         pl.ID,
					OrderID:           it.OrderID,
					StockTrackingMode: mode,
					StockState:        models.OrderStockStateNone,
				})
				continue

			case models.StockModeUnlimited:
				if err := models.ValidateListingQuantityRules(pl, it.Quantity); err != nil {
					return fmt.Errorf("%w: %v", ErrInvalidQuantityRule, err)
				}
				outcomes = append(outcomes, StockReservationOutcome{
					ListingID:         pl.ID,
					OrderID:           it.OrderID,
					StockTrackingMode: mode,
					StockState:        models.OrderStockStateNone,
				})
				continue
			}

			// StockModeTracked
			if err := models.ValidateListingQuantityRules(pl, it.Quantity); err != nil {
				return fmt.Errorf("%w: %v", ErrInvalidQuantityRule, err)
			}
			if pl.AvailableStock == nil {
				return ErrStockNotConfigured
			}

			isRentalWindow := strings.EqualFold(pl.ListingType, "rental") && it.RentalStartAt != nil && it.RentalEndAt != nil
			if isRentalWindow {
				var used float64
				if err := txRepo.tx.QueryRowContext(ctx, `
					SELECT COALESCE(SUM(units_reserved), 0)
					FROM public.rental_reservations
					WHERE listing_id = $1
					  AND status IN ('reserved', 'confirmed', 'active')
					  AND tstzrange(start_at, end_at, '[)') && tstzrange($2, $3, '[)')
				`, pl.ID, it.RentalStartAt.UTC(), it.RentalEndAt.UTC()).Scan(&used); err != nil {
					return fmt.Errorf("failed to check rental overlap capacity: %w", err)
				}
				remaining := math.Round((*pl.AvailableStock-used)*100) / 100
				if remaining < 0 {
					remaining = 0
				}
				if used+it.Quantity > *pl.AvailableStock+1e-9 {
					return &InsufficientStockError{Detail: InsufficientStockDetail{
						ListingID:    pl.ID,
						ListingTitle: pl.Title,
						RequestedQty: it.Quantity,
						AvailableQty: remaining,
						Unit:         pl.PricingUnit,
					}}
				}

				resID := uuid.New()
				if _, err := txRepo.tx.ExecContext(ctx, `
					INSERT INTO public.rental_reservations (
						id, listing_id, order_id, vendor_id, customer_id,
						units_reserved, start_at, end_at, status
					) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, 'reserved')
				`, resID, pl.ID, it.OrderID, pl.VendorID, it.CustomerID, it.Quantity, it.RentalStartAt.UTC(), it.RentalEndAt.UTC()); err != nil {
					return fmt.Errorf("failed to insert rental reservation: %w", err)
				}

				if _, err := txRepo.tx.ExecContext(ctx, `
					UPDATE public.orders
					SET stock_state = 'reserved', updated_at = NOW()
					WHERE id = $1
				`, it.OrderID); err != nil {
					return fmt.Errorf("failed to mark order stock_state reserved: %w", err)
				}

				metaBytes, _ := json.Marshal(map[string]interface{}{
					"units_reserved": it.Quantity,
					"start_at":       it.RentalStartAt.UTC().Format(time.RFC3339),
					"end_at":         it.RentalEndAt.UTC().Format(time.RFC3339),
				})
				custID := it.CustomerID
				availCopy := *pl.AvailableStock
				if err := txRepo.AppendLedgerEntry(ctx, &models.InventoryLedgerEntry{
					ListingID:           pl.ID,
					VendorID:            pl.VendorID,
					OrderID:             &it.OrderID,
					MasterOrderID:       it.MasterOrderID,
					RentalReservationID: &resID,
					ActorType:           "customer",
					ActorID:             &custID,
					ChangeType:          models.LedgerChangeRentalReserve,
					StockTrackingMode:   mode,
					Unit:                pl.PricingUnit,
					DeltaAvailable:      0,
					DeltaReserved:       0,
					AvailableBefore:     &availCopy,
					AvailableAfter:      &availCopy,
					ReservedBefore:      pl.ReservedStock,
					ReservedAfter:       pl.ReservedStock,
					Reason:              it.Reason,
					IdempotencyKey:      it.IdempotencyKey,
					Metadata:            metaBytes,
				}); err != nil {
					return err
				}

				outcomes = append(outcomes, StockReservationOutcome{
					ListingID:         pl.ID,
					OrderID:           it.OrderID,
					StockTrackingMode: mode,
					StockState:        models.OrderStockStateReserved,
					AvailableAfter:    &availCopy,
				})
				continue
			}

			// Finite product / installation goods reservation
			availBefore := *pl.AvailableStock
			if availBefore+1e-9 < it.Quantity {
				availSafe := availBefore
				if availSafe < 0 {
					availSafe = 0
				}
				return &InsufficientStockError{Detail: InsufficientStockDetail{
					ListingID:    pl.ID,
					ListingTitle: pl.Title,
					RequestedQty: it.Quantity,
					AvailableQty: availSafe,
					Unit:         pl.PricingUnit,
				}}
			}

			availAfter := math.Round((availBefore-it.Quantity)*100) / 100
			if availAfter < 0 && availAfter > -1e-6 {
				availAfter = 0
			}
			resBefore := pl.ReservedStock
			resAfter := math.Round((resBefore+it.Quantity)*100) / 100

			pl.AvailableStock = &availAfter
			pl.ReservedStock = resAfter
			pl.StockVersion++

			if _, err := txRepo.tx.ExecContext(ctx, `
				UPDATE public.product_listings
				SET available_stock = $2, reserved_stock = $3, stock_version = $4, updated_at = NOW()
				WHERE id = $1
			`, pl.ID, availAfter, resAfter, pl.StockVersion); err != nil {
				return fmt.Errorf("failed to reserve stock on listing: %w", err)
			}

			if _, err := txRepo.tx.ExecContext(ctx, `
				UPDATE public.orders
				SET stock_state = 'reserved', updated_at = NOW()
				WHERE id = $1
			`, it.OrderID); err != nil {
				return fmt.Errorf("failed to set order stock_state reserved: %w", err)
			}

			custID := it.CustomerID
			if err := txRepo.AppendLedgerEntry(ctx, &models.InventoryLedgerEntry{
				ListingID:         pl.ID,
				VendorID:          pl.VendorID,
				OrderID:           &it.OrderID,
				MasterOrderID:     it.MasterOrderID,
				ActorType:         "customer",
				ActorID:           &custID,
				ChangeType:        models.LedgerChangeOrderReserve,
				StockTrackingMode: mode,
				Unit:              pl.PricingUnit,
				DeltaAvailable:    -it.Quantity,
				DeltaReserved:     it.Quantity,
				AvailableBefore:   &availBefore,
				AvailableAfter:    &availAfter,
				ReservedBefore:    resBefore,
				ReservedAfter:     resAfter,
				Reason:            it.Reason,
				IdempotencyKey:    it.IdempotencyKey,
			}); err != nil {
				return err
			}

			thresh := models.ComputeEffectiveLowStockThreshold(mode, pl.ListingType, pl.PricingUnit, pl.MinOrderQuantity, &availAfter, pl.LowStockThreshold, policy)
			outCrossed := availBefore > 0 && availAfter <= 0
			lowCrossed := thresh > 0 && availBefore > thresh && availAfter <= thresh && availAfter > 0

			outcomes = append(outcomes, StockReservationOutcome{
				ListingID:          pl.ID,
				OrderID:            it.OrderID,
				StockTrackingMode:  mode,
				StockState:         models.OrderStockStateReserved,
				AvailableAfter:     &availAfter,
				LowStockCrossed:    lowCrossed,
				OutOfStockCrossed:  outCrossed,
				EffectiveThreshold: thresh,
			})
		}

		return nil
	})
	return outcomes, err
}

func (r *pgInventoryRepo) CommitOrderStock(ctx context.Context, orderID uuid.UUID, actorType string, actorID *uuid.UUID, idempotencyKey string) error {
	return r.withTxRepo(ctx, func(txRepo *pgInventoryRepo) error {
		var stockState string
		var masterOrderID sql.NullString
		err := txRepo.tx.QueryRowContext(ctx, `
			SELECT COALESCE(stock_state, 'none'), master_order_id::text
			FROM public.orders
			WHERE id = $1
			FOR UPDATE
		`, orderID).Scan(&stockState, &masterOrderID)
		if err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				return ErrNotFound
			}
			return err
		}
		if stockState != models.OrderStockStateReserved {
			return nil // Idempotent for none/committed/restored orders
		}

		var moPtr *uuid.UUID
		if masterOrderID.Valid {
			if parsed, perr := uuid.Parse(masterOrderID.String); perr == nil {
				moPtr = &parsed
			}
		}

		// Commit any reserved rental_reservations rows
		if _, err := txRepo.tx.ExecContext(ctx, `
			UPDATE public.rental_reservations
			SET status = 'confirmed', updated_at = NOW()
			WHERE order_id = $1 AND status = 'reserved'
		`, orderID); err != nil {
			return fmt.Errorf("failed to commit rental reservations for order %s: %w", orderID, err)
		}

		rows, err := txRepo.tx.QueryContext(ctx, `
			SELECT listing_id, vendor_id, unit, delta_reserved, stock_tracking_mode, rental_reservation_id
			FROM public.inventory_ledger
			WHERE order_id = $1 AND change_type IN ('order_reserve', 'rental_reserve')
			ORDER BY listing_id ASC, created_at ASC
		`, orderID)
		if err != nil {
			return err
		}
		type reserveRow struct {
			listingID uuid.UUID
			vendorID  uuid.UUID
			unit      string
			qty       float64
			mode      string
			rentalID  *uuid.UUID
		}
		var reservedItems []reserveRow
		for rows.Next() {
			var rr reserveRow
			if sErr := rows.Scan(&rr.listingID, &rr.vendorID, &rr.unit, &rr.qty, &rr.mode, &rr.rentalID); sErr != nil {
				rows.Close()
				return sErr
			}
			reservedItems = append(reservedItems, rr)
		}
		rows.Close()

		for _, rr := range reservedItems {
			pl, lerr := lockListingForUpdate(ctx, txRepo.tx, rr.listingID)
			if lerr != nil {
				if errors.Is(lerr, ErrNotFound) {
					continue
				}
				return lerr
			}
			resBefore := pl.ReservedStock
			if rr.rentalID != nil {
				var availCopy *float64
				if pl.AvailableStock != nil {
					v := *pl.AvailableStock
					availCopy = &v
				}
				if err := txRepo.AppendLedgerEntry(ctx, &models.InventoryLedgerEntry{
					ListingID:           pl.ID,
					VendorID:            pl.VendorID,
					OrderID:             &orderID,
					MasterOrderID:       moPtr,
					RentalReservationID: rr.rentalID,
					ActorType:           actorType,
					ActorID:             actorID,
					ChangeType:          models.LedgerChangeRentalCommit,
					StockTrackingMode:   rr.mode,
					Unit:                rr.unit,
					AvailableBefore:     availCopy,
					AvailableAfter:      availCopy,
					ReservedBefore:      resBefore,
					ReservedAfter:       resBefore,
					Reason:              "Rental booking confirmed",
					IdempotencyKey:      idempotencyKey,
				}); err != nil {
					return fmt.Errorf("failed to append rental commit ledger entry: %w", err)
				}
				continue
			}

			resAfter := math.Round((resBefore-rr.qty)*100) / 100
			if resAfter < 0 {
				resAfter = 0
			}
			deltaRes := resAfter - resBefore
			if _, err := txRepo.tx.ExecContext(ctx, `
				UPDATE public.product_listings
				SET reserved_stock = $2, stock_version = stock_version + 1, updated_at = NOW()
				WHERE id = $1
			`, pl.ID, resAfter); err != nil {
				return err
			}

			var availCopy *float64
			if pl.AvailableStock != nil {
				v := *pl.AvailableStock
				availCopy = &v
			}
			if err := txRepo.AppendLedgerEntry(ctx, &models.InventoryLedgerEntry{
				ListingID:         pl.ID,
				VendorID:          pl.VendorID,
				OrderID:           &orderID,
				MasterOrderID:     moPtr,
				ActorType:         actorType,
				ActorID:           actorID,
				ChangeType:        models.LedgerChangeOrderCommit,
				StockTrackingMode: rr.mode,
				Unit:              rr.unit,
				DeltaAvailable:    0,
				DeltaReserved:     deltaRes,
				AvailableBefore:   availCopy,
				AvailableAfter:    availCopy,
				ReservedBefore:    resBefore,
				ReservedAfter:     resAfter,
				Reason:            "Order reservation committed permanently",
				IdempotencyKey:    idempotencyKey,
			}); err != nil {
				return err
			}
		}

		_, err = txRepo.tx.ExecContext(ctx, `
			UPDATE public.orders
			SET stock_state = 'committed', updated_at = NOW()
			WHERE id = $1
		`, orderID)
		return err
	})
}

func (r *pgInventoryRepo) RestoreOrderStock(ctx context.Context, orderID uuid.UUID, actorType string, actorID *uuid.UUID, reason, changeType, idempotencyKey string) (bool, error) {
	restored := false
	err := r.withTxRepo(ctx, func(txRepo *pgInventoryRepo) error {
		var stockState string
		var masterOrderID sql.NullString
		err := txRepo.tx.QueryRowContext(ctx, `
			SELECT COALESCE(stock_state, 'none'), master_order_id::text
			FROM public.orders
			WHERE id = $1
			FOR UPDATE
		`, orderID).Scan(&stockState, &masterOrderID)
		if err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				return ErrNotFound
			}
			return err
		}
		if stockState != models.OrderStockStateReserved && stockState != models.OrderStockStateCommitted {
			return nil // Historical 'none', 'unlimited', 'untracked', or already 'restored' -> never restore twice
		}

		var moPtr *uuid.UUID
		if masterOrderID.Valid {
			if parsed, perr := uuid.Parse(masterOrderID.String); perr == nil {
				moPtr = &parsed
			}
		}

		rentalTargetStatus := "cancelled"
		if changeType == models.LedgerChangeOrderExpire {
			rentalTargetStatus = "expired"
		}
		if _, err := txRepo.tx.ExecContext(ctx, `
			UPDATE public.rental_reservations
			SET status = $2, updated_at = NOW()
			WHERE order_id = $1 AND status IN ('reserved', 'confirmed', 'active')
		`, orderID, rentalTargetStatus); err != nil {
			return fmt.Errorf("failed to restore rental reservations for order %s: %w", orderID, err)
		}

		rows, err := txRepo.tx.QueryContext(ctx, `
			SELECT listing_id, vendor_id, unit, delta_reserved, stock_tracking_mode, rental_reservation_id
			FROM public.inventory_ledger
			WHERE order_id = $1 AND change_type IN ('order_reserve', 'rental_reserve')
			ORDER BY listing_id ASC, created_at ASC
		`, orderID)
		if err != nil {
			return err
		}
		type reserveRow struct {
			listingID uuid.UUID
			vendorID  uuid.UUID
			unit      string
			qty       float64
			mode      string
			rentalID  *uuid.UUID
		}
		var items []reserveRow
		for rows.Next() {
			var rr reserveRow
			if sErr := rows.Scan(&rr.listingID, &rr.vendorID, &rr.unit, &rr.qty, &rr.mode, &rr.rentalID); sErr != nil {
				rows.Close()
				return sErr
			}
			items = append(items, rr)
		}
		rows.Close()

		if changeType == "" {
			changeType = models.LedgerChangeOrderRestore
		}

		for _, rr := range items {
			pl, lerr := lockListingForUpdate(ctx, txRepo.tx, rr.listingID)
			if lerr != nil {
				if errors.Is(lerr, ErrNotFound) {
					continue
				}
				return lerr
			}

			if rr.rentalID != nil {
				var availCopy *float64
				if pl.AvailableStock != nil {
					v := *pl.AvailableStock
					availCopy = &v
				}
				if err := txRepo.AppendLedgerEntry(ctx, &models.InventoryLedgerEntry{
					ListingID:           pl.ID,
					VendorID:            pl.VendorID,
					OrderID:             &orderID,
					MasterOrderID:       moPtr,
					RentalReservationID: rr.rentalID,
					ActorType:           actorType,
					ActorID:             actorID,
					ChangeType:          models.LedgerChangeRentalRestore,
					StockTrackingMode:   rr.mode,
					Unit:                rr.unit,
					AvailableBefore:     availCopy,
					AvailableAfter:      availCopy,
					ReservedBefore:      pl.ReservedStock,
					ReservedAfter:       pl.ReservedStock,
					Reason:              reason,
					IdempotencyKey:      idempotencyKey,
				}); err != nil {
					return fmt.Errorf("failed to append rental restore ledger entry: %w", err)
				}
				continue
			}

			availBefore := 0.0
			if pl.AvailableStock != nil {
				availBefore = *pl.AvailableStock
			}
			availAfter := math.Round((availBefore+rr.qty)*100) / 100
			resBefore := pl.ReservedStock
			resAfter := resBefore
			deltaRes := 0.0
			if stockState == models.OrderStockStateReserved {
				resAfter = math.Round((resBefore-rr.qty)*100) / 100
				if resAfter < 0 {
					resAfter = 0
				}
				deltaRes = resAfter - resBefore
			}

			if _, err := txRepo.tx.ExecContext(ctx, `
				UPDATE public.product_listings
				SET available_stock = $2, reserved_stock = $3, stock_version = stock_version + 1, updated_at = NOW()
				WHERE id = $1
			`, pl.ID, availAfter, resAfter); err != nil {
				return err
			}

			if err := txRepo.AppendLedgerEntry(ctx, &models.InventoryLedgerEntry{
				ListingID:         pl.ID,
				VendorID:          pl.VendorID,
				OrderID:           &orderID,
				MasterOrderID:     moPtr,
				ActorType:         actorType,
				ActorID:           actorID,
				ChangeType:        changeType,
				StockTrackingMode: rr.mode,
				Unit:              rr.unit,
				DeltaAvailable:    rr.qty,
				DeltaReserved:     deltaRes,
				AvailableBefore:   &availBefore,
				AvailableAfter:    &availAfter,
				ReservedBefore:    resBefore,
				ReservedAfter:     resAfter,
				Reason:            reason,
				IdempotencyKey:    idempotencyKey,
			}); err != nil {
				return err
			}
		}

		if _, err := txRepo.tx.ExecContext(ctx, `
			UPDATE public.orders
			SET stock_state = 'restored', updated_at = NOW()
			WHERE id = $1
		`, orderID); err != nil {
			return err
		}
		restored = true
		return nil
	})
	return restored, err
}

func (r *pgInventoryRepo) GetRentalReservedUnits(ctx context.Context, listingID uuid.UUID, startAt, endAt time.Time) (float64, error) {
	var used float64
	err := r.q().QueryRowContext(ctx, `
		SELECT COALESCE(SUM(units_reserved), 0)
		FROM public.rental_reservations
		WHERE listing_id = $1
		  AND status IN ('reserved', 'confirmed', 'active')
		  AND tstzrange(start_at, end_at, '[)') && tstzrange($2, $3, '[)')
	`, listingID, startAt.UTC(), endAt.UTC()).Scan(&used)
	return used, err
}

func (r *pgInventoryRepo) CountBookingSlotUsage(ctx context.Context, listingID, vendorID uuid.UUID, serviceDate string, startAt, endAt time.Time) (int, int, error) {
	var slotCount, dailyCount int
	err := r.q().QueryRowContext(ctx, `
		SELECT
			COUNT(*) FILTER (WHERE tstzrange(sb.start_at, sb.end_at, '[)') && tstzrange($2, $3, '[)')),
			COUNT(*) FILTER (WHERE sb.service_date = $4::date)
		FROM public.service_bookings sb
		JOIN public.orders o ON o.id = sb.order_id
		WHERE sb.vendor_id = $1
		  AND sb.booking_status IN ('requested', 'confirmed', 'in_service', 'rescheduled')
		  AND ($5::uuid IS NULL OR o.listing_id = $5::uuid)
	`, vendorID, startAt.UTC(), endAt.UTC(), serviceDate, uuidNullIfNil(listingID)).Scan(&slotCount, &dailyCount)
	return slotCount, dailyCount, err
}

func uuidNullIfNil(id uuid.UUID) interface{} {
	if id == uuid.Nil {
		return nil
	}
	return id
}

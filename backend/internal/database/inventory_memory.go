package database

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"sort"
	"strings"
	"sync"
	"time"

	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
)

type memoryInventoryRepo struct {
	mu                 sync.RWMutex
	entries            []*models.InventoryLedgerEntry
	idemIdx            map[string]bool
	rentalReservations map[uuid.UUID]*models.RentalReservation
}

func newMemoryInventoryRepo() *memoryInventoryRepo {
	return &memoryInventoryRepo{
		entries:            make([]*models.InventoryLedgerEntry, 0),
		idemIdx:            make(map[string]bool),
		rentalReservations: make(map[uuid.UUID]*models.RentalReservation),
	}
}

var globalMemoryInventoryRepo = newMemoryInventoryRepo()

func (m *MemoryStore) Inventory() InventoryRepository {
	return globalMemoryInventoryRepo
}

func (t *memoryTxStore) Inventory() InventoryRepository {
	return globalMemoryInventoryRepo
}

func (r *memoryInventoryRepo) AppendLedgerEntry(_ context.Context, entry *models.InventoryLedgerEntry) error {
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

	r.mu.Lock()
	defer r.mu.Unlock()
	return r.appendLocked(entry)
}

func (r *memoryInventoryRepo) appendLocked(entry *models.InventoryLedgerEntry) error {
	if trimmed := strings.TrimSpace(entry.IdempotencyKey); trimmed != "" {
		key := entry.ListingID.String() + "|" + entry.ChangeType + "|" + trimmed
		if r.idemIdx[key] {
			return nil
		}
		r.idemIdx[key] = true
	}

	cp := *entry
	if cp.ID == uuid.Nil {
		cp.ID = uuid.New()
	}
	if cp.CreatedAt.IsZero() {
		cp.CreatedAt = time.Now().UTC()
	}
	r.entries = append(r.entries, &cp)
	return nil
}

func (r *memoryInventoryRepo) ListLedgerEntries(_ context.Context, listingID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error) {
	return r.filterLedger(limit, offset, func(e *models.InventoryLedgerEntry) bool {
		return e.ListingID == listingID
	}), nil
}

func (r *memoryInventoryRepo) ListVendorLedgerEntries(_ context.Context, vendorID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error) {
	return r.filterLedger(limit, offset, func(e *models.InventoryLedgerEntry) bool {
		return e.VendorID == vendorID
	}), nil
}

func (r *memoryInventoryRepo) filterLedger(limit, offset int, pred func(*models.InventoryLedgerEntry) bool) []*models.InventoryLedgerEntry {
	if limit <= 0 || limit > 200 {
		limit = 50
	}
	if offset < 0 {
		offset = 0
	}
	r.mu.RLock()
	defer r.mu.RUnlock()

	matched := make([]*models.InventoryLedgerEntry, 0)
	for _, e := range r.entries {
		if pred(e) {
			cp := *e
			matched = append(matched, &cp)
		}
	}
	sort.Slice(matched, func(i, j int) bool {
		return matched[i].CreatedAt.After(matched[j].CreatedAt)
	})
	if offset >= len(matched) {
		return []*models.InventoryLedgerEntry{}
	}
	end := offset + limit
	if end > len(matched) {
		end = len(matched)
	}
	return matched[offset:end]
}

func (r *memoryInventoryRepo) GetSystemSettingJSON(_ context.Context, key string) (json.RawMessage, error) {
	if globalMemAdmin == nil {
		return nil, ErrNotFound
	}
	globalMemAdmin.mu.RLock()
	defer globalMemAdmin.mu.RUnlock()
	s, ok := globalMemAdmin.settings[key]
	if !ok || s == nil {
		return nil, ErrNotFound
	}
	if raw, ok := s.(json.RawMessage); ok {
		return raw, nil
	}
	b, err := json.Marshal(s)
	if err != nil {
		return nil, err
	}
	return json.RawMessage(b), nil
}

func (r *memoryInventoryRepo) lookupListingLocked(listingID uuid.UUID) (*models.ProductListing, error) {
	if globalMemAdmin != nil {
		if l, ok := globalMemAdmin.listings[listingID]; ok && l != nil && l.DeletedAt == nil {
			return l, nil
		}
	}
	if memVendor != nil {
		memVendor.mu.RLock()
		l, ok := memVendor.listings[listingID]
		memVendor.mu.RUnlock()
		if ok && l != nil && l.DeletedAt == nil {
			return l, nil
		}
	}
	return nil, ErrNotFound
}

func syncListingMirrorsLocked(l *models.ProductListing) {
	if l == nil {
		return
	}
	if globalMemAdmin != nil {
		globalMemAdmin.listings[l.ID] = l
	}
	if memVendor != nil {
		memVendor.mu.Lock()
		memVendor.listings[l.ID] = l
		memVendor.mu.Unlock()
	}
}

func (r *memoryInventoryRepo) AdjustListingStock(_ context.Context, params AdjustListingStockParams) (*models.ProductListing, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if globalMemAdmin != nil {
		globalMemAdmin.mu.Lock()
		defer globalMemAdmin.mu.Unlock()
	}

	pl, err := r.lookupListingLocked(params.ListingID)
	if err != nil {
		return nil, err
	}
	if strings.EqualFold(params.ActorType, "vendor") && pl.VendorID != params.ActorID {
		return nil, ErrUnauthorizedStockAccess
	}
	if params.ExpectedVersion != nil && *params.ExpectedVersion > 0 && pl.StockVersion != *params.ExpectedVersion {
		return nil, ErrStockVersionConflict
	}

	var availBefore *float64
	if pl.AvailableStock != nil {
		v := *pl.AvailableStock
		availBefore = &v
	}
	reservedBefore := pl.ReservedStock

	newMode := models.EffectiveStockTrackingMode(pl)
	if strings.TrimSpace(params.StockTrackingMode) != "" {
		reqMode := strings.ToLower(strings.TrimSpace(params.StockTrackingMode))
		if !models.IsValidStockTrackingMode(reqMode) {
			return nil, ErrInvalidTrackingMode
		}
		lt := strings.ToLower(strings.TrimSpace(pl.ListingType))
		if (lt == "appointment_booking" || lt == "bookable_service" || lt == "direct_enquiry" || lt == "custom_quote") && reqMode != models.StockModeUntracked {
			return nil, ErrInvalidTrackingMode
		}
		newMode = reqMode
	}

	newAvail := availBefore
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
			return nil, ErrNegativeStock
		}
		newAvail = &next
	case "set_available":
		if params.AvailableStock == nil {
			return nil, fmt.Errorf("available_stock is required")
		}
		if *params.AvailableStock < 0 {
			return nil, ErrNegativeStock
		}
		next := math.Round((*params.AvailableStock)*100) / 100
		newAvail = &next
	case "config_only":
	default:
		return nil, fmt.Errorf("unsupported adjustment mode %q", params.Mode)
	}

	if params.ClearLowStockThreshold {
		pl.LowStockThreshold = nil
	} else if params.LowStockThreshold != nil {
		if *params.LowStockThreshold < 0 {
			return nil, fmt.Errorf("low_stock_threshold cannot be negative")
		}
		v := math.Round((*params.LowStockThreshold)*100) / 100
		pl.LowStockThreshold = &v
	}

	if params.QuantityStep != nil {
		if *params.QuantityStep <= 0 {
			return nil, fmt.Errorf("quantity_step must be positive")
		}
		pl.QuantityStep = math.Round((*params.QuantityStep)*100) / 100
	}
	if pl.QuantityStep <= 0 {
		pl.QuantityStep = 1.0
	}

	pl.AvailableStock = newAvail
	pl.StockTrackingMode = newMode
	if pl.StockVersion <= 0 {
		pl.StockVersion = 1
	}
	pl.StockVersion++
	pl.UpdatedAt = time.Now().UTC()
	syncListingMirrorsLocked(pl)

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

	var actorPtr *uuid.UUID
	if params.ActorID != uuid.Nil {
		a := params.ActorID
		actorPtr = &a
	}
	_ = r.appendLocked(&models.InventoryLedgerEntry{
		ListingID:         pl.ID,
		VendorID:          pl.VendorID,
		ActorType:         strings.ToLower(strings.TrimSpace(params.ActorType)),
		ActorID:           actorPtr,
		ChangeType:        changeType,
		StockTrackingMode: newMode,
		Unit:              pl.PricingUnit,
		DeltaAvailable:    deltaAvail,
		AvailableBefore:   availBefore,
		AvailableAfter:    newAvail,
		ReservedBefore:    reservedBefore,
		ReservedAfter:     reservedBefore,
		Reason:            params.Reason,
		IdempotencyKey:    params.IdempotencyKey,
	})

	cp := *pl
	return &cp, nil
}

func (r *memoryInventoryRepo) ReserveOrderStock(ctx context.Context, items []StockReservationItem) ([]StockReservationOutcome, error) {
	if len(items) == 0 {
		return nil, nil
	}

	r.mu.Lock()
	defer r.mu.Unlock()
	if globalMemAdmin != nil {
		globalMemAdmin.mu.Lock()
		defer globalMemAdmin.mu.Unlock()
	}

	// Pre-validate all items before mutating so an error leaves inventory unchanged (transactional semantics).
	type stagedItem struct {
		it   StockReservationItem
		pl   *models.ProductListing
		mode string
	}
	staged := make([]stagedItem, 0, len(items))
	pendingGoods := make(map[uuid.UUID]float64)
	pendingRentals := make(map[uuid.UUID][]StockReservationItem)

	for _, it := range items {
		pl, err := r.lookupListingLocked(it.ListingID)
		if err != nil {
			return nil, err
		}
		mode := models.EffectiveStockTrackingMode(pl)
		staged = append(staged, stagedItem{it: it, pl: pl, mode: mode})

		if mode == models.StockModeUntracked {
			continue
		}
		if err := models.ValidateListingQuantityRules(pl, it.Quantity); err != nil {
			return nil, fmt.Errorf("%w: %v", ErrInvalidQuantityRule, err)
		}
		if mode == models.StockModeUnlimited {
			continue
		}
		if pl.AvailableStock == nil {
			return nil, ErrStockNotConfigured
		}

		isRental := strings.EqualFold(pl.ListingType, "rental") && it.RentalStartAt != nil && it.RentalEndAt != nil
		if isRental {
			already := r.rentalReservedUnitsLocked(pl.ID, *it.RentalStartAt, *it.RentalEndAt)
			for _, p := range pendingRentals[pl.ID] {
				if p.RentalStartAt.Before(*it.RentalEndAt) && it.RentalStartAt.Before(*p.RentalEndAt) {
					already += p.Quantity
				}
			}
			if already+it.Quantity > *pl.AvailableStock+1e-9 {
				rem := math.Max(0, math.Round((*pl.AvailableStock-already)*100)/100)
				return nil, &InsufficientStockError{Detail: InsufficientStockDetail{
					ListingID:    pl.ID,
					ListingTitle: pl.Title,
					RequestedQty: it.Quantity,
					AvailableQty: rem,
					Unit:         pl.PricingUnit,
				}}
			}
			pendingRentals[pl.ID] = append(pendingRentals[pl.ID], it)
		} else {
			pendingGoods[pl.ID] += it.Quantity
			if pendingGoods[pl.ID] > *pl.AvailableStock+1e-9 {
				availSafe := math.Max(0, *pl.AvailableStock)
				return nil, &InsufficientStockError{Detail: InsufficientStockDetail{
					ListingID:    pl.ID,
					ListingTitle: pl.Title,
					RequestedQty: it.Quantity,
					AvailableQty: availSafe,
					Unit:         pl.PricingUnit,
				}}
			}
		}
	}

	var policy *models.LowStockDefaultsPolicy
	if globalMemAdmin != nil {
		if s, ok := globalMemAdmin.settings["low_stock_defaults_by_unit"]; ok && s != nil {
			var rawBytes []byte
			if raw, ok := s.(json.RawMessage); ok {
				rawBytes = raw
			} else if b, merr := json.Marshal(s); merr == nil {
				rawBytes = b
			}
			p := models.DefaultLowStockPolicy()
			if len(rawBytes) > 0 && json.Unmarshal(rawBytes, &p) == nil {
				policy = &p
			}
		}
	}

	outcomes := make([]StockReservationOutcome, 0, len(staged))
	for _, st := range staged {
		it, pl, mode := st.it, st.pl, st.mode
		if mode != models.StockModeTracked {
			outcomes = append(outcomes, StockReservationOutcome{
				ListingID:         pl.ID,
				OrderID:           it.OrderID,
				StockTrackingMode: mode,
				StockState:        models.OrderStockStateNone,
			})
			continue
		}

		isRental := strings.EqualFold(pl.ListingType, "rental") && it.RentalStartAt != nil && it.RentalEndAt != nil
		if isRental {
			resID := uuid.New()
			now := time.Now().UTC()
			r.rentalReservations[resID] = &models.RentalReservation{
				ID:            resID,
				ListingID:     pl.ID,
				OrderID:       it.OrderID,
				VendorID:      pl.VendorID,
				CustomerID:    it.CustomerID,
				UnitsReserved: it.Quantity,
				StartAt:       it.RentalStartAt.UTC(),
				EndAt:         it.RentalEndAt.UTC(),
				Status:        "reserved",
				CreatedAt:     now,
				UpdatedAt:     now,
			}
			r.setOrderStockStateLocked(it.OrderID, models.OrderStockStateReserved)
			custID := it.CustomerID
			availCopy := *pl.AvailableStock
			_ = r.appendLocked(&models.InventoryLedgerEntry{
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
				AvailableBefore:     &availCopy,
				AvailableAfter:      &availCopy,
				ReservedBefore:      pl.ReservedStock,
				ReservedAfter:       pl.ReservedStock,
				Reason:              it.Reason,
				IdempotencyKey:      it.IdempotencyKey,
			})
			outcomes = append(outcomes, StockReservationOutcome{
				ListingID:         pl.ID,
				OrderID:           it.OrderID,
				StockTrackingMode: mode,
				StockState:        models.OrderStockStateReserved,
				AvailableAfter:    &availCopy,
			})
			continue
		}

		availBefore := *pl.AvailableStock
		availAfter := math.Round((availBefore-it.Quantity)*100) / 100
		if availAfter < 0 {
			availAfter = 0
		}
		resBefore := pl.ReservedStock
		resAfter := math.Round((resBefore+it.Quantity)*100) / 100
		pl.AvailableStock = &availAfter
		pl.ReservedStock = resAfter
		pl.StockVersion++
		pl.UpdatedAt = time.Now().UTC()
		syncListingMirrorsLocked(pl)
		r.setOrderStockStateLocked(it.OrderID, models.OrderStockStateReserved)

		custID := it.CustomerID
		_ = r.appendLocked(&models.InventoryLedgerEntry{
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
		})

		thresh := models.ComputeEffectiveLowStockThreshold(mode, pl.ListingType, pl.PricingUnit, pl.MinOrderQuantity, &availAfter, pl.LowStockThreshold, policy)
		outcomes = append(outcomes, StockReservationOutcome{
			ListingID:          pl.ID,
			OrderID:            it.OrderID,
			StockTrackingMode:  mode,
			StockState:         models.OrderStockStateReserved,
			AvailableAfter:     &availAfter,
			LowStockCrossed:    thresh > 0 && availBefore > thresh && availAfter <= thresh && availAfter > 0,
			OutOfStockCrossed:  availBefore > 0 && availAfter <= 0,
			EffectiveThreshold: thresh,
		})
	}
	return outcomes, nil
}

func (r *memoryInventoryRepo) setOrderStockStateLocked(orderID uuid.UUID, state string) {
	if memOrder != nil {
		memOrder.mu.Lock()
		if o, ok := memOrder.orders[orderID]; ok && o != nil {
			o.StockState = state
		}
		memOrder.mu.Unlock()
	}
	if globalMemAdmin != nil {
		if o, ok := globalMemAdmin.orders[orderID]; ok && o != nil {
			o.StockState = state
		}
	}
}

func (r *memoryInventoryRepo) getOrderStockStateLocked(orderID uuid.UUID) (string, *uuid.UUID, bool) {
	if memOrder != nil {
		memOrder.mu.RLock()
		o, ok := memOrder.orders[orderID]
		memOrder.mu.RUnlock()
		if ok && o != nil {
			st := o.StockState
			if st == "" {
				st = models.OrderStockStateNone
			}
			return st, o.MasterOrderID, true
		}
	}
	return models.OrderStockStateNone, nil, false
}

func (r *memoryInventoryRepo) CommitOrderStock(_ context.Context, orderID uuid.UUID, actorType string, actorID *uuid.UUID, idempotencyKey string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if globalMemAdmin != nil {
		globalMemAdmin.mu.Lock()
		defer globalMemAdmin.mu.Unlock()
	}

	st, moPtr, found := r.getOrderStockStateLocked(orderID)
	if !found {
		return ErrNotFound
	}
	if st != models.OrderStockStateReserved {
		return nil
	}

	for _, rr := range r.rentalReservations {
		if rr.OrderID == orderID && rr.Status == "reserved" {
			rr.Status = "confirmed"
			rr.UpdatedAt = time.Now().UTC()
		}
	}

	snapshot := append([]*models.InventoryLedgerEntry(nil), r.entries...)
	for _, e := range snapshot {
		if e.OrderID == nil || *e.OrderID != orderID {
			continue
		}
		if e.ChangeType != models.LedgerChangeOrderReserve && e.ChangeType != models.LedgerChangeRentalReserve {
			continue
		}
		pl, err := r.lookupListingLocked(e.ListingID)
		if err != nil {
			continue
		}
		resBefore := pl.ReservedStock
		if e.RentalReservationID != nil {
			_ = r.appendLocked(&models.InventoryLedgerEntry{
				ListingID:           pl.ID,
				VendorID:            pl.VendorID,
				OrderID:             &orderID,
				MasterOrderID:       moPtr,
				RentalReservationID: e.RentalReservationID,
				ActorType:           actorType,
				ActorID:             actorID,
				ChangeType:          models.LedgerChangeRentalCommit,
				StockTrackingMode:   e.StockTrackingMode,
				Unit:                e.Unit,
				AvailableBefore:     pl.AvailableStock,
				AvailableAfter:      pl.AvailableStock,
				ReservedBefore:      resBefore,
				ReservedAfter:       resBefore,
				Reason:              "Rental booking confirmed",
				IdempotencyKey:      idempotencyKey,
			})
			continue
		}
		resAfter := math.Max(0, math.Round((resBefore-e.DeltaReserved)*100)/100)
		pl.ReservedStock = resAfter
		pl.StockVersion++
		syncListingMirrorsLocked(pl)
		_ = r.appendLocked(&models.InventoryLedgerEntry{
			ListingID:         pl.ID,
			VendorID:          pl.VendorID,
			OrderID:           &orderID,
			MasterOrderID:     moPtr,
			ActorType:         actorType,
			ActorID:           actorID,
			ChangeType:        models.LedgerChangeOrderCommit,
			StockTrackingMode: e.StockTrackingMode,
			Unit:              e.Unit,
			DeltaReserved:     resAfter - resBefore,
			AvailableBefore:   pl.AvailableStock,
			AvailableAfter:    pl.AvailableStock,
			ReservedBefore:    resBefore,
			ReservedAfter:     resAfter,
			Reason:            "Order reservation committed",
			IdempotencyKey:    idempotencyKey,
		})
	}

	r.setOrderStockStateLocked(orderID, models.OrderStockStateCommitted)
	return nil
}

func (r *memoryInventoryRepo) RestoreOrderStock(_ context.Context, orderID uuid.UUID, actorType string, actorID *uuid.UUID, reason, changeType, idempotencyKey string) (bool, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if globalMemAdmin != nil {
		globalMemAdmin.mu.Lock()
		defer globalMemAdmin.mu.Unlock()
	}

	st, moPtr, found := r.getOrderStockStateLocked(orderID)
	if !found {
		return false, ErrNotFound
	}
	if st != models.OrderStockStateReserved && st != models.OrderStockStateCommitted {
		return false, nil
	}

	rentalStatus := "cancelled"
	if changeType == models.LedgerChangeOrderExpire {
		rentalStatus = "expired"
	}
	for _, rr := range r.rentalReservations {
		if rr.OrderID == orderID && (rr.Status == "reserved" || rr.Status == "confirmed" || rr.Status == "active") {
			rr.Status = rentalStatus
			rr.UpdatedAt = time.Now().UTC()
		}
	}

	if changeType == "" {
		changeType = models.LedgerChangeOrderRestore
	}
	snapshot := append([]*models.InventoryLedgerEntry(nil), r.entries...)
	for _, e := range snapshot {
		if e.OrderID == nil || *e.OrderID != orderID {
			continue
		}
		if e.ChangeType != models.LedgerChangeOrderReserve && e.ChangeType != models.LedgerChangeRentalReserve {
			continue
		}
		pl, err := r.lookupListingLocked(e.ListingID)
		if err != nil {
			continue
		}
		if e.RentalReservationID != nil {
			_ = r.appendLocked(&models.InventoryLedgerEntry{
				ListingID:           pl.ID,
				VendorID:            pl.VendorID,
				OrderID:             &orderID,
				MasterOrderID:       moPtr,
				RentalReservationID: e.RentalReservationID,
				ActorType:           actorType,
				ActorID:             actorID,
				ChangeType:          models.LedgerChangeRentalRestore,
				StockTrackingMode:   e.StockTrackingMode,
				Unit:                e.Unit,
				AvailableBefore:     pl.AvailableStock,
				AvailableAfter:      pl.AvailableStock,
				ReservedBefore:      pl.ReservedStock,
				ReservedAfter:       pl.ReservedStock,
				Reason:              reason,
				IdempotencyKey:      idempotencyKey,
			})
			continue
		}

		qty := e.DeltaReserved
		availBefore := 0.0
		if pl.AvailableStock != nil {
			availBefore = *pl.AvailableStock
		}
		availAfter := math.Round((availBefore+qty)*100) / 100
		resBefore := pl.ReservedStock
		resAfter := resBefore
		deltaRes := 0.0
		if st == models.OrderStockStateReserved {
			resAfter = math.Max(0, math.Round((resBefore-qty)*100)/100)
			deltaRes = resAfter - resBefore
		}
		pl.AvailableStock = &availAfter
		pl.ReservedStock = resAfter
		pl.StockVersion++
		syncListingMirrorsLocked(pl)

		_ = r.appendLocked(&models.InventoryLedgerEntry{
			ListingID:         pl.ID,
			VendorID:          pl.VendorID,
			OrderID:           &orderID,
			MasterOrderID:     moPtr,
			ActorType:         actorType,
			ActorID:           actorID,
			ChangeType:        changeType,
			StockTrackingMode: e.StockTrackingMode,
			Unit:              e.Unit,
			DeltaAvailable:    qty,
			DeltaReserved:     deltaRes,
			AvailableBefore:   &availBefore,
			AvailableAfter:    &availAfter,
			ReservedBefore:    resBefore,
			ReservedAfter:     resAfter,
			Reason:            reason,
			IdempotencyKey:    idempotencyKey,
		})
	}

	r.setOrderStockStateLocked(orderID, models.OrderStockStateRestored)
	return true, nil
}

func (r *memoryInventoryRepo) rentalReservedUnitsLocked(listingID uuid.UUID, startAt, endAt time.Time) float64 {
	var used float64
	s, e := startAt.UTC(), endAt.UTC()
	for _, rr := range r.rentalReservations {
		if rr.ListingID != listingID {
			continue
		}
		if rr.Status != "reserved" && rr.Status != "confirmed" && rr.Status != "active" {
			continue
		}
		if rr.StartAt.Before(e) && s.Before(rr.EndAt) {
			used += rr.UnitsReserved
		}
	}
	return used
}

func (r *memoryInventoryRepo) GetRentalReservedUnits(_ context.Context, listingID uuid.UUID, startAt, endAt time.Time) (float64, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.rentalReservedUnitsLocked(listingID, startAt, endAt), nil
}

func (r *memoryInventoryRepo) CountBookingSlotUsage(_ context.Context, listingID, vendorID uuid.UUID, serviceDate string, startAt, endAt time.Time) (int, int, error) {
	if memOrder == nil {
		return 0, 0, nil
	}
	memOrder.mu.RLock()
	defer memOrder.mu.RUnlock()

	var slotCount, dailyCount int
	s, e := startAt.UTC(), endAt.UTC()
	for _, bk := range memOrder.bookings {
		if bk.VendorID != vendorID {
			continue
		}
		if bk.BookingStatus != "requested" && bk.BookingStatus != "confirmed" && bk.BookingStatus != "in_service" && bk.BookingStatus != "rescheduled" {
			continue
		}
		if listingID != uuid.Nil {
			o := memOrder.orders[bk.OrderID]
			if o == nil || o.ListingID == nil || *o.ListingID != listingID {
				continue
			}
		}
		if bk.ServiceDate == serviceDate {
			dailyCount++
		}
		if bk.StartAt.Before(e) && s.Before(bk.EndAt) {
			slotCount++
		}
	}
	return slotCount, dailyCount, nil
}

func (r *memoryInventoryRepo) AuditInventoryData(_ context.Context) (*models.InventoryDataAuditReport, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	return &models.InventoryDataAuditReport{
		GeneratedAt:                 time.Now().UTC(),
		ListingGroups:               []models.ListingAuditGroup{},
		Listings:                    []models.ListingAuditSnapshot{},
		Constraints:                 []models.ConstraintStatus{},
		OrderBreakdown:              []models.OrderAuditBreakdown{},
		TotalInventoryLedgerEntries: int64(len(r.entries)),
	}, nil
}

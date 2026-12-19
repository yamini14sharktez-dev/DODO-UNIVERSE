package models

import (
	"encoding/json"
	"fmt"
	"math"
	"strings"
	"time"

	"github.com/google/uuid"
)

// Explicit stock tracking modes for product_listings.
const (
	StockModeTracked   = "tracked"
	StockModeUnlimited = "unlimited"
	StockModeUntracked = "untracked"
)

// Order stock lifecycle states for public.orders.
const (
	OrderStockStateNone      = "none"
	OrderStockStateReserved  = "reserved"
	OrderStockStateCommitted = "committed"
	OrderStockStateRestored  = "restored"
)

// Immutable ledger change types for public.inventory_ledger.
const (
	LedgerChangeInitialSet    = "initial_set"
	LedgerChangeVendorAdjust  = "vendor_adjust"
	LedgerChangeAdminAdjust   = "admin_adjust"
	LedgerChangeOrderReserve  = "order_reserve"
	LedgerChangeOrderCommit   = "order_commit"
	LedgerChangeOrderRestore  = "order_restore"
	LedgerChangeOrderExpire   = "order_expire"
	LedgerChangeRentalReserve = "rental_reserve"
	LedgerChangeRentalCommit  = "rental_commit"
	LedgerChangeRentalRestore = "rental_restore"
)

// DefaultStockTrackingModeForListingType explicitly maps every supported
// listing_type to its stock tracking mode without any blanket fallback.
func DefaultStockTrackingModeForListingType(listingType string) (string, error) {
	switch strings.ToLower(strings.TrimSpace(listingType)) {
	case "direct_order", "product_installation", "rental", "product_only", "product_transportation":
		return StockModeTracked, nil
	case "appointment_booking", "bookable_service", "direct_enquiry", "custom_quote":
		return StockModeUntracked, nil
	default:
		return "", fmt.Errorf("unknown listing_type %q: cannot derive stock_tracking_mode", listingType)
	}
}

// IsValidStockTrackingMode validates one of the three supported modes.
func IsValidStockTrackingMode(mode string) bool {
	switch mode {
	case StockModeTracked, StockModeUnlimited, StockModeUntracked:
		return true
	default:
		return false
	}
}

// UnitThresholdRule defines minimum floor and MOQ multiplier for a pricing unit.
type UnitThresholdRule struct {
	MinFloor      float64 `json:"min_floor"`
	MOQMultiplier float64 `json:"moq_multiplier"`
}

// LowStockDefaultsPolicy configures unit-aware low-stock threshold defaults
// stored in public.system_settings under key "low_stock_defaults_by_unit".
type LowStockDefaultsPolicy struct {
	Piece       UnitThresholdRule `json:"piece"`
	Bag         UnitThresholdRule `json:"bag"`
	Lot         UnitThresholdRule `json:"lot"`
	Load        UnitThresholdRule `json:"load"`
	Truck       UnitThresholdRule `json:"truck"`
	Default     UnitThresholdRule `json:"default"`
	RentalRatio float64           `json:"rental_ratio"`
}

// DefaultLowStockPolicy returns baseline unit-aware threshold rules matching system_settings seed.
func DefaultLowStockPolicy() LowStockDefaultsPolicy {
	return LowStockDefaultsPolicy{
		Piece:       UnitThresholdRule{MinFloor: 500, MOQMultiplier: 2},
		Bag:         UnitThresholdRule{MinFloor: 20, MOQMultiplier: 2},
		Lot:         UnitThresholdRule{MinFloor: 2, MOQMultiplier: 2},
		Load:        UnitThresholdRule{MinFloor: 2, MOQMultiplier: 2},
		Truck:       UnitThresholdRule{MinFloor: 2, MOQMultiplier: 2},
		Default:     UnitThresholdRule{MinFloor: 5, MOQMultiplier: 2},
		RentalRatio: 0.2,
	}
}

// ComputeEffectiveLowStockThreshold resolves the effective low-stock alert threshold.
// Returns 0 when disabled (explicitThreshold == 0) or for unlimited/untracked modes.
func ComputeEffectiveLowStockThreshold(
	trackingMode string,
	listingType string,
	pricingUnit string,
	minOrderQty float64,
	availableStock *float64,
	explicitThreshold *float64,
	policy *LowStockDefaultsPolicy,
) float64 {
	if trackingMode != StockModeTracked {
		return 0
	}
	if explicitThreshold != nil {
		if *explicitThreshold < 0 {
			return 0
		}
		return *explicitThreshold
	}

	p := DefaultLowStockPolicy()
	if policy != nil {
		p = *policy
	}

	moq := minOrderQty
	if moq <= 0 {
		moq = 1
	}

	if strings.EqualFold(strings.TrimSpace(listingType), "rental") {
		ratio := p.RentalRatio
		if ratio <= 0 || ratio > 1 {
			ratio = 0.2
		}
		if availableStock != nil && *availableStock > 0 {
			threshold := math.Floor(*availableStock * ratio)
			if threshold < 1 {
				return 1
			}
			return threshold
		}
		return 1
	}

	var rule UnitThresholdRule
	switch strings.ToLower(strings.TrimSpace(pricingUnit)) {
	case "piece", "pieces", "pc", "pcs", "brick", "bricks":
		rule = p.Piece
	case "bag", "bags":
		rule = p.Bag
	case "lot", "lots":
		rule = p.Lot
	case "load", "loads":
		rule = p.Load
	case "truck", "trucks":
		rule = p.Truck
	default:
		rule = p.Default
	}

	if rule.MOQMultiplier <= 0 {
		rule.MOQMultiplier = 2
	}
	computed := math.Max(rule.MinFloor, moq*rule.MOQMultiplier)
	if computed < 1 {
		return 1
	}
	return computed
}

// ValidateListingQuantityRules checks listing MOQ, MaxOrderQuantity, whole-lot rule,
// QuantityStep, and finite stock bounds without performing any database mutations.
func ValidateListingQuantityRules(l *ProductListing, qty float64) error {
	if l == nil {
		return fmt.Errorf("listing is required")
	}
	if qty <= 0 {
		return fmt.Errorf("requested quantity must be greater than zero")
	}

	unitLower := strings.ToLower(strings.TrimSpace(l.PricingUnit))
	if unitLower == "lot" || unitLower == "lots" {
		if math.Abs(qty-math.Round(qty)) > 1e-9 {
			return fmt.Errorf("lot-based listings must be ordered in whole lots (received %.2f)", qty)
		}
	}

	moq := l.MinOrderQuantity
	if moq <= 0 {
		moq = 1
	}
	if qty+1e-9 < moq {
		return fmt.Errorf("requested quantity (%.2f) is below minimum order quantity (%.2f %s)", qty, moq, l.PricingUnit)
	}
	if l.MaxOrderQuantity != nil && *l.MaxOrderQuantity > 0 && qty-1e-9 > *l.MaxOrderQuantity {
		return fmt.Errorf("requested quantity (%.2f) exceeds maximum order quantity (%.2f %s)", qty, *l.MaxOrderQuantity, l.PricingUnit)
	}

	step := l.QuantityStep
	if step > 0 {
		diff := qty - moq
		if diff > 1e-9 {
			ratio := diff / step
			if math.Abs(ratio-math.Round(ratio)) > 1e-6 {
				return fmt.Errorf("quantity must increase from %.2f in increments of %.2f %s", moq, step, l.PricingUnit)
			}
		}
	}
	return nil
}

// EffectiveStockTrackingMode returns the listing's configured stock_tracking_mode or
// derives it explicitly from listing_type if unset.
func EffectiveStockTrackingMode(l *ProductListing) string {
	if l == nil {
		return StockModeUntracked
	}
	if IsValidStockTrackingMode(l.StockTrackingMode) {
		return l.StockTrackingMode
	}
	if derived, err := DefaultStockTrackingModeForListingType(l.ListingType); err == nil {
		return derived
	}
	return StockModeTracked
}

// AdjustStockRequest represents an explicit vendor or admin stock / mode adjustment.
type AdjustStockRequest struct {
	Mode                   string   `json:"mode"` // delta | set_available | config_only
	Delta                  float64  `json:"delta,omitempty"`
	AvailableStock         *float64 `json:"available_stock,omitempty"`
	StockTrackingMode      string   `json:"stock_tracking_mode,omitempty"`
	LowStockThreshold      *float64 `json:"low_stock_threshold,omitempty"`
	ClearLowStockThreshold bool     `json:"clear_low_stock_threshold,omitempty"`
	QuantityStep           *float64 `json:"quantity_step,omitempty"`
	ExpectedVersion        *int     `json:"expected_version,omitempty"`
	Reason                 string   `json:"reason,omitempty"`
	IdempotencyKey         string   `json:"idempotency_key,omitempty"`
}

// InventoryLedgerEntry represents one append-only stock movement record in public.inventory_ledger.
type InventoryLedgerEntry struct {
	ID                  uuid.UUID       `json:"id"`
	ListingID           uuid.UUID       `json:"listing_id"`
	VendorID            uuid.UUID       `json:"vendor_id"`
	OrderID             *uuid.UUID      `json:"order_id,omitempty"`
	MasterOrderID       *uuid.UUID      `json:"master_order_id,omitempty"`
	RentalReservationID *uuid.UUID      `json:"rental_reservation_id,omitempty"`
	ActorType           string          `json:"actor_type"`
	ActorID             *uuid.UUID      `json:"actor_id,omitempty"`
	ChangeType          string          `json:"change_type"`
	StockTrackingMode   string          `json:"stock_tracking_mode"`
	Unit                string          `json:"unit"`
	DeltaAvailable      float64         `json:"delta_available"`
	DeltaReserved       float64         `json:"delta_reserved"`
	AvailableBefore     *float64        `json:"available_before,omitempty"`
	AvailableAfter      *float64        `json:"available_after,omitempty"`
	ReservedBefore      float64         `json:"reserved_before"`
	ReservedAfter       float64         `json:"reserved_after"`
	Reason              string          `json:"reason,omitempty"`
	IdempotencyKey      string          `json:"idempotency_key,omitempty"`
	Metadata            json.RawMessage `json:"metadata,omitempty"`
	CreatedAt           time.Time       `json:"created_at"`
}

// RentalReservation tracks date/time-windowed equipment reservations in public.rental_reservations.
type RentalReservation struct {
	ID            uuid.UUID `json:"id"`
	ListingID     uuid.UUID `json:"listing_id"`
	OrderID       uuid.UUID `json:"order_id"`
	VendorID      uuid.UUID `json:"vendor_id"`
	CustomerID    uuid.UUID `json:"customer_id"`
	UnitsReserved float64   `json:"units_reserved"`
	StartAt       time.Time `json:"start_at"`
	EndAt         time.Time `json:"end_at"`
	Status        string    `json:"status"`
	CreatedAt     time.Time `json:"created_at"`
	UpdatedAt     time.Time `json:"updated_at"`
}

// ListingAuditGroup aggregates product_listings counts across soft-deleted state and type.
type ListingAuditGroup struct {
	IsDeleted         bool   `json:"is_deleted"`
	ListingType       string `json:"listing_type"`
	StockTrackingMode string `json:"stock_tracking_mode"`
	PricingUnit       string `json:"pricing_unit"`
	ApprovalStatus    string `json:"approval_status"`
	Count             int64  `json:"count"`
	NegativeStock     int64  `json:"negative_stock"`
	NullStock         int64  `json:"null_stock"`
	ZeroStock         int64  `json:"zero_stock"`
	InvalidMOQ        int64  `json:"invalid_moq"`
	ZeroMaxOrderQty   int64  `json:"zero_max_order_qty"`
	MaxLessThanMOQ    int64  `json:"max_less_than_moq"`
	NegativePrice     int64  `json:"negative_price"`
	NegativeReserved  int64  `json:"negative_reserved"`
	InvalidStep       int64  `json:"invalid_step"`
	InvalidThreshold  int64  `json:"invalid_threshold"`
}

// ListingAuditSnapshot captures an individual listing's preserved baseline values.
type ListingAuditSnapshot struct {
	ID                uuid.UUID  `json:"id"`
	VendorID          uuid.UUID  `json:"vendor_id"`
	Title             string     `json:"title"`
	ListingType       string     `json:"listing_type"`
	StockTrackingMode string     `json:"stock_tracking_mode"`
	PricingUnit       string     `json:"pricing_unit"`
	ApprovalStatus    string     `json:"approval_status"`
	IsActive          bool       `json:"is_active"`
	IsDeleted         bool       `json:"is_deleted"`
	UnitPrice         float64    `json:"unit_price"`
	MinOrderQuantity  float64    `json:"min_order_quantity"`
	MaxOrderQuantity  *float64   `json:"max_order_quantity,omitempty"`
	AvailableStock    *float64   `json:"available_stock,omitempty"`
	ReservedStock     float64    `json:"reserved_stock"`
	LowStockThreshold *float64   `json:"low_stock_threshold,omitempty"`
	QuantityStep      float64    `json:"quantity_step"`
	StockVersion      int        `json:"stock_version"`
	DeletedAt         *time.Time `json:"deleted_at,omitempty"`
}

// ConstraintStatus reports PostgreSQL constraint definition and validation state.
type ConstraintStatus struct {
	TableName  string `json:"table_name"`
	Name       string `json:"name"`
	Validated  bool   `json:"validated"`
	Definition string `json:"definition"`
}

// OrderAuditBreakdown summarizes order status and stock_state distribution.
type OrderAuditBreakdown struct {
	Status         string `json:"status"`
	StockState     string `json:"stock_state"`
	Count          int64  `json:"count"`
	WithListing    int64  `json:"with_listing"`
	WithoutListing int64  `json:"without_listing"`
}

// InventoryDataAuditReport is the full read-only pre/post-migration diagnostic output.
type InventoryDataAuditReport struct {
	GeneratedAt                 time.Time              `json:"generated_at"`
	TotalListings               int64                  `json:"total_listings"`
	ActiveListings              int64                  `json:"active_listings"`
	SoftDeletedListings         int64                  `json:"soft_deleted_listings"`
	ListingGroups               []ListingAuditGroup    `json:"listing_groups"`
	Listings                    []ListingAuditSnapshot `json:"listings"`
	Constraints                 []ConstraintStatus     `json:"constraints"`
	TotalOrders                 int64                  `json:"total_orders"`
	TotalMasterOrders           int64                  `json:"total_master_orders"`
	TotalServiceBookings        int64                  `json:"total_service_bookings"`
	TotalRentalReservations     int64                  `json:"total_rental_reservations"`
	TotalInventoryLedgerEntries int64                  `json:"total_inventory_ledger_entries"`
	OrphanOrderListings         int64                  `json:"orphan_order_listings"`
	OrdersOnSoftDeletedListings int64                  `json:"orders_on_soft_deleted_listings"`
	OrderBreakdown              []OrderAuditBreakdown  `json:"order_breakdown"`
}

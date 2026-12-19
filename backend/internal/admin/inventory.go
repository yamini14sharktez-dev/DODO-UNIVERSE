package admin

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"strconv"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/pkg/response"

	"github.com/google/uuid"
)

type AdminInventoryItemAlert struct {
	Listing                    *models.ProductListing `json:"listing"`
	EffectiveLowStockThreshold float64                `json:"effective_low_stock_threshold"`
	AlertKind                  string                 `json:"alert_kind"` // out_of_stock | low_stock | stock_not_configured | suspicious_change
	Message                    string                 `json:"message"`
}

type AdminInventoryOverview struct {
	TotalTrackedCount   int                            `json:"total_tracked_count"`
	TotalUnlimitedCount int                            `json:"total_unlimited_count"`
	TotalUntrackedCount int                            `json:"total_untracked_count"`
	OutOfStock          []AdminInventoryItemAlert      `json:"out_of_stock"`
	LowStock            []AdminInventoryItemAlert      `json:"low_stock"`
	UnconfiguredStock   []AdminInventoryItemAlert      `json:"unconfigured_stock"`
	SuspiciousChanges   []*models.InventoryLedgerEntry `json:"suspicious_changes"`
	OnlineExpiryMinutes int                            `json:"online_expiry_minutes"`
	VendorDeadlineHours int                            `json:"vendor_deadline_hours"`
}

func (s *adminService) GetInventoryOverview(ctx context.Context) (*AdminInventoryOverview, error) {
	listings, _, err := s.store.Admin().ListListings(ctx, "", 2000, 0)
	if err != nil {
		return nil, err
	}

	var policy *models.LowStockDefaultsPolicy
	onlineMin := 20
	vendorHours := 24
	if settings, sErr := s.store.Admin().GetSettings(ctx); sErr == nil && settings != nil {
		if raw, ok := settings["low_stock_defaults_by_unit"]; ok && raw != nil {
			if b, merr := json.Marshal(raw); merr == nil {
				p := models.DefaultLowStockPolicy()
				if json.Unmarshal(b, &p) == nil {
					policy = &p
				}
			}
		}
		if raw, ok := settings["online_payment_expiry_minutes"]; ok && raw != nil {
			if b, merr := json.Marshal(raw); merr == nil {
				var c struct {
					Minutes int `json:"minutes"`
				}
				if json.Unmarshal(b, &c) == nil && c.Minutes > 0 {
					onlineMin = c.Minutes
				}
			}
		}
		if raw, ok := settings["vendor_response_deadline_hours"]; ok && raw != nil {
			if b, merr := json.Marshal(raw); merr == nil {
				var c struct {
					Hours int `json:"hours"`
				}
				if json.Unmarshal(b, &c) == nil && c.Hours > 0 {
					vendorHours = c.Hours
				}
			}
		}
	}

	out := &AdminInventoryOverview{
		OutOfStock:          []AdminInventoryItemAlert{},
		LowStock:            []AdminInventoryItemAlert{},
		UnconfiguredStock:   []AdminInventoryItemAlert{},
		SuspiciousChanges:   []*models.InventoryLedgerEntry{},
		OnlineExpiryMinutes: onlineMin,
		VendorDeadlineHours: vendorHours,
	}

	for _, pl := range listings {
		if pl == nil || pl.DeletedAt != nil {
			continue
		}
		mode := models.EffectiveStockTrackingMode(pl)
		switch mode {
		case models.StockModeUnlimited:
			out.TotalUnlimitedCount++
			continue
		case models.StockModeUntracked:
			out.TotalUntrackedCount++
			continue
		}

		out.TotalTrackedCount++
		effThresh := models.ComputeEffectiveLowStockThreshold(mode, pl.ListingType, pl.PricingUnit, pl.MinOrderQuantity, pl.AvailableStock, pl.LowStockThreshold, policy)

		if pl.AvailableStock == nil {
			out.UnconfiguredStock = append(out.UnconfiguredStock, AdminInventoryItemAlert{
				Listing:                    pl,
				EffectiveLowStockThreshold: effThresh,
				AlertKind:                  "stock_not_configured",
				Message:                    fmt.Sprintf("'%s' (%s) is tracked but has NULL available stock", pl.Title, pl.VendorName),
			})
		} else if *pl.AvailableStock <= 0 {
			out.OutOfStock = append(out.OutOfStock, AdminInventoryItemAlert{
				Listing:                    pl,
				EffectiveLowStockThreshold: effThresh,
				AlertKind:                  "out_of_stock",
				Message:                    fmt.Sprintf("'%s' (%s) has 0 %s available", pl.Title, pl.VendorName, pl.PricingUnit),
			})
		} else if effThresh > 0 && *pl.AvailableStock <= effThresh {
			out.LowStock = append(out.LowStock, AdminInventoryItemAlert{
				Listing:                    pl,
				EffectiveLowStockThreshold: effThresh,
				AlertKind:                  "low_stock",
				Message:                    fmt.Sprintf("'%s' (%s) has %.0f %s left (threshold %.0f)", pl.Title, pl.VendorName, *pl.AvailableStock, pl.PricingUnit, effThresh),
			})
		}

		if s.store.Inventory() != nil {
			if entries, lErr := s.store.Inventory().ListLedgerEntries(ctx, pl.ID, 15, 0); lErr == nil {
				for _, e := range entries {
					if e != nil && (e.ChangeType == models.LedgerChangeVendorAdjust || e.ChangeType == models.LedgerChangeAdminAdjust) && math.Abs(e.DeltaAvailable) >= 10000 {
						out.SuspiciousChanges = append(out.SuspiciousChanges, e)
					}
				}
			}
		}
	}

	return out, nil
}

func (s *adminService) GetListingStockLedger(ctx context.Context, listingID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error) {
	if s.store.Inventory() == nil {
		return []*models.InventoryLedgerEntry{}, nil
	}
	return s.store.Inventory().ListLedgerEntries(ctx, listingID, limit, offset)
}

func (s *adminService) AdminAdjustListingStock(ctx context.Context, listingID uuid.UUID, req *models.AdjustStockRequest, actor *models.AdminClaims, ip string) (*models.ProductListing, error) {
	if req == nil {
		return nil, errors.New("stock adjustment request is required")
	}
	if s.store.Inventory() == nil {
		return nil, errors.New("inventory repository not configured")
	}
	var adminID uuid.UUID
	if actor != nil {
		adminID, _ = uuid.Parse(actor.AdminID)
	}
	updated, err := s.store.Inventory().AdjustListingStock(ctx, database.AdjustListingStockParams{
		ListingID:              listingID,
		ActorID:                adminID,
		ActorType:              "admin",
		Mode:                   req.Mode,
		Delta:                  req.Delta,
		AvailableStock:         req.AvailableStock,
		StockTrackingMode:      req.StockTrackingMode,
		LowStockThreshold:      req.LowStockThreshold,
		ClearLowStockThreshold: req.ClearLowStockThreshold,
		QuantityStep:           req.QuantityStep,
		ExpectedVersion:        req.ExpectedVersion,
		Reason:                 req.Reason,
		IdempotencyKey:         req.IdempotencyKey,
	})
	if err != nil {
		return nil, err
	}
	if actor != nil {
		_ = s.logAction(ctx, adminID, actor.FullName, string(actor.Role), "ADMIN_STOCK_ADJUST", "listing", listingID.String(), nil, map[string]interface{}{
			"mode":                req.Mode,
			"delta":               req.Delta,
			"stock_tracking_mode": updated.StockTrackingMode,
			"available_stock":     updated.AvailableStock,
		}, ip)
	}
	return updated, nil
}

func (h *Handler) HandleGetInventoryOverview(w http.ResponseWriter, r *http.Request) {
	overview, err := h.service.GetInventoryOverview(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, overview)
}

func (h *Handler) HandleAdminListListingStockLedger(w http.ResponseWriter, r *http.Request) {
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))
	entries, err := h.service.GetListingStockLedger(r.Context(), listingID, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"entries": entries})
}

func (h *Handler) HandleAdminAdjustListingStock(w http.ResponseWriter, r *http.Request) {
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}
	var req models.AdjustStockRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_PAYLOAD")
		return
	}
	claims, _ := GetAdminClaims(r)
	updated, err := h.service.AdminAdjustListingStock(r.Context(), listingID, &req, claims, r.RemoteAddr)
	if err != nil {
		switch {
		case errors.Is(err, database.ErrNotFound):
			response.NotFound(w, "Listing not found")
		case errors.Is(err, database.ErrStockVersionConflict):
			response.Error(w, http.StatusConflict, "STOCK_VERSION_CONFLICT", err.Error())
		case errors.Is(err, database.ErrNegativeStock):
			response.BadRequest(w, err.Error(), "NEGATIVE_STOCK_NOT_ALLOWED")
		default:
			response.BadRequest(w, err.Error(), "ADMIN_STOCK_ADJUST_FAILED")
		}
		return
	}
	response.OK(w, updated)
}

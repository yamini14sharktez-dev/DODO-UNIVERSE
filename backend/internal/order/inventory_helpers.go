package order

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"strings"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
)

func (s *orderService) onlinePaymentExpiryDuration(ctx context.Context) time.Duration {
	minutes := 20
	if s.store != nil && s.store.Inventory() != nil {
		if raw, err := s.store.Inventory().GetSystemSettingJSON(ctx, "online_payment_expiry_minutes"); err == nil && len(raw) > 0 {
			var cfg struct {
				Minutes int `json:"minutes"`
			}
			if json.Unmarshal(raw, &cfg) == nil && cfg.Minutes > 0 {
				minutes = cfg.Minutes
			}
		}
	}
	return time.Duration(minutes) * time.Minute
}

func (s *orderService) vendorResponseDeadlineDuration(ctx context.Context) time.Duration {
	hours := 24
	if s.store != nil && s.store.Inventory() != nil {
		if raw, err := s.store.Inventory().GetSystemSettingJSON(ctx, "vendor_response_deadline_hours"); err == nil && len(raw) > 0 {
			var cfg struct {
				Hours int `json:"hours"`
			}
			if json.Unmarshal(raw, &cfg) == nil && cfg.Hours > 0 {
				hours = cfg.Hours
			}
		}
	}
	return time.Duration(hours) * time.Hour
}

func (s *orderService) loadLowStockPolicy(ctx context.Context) *models.LowStockDefaultsPolicy {
	if s.store == nil || s.store.Inventory() == nil {
		return nil
	}
	raw, err := s.store.Inventory().GetSystemSettingJSON(ctx, "low_stock_defaults_by_unit")
	if err != nil || len(raw) == 0 {
		return nil
	}
	p := models.DefaultLowStockPolicy()
	if json.Unmarshal(raw, &p) != nil {
		return nil
	}
	return &p
}

func isCODOrConfirmFirstMethod(method string) bool {
	m := strings.ToUpper(strings.TrimSpace(method))
	return m == "COD" || m == "CASH" || m == "CASH_ON_DELIVERY" || m == "CONFIRM_FIRST"
}

func (s *orderService) notifyStockCrossings(ctx context.Context, listingsByID map[uuid.UUID]*models.ProductListing, outcomes []database.StockReservationOutcome) {
	if s.store == nil || s.store.Vendor() == nil {
		return
	}
	now := time.Now().UTC()
	seenListing := make(map[uuid.UUID]bool)
	for _, oc := range outcomes {
		if seenListing[oc.ListingID] {
			continue
		}
		if !oc.OutOfStockCrossed && !oc.LowStockCrossed {
			continue
		}
		pl := listingsByID[oc.ListingID]
		if pl == nil || pl.VendorID == uuid.Nil {
			continue
		}
		seenListing[oc.ListingID] = true

		avail := 0.0
		if oc.AvailableAfter != nil {
			avail = *oc.AvailableAfter
		}
		metaBytes, _ := json.Marshal(map[string]interface{}{
			"listing_id":      pl.ID.String(),
			"available_stock": avail,
			"threshold":       oc.EffectiveThreshold,
			"unit":            pl.PricingUnit,
			"recipient_role":  "vendor",
		})

		if oc.OutOfStockCrossed {
			if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
				ID:               uuid.New(),
				UserID:           pl.VendorID,
				NotificationType: "stock_out_of_stock",
				Title:            "Item Out of Stock",
				Message:          fmt.Sprintf("'%s' now has 0 %s available. Restock to continue accepting orders.", pl.Title, pl.PricingUnit),
				Category:         "inventory",
				ActionType:       "adjust_stock",
				Metadata:         metaBytes,
				CreatedAt:        now,
			}); nerr != nil {
				log.Printf("order: failed to create stock_out_of_stock notification for listing %s: %v", pl.ID, nerr)
			}
		} else if oc.LowStockCrossed {
			if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
				ID:               uuid.New(),
				UserID:           pl.VendorID,
				NotificationType: "stock_low",
				Title:            "Low Stock Warning",
				Message:          fmt.Sprintf("'%s' is running low: %.0f %s remaining (threshold %.0f).", pl.Title, avail, pl.PricingUnit, oc.EffectiveThreshold),
				Category:         "inventory",
				ActionType:       "adjust_stock",
				Metadata:         metaBytes,
				CreatedAt:        now,
			}); nerr != nil {
				log.Printf("order: failed to create stock_low notification for listing %s: %v", pl.ID, nerr)
			}
		}
	}
}

package order

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"strings"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"

	"github.com/google/uuid"
)

// Cart & Quote Request/Response DTOs
type CartItemQuoteRequest struct {
	ListingID                    uuid.UUID              `json:"listing_id"`
	VariationID                  *uuid.UUID             `json:"variation_id,omitempty"`
	Quantity                     float64                `json:"quantity"`
	SelectedComponentIDs         []uuid.UUID            `json:"selected_component_ids"`
	CustomerArrangedComponentIDs []uuid.UUID            `json:"customer_arranged_component_ids,omitempty"`
	CustomerInputs               map[string]interface{} `json:"customer_inputs"`
	DeliveryDistanceKM           float64                `json:"delivery_distance_km"`
	RentalStartAt                *time.Time             `json:"rental_start_at,omitempty"`
	RentalEndAt                  *time.Time             `json:"rental_end_at,omitempty"`
}

type PriceLineItem struct {
	Title       string  `json:"title"`
	Description string  `json:"description,omitempty"`
	Subtotal    float64 `json:"subtotal"`
}

type ItemizedPriceBreakdown struct {
	ListingID          uuid.UUID          `json:"listing_id"`
	ListingTitle       string             `json:"listing_title"`
	ListingImage       string             `json:"listing_image,omitempty"`
	ListingImages      []string           `json:"listing_images,omitempty"`
	VendorID           uuid.UUID          `json:"vendor_id"`
	VendorCategoryID   *uuid.UUID         `json:"vendor_category_id,omitempty"`
	VendorCategoryName string             `json:"vendor_category_name,omitempty"`
	VendorCategoryPath string             `json:"vendor_category_path,omitempty"`
	Quantity           float64            `json:"quantity"`
	PricingUnit        string             `json:"pricing_unit,omitempty"`
	UnitPrice          float64            `json:"unit_price,omitempty"`
	BaseMaterialPrice     float64            `json:"base_material_price"`
	ComponentCosts        map[string]float64 `json:"component_costs"` // slug -> cost
	ComponentDisplayNames map[string]string  `json:"component_display_names,omitempty"`
	Surcharges            map[string]float64 `json:"surcharges"`
	SubTotal           float64            `json:"subtotal"`
	TaxAmount          float64            `json:"tax_amount"`
	PlatformFee        float64            `json:"platform_fee"`
	GrandTotal         float64            `json:"grand_total"`
	TotalAmount        float64            `json:"total_amount"`
	LineItems          []PriceLineItem    `json:"line_items"`
}

type CartRevalidationIssue struct {
	ListingID         uuid.UUID `json:"listing_id"`
	Code              string    `json:"code"` // VENDOR_SUSPENDED, LISTING_INACTIVE, PRICE_CHANGED, OUT_OF_RADIUS, COMPONENT_DISABLED, INSUFFICIENT_STOCK, OUT_OF_STOCK, STOCK_NOT_CONFIGURED, INVALID_QUANTITY
	Message           string    `json:"message"`
	CurrentRate       float64   `json:"current_rate,omitempty"`
	AvailableQty      *float64  `json:"available_qty,omitempty"`
	RequestedQty      float64   `json:"requested_qty,omitempty"`
	Unit              string    `json:"unit,omitempty"`
	StockTrackingMode string    `json:"stock_tracking_mode,omitempty"`
}

type CartRevalidationResponse struct {
	IsValid   bool                      `json:"is_valid"`
	Issues    []CartRevalidationIssue   `json:"issues"`
	Quotes    []*ItemizedPriceBreakdown `json:"quotes"`
	CartTotal float64                   `json:"cart_total"`
}

type CheckoutItemRequest struct {
	ListingID                    uuid.UUID              `json:"listing_id"`
	Quantity                     float64                `json:"quantity"`
	SelectedComponentIDs         []uuid.UUID            `json:"selected_component_ids"`
	CustomerArrangedComponentIDs []uuid.UUID            `json:"customer_arranged_component_ids,omitempty"`
	CustomerInputs               map[string]interface{} `json:"customer_inputs"`
	DeliveryDistanceKM           float64                `json:"delivery_distance_km"`
	RentalStartAt                *time.Time             `json:"rental_start_at,omitempty"`
	RentalEndAt                  *time.Time             `json:"rental_end_at,omitempty"`
	StackRole                    string                 `json:"stack_role,omitempty"`
	ParentItemIndex              *int                   `json:"parent_item_index,omitempty"`
	LinkedComponentID            *uuid.UUID             `json:"linked_component_id,omitempty"`
	VariationID                  *uuid.UUID             `json:"variation_id,omitempty"`
	VariationLabel               string                 `json:"variation_label,omitempty"`
}

type CheckoutRequest struct {
	Items              []*CheckoutItemRequest `json:"items"`
	PaymentReference   string                 `json:"payment_reference"`
	PaymentMethod      string                 `json:"payment_method"` // CARD, UPI, NET_BANKING, WALLET, COD
	AwaitOnlinePayment bool                   `json:"await_online_payment,omitempty"`
	IdempotencyKey     string                 `json:"idempotency_key,omitempty"`
	DeliveryAddress    json.RawMessage        `json:"delivery_address"`
	CustomerNotes      string                 `json:"customer_notes"`
	DeliveryLatitude   float64                `json:"delivery_latitude"`
	DeliveryLongitude  float64                `json:"delivery_longitude"`
}

type CheckoutResponse struct {
	MasterOrderID    uuid.UUID            `json:"master_order_id"`
	PaymentReference string               `json:"payment_reference"`
	PaymentStatus    string               `json:"payment_status"`
	PaymentExpiresAt *time.Time           `json:"payment_expires_at,omitempty"`
	GrandTotal       float64              `json:"grand_total"`
	SubOrders        []*models.AdminOrder `json:"sub_orders"`
}

// -----------------------------------------------------------------------------
// Pricing Engine Implementation
// -----------------------------------------------------------------------------

func (s *orderService) mandatoryComponentIDsForCategory(ctx context.Context, categoryID uuid.UUID) map[uuid.UUID]bool {
	res := make(map[uuid.UUID]bool)
	if categoryID == uuid.Nil || s.store == nil || s.store.Packages() == nil {
		return res
	}
	mappings, err := database.ResolveActiveComponentsForCategory(ctx, s.store, categoryID)
	if err != nil {
		return res
	}
	for _, m := range mappings {
		if m != nil && m.IsMandatory {
			res[m.ComponentID] = true
		}
	}
	return res
}

// resolveEffectiveListingComponents returns customer-visible components for a listing,
// including synthesized CUSTOMER_ARRANGED category fallbacks when Admin permits self-arrangement.
func (s *orderService) resolveEffectiveListingComponents(ctx context.Context, listingID, categoryID uuid.UUID) ([]*models.VendorListingComponent, error) {
	comps, err := s.store.Packages().ListComponentsForListing(ctx, listingID)
	if err != nil {
		return nil, err
	}

	var effective []*models.VendorListingComponent
	configuredCompIDs := make(map[uuid.UUID]bool)
	vendorCompNotOffered := make(map[uuid.UUID]bool)
	for _, c := range comps {
		if c == nil {
			continue
		}
		configuredCompIDs[c.ComponentID] = true
		if c.OfferingMode == models.OfferingModeNotOffered || !c.IsEnabled {
			vendorCompNotOffered[c.ComponentID] = true
			continue
		}
		effective = append(effective, c)
	}

	if categoryID == uuid.Nil {
		if listing, lerr := s.getListing(ctx, listingID); lerr == nil && listing != nil {
			categoryID = listing.CategoryID
		}
	}
	if categoryID != uuid.Nil {
		mappings, _ := database.ResolveActiveComponentsForCategory(ctx, s.store, categoryID)
		for _, m := range mappings {
			if m == nil {
				continue
			}
			if (!configuredCompIDs[m.ComponentID] || vendorCompNotOffered[m.ComponentID]) && m.AllowCustomerArranged {
				effective = append(effective, &models.VendorListingComponent{
					ID:            uuid.New(),
					ListingID:     listingID,
					ComponentID:   m.ComponentID,
					Component:     m.Component,
					IsEnabled:     true,
					OfferingMode:  models.OfferingModeCustomerArranged,
					ProvisionMode: models.ProvisionModeCustomerArranged,
				})
			}
		}
	}

	return effective, nil
}

func (s *orderService) CalculateQuote(ctx context.Context, item *CartItemQuoteRequest) (*ItemizedPriceBreakdown, error) {
	if item.ListingID == uuid.Nil {
		return nil, errors.New("listing_id is required")
	}
	if item.Quantity <= 0 {
		item.Quantity = 1.0
	}

	listing, err := s.getListing(ctx, item.ListingID)
	if err != nil {
		return nil, fmt.Errorf("listing not found: %w", err)
	}

	var primaryImg string
	if len(listing.Images) > 0 {
		primaryImg = listing.Images[0]
	}
	effectiveUnitPrice := listing.UnitPrice
	effectiveTitle := listing.Title
	if item.VariationID != nil && *item.VariationID != uuid.Nil && s.store != nil && s.store.Packages() != nil {
		if v, verr := s.store.Packages().GetListingVariation(ctx, *item.VariationID); verr == nil && v != nil && v.ListingID == listing.ID && v.IsActive {
			if v.UnitPrice > 0 {
				effectiveUnitPrice = v.UnitPrice
			}
			if vName := strings.TrimSpace(v.VariationName); vName != "" {
				effectiveTitle = fmt.Sprintf("%s (%s)", listing.Title, vName)
			}
		}
	}
	vcID, vcName, vcPath := s.resolveVendorCategorySnapshot(ctx, listing)
	breakdown := &ItemizedPriceBreakdown{
		ListingID:             listing.ID,
		ListingTitle:          effectiveTitle,
		ListingImage:          primaryImg,
		ListingImages:         listing.Images,
		VendorID:              listing.VendorID,
		VendorCategoryID:      vcID,
		VendorCategoryName:    vcName,
		VendorCategoryPath:    vcPath,
		Quantity:              item.Quantity,
		PricingUnit:           listing.PricingUnit,
		UnitPrice:             effectiveUnitPrice,
		ComponentCosts:        make(map[string]float64),
		ComponentDisplayNames: make(map[string]string),
		Surcharges:            make(map[string]float64),
		BaseMaterialPrice:     math.Round(effectiveUnitPrice*item.Quantity*100) / 100,
	}

	subtotal := breakdown.BaseMaterialPrice

	// Fetch vendor listing components and Admin component mappings
	mandatorySet := make(map[uuid.UUID]bool)
	mappingByCompID := make(map[uuid.UUID]*models.ServiceComponentMapping)
	if listing.CategoryID != uuid.Nil && s.store != nil && s.store.Packages() != nil {
		if mappings, merr := database.ResolveActiveComponentsForCategory(ctx, s.store, listing.CategoryID); merr == nil {
			for _, m := range mappings {
				if m != nil {
					mappingByCompID[m.ComponentID] = m
					if m.IsMandatory {
						mandatorySet[m.ComponentID] = true
					}
				}
			}
		}
	}
	custArrangedReqSet := make(map[uuid.UUID]bool, len(item.CustomerArrangedComponentIDs))
	for _, cid := range item.CustomerArrangedComponentIDs {
		custArrangedReqSet[cid] = true
	}
	excludedInputKeys := make(map[string]bool)
	activeInputKeys := make(map[string]bool)

	vlcList, err := s.resolveEffectiveListingComponents(ctx, item.ListingID, listing.CategoryID)
	if err == nil && len(vlcList) > 0 {
		for _, vlc := range vlcList {
			if !vlc.IsEnabled || vlc.OfferingMode == models.OfferingModeNotOffered {
				continue
			}

			compSlug := "component"
			compName := ""
			pricingType := models.PricingTypeUnitMultiplier
			if vlc.Component != nil {
				compSlug = vlc.Component.ComponentKey
				compName = strings.TrimSpace(vlc.Component.DisplayName)
				pricingType = vlc.Component.PricingType
			} else {
				if comp, err := s.store.Packages().GetServiceComponent(ctx, vlc.ComponentID); err == nil && comp != nil {
					compSlug = comp.ComponentKey
					compName = strings.TrimSpace(comp.DisplayName)
					pricingType = comp.PricingType
				}
			}
			if compName == "" {
				compName = strings.Title(strings.ReplaceAll(compSlug, "_", " "))
			}

			mapping := mappingByCompID[vlc.ComponentID]
			allowCustArrange := mapping == nil || mapping.AllowCustomerArranged
			userChoseCustArrange := custArrangedReqSet[vlc.ComponentID] && allowCustArrange && vlc.OfferingMode != models.OfferingModeIncludedInBase

			// If component is included in base, customer arranged, or free, vendor charges zero additional fee
			if vlc.OfferingMode == models.OfferingModeIncludedInBase ||
				vlc.OfferingMode == models.OfferingModeCustomerArranged ||
				vlc.ProvisionMode == models.ProvisionModeCustomerArranged ||
				vlc.ProvisionMode == models.ProvisionModeNotApplicable ||
				userChoseCustArrange {
				breakdown.ComponentCosts[compSlug] = 0.0
				breakdown.ComponentDisplayNames[compSlug] = compName
				if fields, ferr := s.store.Packages().ListRequirementFields(ctx, vlc.ComponentID); ferr == nil {
					for _, f := range fields {
						activeInputKeys[f.FieldKey] = true
					}
				}
				continue
			}

			// For OPTIONAL_ADDON, charge if explicitly selected OR enforced as mandatory by Admin
			isSelected := mandatorySet[vlc.ComponentID]
			if !isSelected {
				for _, selID := range item.SelectedComponentIDs {
					if selID == vlc.ComponentID {
						isSelected = true
						break
					}
				}
			}
			if !isSelected {
				// Track requirement keys for switched-OFF optional components so stale inputs are ignored
				if fields, ferr := s.store.Packages().ListRequirementFields(ctx, vlc.ComponentID); ferr == nil {
					for _, f := range fields {
						excludedInputKeys[f.FieldKey] = true
					}
				}
				continue // Do not charge for optional components the customer does not select
			}
			if fields, ferr := s.store.Packages().ListRequirementFields(ctx, vlc.ComponentID); ferr == nil {
				for _, f := range fields {
					activeInputKeys[f.FieldKey] = true
				}
			}

			// Parse pricing_config
			var pConf struct {
				BaseFee   float64 `json:"base_fee"`
				UnitRate  float64 `json:"unit_rate"`
				PerKmRate float64 `json:"per_km_rate"`
			}
			if len(vlc.PricingConfig) > 0 {
				_ = json.Unmarshal(vlc.PricingConfig, &pConf)
			}

			cost := pConf.BaseFee
			switch pricingType {
			case models.PricingTypeDistanceMatrix:
				if item.DeliveryDistanceKM > 0 && pConf.PerKmRate > 0 {
					cost += item.DeliveryDistanceKM * pConf.PerKmRate
				}
			case models.PricingTypeTieredSlab, models.PricingTypeUnitMultiplier:
				if pConf.UnitRate > 0 {
					cost += item.Quantity * pConf.UnitRate
				}
			}

			breakdown.ComponentCosts[compSlug] = math.Round(cost*100) / 100
			breakdown.ComponentDisplayNames[compSlug] = compName
			subtotal += breakdown.ComponentCosts[compSlug]
		}
	}

	// Calculate conditional requirement surcharges (e.g. Floor level > 2 without lift)
	// Ignore inputs belonging solely to unselected optional components.
	if item.CustomerInputs != nil && (!excludedInputKeys["floor_level"] || activeInputKeys["floor_level"]) {
		var floorNum float64
		if fVal, ok := item.CustomerInputs["floor_level"]; ok {
			switch v := fVal.(type) {
			case float64:
				floorNum = v
			case int:
				floorNum = float64(v)
			}
		}
		hasLift := false
		if lVal, ok := item.CustomerInputs["has_lift"]; ok {
			if bVal, ok := lVal.(bool); ok {
				hasLift = bVal
			}
		}

		if floorNum > 2 && !hasLift {
			extraFloors := floorNum - 2
			surcharge := extraFloors * 15.0 // $15 per floor without lift
			breakdown.Surcharges["stair_climbing_surcharge"] = surcharge
			subtotal += surcharge
		}
	}

	breakdown.SubTotal = math.Round(subtotal*100) / 100
	breakdown.PlatformFee = math.Round(subtotal*0.05*100) / 100 // 5% platform commission
	breakdown.TaxAmount = math.Round(subtotal*0.05*100) / 100   // 5% standard tax
	breakdown.GrandTotal = math.Round((breakdown.SubTotal+breakdown.PlatformFee+breakdown.TaxAmount)*100) / 100
	breakdown.TotalAmount = breakdown.GrandTotal

	// Build transparent line items
	breakdown.LineItems = append(breakdown.LineItems, PriceLineItem{
		Title:       fmt.Sprintf("Base Material (%.0f %s)", item.Quantity, listing.PricingUnit),
		Description: fmt.Sprintf("%.0f x ₹%.2f", item.Quantity, effectiveUnitPrice),
		Subtotal:    breakdown.BaseMaterialPrice,
	})

	for slug, cost := range breakdown.ComponentCosts {
		if cost > 0 {
			formattedSlug := breakdown.ComponentDisplayNames[slug]
			if strings.TrimSpace(formattedSlug) == "" {
				formattedSlug = strings.Title(strings.ReplaceAll(slug, "_", " "))
			}
			breakdown.LineItems = append(breakdown.LineItems, PriceLineItem{
				Title:    fmt.Sprintf("Service: %s", formattedSlug),
				Subtotal: cost,
			})
		}
	}

	for surchargeKey, cost := range breakdown.Surcharges {
		if cost > 0 {
			formattedKey := strings.Title(strings.ReplaceAll(surchargeKey, "_", " "))
			breakdown.LineItems = append(breakdown.LineItems, PriceLineItem{
				Title:    fmt.Sprintf("Surcharge: %s", formattedKey),
				Subtotal: cost,
			})
		}
	}

	if breakdown.PlatformFee > 0 {
		breakdown.LineItems = append(breakdown.LineItems, PriceLineItem{
			Title:       "Platform Fee (5%)",
			Description: "Quality & Escrow Protection",
			Subtotal:    breakdown.PlatformFee,
		})
	}

	if breakdown.TaxAmount > 0 {
		breakdown.LineItems = append(breakdown.LineItems, PriceLineItem{
			Title:       "Estimated Taxes & GST (5%)",
			Description: "Statutory Levies",
			Subtotal:    breakdown.TaxAmount,
		})
	}

	return breakdown, nil
}

// -----------------------------------------------------------------------------
// Cart Revalidation Implementation
// -----------------------------------------------------------------------------

func (s *orderService) RevalidateCart(ctx context.Context, items []*CartItemQuoteRequest) (*CartRevalidationResponse, error) {
	resp := &CartRevalidationResponse{
		IsValid: true,
		Issues:  []CartRevalidationIssue{},
		Quotes:  []*ItemizedPriceBreakdown{},
	}

	var cartTotal float64

	// Aggregate requested quantities per listing so duplicate cart rows cannot bypass total stock checks.
	combinedQtyByListing := make(map[uuid.UUID]float64, len(items))
	for _, item := range items {
		if item != nil && item.ListingID != uuid.Nil {
			combinedQtyByListing[item.ListingID] += item.Quantity
		}
	}
	stockIssueEmitted := make(map[uuid.UUID]bool)

	for _, item := range items {
		listing, err := s.getListing(ctx, item.ListingID)
		if err != nil {
			resp.IsValid = false
			resp.Issues = append(resp.Issues, CartRevalidationIssue{
				ListingID: item.ListingID,
				Code:      "LISTING_NOT_FOUND",
				Message:   "Listing does not exist",
			})
			continue
		}

		if !listing.IsActive || listing.ApprovalStatus != "approved" {
			resp.IsValid = false
			resp.Issues = append(resp.Issues, CartRevalidationIssue{
				ListingID: item.ListingID,
				Code:      "LISTING_INACTIVE",
				Message:   fmt.Sprintf("'%s' is no longer active", listing.Title),
			})
		}

		// Inventory & quantity rule validation (explicit tracking modes: tracked / unlimited / untracked)
		trackMode := models.EffectiveStockTrackingMode(listing)
		if trackMode != models.StockModeUntracked {
			if qErr := models.ValidateListingQuantityRules(listing, item.Quantity); qErr != nil {
				resp.IsValid = false
				resp.Issues = append(resp.Issues, CartRevalidationIssue{
					ListingID:         item.ListingID,
					Code:              "INVALID_QUANTITY",
					Message:           qErr.Error(),
					RequestedQty:      item.Quantity,
					Unit:              listing.PricingUnit,
					StockTrackingMode: trackMode,
				})
			}
		}

		if trackMode == models.StockModeTracked {
			if listing.AvailableStock == nil {
				resp.IsValid = false
				resp.Issues = append(resp.Issues, CartRevalidationIssue{
					ListingID:         item.ListingID,
					Code:              "STOCK_NOT_CONFIGURED",
					Message:           fmt.Sprintf("Available stock is not yet updated for '%s'. Please choose another vendor or contact support.", listing.Title),
					RequestedQty:      item.Quantity,
					Unit:              listing.PricingUnit,
					StockTrackingMode: trackMode,
				})
			} else if strings.EqualFold(listing.ListingType, "rental") && item.RentalStartAt != nil && item.RentalEndAt != nil && s.store != nil && s.store.Inventory() != nil {
				used, uErr := s.store.Inventory().GetRentalReservedUnits(ctx, listing.ID, *item.RentalStartAt, *item.RentalEndAt)
				if uErr == nil {
					rem := math.Max(0, math.Round((*listing.AvailableStock-used)*100)/100)
					if rem <= 0 {
						resp.IsValid = false
						resp.Issues = append(resp.Issues, CartRevalidationIssue{
							ListingID:         item.ListingID,
							Code:              "OUT_OF_STOCK",
							Message:           fmt.Sprintf("'%s' has no fleet units free for the selected rental period.", listing.Title),
							AvailableQty:      &rem,
							RequestedQty:      item.Quantity,
							Unit:              listing.PricingUnit,
							StockTrackingMode: trackMode,
						})
					} else if item.Quantity > rem+1e-9 {
						resp.IsValid = false
						resp.Issues = append(resp.Issues, CartRevalidationIssue{
							ListingID:         item.ListingID,
							Code:              "INSUFFICIENT_STOCK",
							Message:           fmt.Sprintf("Only %.0f %s are available for '%s' on those rental dates. Please reduce your quantity.", rem, listing.PricingUnit, listing.Title),
							AvailableQty:      &rem,
							RequestedQty:      item.Quantity,
							Unit:              listing.PricingUnit,
							StockTrackingMode: trackMode,
						})
					}
				}
			} else if !stockIssueEmitted[item.ListingID] {
				avail := *listing.AvailableStock
				totalReq := combinedQtyByListing[item.ListingID]
				if avail <= 0 {
					stockIssueEmitted[item.ListingID] = true
					zero := 0.0
					resp.IsValid = false
					resp.Issues = append(resp.Issues, CartRevalidationIssue{
						ListingID:         item.ListingID,
						Code:              "OUT_OF_STOCK",
						Message:           fmt.Sprintf("'%s' is currently out of stock.", listing.Title),
						AvailableQty:      &zero,
						RequestedQty:      totalReq,
						Unit:              listing.PricingUnit,
						StockTrackingMode: trackMode,
					})
				} else if totalReq > avail+1e-9 {
					stockIssueEmitted[item.ListingID] = true
					availCopy := avail
					resp.IsValid = false
					resp.Issues = append(resp.Issues, CartRevalidationIssue{
						ListingID:         item.ListingID,
						Code:              "INSUFFICIENT_STOCK",
						Message:           fmt.Sprintf("Only %.0f %s are available for '%s'. Please reduce your quantity or choose another vendor.", avail, listing.PricingUnit, listing.Title),
						AvailableQty:      &availCopy,
						RequestedQty:      totalReq,
						Unit:              listing.PricingUnit,
						StockTrackingMode: trackMode,
					})
				}
			}
		}

		// Check vendor global registration status
		gvr, err := s.store.Vendor().GetGlobalVendorRegistration(ctx, listing.VendorID)
		if err != nil || gvr == nil || gvr.Status != "approved" {
			resp.IsValid = false
			resp.Issues = append(resp.Issues, CartRevalidationIssue{
				ListingID: item.ListingID,
				Code:      "VENDOR_SUSPENDED",
				Message:   fmt.Sprintf("Vendor for '%s' is currently unavailable or under suspension", listing.Title),
			})
		}

		// Check effective listing components (configured + category CUSTOMER_ARRANGED fallbacks) and radiuses
		vlcList, _ := s.resolveEffectiveListingComponents(ctx, item.ListingID, listing.CategoryID)
		vlcMap := make(map[uuid.UUID]*models.VendorListingComponent)
		for _, v := range vlcList {
			vlcMap[v.ComponentID] = v
		}
		mappingByCompID := make(map[uuid.UUID]*models.ServiceComponentMapping)
		mandatorySet := make(map[uuid.UUID]bool)
		if listing.CategoryID != uuid.Nil && s.store != nil && s.store.Packages() != nil {
			if mappings, merr := database.ResolveActiveComponentsForCategory(ctx, s.store, listing.CategoryID); merr == nil {
				for _, m := range mappings {
					if m != nil {
						mappingByCompID[m.ComponentID] = m
						if m.IsMandatory {
							mandatorySet[m.ComponentID] = true
						}
					}
				}
			}
		}

		custArrangedSet := make(map[uuid.UUID]bool, len(item.CustomerArrangedComponentIDs))
		for _, compID := range item.CustomerArrangedComponentIDs {
			vlc, exists := vlcMap[compID]
			if !exists || !vlc.IsEnabled {
				resp.IsValid = false
				resp.Issues = append(resp.Issues, CartRevalidationIssue{
					ListingID: item.ListingID,
					Code:      "COMPONENT_DISABLED",
					Message:   "A selected service component is no longer offered by the vendor",
				})
				continue
			}
			if m, hasM := mappingByCompID[compID]; hasM && m != nil && !m.AllowCustomerArranged {
				resp.IsValid = false
				resp.Issues = append(resp.Issues, CartRevalidationIssue{
					ListingID: item.ListingID,
					Code:      "COMPONENT_DISABLED",
					Message:   "Self-arrangement is not permitted for one of the selected components",
				})
				continue
			}
			custArrangedSet[compID] = true
		}

		for _, compID := range item.SelectedComponentIDs {
			vlc, exists := vlcMap[compID]
			if !exists || !vlc.IsEnabled {
				resp.IsValid = false
				resp.Issues = append(resp.Issues, CartRevalidationIssue{
					ListingID: item.ListingID,
					Code:      "COMPONENT_DISABLED",
					Message:   "A selected service component is no longer offered by the vendor",
				})
				continue
			}

			// Delivery radius check only applies when vendor provides the transport!
			if !custArrangedSet[compID] && vlc.ProvisionMode != models.ProvisionModeCustomerArranged {
				if vlc.ServiceRadiusKM != nil && *vlc.ServiceRadiusKM > 0 && item.DeliveryDistanceKM > *vlc.ServiceRadiusKM {
					resp.IsValid = false
					resp.Issues = append(resp.Issues, CartRevalidationIssue{
						ListingID: item.ListingID,
						Code:      "OUT_OF_RADIUS",
						Message:   fmt.Sprintf("Delivery distance (%.1f km) exceeds vendor maximum radius (%.1f km)", item.DeliveryDistanceKM, *vlc.ServiceRadiusKM),
					})
				}
			}
		}

		// Check required customer inputs for applicable components (both customer-arranged and selected/included/mandatory vendor-provided)
		selectedSet := make(map[uuid.UUID]bool)
		for _, sid := range item.SelectedComponentIDs {
			selectedSet[sid] = true
		}
		for _, vlc := range vlcList {
			if vlc.OfferingMode == models.OfferingModeNotOffered || vlc.ProvisionMode == models.ProvisionModeNotApplicable {
				continue
			}
			// Included-in-base add-ons are bundled seamlessly without extra requirement form fields.
			if vlc.OfferingMode == models.OfferingModeIncludedInBase {
				continue
			}
			isCustomerArranged := vlc.OfferingMode == models.OfferingModeCustomerArranged ||
				vlc.ProvisionMode == models.ProvisionModeCustomerArranged ||
				custArrangedSet[vlc.ComponentID]
			isSelected := selectedSet[vlc.ComponentID] || mandatorySet[vlc.ComponentID]
			if !isCustomerArranged && !isSelected {
				continue
			}

			reqFields, err := s.store.Packages().ListRequirementFields(ctx, vlc.ComponentID)
			if err == nil {
				for _, f := range reqFields {
					applies := false
					if isCustomerArranged {
						applies = f.AppliesTo == models.AppliesToWhenCustomerArranges ||
							f.AppliesTo == models.AppliesToAlways ||
							f.AppliesTo == models.AppliesToResponsibleParty
					} else {
						applies = f.AppliesTo == models.AppliesToWhenVendorProvides || f.AppliesTo == models.AppliesToAlways
					}
					if f.IsRequired && applies {
						val1, ok1 := item.CustomerInputs[f.FieldKey]
						val2, ok2 := item.CustomerInputs[fmt.Sprintf("%s_%s", vlc.ComponentID, f.FieldKey)]
						hasVal := (ok1 && strings.TrimSpace(fmt.Sprintf("%v", val1)) != "") || (ok2 && strings.TrimSpace(fmt.Sprintf("%v", val2)) != "")
						if !hasVal {
							resp.IsValid = false
							resp.Issues = append(resp.Issues, CartRevalidationIssue{
								ListingID: item.ListingID,
								Code:      "REQUIRED_FIELD_MISSING",
								Message:   fmt.Sprintf("Field '%s' is required", f.FieldLabel),
							})
						}
					}
				}
			}
		}

		// Compute fresh quote
		quote, err := s.CalculateQuote(ctx, item)
		if err == nil {
			resp.Quotes = append(resp.Quotes, quote)
			cartTotal += quote.GrandTotal
		}
	}

	resp.CartTotal = math.Round(cartTotal*100) / 100
	return resp, nil
}

// -----------------------------------------------------------------------------
// Checkout Splitting & Frozen Snapshot Engine
// -----------------------------------------------------------------------------

func extractDeliveryAddressText(raw json.RawMessage) string {
	if len(raw) == 0 {
		return ""
	}
	var asStr string
	if err := json.Unmarshal(raw, &asStr); err == nil && strings.TrimSpace(asStr) != "" {
		return strings.TrimSpace(asStr)
	}
	var m map[string]any
	if err := json.Unmarshal(raw, &m); err != nil {
		return ""
	}
	for _, k := range []string{"full_address", "address_line1", "address"} {
		if v, ok := m[k]; ok {
			if s := strings.TrimSpace(fmt.Sprintf("%v", v)); s != "" && s != "<nil>" {
				return s
			}
		}
	}
	return ""
}

func (s *orderService) ProcessCheckout(ctx context.Context, customerID uuid.UUID, req *CheckoutRequest) (*CheckoutResponse, error) {
	if len(req.Items) == 0 {
		return nil, errors.New("cannot checkout with an empty cart")
	}

	idemKey := strings.TrimSpace(req.IdempotencyKey)
	if idemKey != "" && s.store != nil && s.store.Packages() != nil {
		if existingMO, err := s.store.Packages().FindMasterOrderByIdempotencyKey(ctx, customerID, idemKey); err == nil && existingMO != nil {
			subs, _ := s.store.Orders().ListSubOrdersByMasterOrderID(ctx, existingMO.ID)
			return &CheckoutResponse{
				MasterOrderID:    existingMO.ID,
				PaymentReference: existingMO.PaymentReference,
				PaymentStatus:    existingMO.PaymentStatus,
				PaymentExpiresAt: existingMO.PaymentExpiresAt,
				GrandTotal:       existingMO.GrandTotal,
				SubOrders:        subs,
			}, nil
		}
	}

	checkoutAddr := extractDeliveryAddressText(req.DeliveryAddress)

	// 1. Revalidate all cart items
	quoteReqs := make([]*CartItemQuoteRequest, len(req.Items))
	for i, it := range req.Items {
		inputs := make(map[string]any, len(it.CustomerInputs)+1)
		for k, v := range it.CustomerInputs {
			inputs[k] = v
		}
		if checkoutAddr != "" {
			if cur, ok := inputs["delivery_address"]; !ok || strings.TrimSpace(fmt.Sprintf("%v", cur)) == "" {
				inputs["delivery_address"] = checkoutAddr
			}
		}
		it.CustomerInputs = inputs
		quoteReqs[i] = &CartItemQuoteRequest{
			ListingID:                    it.ListingID,
			VariationID:                  it.VariationID,
			Quantity:                     it.Quantity,
			SelectedComponentIDs:         it.SelectedComponentIDs,
			CustomerArrangedComponentIDs: it.CustomerArrangedComponentIDs,
			CustomerInputs:               inputs,
			DeliveryDistanceKM:           it.DeliveryDistanceKM,
			RentalStartAt:                it.RentalStartAt,
			RentalEndAt:                  it.RentalEndAt,
		}
	}

	reval, err := s.RevalidateCart(ctx, quoteReqs)
	if err != nil {
		return nil, fmt.Errorf("revalidation failed: %w", err)
	}
	if !reval.IsValid {
		issueMsgs := ""
		for _, issue := range reval.Issues {
			if issue.Code == "INSUFFICIENT_STOCK" || issue.Code == "OUT_OF_STOCK" {
				avail := 0.0
				if issue.AvailableQty != nil {
					avail = *issue.AvailableQty
				}
				return nil, &database.InsufficientStockError{Detail: database.InsufficientStockDetail{
					ListingID:    issue.ListingID,
					ListingTitle: issue.Message,
					RequestedQty: issue.RequestedQty,
					AvailableQty: avail,
					Unit:         issue.Unit,
				}}
			}
			if issue.Code == "STOCK_NOT_CONFIGURED" {
				return nil, database.ErrStockNotConfigured
			}
			issueMsgs += issue.Message + "; "
		}
		return nil, fmt.Errorf("cart revalidation failed: %s", issueMsgs)
	}

	// 2. Group items by vendor (keeping original item indices so addon_partner orders can link to their parent order)
	type vendorGroup struct {
		vendorID    uuid.UUID
		items       []*CheckoutItemRequest
		itemIndices []int
		quotes      []*ItemizedPriceBreakdown
		isPartner   bool
	}
	vendorGroups := make(map[uuid.UUID]*vendorGroup)
	var vendorOrder []uuid.UUID

	for i, it := range req.Items {
		q := reval.Quotes[i]
		vg, ok := vendorGroups[q.VendorID]
		if !ok {
			vg = &vendorGroup{
				vendorID:  q.VendorID,
				isPartner: strings.EqualFold(strings.TrimSpace(it.StackRole), "addon_partner"),
			}
			vendorGroups[q.VendorID] = vg
			vendorOrder = append(vendorOrder, q.VendorID)
		}
		vg.items = append(vg.items, it)
		vg.itemIndices = append(vg.itemIndices, i)
		vg.quotes = append(vg.quotes, q)
	}

	// Ensure primary vendor groups are created before addon_partner groups so parent_order_id resolves cleanly
	orderedVendors := make([]uuid.UUID, 0, len(vendorOrder))
	for _, vid := range vendorOrder {
		if !vendorGroups[vid].isPartner {
			orderedVendors = append(orderedVendors, vid)
		}
	}
	for _, vid := range vendorOrder {
		if vendorGroups[vid].isPartner {
			orderedVendors = append(orderedVendors, vid)
		}
	}
	vendorOrder = orderedVendors

	now := time.Now().UTC()
	masterOrderID := uuid.New()
	payRef := strings.TrimSpace(req.PaymentReference)
	selectedMethod := strings.ToUpper(strings.TrimSpace(req.PaymentMethod))
	isCOD := isCODOrConfirmFirstMethod(selectedMethod)

	// Enforce online-only payment when partner vendors are attached to an Order Stack
	hasPartnerVendors := false
	for _, it := range req.Items {
		if strings.EqualFold(strings.TrimSpace(it.StackRole), "addon_partner") {
			hasPartnerVendors = true
			break
		}
	}
	if hasPartnerVendors && isCOD {
		return nil, errors.New("Cash on Delivery is only available for single-vendor orders. Please choose UPI or Card for multi-vendor Order Stacks.")
	}

	var paymentStatus string
	var payExpiresAt *time.Time
	var vendorDueAt *time.Time
	if isCOD {
		paymentStatus = "pending"
		due := now.Add(s.vendorResponseDeadlineDuration(ctx))
		vendorDueAt = &due
		if payRef == "" {
			payRef = fmt.Sprintf("COD_%d_%s", now.Unix(), masterOrderID.String()[:8])
		}
	} else if req.AwaitOnlinePayment || payRef == "" {
		paymentStatus = "pending"
		exp := now.Add(s.onlinePaymentExpiryDuration(ctx))
		payExpiresAt = &exp
		if payRef == "" {
			payRef = fmt.Sprintf("PAY_PENDING_%d_%s", now.Unix(), masterOrderID.String()[:8])
		}
	} else {
		paymentStatus = "paid"
		due := now.Add(s.vendorResponseDeadlineDuration(ctx))
		vendorDueAt = &due
	}

	masterOrder := &models.MasterOrder{
		ID:               masterOrderID,
		CustomerID:       customerID,
		PaymentReference: payRef,
		PaymentStatus:    paymentStatus,
		GrandTotal:       reval.CartTotal,
		IdempotencyKey:   idemKey,
		PaymentExpiresAt: payExpiresAt,
	}

	var createdSubOrders []*models.AdminOrder
	var reserveOutcomes []database.StockReservationOutcome
	listingsByID := make(map[uuid.UUID]*models.ProductListing)

	// 3. Execute master order + vendor sub-orders + atomic stock/rental reservation in ONE transaction
	txErr := s.store.WithTx(ctx, func(txStore database.Store) error {
		if err := txStore.Packages().CreateMasterOrder(ctx, masterOrder); err != nil {
			return fmt.Errorf("failed to create master order: %w", err)
		}

		var reserveReqs []database.StockReservationItem
		subOrderByItemIdx := make(map[int]*models.AdminOrder)
		pickupByItemIdx := make(map[int]json.RawMessage)
		loadByItemIdx := make(map[int]json.RawMessage)

		for _, vendorID := range vendorOrder {
			vg := vendorGroups[vendorID]
			var vendorSubTotal float64
			var vendorCommission float64
			for _, q := range vg.quotes {
				vendorSubTotal += q.GrandTotal
				vendorCommission += q.PlatformFee
			}

			primaryListingID := vg.items[0].ListingID
			primaryListing, _ := s.getListing(ctx, primaryListingID)
			if primaryListing == nil {
				return database.ErrNotFound
			}
			listingsByID[primaryListingID] = primaryListing

			subOrderID := uuid.New()

			stackRole := "primary"
			var parentOrderID *uuid.UUID
			var linkedComponentID *uuid.UUID
			var pickupAddrJSON json.RawMessage
			var loadSummaryJSON json.RawMessage
			firstItem := vg.items[0]
			if strings.EqualFold(strings.TrimSpace(firstItem.StackRole), "addon_partner") {
				stackRole = "addon_partner"
				linkedComponentID = firstItem.LinkedComponentID
				if firstItem.ParentItemIndex != nil {
					if parentOrd, ok := subOrderByItemIdx[*firstItem.ParentItemIndex]; ok && parentOrd != nil {
						pid := parentOrd.ID
						parentOrderID = &pid
					}
					pickupAddrJSON = pickupByItemIdx[*firstItem.ParentItemIndex]
					loadSummaryJSON = loadByItemIdx[*firstItem.ParentItemIndex]
				}
			}

			snapshotData := map[string]interface{}{
				"snapshot_version":  1,
				"created_at":        now,
				"vendor_id":         vendorID.String(),
				"customer_id":       customerID.String(),
				"payment_reference": payRef,
				"delivery_address":  req.DeliveryAddress,
				"stack_role":        stackRole,
				"items":             vg.quotes,
				"frozen_rules": map[string]interface{}{
					"tax_rate":        0.05,
					"commission_rate": 0.05,
					"guaranteed_sla":  "48_hours",
				},
			}
			if parentOrderID != nil {
				snapshotData["parent_order_id"] = parentOrderID.String()
			}
			if len(pickupAddrJSON) > 0 {
				snapshotData["pickup_address"] = json.RawMessage(pickupAddrJSON)
			}
			if len(loadSummaryJSON) > 0 {
				snapshotData["load_summary"] = json.RawMessage(loadSummaryJSON)
			}
			if selectedMethod != "" {
				snapshotData["payment_method"] = selectedMethod
			}
			snapshotJSON, _ := json.Marshal(snapshotData)

			orderDetails := map[string]interface{}{
				"customer_notes": req.CustomerNotes,
				"item_count":     len(vg.items),
				"stack_role":     stackRole,
			}
			if parentOrderID != nil {
				orderDetails["parent_order_id"] = parentOrderID.String()
			}
			if len(pickupAddrJSON) > 0 {
				orderDetails["pickup_address"] = json.RawMessage(pickupAddrJSON)
			}
			if len(loadSummaryJSON) > 0 {
				orderDetails["load_summary"] = json.RawMessage(loadSummaryJSON)
			}
			if firstItem.VariationLabel != "" {
				orderDetails["variation_label"] = firstItem.VariationLabel
			}
			if selectedMethod != "" {
				orderDetails["payment_method"] = selectedMethod
			}
			detailsJSON, _ := json.Marshal(orderDetails)

			subOrderStatus := "pending"
			subOrderDueAt := vendorDueAt
			if stackRole == "addon_partner" && parentOrderID != nil {
				subOrderStatus = "awaiting_primary_acceptance"
				subOrderDueAt = nil
			}

			subOrder := &models.AdminOrder{
				ID:                    subOrderID,
				OrderType:             "product_order",
				CustomerID:            customerID,
				VendorID:              vendorID,
				ListingID:             &primaryListingID,
				ListingTitle:          primaryListing.Title,
				Status:                subOrderStatus,
				TotalAmount:           vendorSubTotal,
				CommissionAmount:      vendorCommission,
				OrderDetails:          detailsJSON,
				MasterOrderID:         &masterOrderID,
				StackRole:             stackRole,
				ParentOrderID:         parentOrderID,
				LinkedComponentID:     linkedComponentID,
				PickupAddress:         pickupAddrJSON,
				LoadSummary:           loadSummaryJSON,
				VariationID:           firstItem.VariationID,
				VariationLabel:        firstItem.VariationLabel,
				FulfillmentType:       "dynamic_packages",
				ConfigurationSnapshot: snapshotJSON,
				StockState:            models.OrderStockStateNone,
				PaymentExpiresAt:      payExpiresAt,
				VendorResponseDueAt:   subOrderDueAt,
				CreatedAt:             now,
				UpdatedAt:             now,
			}

			if err := txStore.Orders().CreateProductOrder(ctx, subOrder); err != nil {
				return fmt.Errorf("failed to create vendor sub-order: %w", err)
			}

			// Record primary order pickup address & load summary for any linked addon_partner sub-orders
			if stackRole == "primary" {
				pickupMap := map[string]interface{}{
					"vendor_id":     vendorID.String(),
					"business_name": primaryListing.VendorName,
				}
				if vReg, verr := s.store.Vendor().GetGlobalVendorRegistration(ctx, vendorID); verr == nil && vReg != nil {
					if strings.TrimSpace(vReg.BusinessName) != "" {
						pickupMap["business_name"] = vReg.BusinessName
					}
					if strings.TrimSpace(vReg.ContactPhone) != "" {
						pickupMap["phone"] = vReg.ContactPhone
					}
					if len(vReg.BusinessAddress) > 0 {
						pickupMap["business_address"] = json.RawMessage(vReg.BusinessAddress)
					}
				}
				pBytes, _ := json.Marshal(pickupMap)
				for idxPos, origIdx := range vg.itemIndices {
					subOrderByItemIdx[origIdx] = subOrder
					pickupByItemIdx[origIdx] = pBytes
					it := vg.items[idxPos]
					itemTitle := primaryListing.Title
					if it.VariationLabel != "" {
						itemTitle = fmt.Sprintf("%s (%s)", itemTitle, it.VariationLabel)
					}
					lBytes, _ := json.Marshal(map[string]interface{}{
						"item":     itemTitle,
						"quantity": it.Quantity,
						"unit":     primaryListing.PricingUnit,
					})
					loadByItemIdx[origIdx] = lBytes
				}
			}

			var selComps []*models.OrderSelectedComponent
			hasTransport := false
			hasUnloading := false
			hasLoading := false

			for i, it := range vg.items {
				if itListing, lErr := s.getListing(ctx, it.ListingID); lErr == nil && itListing != nil {
					listingsByID[it.ListingID] = itListing
				}
				q := vg.quotes[i]
				inputsJSON, _ := json.Marshal(it.CustomerInputs)

				reserveReqs = append(reserveReqs, database.StockReservationItem{
					OrderID:        subOrderID,
					MasterOrderID:  &masterOrderID,
					CustomerID:     customerID,
					ListingID:      it.ListingID,
					Quantity:       it.Quantity,
					RentalStartAt:  it.RentalStartAt,
					RentalEndAt:    it.RentalEndAt,
					IdempotencyKey: fmt.Sprintf("checkout:%s:%s:%s:%d", masterOrderID, subOrderID, it.ListingID, i),
					Reason:         "Reserved on checkout submission",
				})

				custArrangedReqSet := make(map[uuid.UUID]bool, len(it.CustomerArrangedComponentIDs))
				for _, cid := range it.CustomerArrangedComponentIDs {
					custArrangedReqSet[cid] = true
				}
				vlcList, _ := s.resolveEffectiveListingComponents(ctx, it.ListingID, uuid.Nil)
				componentIDByKey := make(map[string]uuid.UUID, len(vlcList))
				modeByKey := make(map[string]string, len(vlcList))
				for _, vlc := range vlcList {
					if vlc.Component != nil && vlc.ComponentID != uuid.Nil {
						k := strings.ToLower(strings.TrimSpace(vlc.Component.ComponentKey))
						componentIDByKey[k] = vlc.ComponentID
						if vlc.OfferingMode == models.OfferingModeCustomerArranged ||
							vlc.ProvisionMode == models.ProvisionModeCustomerArranged ||
							(custArrangedReqSet[vlc.ComponentID] && vlc.OfferingMode != models.OfferingModeIncludedInBase) {
							modeByKey[k] = models.ProvisionModeCustomerArranged
						} else {
							modeByKey[k] = models.ProvisionModeVendorProvided
						}
					}
				}

				seenCompIDs := make(map[uuid.UUID]bool)
				for slug, cost := range q.ComponentCosts {
					slugLower := strings.ToLower(strings.TrimSpace(slug))
					compID, hasRealComp := componentIDByKey[slugLower]
					if !hasRealComp {
						if comp, cerr := s.store.Packages().GetServiceComponentByKey(ctx, slugLower); cerr == nil && comp != nil {
							compID = comp.ID
							hasRealComp = true
						}
					}
					if !hasRealComp || compID == uuid.Nil || seenCompIDs[compID] {
						continue
					}
					seenCompIDs[compID] = true

					provMode := modeByKey[slugLower]
					if provMode == "" {
						provMode = models.ProvisionModeVendorProvided
					}
					if provMode == models.ProvisionModeVendorProvided {
						if strings.Contains(slugLower, "transport") {
							hasTransport = true
						}
						if strings.Contains(slugLower, "unload") {
							hasUnloading = true
						}
						if strings.Contains(slugLower, "load") && !strings.Contains(slugLower, "unload") {
							hasLoading = true
						}
					}
					selComps = append(selComps, &models.OrderSelectedComponent{
						ID:             uuid.New(),
						OrderID:        subOrderID,
						ComponentID:    compID,
						ComponentKey:   slug,
						ProvisionMode:  provMode,
						UnitPrice:      cost,
						TotalPrice:     cost,
						CustomerInputs: inputsJSON,
					})
				}

				for _, vlc := range vlcList {
					if (vlc.OfferingMode == models.OfferingModeCustomerArranged || vlc.ProvisionMode == models.ProvisionModeCustomerArranged) &&
						vlc.Component != nil && vlc.ComponentID != uuid.Nil && !seenCompIDs[vlc.ComponentID] {
						seenCompIDs[vlc.ComponentID] = true
						selComps = append(selComps, &models.OrderSelectedComponent{
							ID:             uuid.New(),
							OrderID:        subOrderID,
							ComponentID:    vlc.ComponentID,
							ComponentKey:   vlc.Component.ComponentKey,
							ProvisionMode:  models.ProvisionModeCustomerArranged,
							UnitPrice:      0.0,
							TotalPrice:     0.0,
							CustomerInputs: inputsJSON,
						})
					}
				}
			}
			if err := txStore.Packages().SaveOrderSelectedComponents(ctx, subOrderID, selComps); err != nil {
				return fmt.Errorf("failed to save selected components for sub-order %s: %w", subOrderID, err)
			}

			stages := buildDynamicStagesForSubOrder(subOrderID, hasLoading, hasTransport, hasUnloading)
			if err := txStore.Packages().CreateOrderStageInstances(ctx, stages); err != nil {
				return fmt.Errorf("failed to create stage instances for sub-order %s: %w", subOrderID, err)
			}
			createdSubOrders = append(createdSubOrders, subOrder)
		}

		if txStore.Inventory() != nil && len(reserveReqs) > 0 {
			ocs, rerr := txStore.Inventory().ReserveOrderStock(ctx, reserveReqs)
			if rerr != nil {
				return rerr
			}
			reserveOutcomes = ocs
			stateByOrder := make(map[uuid.UUID]string, len(ocs))
			for _, oc := range ocs {
				if oc.StockState == models.OrderStockStateReserved {
					stateByOrder[oc.OrderID] = models.OrderStockStateReserved
				}
			}
			for _, so := range createdSubOrders {
				if st := stateByOrder[so.ID]; st != "" {
					so.StockState = st
				}
			}
		}

		return nil
	})
	if txErr != nil {
		return nil, txErr
	}

	s.notifyStockCrossings(ctx, listingsByID, reserveOutcomes)

	return &CheckoutResponse{
		MasterOrderID:    masterOrderID,
		PaymentReference: payRef,
		PaymentStatus:    paymentStatus,
		PaymentExpiresAt: payExpiresAt,
		GrandTotal:       reval.CartTotal,
		SubOrders:        createdSubOrders,
	}, nil
}

func buildDynamicStagesForSubOrder(subOrderID uuid.UUID, hasLoading, hasTransport, hasUnloading bool) []*models.OrderStageInstance {
	var stages []*models.OrderStageInstance
	seq := 1
	add := func(key, name, status, role string) {
		stages = append(stages, &models.OrderStageInstance{
			ID:            uuid.New(),
			OrderID:       subOrderID,
			StageKey:      key,
			StageName:     name,
			SequenceOrder: seq,
			Status:        status,
			AssignedRole:  role,
		})
		seq++
	}

	add("PLACED", "Order Placed", models.StageStatusCompleted, models.StageRoleCustomer)
	add("CONFIRMED", "Vendor Order Confirmation", models.StageStatusActive, models.StageRoleVendor)
	add("PACKED", "Goods Packed & Ready", models.StageStatusPending, models.StageRoleVendor)
	if hasLoading {
		add("LOADING", "Goods Loading Verified", models.StageStatusPending, models.StageRoleVendor)
	}
	if hasTransport {
		add("DRIVER_ASSIGNED", "Driver & Vehicle Assigned", models.StageStatusPending, models.StageRoleVendor)
		add("IN_TRANSIT", "In Transit to Site", models.StageStatusPending, models.StageRoleDriver)
		add("ARRIVED", "Arrived at Delivery Site", models.StageStatusPending, models.StageRoleDriver)
		if hasUnloading {
			add("UNLOADED", "Site Unloading Verified", models.StageStatusPending, models.StageRoleDriver)
		}
		add("DELIVERED", "Delivered (OTP Verified)", models.StageStatusPending, models.StageRoleDriver)
	} else {
		add("READY_FOR_PICKUP", "Ready for Customer Pickup", models.StageStatusPending, models.StageRoleVendor)
		add("PICKED_UP", "Picked Up by Customer", models.StageStatusPending, models.StageRoleVendor)
		if hasUnloading {
			add("UNLOADED", "Site Unloading Verified", models.StageStatusPending, models.StageRoleVendor)
		}
	}
	add("COMPLETED", "Order Completed & Settled", models.StageStatusPending, models.StageRoleCustomer)
	return stages
}

func (s *orderService) GetMasterOrder(ctx context.Context, customerID, masterOrderID uuid.UUID) (*models.MasterOrder, error) {
	mo, err := s.store.Packages().GetMasterOrder(ctx, masterOrderID)
	if err != nil {
		return nil, err
	}
	if mo.CustomerID != customerID {
		return nil, errors.New("unauthorized access to master order")
	}
	subOrders, _ := s.store.Orders().ListCustomerOrders(ctx, customerID)
	var matched []*models.AdminOrder
	for _, so := range subOrders {
		if so.MasterOrderID != nil && *so.MasterOrderID == masterOrderID {
			matched = append(matched, so)
		}
	}
	mo.SubOrders = matched
	return mo, nil
}

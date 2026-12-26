package servicemgmt

import (
	"context"
	"encoding/json"
	"math"
	"net/http"
	"sort"
	"strings"
	"time"
	"unicode"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/pkg/response"

	"github.com/google/uuid"
)

type AlternativeVendorsRequest struct {
	ListingID            uuid.UUID              `json:"listing_id"`
	CategoryID           *uuid.UUID             `json:"category_id,omitempty"`
	RequestedQty         float64                `json:"requested_qty"`
	SelectedComponentIDs []uuid.UUID            `json:"selected_component_ids,omitempty"`
	CustomerInputs       map[string]interface{} `json:"customer_inputs,omitempty"`
	DeliveryDistanceKM   float64                `json:"delivery_distance_km,omitempty"`
	Lat                  *float64               `json:"lat,omitempty"`
	Lng                  *float64               `json:"lng,omitempty"`
	RentalStartAt        *time.Time             `json:"rental_start_at,omitempty"`
	RentalEndAt          *time.Time             `json:"rental_end_at,omitempty"`
}

type AlternativeVendorCandidate struct {
	Listing             PublicCatalogListing          `json:"listing"`
	VendorBusinessName  string                        `json:"vendor_business_name"`
	ExactProductMatch   bool                          `json:"exact_product_match"`
	MatchLabel          string                        `json:"match_label"` // exact_product | similar_variant
	CanFulfillFullOrder bool                          `json:"can_fulfill_full_order"`
	FulfillableQty      float64                       `json:"fulfillable_qty"`
	RequestedQty        float64                       `json:"requested_qty"`
	UnitPrice           float64                       `json:"unit_price"`
	BaseMaterialPrice   float64                       `json:"base_material_price"`
	ComponentsTotal     float64                       `json:"components_total"`
	PlatformFee         float64                       `json:"platform_fee"`
	TaxAmount           float64                       `json:"tax_amount"`
	EstimatedGrandTotal float64                       `json:"estimated_grand_total"`
	Components          []AlternativeComponentSummary `json:"components,omitempty"`
}

type AlternativeComponentSummary struct {
	ComponentID   uuid.UUID `json:"component_id"`
	ComponentKey  string    `json:"component_key"`
	DisplayName   string    `json:"display_name"`
	OfferingMode  string    `json:"offering_mode"`
	ProvisionMode string    `json:"provision_mode"`
	CalculatedFee float64   `json:"calculated_fee"`
}

type AlternativeVendorsResponse struct {
	ReferenceListingID  uuid.UUID                    `json:"reference_listing_id"`
	ReferenceCategoryID uuid.UUID                    `json:"reference_category_id"`
	ReferenceTitle      string                       `json:"reference_title"`
	RequestedQty        float64                      `json:"requested_qty"`
	FullFulfillment     []AlternativeVendorCandidate `json:"full_fulfillment_vendors"`
	PartialStockOnly    []AlternativeVendorCandidate `json:"partial_stock_vendors"`
}

func normalizeMatchTokens(s string) map[string]bool {
	out := make(map[string]bool)
	cleaned := strings.Map(func(r rune) rune {
		if unicode.IsLetter(r) || unicode.IsDigit(r) || unicode.IsSpace(r) {
			return unicode.ToLower(r)
		}
		return ' '
	}, s)
	for _, tok := range strings.Fields(cleaned) {
		if len(tok) > 1 {
			out[tok] = true
		}
	}
	return out
}

func isExactProductIdentity(refTitle, candTitle string) bool {
	rt := strings.ToLower(strings.TrimSpace(refTitle))
	ct := strings.ToLower(strings.TrimSpace(candTitle))
	if rt == "" || ct == "" {
		return false
	}
	if rt == ct {
		return true
	}
	refToks := normalizeMatchTokens(rt)
	candToks := normalizeMatchTokens(ct)
	if len(refToks) == 0 || len(candToks) == 0 {
		return false
	}
	overlap := 0
	for k := range refToks {
		if candToks[k] {
			overlap++
		}
	}
	return overlap == len(refToks) && overlap == len(candToks)
}

// FindAlternativeVendors matches eligible vendors using all 7 criteria:
//  1. Same Admin predefined category_id (never category_id-loosened)
//  2. Normalized product/service identity match scoring
//  3. Same listing_type and exact pricing_unit
//  4. Dual-gate approved vendor (Global Vendor Registration + Main Service application)
//  5. Active, approved, non-deleted, available listing
//  6. Delivery/service-area coverage & effective radius
//  7. Confirmed available stock (NULL stock excluded from both lists; partial separated)
func (s *serviceMgmt) FindAlternativeVendors(ctx context.Context, req *AlternativeVendorsRequest) (*AlternativeVendorsResponse, error) {
	if req == nil || req.ListingID == uuid.Nil {
		return nil, database.ErrNotFound
	}
	qty := req.RequestedQty
	if qty <= 0 {
		qty = 1
	}

	refListing, err := s.store.Admin().GetListing(ctx, req.ListingID)
	if err != nil || refListing == nil {
		refListing, err = s.store.Vendor().GetListing(ctx, req.ListingID)
		if err != nil || refListing == nil {
			return nil, database.ErrNotFound
		}
	}

	cats, err := s.store.Admin().ListCategories(ctx)
	if err != nil {
		return nil, err
	}
	byID := buildCategoryMap(cats)
	activeCats, ancestors := buildCategoryAncestors(cats)

	targetCatID := refListing.CategoryID
	if req.CategoryID != nil && *req.CategoryID != uuid.Nil {
		targetCatID = *req.CategoryID
	}

	regs, _, err := s.store.Admin().ListGlobalVendorRegistrations(ctx, "approved", 2000, 0)
	if err != nil {
		return nil, err
	}
	approvedVendors := make(map[uuid.UUID]*models.GlobalVendorRegistration, len(regs))
	for _, r := range regs {
		if r != nil && strings.EqualFold(r.Status, "approved") {
			approvedVendors[r.UserID] = r
		}
	}

	// Build service-level VendorApplication status index for dual-gate check
	apps, _, appErr := s.store.Admin().ListVendorApplications(ctx, "", 2000, 0)
	hasAppsTable := appErr == nil && len(apps) > 0
	approvedServiceApps := make(map[string]bool)
	if hasAppsTable {
		for _, a := range apps {
			if a != nil && a.CategoryID != nil && strings.EqualFold(a.Status, "approved") {
				approvedServiceApps[a.UserID.String()+"|"+a.CategoryID.String()] = true
			}
		}
	}

	rawListings, _, err := s.store.Admin().ListListings(ctx, "approved", 2000, 0)
	if err != nil {
		return nil, err
	}

	// Fallback for in-memory stores where Admin().ListGlobalVendorRegistrations doesn't mirror Vendor() registrations
	if len(approvedVendors) == 0 {
		checked := make(map[uuid.UUID]bool)
		for _, l := range rawListings {
			if l == nil || checked[l.VendorID] {
				continue
			}
			checked[l.VendorID] = true
			if reg, rerr := s.store.Vendor().GetGlobalVendorRegistration(ctx, l.VendorID); rerr == nil && reg != nil && strings.EqualFold(reg.Status, "approved") {
				approvedVendors[l.VendorID] = reg
			}
		}
	}

	chain := ancestors[targetCatID]
	var rootServiceID uuid.UUID
	if len(chain) > 0 {
		rootServiceID = chain[len(chain)-1]
	}

	refType := strings.ToLower(strings.TrimSpace(refListing.ListingType))
	refUnit := strings.ToLower(strings.TrimSpace(refListing.PricingUnit))

	vendorCatsByVendor := s.loadVendorCategoryMapsForListings(ctx, rawListings)
	selectedCompSet := make(map[uuid.UUID]bool, len(req.SelectedComponentIDs))
	for _, cid := range req.SelectedComponentIDs {
		if cid != uuid.Nil {
			selectedCompSet[cid] = true
		}
	}

	resp := &AlternativeVendorsResponse{
		ReferenceListingID:  refListing.ID,
		ReferenceCategoryID: targetCatID,
		ReferenceTitle:      refListing.Title,
		RequestedQty:        qty,
		FullFulfillment:     []AlternativeVendorCandidate{},
		PartialStockOnly:    []AlternativeVendorCandidate{},
	}

	for _, cand := range rawListings {
		// Gate 5: Active, non-deleted, approved, non-self
		if cand == nil || cand.ID == refListing.ID || cand.DeletedAt != nil || !cand.IsActive || !strings.EqualFold(cand.ApprovalStatus, "approved") {
			continue
		}
		// Gate 1: Exact same Admin Predefined Service category_id + active category chain
		if cand.CategoryID != targetCatID || !activeCats[cand.CategoryID] {
			continue
		}
		// Gate 3: Compatible listing_type and exact same pricing_unit
		if strings.ToLower(strings.TrimSpace(cand.ListingType)) != refType {
			continue
		}
		if strings.ToLower(strings.TrimSpace(cand.PricingUnit)) != refUnit {
			continue
		}
		// Gate 4: Dual-gate vendor approval
		reg, gOk := approvedVendors[cand.VendorID]
		if !gOk || reg == nil {
			continue
		}
		if hasAppsTable && rootServiceID != uuid.Nil {
			if !approvedServiceApps[cand.VendorID.String()+"|"+rootServiceID.String()] {
				continue
			}
		} else if rootServiceID != uuid.Nil && s.store.Vendor() != nil {
			if svcApp, aerr := s.store.Vendor().GetVendorServiceApplication(ctx, cand.VendorID, rootServiceID); aerr == nil && svcApp != nil && !strings.EqualFold(svcApp.Status, "approved") {
				continue
			}
		}

		// Gate 5b + Gate 6: listing rules & service-area coverage
		rulesAvail, listingRadius := listingAvailabilityAndRadiusForAlternative(cand)
		if !rulesAvail {
			continue
		}
		geo := extractVendorGeo(reg)
		deliverable, distPtr, effRadPtr, withinPtr := evalVendorDelivery(geo, listingRadius, req.Lat, req.Lng)
		if !deliverable {
			continue
		}

		// Gate 7: Explicit stock mode & NULL stock safety (NULL stock is NEVER recommended)
		mode := models.EffectiveStockTrackingMode(cand)
		if mode == models.StockModeUntracked {
			continue
		}

		canFull := false
		var fulfillableQty float64

		switch mode {
		case models.StockModeUnlimited:
			if err := models.ValidateListingQuantityRules(cand, qty); err != nil {
				continue
			}
			canFull = true
			fulfillableQty = qty
		case models.StockModeTracked:
			if cand.AvailableStock == nil || *cand.AvailableStock <= 0 {
				continue
			}
			avail := *cand.AvailableStock
			if strings.EqualFold(cand.ListingType, "rental") && req.RentalStartAt != nil && req.RentalEndAt != nil && s.store.Inventory() != nil {
				if used, uerr := s.store.Inventory().GetRentalReservedUnits(ctx, cand.ID, *req.RentalStartAt, *req.RentalEndAt); uerr == nil {
					avail = math.Max(0, avail-used)
				}
			}
			if avail <= 0 {
				continue
			}
			canFull = avail+1e-9 >= qty && models.ValidateListingQuantityRules(cand, qty) == nil
			if canFull {
				fulfillableQty = qty
			} else {
				fulfillableQty = avail
				if cand.MaxOrderQuantity != nil && *cand.MaxOrderQuantity > 0 && fulfillableQty > *cand.MaxOrderQuantity {
					fulfillableQty = *cand.MaxOrderQuantity
				}
			}
		}

		if fulfillableQty <= 0 {
			continue
		}

		unitPrice := cand.FinalPrice
		if unitPrice <= 0 {
			unitPrice = cand.UnitPrice
		}
		distKM := req.DeliveryDistanceKM
		if distPtr != nil && *distPtr > 0 {
			distKM = *distPtr
		}

		baseMat, compTotal, compSummaries := s.quoteCandidateComponents(ctx, cand, fulfillableQty, distKM, selectedCompSet)
		subTotal := math.Round((baseMat+compTotal)*100) / 100
		platFee := math.Round(subTotal*0.05*100) / 100
		taxAmt := math.Round(subTotal*0.05*100) / 100
		grand := math.Round((subTotal+platFee+taxAmt)*100) / 100

		pub := toPublicCatalogListing(cand, vendorCatsByVendor[cand.VendorID], ancestors[cand.CategoryID], byID, distPtr, effRadPtr, withinPtr)
		exactMatch := isExactProductIdentity(refListing.Title, cand.Title)
		matchLabel := "similar_variant"
		if exactMatch {
			matchLabel = "exact_product"
		}

		bizName := reg.BusinessName
		if bizName == "" {
			bizName = cand.VendorName
		}

		entry := AlternativeVendorCandidate{
			Listing:             pub,
			VendorBusinessName:  bizName,
			ExactProductMatch:   exactMatch,
			MatchLabel:          matchLabel,
			CanFulfillFullOrder: canFull,
			FulfillableQty:      fulfillableQty,
			RequestedQty:        qty,
			UnitPrice:           unitPrice,
			BaseMaterialPrice:   baseMat,
			ComponentsTotal:     compTotal,
			PlatformFee:         platFee,
			TaxAmount:           taxAmt,
			EstimatedGrandTotal: grand,
			Components:          compSummaries,
		}

		if canFull {
			resp.FullFulfillment = append(resp.FullFulfillment, entry)
		} else {
			resp.PartialStockOnly = append(resp.PartialStockOnly, entry)
		}
	}

	sortCandidates := func(list []AlternativeVendorCandidate) {
		sort.SliceStable(list, func(i, j int) bool {
			if list[i].ExactProductMatch != list[j].ExactProductMatch {
				return list[i].ExactProductMatch
			}
			di, dj := 999999.0, 999999.0
			if list[i].Listing.DistanceKM != nil {
				di = *list[i].Listing.DistanceKM
			}
			if list[j].Listing.DistanceKM != nil {
				dj = *list[j].Listing.DistanceKM
			}
			if math.Abs(di-dj) > 0.01 {
				return di < dj
			}
			return list[i].EstimatedGrandTotal < list[j].EstimatedGrandTotal
		})
	}
	sortCandidates(resp.FullFulfillment)
	sortCandidates(resp.PartialStockOnly)

	return resp, nil
}

func listingAvailabilityAndRadiusForAlternative(l *models.ProductListing) (bool, float64) {
	if l == nil || l.DeletedAt != nil || !l.IsActive || !strings.EqualFold(l.ApprovalStatus, "approved") {
		return false, 0
	}
	var listingRadius float64
	if len(l.ServiceRules) > 0 {
		var rules map[string]interface{}
		if json.Unmarshal(l.ServiceRules, &rules) == nil {
			if rawAvail, exists := rules["is_available"]; exists {
				if isAvail, ok := rawAvail.(bool); ok && !isAvail {
					return false, 0
				}
			}
			if rawRad, exists := rules["service_radius_km"]; exists {
				if rad, ok := asFloat64(rawRad); ok && rad > 0 {
					listingRadius = rad
				}
			}
		}
	}
	return true, listingRadius
}

func (s *serviceMgmt) quoteCandidateComponents(
	ctx context.Context,
	cand *models.ProductListing,
	qty float64,
	distanceKM float64,
	selectedCompSet map[uuid.UUID]bool,
) (baseMat float64, compTotal float64, summaries []AlternativeComponentSummary) {
	unitPrice := cand.FinalPrice
	if unitPrice <= 0 {
		unitPrice = cand.UnitPrice
	}
	baseMat = math.Round(qty*unitPrice*100) / 100

	if s.store == nil || s.store.Packages() == nil {
		return baseMat, 0, nil
	}

	mappings, _ := database.ResolveActiveComponentsForCategory(ctx, s.store, cand.CategoryID)
	mandatorySet := make(map[uuid.UUID]bool)
	for _, m := range mappings {
		if m != nil && m.IsMandatory {
			mandatorySet[m.ComponentID] = true
		}
	}

	vlcs, _ := s.store.Packages().ListComponentsForListing(ctx, cand.ID)
	for _, vlc := range vlcs {
		if vlc == nil || !vlc.IsEnabled || vlc.OfferingMode == models.OfferingModeNotOffered {
			continue
		}
		key := vlc.ComponentID.String()
		name := key
		pricingType := models.PricingTypeFixedFlat
		if vlc.Component != nil {
			key = vlc.Component.ComponentKey
			name = vlc.Component.DisplayName
			pricingType = vlc.Component.PricingType
		} else if comp, err := s.store.Packages().GetServiceComponent(ctx, vlc.ComponentID); err == nil && comp != nil {
			key = comp.ComponentKey
			name = comp.DisplayName
			pricingType = comp.PricingType
		}

		isFree := vlc.OfferingMode == models.OfferingModeIncludedInBase ||
			vlc.OfferingMode == models.OfferingModeCustomerArranged ||
			vlc.ProvisionMode == models.ProvisionModeCustomerArranged ||
			vlc.ProvisionMode == models.ProvisionModeNotApplicable

		isSelected := mandatorySet[vlc.ComponentID] || selectedCompSet[vlc.ComponentID] || isFree
		if !isSelected {
			continue
		}

		var fee float64
		if !isFree {
			var pConf struct {
				BaseFee   float64 `json:"base_fee"`
				UnitRate  float64 `json:"unit_rate"`
				PerKmRate float64 `json:"per_km_rate"`
			}
			if len(vlc.PricingConfig) > 0 {
				_ = json.Unmarshal(vlc.PricingConfig, &pConf)
			}
			fee = pConf.BaseFee
			switch pricingType {
			case models.PricingTypeDistanceMatrix:
				if distanceKM > 0 && pConf.PerKmRate > 0 {
					fee += distanceKM * pConf.PerKmRate
				}
			case models.PricingTypeTieredSlab, models.PricingTypeUnitMultiplier:
				if pConf.UnitRate > 0 {
					fee += qty * pConf.UnitRate
				}
			}
			fee = math.Round(fee*100) / 100
			compTotal += fee
		}

		summaries = append(summaries, AlternativeComponentSummary{
			ComponentID:   vlc.ComponentID,
			ComponentKey:  key,
			DisplayName:   name,
			OfferingMode:  vlc.OfferingMode,
			ProvisionMode: vlc.ProvisionMode,
			CalculatedFee: fee,
		})
	}
	compTotal = math.Round(compTotal*100) / 100
	return baseMat, compTotal, summaries
}

func (h *Handler) HandleFindAlternativeVendors(w http.ResponseWriter, r *http.Request) {
	var req AlternativeVendorsRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_REQUEST")
		return
	}
	res, err := h.service.FindAlternativeVendors(r.Context(), &req)
	if err != nil {
		if err == database.ErrNotFound {
			response.NotFound(w, "Reference listing not found")
			return
		}
		response.BadRequest(w, err.Error(), "ALTERNATIVE_VENDORS_FAILED")
		return
	}
	response.OK(w, res)
}

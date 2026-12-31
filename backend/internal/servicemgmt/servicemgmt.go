package servicemgmt

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/pkg/response"

	"github.com/google/uuid"
)

// PublicVendorSummary represents safe, public-only vendor catalog metadata.
// Never exposes KYC documents, PAN/GST/Aadhaar, phone/email, or street addresses.
type PublicVendorSummary struct {
	VendorID           uuid.UUID   `json:"vendor_id"`
	BusinessName       string      `json:"business_name"`
	BusinessType       string      `json:"business_type,omitempty"`
	LogoURL            string      `json:"logo_url,omitempty"`
	City               string      `json:"city,omitempty"`
	OperatingLocations []string    `json:"operating_locations,omitempty"`
	CategoryIDs        []uuid.UUID `json:"category_ids"`
	ListingCount       int         `json:"listing_count"`
	MatchingCount      int         `json:"matching_count,omitempty"`
	MinPrice           float64     `json:"min_price"`
	MaxPrice           float64     `json:"max_price"`
	CoverageRadiusKM   *float64    `json:"coverage_radius_km,omitempty"`
	DistanceKM         *float64    `json:"distance_km,omitempty"`
	WithinRadius       *bool       `json:"within_radius,omitempty"`
}

// PublicCategorySummary exposes only customer-safe category metadata (no admin audit/deletion fields).
type PublicCategorySummary struct {
	ID                    uuid.UUID  `json:"id"`
	ParentID              *uuid.UUID `json:"parent_id,omitempty"`
	Name                  string     `json:"name"`
	Slug                  string     `json:"slug"`
	Description           string     `json:"description,omitempty"`
	IconURL               string     `json:"icon_url,omitempty"`
	SortOrder             int        `json:"sort_order"`
	CategoryType          string     `json:"category_type"`
	PermittedListingTypes []string   `json:"permitted_listing_types"`
	AllowListings         bool       `json:"allow_listings"`
}

// PublicVendorCategory exposes only customer-safe vendor-specific category metadata
// isolated to a single approved vendor.
type PublicVendorCategory struct {
	ID            uuid.UUID  `json:"id"`
	VendorID      uuid.UUID  `json:"vendor_id"`
	MainServiceID uuid.UUID  `json:"main_service_id"`
	ParentID      *uuid.UUID `json:"parent_id,omitempty"`
	Name          string     `json:"name"`
	Description   string     `json:"description,omitempty"`
	SortOrder     int        `json:"sort_order"`
	ListingCount  int        `json:"listing_count"`
}

// PublicCatalogListing exposes only customer-safe listing data (never admin review_notes or deleted_at).
type PublicCatalogListing struct {
	ID                         uuid.UUID       `json:"id"`
	VendorID                   uuid.UUID       `json:"vendor_id"`
	VendorName                 string          `json:"vendor_name,omitempty"`
	CategoryID                 uuid.UUID       `json:"category_id"`
	CategoryName               string          `json:"category_name,omitempty"`
	VendorCategoryID           *uuid.UUID      `json:"vendor_category_id,omitempty"`
	VendorCategoryName         string          `json:"vendor_category_name,omitempty"`
	VendorCategoryPath         string          `json:"vendor_category_path,omitempty"`
	Title                      string          `json:"title"`
	Description                string          `json:"description,omitempty"`
	ListingType                string          `json:"listing_type"`
	UnitPrice                  float64         `json:"unit_price"`
	RegularPrice               float64         `json:"regular_price"`
	DiscountType               string          `json:"discount_type"`
	DiscountValue              float64         `json:"discount_value"`
	FinalPrice                 float64         `json:"final_price"`
	PricingUnit                string          `json:"pricing_unit"`
	MinOrderQuantity           float64         `json:"min_order_quantity"`
	MaxOrderQuantity           *float64        `json:"max_order_quantity,omitempty"`
	MinOrderValue              *float64        `json:"min_order_value,omitempty"`
	AvailableStock             *float64        `json:"available_stock,omitempty"`
	StockTrackingMode          string          `json:"stock_tracking_mode,omitempty"`
	ReservedStock              float64         `json:"reserved_stock,omitempty"`
	LowStockThreshold          *float64        `json:"low_stock_threshold,omitempty"`
	EffectiveLowStockThreshold float64         `json:"effective_low_stock_threshold,omitempty"`
	QuantityStep               float64         `json:"quantity_step,omitempty"`
	StockVersion               int             `json:"stock_version,omitempty"`
	AvailabilityStatus         string          `json:"availability_status,omitempty"`
	AvailabilityLabel          string          `json:"availability_label,omitempty"`
	IsOrderable                bool            `json:"is_orderable"`
	HasTransportation          bool            `json:"has_transportation"`
	TransportationFee          float64         `json:"transportation_fee"`
	ProvidedComponents         []string                   `json:"provided_components,omitempty"`
	NotProvidedComponents      []string                   `json:"not_provided_components,omitempty"`
	Variations                 []*models.ListingVariation `json:"variations,omitempty"`
	ServiceRules               json.RawMessage            `json:"service_rules,omitempty"`
	Images                     []string        `json:"images"`
	IsAvailable                bool            `json:"is_available"`
	DistanceKM                 *float64        `json:"distance_km,omitempty"`
	WithinRadius               *bool           `json:"within_radius,omitempty"`
	EffectiveRadiusKM          *float64        `json:"effective_radius_km,omitempty"`
}

type VendorCatalogResponse struct {
	Vendors              []PublicVendorSummary `json:"vendors"`
	Total                int                   `json:"total"`
	CategoryVendorCounts map[string]int        `json:"category_vendor_counts"`
	LocationVerified     bool                  `json:"location_verified"`
	LocationNotice       string                `json:"location_notice,omitempty"`
}

type CatalogSearchResponse struct {
	Query            string                  `json:"query"`
	Categories       []PublicCategorySummary `json:"categories"`
	Listings         []PublicCatalogListing  `json:"listings"`
	Vendors          []PublicVendorSummary   `json:"vendors"`
	LocationVerified bool                    `json:"location_verified"`
	LocationNotice   string                  `json:"location_notice,omitempty"`
}

type VendorPublicCatalogueResponse struct {
	Vendor                   PublicVendorSummary     `json:"vendor"`
	LocationVerified         bool                    `json:"location_verified"`
	LocationNotice           string                  `json:"location_notice,omitempty"`
	Categories               []PublicCategorySummary `json:"categories"`
	VendorCategories         []PublicVendorCategory  `json:"vendor_categories"`
	MatchedCategoryIDs       []uuid.UUID             `json:"matched_category_ids,omitempty"`
	MatchedVendorCategoryIDs []uuid.UUID             `json:"matched_vendor_category_ids,omitempty"`
	MatchedListingIDs        []uuid.UUID             `json:"matched_listing_ids,omitempty"`
	Listings                 []PublicCatalogListing  `json:"listings"`
}

type Service interface {
	ListMainServices(ctx context.Context) ([]*models.ServiceCategory, error)
	ListCategoryTree(ctx context.Context, parentID *uuid.UUID, flat bool) ([]PublicCategorySummary, error)
	GetCategory(ctx context.Context, id uuid.UUID) (*models.ServiceCategory, error)
	ListListingsByCategory(ctx context.Context, categoryID uuid.UUID, lat, lng *float64) ([]PublicCatalogListing, error)
	ListCatalogVendors(ctx context.Context, categoryID *uuid.UUID, query string, minPrice, maxPrice, lat, lng *float64) (*VendorCatalogResponse, error)
	SearchCatalog(ctx context.Context, query string, categoryID *uuid.UUID, limit int, lat, lng *float64) (*CatalogSearchResponse, error)
	GetVendorCatalogue(ctx context.Context, vendorID uuid.UUID, categoryID *uuid.UUID, query string, lat, lng *float64) (*VendorPublicCatalogueResponse, error)
	ListPublicHomeSections(ctx context.Context, lat, lng *float64) (*models.HomeServiceSectionsResponse, error)
	ListPublicBanners(ctx context.Context) (*models.PublicPromotionalBannersResponse, error)
	FindAlternativeVendors(ctx context.Context, req *AlternativeVendorsRequest) (*AlternativeVendorsResponse, error)
	ListAddonPartnerVendors(ctx context.Context, addonServiceID uuid.UUID, excludeVendorID *uuid.UUID, pickupLat, pickupLng *float64) ([]AddonPartnerVendorOption, error)
}

type approvedCatalogSnapshot struct {
	cats             []*models.ServiceCategory
	byID             map[uuid.UUID]*models.ServiceCategory
	approvedVendors  map[uuid.UUID]*models.GlobalVendorRegistration
	eligibleListings []*models.ProductListing
	ancestors        map[uuid.UUID][]uuid.UUID
	expiresAt        time.Time
}

type serviceMgmt struct {
	store           database.Store
	catalogCacheTTL time.Duration
	catalogMu       sync.RWMutex
	catalogCache    *approvedCatalogSnapshot
}

func NewService(store database.Store) Service {
	ttl := 10 * time.Second
	if strings.Contains(fmt.Sprintf("%T", store), "Memory") {
		ttl = 0
	}
	return &serviceMgmt{
		store:           store,
		catalogCacheTTL: ttl,
	}
}

func (s *serviceMgmt) ListMainServices(ctx context.Context) ([]*models.ServiceCategory, error) {
	return s.store.Vendor().ListAvailableMainServices(ctx)
}

func buildCategoryMap(all []*models.ServiceCategory) map[uuid.UUID]*models.ServiceCategory {
	byID := make(map[uuid.UUID]*models.ServiceCategory, len(all))
	for _, c := range all {
		byID[c.ID] = c
	}
	return byID
}

func isCategoryChainAvailable(c *models.ServiceCategory, byID map[uuid.UUID]*models.ServiceCategory) bool {
	return models.IsCategoryChainAvailable(c, byID)
}

func toPublicCategorySummary(c *models.ServiceCategory) PublicCategorySummary {
	pTypes := c.PermittedListingTypes
	if pTypes == nil {
		pTypes = []string{}
	}
	return PublicCategorySummary{
		ID:                    c.ID,
		ParentID:              c.ParentID,
		Name:                  c.Name,
		Slug:                  c.Slug,
		Description:           c.Description,
		IconURL:               c.IconURL,
		SortOrder:             c.SortOrder,
		CategoryType:          c.CategoryType,
		PermittedListingTypes: pTypes,
		AllowListings:         c.AllowListings,
	}
}

func (s *serviceMgmt) ListCategoryTree(ctx context.Context, parentID *uuid.UUID, flat bool) ([]PublicCategorySummary, error) {
	all, err := s.store.Admin().ListCategories(ctx)
	if err != nil {
		return nil, err
	}
	byID := buildCategoryMap(all)

	filtered := make([]PublicCategorySummary, 0)
	for _, c := range all {
		if !isCategoryChainAvailable(c, byID) {
			continue
		}
		if flat && parentID == nil {
			filtered = append(filtered, toPublicCategorySummary(c))
			continue
		}
		if parentID == nil {
			if c.ParentID == nil {
				filtered = append(filtered, toPublicCategorySummary(c))
			}
		} else {
			if c.ParentID != nil && *c.ParentID == *parentID {
				filtered = append(filtered, toPublicCategorySummary(c))
			}
		}
	}
	return filtered, nil
}

func (s *serviceMgmt) GetCategory(ctx context.Context, id uuid.UUID) (*models.ServiceCategory, error) {
	all, err := s.store.Admin().ListCategories(ctx)
	if err != nil {
		return nil, err
	}
	byID := buildCategoryMap(all)
	if c, ok := byID[id]; ok && isCategoryChainAvailable(c, byID) {
		return c, nil
	}
	return nil, database.ErrNotFound
}

func effectiveListingPrice(l *models.ProductListing) float64 {
	if l.FinalPrice > 0 {
		return l.FinalPrice
	}
	if l.RegularPrice > 0 {
		return l.RegularPrice
	}
	return l.UnitPrice
}

func extractPublicCity(raw json.RawMessage) string {
	if len(raw) == 0 {
		return ""
	}
	var m map[string]interface{}
	if err := json.Unmarshal(raw, &m); err != nil {
		return ""
	}
	if c, ok := m["city"].(string); ok && strings.TrimSpace(c) != "" {
		return strings.TrimSpace(c)
	}
	if s, ok := m["state"].(string); ok && strings.TrimSpace(s) != "" {
		return strings.TrimSpace(s)
	}
	return ""
}

type vendorGeo struct {
	lat          float64
	lng          float64
	radiusKM     float64
	hasValidGeo  bool
	logoURL      string
	businessCity string
}

func extractVendorGeo(reg *models.GlobalVendorRegistration) vendorGeo {
	if reg == nil {
		return vendorGeo{}
	}
	out := vendorGeo{
		businessCity: extractPublicCity(reg.BusinessAddress),
	}
	if len(reg.BusinessAddress) > 0 {
		var m map[string]interface{}
		if err := json.Unmarshal(reg.BusinessAddress, &m); err == nil {
			if v, ok := asFloat64(m["latitude"]); ok {
				out.lat = v
			}
			if v, ok := asFloat64(m["longitude"]); ok {
				out.lng = v
			}
			if v, ok := asFloat64(m["coverage_radius_km"]); ok && v > 0 {
				out.radiusKM = v
			}
			for _, k := range []string{"logo_url", "image_url"} {
				if s, ok := m[k].(string); ok && strings.TrimSpace(s) != "" {
					out.logoURL = strings.TrimSpace(s)
					break
				}
			}
		}
	}
	if out.logoURL == "" && len(reg.FormData) > 0 {
		var fd map[string]interface{}
		if err := json.Unmarshal(reg.FormData, &fd); err == nil {
			for _, k := range []string{"logo_url", "business_logo", "profile_image"} {
				if s, ok := fd[k].(string); ok && strings.TrimSpace(s) != "" {
					out.logoURL = strings.TrimSpace(s)
					break
				}
			}
		}
	}
	out.hasValidGeo = (out.lat != 0 || out.lng != 0) &&
		out.lat >= -90 && out.lat <= 90 &&
		out.lng >= -180 && out.lng <= 180 &&
		out.radiusKM > 0
	return out
}

func asFloat64(v interface{}) (float64, bool) {
	switch val := v.(type) {
	case float64:
		if math.IsNaN(val) || math.IsInf(val, 0) {
			return 0, false
		}
		return val, true
	case int:
		return float64(val), true
	case int64:
		return float64(val), true
	case string:
		parsed, err := strconv.ParseFloat(strings.TrimSpace(val), 64)
		if err != nil || math.IsNaN(parsed) || math.IsInf(parsed, 0) {
			return 0, false
		}
		return parsed, true
	default:
		return 0, false
	}
}

func haversineKM(lat1, lng1, lat2, lng2 float64) float64 {
	const earthRadiusKM = 6371.0
	dLat := (lat2 - lat1) * math.Pi / 180.0
	dLng := (lng2 - lng1) * math.Pi / 180.0
	rLat1 := lat1 * math.Pi / 180.0
	rLat2 := lat2 * math.Pi / 180.0

	a := math.Sin(dLat/2)*math.Sin(dLat/2) +
		math.Cos(rLat1)*math.Cos(rLat2)*math.Sin(dLng/2)*math.Sin(dLng/2)
	c := 2 * math.Atan2(math.Sqrt(a), math.Sqrt(1-a))
	return math.Round(earthRadiusKM*c*100) / 100
}

// listingAvailabilityAndRadius checks genuine availability according to listing type
// without inventing defaults, and returns any positive listing-level radius cap.
func listingAvailabilityAndRadius(l *models.ProductListing) (available bool, listingRadiusKM float64) {
	if l == nil || l.DeletedAt != nil || !l.IsActive || !strings.EqualFold(l.ApprovalStatus, "approved") {
		return false, 0
	}

	if len(l.ServiceRules) > 0 {
		var rules map[string]interface{}
		if err := json.Unmarshal(l.ServiceRules, &rules); err == nil {
			if rawAvail, exists := rules["is_available"]; exists {
				if isAvail, ok := rawAvail.(bool); ok && !isAvail {
					return false, 0
				}
			}
			if rawRad, exists := rules["service_radius_km"]; exists {
				if rad, ok := asFloat64(rawRad); ok && rad > 0 {
					listingRadiusKM = rad
				}
			}
		}
	}

	// Explicit stock tracking mode handling:
	// - "unlimited" -> always available regardless of available_stock
	// - "untracked" -> booking/enquiry flow, never gated by unit stock
	// - "tracked"   -> requires available_stock > 0; NULL is NEVER treated as unlimited (except legacy product_installation with nil stock when stock_tracking_mode wasn't set)
	mode := models.EffectiveStockTrackingMode(l)
	if mode == models.StockModeUnlimited || mode == models.StockModeUntracked {
		return true, listingRadiusKM
	}
	if l.AvailableStock != nil && *l.AvailableStock <= 0 {
		return false, 0
	}
	lt := strings.ToLower(strings.TrimSpace(l.ListingType))
	if l.AvailableStock == nil && (lt == "direct_order" || lt == "product" || lt == "product_category" || lt == "rental" || lt == "product_only") {
		return false, 0
	}

	return true, listingRadiusKM
}

// effectiveRadiusKM enforces that approved global vendor coverage radius is the hard cap.
// Positive listing-level service_radius_km may only narrow coverage, never expand it.
func effectiveRadiusKM(globalRadius, listingRadius float64) float64 {
	if globalRadius <= 0 {
		return 0
	}
	if listingRadius > 0 && listingRadius < globalRadius {
		return listingRadius
	}
	return globalRadius
}

func buildLocationMeta(lat, lng *float64) (verified bool, notice string) {
	if lat == nil || lng == nil {
		return false, "address_required"
	}
	if *lat == 0 && *lng == 0 {
		return false, "address_required"
	}
	return true, ""
}

func evalVendorDelivery(geo vendorGeo, listingRadius float64, lat, lng *float64) (deliverable bool, distPtr, effRadPtr *float64, withinPtr *bool) {
	verified, _ := buildLocationMeta(lat, lng)
	if geo.radiusKM > 0 {
		eff := effectiveRadiusKM(geo.radiusKM, listingRadius)
		effRadPtr = &eff
	}
	if !verified {
		return true, nil, effRadPtr, nil
	}
	if !geo.hasValidGeo {
		f := false
		return false, nil, effRadPtr, &f
	}
	eff := effectiveRadiusKM(geo.radiusKM, listingRadius)
	if eff <= 0 {
		f := false
		return false, nil, effRadPtr, &f
	}
	dist := haversineKM(*lat, *lng, geo.lat, geo.lng)
	distPtr = &dist
	ok := dist <= eff
	withinPtr = &ok
	return ok, distPtr, effRadPtr, withinPtr
}

func (s *serviceMgmt) loadVendorCategoryMapsForListings(ctx context.Context, listings []*models.ProductListing) map[uuid.UUID]map[uuid.UUID]*models.VendorCategory {
	byVendor := make(map[uuid.UUID]map[uuid.UUID]*models.VendorCategory)
	seen := make(map[uuid.UUID]bool)
	vendorIDs := make([]uuid.UUID, 0)
	for _, l := range listings {
		if l == nil || l.VendorCategoryID == nil || seen[l.VendorID] {
			continue
		}
		seen[l.VendorID] = true
		vendorIDs = append(vendorIDs, l.VendorID)
	}
	if len(vendorIDs) == 0 {
		return byVendor
	}

	var (
		wg sync.WaitGroup
		mu sync.Mutex
	)
	for _, vid := range vendorIDs {
		wg.Add(1)
		go func(vendorID uuid.UUID) {
			defer wg.Done()
			cats, err := s.store.Vendor().ListPublicVendorCategories(ctx, vendorID)
			m := make(map[uuid.UUID]*models.VendorCategory, len(cats))
			if err == nil {
				for _, c := range cats {
					m[c.ID] = c
				}
			}
			mu.Lock()
			byVendor[vendorID] = m
			mu.Unlock()
		}(vid)
	}
	wg.Wait()
	return byVendor
}

func resolveVendorCategoryChain(vcID *uuid.UUID, vCats map[uuid.UUID]*models.VendorCategory) ([]*models.VendorCategory, string) {
	if vcID == nil || len(vCats) == 0 {
		return nil, ""
	}
	var rev []*models.VendorCategory
	visited := make(map[uuid.UUID]bool)
	currID := *vcID
	for {
		if visited[currID] {
			return nil, ""
		}
		visited[currID] = true
		c, ok := vCats[currID]
		if !ok || c == nil || !c.IsActive {
			return nil, ""
		}
		rev = append(rev, c)
		if c.ParentID == nil {
			break
		}
		currID = *c.ParentID
	}
	chain := make([]*models.VendorCategory, len(rev))
	names := make([]string, len(rev))
	for i := range rev {
		node := rev[len(rev)-1-i]
		chain[i] = node
		names[i] = node.Name
	}
	return chain, strings.Join(names, " › ")
}

func mergeInheritedQuantityPresets(serviceRules json.RawMessage, catChain []uuid.UUID, byID map[uuid.UUID]*models.ServiceCategory) json.RawMessage {
	// Strictly use the Admin-configured lot option(s) on the root Main Service.
	// Any legacy listing-level or subcategory-level quantity_presets are replaced
	// (or cleared if the Main Service has none configured).
	var mainPresets []interface{}
	if len(catChain) > 0 {
		rootCat := byID[catChain[len(catChain)-1]]
		if rootCat != nil && len(rootCat.BookingRules) > 0 {
			var br map[string]interface{}
			if json.Unmarshal(rootCat.BookingRules, &br) == nil {
				if raw, ok := br["quantity_presets"].([]interface{}); ok && len(raw) > 0 {
					mainPresets = raw
				}
			}
		}
	}

	rules := map[string]interface{}{}
	if len(serviceRules) > 0 {
		_ = json.Unmarshal(serviceRules, &rules)
	}
	if len(mainPresets) > 0 {
		rules["quantity_presets"] = mainPresets
	} else {
		delete(rules, "quantity_presets")
	}
	if len(rules) == 0 {
		return nil
	}
	if merged, err := json.Marshal(rules); err == nil {
		return merged
	}
	return serviceRules
}

func toPublicCatalogListing(l *models.ProductListing, vCats map[uuid.UUID]*models.VendorCategory, catChain []uuid.UUID, byID map[uuid.UUID]*models.ServiceCategory, distPtr, effRadPtr *float64, withinPtr *bool) PublicCatalogListing {
	imgs := l.Images
	if imgs == nil {
		imgs = []string{}
	}
	var vcID *uuid.UUID
	var vcName, vcPath string
	if chain, path := resolveVendorCategoryChain(l.VendorCategoryID, vCats); len(chain) > 0 {
		leaf := chain[len(chain)-1]
		idCopy := leaf.ID
		vcID = &idCopy
		vcName = leaf.Name
		vcPath = path
	}
	qStep := l.QuantityStep
	if qStep <= 0 {
		qStep = 1.0
	}
	sVer := l.StockVersion
	if sVer <= 0 {
		sVer = 1
	}
	mode := models.EffectiveStockTrackingMode(l)
	effThresh := models.ComputeEffectiveLowStockThreshold(mode, l.ListingType, l.PricingUnit, l.MinOrderQuantity, l.AvailableStock, l.LowStockThreshold, nil)
	availStatus, availLabel, orderable := computePublicAvailability(l, mode, effThresh)

	return PublicCatalogListing{
		ID:                         l.ID,
		VendorID:                   l.VendorID,
		VendorName:                 l.VendorName,
		CategoryID:                 l.CategoryID,
		CategoryName:               l.CategoryName,
		VendorCategoryID:           vcID,
		VendorCategoryName:         vcName,
		VendorCategoryPath:         vcPath,
		Title:                      l.Title,
		Description:                l.Description,
		ListingType:                l.ListingType,
		UnitPrice:                  l.UnitPrice,
		RegularPrice:               l.RegularPrice,
		DiscountType:               l.DiscountType,
		DiscountValue:              l.DiscountValue,
		FinalPrice:                 l.FinalPrice,
		PricingUnit:                l.PricingUnit,
		MinOrderQuantity:           l.MinOrderQuantity,
		MaxOrderQuantity:           l.MaxOrderQuantity,
		MinOrderValue:              l.MinOrderValue,
		AvailableStock:             l.AvailableStock,
		StockTrackingMode:          mode,
		ReservedStock:              l.ReservedStock,
		LowStockThreshold:          l.LowStockThreshold,
		EffectiveLowStockThreshold: effThresh,
		QuantityStep:               qStep,
		StockVersion:               sVer,
		AvailabilityStatus:         availStatus,
		AvailabilityLabel:          availLabel,
		IsOrderable:                orderable,
		HasTransportation:          l.HasTransportation,
		TransportationFee:          l.TransportationFee,
		ServiceRules:               mergeInheritedQuantityPresets(l.ServiceRules, catChain, byID),
		Images:                     imgs,
		IsAvailable:                orderable,
		DistanceKM:                 distPtr,
		WithinRadius:               withinPtr,
		EffectiveRadiusKM:          effRadPtr,
	}
}

func computePublicAvailability(l *models.ProductListing, mode string, effThresh float64) (status, label string, orderable bool) {
	if l == nil || l.DeletedAt != nil || !l.IsActive || !strings.EqualFold(l.ApprovalStatus, "approved") {
		return "unavailable", "Currently Unavailable", false
	}
	if len(l.ServiceRules) > 0 {
		var rules map[string]interface{}
		if json.Unmarshal(l.ServiceRules, &rules) == nil {
			if rawAvail, exists := rules["is_available"]; exists {
				if b, ok := rawAvail.(bool); ok && !b {
					return "unavailable", "Currently Paused", false
				}
			}
		}
	}

	switch mode {
	case models.StockModeUnlimited:
		return "unlimited", "Available (Made to Order)", true
	case models.StockModeUntracked:
		lt := strings.ToLower(strings.TrimSpace(l.ListingType))
		if lt == "appointment_booking" || lt == "bookable_service" {
			return "booking_slots", "Slot Availability", true
		}
		return "enquiry", "Accepting Enquiries", true
	default: // StockModeTracked
		if l.AvailableStock == nil {
			return "stock_not_configured", "Stock Not Updated", false
		}
		avail := *l.AvailableStock
		if avail <= 0 {
			return "out_of_stock", "Out of Stock", false
		}
		unit := strings.TrimSpace(l.PricingUnit)
		if unit == "" {
			unit = "unit"
		}
		if effThresh > 0 && avail <= effThresh {
			return "low_stock", fmt.Sprintf("Only %.0f %s left", avail, unit), true
		}
		return "in_stock", fmt.Sprintf("In Stock – %.0f %s available", avail, unit), true
	}
}

func buildCategoryAncestors(categories []*models.ServiceCategory) (map[uuid.UUID]bool, map[uuid.UUID][]uuid.UUID) {
	activeMap := make(map[uuid.UUID]*models.ServiceCategory, len(categories))
	for _, c := range categories {
		if c.IsActive && c.ArchivedAt == nil && c.DeletedAt == nil {
			activeMap[c.ID] = c
		}
	}
	isActive := make(map[uuid.UUID]bool, len(activeMap))
	ancestors := make(map[uuid.UUID][]uuid.UUID, len(activeMap))
	for id := range activeMap {
		var chain []uuid.UUID
		curr := activeMap[id]
		visited := map[uuid.UUID]bool{}
		valid := true
		for curr != nil {
			if visited[curr.ID] {
				break
			}
			visited[curr.ID] = true
			chain = append(chain, curr.ID)
			if curr.ParentID == nil {
				curr = nil
			} else {
				parent, ok := activeMap[*curr.ParentID]
				if !ok {
					valid = false
					break
				}
				curr = parent
			}
		}
		if valid {
			isActive[id] = true
			ancestors[id] = chain
		}
	}
	return isActive, ancestors
}

func (s *serviceMgmt) loadApprovedCatalogData(ctx context.Context) (
	[]*models.ServiceCategory,
	map[uuid.UUID]*models.ServiceCategory,
	map[uuid.UUID]*models.GlobalVendorRegistration,
	[]*models.ProductListing,
	map[uuid.UUID][]uuid.UUID,
	error,
) {
	if s.catalogCacheTTL > 0 {
		s.catalogMu.RLock()
		snap := s.catalogCache
		s.catalogMu.RUnlock()
		if snap != nil && time.Now().Before(snap.expiresAt) {
			return snap.cats, snap.byID, snap.approvedVendors, snap.eligibleListings, snap.ancestors, nil
		}
	}

	var (
		cats        []*models.ServiceCategory
		catsErr     error
		regs        []*models.GlobalVendorRegistration
		regsErr     error
		rawListings []*models.ProductListing
		listingsErr error
		apps        []*models.VendorApplication
		appsErr     error
		wg          sync.WaitGroup
	)

	wg.Add(4)
	go func() {
		defer wg.Done()
		cats, catsErr = s.store.Admin().ListCategories(ctx)
	}()
	go func() {
		defer wg.Done()
		regs, _, regsErr = s.store.Admin().ListGlobalVendorRegistrations(ctx, "approved", 1000, 0)
	}()
	go func() {
		defer wg.Done()
		rawListings, _, listingsErr = s.store.Admin().ListListings(ctx, "approved", 1000, 0)
	}()
	go func() {
		defer wg.Done()
		apps, _, appsErr = s.store.Admin().ListVendorApplications(ctx, "", 2000, 0)
	}()
	wg.Wait()

	if catsErr != nil {
		return nil, nil, nil, nil, nil, catsErr
	}
	if regsErr != nil {
		return nil, nil, nil, nil, nil, regsErr
	}
	if listingsErr != nil {
		return nil, nil, nil, nil, nil, listingsErr
	}

	byID := buildCategoryMap(cats)
	activeCats, ancestors := buildCategoryAncestors(cats)

	approvedVendors := make(map[uuid.UUID]*models.GlobalVendorRegistration, len(regs))
	for _, r := range regs {
		if r != nil && strings.EqualFold(r.Status, "approved") {
			approvedVendors[r.UserID] = r
		}
	}

	// Fallback for in-memory stores where ListGlobalVendorRegistrations is empty.
	if len(approvedVendors) == 0 {
		checked := make(map[uuid.UUID]bool)
		for _, l := range rawListings {
			if l == nil || checked[l.VendorID] {
				continue
			}
			checked[l.VendorID] = true
			if reg, regErr := s.store.Vendor().GetGlobalVendorRegistration(ctx, l.VendorID); regErr == nil && reg != nil && strings.EqualFold(reg.Status, "approved") {
				approvedVendors[l.VendorID] = reg
			}
		}
	}

	// Optional dual-gate lookup when vendor_applications exist for the store
	vendorAppsByKey := make(map[string]string)
	if appsErr == nil && len(apps) > 0 {
		for _, a := range apps {
			if a != nil && a.CategoryID != nil {
				key := a.UserID.String() + "|" + a.CategoryID.String()
				vendorAppsByKey[key] = strings.ToLower(strings.TrimSpace(a.Status))
			}
		}
	}

	eligibleListings := make([]*models.ProductListing, 0, len(rawListings))
	for _, l := range rawListings {
		avail, _ := listingAvailabilityAndRadius(l)
		if !avail {
			continue
		}
		if !activeCats[l.CategoryID] {
			continue
		}
		if _, ok := approvedVendors[l.VendorID]; !ok {
			continue
		}
		if len(vendorAppsByKey) > 0 {
			chain := ancestors[l.CategoryID]
			if len(chain) > 0 {
				rootServiceID := chain[len(chain)-1]
				appStatus, hasApp := vendorAppsByKey[l.VendorID.String()+"|"+rootServiceID.String()]
				if hasApp && appStatus != "approved" {
					continue
				}
			}
		}
		eligibleListings = append(eligibleListings, l)
	}

	if s.catalogCacheTTL > 0 {
		s.catalogMu.Lock()
		s.catalogCache = &approvedCatalogSnapshot{
			cats:             cats,
			byID:             byID,
			approvedVendors:  approvedVendors,
			eligibleListings: eligibleListings,
			ancestors:        ancestors,
			expiresAt:        time.Now().Add(s.catalogCacheTTL),
		}
		s.catalogMu.Unlock()
	}

	return cats, byID, approvedVendors, eligibleListings, ancestors, nil
}

func (s *serviceMgmt) ListListingsByCategory(ctx context.Context, categoryID uuid.UUID, lat, lng *float64) ([]PublicCatalogListing, error) {
	_, byID, approvedVendors, eligibleListings, ancestors, err := s.loadApprovedCatalogData(ctx)
	if err != nil {
		return nil, err
	}
	vendorCatsByVendor := s.loadVendorCategoryMapsForListings(ctx, eligibleListings)

	var result []PublicCatalogListing
	for _, l := range eligibleListings {
		inCat := false
		for _, cid := range ancestors[l.CategoryID] {
			if cid == categoryID {
				inCat = true
				break
			}
		}
		if !inCat {
			continue
		}

		_, listingRadius := listingAvailabilityAndRadius(l)
		geo := extractVendorGeo(approvedVendors[l.VendorID])
		deliverable, distPtr, effRadPtr, withinPtr := evalVendorDelivery(geo, listingRadius, lat, lng)
		if !deliverable {
			continue
		}
		result = append(result, toPublicCatalogListing(l, vendorCatsByVendor[l.VendorID], ancestors[l.CategoryID], byID, distPtr, effRadPtr, withinPtr))
	}
	if result == nil {
		result = []PublicCatalogListing{}
	}
	if len(result) > 0 {
		ids := make([]uuid.UUID, len(result))
		for i := range result {
			ids[i] = result[i].ID
		}
		if varMap, err := s.store.Packages().ListVariationsForListings(ctx, ids); err == nil && len(varMap) > 0 {
			for i := range result {
				if vars := varMap[result[i].ID]; len(vars) > 0 {
					result[i].Variations = vars
				}
			}
		}
	}
	return result, nil
}

func listingMatchesQuery(q string, l *models.ProductListing, chain []uuid.UUID, byID map[uuid.UUID]*models.ServiceCategory, vCats map[uuid.UUID]*models.VendorCategory) bool {
	if q == "" {
		return true
	}
	if strings.Contains(strings.ToLower(l.Title), q) ||
		strings.Contains(strings.ToLower(l.Description), q) ||
		strings.Contains(strings.ToLower(l.CategoryName), q) ||
		strings.Contains(strings.ToLower(l.VendorName), q) {
		return true
	}
	for _, cid := range chain {
		if c, ok := byID[cid]; ok && c != nil {
			if strings.Contains(strings.ToLower(c.Name), q) ||
				strings.Contains(strings.ToLower(c.Description), q) {
				return true
			}
		}
	}
	if vcChain, _ := resolveVendorCategoryChain(l.VendorCategoryID, vCats); len(vcChain) > 0 {
		for _, vc := range vcChain {
			if strings.Contains(strings.ToLower(vc.Name), q) ||
				strings.Contains(strings.ToLower(vc.Description), q) {
				return true
			}
		}
	}
	return false
}

func vendorMatchesQuery(q string, reg *models.GlobalVendorRegistration, city string) bool {
	if q == "" || reg == nil {
		return true
	}
	if strings.Contains(strings.ToLower(reg.BusinessName), q) ||
		strings.Contains(strings.ToLower(city), q) {
		return true
	}
	for _, loc := range reg.OperatingLocations {
		if strings.Contains(strings.ToLower(loc), q) {
			return true
		}
	}
	return false
}

func (s *serviceMgmt) ListCatalogVendors(ctx context.Context, categoryID *uuid.UUID, query string, minPrice, maxPrice, lat, lng *float64) (*VendorCatalogResponse, error) {
	_, byID, approvedVendors, eligibleListings, ancestors, err := s.loadApprovedCatalogData(ctx)
	if err != nil {
		return nil, err
	}
	vendorCatsByVendor := s.loadVendorCategoryMapsForListings(ctx, eligibleListings)

	locVerified, locNotice := buildLocationMeta(lat, lng)
	q := strings.ToLower(strings.TrimSpace(query))

	// Cache extracted geo per vendor
	vendorGeos := make(map[uuid.UUID]vendorGeo, len(approvedVendors))
	for vid, reg := range approvedVendors {
		vendorGeos[vid] = extractVendorGeo(reg)
	}

	// Unique globally approved deliverable vendors per category across eligible listings.
	catVendorSets := make(map[uuid.UUID]map[uuid.UUID]bool)
	for _, l := range eligibleListings {
		_, listingRadius := listingAvailabilityAndRadius(l)
		geo := vendorGeos[l.VendorID]
		deliverable, _, _, _ := evalVendorDelivery(geo, listingRadius, lat, lng)
		if !deliverable {
			continue
		}
		for _, catID := range ancestors[l.CategoryID] {
			if catVendorSets[catID] == nil {
				catVendorSets[catID] = make(map[uuid.UUID]bool)
			}
			catVendorSets[catID][l.VendorID] = true
		}
	}
	categoryVendorCounts := make(map[string]int, len(catVendorSets))
	for catID, set := range catVendorSets {
		categoryVendorCounts[catID.String()] = len(set)
	}

	type vendorAgg struct {
		reg          *models.GlobalVendorRegistration
		geo          vendorGeo
		categorySet  map[uuid.UUID]bool
		listingCount int
		minPrice     float64
		maxPrice     float64
		matchedQuery bool
		distanceKM   *float64
		withinRadius *bool
	}

	aggs := make(map[uuid.UUID]*vendorAgg)
	for _, l := range eligibleListings {
		chain := ancestors[l.CategoryID]
		if categoryID != nil {
			inCategory := false
			for _, cid := range chain {
				if cid == *categoryID {
					inCategory = true
					break
				}
			}
			if !inCategory {
				continue
			}
		}

		price := effectiveListingPrice(l)
		if minPrice != nil && price < *minPrice {
			continue
		}
		if maxPrice != nil && price > *maxPrice {
			continue
		}

		_, listingRadius := listingAvailabilityAndRadius(l)
		geo := vendorGeos[l.VendorID]
		deliverable, distPtr, _, withinPtr := evalVendorDelivery(geo, listingRadius, lat, lng)
		if !deliverable {
			continue
		}

		reg := approvedVendors[l.VendorID]
		agg := aggs[l.VendorID]
		if agg == nil {
			agg = &vendorAgg{
				reg:          reg,
				geo:          geo,
				categorySet:  make(map[uuid.UUID]bool),
				minPrice:     price,
				maxPrice:     price,
				matchedQuery: vendorMatchesQuery(q, reg, geo.businessCity),
				distanceKM:   distPtr,
				withinRadius: withinPtr,
			}
			aggs[l.VendorID] = agg
		}

		if q != "" && !agg.matchedQuery && listingMatchesQuery(q, l, chain, byID, vendorCatsByVendor[l.VendorID]) {
			agg.matchedQuery = true
		}

		if agg.geo.logoURL == "" && len(l.Images) > 0 && strings.TrimSpace(l.Images[0]) != "" {
			agg.geo.logoURL = strings.TrimSpace(l.Images[0])
		}

		agg.listingCount++
		if price < agg.minPrice {
			agg.minPrice = price
		}
		if price > agg.maxPrice {
			agg.maxPrice = price
		}
		for _, cid := range chain {
			agg.categorySet[cid] = true
		}
	}

	vendors := make([]PublicVendorSummary, 0, len(aggs))
	for vendorID, agg := range aggs {
		if q != "" && !agg.matchedQuery {
			continue
		}
		catIDs := make([]uuid.UUID, 0, len(agg.categorySet))
		for cid := range agg.categorySet {
			catIDs = append(catIDs, cid)
		}
		sort.Slice(catIDs, func(i, j int) bool {
			return catIDs[i].String() < catIDs[j].String()
		})
		var covRadPtr *float64
		if agg.geo.radiusKM > 0 {
			r := agg.geo.radiusKM
			covRadPtr = &r
		}
		vendors = append(vendors, PublicVendorSummary{
			VendorID:           vendorID,
			BusinessName:       agg.reg.BusinessName,
			BusinessType:       agg.reg.BusinessType,
			LogoURL:            agg.geo.logoURL,
			City:               agg.geo.businessCity,
			OperatingLocations: agg.reg.OperatingLocations,
			CategoryIDs:        catIDs,
			ListingCount:       agg.listingCount,
			MatchingCount:      agg.listingCount,
			MinPrice:           agg.minPrice,
			MaxPrice:           agg.maxPrice,
			CoverageRadiusKM:   covRadPtr,
			DistanceKM:         agg.distanceKM,
			WithinRadius:       agg.withinRadius,
		})
	}

	sort.Slice(vendors, func(i, j int) bool {
		if locVerified && vendors[i].DistanceKM != nil && vendors[j].DistanceKM != nil &&
			*vendors[i].DistanceKM != *vendors[j].DistanceKM {
			return *vendors[i].DistanceKM < *vendors[j].DistanceKM
		}
		return strings.ToLower(vendors[i].BusinessName) < strings.ToLower(vendors[j].BusinessName)
	})

	return &VendorCatalogResponse{
		Vendors:              vendors,
		Total:                len(vendors),
		CategoryVendorCounts: categoryVendorCounts,
		LocationVerified:     locVerified,
		LocationNotice:       locNotice,
	}, nil
}

func (s *serviceMgmt) SearchCatalog(ctx context.Context, query string, categoryID *uuid.UUID, limit int, lat, lng *float64) (*CatalogSearchResponse, error) {
	if limit <= 0 || limit > 50 {
		limit = 20
	}
	trimmed := strings.TrimSpace(query)
	q := strings.ToLower(trimmed)

	cats, byID, approvedVendors, eligibleListings, ancestors, err := s.loadApprovedCatalogData(ctx)
	if err != nil {
		return nil, err
	}
	vendorCatsByVendor := s.loadVendorCategoryMapsForListings(ctx, eligibleListings)
	locVerified, locNotice := buildLocationMeta(lat, lng)

	matchedCats := make([]PublicCategorySummary, 0)
	for _, c := range cats {
		if !isCategoryChainAvailable(c, byID) {
			continue
		}
		if q == "" ||
			strings.Contains(strings.ToLower(c.Name), q) ||
			strings.Contains(strings.ToLower(c.Description), q) {
			matchedCats = append(matchedCats, toPublicCategorySummary(c))
			if len(matchedCats) >= limit {
				break
			}
		}
	}

	matchedListings := make([]PublicCatalogListing, 0)
	for _, l := range eligibleListings {
		chain := ancestors[l.CategoryID]
		if categoryID != nil {
			inCat := false
			for _, cid := range chain {
				if cid == *categoryID {
					inCat = true
					break
				}
			}
			if !inCat {
				continue
			}
		}
		_, listingRadius := listingAvailabilityAndRadius(l)
		geo := extractVendorGeo(approvedVendors[l.VendorID])
		deliverable, distPtr, effRadPtr, withinPtr := evalVendorDelivery(geo, listingRadius, lat, lng)
		if !deliverable {
			continue
		}
		if listingMatchesQuery(q, l, chain, byID, vendorCatsByVendor[l.VendorID]) {
			matchedListings = append(matchedListings, toPublicCatalogListing(l, vendorCatsByVendor[l.VendorID], chain, byID, distPtr, effRadPtr, withinPtr))
			if len(matchedListings) >= limit {
				break
			}
		}
	}

	vendorCatalog, err := s.ListCatalogVendors(ctx, categoryID, trimmed, nil, nil, lat, lng)
	if err != nil {
		return nil, err
	}
	vendors := vendorCatalog.Vendors
	if len(vendors) > limit {
		vendors = vendors[:limit]
	}

	return &CatalogSearchResponse{
		Query:            trimmed,
		Categories:       matchedCats,
		Listings:         matchedListings,
		Vendors:          vendors,
		LocationVerified: locVerified,
		LocationNotice:   locNotice,
	}, nil
}

func (s *serviceMgmt) GetVendorCatalogue(ctx context.Context, vendorID uuid.UUID, categoryID *uuid.UUID, query string, lat, lng *float64) (*VendorPublicCatalogueResponse, error) {
	_, byID, approvedVendors, eligibleListings, ancestors, err := s.loadApprovedCatalogData(ctx)
	if err != nil {
		return nil, err
	}

	reg, ok := approvedVendors[vendorID]
	if !ok || reg == nil || !strings.EqualFold(reg.Status, "approved") {
		return nil, database.ErrNotFound
	}

	locVerified, locNotice := buildLocationMeta(lat, lng)
	geo := extractVendorGeo(reg)
	vendorDeliverable, vendorDistPtr, _, vendorWithinPtr := evalVendorDelivery(geo, 0, lat, lng)
	_ = vendorDeliverable

	rawVendorCats, _ := s.store.Vendor().ListPublicVendorCategories(ctx, vendorID)
	vendorCatMap := make(map[uuid.UUID]*models.VendorCategory, len(rawVendorCats))
	for _, vc := range rawVendorCats {
		vendorCatMap[vc.ID] = vc
	}
	vendorCatCounts := make(map[uuid.UUID]int)
	matchedVendorCatSet := make(map[uuid.UUID]bool)

	q := strings.ToLower(strings.TrimSpace(query))
	allVendorListings := make([]PublicCatalogListing, 0)
	matchedListingIDs := make([]uuid.UUID, 0)
	matchedCatSet := make(map[uuid.UUID]bool)
	catSet := make(map[uuid.UUID]bool)

	var minPrice, maxPrice float64
	firstPrice := true
	for _, l := range eligibleListings {
		if l.VendorID != vendorID {
			continue
		}
		chain := ancestors[l.CategoryID]
		_, listingRadius := listingAvailabilityAndRadius(l)
		_, distPtr, effRadPtr, withinPtr := evalVendorDelivery(geo, listingRadius, lat, lng)
		pub := toPublicCatalogListing(l, vendorCatMap, chain, byID, distPtr, effRadPtr, withinPtr)
		allVendorListings = append(allVendorListings, pub)

		vcChain, _ := resolveVendorCategoryChain(l.VendorCategoryID, vendorCatMap)
		for _, vc := range vcChain {
			vendorCatCounts[vc.ID]++
		}

		if geo.logoURL == "" && len(l.Images) > 0 && strings.TrimSpace(l.Images[0]) != "" {
			geo.logoURL = strings.TrimSpace(l.Images[0])
		}
		price := effectiveListingPrice(l)
		if firstPrice {
			minPrice, maxPrice = price, price
			firstPrice = false
		} else {
			if price < minPrice {
				minPrice = price
			}
			if price > maxPrice {
				maxPrice = price
			}
		}

		for _, cid := range chain {
			catSet[cid] = true
		}

		inCat := true
		if categoryID != nil {
			inCat = false
			for _, cid := range chain {
				if cid == *categoryID {
					inCat = true
					break
				}
			}
		}
		if (categoryID != nil || q != "") && inCat && listingMatchesQuery(q, l, chain, byID, vendorCatMap) {
			matchedListingIDs = append(matchedListingIDs, l.ID)
			matchedCatSet[l.CategoryID] = true
			if pub.VendorCategoryID != nil {
				matchedVendorCatSet[*pub.VendorCategoryID] = true
			}
		}
	}

	// Enrich vendor's store listings with real Provided / Not-Provided component summaries and variations in parallel.
	if len(allVendorListings) > 0 {
		listingIDs := make([]uuid.UUID, len(allVendorListings))
		for i := range allVendorListings {
			listingIDs[i] = allVendorListings[i].ID
		}
		if varMap, err := s.store.Packages().ListVariationsForListings(ctx, listingIDs); err == nil && len(varMap) > 0 {
			for i := range allVendorListings {
				if vars := varMap[allVendorListings[i].ID]; len(vars) > 0 {
					allVendorListings[i].Variations = vars
				}
			}
		}

		catMappings := make(map[uuid.UUID][]*models.ServiceComponentMapping)
		for _, pub := range allVendorListings {
			if _, ok := catMappings[pub.CategoryID]; !ok {
				if m, err := database.ResolveActiveComponentsForCategory(ctx, s.store, pub.CategoryID); err == nil {
					catMappings[pub.CategoryID] = m
				} else {
					catMappings[pub.CategoryID] = nil
				}
			}
		}

		var compWG sync.WaitGroup
		for idx := range allVendorListings {
			compWG.Add(1)
			go func(i int) {
				defer compWG.Done()
				pub := &allVendorListings[i]
				vlcs, err := s.store.Packages().ListComponentsForListing(ctx, pub.ID)
				if err != nil {
					return
				}
				byCompID := make(map[uuid.UUID]*models.VendorListingComponent, len(vlcs))
				for _, c := range vlcs {
					if c != nil {
						byCompID[c.ComponentID] = c
					}
				}

				provided := make([]string, 0)
				notProvided := make([]string, 0)
				seenComp := make(map[uuid.UUID]bool)

				classify := func(compID uuid.UUID, name string, vlc *models.VendorListingComponent) {
					name = strings.TrimSpace(name)
					if name == "" || seenComp[compID] {
						return
					}
					seenComp[compID] = true
					if vlc != nil && vlc.IsEnabled &&
						(vlc.OfferingMode == models.OfferingModeIncludedInBase || vlc.OfferingMode == models.OfferingModeOptionalAddon) {
						provided = append(provided, name)
					} else {
						notProvided = append(notProvided, name)
					}
				}

				for _, m := range catMappings[pub.CategoryID] {
					if m == nil {
						continue
					}
					name := ""
					if m.Component != nil {
						name = m.Component.DisplayName
						if name == "" {
							name = m.Component.ComponentKey
						}
					}
					classify(m.ComponentID, name, byCompID[m.ComponentID])
				}
				for _, c := range vlcs {
					if c == nil || seenComp[c.ComponentID] {
						continue
					}
					name := ""
					if c.Component != nil {
						name = c.Component.DisplayName
						if name == "" {
							name = c.Component.ComponentKey
						}
					}
					classify(c.ComponentID, name, c)
				}

				pub.ProvidedComponents = provided
				pub.NotProvidedComponents = notProvided
			}(idx)
		}
		compWG.Wait()
	}

	vendorCategories := make([]PublicVendorCategory, 0)
	for _, vc := range rawVendorCats {
		cnt := vendorCatCounts[vc.ID]
		if cnt == 0 {
			continue
		}
		// Only include groups whose full ancestor chain is active
		if ch, _ := resolveVendorCategoryChain(&vc.ID, vendorCatMap); len(ch) == 0 {
			continue
		}
		vendorCategories = append(vendorCategories, PublicVendorCategory{
			ID:            vc.ID,
			VendorID:      vc.VendorID,
			MainServiceID: vc.MainServiceID,
			ParentID:      vc.ParentID,
			Name:          vc.Name,
			Description:   vc.Description,
			SortOrder:     vc.SortOrder,
			ListingCount:  cnt,
		})
	}
	sort.Slice(vendorCategories, func(i, j int) bool {
		if vendorCategories[i].SortOrder != vendorCategories[j].SortOrder {
			return vendorCategories[i].SortOrder < vendorCategories[j].SortOrder
		}
		return strings.ToLower(vendorCategories[i].Name) < strings.ToLower(vendorCategories[j].Name)
	})

	matchedVendorCatIDs := make([]uuid.UUID, 0, len(matchedVendorCatSet))
	for cid := range matchedVendorCatSet {
		matchedVendorCatIDs = append(matchedVendorCatIDs, cid)
	}
	sort.Slice(matchedVendorCatIDs, func(i, j int) bool { return matchedVendorCatIDs[i].String() < matchedVendorCatIDs[j].String() })

	catIDs := make([]uuid.UUID, 0, len(catSet))
	cats := make([]PublicCategorySummary, 0, len(catSet))
	for cid := range catSet {
		catIDs = append(catIDs, cid)
		if c, exists := byID[cid]; exists && c != nil {
			cats = append(cats, toPublicCategorySummary(c))
		}
	}
	sort.Slice(catIDs, func(i, j int) bool { return catIDs[i].String() < catIDs[j].String() })
	sort.Slice(cats, func(i, j int) bool {
		return strings.ToLower(cats[i].Name) < strings.ToLower(cats[j].Name)
	})

	matchedCatIDs := make([]uuid.UUID, 0, len(matchedCatSet))
	for cid := range matchedCatSet {
		matchedCatIDs = append(matchedCatIDs, cid)
	}
	sort.Slice(matchedCatIDs, func(i, j int) bool { return matchedCatIDs[i].String() < matchedCatIDs[j].String() })

	var covRadPtr *float64
	if geo.radiusKM > 0 {
		r := geo.radiusKM
		covRadPtr = &r
	}

	vendorSummary := PublicVendorSummary{
		VendorID:           vendorID,
		BusinessName:       reg.BusinessName,
		BusinessType:       reg.BusinessType,
		LogoURL:            geo.logoURL,
		City:               geo.businessCity,
		OperatingLocations: reg.OperatingLocations,
		CategoryIDs:        catIDs,
		ListingCount:       len(allVendorListings),
		MatchingCount:      len(matchedListingIDs),
		MinPrice:           minPrice,
		MaxPrice:           maxPrice,
		CoverageRadiusKM:   covRadPtr,
		DistanceKM:         vendorDistPtr,
		WithinRadius:       vendorWithinPtr,
	}

	return &VendorPublicCatalogueResponse{
		Vendor:                   vendorSummary,
		LocationVerified:         locVerified,
		LocationNotice:           locNotice,
		Categories:               cats,
		VendorCategories:         vendorCategories,
		MatchedCategoryIDs:       matchedCatIDs,
		MatchedVendorCategoryIDs: matchedVendorCatIDs,
		MatchedListingIDs:        matchedListingIDs,
		Listings:                 allVendorListings,
	}, nil
}

type Handler struct {
	service Service
}

func NewHandler(service Service) *Handler {
	return &Handler{service: service}
}

func (h *Handler) RegisterRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/services/categories", h.HandleListCategories)
	mux.HandleFunc("GET /api/v1/catalog/services", h.HandleListServices)
	mux.HandleFunc("GET /api/v1/catalog/categories", h.HandleListCategoryTree)
	mux.HandleFunc("GET /api/v1/catalog/categories/{id}", h.HandleGetCategory)
	mux.HandleFunc("GET /api/v1/catalog/categories/{id}/listings", h.HandleListCategoryListings)
	mux.HandleFunc("GET /api/v1/catalog/vendors", h.HandleListCatalogVendors)
	mux.HandleFunc("GET /api/v1/catalog/vendors/{id}/listings", h.HandleGetVendorCatalogue)
	mux.HandleFunc("GET /api/v1/catalog/search", h.HandleSearchCatalog)
	mux.HandleFunc("POST /api/v1/catalog/alternative-vendors", h.HandleFindAlternativeVendors)
	mux.HandleFunc("GET /api/v1/catalog/addon-vendors", h.HandleListAddonPartnerVendors)
	mux.HandleFunc("GET /api/v1/catalog/home-sections", h.HandleListPublicHomeSections)
	mux.HandleFunc("GET /api/v1/catalog/banners", h.HandleListPublicBanners)
}

func parseOptionalCoords(r *http.Request) (*float64, *float64, error) {
	latStr := strings.TrimSpace(r.URL.Query().Get("lat"))
	lngStr := strings.TrimSpace(r.URL.Query().Get("lng"))
	if latStr == "" && lngStr == "" {
		return nil, nil, nil
	}
	if latStr == "" || lngStr == "" {
		return nil, nil, errors.New("both lat and lng are required when specifying location coordinates")
	}
	lat, err := strconv.ParseFloat(latStr, 64)
	if err != nil || math.IsNaN(lat) || math.IsInf(lat, 0) || lat < -90 || lat > 90 {
		return nil, nil, errors.New("invalid lat coordinate")
	}
	lng, err := strconv.ParseFloat(lngStr, 64)
	if err != nil || math.IsNaN(lng) || math.IsInf(lng, 0) || lng < -180 || lng > 180 {
		return nil, nil, errors.New("invalid lng coordinate")
	}
	return &lat, &lng, nil
}

func (h *Handler) HandleListCategories(w http.ResponseWriter, r *http.Request) {
	cats, err := h.service.ListMainServices(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, cats)
}

func (h *Handler) HandleListServices(w http.ResponseWriter, r *http.Request) {
	services, err := h.service.ListMainServices(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, services)
}

func (h *Handler) HandleListCategoryTree(w http.ResponseWriter, r *http.Request) {
	pIDStr := r.URL.Query().Get("parent_id")
	var parentID *uuid.UUID
	if pIDStr != "" {
		parsed, err := uuid.Parse(pIDStr)
		if err == nil {
			parentID = &parsed
		}
	}
	flat := strings.EqualFold(strings.TrimSpace(r.URL.Query().Get("flat")), "true")
	tree, err := h.service.ListCategoryTree(r.Context(), parentID, flat)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, tree)
}

func (h *Handler) HandleGetCategory(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "INVALID_ID", "Invalid category ID")
		return
	}
	cat, err := h.service.GetCategory(r.Context(), id)
	if err != nil {
		response.NotFound(w, "Category not found")
		return
	}
	response.OK(w, cat)
}

func (h *Handler) HandleListCategoryListings(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "INVALID_ID", "Invalid category ID")
		return
	}
	lat, lng, err := parseOptionalCoords(r)
	if err != nil {
		response.BadRequest(w, "INVALID_COORDINATES", err.Error())
		return
	}
	listings, err := h.service.ListListingsByCategory(r.Context(), id, lat, lng)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, listings)
}

func (h *Handler) HandleListCatalogVendors(w http.ResponseWriter, r *http.Request) {
	var categoryID *uuid.UUID
	if catStr := strings.TrimSpace(r.URL.Query().Get("category_id")); catStr != "" {
		parsed, err := uuid.Parse(catStr)
		if err != nil {
			response.BadRequest(w, "Invalid category_id", "INVALID_CATEGORY_ID")
			return
		}
		categoryID = &parsed
	}

	var minPrice, maxPrice *float64
	if minStr := strings.TrimSpace(r.URL.Query().Get("min_price")); minStr != "" {
		v, err := strconv.ParseFloat(minStr, 64)
		if err != nil || v < 0 {
			response.BadRequest(w, "Invalid min_price", "INVALID_PRICE_FILTER")
			return
		}
		minPrice = &v
	}
	if maxStr := strings.TrimSpace(r.URL.Query().Get("max_price")); maxStr != "" {
		v, err := strconv.ParseFloat(maxStr, 64)
		if err != nil || v < 0 {
			response.BadRequest(w, "Invalid max_price", "INVALID_PRICE_FILTER")
			return
		}
		maxPrice = &v
	}

	lat, lng, err := parseOptionalCoords(r)
	if err != nil {
		response.BadRequest(w, err.Error(), "INVALID_COORDINATES")
		return
	}

	q := r.URL.Query().Get("q")
	res, err := h.service.ListCatalogVendors(r.Context(), categoryID, q, minPrice, maxPrice, lat, lng)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, res)
}

func (h *Handler) HandleGetVendorCatalogue(w http.ResponseWriter, r *http.Request) {
	vendorID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid vendor ID", "INVALID_VENDOR_ID")
		return
	}

	var categoryID *uuid.UUID
	if catStr := strings.TrimSpace(r.URL.Query().Get("category_id")); catStr != "" {
		parsed, catErr := uuid.Parse(catStr)
		if catErr != nil {
			response.BadRequest(w, "Invalid category_id", "INVALID_CATEGORY_ID")
			return
		}
		categoryID = &parsed
	}

	lat, lng, err := parseOptionalCoords(r)
	if err != nil {
		response.BadRequest(w, err.Error(), "INVALID_COORDINATES")
		return
	}

	q := r.URL.Query().Get("q")
	res, err := h.service.GetVendorCatalogue(r.Context(), vendorID, categoryID, q, lat, lng)
	if err != nil {
		if errors.Is(err, database.ErrNotFound) {
			response.NotFound(w, "Vendor not found or not currently active")
			return
		}
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, res)
}

func (h *Handler) HandleSearchCatalog(w http.ResponseWriter, r *http.Request) {
	var categoryID *uuid.UUID
	if catStr := strings.TrimSpace(r.URL.Query().Get("category_id")); catStr != "" {
		parsed, err := uuid.Parse(catStr)
		if err != nil {
			response.BadRequest(w, "Invalid category_id", "INVALID_CATEGORY_ID")
			return
		}
		categoryID = &parsed
	}

	lat, lng, err := parseOptionalCoords(r)
	if err != nil {
		response.BadRequest(w, err.Error(), "INVALID_COORDINATES")
		return
	}

	limit := 20
	if limStr := strings.TrimSpace(r.URL.Query().Get("limit")); limStr != "" {
		if parsed, err := strconv.Atoi(limStr); err == nil && parsed > 0 {
			limit = parsed
		}
	}

	q := r.URL.Query().Get("q")
	res, err := h.service.SearchCatalog(r.Context(), q, categoryID, limit, lat, lng)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, res)
}

func (s *serviceMgmt) ListPublicHomeSections(ctx context.Context, lat, lng *float64) (*models.HomeServiceSectionsResponse, error) {
	sections, err := s.store.Admin().ListHomeServiceSections(ctx, "")
	if err != nil {
		return nil, err
	}
	_, byID, approvedVendors, eligibleListings, ancestors, err := s.loadApprovedCatalogData(ctx)
	if err != nil {
		return nil, err
	}

	locVerified, locNotice := buildLocationMeta(lat, lng)

	// Aggregate eligible options & unique approved vendors per root Main Service,
	// respecting customer coordinates & vendor radius when coordinates are supplied.
	optionCounts := make(map[uuid.UUID]int)
	vendorSets := make(map[uuid.UUID]map[uuid.UUID]bool)

	for _, l := range eligibleListings {
		_, listingRadius := listingAvailabilityAndRadius(l)
		geo := extractVendorGeo(approvedVendors[l.VendorID])
		deliverable, _, _, _ := evalVendorDelivery(geo, listingRadius, lat, lng)
		if !deliverable {
			continue
		}
		for _, cid := range ancestors[l.CategoryID] {
			optionCounts[cid]++
			if vendorSets[cid] == nil {
				vendorSets[cid] = make(map[uuid.UUID]bool)
			}
			vendorSets[cid][l.VendorID] = true
		}
	}

	resp := &models.HomeServiceSectionsResponse{
		OurServices:      make([]*models.HomeServiceSectionItem, 0),
		PopularServices:  make([]*models.HomeServiceSectionItem, 0),
		LocationVerified: locVerified,
		LocationNotice:   locNotice,
	}

	for _, item := range sections {
		if item == nil || !item.IsActive {
			continue
		}
		cat, ok := byID[item.CategoryID]
		if !ok || cat == nil || cat.ParentID != nil || !cat.IsActive || cat.ArchivedAt != nil || cat.DeletedAt != nil {
			continue
		}

		optCount := optionCounts[cat.ID]
		vendCount := len(vendorSets[cat.ID])

		entry := &models.HomeServiceSectionItem{
			ID:             item.ID,
			SectionType:    item.SectionType,
			CategoryID:     cat.ID,
			DisplayOrder:   item.DisplayOrder,
			IsActive:       true,
			Name:           cat.Name,
			Slug:           cat.Slug,
			IconURL:        cat.IconURL,
			BookingRules:   cat.BookingRules,
			CategoryActive: true,
			OptionCount:    optCount,
			VendorCount:    vendCount,
			CreatedAt:      item.CreatedAt,
			UpdatedAt:      item.UpdatedAt,
		}

		if item.SectionType == models.HomeSectionOurServices {
			// Always show all Admin-selected & active Main Services in Our Services,
			// regardless of vendor count or customer address.
			resp.OurServices = append(resp.OurServices, entry)
		} else if item.SectionType == models.HomeSectionPopularServices {
			// Admin-curated Popular Services serves as fallback when there are 0 bookings.
			resp.PopularServices = append(resp.PopularServices, entry)
		}
	}

	// Step 1: Rank Popular Services dynamically by real bookings/orders at this location
	// (or platform-wide when no location coordinates are provided).
	// If there are 0 qualifying bookings, fall back cleanly to Admin's curated Popular Services list.
	popularByBookings, source := s.rankPopularMainServicesByBookings(
		ctx, byID, approvedVendors, eligibleListings, ancestors, optionCounts, vendorSets, lat, lng,
	)
	if len(popularByBookings) > 0 {
		resp.PopularServices = popularByBookings
		resp.PopularSource = source
	} else {
		resp.PopularSource = "admin_curated"
	}

	return resp, nil
}

func isCancelledOrFailedOrderStatus(status string) bool {
	switch strings.ToLower(strings.TrimSpace(status)) {
	case "cancelled", "canceled", "rejected", "declined", "failed":
		return true
	default:
		return false
	}
}

func extractOrderCoords(o *models.AdminOrder) (float64, float64, bool) {
	if o == nil {
		return 0, 0, false
	}
	checkJSON := func(raw json.RawMessage) (float64, float64, bool) {
		if len(raw) == 0 {
			return 0, 0, false
		}
		var m map[string]interface{}
		if err := json.Unmarshal(raw, &m); err != nil {
			return 0, 0, false
		}
		pairs := [][2]string{
			{"delivery_lat", "delivery_lng"},
			{"latitude", "longitude"},
			{"lat", "lng"},
		}
		for _, p := range pairs {
			latV, ok1 := asFloat64(m[p[0]])
			lngV, ok2 := asFloat64(m[p[1]])
			if ok1 && ok2 && (latV != 0 || lngV != 0) {
				return latV, lngV, true
			}
		}
		if addrRaw, ok := m["delivery_address"].(map[string]interface{}); ok {
			for _, p := range pairs {
				latV, ok1 := asFloat64(addrRaw[p[0]])
				lngV, ok2 := asFloat64(addrRaw[p[1]])
				if ok1 && ok2 && (latV != 0 || lngV != 0) {
					return latV, lngV, true
				}
			}
		}
		return 0, 0, false
	}

	if latV, lngV, ok := checkJSON(o.OrderDetails); ok {
		return latV, lngV, true
	}
	if o.Booking != nil {
		if latV, lngV, ok := checkJSON(o.Booking.ServiceAddress); ok {
			return latV, lngV, true
		}
	}
	return 0, 0, false
}

func extractOrderCategoryID(o *models.AdminOrder, listingByID map[uuid.UUID]*models.ProductListing) (uuid.UUID, bool) {
	if o == nil {
		return uuid.Nil, false
	}
	if o.ListingID != nil {
		if l, ok := listingByID[*o.ListingID]; ok && l != nil && l.CategoryID != uuid.Nil {
			return l.CategoryID, true
		}
	}
	if len(o.OrderDetails) > 0 {
		var m map[string]interface{}
		if err := json.Unmarshal(o.OrderDetails, &m); err == nil {
			for _, key := range []string{"category_id", "main_service_id", "service_category_id"} {
				if raw, ok := m[key].(string); ok && strings.TrimSpace(raw) != "" {
					if parsed, err := uuid.Parse(strings.TrimSpace(raw)); err == nil {
						return parsed, true
					}
				}
			}
		}
	}
	return uuid.Nil, false
}

func (s *serviceMgmt) rankPopularMainServicesByBookings(
	ctx context.Context,
	byID map[uuid.UUID]*models.ServiceCategory,
	approvedVendors map[uuid.UUID]*models.GlobalVendorRegistration,
	eligibleListings []*models.ProductListing,
	ancestors map[uuid.UUID][]uuid.UUID,
	optionCounts map[uuid.UUID]int,
	vendorSets map[uuid.UUID]map[uuid.UUID]bool,
	lat, lng *float64,
) ([]*models.HomeServiceSectionItem, string) {
	orders, _, err := s.store.Admin().ListOrders(ctx, "", "", 2000, 0)
	if err != nil {
		orders = nil
	}

	listingByID := make(map[uuid.UUID]*models.ProductListing, len(eligibleListings))
	for _, l := range eligibleListings {
		listingByID[l.ID] = l
	}

	hasCoords := lat != nil && lng != nil
	const localOrderMaxDistanceKM = 50.0
	localBookingCounts := make(map[uuid.UUID]int)
	platformBookingCounts := make(map[uuid.UUID]int)

	for _, o := range orders {
		if o == nil || isCancelledOrFailedOrderStatus(o.Status) {
			continue
		}
		catID, ok := extractOrderCategoryID(o, listingByID)
		if !ok {
			continue
		}

		// Resolve the root Main Service for this order's category
		var rootCat *models.ServiceCategory
		for _, ancID := range ancestors[catID] {
			if c, exists := byID[ancID]; exists && c != nil && c.ParentID == nil {
				rootCat = c
				break
			}
		}
		if rootCat == nil || !rootCat.IsActive || rootCat.ArchivedAt != nil || rootCat.DeletedAt != nil {
			continue
		}

		platformBookingCounts[rootCat.ID]++

		if hasCoords {
			// Ensure this Main Service currently has at least one deliverable vendor at the customer's location
			if len(vendorSets[rootCat.ID]) == 0 {
				continue
			}

			// Verify the order itself was placed in / served for this location
			orderInLocation := false
			if oLat, oLng, hasOrderCoords := extractOrderCoords(o); hasOrderCoords {
				if haversineKM(*lat, *lng, oLat, oLng) <= localOrderMaxDistanceKM {
					orderInLocation = true
				}
			} else if reg, ok := approvedVendors[o.VendorID]; ok && reg != nil {
				geo := extractVendorGeo(reg)
				if deliverable, _, _, _ := evalVendorDelivery(geo, 0, lat, lng); deliverable {
					orderInLocation = true
				}
			}
			if !orderInLocation {
				continue
			}

			localBookingCounts[rootCat.ID]++
		}
	}

	buildEntry := func(cat *models.ServiceCategory, bookingCount int) *models.HomeServiceSectionItem {
		return &models.HomeServiceSectionItem{
			ID:             cat.ID,
			SectionType:    models.HomeSectionPopularServices,
			CategoryID:     cat.ID,
			IsActive:       true,
			Name:           cat.Name,
			Slug:           cat.Slug,
			IconURL:        cat.IconURL,
			BookingRules:   cat.BookingRules,
			CategoryActive: true,
			OptionCount:    optionCounts[cat.ID],
			VendorCount:    len(vendorSets[cat.ID]),
			BookingCount:   bookingCount,
			CreatedAt:      cat.CreatedAt,
			UpdatedAt:      cat.UpdatedAt,
		}
	}

	// Step 1: Nearby bookings at the customer's location.
	if hasCoords && len(localBookingCounts) > 0 {
		ranked := make([]*models.HomeServiceSectionItem, 0, len(localBookingCounts))
		for rootID, count := range localBookingCounts {
			if cat := byID[rootID]; cat != nil {
				ranked = append(ranked, buildEntry(cat, count))
			}
		}
		sort.Slice(ranked, func(i, j int) bool {
			if ranked[i].BookingCount != ranked[j].BookingCount {
				return ranked[i].BookingCount > ranked[j].BookingCount
			}
			if ranked[i].VendorCount != ranked[j].VendorCount {
				return ranked[i].VendorCount > ranked[j].VendorCount
			}
			ci := byID[ranked[i].CategoryID]
			cj := byID[ranked[j].CategoryID]
			if ci != nil && cj != nil && ci.SortOrder != cj.SortOrder {
				return ci.SortOrder < cj.SortOrder
			}
			return strings.ToLower(ranked[i].Name) < strings.ToLower(ranked[j].Name)
		})
		for idx := range ranked {
			ranked[idx].DisplayOrder = idx
		}
		return ranked, "location_bookings"
	}

	// Step 2: 0 bookings at this location, but active vendors serve this area ->
	// show locally available Main Services ranked by overall platform popularity & nearby vendor count.
	if hasCoords {
		nearby := make([]*models.HomeServiceSectionItem, 0)
		for _, cat := range byID {
			if cat == nil || cat.ParentID != nil || !cat.IsActive || cat.ArchivedAt != nil || cat.DeletedAt != nil {
				continue
			}
			if len(vendorSets[cat.ID]) == 0 {
				continue
			}
			nearby = append(nearby, buildEntry(cat, 0))
		}
		if len(nearby) > 0 {
			sort.Slice(nearby, func(i, j int) bool {
				pi := platformBookingCounts[nearby[i].CategoryID]
				pj := platformBookingCounts[nearby[j].CategoryID]
				if pi != pj {
					return pi > pj
				}
				if nearby[i].VendorCount != nearby[j].VendorCount {
					return nearby[i].VendorCount > nearby[j].VendorCount
				}
				if nearby[i].OptionCount != nearby[j].OptionCount {
					return nearby[i].OptionCount > nearby[j].OptionCount
				}
				ci := byID[nearby[i].CategoryID]
				cj := byID[nearby[j].CategoryID]
				if ci != nil && cj != nil && ci.SortOrder != cj.SortOrder {
					return ci.SortOrder < cj.SortOrder
				}
				return strings.ToLower(nearby[i].Name) < strings.ToLower(nearby[j].Name)
			})
			for idx := range nearby {
				nearby[idx].DisplayOrder = idx
			}
			return nearby, "nearby_platform_popular"
		}
		return nil, ""
	}

	// Guest / no location coords yet: rank by overall platform bookings if available.
	if len(platformBookingCounts) > 0 {
		ranked := make([]*models.HomeServiceSectionItem, 0, len(platformBookingCounts))
		for rootID, count := range platformBookingCounts {
			if cat := byID[rootID]; cat != nil {
				ranked = append(ranked, buildEntry(cat, count))
			}
		}
		sort.Slice(ranked, func(i, j int) bool {
			if ranked[i].BookingCount != ranked[j].BookingCount {
				return ranked[i].BookingCount > ranked[j].BookingCount
			}
			if ranked[i].VendorCount != ranked[j].VendorCount {
				return ranked[i].VendorCount > ranked[j].VendorCount
			}
			ci := byID[ranked[i].CategoryID]
			cj := byID[ranked[j].CategoryID]
			if ci != nil && cj != nil && ci.SortOrder != cj.SortOrder {
				return ci.SortOrder < cj.SortOrder
			}
			return strings.ToLower(ranked[i].Name) < strings.ToLower(ranked[j].Name)
		})
		for idx := range ranked {
			ranked[idx].DisplayOrder = idx
		}
		return ranked, "platform_bookings"
	}

	return nil, ""
}

// AddonPartnerVendorOption represents an eligible partner vendor offering a linked Add-on Service
// (e.g. a Transportation or Labour vendor that can fulfill an add-on not provided by Vendor 1).
type AddonPartnerVendorOption struct {
	VendorID         uuid.UUID `json:"vendor_id"`
	VendorName       string    `json:"vendor_name"`
	ListingID        uuid.UUID `json:"listing_id"`
	ListingTitle     string    `json:"listing_title"`
	Description      string    `json:"description,omitempty"`
	UnitPrice        float64   `json:"unit_price"`
	PricingUnit      string    `json:"pricing_unit"`
	DistanceKM       *float64  `json:"distance_km,omitempty"`
	EffectiveRadius  *float64  `json:"effective_radius_km,omitempty"`
	ImageURL         string    `json:"image_url,omitempty"`
	City             string    `json:"city,omitempty"`
	ExcludeSameCheck bool      `json:"-"`
}

func (s *serviceMgmt) ListAddonPartnerVendors(
	ctx context.Context,
	addonServiceID uuid.UUID,
	excludeVendorID *uuid.UUID,
	pickupLat, pickupLng *float64,
) ([]AddonPartnerVendorOption, error) {
	if addonServiceID == uuid.Nil {
		return nil, errors.New("addon_service_id is required")
	}

	_, byID, approvedVendors, eligibleListings, ancestors, err := s.loadApprovedCatalogData(ctx)
	if err != nil {
		return nil, err
	}

	options := make([]AddonPartnerVendorOption, 0)
	for _, l := range eligibleListings {
		if l == nil {
			continue
		}
		if excludeVendorID != nil && *excludeVendorID != uuid.Nil && l.VendorID == *excludeVendorID {
			continue
		}
		// Match listings belonging to addonServiceID or any of its child subcategories
		chain := ancestors[l.CategoryID]
		inAddonSvc := l.CategoryID == addonServiceID
		if !inAddonSvc {
			for _, cid := range chain {
				if cid == addonServiceID {
					inAddonSvc = true
					break
				}
			}
		}
		if !inAddonSvc {
			continue
		}

		_, listingRadius := listingAvailabilityAndRadius(l)
		vReg := approvedVendors[l.VendorID]
		geo := extractVendorGeo(vReg)
		deliverable, distPtr, effRadPtr, _ := evalVendorDelivery(geo, listingRadius, pickupLat, pickupLng)
		if !deliverable {
			continue
		}

		img := ""
		if len(l.Images) > 0 {
			img = strings.TrimSpace(l.Images[0])
		}
		vName := strings.TrimSpace(l.VendorName)
		city := strings.TrimSpace(geo.businessCity)
		if vReg != nil && vName == "" {
			vName = strings.TrimSpace(vReg.BusinessName)
		}
		if vName == "" {
			vName = "Partner Vendor"
		}
		price := effectiveListingPrice(l)
		unit := strings.TrimSpace(l.PricingUnit)
		if unit == "" {
			unit = "trip"
		}
		options = append(options, AddonPartnerVendorOption{
			VendorID:        l.VendorID,
			VendorName:      vName,
			ListingID:       l.ID,
			ListingTitle:    l.Title,
			Description:     l.Description,
			UnitPrice:       price,
			PricingUnit:     unit,
			DistanceKM:      distPtr,
			EffectiveRadius: effRadPtr,
			ImageURL:        img,
			City:            city,
		})
	}

	sort.SliceStable(options, func(i, j int) bool {
		if options[i].DistanceKM != nil && options[j].DistanceKM != nil {
			if *options[i].DistanceKM != *options[j].DistanceKM {
				return *options[i].DistanceKM < *options[j].DistanceKM
			}
		}
		return options[i].UnitPrice < options[j].UnitPrice
	})
	_ = byID
	return options, nil
}

func (h *Handler) HandleListAddonPartnerVendors(w http.ResponseWriter, r *http.Request) {
	rawSvcID := strings.TrimSpace(r.URL.Query().Get("addon_service_id"))
	addonSvcID, err := uuid.Parse(rawSvcID)
	if err != nil {
		response.BadRequest(w, "Valid addon_service_id query parameter is required", "INVALID_ADDON_SERVICE_ID")
		return
	}
	var excludeVendorID *uuid.UUID
	if rawExcl := strings.TrimSpace(r.URL.Query().Get("exclude_vendor_id")); rawExcl != "" {
		if parsed, perr := uuid.Parse(rawExcl); perr == nil {
			excludeVendorID = &parsed
		}
	}
	var pickupLat, pickupLng *float64
	latStr := strings.TrimSpace(r.URL.Query().Get("pickup_lat"))
	lngStr := strings.TrimSpace(r.URL.Query().Get("pickup_lng"))
	if latStr == "" || lngStr == "" {
		latStr = strings.TrimSpace(r.URL.Query().Get("lat"))
		lngStr = strings.TrimSpace(r.URL.Query().Get("lng"))
	}
	if latStr != "" && lngStr != "" {
		if la, e1 := strconv.ParseFloat(latStr, 64); e1 == nil {
			if lo, e2 := strconv.ParseFloat(lngStr, 64); e2 == nil {
				pickupLat = &la
				pickupLng = &lo
			}
		}
	}

	options, err := h.service.ListAddonPartnerVendors(r.Context(), addonSvcID, excludeVendorID, pickupLat, pickupLng)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"addon_service_id": addonSvcID.String(),
		"vendors":          options,
		"total":            len(options),
	})
}

func (h *Handler) HandleListPublicHomeSections(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	lat, lng, err := parseOptionalCoords(r)
	if err != nil {
		response.BadRequest(w, err.Error(), "INVALID_COORDINATES")
		return
	}
	res, err := h.service.ListPublicHomeSections(r.Context(), lat, lng)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, res)
}

func (s *serviceMgmt) ListPublicBanners(ctx context.Context) (*models.PublicPromotionalBannersResponse, error) {
	banners, err := s.store.Admin().ListPromotionalBanners(ctx, false)
	if err != nil {
		return nil, err
	}
	cats, err := s.store.Admin().ListCategories(ctx)
	if err != nil {
		return nil, err
	}
	byID := buildCategoryMap(cats)

	cfg := models.DefaultBannerCarouselConfig()
	if settings, err := s.store.Admin().GetSettings(ctx); err == nil && settings != nil {
		if rawCfg, exists := settings[models.BannerCarouselConfigSettingKey]; exists && rawCfg != nil {
			if parsed, parseErr := models.ParseAndValidateBannerCarouselConfig(rawCfg); parseErr == nil {
				cfg = parsed
			}
		}
	}

	now := time.Now().UTC()
	eligible := make([]*models.PromotionalBanner, 0, len(banners))
	for _, b := range banners {
		if b == nil || b.DeletedAt != nil || !b.IsActive || !b.IsPublished {
			continue
		}
		if b.StartsAt != nil && now.Before(b.StartsAt.UTC()) {
			continue
		}
		if b.EndsAt != nil && !now.Before(b.EndsAt.UTC()) {
			continue
		}

		pub := &models.PromotionalBanner{
			ID:                   b.ID,
			Name:                 b.Name,
			ImageURL:             b.ImageURL,
			Title:                b.Title,
			Subtitle:             b.Subtitle,
			ButtonText:           b.ButtonText,
			DestinationType:      b.DestinationType,
			DestinationAvailable: true,
			DisplayOrder:         b.DisplayOrder,
			StartsAt:             b.StartsAt,
			EndsAt:               b.EndsAt,
			IsActive:             b.IsActive,
			IsPublished:          b.IsPublished,
			CreatedAt:            b.CreatedAt,
			UpdatedAt:            b.UpdatedAt,
		}

		if b.DestinationType != models.BannerDestinationNone {
			if b.DestinationCategoryID == nil {
				continue
			}
			target, ok := byID[*b.DestinationCategoryID]
			if !ok || !models.IsCategoryChainAvailable(target, byID) || !target.BannerDestinationMatches(b.DestinationType) {
				continue
			}
			catID := *b.DestinationCategoryID
			pub.DestinationCategoryID = &catID
			pub.DestinationCategoryName = target.Name
		}

		eligible = append(eligible, pub)
	}

	return &models.PublicPromotionalBannersResponse{
		Banners:        eligible,
		CarouselConfig: cfg,
	}, nil
}

func (h *Handler) HandleListPublicBanners(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	res, err := h.service.ListPublicBanners(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, res)
}

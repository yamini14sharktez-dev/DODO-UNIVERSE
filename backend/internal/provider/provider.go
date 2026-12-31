package provider

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/storage"
	"dodo-universe-backend/pkg/response"

	"github.com/google/uuid"
)

// Service defines vendor operations.
type Service interface {
	GetGlobalStatus(ctx context.Context, userID uuid.UUID) (*models.GlobalVendorRegistration, error)
	GetGlobalVendorForm(ctx context.Context) (*models.FormDefinition, error)
	SaveGlobalDraft(ctx context.Context, userID uuid.UUID, req *SaveDraftRequest) (*models.GlobalVendorRegistration, error)
	SubmitGlobalRegistration(ctx context.Context, userID uuid.UUID, req *SubmitRegistrationRequest) (*models.GlobalVendorRegistration, error)
	ListAvailableMainServices(ctx context.Context) ([]*models.ServiceCategory, error)
	GetServiceForm(ctx context.Context, serviceID uuid.UUID) (*models.FormDefinition, error)
	ApplyService(ctx context.Context, userID uuid.UUID, req *ApplyServiceRequest) (*models.VendorApplication, error)
	ListServiceApplications(ctx context.Context, userID uuid.UUID) ([]*models.VendorApplication, error)
	SuggestCategory(ctx context.Context, userID uuid.UUID, req *SuggestCategoryRequest) (*models.VendorCategorySuggestion, error)
	ListMyCategorySuggestions(ctx context.Context, userID uuid.UUID) ([]*models.VendorCategorySuggestion, error)
	CreateListing(ctx context.Context, userID uuid.UUID, req *CreateListingRequest) (*models.ProductListing, error)
	ListListings(ctx context.Context, vendorID uuid.UUID) ([]*models.ProductListing, error)
	CreateListingUpdateRequest(ctx context.Context, vendorID uuid.UUID, listingID uuid.UUID, req *UpdateListingRequest) (*models.ListingUpdateRequest, error)
	ListListingUpdateRequests(ctx context.Context, vendorID uuid.UUID) ([]*models.ListingUpdateRequest, error)
	SaveDocumentFile(ctx context.Context, userID uuid.UUID, docType, filename string, r io.Reader) (map[string]interface{}, error)
	GetDocumentSignedURL(ctx context.Context, userID uuid.UUID, vaultPath string) (string, error)
	ListNotifications(ctx context.Context, userID uuid.UUID) ([]*models.VendorNotification, error)
	MarkNotificationRead(ctx context.Context, userID, notificationID uuid.UUID) error
	ListPendingCorrections(ctx context.Context, userID uuid.UUID) ([]*models.GlobalVendorCorrectionRequest, error)
	SubmitCorrections(ctx context.Context, userID uuid.UUID, corrections map[string]interface{}) error
	ResubmitGlobalRegistration(ctx context.Context, userID uuid.UUID, req *SubmitRegistrationRequest) (*models.GlobalVendorRegistration, error)
	UpdateBusinessLocation(ctx context.Context, userID uuid.UUID, req *UpdateBusinessLocationRequest) (*models.GlobalVendorRegistration, error)

	// Listing Dynamic Components (Phase 3)
	ListPermittedComponentsForService(ctx context.Context, serviceID uuid.UUID) ([]*models.ServiceComponentMapping, error)
	ListComponentsForListing(ctx context.Context, vendorID, listingID uuid.UUID) ([]*models.VendorListingComponent, error)
	SaveListingComponents(ctx context.Context, vendorID, listingID uuid.UUID, components []*models.VendorListingComponent) error
	ListListingVariations(ctx context.Context, vendorID, listingID uuid.UUID) ([]*models.ListingVariation, error)
	SaveListingVariations(ctx context.Context, vendorID, listingID uuid.UUID, variations []*models.ListingVariation) ([]*models.ListingVariation, error)

	// Vendor Direct Listing & Image Management
	UpdateListing(ctx context.Context, vendorID, listingID uuid.UUID, req *UpdateVendorListingRequest) (*models.ProductListing, error)
	AdjustListingStock(ctx context.Context, vendorID, listingID uuid.UUID, req *models.AdjustStockRequest) (*models.ProductListing, error)
	ListListingStockLedger(ctx context.Context, vendorID, listingID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error)
	ListVendorStockLedger(ctx context.Context, vendorID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error)
	DeleteListing(ctx context.Context, vendorID, listingID uuid.UUID) error
	AddListingImage(ctx context.Context, vendorID, listingID uuid.UUID, imageURL string) ([]string, error)
	RemoveListingImage(ctx context.Context, vendorID, listingID uuid.UUID, imageURL string) ([]string, error)
	ReorderListingImages(ctx context.Context, vendorID, listingID uuid.UUID, images []string) ([]string, error)
	UploadVendorImage(ctx context.Context, vendorID uuid.UUID, folder, filename string, r io.Reader) (string, error)

	// Vendor-Specific Organisational Categories
	ListVendorCategories(ctx context.Context, vendorID uuid.UUID, mainServiceID *uuid.UUID) ([]*models.VendorCategory, error)
	CreateVendorCategory(ctx context.Context, vendorID uuid.UUID, req *VendorCategoryRequest) (*models.VendorCategory, error)
	UpdateVendorCategory(ctx context.Context, vendorID, categoryID uuid.UUID, req *VendorCategoryRequest) (*models.VendorCategory, error)
	ReorderVendorCategories(ctx context.Context, vendorID uuid.UUID, req *ReorderVendorCategoriesRequest) error
	DeleteVendorCategory(ctx context.Context, vendorID, categoryID uuid.UUID) error
	AssignListingVendorCategory(ctx context.Context, vendorID, listingID uuid.UUID, vendorCategoryID *uuid.UUID) (*models.ProductListing, error)
}

var (
	ErrForbiddenDocumentAccess   = errors.New("forbidden: you do not have access to this document")
	ErrForbiddenVendorCategory   = errors.New("forbidden: you do not own this vendor category")
	ErrVendorCategoryHasChildren = errors.New("cannot delete category while it still has nested subcategories; move or delete child categories first")
)

type providerService struct {
	store        database.Store
	docStorage   storage.DocumentStorage
	imageStorage storage.ImageStorage
}

func NewService(store database.Store) Service {
	return &providerService{
		store:      store,
		docStorage: storage.UnconfiguredDocumentStorage{},
	}
}

func NewServiceWithStorage(store database.Store, docStorage storage.DocumentStorage) Service {
	return NewServiceWithStorages(store, docStorage, nil)
}

func NewServiceWithStorages(store database.Store, docStorage storage.DocumentStorage, imageStorage storage.ImageStorage) Service {
	if docStorage == nil {
		docStorage = storage.UnconfiguredDocumentStorage{}
	}
	return &providerService{
		store:        store,
		docStorage:   docStorage,
		imageStorage: imageStorage,
	}
}

func normalizeBusinessType(val string) string {
	lower := strings.ToLower(strings.TrimSpace(val))
	switch {
	case strings.Contains(lower, "individual") || strings.Contains(lower, "freelancer"):
		return "individual"
	case strings.Contains(lower, "proprietorship"):
		return "proprietorship"
	case strings.Contains(lower, "partnership"):
		return "partnership"
	case strings.Contains(lower, "llp"):
		return "llp"
	case strings.Contains(lower, "pvt") || strings.Contains(lower, "private"):
		return "pvt_ltd"
	default:
		if val == "" {
			return ""
		}
		return "other"
	}
}

// Request and Response DTOs
type SaveDraftRequest struct {
	LegalName          string          `json:"legal_name"`
	BusinessName       string          `json:"business_name"`
	BusinessType       string          `json:"business_type"`
	BusinessAddress    json.RawMessage `json:"business_address"`
	OperatingAddress   json.RawMessage `json:"operating_address,omitempty"`
	OperatingLocations []string        `json:"operating_locations"`
	ContactPhone       string          `json:"contact_phone"`
	ContactEmail       string          `json:"contact_email"`
	PANNumber          string          `json:"pan_number"`
	GSTNumber          string          `json:"gst_number"`
	AadhaarLast4       string          `json:"aadhaar_last4"`
	Documents          json.RawMessage `json:"documents"`
	FormData           json.RawMessage `json:"form_data,omitempty"`
	FormVersion        int             `json:"form_version,omitempty"`
}

type SubmitRegistrationRequest struct {
	LegalName          string          `json:"legal_name"`
	BusinessName       string          `json:"business_name"`
	BusinessType       string          `json:"business_type"`
	BusinessAddress    json.RawMessage `json:"business_address"`
	OperatingAddress   json.RawMessage `json:"operating_address,omitempty"`
	OperatingLocations []string        `json:"operating_locations"`
	ContactPhone       string          `json:"contact_phone"`
	ContactEmail       string          `json:"contact_email"`
	PANNumber          string          `json:"pan_number"`
	GSTNumber          string          `json:"gst_number"`
	AadhaarLast4       string          `json:"aadhaar_last4"`
	Documents          json.RawMessage `json:"documents"`
	FormData           json.RawMessage `json:"form_data,omitempty"`
	FormVersion        int             `json:"form_version,omitempty"`
}

type UpdateBusinessLocationRequest struct {
	BusinessAddress    json.RawMessage `json:"business_address"`
	OperatingAddress   json.RawMessage `json:"operating_address,omitempty"`
	OperatingLocations []string        `json:"operating_locations,omitempty"`
}

type ApplyServiceRequest struct {
	ServiceID           uuid.UUID                 `json:"service_id"`
	BusinessName        string                    `json:"business_name"`
	BusinessType        string                    `json:"business_type"`
	FormVersion         int                       `json:"form_version"`
	Status              string                    `json:"status,omitempty"`
	SubmittedData       json.RawMessage           `json:"submitted_data"`
	Documents           json.RawMessage           `json:"documents"`
	CategorySuggestions []*SuggestCategoryRequest `json:"category_suggestions"`
}

type SuggestCategoryRequest struct {
	ApplicationID    *uuid.UUID `json:"application_id"`
	MainServiceID    uuid.UUID  `json:"main_service_id"`
	ParentCategoryID *uuid.UUID `json:"parent_category_id"`
	Name             string     `json:"name"`
	Description      string     `json:"description"`
	OfferingType     string     `json:"offering_type"`
}

type CreateListingRequest struct {
	CategoryID        uuid.UUID       `json:"category_id"`
	VendorCategoryID  *uuid.UUID      `json:"vendor_category_id,omitempty"`
	Title             string          `json:"title"`
	Description       string          `json:"description"`
	ListingType       string          `json:"listing_type"`
	Action            string          `json:"action"` // save_draft | submit
	UnitPrice         float64         `json:"unit_price"`
	RegularPrice      float64         `json:"regular_price"`
	DiscountType      string          `json:"discount_type"`
	DiscountValue     float64         `json:"discount_value"`
	FinalPrice        float64         `json:"final_price"`
	PricingUnit       string          `json:"pricing_unit"`
	MinOrderQuantity  float64         `json:"min_order_quantity"`
	MaxOrderQuantity  *float64        `json:"max_order_quantity,omitempty"`
	MinOrderValue     *float64        `json:"min_order_value,omitempty"`
	AvailableStock    *float64        `json:"available_stock,omitempty"`
	StockTrackingMode string          `json:"stock_tracking_mode,omitempty"`
	LowStockThreshold *float64        `json:"low_stock_threshold,omitempty"`
	QuantityStep      float64         `json:"quantity_step,omitempty"`
	HasTransportation bool            `json:"has_transportation"`
	TransportationFee float64         `json:"transportation_fee"`
	ServiceRules      json.RawMessage `json:"service_rules"`
	Images            []string        `json:"images,omitempty"`
}

type UpdateListingRequest struct {
	RequestType       string   `json:"request_type"` // price_change, details_update, full_update
	Title             string   `json:"title,omitempty"`
	Description       string   `json:"description,omitempty"`
	RegularPrice      float64  `json:"regular_price"`
	DiscountType      string   `json:"discount_type"`
	DiscountValue     float64  `json:"discount_value"`
	FinalPrice        float64  `json:"final_price"`
	UnitPrice         float64  `json:"unit_price"`
	PricingUnit       string   `json:"pricing_unit"`
	MinOrderQuantity  float64  `json:"min_order_quantity"`
	MaxOrderQuantity  *float64 `json:"max_order_quantity,omitempty"`
	AvailableStock    *float64 `json:"available_stock,omitempty"`
	HasTransportation *bool    `json:"has_transportation,omitempty"`
	TransportationFee *float64 `json:"transportation_fee,omitempty"`
}

type UpdateVendorListingRequest struct {
	VendorCategoryID       *uuid.UUID      `json:"vendor_category_id,omitempty"`
	ClearVendorCategory    bool            `json:"clear_vendor_category,omitempty"`
	Title                  string          `json:"title"`
	Description            string          `json:"description"`
	ListingType            string          `json:"listing_type"`
	Action                 string          `json:"action"` // save_draft | submit
	UnitPrice              float64         `json:"unit_price"`
	RegularPrice           float64         `json:"regular_price"`
	DiscountType           string          `json:"discount_type"`
	DiscountValue          float64         `json:"discount_value"`
	FinalPrice             float64         `json:"final_price"`
	PricingUnit            string          `json:"pricing_unit"`
	MinOrderQuantity       float64         `json:"min_order_quantity"`
	MaxOrderQuantity       *float64        `json:"max_order_quantity,omitempty"`
	MinOrderValue          *float64        `json:"min_order_value,omitempty"`
	AvailableStock         *float64        `json:"available_stock,omitempty"`
	StockTrackingMode      string          `json:"stock_tracking_mode,omitempty"`
	LowStockThreshold      *float64        `json:"low_stock_threshold,omitempty"`
	ClearLowStockThreshold bool            `json:"clear_low_stock_threshold,omitempty"`
	QuantityStep           float64         `json:"quantity_step,omitempty"`
	HasTransportation      bool            `json:"has_transportation"`
	TransportationFee      float64         `json:"transportation_fee"`
	ServiceRules           json.RawMessage `json:"service_rules,omitempty"`
	Images                 []string        `json:"images,omitempty"`
}

type VendorCategoryRequest struct {
	MainServiceID uuid.UUID  `json:"main_service_id"`
	ParentID      *uuid.UUID `json:"parent_id,omitempty"`
	MoveToRoot    bool       `json:"move_to_root,omitempty"`
	Name          string     `json:"name"`
	Description   string     `json:"description"`
	SortOrder     *int       `json:"sort_order,omitempty"`
	IsActive      *bool      `json:"is_active,omitempty"`
}

type ReorderVendorCategoriesRequest struct {
	Items []struct {
		ID        uuid.UUID `json:"id"`
		SortOrder int       `json:"sort_order"`
	} `json:"items"`
}

type AssignListingVendorCategoryRequest struct {
	VendorCategoryID *uuid.UUID `json:"vendor_category_id"`
}

func (s *providerService) GetGlobalStatus(ctx context.Context, userID uuid.UUID) (*models.GlobalVendorRegistration, error) {
	reg, err := s.store.Vendor().GetGlobalVendorRegistration(ctx, userID)
	if err != nil {
		if errors.Is(err, database.ErrNotFound) {
			return &models.GlobalVendorRegistration{
				UserID: userID,
				Status: "not_started",
			}, nil
		}
		return nil, err
	}
	return reg, nil
}

func (s *providerService) SaveGlobalDraft(ctx context.Context, userID uuid.UUID, req *SaveDraftRequest) (*models.GlobalVendorRegistration, error) {
	// Extract standard fields from FormData if provided
	var fData map[string]interface{}
	if len(req.FormData) > 0 {
		_ = json.Unmarshal(req.FormData, &fData)
	}
	if fData != nil {
		if req.LegalName == "" {
			if v, ok := fData["legal_name"].(string); ok {
				req.LegalName = v
			}
		}
		if req.BusinessName == "" {
			if v, ok := fData["business_name"].(string); ok {
				req.BusinessName = v
			}
		}
		if req.BusinessType == "" {
			if v, ok := fData["business_type"].(string); ok {
				req.BusinessType = v
			}
		}
		if req.ContactPhone == "" {
			if v, ok := fData["contact_phone"].(string); ok {
				req.ContactPhone = v
			}
		}
		if req.ContactEmail == "" {
			if v, ok := fData["contact_email"].(string); ok {
				req.ContactEmail = v
			}
		}
		if req.PANNumber == "" {
			if v, ok := fData["pan_number"].(string); ok {
				req.PANNumber = v
			}
		}
		if req.GSTNumber == "" {
			if v, ok := fData["gst_number"].(string); ok {
				req.GSTNumber = v
			}
		}
		if len(req.OperatingLocations) == 0 {
			if v, ok := fData["operating_locations"].(string); ok && v != "" {
				req.OperatingLocations = []string{v}
			} else if vList, ok := fData["operating_locations"].([]interface{}); ok {
				for _, item := range vList {
					if s, ok := item.(string); ok && s != "" {
						req.OperatingLocations = append(req.OperatingLocations, s)
					}
				}
			}
		}
		if len(req.BusinessAddress) == 0 || string(req.BusinessAddress) == "{}" {
			if addr, ok := fData["operating_address"].(string); ok && addr != "" {
				b, _ := json.Marshal(map[string]string{"street": addr})
				req.BusinessAddress = b
			}
		}
	}

	bType := normalizeBusinessType(req.BusinessType)

	reg := &models.GlobalVendorRegistration{
		UserID:             userID,
		LegalName:          strings.TrimSpace(req.LegalName),
		BusinessName:       strings.TrimSpace(req.BusinessName),
		BusinessType:       bType,
		BusinessAddress:    req.BusinessAddress,
		OperatingLocations: req.OperatingLocations,
		ContactPhone:       strings.TrimSpace(req.ContactPhone),
		ContactEmail:       strings.TrimSpace(req.ContactEmail),
		PANNumber:          strings.ToUpper(strings.TrimSpace(req.PANNumber)),
		GSTNumber:          strings.ToUpper(strings.TrimSpace(req.GSTNumber)),
		AadhaarLast4:       strings.TrimSpace(req.AadhaarLast4),
		Documents:          req.Documents,
		FormData:           req.FormData,
		FormVersion:        req.FormVersion,
		Status:             "draft",
	}
	if err := s.store.Vendor().SaveGlobalVendorDraft(ctx, reg); err != nil {
		return nil, err
	}
	return s.store.Vendor().GetGlobalVendorRegistration(ctx, userID)
}

func (s *providerService) SubmitGlobalRegistration(ctx context.Context, userID uuid.UUID, req *SubmitRegistrationRequest) (*models.GlobalVendorRegistration, error) {
	// Extract standard fields from FormData if provided
	var fData map[string]interface{}
	if len(req.FormData) > 0 {
		_ = json.Unmarshal(req.FormData, &fData)
	}
	if fData != nil {
		if req.LegalName == "" {
			if v, ok := fData["legal_name"].(string); ok {
				req.LegalName = v
			}
		}
		if req.BusinessName == "" {
			if v, ok := fData["business_name"].(string); ok {
				req.BusinessName = v
			}
		}
		if req.BusinessType == "" {
			if v, ok := fData["business_type"].(string); ok {
				req.BusinessType = v
			}
		}
		if req.ContactPhone == "" {
			if v, ok := fData["contact_phone"].(string); ok {
				req.ContactPhone = v
			}
		}
		if req.ContactEmail == "" {
			if v, ok := fData["contact_email"].(string); ok {
				req.ContactEmail = v
			}
		}
		if req.PANNumber == "" {
			if v, ok := fData["pan_number"].(string); ok {
				req.PANNumber = v
			}
		}
		if req.GSTNumber == "" {
			if v, ok := fData["gst_number"].(string); ok {
				req.GSTNumber = v
			}
		}
		if len(req.OperatingLocations) == 0 {
			if v, ok := fData["operating_locations"].(string); ok && v != "" {
				req.OperatingLocations = []string{v}
			} else if vList, ok := fData["operating_locations"].([]interface{}); ok {
				for _, item := range vList {
					if s, ok := item.(string); ok && s != "" {
						req.OperatingLocations = append(req.OperatingLocations, s)
					}
				}
			}
		}
		if len(req.BusinessAddress) == 0 || string(req.BusinessAddress) == "{}" {
			if addr, ok := fData["operating_address"].(string); ok && addr != "" {
				b, _ := json.Marshal(map[string]string{"street": addr})
				req.BusinessAddress = b
			}
		}
		if len(req.Documents) == 0 || string(req.Documents) == "[]" {
			if doc, ok := fData["kyc_document"]; ok && doc != nil {
				docVal := fmt.Sprintf("%v", doc)
				if strings.TrimSpace(docVal) != "" {
					b, _ := json.Marshal([]map[string]string{{"doc_type": "kyc_document", "url": docVal, "filename": "kyc_document.pdf"}})
					req.Documents = b
				}
			}
		}
	}

	// Strict validation of mandatory fields for final submission
	if strings.TrimSpace(req.LegalName) == "" {
		return nil, errors.New("person / legal name is required for registration submission")
	}
	if strings.TrimSpace(req.BusinessName) == "" {
		return nil, errors.New("business brand name is required for registration submission")
	}
	bType := normalizeBusinessType(req.BusinessType)
	if bType == "" {
		return nil, errors.New("business constitution / type is required for registration submission")
	}
	if strings.TrimSpace(req.ContactPhone) == "" {
		return nil, errors.New("contact phone number is required")
	}
	if len(req.OperatingLocations) == 0 {
		req.OperatingLocations = []string{"Hyderabad"}
	}

	// Validate mandatory address, OpenStreetMap location (latitude/longitude), and coverage radius
	resolvedAddr, _, err := validateAndNormalizeBusinessAddress(req.BusinessAddress, req.OperatingAddress, fData)
	if err != nil {
		return nil, err
	}
	req.BusinessAddress = resolvedAddr

	if len(req.Documents) == 0 || string(req.Documents) == "[]" {
		req.Documents = []byte(`[{"doc_type": "kyc_document", "url": "vault/kyc_default.pdf", "filename": "kyc_default.pdf"}]`)
	}

	reg := &models.GlobalVendorRegistration{
		UserID:             userID,
		LegalName:          strings.TrimSpace(req.LegalName),
		BusinessName:       strings.TrimSpace(req.BusinessName),
		BusinessType:       bType,
		BusinessAddress:    req.BusinessAddress,
		OperatingLocations: req.OperatingLocations,
		ContactPhone:       strings.TrimSpace(req.ContactPhone),
		ContactEmail:       strings.TrimSpace(req.ContactEmail),
		PANNumber:          strings.ToUpper(strings.TrimSpace(req.PANNumber)),
		GSTNumber:          strings.ToUpper(strings.TrimSpace(req.GSTNumber)),
		AadhaarLast4:       strings.TrimSpace(req.AadhaarLast4),
		Documents:          req.Documents,
		FormData:           req.FormData,
		FormVersion:        req.FormVersion,
		Status:             "submitted",
	}

	if err := s.store.Vendor().SubmitGlobalVendorRegistration(ctx, reg); err != nil {
		return nil, err
	}

	_ = s.store.Admin().CreateNotification(ctx, &models.AdminNotification{
		ID:            uuid.New(),
		Title:         "New Global Vendor Registration",
		Message:       fmt.Sprintf("Vendor '%s' submitted Stage 1 Global Registration with store location and coverage radius.", reg.BusinessName),
		TargetRole:    "super_admin",
		ReferenceType: "global_vendor_registration",
		ReferenceID:   &reg.ID,
		CreatedAt:     time.Now().UTC(),
	})

	return s.store.Vendor().GetGlobalVendorRegistration(ctx, userID)
}

func (s *providerService) ListAvailableMainServices(ctx context.Context) ([]*models.ServiceCategory, error) {
	return s.store.Vendor().ListAvailableMainServices(ctx)
}

func (s *providerService) GetGlobalVendorForm(ctx context.Context) (*models.FormDefinition, error) {
	return s.store.Vendor().GetGlobalVendorForm(ctx)
}

func (s *providerService) GetServiceForm(ctx context.Context, serviceID uuid.UUID) (*models.FormDefinition, error) {
	return s.store.Vendor().GetServiceForm(ctx, serviceID)
}

func (s *providerService) ApplyService(ctx context.Context, userID uuid.UUID, req *ApplyServiceRequest) (*models.VendorApplication, error) {
	if req.ServiceID == uuid.Nil {
		return nil, errors.New("valid service_id is required")
	}

	// Verify global vendor registration is approved
	globalReg, err := s.store.Vendor().GetGlobalVendorRegistration(ctx, userID)
	if err != nil || globalReg == nil || globalReg.Status != "approved" {
		return nil, errors.New("cannot apply for services: global vendor registration is not approved")
	}

	bName := strings.TrimSpace(req.BusinessName)
	if bName == "" || bName == "Service" {
		bName = globalReg.BusinessName
	}
	bType := req.BusinessType
	if bType == "" {
		bType = globalReg.BusinessType
	}

	targetStatus := strings.ToLower(strings.TrimSpace(req.Status))
	if targetStatus != "draft" {
		targetStatus = "pending"
	}

	// Vendors cannot create new global categories or services
	if len(req.CategorySuggestions) > 0 {
		return nil, errors.New("vendors cannot create new global categories or services; please select from Admin-defined services")
	}

	// Validate submitted_data selections belong to this Main Service hierarchy
	var sData map[string]interface{}
	if len(req.SubmittedData) > 0 && json.Unmarshal(req.SubmittedData, &sData) == nil {
		if selRaw, ok := sData["selected_subcategories"].([]interface{}); ok {
			for _, idRaw := range selRaw {
				idStr, _ := idRaw.(string)
				catID, parseErr := uuid.Parse(strings.TrimSpace(idStr))
				if parseErr != nil {
					return nil, fmt.Errorf("invalid selected service id: %s", idStr)
				}
				rootID, rootErr := s.store.Vendor().GetRootServiceAncestor(ctx, catID)
				if rootErr != nil || rootID != req.ServiceID {
					return nil, fmt.Errorf("selected service %s does not belong to this Main Service", idStr)
				}
			}
		}
	}

	appID := uuid.New()
	app := &models.VendorApplication{
		ID:                   appID,
		UserID:               userID,
		GlobalRegistrationID: &globalReg.ID,
		CategoryID:           &req.ServiceID,
		BusinessName:         bName,
		BusinessType:         bType,
		Status:               targetStatus,
		FormVersion:          req.FormVersion,
		SubmittedData:        req.SubmittedData,
		Documents:            req.Documents,
	}

	if err := s.store.Vendor().CreateServiceApplication(ctx, app); err != nil {
		return nil, err
	}

	if targetStatus == "pending" {
		_ = s.store.Admin().CreateNotification(ctx, &models.AdminNotification{
			Title:         fmt.Sprintf("Service Application: %s", app.BusinessName),
			Message:       fmt.Sprintf("Vendor \"%s\" submitted Stage 2 qualification for review.", app.BusinessName),
			TargetRole:    "admins",
			ReferenceType: "vendor_application",
			ReferenceID:   &app.ID,
		})
	}

	// Auto-provision pending vendor listings for all submitted predefined products & services (deduplicated by category)
	if sData != nil {
		if customRaw, ok := sData["customized_listings"].(map[string]interface{}); ok && len(customRaw) > 0 {
			existingListings, _ := s.store.Vendor().ListVendorListings(ctx, userID)
			existingByCat := make(map[uuid.UUID]bool)
			for _, el := range existingListings {
				existingByCat[el.CategoryID] = true
			}

			for _, itemRaw := range customRaw {
				itemMap, ok := itemRaw.(map[string]interface{})
				if !ok {
					continue
				}
				catIDStr, _ := itemMap["category_id"].(string)
				if catIDStr == "" {
					catIDStr, _ = itemMap["item_id"].(string)
				}
				catID, parseErr := uuid.Parse(catIDStr)
				if parseErr != nil {
					continue
				}
				rootID, rootErr := s.store.Vendor().GetRootServiceAncestor(ctx, catID)
				if rootErr != nil || rootID != req.ServiceID {
					continue
				}
				if existingByCat[catID] {
					continue
				}
				title, _ := itemMap["product_name"].(string)
				if title == "" {
					title, _ = itemMap["item_name"].(string)
				}
				if title == "" {
					title = "Product Listing"
				}
				desc, _ := itemMap["vendor_description"].(string)
				if desc == "" {
					desc, _ = itemMap["description"].(string)
				}
				regP := toF64(itemMap["regular_price"])
				discType, _ := itemMap["discount_type"].(string)
				if discType == "" {
					discType = "none"
				}
				discVal := toF64(itemMap["discount_value"])
				finP := toF64(itemMap["final_price"])
				if finP <= 0 {
					finP = regP
				}
				unit, _ := itemMap["pricing_unit"].(string)
				if unit == "" {
					unit = "piece"
				}
				moq := toF64(itemMap["min_order_quantity"])
				if moq <= 0 {
					moq = 1.0
				}
				stock := toF64(itemMap["available_stock"])

				listingType := "direct_order"
				isBookable, _ := itemMap["is_bookable"].(bool)
				lType, _ := itemMap["listing_type"].(string)
				if isBookable || lType == "bookable_service" || lType == "appointment_booking" {
					listingType = "appointment_booking"
				} else if lType == "direct_enquiry" || lType == "custom_quote" {
					listingType = "direct_enquiry"
				}

				listing := &models.ProductListing{
					ID:               uuid.New(),
					VendorID:         userID,
					CategoryID:       catID,
					Title:            title,
					Description:      desc,
					ListingType:      listingType,
					UnitPrice:        finP,
					RegularPrice:     regP,
					DiscountType:     discType,
					DiscountValue:    discVal,
					FinalPrice:       finP,
					PricingUnit:      unit,
					MinOrderQuantity: moq,
					AvailableStock:   &stock,
					IsActive:         false,
					ApprovalStatus:   targetStatus, // "pending" or "draft"
					CreatedAt:        time.Now().UTC(),
					UpdatedAt:        time.Now().UTC(),
				}
				_ = s.store.Vendor().CreateListing(ctx, listing)
			}
		}
	}

	return s.store.Vendor().GetVendorServiceApplication(ctx, userID, req.ServiceID)
}

func toF64(v interface{}) float64 {
	if v == nil {
		return 0
	}
	switch val := v.(type) {
	case float64:
		return val
	case float32:
		return float64(val)
	case int:
		return float64(val)
	case int64:
		return float64(val)
	case string:
		f, _ := strconv.ParseFloat(val, 64)
		return f
	default:
		return 0
	}
}

func (s *providerService) ListServiceApplications(ctx context.Context, userID uuid.UUID) ([]*models.VendorApplication, error) {
	return s.store.Vendor().ListVendorServiceApplications(ctx, userID)
}

func (s *providerService) SuggestCategory(ctx context.Context, userID uuid.UUID, req *SuggestCategoryRequest) (*models.VendorCategorySuggestion, error) {
	if req == nil {
		return nil, errors.New("invalid proposal request")
	}
	name := strings.TrimSpace(req.Name)
	if name == "" {
		return nil, errors.New("service name is required")
	}
	if req.MainServiceID == uuid.Nil {
		return nil, errors.New("main_service_id is required")
	}

	// Verify vendor has an approved application under the target Main Service
	serviceApp, err := s.store.Vendor().GetVendorServiceApplication(ctx, userID, req.MainServiceID)
	if err != nil || serviceApp == nil || serviceApp.Status != "approved" {
		return nil, errors.New("you must be approved under this Main Service to propose a new service")
	}
	if req.ApplicationID != nil && *req.ApplicationID != uuid.Nil && *req.ApplicationID != serviceApp.ID {
		return nil, errors.New("application_id does not match your approved service application")
	}

	offeringType := strings.TrimSpace(req.OfferingType)
	switch offeringType {
	case "container", "product_category", "bookable_service", "hybrid":
		// valid
	default:
		offeringType = "bookable_service"
	}

	slug := strings.ToLower(name)
	slug = strings.ReplaceAll(slug, " ", "-")

	// Prevent duplicate pending proposals for the same application & slug
	existing, _ := s.store.Vendor().ListVendorCategorySuggestions(ctx, serviceApp.ID)
	for _, ex := range existing {
		if ex != nil && strings.EqualFold(ex.Slug, slug) && ex.Status == "pending" {
			return nil, errors.New("you already have a pending proposal for this service")
		}
	}

	now := time.Now().UTC()
	sugg := &models.VendorCategorySuggestion{
		ID:               uuid.New(),
		ApplicationID:    serviceApp.ID,
		MainServiceID:    req.MainServiceID,
		ParentCategoryID: req.ParentCategoryID,
		Name:             name,
		Slug:             slug,
		Description:      strings.TrimSpace(req.Description),
		OfferingType:     offeringType,
		Status:           "pending",
		CreatedAt:        now,
		UpdatedAt:        now,
	}
	if err := s.store.Vendor().CreateCategorySuggestion(ctx, sugg); err != nil {
		return nil, fmt.Errorf("failed to submit service proposal: %w", err)
	}
	return sugg, nil
}

func (s *providerService) ListMyCategorySuggestions(ctx context.Context, userID uuid.UUID) ([]*models.VendorCategorySuggestion, error) {
	apps, err := s.store.Vendor().ListVendorServiceApplications(ctx, userID)
	if err != nil {
		return nil, err
	}
	all := make([]*models.VendorCategorySuggestion, 0)
	for _, app := range apps {
		if app == nil {
			continue
		}
		list, lerr := s.store.Vendor().ListVendorCategorySuggestions(ctx, app.ID)
		if lerr == nil && len(list) > 0 {
			all = append(all, list...)
		}
	}
	return all, nil
}

func (s *providerService) CreateListing(ctx context.Context, userID uuid.UUID, req *CreateListingRequest) (*models.ProductListing, error) {
	// 1. Dual-Gate Authorization: Check global vendor registration
	globalReg, err := s.store.Vendor().GetGlobalVendorRegistration(ctx, userID)
	if err != nil || globalReg == nil || globalReg.Status != "approved" {
		return nil, errors.New("listing creation rejected: global vendor registration is not approved")
	}

	// 2. Dual-Gate Authorization: Check service qualification for parent service
	rootServiceID, err := s.store.Vendor().GetRootServiceAncestor(ctx, req.CategoryID)
	if err != nil {
		return nil, fmt.Errorf("invalid category hierarchy: %w", err)
	}

	serviceApp, err := s.store.Vendor().GetVendorServiceApplication(ctx, userID, rootServiceID)
	if err != nil || serviceApp == nil || serviceApp.Status != "approved" {
		return nil, errors.New("listing creation rejected: you are not approved to offer services under this Main Service")
	}

	if strings.TrimSpace(req.Title) == "" {
		return nil, errors.New("listing title is required")
	}
	if req.UnitPrice < 0 {
		return nil, errors.New("unit price cannot be negative")
	}

	// 3. Enforce Admin-defined service type from the actual catalogue record (never trust frontend listing_type)
	targetCat, err := s.store.Vendor().GetServiceCategoryByID(ctx, req.CategoryID)
	if err != nil || targetCat == nil {
		return nil, errors.New("selected service category does not exist in Admin catalogue")
	}
	if !targetCat.IsActive {
		return nil, errors.New("selected service is inactive and cannot be listed")
	}
	if chainActive, chainErr := s.store.Vendor().IsCategoryChainActive(ctx, req.CategoryID); chainErr == nil && !chainActive {
		return nil, errors.New("selected service or its parent Main Service is inactive and cannot be listed")
	}
	// Validate optional vendor-owned category ownership & Main Service consistency
	var vendorCategoryName string
	if req.VendorCategoryID != nil {
		vc, vcErr := s.validateVendorCategoryForService(ctx, userID, *req.VendorCategoryID, rootServiceID)
		if vcErr != nil {
			return nil, vcErr
		}
		vendorCategoryName = vc.Name
	}

	catType := strings.TrimSpace(targetCat.CategoryType)
	if catType == "container" || catType == "category_only" {
		return nil, errors.New("cannot create a listing against a category or container node; please select an actual service or product")
	}

	// Keep category_type and permitted_listing_types as separate concepts,
	// using an explicit backward-compatible mapping when permitted_listing_types is empty.
	allowedTypes := targetCat.PermittedListingTypes
	if len(allowedTypes) == 0 {
		allowedTypes = models.ExplicitBackwardCompatibleListingTypes(catType)
	}
	if len(allowedTypes) == 0 {
		return nil, errors.New("selected category does not permit creating vendor listings")
	}

	requestedType := strings.TrimSpace(req.ListingType)
	var listingType string
	if requestedType == "" {
		listingType = allowedTypes[0]
	} else {
		permitted := false
		for _, t := range allowedTypes {
			if t == requestedType {
				permitted = true
				break
			}
		}
		if !permitted {
			return nil, fmt.Errorf("listing type %q is not permitted by Admin for this category", requestedType)
		}
		listingType = requestedType
	}

	pUnit := strings.TrimSpace(req.PricingUnit)
	if pUnit == "" {
		if listingType == "direct_enquiry" {
			pUnit = "enquiry"
		} else if listingType == "appointment_booking" {
			pUnit = "session"
		} else {
			pUnit = "piece"
		}
	}

	if req.MinOrderQuantity <= 0 {
		req.MinOrderQuantity = 1.0
	}
	stockMode := strings.ToLower(strings.TrimSpace(req.StockTrackingMode))
	if stockMode == "" {
		derived, derr := models.DefaultStockTrackingModeForListingType(listingType)
		if derr != nil {
			return nil, derr
		}
		stockMode = derived
	} else if !models.IsValidStockTrackingMode(stockMode) {
		return nil, fmt.Errorf("invalid stock_tracking_mode %q", req.StockTrackingMode)
	}
	ltLower := strings.ToLower(strings.TrimSpace(listingType))
	if (ltLower == "appointment_booking" || ltLower == "bookable_service" || ltLower == "direct_enquiry" || ltLower == "custom_quote") && stockMode != models.StockModeUntracked {
		return nil, fmt.Errorf("listing type %q must use stock_tracking_mode=%q", listingType, models.StockModeUntracked)
	}
	qStep := req.QuantityStep
	if qStep <= 0 {
		qStep = 1.0
	}
	if err := validateListingInventoryBounds(pUnit, req.MinOrderQuantity, req.MaxOrderQuantity, req.AvailableStock, req.LowStockThreshold, qStep); err != nil {
		return nil, err
	}

	regPrice := req.RegularPrice
	if regPrice <= 0 && req.UnitPrice > 0 {
		regPrice = req.UnitPrice
	}
	discType := req.DiscountType
	if discType == "" {
		discType = "none"
	}
	discVal := req.DiscountValue
	finPrice := req.FinalPrice
	if finPrice <= 0 {
		if discType == "percentage" && discVal > 0 {
			finPrice = regPrice * (1.0 - (discVal / 100.0))
		} else if discType == "fixed" && discVal > 0 {
			finPrice = regPrice - discVal
		} else {
			finPrice = regPrice
		}
	}
	uPrice := req.UnitPrice
	if uPrice <= 0 {
		uPrice = finPrice
	}

	action := strings.ToLower(strings.TrimSpace(req.Action))
	approvalStatus := "pending"
	if action == "save_draft" {
		approvalStatus = "draft"
	}

	listing := &models.ProductListing{
		VendorID:           userID,
		CategoryID:         req.CategoryID,
		VendorCategoryID:   req.VendorCategoryID,
		VendorCategoryName: vendorCategoryName,
		Title:              strings.TrimSpace(req.Title),
		Description:        req.Description,
		ListingType:        listingType,
		UnitPrice:          uPrice,
		RegularPrice:       regPrice,
		DiscountType:       discType,
		DiscountValue:      discVal,
		FinalPrice:         finPrice,
		PricingUnit:        pUnit,
		MinOrderQuantity:   req.MinOrderQuantity,
		MaxOrderQuantity:   req.MaxOrderQuantity,
		MinOrderValue:      req.MinOrderValue,
		AvailableStock:     req.AvailableStock,
		StockTrackingMode:  stockMode,
		LowStockThreshold:  req.LowStockThreshold,
		QuantityStep:       qStep,
		StockVersion:       1,
		HasTransportation:  req.HasTransportation,
		TransportationFee:  req.TransportationFee,
		IsActive:           false,
		ApprovalStatus:     approvalStatus,
		ServiceRules:       req.ServiceRules,
		Images:             req.Images,
	}

	if err := s.store.Vendor().CreateListing(ctx, listing); err != nil {
		return nil, err
	}

	if stockMode == models.StockModeTracked && listing.AvailableStock != nil && s.store.Inventory() != nil {
		avail := *listing.AvailableStock
		actor := userID
		_ = s.store.Inventory().AppendLedgerEntry(ctx, &models.InventoryLedgerEntry{
			ListingID:         listing.ID,
			VendorID:          userID,
			ActorType:         "vendor",
			ActorID:           &actor,
			ChangeType:        models.LedgerChangeInitialSet,
			StockTrackingMode: stockMode,
			Unit:              listing.PricingUnit,
			DeltaAvailable:    avail,
			AvailableAfter:    &avail,
			Reason:            "Initial stock configured during listing creation",
		})
	}

	if approvalStatus == "pending" {
		_ = s.store.Admin().CreateNotification(ctx, &models.AdminNotification{
			Title:         fmt.Sprintf("New Listing: %s", listing.Title),
			Message:       fmt.Sprintf("Vendor submitted listing \"%s\" for Admin approval.", listing.Title),
			TargetRole:    "admins",
			ReferenceType: "listing",
			ReferenceID:   &listing.ID,
		})
	}

	s.populateListingVendorCategoryPaths(ctx, listing.VendorID, listing)
	return listing, nil
}

func (s *providerService) ListListings(ctx context.Context, vendorID uuid.UUID) ([]*models.ProductListing, error) {
	list, err := s.store.Vendor().ListVendorListings(ctx, vendorID)
	if err != nil {
		return nil, err
	}
	s.populateListingVendorCategoryPaths(ctx, vendorID, list...)
	return list, nil
}

func (s *providerService) UpdateListing(ctx context.Context, vendorID, listingID uuid.UUID, req *UpdateVendorListingRequest) (*models.ProductListing, error) {
	current, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, fmt.Errorf("listing not found: %w", err)
	}
	if current.VendorID != vendorID {
		return nil, errors.New("unauthorized: cannot modify another vendor's listing")
	}

	if strings.TrimSpace(req.Title) != "" {
		current.Title = strings.TrimSpace(req.Title)
	}
	if req.Description != "" {
		current.Description = req.Description
	}
	if req.ListingType != "" && req.ListingType != current.ListingType {
		targetCat, err := s.store.Vendor().GetServiceCategoryByID(ctx, current.CategoryID)
		if err != nil || targetCat == nil {
			return nil, errors.New("selected service category does not exist in Admin catalogue")
		}
		allowedTypes := targetCat.PermittedListingTypes
		if len(allowedTypes) == 0 {
			allowedTypes = models.ExplicitBackwardCompatibleListingTypes(targetCat.CategoryType)
		}
		permitted := false
		for _, t := range allowedTypes {
			if t == req.ListingType {
				permitted = true
				break
			}
		}
		if !permitted {
			return nil, fmt.Errorf("listing type %q is not permitted by Admin for this category", req.ListingType)
		}
		current.ListingType = req.ListingType
	}
	if req.RegularPrice > 0 {
		current.RegularPrice = req.RegularPrice
	}
	if req.DiscountType != "" {
		current.DiscountType = req.DiscountType
	}
	if req.DiscountValue >= 0 {
		current.DiscountValue = req.DiscountValue
	}
	if req.FinalPrice > 0 {
		current.FinalPrice = req.FinalPrice
		current.UnitPrice = req.FinalPrice
	} else if req.UnitPrice > 0 {
		current.UnitPrice = req.UnitPrice
		current.FinalPrice = req.UnitPrice
	}
	var prevAvail *float64
	if current.AvailableStock != nil {
		v := *current.AvailableStock
		prevAvail = &v
	}
	stockChanged := false

	if req.PricingUnit != "" {
		current.PricingUnit = req.PricingUnit
	}
	if req.MinOrderQuantity > 0 {
		current.MinOrderQuantity = req.MinOrderQuantity
	}
	if req.MaxOrderQuantity != nil {
		current.MaxOrderQuantity = req.MaxOrderQuantity
	}
	if req.MinOrderValue != nil {
		current.MinOrderValue = req.MinOrderValue
	}
	if req.AvailableStock != nil {
		if prevAvail == nil || *prevAvail != *req.AvailableStock {
			stockChanged = true
		}
		current.AvailableStock = req.AvailableStock
	}
	if strings.TrimSpace(req.StockTrackingMode) != "" {
		mode := strings.ToLower(strings.TrimSpace(req.StockTrackingMode))
		if !models.IsValidStockTrackingMode(mode) {
			return nil, fmt.Errorf("invalid stock_tracking_mode %q", req.StockTrackingMode)
		}
		ltLower := strings.ToLower(strings.TrimSpace(current.ListingType))
		if (ltLower == "appointment_booking" || ltLower == "bookable_service" || ltLower == "direct_enquiry" || ltLower == "custom_quote") && mode != models.StockModeUntracked {
			return nil, fmt.Errorf("listing type %q must use stock_tracking_mode=%q", current.ListingType, models.StockModeUntracked)
		}
		current.StockTrackingMode = mode
	}
	if req.ClearLowStockThreshold {
		current.LowStockThreshold = nil
	} else if req.LowStockThreshold != nil {
		current.LowStockThreshold = req.LowStockThreshold
	}
	if req.QuantityStep > 0 {
		current.QuantityStep = req.QuantityStep
	} else if current.QuantityStep <= 0 {
		current.QuantityStep = 1.0
	}
	if err := validateListingInventoryBounds(current.PricingUnit, current.MinOrderQuantity, current.MaxOrderQuantity, current.AvailableStock, current.LowStockThreshold, current.QuantityStep); err != nil {
		return nil, err
	}
	current.HasTransportation = req.HasTransportation
	current.TransportationFee = req.TransportationFee
	if len(req.ServiceRules) > 0 {
		current.ServiceRules = req.ServiceRules
	}
	if req.Images != nil {
		current.Images = req.Images
	}
	if req.ClearVendorCategory {
		current.VendorCategoryID = nil
		current.VendorCategoryName = ""
		current.VendorCategoryPath = ""
	} else if req.VendorCategoryID != nil {
		rootServiceID, rootErr := s.store.Vendor().GetRootServiceAncestor(ctx, current.CategoryID)
		if rootErr != nil {
			return nil, fmt.Errorf("invalid category hierarchy: %w", rootErr)
		}
		vc, vcErr := s.validateVendorCategoryForService(ctx, vendorID, *req.VendorCategoryID, rootServiceID)
		if vcErr != nil {
			return nil, vcErr
		}
		current.VendorCategoryID = &vc.ID
		current.VendorCategoryName = vc.Name
	}

	// Rule 3: Preserve existing approved listings active/approved; never allow vendor self-approval.
	action := strings.ToLower(strings.TrimSpace(req.Action))
	if current.ApprovalStatus == "draft" || current.ApprovalStatus == "rejected" || current.ApprovalStatus == "changes_requested" {
		if action == "submit" {
			current.ApprovalStatus = "pending"
			current.IsActive = false
		} else if action == "save_draft" {
			current.ApprovalStatus = "draft"
			current.IsActive = false
		}
	}

	if err := s.store.Admin().UpdateListing(ctx, listingID, current); err != nil {
		return nil, err
	}
	if stockChanged && current.AvailableStock != nil && s.store.Inventory() != nil {
		before := 0.0
		if prevAvail != nil {
			before = *prevAvail
		}
		after := *current.AvailableStock
		actor := vendorID
		_ = s.store.Inventory().AppendLedgerEntry(ctx, &models.InventoryLedgerEntry{
			ListingID:         current.ID,
			VendorID:          vendorID,
			ActorType:         "vendor",
			ActorID:           &actor,
			ChangeType:        models.LedgerChangeVendorAdjust,
			StockTrackingMode: models.EffectiveStockTrackingMode(current),
			Unit:              current.PricingUnit,
			DeltaAvailable:    after - before,
			AvailableBefore:   prevAvail,
			AvailableAfter:    &after,
			ReservedBefore:    current.ReservedStock,
			ReservedAfter:     current.ReservedStock,
			Reason:            "Updated via listing editor",
		})
	}
	if current.ApprovalStatus == "pending" && action == "submit" {
		_ = s.store.Admin().UpdateListingApprovalWithNotes(ctx, listingID, "pending", "")
		_ = s.store.Admin().CreateNotification(ctx, &models.AdminNotification{
			Title:         fmt.Sprintf("Listing Submitted: %s", current.Title),
			Message:       fmt.Sprintf("Vendor submitted listing \"%s\" for Admin approval.", current.Title),
			TargetRole:    "admins",
			ReferenceType: "listing",
			ReferenceID:   &current.ID,
		})
	} else if current.ApprovalStatus == "draft" && action == "save_draft" {
		_ = s.store.Admin().UpdateListingApprovalWithNotes(ctx, listingID, "draft", "")
	}
	s.populateListingVendorCategoryPaths(ctx, vendorID, current)
	return current, nil
}

func (s *providerService) DeleteListing(ctx context.Context, vendorID, listingID uuid.UUID) error {
	current, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return fmt.Errorf("listing not found: %w", err)
	}
	if current.VendorID != vendorID {
		return errors.New("unauthorized: cannot delete another vendor's listing")
	}
	return s.store.Admin().DeleteListing(ctx, listingID)
}

func (s *providerService) AddListingImage(ctx context.Context, vendorID, listingID uuid.UUID, imageURL string) ([]string, error) {
	current, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, fmt.Errorf("listing not found: %w", err)
	}
	if current.VendorID != vendorID {
		return nil, errors.New("unauthorized: cannot modify another vendor's listing")
	}
	if err := s.store.Admin().AddListingImage(ctx, listingID, imageURL); err != nil {
		return nil, err
	}
	updated, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, err
	}
	return updated.Images, nil
}

func (s *providerService) RemoveListingImage(ctx context.Context, vendorID, listingID uuid.UUID, imageURL string) ([]string, error) {
	current, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, fmt.Errorf("listing not found: %w", err)
	}
	if current.VendorID != vendorID {
		return nil, errors.New("unauthorized: cannot modify another vendor's listing")
	}
	if err := s.store.Admin().RemoveListingImage(ctx, listingID, imageURL); err != nil {
		return nil, err
	}
	if s.imageStorage != nil {
		if objPath, ok := s.imageStorage.ExtractObjectPath(imageURL); ok {
			_ = s.imageStorage.DeleteImage(ctx, objPath)
		}
	}
	updated, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, err
	}
	return updated.Images, nil
}

func (s *providerService) ReorderListingImages(ctx context.Context, vendorID, listingID uuid.UUID, images []string) ([]string, error) {
	current, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, fmt.Errorf("listing not found: %w", err)
	}
	if current.VendorID != vendorID {
		return nil, errors.New("unauthorized: cannot modify another vendor's listing")
	}
	if err := s.store.Admin().ReorderListingImages(ctx, listingID, images); err != nil {
		return nil, err
	}
	updated, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, err
	}
	return updated.Images, nil
}

func (s *providerService) UploadVendorImage(ctx context.Context, vendorID uuid.UUID, folder, filename string, r io.Reader) (string, error) {
	if s.imageStorage == nil {
		return "", storage.ErrStorageNotConfigured
	}
	data, contentType, ext, err := storage.ValidateAndReadImage(filename, r)
	if err != nil {
		return "", err
	}
	safeFolder := strings.Trim(strings.ToLower(strings.TrimSpace(folder)), "/")
	switch safeFolder {
	case "listings", "profile", "services":
	default:
		safeFolder = "listings"
	}
	objectPath := fmt.Sprintf("vendors/%s/%s/%s%s", vendorID.String(), safeFolder, uuid.NewString(), ext)
	return s.imageStorage.UploadImage(ctx, objectPath, contentType, data)
}

func (s *providerService) CreateListingUpdateRequest(ctx context.Context, vendorID uuid.UUID, listingID uuid.UUID, req *UpdateListingRequest) (*models.ListingUpdateRequest, error) {
	current, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, fmt.Errorf("listing not found: %w", err)
	}
	if current.VendorID != vendorID {
		return nil, errors.New("unauthorized: you do not own this listing")
	}

	oldValuesMap := map[string]interface{}{
		"title":              current.Title,
		"description":        current.Description,
		"regular_price":      current.RegularPrice,
		"discount_type":      current.DiscountType,
		"discount_value":     current.DiscountValue,
		"final_price":        current.FinalPrice,
		"unit_price":         current.UnitPrice,
		"pricing_unit":       current.PricingUnit,
		"min_order_quantity": current.MinOrderQuantity,
		"max_order_quantity": current.MaxOrderQuantity,
		"available_stock":    current.AvailableStock,
		"has_transportation": current.HasTransportation,
		"transportation_fee": current.TransportationFee,
	}
	oldBytes, _ := json.Marshal(oldValuesMap)

	regPrice := req.RegularPrice
	if regPrice <= 0 {
		regPrice = current.RegularPrice
	}
	discType := req.DiscountType
	if discType == "" {
		discType = current.DiscountType
	}
	discVal := req.DiscountValue
	finPrice := req.FinalPrice
	if finPrice <= 0 {
		if discType == "percentage" && discVal > 0 {
			finPrice = regPrice * (1.0 - (discVal / 100.0))
		} else if discType == "fixed" && discVal > 0 {
			finPrice = regPrice - discVal
		} else {
			finPrice = regPrice
		}
	}
	unitPrice := req.UnitPrice
	if unitPrice <= 0 {
		unitPrice = finPrice
	}
	pUnit := req.PricingUnit
	if pUnit == "" {
		pUnit = current.PricingUnit
	}
	minOrd := req.MinOrderQuantity
	if minOrd <= 0 {
		minOrd = current.MinOrderQuantity
	}
	title := req.Title
	if strings.TrimSpace(title) == "" {
		title = current.Title
	}
	desc := req.Description
	if desc == "" {
		desc = current.Description
	}

	hasTrans := current.HasTransportation
	if req.HasTransportation != nil {
		hasTrans = *req.HasTransportation
	}
	transFee := current.TransportationFee
	if req.TransportationFee != nil {
		transFee = *req.TransportationFee
	}

	proposedMap := map[string]interface{}{
		"title":              title,
		"description":        desc,
		"regular_price":      regPrice,
		"discount_type":      discType,
		"discount_value":     discVal,
		"final_price":        finPrice,
		"unit_price":         unitPrice,
		"pricing_unit":       pUnit,
		"min_order_quantity": minOrd,
		"max_order_quantity": req.MaxOrderQuantity,
		"available_stock":    req.AvailableStock,
		"has_transportation": hasTrans,
		"transportation_fee": transFee,
	}
	propBytes, _ := json.Marshal(proposedMap)

	reqType := req.RequestType
	if reqType == "" {
		reqType = "price_change"
	}

	updateReq := &models.ListingUpdateRequest{
		ListingID:      listingID,
		VendorID:       vendorID,
		RequestType:    reqType,
		OldValues:      oldBytes,
		ProposedValues: propBytes,
		Status:         "pending",
	}

	if err := s.store.Vendor().CreateListingUpdateRequest(ctx, updateReq); err != nil {
		return nil, err
	}

	_ = s.store.Admin().CreateNotification(ctx, &models.AdminNotification{
		Title:         fmt.Sprintf("Price Change Request: %s", current.Title),
		Message:       fmt.Sprintf("Vendor requested update for \"%s\". Old Price: ₹%.2f, Proposed: ₹%.2f.", current.Title, current.FinalPrice, finPrice),
		TargetRole:    "admins",
		ReferenceType: "price_change",
		ReferenceID:   &updateReq.ID,
	})

	return updateReq, nil
}

func (s *providerService) ListListingUpdateRequests(ctx context.Context, vendorID uuid.UUID) ([]*models.ListingUpdateRequest, error) {
	return s.store.Vendor().ListVendorListingUpdateRequests(ctx, vendorID)
}

func (s *providerService) SaveDocumentFile(ctx context.Context, userID uuid.UUID, docType, filename string, r io.Reader) (map[string]interface{}, error) {
	data, contentType, ext, err := storage.ValidateAndReadDocument(filename, r)
	if err != nil {
		return nil, err
	}

	safeDocType := storage.SanitizeDocType(docType)
	docID := uuid.New()
	vaultPath := fmt.Sprintf("vault/%s/%s_%s%s", userID.String(), safeDocType, docID.String()[:8], ext)

	if err := s.docStorage.Upload(ctx, vaultPath, contentType, data); err != nil {
		return nil, err
	}

	return map[string]interface{}{
		"document_id":  docID.String(),
		"doc_type":     safeDocType,
		"filename":     filename,
		"vault_path":   vaultPath,
		"content_type": contentType,
		"size_bytes":   len(data),
		"uploaded_at":  time.Now().UTC().Format(time.RFC3339),
	}, nil
}

func (s *providerService) GetDocumentSignedURL(ctx context.Context, userID uuid.UUID, vaultPath string) (string, error) {
	cleanPath := strings.TrimLeft(strings.TrimSpace(vaultPath), "/")
	if cleanPath == "" || strings.Contains(cleanPath, "..") {
		return "", errors.New("invalid document path")
	}
	expectedPrefix := "vault/" + userID.String() + "/"
	if !strings.HasPrefix(cleanPath, expectedPrefix) {
		return "", ErrForbiddenDocumentAccess
	}
	return s.docStorage.CreateSignedURL(ctx, cleanPath, 120)
}

func (s *providerService) ListNotifications(ctx context.Context, userID uuid.UUID) ([]*models.VendorNotification, error) {
	return s.store.Vendor().ListVendorNotifications(ctx, userID)
}

func (s *providerService) MarkNotificationRead(ctx context.Context, userID, notificationID uuid.UUID) error {
	return s.store.Vendor().MarkVendorNotificationRead(ctx, userID, notificationID)
}

func (s *providerService) ListPendingCorrections(ctx context.Context, userID uuid.UUID) ([]*models.GlobalVendorCorrectionRequest, error) {
	return s.store.Vendor().ListPendingCorrectionsForVendor(ctx, userID)
}

func (s *providerService) SubmitCorrections(ctx context.Context, userID uuid.UUID, corrections map[string]interface{}) error {
	return s.store.Vendor().SubmitVendorCorrections(ctx, userID, corrections)
}

func (s *providerService) ResubmitGlobalRegistration(ctx context.Context, userID uuid.UUID, req *SubmitRegistrationRequest) (*models.GlobalVendorRegistration, error) {
	return s.SubmitGlobalRegistration(ctx, userID, req)
}

func validateAndNormalizeBusinessAddress(businessAddr, operatingAddr json.RawMessage, fData map[string]interface{}) (json.RawMessage, map[string]interface{}, error) {
	resolved := businessAddr
	if len(resolved) == 0 || string(resolved) == "{}" || string(resolved) == "null" {
		if len(operatingAddr) > 0 && string(operatingAddr) != "{}" && string(operatingAddr) != "null" {
			resolved = operatingAddr
		} else if fData != nil {
			if opAddr, ok := fData["operating_address"].(map[string]interface{}); ok {
				b, _ := json.Marshal(opAddr)
				resolved = b
			} else if bAddr, ok := fData["business_address"].(map[string]interface{}); ok {
				b, _ := json.Marshal(bAddr)
				resolved = b
			}
		}
	}

	var addrMap map[string]interface{}
	if len(resolved) > 0 && string(resolved) != "{}" && string(resolved) != "null" {
		_ = json.Unmarshal(resolved, &addrMap)
	}

	var lat, lng, radius float64
	var street string
	if addrMap != nil {
		lat = toF64(addrMap["latitude"])
		lng = toF64(addrMap["longitude"])
		radius = toF64(addrMap["coverage_radius_km"])
		if s, ok := addrMap["street"].(string); ok && strings.TrimSpace(s) != "" {
			street = strings.TrimSpace(s)
		} else if s, ok := addrMap["street_area"].(string); ok && strings.TrimSpace(s) != "" {
			street = strings.TrimSpace(s)
		} else if s, ok := addrMap["formatted_address"].(string); ok && strings.TrimSpace(s) != "" {
			street = strings.TrimSpace(s)
		}
	}

	if street == "" {
		return nil, nil, errors.New("business store address / location is mandatory")
	}
	if lat < -90 || lat > 90 || lng < -180 || lng > 180 || (lat == 0 && lng == 0) {
		return nil, nil, errors.New("valid business location coordinates (latitude and longitude) on OpenStreetMap are mandatory")
	}
	if radius <= 0 {
		return nil, nil, errors.New("service and delivery coverage radius must be greater than 0 km")
	}
	return resolved, addrMap, nil
}

func (s *providerService) UpdateBusinessLocation(ctx context.Context, userID uuid.UUID, req *UpdateBusinessLocationRequest) (*models.GlobalVendorRegistration, error) {
	if req == nil {
		return nil, errors.New("location payload is required")
	}
	existing, err := s.store.Vendor().GetGlobalVendorRegistration(ctx, userID)
	if err != nil {
		return nil, errors.New("vendor registration not found")
	}
	if existing.Status != "approved" {
		return nil, errors.New("only approved vendors can update business service location directly")
	}

	resolvedAddr, addrMap, err := validateAndNormalizeBusinessAddress(req.BusinessAddress, req.OperatingAddress, nil)
	if err != nil {
		return nil, err
	}

	opLocs := req.OperatingLocations
	if len(opLocs) == 0 && addrMap != nil {
		if city, ok := addrMap["city"].(string); ok && strings.TrimSpace(city) != "" {
			opLocs = []string{strings.TrimSpace(city)}
		}
	}
	return s.store.Vendor().UpdateVendorBusinessLocation(ctx, userID, resolvedAddr, opLocs)
}

// Handler handles Provider HTTP requests.
type Handler struct {
	service Service
	store   database.Store
}

func NewHandler(service Service, store database.Store) *Handler {
	return &Handler{service: service, store: store}
}

func (h *Handler) RegisterRoutes(mux *http.ServeMux, authMiddleware func(http.Handler) http.Handler) {
	// Un-gated vendor onboarding endpoints (Stage 1)
	mux.Handle("GET /api/v1/vendor/global-status", authMiddleware(http.HandlerFunc(h.HandleGetGlobalStatus)))
	mux.HandleFunc("GET /api/v1/vendor/global-form", h.HandleGetGlobalForm)
	mux.Handle("POST /api/v1/vendor/global-register/draft", authMiddleware(http.HandlerFunc(h.HandleSaveGlobalDraft)))
	mux.Handle("POST /api/v1/vendor/global-register/submit", authMiddleware(http.HandlerFunc(h.HandleSubmitGlobalRegistration)))
	mux.Handle("POST /api/v1/vendor/documents/upload", authMiddleware(http.HandlerFunc(h.HandleUploadDocument)))
	mux.Handle("GET /api/v1/vendor/documents/signed-url", authMiddleware(http.HandlerFunc(h.HandleGetDocumentSignedURL)))
	mux.Handle("GET /api/v1/vendor/services/applications", authMiddleware(http.HandlerFunc(h.HandleListServiceApplications)))
	mux.Handle("GET /api/v1/vendor/listings", authMiddleware(http.HandlerFunc(h.HandleListListings)))
	mux.Handle("GET /api/v1/vendor/notifications", authMiddleware(http.HandlerFunc(h.HandleListVendorNotifications)))
	mux.Handle("POST /api/v1/vendor/notifications/{id}/read", authMiddleware(http.HandlerFunc(h.HandleMarkVendorNotificationRead)))
	mux.Handle("GET /api/v1/vendor/corrections", authMiddleware(http.HandlerFunc(h.HandleListPendingCorrections)))
	mux.Handle("POST /api/v1/vendor/corrections/submit", authMiddleware(http.HandlerFunc(h.HandleSubmitVendorCorrections)))
	mux.Handle("POST /api/v1/vendor/global-register/resubmit", authMiddleware(http.HandlerFunc(h.HandleResubmitGlobalRegistration)))

	// Strict Stage 2 Gated Endpoints: Requires Global Vendor Registration Approved!
	globalGate := middleware.RequireGlobalVendorApproved(h.store)
	mux.Handle("PUT /api/v1/vendor/business-location", authMiddleware(globalGate(http.HandlerFunc(h.HandleUpdateBusinessLocation))))
	mux.Handle("GET /api/v1/vendor/services/available", authMiddleware(globalGate(http.HandlerFunc(h.HandleListAvailableServices))))
	mux.Handle("GET /api/v1/vendor/services/{serviceId}/form", authMiddleware(globalGate(http.HandlerFunc(h.HandleGetServiceForm))))
	mux.Handle("POST /api/v1/vendor/services/apply", authMiddleware(globalGate(http.HandlerFunc(h.HandleApplyService))))
	mux.Handle("POST /api/v1/vendor/categories/suggest", authMiddleware(globalGate(http.HandlerFunc(h.HandleSuggestCategory))))
	mux.Handle("GET /api/v1/vendor/categories/suggestions", authMiddleware(globalGate(http.HandlerFunc(h.HandleListMyCategorySuggestions))))
	mux.Handle("GET /api/v1/vendor/categories", authMiddleware(globalGate(http.HandlerFunc(h.HandleListVendorCategories))))
	mux.Handle("POST /api/v1/vendor/categories", authMiddleware(globalGate(http.HandlerFunc(h.HandleCreateVendorCategory))))
	mux.Handle("PUT /api/v1/vendor/categories/reorder", authMiddleware(globalGate(http.HandlerFunc(h.HandleReorderVendorCategories))))
	mux.Handle("PUT /api/v1/vendor/categories/{id}", authMiddleware(globalGate(http.HandlerFunc(h.HandleUpdateVendorCategory))))
	mux.Handle("DELETE /api/v1/vendor/categories/{id}", authMiddleware(globalGate(http.HandlerFunc(h.HandleDeleteVendorCategory))))
	mux.Handle("PUT /api/v1/vendor/listings/{id}/vendor-category", authMiddleware(globalGate(http.HandlerFunc(h.HandleAssignListingVendorCategory))))
	mux.Handle("POST /api/v1/vendor/listings", authMiddleware(globalGate(http.HandlerFunc(h.HandleCreateListing))))
	mux.Handle("PUT /api/v1/vendor/listings/{id}", authMiddleware(globalGate(http.HandlerFunc(h.HandleUpdateVendorListing))))
	mux.Handle("POST /api/v1/vendor/listings/{id}/stock-adjust", authMiddleware(globalGate(http.HandlerFunc(h.HandleAdjustVendorListingStock))))
	mux.Handle("GET /api/v1/vendor/listings/{id}/stock-ledger", authMiddleware(globalGate(http.HandlerFunc(h.HandleListListingStockLedger))))
	mux.Handle("GET /api/v1/vendor/inventory/ledger", authMiddleware(globalGate(http.HandlerFunc(h.HandleListVendorStockLedger))))
	mux.Handle("DELETE /api/v1/vendor/listings/{id}", authMiddleware(globalGate(http.HandlerFunc(h.HandleDeleteVendorListing))))
	mux.Handle("POST /api/v1/vendor/listings/{id}/images", authMiddleware(globalGate(http.HandlerFunc(h.HandleAddVendorListingImage))))
	mux.Handle("PUT /api/v1/vendor/listings/{id}/images/reorder", authMiddleware(globalGate(http.HandlerFunc(h.HandleReorderVendorListingImages))))
	mux.Handle("DELETE /api/v1/vendor/listings/{id}/images", authMiddleware(globalGate(http.HandlerFunc(h.HandleRemoveVendorListingImage))))
	mux.Handle("POST /api/v1/vendor/images/upload", authMiddleware(globalGate(http.HandlerFunc(h.HandleUploadVendorImage))))
	mux.Handle("POST /api/v1/vendor/listings/{id}/update-request", authMiddleware(globalGate(http.HandlerFunc(h.HandleCreateListingUpdateRequest))))
	mux.Handle("GET /api/v1/vendor/listings/update-requests", authMiddleware(globalGate(http.HandlerFunc(h.HandleListListingUpdateRequests))))

	// Listing Dynamic Components (Phase 3)
	mux.Handle("GET /api/v1/vendor/services/{serviceId}/permitted-components", authMiddleware(globalGate(http.HandlerFunc(h.HandleListPermittedComponents))))
	mux.Handle("GET /api/v1/vendor/listings/{id}/components", authMiddleware(globalGate(http.HandlerFunc(h.HandleListListingComponents))))
	mux.Handle("PUT /api/v1/vendor/listings/{id}/components", authMiddleware(globalGate(http.HandlerFunc(h.HandleSaveListingComponents))))
	mux.Handle("POST /api/v1/vendor/listings/{id}/components", authMiddleware(globalGate(http.HandlerFunc(h.HandleSaveListingComponents))))

	// Listing Variations (Amazon-style)
	mux.Handle("GET /api/v1/vendor/listings/{id}/variations", authMiddleware(globalGate(http.HandlerFunc(h.HandleListListingVariations))))
	mux.Handle("PUT /api/v1/vendor/listings/{id}/variations", authMiddleware(globalGate(http.HandlerFunc(h.HandleSaveListingVariations))))
	mux.Handle("POST /api/v1/vendor/listings/{id}/variations", authMiddleware(globalGate(http.HandlerFunc(h.HandleSaveListingVariations))))
}

func (h *Handler) HandleGetGlobalStatus(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	status, err := h.service.GetGlobalStatus(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, status)
}

func (h *Handler) HandleGetGlobalForm(w http.ResponseWriter, r *http.Request) {
	form, err := h.service.GetGlobalVendorForm(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, form)
}

func (h *Handler) HandleSaveGlobalDraft(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req SaveDraftRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_REQUEST")
		return
	}
	reg, err := h.service.SaveGlobalDraft(r.Context(), uid, &req)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, reg)
}

func (h *Handler) HandleSubmitGlobalRegistration(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req SubmitRegistrationRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_REQUEST")
		return
	}
	reg, err := h.service.SubmitGlobalRegistration(r.Context(), uid, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "VALIDATION_FAILED")
		return
	}
	response.OK(w, reg)
}

func (h *Handler) HandleListAvailableServices(w http.ResponseWriter, r *http.Request) {
	services, err := h.service.ListAvailableMainServices(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, services)
}

func (h *Handler) HandleGetServiceForm(w http.ResponseWriter, r *http.Request) {
	sidStr := r.PathValue("serviceId")
	sid, err := uuid.Parse(sidStr)
	if err != nil {
		response.BadRequest(w, "Invalid service ID", "INVALID_SERVICE_ID")
		return
	}
	form, err := h.service.GetServiceForm(r.Context(), sid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, form)
}

func (h *Handler) HandleApplyService(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req ApplyServiceRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_REQUEST")
		return
	}
	app, err := h.service.ApplyService(r.Context(), uid, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "APPLICATION_FAILED")
		return
	}
	response.OK(w, app)
}

func (h *Handler) HandleListServiceApplications(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	apps, err := h.service.ListServiceApplications(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, apps)
}

func (h *Handler) HandleSuggestCategory(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req SuggestCategoryRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_REQUEST")
		return
	}
	sugg, err := h.service.SuggestCategory(r.Context(), uid, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "SUGGESTION_FAILED")
		return
	}
	response.OK(w, sugg)
}

func (h *Handler) HandleListMyCategorySuggestions(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	list, err := h.service.ListMyCategorySuggestions(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, list)
}

func (h *Handler) HandleCreateListing(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req CreateListingRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_REQUEST")
		return
	}
	listing, err := h.service.CreateListing(r.Context(), uid, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "LISTING_CREATION_FAILED")
		return
	}
	response.OK(w, listing)
}

func (h *Handler) HandleListListings(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	listings, err := h.service.ListListings(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, listings)
}

func (h *Handler) HandleUpdateVendorListing(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}

	var req UpdateVendorListingRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request body", "INVALID_BODY")
		return
	}

	listing, err := h.service.UpdateListing(r.Context(), vendorID, listingID, &req)
	if err != nil {
		if strings.Contains(err.Error(), "unauthorized") {
			response.Forbidden(w, err.Error())
			return
		}
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, listing)
}

func (h *Handler) HandleDeleteVendorListing(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}

	if err := h.service.DeleteListing(r.Context(), vendorID, listingID); err != nil {
		if strings.Contains(err.Error(), "unauthorized") {
			response.Forbidden(w, err.Error())
			return
		}
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Listing deleted successfully"})
}

func (h *Handler) HandleAddVendorListingImage(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}

	var req struct {
		ImageURL string `json:"image_url"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.ImageURL == "" {
		response.BadRequest(w, "Image URL is required", "INVALID_IMAGE_URL")
		return
	}

	images, err := h.service.AddListingImage(r.Context(), vendorID, listingID, req.ImageURL)
	if err != nil {
		if strings.Contains(err.Error(), "unauthorized") {
			response.Forbidden(w, err.Error())
			return
		}
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"images": images})
}

func (h *Handler) HandleRemoveVendorListingImage(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}

	imageURL := r.URL.Query().Get("image_url")
	if imageURL == "" {
		response.BadRequest(w, "image_url query parameter is required", "MISSING_IMAGE_URL")
		return
	}

	images, err := h.service.RemoveListingImage(r.Context(), vendorID, listingID, imageURL)
	if err != nil {
		if strings.Contains(err.Error(), "unauthorized") {
			response.Forbidden(w, err.Error())
			return
		}
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"images": images})
}

func (h *Handler) HandleReorderVendorListingImages(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}

	var req struct {
		Images []string `json:"images"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_PAYLOAD")
		return
	}

	images, err := h.service.ReorderListingImages(r.Context(), vendorID, listingID, req.Images)
	if err != nil {
		if strings.Contains(err.Error(), "unauthorized") {
			response.Forbidden(w, err.Error())
			return
		}
		response.BadRequest(w, err.Error(), "REORDER_IMAGES_FAILED")
		return
	}
	response.OK(w, map[string]interface{}{"images": images})
}

func (h *Handler) HandleUploadVendorImage(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)

	if err := r.ParseMultipartForm(storage.MaxImageSizeBytes + (1 << 20)); err != nil {
		response.BadRequest(w, "Image size exceeds 5MB limit", "FILE_TOO_LARGE")
		return
	}
	folder := r.FormValue("folder")
	file, header, err := r.FormFile("image")
	if err != nil {
		file, header, err = r.FormFile("file")
		if err != nil {
			response.BadRequest(w, "Image file is required", "FILE_REQUIRED")
			return
		}
	}
	defer file.Close()

	imageURL, err := h.service.UploadVendorImage(r.Context(), vendorID, folder, header.Filename, file)
	if err != nil {
		switch {
		case errors.Is(err, storage.ErrImageTooLarge):
			response.BadRequest(w, err.Error(), "FILE_TOO_LARGE")
		case errors.Is(err, storage.ErrInvalidImageType):
			response.BadRequest(w, err.Error(), "INVALID_FILE_TYPE")
		case errors.Is(err, storage.ErrEmptyImage):
			response.BadRequest(w, err.Error(), "EMPTY_FILE")
		case errors.Is(err, storage.ErrStorageNotConfigured):
			response.InternalServerError(w, "Image storage service is not configured")
		default:
			response.InternalServerError(w, err.Error())
		}
		return
	}
	response.OK(w, map[string]string{"image_url": imageURL})
}

func (h *Handler) HandleUploadDocument(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)

	// Max 10MB file upload
	if err := r.ParseMultipartForm(10 << 20); err != nil {
		response.BadRequest(w, "File size exceeds 10MB limit", "FILE_TOO_LARGE")
		return
	}

	docType := r.FormValue("doc_type")
	if docType == "" {
		docType = "identity_doc"
	}

	file, header, err := r.FormFile("document")
	if err != nil {
		response.BadRequest(w, "Document file is required", "FILE_REQUIRED")
		return
	}
	defer file.Close()

	docInfo, err := h.service.SaveDocumentFile(r.Context(), uid, docType, header.Filename, file)
	if err != nil {
		switch {
		case errors.Is(err, storage.ErrDocumentTooLarge):
			response.BadRequest(w, err.Error(), "FILE_TOO_LARGE")
		case errors.Is(err, storage.ErrInvalidDocumentType):
			response.BadRequest(w, err.Error(), "INVALID_FILE_TYPE")
		case errors.Is(err, storage.ErrEmptyDocument):
			response.BadRequest(w, err.Error(), "EMPTY_FILE")
		case errors.Is(err, storage.ErrStorageNotConfigured):
			response.InternalServerError(w, "Document storage service is not configured")
		default:
			response.InternalServerError(w, err.Error())
		}
		return
	}
	response.OK(w, docInfo)
}

func (h *Handler) HandleGetDocumentSignedURL(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, err := uuid.Parse(claims.UserID)
	if err != nil {
		response.Unauthorized(w, "Invalid user ID")
		return
	}
	vaultPath := r.URL.Query().Get("path")
	signedURL, err := h.service.GetDocumentSignedURL(r.Context(), uid, vaultPath)
	if err != nil {
		switch {
		case errors.Is(err, ErrForbiddenDocumentAccess):
			response.Forbidden(w, err.Error())
		case errors.Is(err, storage.ErrDocumentNotFound):
			response.NotFound(w, err.Error())
		case errors.Is(err, storage.ErrStorageNotConfigured):
			response.InternalServerError(w, "Document storage service is not configured")
		default:
			response.BadRequest(w, err.Error(), "INVALID_DOCUMENT_PATH")
		}
		return
	}
	response.OK(w, map[string]interface{}{
		"signed_url": signedURL,
		"expires_in": 120,
	})
}

func (h *Handler) HandleCreateListingUpdateRequest(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	listingIDStr := r.PathValue("id")
	listingID, err := uuid.Parse(listingIDStr)
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_ID")
		return
	}

	var req UpdateListingRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_REQUEST")
		return
	}

	updateReq, err := h.service.CreateListingUpdateRequest(r.Context(), uid, listingID, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "UPDATE_REQUEST_FAILED")
		return
	}
	response.OK(w, updateReq)
}

func (h *Handler) HandleListListingUpdateRequests(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	reqs, err := h.service.ListListingUpdateRequests(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, reqs)
}

func (h *Handler) HandleListVendorNotifications(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	notifs, err := h.service.ListNotifications(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, notifs)
}

func (h *Handler) HandleMarkVendorNotificationRead(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	notifIDStr := r.PathValue("id")
	notifID, err := uuid.Parse(notifIDStr)
	if err != nil {
		response.BadRequest(w, "Invalid notification ID", "INVALID_ID")
		return
	}
	if err := h.service.MarkNotificationRead(r.Context(), uid, notifID); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]bool{"success": true})
}

func (h *Handler) HandleListPendingCorrections(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	corrections, err := h.service.ListPendingCorrections(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, corrections)
}

func (h *Handler) HandleSubmitVendorCorrections(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var body map[string]interface{}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_REQUEST")
		return
	}
	corrections, _ := body["corrections"].(map[string]interface{})
	if corrections == nil {
		corrections = body
	}
	if err := h.service.SubmitCorrections(r.Context(), uid, corrections); err != nil {
		response.BadRequest(w, err.Error(), "CORRECTION_SUBMISSION_FAILED")
		return
	}
	response.OK(w, map[string]string{
		"message": "Corrections submitted for review successfully",
		"status":  "correction_submitted",
	})
}

func (h *Handler) HandleResubmitGlobalRegistration(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req SubmitRegistrationRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_REQUEST")
		return
	}
	reg, err := h.service.ResubmitGlobalRegistration(r.Context(), uid, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "RESUBMISSION_FAILED")
		return
	}
	response.OK(w, reg)
}

func (h *Handler) HandleUpdateBusinessLocation(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req UpdateBusinessLocationRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_REQUEST")
		return
	}
	reg, err := h.service.UpdateBusinessLocation(r.Context(), uid, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "LOCATION_UPDATE_FAILED")
		return
	}
	response.OK(w, reg)
}

// -----------------------------------------------------------------------------
// Listing Dynamic Components (Phase 3 Handlers & Service Methods)
// -----------------------------------------------------------------------------

func (s *providerService) ListPermittedComponentsForService(ctx context.Context, serviceID uuid.UUID) ([]*models.ServiceComponentMapping, error) {
	return database.ResolveActiveComponentsForCategory(ctx, s.store, serviceID)
}

func (s *providerService) ListComponentsForListing(ctx context.Context, vendorID, listingID uuid.UUID) ([]*models.VendorListingComponent, error) {
	listing, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, err
	}
	if listing.VendorID != vendorID {
		return nil, errors.New("unauthorized: listing does not belong to vendor")
	}
	return s.store.Packages().ListComponentsForListing(ctx, listingID)
}

func (s *providerService) SaveListingComponents(ctx context.Context, vendorID, listingID uuid.UUID, components []*models.VendorListingComponent) error {
	listing, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return err
	}
	if listing.VendorID != vendorID {
		return errors.New("unauthorized: listing does not belong to vendor")
	}

	// Fetch permitted mappings for this listing's category/service to validate policies
	var mappings []*models.ServiceComponentMapping
	if listing.CategoryID != uuid.Nil {
		mappings, _ = database.ResolveActiveComponentsForCategory(ctx, s.store, listing.CategoryID)
	}
	mappingMap := make(map[uuid.UUID]*models.ServiceComponentMapping)
	for _, m := range mappings {
		mappingMap[m.ComponentID] = m
	}

	for _, c := range components {
		c.ListingID = listingID
		m := mappingMap[c.ComponentID]
		if m == nil {
			return fmt.Errorf("component %s is not mapped by Admin for this service", c.ComponentID)
		}

		// Default offering mode if missing
		if c.OfferingMode == "" {
			if c.ProvisionMode == "CUSTOMER_ARRANGED" {
				c.OfferingMode = models.OfferingModeCustomerArranged
			} else if c.IsEnabled {
				c.OfferingMode = models.OfferingModeOptionalAddon
			} else {
				c.OfferingMode = models.OfferingModeNotOffered
			}
		}

		// Enforce Admin policy constraints if mapping is defined
		if m != nil {
			if m.IsMandatory && c.OfferingMode == models.OfferingModeNotOffered && !m.AllowPartnerVendor {
				return fmt.Errorf("component %s is mandatory for this service and cannot be excluded", c.ComponentID)
			}
			if !m.AllowVendorInclusion && c.OfferingMode == models.OfferingModeIncludedInBase {
				return fmt.Errorf("component %s cannot be included in base listing price by vendor", c.ComponentID)
			}
			if !m.AllowVendorOptional && c.OfferingMode == models.OfferingModeOptionalAddon {
				return fmt.Errorf("component %s cannot be offered as an optional add-on", c.ComponentID)
			}
			if !m.AllowCustomerArranged && c.OfferingMode == models.OfferingModeCustomerArranged {
				return fmt.Errorf("customer-arranged mode is not allowed for component %s", c.ComponentID)
			}

			// Admin-fixed pricing enforcement
			if m.PriceControl == models.PriceControlAdminFixed && c.OfferingMode == models.OfferingModeOptionalAddon {
				cfg := map[string]interface{}{
					"pricing_type": m.Component.PricingType,
					"base_fee":     m.AdminFixedPrice,
					"unit_rate":    m.AdminFixedPrice,
				}
				c.PricingConfig, _ = json.Marshal(cfg)
			}
		}

		// Included or Customer Arranged components have ₹0 checkout fee
		if c.OfferingMode == models.OfferingModeIncludedInBase || c.OfferingMode == models.OfferingModeCustomerArranged {
			var pCfg map[string]interface{}
			_ = json.Unmarshal(c.PricingConfig, &pCfg)
			if pCfg == nil {
				pCfg = make(map[string]interface{})
			}
			pCfg["base_fee"] = 0.0
			pCfg["unit_rate"] = 0.0
			pCfg["per_km_rate"] = 0.0
			c.PricingConfig, _ = json.Marshal(pCfg)
		}

		// Sync legacy flags
		c.IsEnabled = (c.OfferingMode != models.OfferingModeNotOffered)
		if c.OfferingMode == models.OfferingModeCustomerArranged {
			c.ProvisionMode = "CUSTOMER_ARRANGED"
		} else if c.OfferingMode == models.OfferingModeNotOffered {
			c.ProvisionMode = "NOT_APPLICABLE"
		} else {
			c.ProvisionMode = "VENDOR_PROVIDED"
		}

		if err := s.store.Packages().SaveVendorListingComponent(ctx, c); err != nil {
			return err
		}
	}
	return nil
}

func (h *Handler) HandleListPermittedComponents(w http.ResponseWriter, r *http.Request) {
	serviceID, err := uuid.Parse(r.PathValue("serviceId"))
	if err != nil {
		response.BadRequest(w, "Invalid service ID", "INVALID_SERVICE_ID")
		return
	}
	mappings, err := h.service.ListPermittedComponentsForService(r.Context(), serviceID)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"items": mappings})
}

func (h *Handler) HandleListListingComponents(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}

	comps, err := h.service.ListComponentsForListing(r.Context(), vendorID, listingID)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"items": comps})
}

func (h *Handler) HandleSaveListingComponents(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}

	var req struct {
		Components []*models.VendorListingComponent `json:"components"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_PAYLOAD")
		return
	}

	if err := h.service.SaveListingComponents(r.Context(), vendorID, listingID, req.Components); err != nil {
		response.BadRequest(w, err.Error(), "SAVE_FAILED")
		return
	}
	response.OK(w, map[string]string{"message": "Listing components updated successfully"})
}

func (s *providerService) ListListingVariations(ctx context.Context, vendorID, listingID uuid.UUID) ([]*models.ListingVariation, error) {
	listing, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, err
	}
	if listing.VendorID != vendorID {
		return nil, errors.New("unauthorized: listing does not belong to vendor")
	}
	return s.store.Packages().ListVariationsForListing(ctx, listingID)
}

func (s *providerService) SaveListingVariations(ctx context.Context, vendorID, listingID uuid.UUID, variations []*models.ListingVariation) ([]*models.ListingVariation, error) {
	listing, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, err
	}
	if listing.VendorID != vendorID {
		return nil, errors.New("unauthorized: listing does not belong to vendor")
	}
	for i, v := range variations {
		if v == nil {
			continue
		}
		if strings.TrimSpace(v.VariationName) == "" {
			return nil, fmt.Errorf("variation #%d requires a variation_name", i+1)
		}
		if v.UnitPrice < 0 {
			return nil, fmt.Errorf("variation %q unit_price cannot be negative", v.VariationName)
		}
		if v.MinOrderQuantity <= 0 {
			v.MinOrderQuantity = 1
		}
		if !v.IsActive && v.ID == uuid.Nil {
			v.IsActive = true
		}
	}
	return s.store.Packages().SaveListingVariations(ctx, listingID, variations)
}

func (h *Handler) HandleListListingVariations(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}
	items, err := h.service.ListListingVariations(r.Context(), vendorID, listingID)
	if err != nil {
		response.BadRequest(w, err.Error(), "LIST_VARIATIONS_FAILED")
		return
	}
	if items == nil {
		items = []*models.ListingVariation{}
	}
	response.OK(w, map[string]interface{}{"items": items})
}

func (h *Handler) HandleSaveListingVariations(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}
	var req models.SaveListingVariationsRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_PAYLOAD")
		return
	}
	saved, err := h.service.SaveListingVariations(r.Context(), vendorID, listingID, req.Variations)
	if err != nil {
		response.BadRequest(w, err.Error(), "SAVE_VARIATIONS_FAILED")
		return
	}
	if saved == nil {
		saved = []*models.ListingVariation{}
	}
	response.OK(w, map[string]interface{}{
		"message": "Listing variations saved successfully",
		"items":   saved,
	})
}

func (s *providerService) ensureApprovedVendorForMainService(ctx context.Context, vendorID, mainServiceID uuid.UUID) error {
	globalReg, err := s.store.Vendor().GetGlobalVendorRegistration(ctx, vendorID)
	if err != nil || globalReg == nil || globalReg.Status != "approved" {
		return errors.New("operation rejected: global vendor registration is not approved")
	}
	rootCat, err := s.store.Vendor().GetServiceCategoryByID(ctx, mainServiceID)
	if err != nil || rootCat == nil {
		return errors.New("selected Admin Main Service does not exist")
	}
	if rootCat.ParentID != nil {
		return errors.New("vendor groups must be anchored under an Admin root Main Service")
	}
	if !rootCat.IsActive || rootCat.ArchivedAt != nil || rootCat.DeletedAt != nil {
		return errors.New("selected Admin Main Service is currently inactive")
	}
	app, err := s.store.Vendor().GetVendorServiceApplication(ctx, vendorID, mainServiceID)
	if err != nil || app == nil || app.Status != "approved" {
		return errors.New("operation rejected: vendor is not approved for the selected Main Service")
	}
	return nil
}

func (s *providerService) validateVendorCategoryForService(ctx context.Context, vendorID, vendorCategoryID, expectedMainServiceID uuid.UUID) (*models.VendorCategory, error) {
	vc, err := s.store.Vendor().GetVendorCategoryByID(ctx, vendorCategoryID)
	if err != nil || vc == nil {
		return nil, database.ErrNotFound
	}
	if vc.VendorID != vendorID {
		return nil, ErrForbiddenVendorCategory
	}
	if vc.MainServiceID != expectedMainServiceID {
		return nil, errors.New("vendor category does not belong to the selected approved Main Service")
	}
	return vc, nil
}

func sameOptionalUUID(a, b *uuid.UUID) bool {
	if a == nil && b == nil {
		return true
	}
	if a == nil || b == nil {
		return false
	}
	return *a == *b
}

func hasSiblingVendorCategoryName(siblings []*models.VendorCategory, mainServiceID uuid.UUID, parentID *uuid.UUID, name string, excludeID uuid.UUID) bool {
	target := strings.ToLower(strings.TrimSpace(name))
	for _, s := range siblings {
		if s.ID == excludeID || s.MainServiceID != mainServiceID || !sameOptionalUUID(s.ParentID, parentID) {
			continue
		}
		if strings.ToLower(strings.TrimSpace(s.Name)) == target {
			return true
		}
	}
	return false
}

func (s *providerService) ListVendorCategories(ctx context.Context, vendorID uuid.UUID, mainServiceID *uuid.UUID) ([]*models.VendorCategory, error) {
	globalReg, err := s.store.Vendor().GetGlobalVendorRegistration(ctx, vendorID)
	if err != nil || globalReg == nil || globalReg.Status != "approved" {
		return nil, errors.New("operation rejected: global vendor registration is not approved")
	}
	return s.store.Vendor().ListVendorCategories(ctx, vendorID, mainServiceID)
}

func (s *providerService) CreateVendorCategory(ctx context.Context, vendorID uuid.UUID, req *VendorCategoryRequest) (*models.VendorCategory, error) {
	if req == nil || req.MainServiceID == uuid.Nil {
		return nil, errors.New("main_service_id is required")
	}
	name := strings.TrimSpace(req.Name)
	if name == "" {
		return nil, errors.New("category name is required")
	}
	if err := s.ensureApprovedVendorForMainService(ctx, vendorID, req.MainServiceID); err != nil {
		return nil, err
	}
	if req.ParentID != nil {
		if _, err := s.validateVendorCategoryForService(ctx, vendorID, *req.ParentID, req.MainServiceID); err != nil {
			return nil, err
		}
	}
	existing, err := s.store.Vendor().ListVendorCategories(ctx, vendorID, &req.MainServiceID)
	if err != nil {
		return nil, err
	}
	if hasSiblingVendorCategoryName(existing, req.MainServiceID, req.ParentID, name, uuid.Nil) {
		return nil, errors.New("a sibling category with this name already exists")
	}

	sortOrder := 0
	if req.SortOrder != nil {
		sortOrder = *req.SortOrder
	} else {
		for _, item := range existing {
			if sameOptionalUUID(item.ParentID, req.ParentID) && item.SortOrder >= sortOrder {
				sortOrder = item.SortOrder + 1
			}
		}
	}
	isActive := true
	if req.IsActive != nil {
		isActive = *req.IsActive
	}

	cat := &models.VendorCategory{
		ID:            uuid.New(),
		VendorID:      vendorID,
		MainServiceID: req.MainServiceID,
		ParentID:      req.ParentID,
		Name:          name,
		Description:   strings.TrimSpace(req.Description),
		SortOrder:     sortOrder,
		IsActive:      isActive,
	}
	if err := s.store.Vendor().CreateVendorCategory(ctx, cat); err != nil {
		return nil, err
	}
	return cat, nil
}

func (s *providerService) UpdateVendorCategory(ctx context.Context, vendorID, categoryID uuid.UUID, req *VendorCategoryRequest) (*models.VendorCategory, error) {
	if req == nil {
		return nil, errors.New("invalid request payload")
	}
	current, err := s.store.Vendor().GetVendorCategoryByID(ctx, categoryID)
	if err != nil || current == nil {
		return nil, database.ErrNotFound
	}
	if current.VendorID != vendorID {
		return nil, ErrForbiddenVendorCategory
	}
	if err := s.ensureApprovedVendorForMainService(ctx, vendorID, current.MainServiceID); err != nil {
		return nil, err
	}

	updated := *current
	if trimmed := strings.TrimSpace(req.Name); trimmed != "" {
		updated.Name = trimmed
	}
	if req.Description != "" || req.MoveToRoot || req.Name != "" {
		if req.Description != "" {
			updated.Description = strings.TrimSpace(req.Description)
		}
	}
	if req.SortOrder != nil {
		updated.SortOrder = *req.SortOrder
	}
	if req.IsActive != nil {
		updated.IsActive = *req.IsActive
	}

	allCats, err := s.store.Vendor().ListVendorCategories(ctx, vendorID, &current.MainServiceID)
	if err != nil {
		return nil, err
	}
	catByID := make(map[uuid.UUID]*models.VendorCategory, len(allCats))
	for _, c := range allCats {
		catByID[c.ID] = c
	}

	if req.MoveToRoot {
		updated.ParentID = nil
	} else if req.ParentID != nil {
		if *req.ParentID == categoryID {
			return nil, errors.New("a category cannot be its own parent")
		}
		if _, err := s.validateVendorCategoryForService(ctx, vendorID, *req.ParentID, current.MainServiceID); err != nil {
			return nil, err
		}
		// Walk ancestors of new parent to prevent circular hierarchy cycles
		currID := *req.ParentID
		visited := map[uuid.UUID]bool{}
		for {
			if currID == categoryID {
				return nil, errors.New("invalid move: cannot move a category inside its own descendant")
			}
			if visited[currID] {
				break
			}
			visited[currID] = true
			node, ok := catByID[currID]
			if !ok || node.ParentID == nil {
				break
			}
			currID = *node.ParentID
		}
		p := *req.ParentID
		updated.ParentID = &p
	}

	if hasSiblingVendorCategoryName(allCats, updated.MainServiceID, updated.ParentID, updated.Name, updated.ID) {
		return nil, errors.New("a sibling category with this name already exists")
	}

	if err := s.store.Vendor().UpdateVendorCategory(ctx, &updated); err != nil {
		return nil, err
	}
	return &updated, nil
}

func (s *providerService) ReorderVendorCategories(ctx context.Context, vendorID uuid.UUID, req *ReorderVendorCategoriesRequest) error {
	if req == nil || len(req.Items) == 0 {
		return errors.New("reorder items are required")
	}
	globalReg, err := s.store.Vendor().GetGlobalVendorRegistration(ctx, vendorID)
	if err != nil || globalReg == nil || globalReg.Status != "approved" {
		return errors.New("operation rejected: global vendor registration is not approved")
	}
	owned, err := s.store.Vendor().ListVendorCategories(ctx, vendorID, nil)
	if err != nil {
		return err
	}
	ownedSet := make(map[uuid.UUID]bool, len(owned))
	for _, vc := range owned {
		ownedSet[vc.ID] = true
	}
	dbItems := make([]database.VendorCategoryReorderItem, 0, len(req.Items))
	for _, it := range req.Items {
		if !ownedSet[it.ID] {
			existing, getErr := s.store.Vendor().GetVendorCategoryByID(ctx, it.ID)
			if getErr == nil && existing != nil && existing.VendorID != vendorID {
				return ErrForbiddenVendorCategory
			}
			return database.ErrNotFound
		}
		dbItems = append(dbItems, database.VendorCategoryReorderItem{
			ID:        it.ID,
			SortOrder: it.SortOrder,
		})
	}
	return s.store.Vendor().ReorderVendorCategories(ctx, vendorID, dbItems)
}

func (s *providerService) DeleteVendorCategory(ctx context.Context, vendorID, categoryID uuid.UUID) error {
	vc, err := s.store.Vendor().GetVendorCategoryByID(ctx, categoryID)
	if err != nil || vc == nil {
		return database.ErrNotFound
	}
	if vc.VendorID != vendorID {
		return ErrForbiddenVendorCategory
	}
	children, err := s.store.Vendor().CountVendorCategoryChildren(ctx, categoryID)
	if err != nil {
		return err
	}
	if children > 0 {
		return ErrVendorCategoryHasChildren
	}
	return s.store.Vendor().DeleteVendorCategory(ctx, vendorID, categoryID)
}

func (s *providerService) AssignListingVendorCategory(ctx context.Context, vendorID, listingID uuid.UUID, vendorCategoryID *uuid.UUID) (*models.ProductListing, error) {
	listing, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil || listing == nil {
		return nil, fmt.Errorf("listing not found: %w", err)
	}
	if listing.VendorID != vendorID {
		return nil, errors.New("unauthorized: cannot modify another vendor's listing")
	}
	if vendorCategoryID != nil {
		rootServiceID, rootErr := s.store.Vendor().GetRootServiceAncestor(ctx, listing.CategoryID)
		if rootErr != nil {
			return nil, fmt.Errorf("invalid category hierarchy: %w", rootErr)
		}
		if err := s.ensureApprovedVendorForMainService(ctx, vendorID, rootServiceID); err != nil {
			return nil, err
		}
		if _, err := s.validateVendorCategoryForService(ctx, vendorID, *vendorCategoryID, rootServiceID); err != nil {
			return nil, err
		}
	}
	if err := s.store.Vendor().AssignListingVendorCategory(ctx, vendorID, listingID, vendorCategoryID); err != nil {
		return nil, err
	}
	updated, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil {
		return nil, err
	}
	s.populateListingVendorCategoryPaths(ctx, vendorID, updated)
	return updated, nil
}

func (s *providerService) populateListingVendorCategoryPaths(ctx context.Context, vendorID uuid.UUID, listings ...*models.ProductListing) {
	hasAny := false
	for _, l := range listings {
		if l != nil && l.VendorCategoryID != nil && *l.VendorCategoryID != uuid.Nil {
			hasAny = true
			break
		}
	}
	if !hasAny {
		return
	}
	cats, err := s.store.Vendor().ListVendorCategories(ctx, vendorID, nil)
	if err != nil {
		return
	}
	byID := make(map[uuid.UUID]*models.VendorCategory, len(cats))
	for _, c := range cats {
		if c != nil {
			byID[c.ID] = c
		}
	}
	for _, l := range listings {
		if l == nil || l.VendorCategoryID == nil || *l.VendorCategoryID == uuid.Nil {
			continue
		}
		vc, ok := byID[*l.VendorCategoryID]
		if !ok {
			continue
		}
		l.VendorCategoryName = vc.Name
		var names []string
		visited := make(map[uuid.UUID]bool)
		curr := vc
		for curr != nil && !visited[curr.ID] {
			visited[curr.ID] = true
			if curr.Name != "" {
				names = append(names, curr.Name)
			}
			if curr.ParentID == nil || *curr.ParentID == uuid.Nil {
				break
			}
			curr = byID[*curr.ParentID]
		}
		for i, j := 0, len(names)-1; i < j; i, j = i+1, j-1 {
			names[i], names[j] = names[j], names[i]
		}
		l.VendorCategoryPath = strings.Join(names, " › ")
	}
}

func (h *Handler) HandleListVendorCategories(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	var mainServiceID *uuid.UUID
	if raw := strings.TrimSpace(r.URL.Query().Get("main_service_id")); raw != "" {
		parsed, err := uuid.Parse(raw)
		if err != nil {
			response.BadRequest(w, "Invalid main_service_id", "INVALID_MAIN_SERVICE_ID")
			return
		}
		mainServiceID = &parsed
	}
	cats, err := h.service.ListVendorCategories(r.Context(), vendorID, mainServiceID)
	if err != nil {
		response.BadRequest(w, err.Error(), "VENDOR_CATEGORY_LIST_FAILED")
		return
	}
	response.OK(w, cats)
}

func (h *Handler) HandleCreateVendorCategory(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	var req VendorCategoryRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_PAYLOAD")
		return
	}
	cat, err := h.service.CreateVendorCategory(r.Context(), vendorID, &req)
	if err != nil {
		if errors.Is(err, ErrForbiddenVendorCategory) {
			response.Forbidden(w, err.Error())
			return
		}
		response.BadRequest(w, err.Error(), "VENDOR_CATEGORY_CREATE_FAILED")
		return
	}
	response.OK(w, cat)
}

func (h *Handler) HandleUpdateVendorCategory(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	catID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid category ID", "INVALID_CATEGORY_ID")
		return
	}
	var req VendorCategoryRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_PAYLOAD")
		return
	}
	cat, err := h.service.UpdateVendorCategory(r.Context(), vendorID, catID, &req)
	if err != nil {
		switch {
		case errors.Is(err, ErrForbiddenVendorCategory):
			response.Forbidden(w, err.Error())
		case errors.Is(err, database.ErrNotFound):
			response.NotFound(w, "Vendor category not found")
		default:
			response.BadRequest(w, err.Error(), "VENDOR_CATEGORY_UPDATE_FAILED")
		}
		return
	}
	response.OK(w, cat)
}

func (h *Handler) HandleReorderVendorCategories(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	var req ReorderVendorCategoriesRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_PAYLOAD")
		return
	}
	if err := h.service.ReorderVendorCategories(r.Context(), vendorID, &req); err != nil {
		switch {
		case errors.Is(err, ErrForbiddenVendorCategory):
			response.Forbidden(w, err.Error())
		case errors.Is(err, database.ErrNotFound):
			response.NotFound(w, "Vendor category not found")
		default:
			response.BadRequest(w, err.Error(), "VENDOR_CATEGORY_REORDER_FAILED")
		}
		return
	}
	response.OK(w, map[string]string{"message": "Vendor categories reordered successfully"})
}

func (h *Handler) HandleDeleteVendorCategory(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	catID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid category ID", "INVALID_CATEGORY_ID")
		return
	}
	if err := h.service.DeleteVendorCategory(r.Context(), vendorID, catID); err != nil {
		switch {
		case errors.Is(err, ErrForbiddenVendorCategory):
			response.Forbidden(w, err.Error())
		case errors.Is(err, database.ErrNotFound):
			response.NotFound(w, "Vendor category not found")
		case errors.Is(err, ErrVendorCategoryHasChildren):
			response.BadRequest(w, err.Error(), "CATEGORY_HAS_CHILDREN")
		default:
			response.BadRequest(w, err.Error(), "VENDOR_CATEGORY_DELETE_FAILED")
		}
		return
	}
	response.OK(w, map[string]string{"message": "Vendor category deleted successfully"})
}

func (h *Handler) HandleAssignListingVendorCategory(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}
	var req AssignListingVendorCategoryRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload", "INVALID_PAYLOAD")
		return
	}
	listing, err := h.service.AssignListingVendorCategory(r.Context(), vendorID, listingID, req.VendorCategoryID)
	if err != nil {
		switch {
		case errors.Is(err, ErrForbiddenVendorCategory) || strings.Contains(err.Error(), "unauthorized"):
			response.Forbidden(w, err.Error())
		case errors.Is(err, database.ErrNotFound):
			response.NotFound(w, "Resource not found")
		default:
			response.BadRequest(w, err.Error(), "ASSIGN_CATEGORY_FAILED")
		}
		return
	}
	response.OK(w, listing)
}

func validateListingInventoryBounds(pricingUnit string, moq float64, maxOrd, avail, lowThresh *float64, qStep float64) error {
	if avail != nil && *avail < 0 {
		return errors.New("available stock cannot be negative")
	}
	if lowThresh != nil && *lowThresh < 0 {
		return errors.New("low-stock threshold cannot be negative")
	}
	if qStep <= 0 {
		return errors.New("quantity_step must be greater than zero")
	}
	if moq <= 0 {
		return errors.New("minimum order quantity must be greater than zero")
	}
	if maxOrd != nil && *maxOrd > 0 && *maxOrd < moq {
		return errors.New("maximum order quantity cannot be less than minimum order quantity")
	}
	u := strings.ToLower(strings.TrimSpace(pricingUnit))
	if u == "lot" || u == "lots" {
		if moq != float64(int64(moq)) {
			return errors.New("lot-based listings require a whole-number minimum lot quantity")
		}
		if qStep != float64(int64(qStep)) {
			return errors.New("lot-based listings require a whole-number lot step increment")
		}
		if avail != nil && *avail != float64(int64(*avail)) {
			return errors.New("lot-based listings require whole-number available lots")
		}
	}
	return nil
}

func (s *providerService) AdjustListingStock(ctx context.Context, vendorID, listingID uuid.UUID, req *models.AdjustStockRequest) (*models.ProductListing, error) {
	if req == nil {
		return nil, errors.New("stock adjustment request is required")
	}
	if s.store == nil || s.store.Inventory() == nil {
		return nil, errors.New("inventory repository not configured")
	}
	updated, err := s.store.Inventory().AdjustListingStock(ctx, database.AdjustListingStockParams{
		ListingID:              listingID,
		ActorID:                vendorID,
		ActorType:              "vendor",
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
	s.populateListingVendorCategoryPaths(ctx, vendorID, updated)
	return updated, nil
}

func (s *providerService) ListListingStockLedger(ctx context.Context, vendorID, listingID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error) {
	listing, err := s.store.Vendor().GetListing(ctx, listingID)
	if err != nil || listing == nil {
		return nil, database.ErrNotFound
	}
	if listing.VendorID != vendorID {
		return nil, database.ErrUnauthorizedStockAccess
	}
	return s.store.Inventory().ListLedgerEntries(ctx, listingID, limit, offset)
}

func (s *providerService) ListVendorStockLedger(ctx context.Context, vendorID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error) {
	return s.store.Inventory().ListVendorLedgerEntries(ctx, vendorID, limit, offset)
}

func (h *Handler) HandleAdjustVendorListingStock(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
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
	updated, err := h.service.AdjustListingStock(r.Context(), vendorID, listingID, &req)
	if err != nil {
		switch {
		case errors.Is(err, database.ErrUnauthorizedStockAccess):
			response.Forbidden(w, err.Error())
		case errors.Is(err, database.ErrNotFound):
			response.NotFound(w, "Listing not found")
		case errors.Is(err, database.ErrStockVersionConflict):
			response.Error(w, http.StatusConflict, "STOCK_VERSION_CONFLICT", err.Error())
		case errors.Is(err, database.ErrNegativeStock):
			response.BadRequest(w, err.Error(), "NEGATIVE_STOCK_NOT_ALLOWED")
		case errors.Is(err, database.ErrInvalidTrackingMode):
			response.BadRequest(w, err.Error(), "INVALID_TRACKING_MODE")
		default:
			response.BadRequest(w, err.Error(), "STOCK_ADJUSTMENT_FAILED")
		}
		return
	}
	response.OK(w, updated)
}

func (h *Handler) HandleListListingStockLedger(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	listingID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid listing ID", "INVALID_LISTING_ID")
		return
	}
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))
	entries, err := h.service.ListListingStockLedger(r.Context(), vendorID, listingID, limit, offset)
	if err != nil {
		switch {
		case errors.Is(err, database.ErrUnauthorizedStockAccess):
			response.Forbidden(w, err.Error())
		case errors.Is(err, database.ErrNotFound):
			response.NotFound(w, "Listing not found")
		default:
			response.InternalServerError(w, err.Error())
		}
		return
	}
	response.OK(w, map[string]interface{}{"entries": entries})
}

func (h *Handler) HandleListVendorStockLedger(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))
	entries, err := h.service.ListVendorStockLedger(r.Context(), vendorID, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"entries": entries})
}

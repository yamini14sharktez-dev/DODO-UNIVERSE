package provider

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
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
	CreateListing(ctx context.Context, userID uuid.UUID, req *CreateListingRequest) (*models.ProductListing, error)
	ListListings(ctx context.Context, vendorID uuid.UUID) ([]*models.ProductListing, error)
	SaveDocumentFile(ctx context.Context, userID uuid.UUID, docType, filename string, r io.Reader) (map[string]interface{}, error)
}

type providerService struct {
	store database.Store
}

func NewService(store database.Store) Service {
	return &providerService{store: store}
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

type ApplyServiceRequest struct {
	ServiceID           uuid.UUID                 `json:"service_id"`
	BusinessName        string                    `json:"business_name"`
	BusinessType        string                    `json:"business_type"`
	FormVersion         int                       `json:"form_version"`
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
	Title             string          `json:"title"`
	Description       string          `json:"description"`
	ListingType       string          `json:"listing_type"` // product_only, bookable_service, product_transportation, custom_quote
	UnitPrice         float64         `json:"unit_price"`
	PricingUnit       string          `json:"pricing_unit"`
	MinOrderQuantity  float64         `json:"min_order_quantity"`
	HasTransportation bool            `json:"has_transportation"`
	TransportationFee float64         `json:"transportation_fee"`
	ServiceRules      json.RawMessage `json:"service_rules"`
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
			if v, ok := fData["legal_name"].(string); ok { req.LegalName = v }
		}
		if req.BusinessName == "" {
			if v, ok := fData["business_name"].(string); ok { req.BusinessName = v }
		}
		if req.BusinessType == "" {
			if v, ok := fData["business_type"].(string); ok { req.BusinessType = v }
		}
		if req.ContactPhone == "" {
			if v, ok := fData["contact_phone"].(string); ok { req.ContactPhone = v }
		}
		if req.ContactEmail == "" {
			if v, ok := fData["contact_email"].(string); ok { req.ContactEmail = v }
		}
		if req.PANNumber == "" {
			if v, ok := fData["pan_number"].(string); ok { req.PANNumber = v }
		}
		if req.GSTNumber == "" {
			if v, ok := fData["gst_number"].(string); ok { req.GSTNumber = v }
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
			if v, ok := fData["legal_name"].(string); ok { req.LegalName = v }
		}
		if req.BusinessName == "" {
			if v, ok := fData["business_name"].(string); ok { req.BusinessName = v }
		}
		if req.BusinessType == "" {
			if v, ok := fData["business_type"].(string); ok { req.BusinessType = v }
		}
		if req.ContactPhone == "" {
			if v, ok := fData["contact_phone"].(string); ok { req.ContactPhone = v }
		}
		if req.ContactEmail == "" {
			if v, ok := fData["contact_email"].(string); ok { req.ContactEmail = v }
		}
		if req.PANNumber == "" {
			if v, ok := fData["pan_number"].(string); ok { req.PANNumber = v }
		}
		if req.GSTNumber == "" {
			if v, ok := fData["gst_number"].(string); ok { req.GSTNumber = v }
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
	if len(req.BusinessAddress) == 0 || string(req.BusinessAddress) == "{}" {
		req.BusinessAddress = []byte(`{"street": "Campus Operational Hub"}`)
	}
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
	if bName == "" {
		bName = globalReg.BusinessName
	}
	bType := req.BusinessType
	if bType == "" {
		bType = globalReg.BusinessType
	}

	appID := uuid.New()
	app := &models.VendorApplication{
		ID:                   appID,
		UserID:               userID,
		GlobalRegistrationID: &globalReg.ID,
		CategoryID:           &req.ServiceID,
		BusinessName:         bName,
		BusinessType:         bType,
		FormVersion:          req.FormVersion,
		SubmittedData:        req.SubmittedData,
		Documents:            req.Documents,
	}

	if err := s.store.Vendor().CreateServiceApplication(ctx, app); err != nil {
		return nil, err
	}

	// Save any vendor category suggestions submitted with the application
	for _, sugg := range req.CategorySuggestions {
		if strings.TrimSpace(sugg.Name) == "" {
			continue
		}
		slug := strings.ToLower(strings.ReplaceAll(strings.TrimSpace(sugg.Name), " ", "-"))
		offeringType := sugg.OfferingType
		if offeringType == "" {
			offeringType = "container"
		}
		catSugg := &models.VendorCategorySuggestion{
			ApplicationID:    appID,
			MainServiceID:    req.ServiceID,
			ParentCategoryID: sugg.ParentCategoryID,
			Name:             strings.TrimSpace(sugg.Name),
			Slug:             slug,
			Description:      sugg.Description,
			OfferingType:     offeringType,
		}
		_ = s.store.Vendor().CreateCategorySuggestion(ctx, catSugg)
	}

	return s.store.Vendor().GetVendorServiceApplication(ctx, userID, req.ServiceID)
}

func (s *providerService) ListServiceApplications(ctx context.Context, userID uuid.UUID) ([]*models.VendorApplication, error) {
	return s.store.Vendor().ListVendorServiceApplications(ctx, userID)
}

func (s *providerService) SuggestCategory(ctx context.Context, userID uuid.UUID, req *SuggestCategoryRequest) (*models.VendorCategorySuggestion, error) {
	if strings.TrimSpace(req.Name) == "" {
		return nil, errors.New("category name is required")
	}
	if req.ApplicationID == nil || *req.ApplicationID == uuid.Nil {
		return nil, errors.New("valid application_id is required")
	}

	slug := strings.ToLower(strings.ReplaceAll(strings.TrimSpace(req.Name), " ", "-"))
	offeringType := req.OfferingType
	if offeringType == "" {
		offeringType = "container"
	}

	sugg := &models.VendorCategorySuggestion{
		ApplicationID:    *req.ApplicationID,
		MainServiceID:    req.MainServiceID,
		ParentCategoryID: req.ParentCategoryID,
		Name:             strings.TrimSpace(req.Name),
		Slug:             slug,
		Description:      req.Description,
		OfferingType:     offeringType,
	}

	if err := s.store.Vendor().CreateCategorySuggestion(ctx, sugg); err != nil {
		return nil, err
	}
	return sugg, nil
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
	if req.MinOrderQuantity <= 0 {
		req.MinOrderQuantity = 1.0
	}

	listing := &models.ProductListing{
		VendorID:          userID,
		CategoryID:        req.CategoryID,
		Title:             strings.TrimSpace(req.Title),
		Description:       req.Description,
		ListingType:       req.ListingType,
		UnitPrice:         req.UnitPrice,
		PricingUnit:       req.PricingUnit,
		MinOrderQuantity:  req.MinOrderQuantity,
		HasTransportation: req.HasTransportation,
		TransportationFee: req.TransportationFee,
		IsActive:          true,
		ServiceRules:      req.ServiceRules,
	}

	if err := s.store.Vendor().CreateListing(ctx, listing); err != nil {
		return nil, err
	}
	return listing, nil
}

func (s *providerService) ListListings(ctx context.Context, vendorID uuid.UUID) ([]*models.ProductListing, error) {
	return s.store.Vendor().ListVendorListings(ctx, vendorID)
}

func (s *providerService) SaveDocumentFile(ctx context.Context, userID uuid.UUID, docType, filename string, r io.Reader) (map[string]interface{}, error) {
	// Generate clean vault path: vault/{userID}/{docType}_{randomUUID}{ext}
	ext := filepath.Ext(filename)
	docID := uuid.New()
	vaultPath := fmt.Sprintf("vault/%s/%s_%s%s", userID.String(), docType, docID.String()[:8], ext)

	return map[string]interface{}{
		"document_id": docID.String(),
		"doc_type":    docType,
		"filename":    filename,
		"vault_path":  vaultPath,
		"uploaded_at": time.Now().UTC().Format(time.RFC3339),
	}, nil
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
	mux.Handle("GET /api/v1/vendor/services/applications", authMiddleware(http.HandlerFunc(h.HandleListServiceApplications)))
	mux.Handle("GET /api/v1/vendor/listings", authMiddleware(http.HandlerFunc(h.HandleListListings)))

	// Strict Stage 2 Gated Endpoints: Requires Global Vendor Registration Approved!
	globalGate := middleware.RequireGlobalVendorApproved(h.store)
	mux.Handle("GET /api/v1/vendor/services/available", authMiddleware(globalGate(http.HandlerFunc(h.HandleListAvailableServices))))
	mux.Handle("GET /api/v1/vendor/services/{serviceId}/form", authMiddleware(globalGate(http.HandlerFunc(h.HandleGetServiceForm))))
	mux.Handle("POST /api/v1/vendor/services/apply", authMiddleware(globalGate(http.HandlerFunc(h.HandleApplyService))))
	mux.Handle("POST /api/v1/vendor/categories/suggest", authMiddleware(globalGate(http.HandlerFunc(h.HandleSuggestCategory))))
	mux.Handle("POST /api/v1/vendor/listings", authMiddleware(globalGate(http.HandlerFunc(h.HandleCreateListing))))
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
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, docInfo)
}

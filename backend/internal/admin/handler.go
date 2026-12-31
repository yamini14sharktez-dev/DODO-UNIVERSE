package admin

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/storage"
	"dodo-universe-backend/pkg/response"
	"github.com/google/uuid"
)

type Handler struct {
	service Service
}

func NewHandler(service Service) *Handler {
	return &Handler{service: service}
}

func (h *Handler) RegisterRoutes(mux *http.ServeMux, adminAuth func(http.Handler) http.Handler) {
	// Public auth endpoints
	mux.HandleFunc("POST /api/v1/admin/auth/login", h.HandleLogin)
	mux.HandleFunc("POST /api/v1/admin/auth/refresh", h.HandleRefresh)
	mux.HandleFunc("POST /api/v1/admin/auth/logout", h.HandleLogout)

	// Admin protected endpoints
	superOnly := RequireRole(models.AdminRoleSuper)

	// Auth profile
	mux.Handle("GET /api/v1/admin/auth/me", adminAuth(http.HandlerFunc(h.HandleGetMe)))

	// Dashboard metrics
	mux.Handle("GET /api/v1/admin/dashboard/metrics", adminAuth(http.HandlerFunc(h.HandleGetDashboardMetrics)))

	// People Management
	mux.Handle("GET /api/v1/admin/people", adminAuth(http.HandlerFunc(h.HandleListPeople)))
	mux.Handle("GET /api/v1/admin/people/{id}", adminAuth(http.HandlerFunc(h.HandleGetPersonDetails)))
	mux.Handle("PATCH /api/v1/admin/people/{id}/status", adminAuth(http.HandlerFunc(h.HandleSetPersonStatus)))

	// Vendor Applications (Service Qualifications)
	mux.Handle("GET /api/v1/admin/vendor-applications", adminAuth(http.HandlerFunc(h.HandleListVendorApplications)))
	mux.Handle("GET /api/v1/admin/vendor-applications/{id}", adminAuth(http.HandlerFunc(h.HandleGetVendorApplication)))
	mux.Handle("POST /api/v1/admin/vendor-applications/{id}/approve", adminAuth(http.HandlerFunc(h.HandleApproveVendorApplication)))
	mux.Handle("POST /api/v1/admin/vendor-applications/{id}/reject", adminAuth(http.HandlerFunc(h.HandleRejectVendorApplication)))
	mux.Handle("POST /api/v1/admin/vendor-applications/{id}/request-info", adminAuth(http.HandlerFunc(h.HandleRequestInfoVendorApplication)))
	mux.Handle("DELETE /api/v1/admin/vendor-applications/{id}", adminAuth(http.HandlerFunc(h.HandleDeleteVendorApplication)))

	// Global Vendor Registrations (Stage 1)
	mux.Handle("GET /api/v1/admin/vendor-registrations", adminAuth(http.HandlerFunc(h.HandleListGlobalVendorRegistrations)))
	mux.Handle("GET /api/v1/admin/vendor-registrations/{id}", adminAuth(http.HandlerFunc(h.HandleGetGlobalVendorRegistration)))
	mux.Handle("POST /api/v1/admin/vendor-registrations/{id}/review", adminAuth(http.HandlerFunc(h.HandleReviewGlobalVendorRegistration)))
	mux.Handle("POST /api/v1/admin/vendor-registrations/{id}/suspend", adminAuth(http.HandlerFunc(h.HandleSuspendGlobalVendorRegistration)))
	mux.Handle("POST /api/v1/admin/vendor-registrations/{id}/unsuspend", adminAuth(http.HandlerFunc(h.HandleUnsuspendGlobalVendorRegistration)))
	mux.Handle("GET /api/v1/admin/vendor-registrations/{id}/history", adminAuth(http.HandlerFunc(h.HandleListGlobalVendorHistory)))
	mux.Handle("POST /api/v1/admin/vendor-registrations/{id}/correction-request", adminAuth(http.HandlerFunc(h.HandleRequestGlobalVendorCorrection)))
	mux.Handle("GET /api/v1/admin/vendor-registrations/{id}/corrections", adminAuth(http.HandlerFunc(h.HandleListGlobalVendorCorrections)))
	mux.Handle("POST /api/v1/admin/vendor-registrations/{id}/corrections/{corrId}/review", adminAuth(http.HandlerFunc(h.HandleReviewGlobalVendorCorrection)))
	mux.Handle("POST /api/v1/admin/vendor-registrations/{id}/direct-edit", adminAuth(http.HandlerFunc(h.HandleDirectEditGlobalVendorRegistration)))
	mux.Handle("POST /api/v1/admin/vendor-forms/global/trigger-reverification", adminAuth(http.HandlerFunc(h.HandleTriggerGlobalFormReverification)))

	// Vendor Category Suggestions
	mux.Handle("GET /api/v1/admin/category-suggestions", adminAuth(http.HandlerFunc(h.HandleListCategorySuggestions)))
	mux.Handle("POST /api/v1/admin/category-suggestions/{id}/approve", adminAuth(http.HandlerFunc(h.HandleApproveCategorySuggestion)))
	mux.Handle("POST /api/v1/admin/category-suggestions/{id}/request-changes", adminAuth(http.HandlerFunc(h.HandleRequestChangesCategorySuggestion)))
	mux.Handle("POST /api/v1/admin/category-suggestions/{id}/reject", adminAuth(http.HandlerFunc(h.HandleRejectCategorySuggestion)))

	// Private Vendor Document Preview / Signed URL
	mux.Handle("GET /api/v1/admin/documents/signed-url", adminAuth(http.HandlerFunc(h.HandleGetDocumentSignedURL)))

	// Services & Categories
	mux.Handle("GET /api/v1/admin/categories", adminAuth(http.HandlerFunc(h.HandleListCategories)))
	mux.Handle("POST /api/v1/admin/categories", adminAuth(http.HandlerFunc(h.HandleCreateCategory)))
	mux.Handle("PUT /api/v1/admin/categories/{id}", adminAuth(http.HandlerFunc(h.HandleUpdateCategory)))
	mux.Handle("DELETE /api/v1/admin/categories/{id}", adminAuth(http.HandlerFunc(h.HandleDeleteCategory)))
	mux.Handle("POST /api/v1/admin/categories/{id}/archive", adminAuth(http.HandlerFunc(h.HandleArchiveMainService)))
	mux.Handle("POST /api/v1/admin/categories/{id}/restore", adminAuth(http.HandlerFunc(h.HandleRestoreMainService)))
	mux.Handle("GET /api/v1/admin/categories/{id}/delete-impact", adminAuth(http.HandlerFunc(h.HandleGetCategoryDeleteImpact)))
	mux.Handle("POST /api/v1/admin/categories/{id}/permanent-delete", adminAuth(http.HandlerFunc(h.HandlePermanentDeleteMainService)))

	// Dynamic Form Builder (Global Registration + Main Service Verification + Component Requirements)
	mux.Handle("GET /api/v1/admin/forms", adminAuth(http.HandlerFunc(h.HandleListFormDefinitions)))
	mux.Handle("GET /api/v1/admin/forms/components/{componentId}", adminAuth(http.HandlerFunc(h.HandleGetComponentFormDefinition)))
	mux.Handle("POST /api/v1/admin/forms/components/{componentId}", adminAuth(http.HandlerFunc(h.HandleSaveComponentFormDefinition)))
	mux.Handle("GET /api/v1/components/{componentId}/form", http.HandlerFunc(h.HandleGetComponentFormDefinition))
	mux.Handle("GET /api/v1/admin/forms/{categoryId}", adminAuth(http.HandlerFunc(h.HandleGetFormDefinition)))
	mux.Handle("POST /api/v1/admin/forms/{categoryId}", adminAuth(http.HandlerFunc(h.HandleSaveFormDefinition)))
	mux.Handle("PATCH /api/v1/admin/forms/{id}/status", adminAuth(http.HandlerFunc(h.HandleUpdateFormStatus)))

	// Incident Support Services (Roadside & On-Site Assistance)
	mux.Handle("GET /api/v1/incident-services", http.HandlerFunc(h.HandleListIncidentServices))
	mux.Handle("GET /api/v1/services/{serviceId}/incident-services", http.HandlerFunc(h.HandleGetIncidentServicesForService))
	mux.Handle("POST /api/v1/admin/services/{serviceId}/incident-services", adminAuth(http.HandlerFunc(h.HandleMapIncidentServiceToService)))
	mux.Handle("DELETE /api/v1/admin/services/{serviceId}/incident-services/{incidentId}", adminAuth(http.HandlerFunc(h.HandleRemoveIncidentServiceFromService)))

	// Products & Listings
	mux.Handle("GET /api/v1/admin/listings", adminAuth(http.HandlerFunc(h.HandleListListings)))
	mux.Handle("GET /api/v1/admin/listings/{id}", adminAuth(http.HandlerFunc(h.HandleGetListing)))
	mux.Handle("POST /api/v1/admin/listings", adminAuth(http.HandlerFunc(h.HandleCreateListing)))
	mux.Handle("PUT /api/v1/admin/listings/{id}", adminAuth(http.HandlerFunc(h.HandleUpdateListing)))
	mux.Handle("DELETE /api/v1/admin/listings/{id}", adminAuth(http.HandlerFunc(h.HandleDeleteListing)))
	mux.Handle("PATCH /api/v1/admin/listings/{id}/approval", adminAuth(http.HandlerFunc(h.HandleUpdateListingApproval)))
	mux.Handle("PATCH /api/v1/admin/listings/{id}/status", adminAuth(http.HandlerFunc(h.HandleUpdateListingStatus)))
	mux.Handle("POST /api/v1/admin/listings/{id}/images", adminAuth(http.HandlerFunc(h.HandleAddListingImage)))
	mux.Handle("PUT /api/v1/admin/listings/{id}/images/reorder", adminAuth(http.HandlerFunc(h.HandleReorderListingImages)))
	mux.Handle("DELETE /api/v1/admin/listings/{id}/images", adminAuth(http.HandlerFunc(h.HandleRemoveListingImage)))
	mux.Handle("POST /api/v1/admin/images/upload", adminAuth(http.HandlerFunc(h.HandleUploadAdminImage)))
	mux.Handle("GET /api/v1/admin/inventory/overview", adminAuth(http.HandlerFunc(h.HandleGetInventoryOverview)))
	mux.Handle("GET /api/v1/admin/listings/{id}/stock-ledger", adminAuth(http.HandlerFunc(h.HandleAdminListListingStockLedger)))
	mux.Handle("POST /api/v1/admin/listings/{id}/stock-adjust", adminAuth(http.HandlerFunc(h.HandleAdminAdjustListingStock)))

	// Bookings & Orders
	mux.Handle("GET /api/v1/admin/orders", adminAuth(http.HandlerFunc(h.HandleListOrders)))
	mux.Handle("GET /api/v1/admin/orders/{id}", adminAuth(http.HandlerFunc(h.HandleGetOrder)))
	mux.Handle("GET /api/v1/admin/orders/{id}/history", adminAuth(http.HandlerFunc(h.HandleGetOrderStatusHistory)))
	mux.Handle("PATCH /api/v1/admin/orders/{id}/dispute", adminAuth(http.HandlerFunc(h.HandleResolveOrderDispute)))

	// Requests & Quotations
	mux.Handle("GET /api/v1/admin/quotes/requests", adminAuth(http.HandlerFunc(h.HandleListQuotationRequests)))
	mux.Handle("GET /api/v1/admin/quotes/requests/{id}", adminAuth(http.HandlerFunc(h.HandleGetQuotationRequest)))

	// Payments & Commission
	mux.Handle("GET /api/v1/admin/finance/transactions", adminAuth(http.HandlerFunc(h.HandleListPayments)))
	mux.Handle("GET /api/v1/admin/finance/commissions", adminAuth(http.HandlerFunc(h.HandleListCommissionRules)))
	mux.Handle("PUT /api/v1/admin/finance/commissions", adminAuth(http.HandlerFunc(h.HandleSetCommissionRule)))

	// Admin Management (Super Admin only)
	mux.Handle("GET /api/v1/admin/admins", adminAuth(superOnly(http.HandlerFunc(h.HandleListAdmins))))
	mux.Handle("POST /api/v1/admin/admins", adminAuth(superOnly(http.HandlerFunc(h.HandleCreateAdmin))))
	mux.Handle("PATCH /api/v1/admin/admins/{id}", adminAuth(superOnly(http.HandlerFunc(h.HandleUpdateAdmin))))

	// Audit Logs
	mux.Handle("GET /api/v1/admin/audit-logs", adminAuth(http.HandlerFunc(h.HandleListAuditLogs)))

	// Settings
	mux.Handle("GET /api/v1/admin/settings", adminAuth(http.HandlerFunc(h.HandleGetSettings)))
	mux.Handle("PUT /api/v1/admin/settings", adminAuth(http.HandlerFunc(h.HandleUpdateSetting)))

	// Notifications & Real-Time Alerts
	mux.Handle("GET /api/v1/admin/notifications", adminAuth(http.HandlerFunc(h.HandleListNotifications)))
	mux.Handle("POST /api/v1/admin/notifications", adminAuth(http.HandlerFunc(h.HandleCreateNotification)))
	mux.Handle("PATCH /api/v1/admin/notifications/{id}/read", adminAuth(http.HandlerFunc(h.HandleMarkNotificationRead)))

	// Listing & Price Change Requests
	mux.Handle("GET /api/v1/admin/listing-update-requests", adminAuth(http.HandlerFunc(h.HandleListListingUpdateRequests)))
	mux.Handle("GET /api/v1/admin/listing-update-requests/{id}", adminAuth(http.HandlerFunc(h.HandleGetListingUpdateRequest)))
	mux.Handle("PATCH /api/v1/admin/listing-update-requests/{id}/review", adminAuth(http.HandlerFunc(h.HandleReviewListingUpdateRequest)))

	// Dynamic Service Components & Requirements (Phase 2)
	mux.Handle("GET /api/v1/admin/components", adminAuth(http.HandlerFunc(h.HandleListServiceComponents)))
	mux.Handle("GET /api/v1/admin/components/{id}", adminAuth(http.HandlerFunc(h.HandleGetServiceComponent)))
	mux.Handle("POST /api/v1/admin/components", adminAuth(http.HandlerFunc(h.HandleCreateServiceComponent)))
	mux.Handle("PUT /api/v1/admin/components/{id}", adminAuth(http.HandlerFunc(h.HandleUpdateServiceComponent)))
	mux.Handle("DELETE /api/v1/admin/components/{id}", adminAuth(http.HandlerFunc(h.HandleDeleteServiceComponent)))
	mux.Handle("GET /api/v1/admin/components/{id}/services", adminAuth(http.HandlerFunc(h.HandleListServicesForComponent)))

	mux.Handle("GET /api/v1/admin/services/{id}/components", adminAuth(http.HandlerFunc(h.HandleListComponentsForService)))
	mux.Handle("POST /api/v1/admin/services/{id}/components", adminAuth(http.HandlerFunc(h.HandleMapComponentToService)))
	mux.Handle("PUT /api/v1/admin/services/{id}/addons", adminAuth(http.HandlerFunc(h.HandleConfigureServiceAddons)))
	mux.Handle("DELETE /api/v1/admin/services/{id}/components/{component_id}", adminAuth(http.HandlerFunc(h.HandleRemoveComponentFromService)))

	mux.Handle("GET /api/v1/admin/components/{id}/requirements", adminAuth(http.HandlerFunc(h.HandleListRequirementFields)))
	mux.Handle("POST /api/v1/admin/components/{id}/requirements", adminAuth(http.HandlerFunc(h.HandleCreateRequirementField)))
	mux.Handle("PUT /api/v1/admin/components/{id}/requirements/reorder", adminAuth(http.HandlerFunc(h.HandleReorderRequirementFields)))
	mux.Handle("PUT /api/v1/admin/components/requirements/{id}", adminAuth(http.HandlerFunc(h.HandleUpdateRequirementField)))
	mux.Handle("DELETE /api/v1/admin/components/requirements/{id}", adminAuth(http.HandlerFunc(h.HandleDeleteRequirementField)))

	// Promotional Banners & Carousel Settings
	mux.Handle("GET /api/v1/admin/banners", adminAuth(http.HandlerFunc(h.HandleListPromotionalBanners)))
	mux.Handle("POST /api/v1/admin/banners", adminAuth(http.HandlerFunc(h.HandleCreatePromotionalBanner)))
	mux.Handle("GET /api/v1/admin/banners/carousel-config", adminAuth(http.HandlerFunc(h.HandleGetBannerCarouselConfig)))
	mux.Handle("PUT /api/v1/admin/banners/carousel-config", adminAuth(http.HandlerFunc(h.HandleUpdateBannerCarouselConfig)))
	mux.Handle("GET /api/v1/admin/banners/{id}", adminAuth(http.HandlerFunc(h.HandleGetPromotionalBanner)))
	mux.Handle("PUT /api/v1/admin/banners/{id}", adminAuth(http.HandlerFunc(h.HandleUpdatePromotionalBanner)))
	mux.Handle("PATCH /api/v1/admin/banners/{id}/status", adminAuth(http.HandlerFunc(h.HandleUpdatePromotionalBannerStatus)))
	mux.Handle("DELETE /api/v1/admin/banners/{id}", adminAuth(http.HandlerFunc(h.HandleDeletePromotionalBanner)))

	// Home Service Sections (Our Services & Popular Services)
	mux.Handle("GET /api/v1/admin/home-sections", adminAuth(http.HandlerFunc(h.HandleListHomeServiceSections)))
	mux.Handle("PUT /api/v1/admin/home-sections/{sectionType}", adminAuth(http.HandlerFunc(h.HandleUpdateHomeServiceSection)))
}

// -----------------------------------------------------------------------------
// Auth Handlers
// -----------------------------------------------------------------------------

type loginReq struct {
	Identifier string `json:"identifier"`
	Password   string `json:"password"`
}

func (h *Handler) HandleLogin(w http.ResponseWriter, r *http.Request) {
	var req loginReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	res, err := h.service.Login(r.Context(), req.Identifier, req.Password, r.RemoteAddr)
	if err != nil {
		switch err {
		case ErrInvalidCredentials:
			response.Unauthorized(w, "Invalid email/phone or password")
		case ErrAdminLocked:
			response.Error(w, http.StatusTooManyRequests, "ACCOUNT_LOCKED", "Account locked for 15 minutes due to too many failed attempts")
		case ErrAdminInactive:
			response.Forbidden(w, "Admin account is deactivated")
		default:
			response.InternalServerError(w, err.Error())
		}
		return
	}
	response.OK(w, res)
}

type refreshReq struct {
	RefreshToken string `json:"refresh_token"`
}

func (h *Handler) HandleRefresh(w http.ResponseWriter, r *http.Request) {
	var req refreshReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	tokens, err := h.service.RefreshToken(r.Context(), req.RefreshToken)
	if err != nil {
		response.Unauthorized(w, "Invalid or expired refresh token")
		return
	}
	response.OK(w, tokens)
}

func (h *Handler) HandleLogout(w http.ResponseWriter, r *http.Request) {
	var req refreshReq
	_ = json.NewDecoder(r.Body).Decode(&req)
	if req.RefreshToken != "" {
		_ = h.service.Logout(r.Context(), req.RefreshToken)
	}
	response.OK(w, map[string]string{"message": "Logged out successfully"})
}

func (h *Handler) HandleGetMe(w http.ResponseWriter, r *http.Request) {
	claims, ok := GetAdminClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.AdminID)
	admin, err := h.service.GetAdminProfile(r.Context(), uid)
	if err != nil {
		response.NotFound(w, "Admin not found")
		return
	}
	response.OK(w, admin)
}

// -----------------------------------------------------------------------------
// Dashboard Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleGetDashboardMetrics(w http.ResponseWriter, r *http.Request) {
	metrics, err := h.service.GetMetrics(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, metrics)
}

// -----------------------------------------------------------------------------
// People Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleListPeople(w http.ResponseWriter, r *http.Request) {
	search := r.URL.Query().Get("search")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))

	users, total, err := h.service.ListPeople(r.Context(), search, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items": users,
		"total": total,
	})
}

func (h *Handler) HandleGetPersonDetails(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	user, orders, apps, listings, err := h.service.GetPersonDetails(r.Context(), id)
	if err != nil {
		response.NotFound(w, "User not found")
		return
	}
	response.OK(w, map[string]interface{}{
		"user":         user,
		"orders":       orders,
		"applications": apps,
		"listings":     listings,
	})
}

type statusReq struct {
	Suspended bool `json:"suspended"`
}

func (h *Handler) HandleSetPersonStatus(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var req statusReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.SetPersonStatus(r.Context(), id, req.Suspended, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "User status updated successfully"})
}

// -----------------------------------------------------------------------------
// Vendor Applications Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleListVendorApplications(w http.ResponseWriter, r *http.Request) {
	status := r.URL.Query().Get("status")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))

	apps, total, err := h.service.ListVendorApplications(r.Context(), status, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items": apps,
		"total": total,
	})
}

func (h *Handler) HandleGetVendorApplication(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	app, err := h.service.GetVendorApplication(r.Context(), id)
	if err != nil {
		response.NotFound(w, "Application not found")
		return
	}
	response.OK(w, app)
}

func (h *Handler) HandleApproveVendorApplication(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.ApproveVendorApplication(r.Context(), id, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Application approved successfully"})
}

type rejectReq struct {
	Reason string `json:"reason"`
}

func (h *Handler) HandleRejectVendorApplication(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var req rejectReq
	_ = json.NewDecoder(r.Body).Decode(&req)
	claims, _ := GetAdminClaims(r)
	if err := h.service.RejectVendorApplication(r.Context(), id, req.Reason, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Application rejected successfully"})
}

type infoReq struct {
	Notes string `json:"notes"`
}

func (h *Handler) HandleRequestInfoVendorApplication(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var req infoReq
	_ = json.NewDecoder(r.Body).Decode(&req)
	claims, _ := GetAdminClaims(r)
	if err := h.service.RequestInfoVendorApplication(r.Context(), id, req.Notes, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Information requested successfully"})
}

func (h *Handler) HandleDeleteVendorApplication(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.DeleteVendorApplication(r.Context(), id, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Vendor application deleted successfully"})
}

// -----------------------------------------------------------------------------
// Categories Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleListCategories(w http.ResponseWriter, r *http.Request) {
	tree, err := h.service.ListCategoriesTree(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, tree)
}

func (h *Handler) HandleCreateCategory(w http.ResponseWriter, r *http.Request) {
	var cat models.ServiceCategory
	if err := json.NewDecoder(r.Body).Decode(&cat); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	res, err := h.service.CreateCategory(r.Context(), &cat, claims, r.RemoteAddr)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.Created(w, res)
}

func (h *Handler) HandleUpdateCategory(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var cat models.ServiceCategory
	if err := json.NewDecoder(r.Body).Decode(&cat); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	cat.ID = id
	claims, _ := GetAdminClaims(r)
	res, err := h.service.UpdateCategory(r.Context(), &cat, claims, r.RemoteAddr)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, res)
}

func (h *Handler) HandleDeleteCategory(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.DeleteCategory(r.Context(), id, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Category deleted successfully"})
}

func (h *Handler) HandleArchiveMainService(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.ArchiveMainService(r.Context(), id, claims, r.RemoteAddr); err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Main Service archived successfully"})
}

func (h *Handler) HandleRestoreMainService(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.RestoreMainService(r.Context(), id, claims, r.RemoteAddr); err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Main Service restored successfully"})
}

func (h *Handler) HandleGetCategoryDeleteImpact(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	impact, err := h.service.GetCategoryDeleteImpact(r.Context(), id)
	if err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.OK(w, impact)
}

func (h *Handler) HandlePermanentDeleteMainService(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var req models.PermanentDeleteCategoryRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	res, err := h.service.PermanentDeleteMainService(r.Context(), id, &req, claims, r.RemoteAddr)
	if err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.OK(w, res)
}

// -----------------------------------------------------------------------------
// Dynamic Form Handlers (Global Registration + Main Service Verification Only)
// -----------------------------------------------------------------------------

func (h *Handler) HandleListFormDefinitions(w http.ResponseWriter, r *http.Request) {
	forms, err := h.service.ListFormDefinitions(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, forms)
}

func (h *Handler) HandleGetFormDefinition(w http.ResponseWriter, r *http.Request) {
	target := r.PathValue("categoryId")
	var catID *uuid.UUID
	if target != "global" && target != "00000000-0000-0000-0000-000000000000" {
		parsed, err := uuid.Parse(target)
		if err != nil {
			response.BadRequest(w, "Invalid category UUID or target 'global'")
			return
		}
		catID = &parsed
	}

	form, err := h.service.GetFormDefinition(r.Context(), catID)
	if err != nil {
		if errors.Is(err, database.ErrNotFound) {
			defaultTitle := "Global Vendor Registration Form"
			formType := "global_vendor_registration"
			if catID != nil {
				defaultTitle = "Service Qualification Form"
				formType = "service_qualification"
			}
			response.OK(w, models.FormDefinition{
				ID:         uuid.Nil,
				CategoryID: catID,
				FormType:   formType,
				Title:      defaultTitle,
				Status:     "draft",
				Version:    1,
				Schema:     json.RawMessage(`{"fields":[]}`),
			})
			return
		}
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, form)
}

func (h *Handler) HandleSaveFormDefinition(w http.ResponseWriter, r *http.Request) {
	target := r.PathValue("categoryId")
	var catID *uuid.UUID
	formType := "service_qualification"
	if target == "global" || target == "00000000-0000-0000-0000-000000000000" {
		formType = "global_vendor_registration"
	} else {
		parsed, err := uuid.Parse(target)
		if err != nil {
			response.BadRequest(w, "Invalid category UUID or target 'global'")
			return
		}
		catID = &parsed
	}

	var form models.FormDefinition
	if err := json.NewDecoder(r.Body).Decode(&form); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}

	form.CategoryID = catID
	form.FormType = formType
	if form.Status == "" {
		form.Status = "published"
	}
	if form.Version <= 0 {
		form.Version = 1
	}
	if form.Title == "" {
		if formType == "global_vendor_registration" {
			form.Title = "Global Vendor Registration Form"
		} else {
			form.Title = "Service Qualification Form"
		}
	}

	claims, _ := GetAdminClaims(r)
	res, err := h.service.SaveFormDefinition(r.Context(), &form, claims, r.RemoteAddr)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, res)
}

type updateFormStatusReq struct {
	Status string `json:"status"`
}

func (h *Handler) HandleUpdateFormStatus(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid form ID")
		return
	}
	var req updateFormStatusReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.UpdateFormStatus(r.Context(), id, req.Status, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Form status updated successfully"})
}

// -----------------------------------------------------------------------------
// Listings Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleListListings(w http.ResponseWriter, r *http.Request) {
	status := r.URL.Query().Get("status")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))

	listings, total, err := h.service.ListListings(r.Context(), status, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items": listings,
		"total": total,
	})
}

type approvalReq struct {
	Approval    string `json:"approval"`
	ReviewNotes string `json:"review_notes"`
}

func (h *Handler) HandleUpdateListingApproval(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var req approvalReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.UpdateListingApprovalWithNotes(r.Context(), id, req.Approval, req.ReviewNotes, claims, r.RemoteAddr); err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Listing approval updated"})
}

type activeReq struct {
	Active bool `json:"active"`
}

func (h *Handler) HandleUpdateListingStatus(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var req activeReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.UpdateListingStatus(r.Context(), id, req.Active, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Listing active status updated"})
}

func (h *Handler) HandleGetListing(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	listing, err := h.service.GetListing(r.Context(), id)
	if err != nil {
		response.NotFound(w, "Listing not found")
		return
	}
	response.OK(w, listing)
}

func (h *Handler) HandleCreateListing(w http.ResponseWriter, r *http.Request) {
	var listing models.ProductListing
	if err := json.NewDecoder(r.Body).Decode(&listing); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	created, err := h.service.CreateListing(r.Context(), &listing, claims, r.RemoteAddr)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.Created(w, created)
}

func (h *Handler) HandleUpdateListing(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var listing models.ProductListing
	if err := json.NewDecoder(r.Body).Decode(&listing); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	updated, err := h.service.UpdateListing(r.Context(), id, &listing, claims, r.RemoteAddr)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, updated)
}

func (h *Handler) HandleDeleteListing(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.DeleteListing(r.Context(), id, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Listing archived successfully"})
}

type listingImageReq struct {
	ImageURL string `json:"image_url"`
}

func (h *Handler) HandleAddListingImage(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var req listingImageReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	if strings.TrimSpace(req.ImageURL) == "" {
		response.BadRequest(w, "image_url is required")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.AddListingImage(r.Context(), id, strings.TrimSpace(req.ImageURL), claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Listing image added successfully"})
}

func (h *Handler) HandleRemoveListingImage(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	imageURL := r.URL.Query().Get("url")
	if imageURL == "" {
		var req listingImageReq
		if err := json.NewDecoder(r.Body).Decode(&req); err == nil {
			imageURL = req.ImageURL
		}
	}
	if strings.TrimSpace(imageURL) == "" {
		response.BadRequest(w, "image_url is required")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.RemoveListingImage(r.Context(), id, strings.TrimSpace(imageURL), claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Listing image removed successfully"})
}

func (h *Handler) HandleReorderListingImages(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var req struct {
		Images []string `json:"images"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	images, err := h.service.ReorderListingImages(r.Context(), id, req.Images, claims, r.RemoteAddr)
	if err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"images": images})
}

func (h *Handler) HandleUploadAdminImage(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseMultipartForm(storage.MaxImageSizeBytes + (1 << 20)); err != nil {
		response.BadRequest(w, "Image size exceeds 5MB limit")
		return
	}
	folder := r.FormValue("folder")
	file, header, err := r.FormFile("image")
	if err != nil {
		file, header, err = r.FormFile("file")
		if err != nil {
			response.BadRequest(w, "Image file is required")
			return
		}
	}
	defer file.Close()

	claims, _ := GetAdminClaims(r)
	imageURL, err := h.service.UploadAdminImage(r.Context(), folder, header.Filename, file, claims, r.RemoteAddr)
	if err != nil {
		switch {
		case errors.Is(err, storage.ErrImageTooLarge),
			errors.Is(err, storage.ErrInvalidImageType),
			errors.Is(err, storage.ErrEmptyImage):
			response.BadRequest(w, err.Error())
		case errors.Is(err, storage.ErrStorageNotConfigured):
			response.InternalServerError(w, "Image storage service is not configured")
		default:
			response.InternalServerError(w, err.Error())
		}
		return
	}
	response.OK(w, map[string]string{"image_url": imageURL})
}

func (h *Handler) HandleDeleteServiceComponent(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	claims, _ := GetAdminClaims(r)
	isHardDeleted, err := h.service.DeleteServiceComponent(r.Context(), id, claims, r.RemoteAddr)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	status := "archived"
	if isHardDeleted {
		status = "deleted"
	}
	response.OK(w, map[string]interface{}{
		"message":      fmt.Sprintf("Service component %s successfully", status),
		"status":       status,
		"hard_deleted": isHardDeleted,
	})
}

// -----------------------------------------------------------------------------
// Orders Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleListOrders(w http.ResponseWriter, r *http.Request) {
	status := r.URL.Query().Get("status")
	search := r.URL.Query().Get("search")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))

	orders, total, err := h.service.ListOrders(r.Context(), status, search, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items": orders,
		"total": total,
	})
}

func (h *Handler) HandleGetOrder(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	order, err := h.service.GetOrder(r.Context(), id)
	if err != nil {
		response.NotFound(w, "Order not found")
		return
	}
	response.OK(w, order)
}

func (h *Handler) HandleGetOrderStatusHistory(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	history, err := h.service.GetOrderStatusHistory(r.Context(), id)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, history)
}

type disputeReq struct {
	Resolution string `json:"resolution"`
}

func (h *Handler) HandleResolveOrderDispute(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var req disputeReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.ResolveOrderDispute(r.Context(), id, req.Resolution, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Dispute resolved successfully"})
}

// -----------------------------------------------------------------------------
// Requests & Quotations Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleListQuotationRequests(w http.ResponseWriter, r *http.Request) {
	status := r.URL.Query().Get("status")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))

	reqs, total, err := h.service.ListQuotationRequests(r.Context(), status, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items": reqs,
		"total": total,
	})
}

func (h *Handler) HandleGetQuotationRequest(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	req, err := h.service.GetQuotationRequest(r.Context(), id)
	if err != nil {
		response.NotFound(w, "Quotation request not found")
		return
	}
	response.OK(w, req)
}

// -----------------------------------------------------------------------------
// Payments & Commission Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleListPayments(w http.ResponseWriter, r *http.Request) {
	paymentType := r.URL.Query().Get("type")
	status := r.URL.Query().Get("status")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))

	payments, total, err := h.service.ListPayments(r.Context(), paymentType, status, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items": payments,
		"total": total,
	})
}

func (h *Handler) HandleListCommissionRules(w http.ResponseWriter, r *http.Request) {
	rules, err := h.service.ListCommissionRules(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, rules)
}

func (h *Handler) HandleSetCommissionRule(w http.ResponseWriter, r *http.Request) {
	var rule models.CommissionRule
	if err := json.NewDecoder(r.Body).Decode(&rule); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.SetCommissionRule(r.Context(), &rule, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Commission rule configured"})
}

// -----------------------------------------------------------------------------
// Admin Management Handlers (Super Admin only)
// -----------------------------------------------------------------------------

func (h *Handler) HandleListAdmins(w http.ResponseWriter, r *http.Request) {
	admins, err := h.service.ListAdmins(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, admins)
}

type createAdminReq struct {
	Email    string           `json:"email"`
	Phone    string           `json:"phone"`
	FullName string           `json:"full_name"`
	Password string           `json:"password"`
	Role     models.AdminRole `json:"role"`
}

func (h *Handler) HandleCreateAdmin(w http.ResponseWriter, r *http.Request) {
	var req createAdminReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	if req.Role == "" {
		req.Role = models.AdminRoleOperations
	}
	admin := &models.AdminUser{
		Email:    req.Email,
		Phone:    req.Phone,
		FullName: req.FullName,
		Role:     req.Role,
		IsActive: true,
	}
	claims, _ := GetAdminClaims(r)
	created, err := h.service.CreateAdmin(r.Context(), admin, req.Password, claims, r.RemoteAddr)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.Created(w, created)
}

func (h *Handler) HandleUpdateAdmin(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid UUID")
		return
	}
	var admin models.AdminUser
	if err := json.NewDecoder(r.Body).Decode(&admin); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	admin.ID = id
	claims, _ := GetAdminClaims(r)
	updated, err := h.service.UpdateAdmin(r.Context(), &admin, claims, r.RemoteAddr)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, updated)
}

// -----------------------------------------------------------------------------
// Audit Logs Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleListAuditLogs(w http.ResponseWriter, r *http.Request) {
	entityType := r.URL.Query().Get("entity_type")
	action := r.URL.Query().Get("action")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))

	logs, total, err := h.service.ListAuditLogs(r.Context(), entityType, action, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items": logs,
		"total": total,
	})
}

// -----------------------------------------------------------------------------
// Settings Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleGetSettings(w http.ResponseWriter, r *http.Request) {
	settings, err := h.service.GetSettings(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, settings)
}

type settingReq struct {
	Key   string      `json:"key"`
	Value interface{} `json:"value"`
}

func (h *Handler) HandleUpdateSetting(w http.ResponseWriter, r *http.Request) {
	var req settingReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.UpdateSetting(r.Context(), req.Key, req.Value, claims, r.RemoteAddr); err != nil {
		if errors.Is(err, ErrBannerValidation) {
			response.BadRequest(w, err.Error())
			return
		}
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Setting updated successfully"})
}

// -----------------------------------------------------------------------------
// Global Vendor Registration Handlers (Stage 1)
// -----------------------------------------------------------------------------

func (h *Handler) HandleListGlobalVendorRegistrations(w http.ResponseWriter, r *http.Request) {
	status := r.URL.Query().Get("status")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))
	if limit <= 0 {
		limit = 20
	}

	list, total, err := h.service.ListGlobalVendorRegistrations(r.Context(), status, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items":  list,
		"total":  total,
		"limit":  limit,
		"offset": offset,
	})
}

func (h *Handler) HandleGetGlobalVendorRegistration(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid global registration ID")
		return
	}
	reg, err := h.service.GetGlobalVendorRegistration(r.Context(), id)
	if err != nil {
		response.NotFound(w, "Global vendor registration not found")
		return
	}
	response.OK(w, reg)
}

type reviewGlobalReq struct {
	Action          string `json:"action"`
	Status          string `json:"status"` // approved, rejected, additional_info_required, suspended
	RejectionReason string `json:"rejection_reason"`
	ReviewNotes     string `json:"review_notes"`
	Notes           string `json:"notes"`
}

func (h *Handler) HandleReviewGlobalVendorRegistration(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid global registration ID")
		return
	}
	var req reviewGlobalReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}

	targetStatus := strings.ToLower(strings.TrimSpace(req.Status))
	if targetStatus == "" {
		targetStatus = strings.ToLower(strings.TrimSpace(req.Action))
	}

	switch targetStatus {
	case "approve", "approved":
		targetStatus = "approved"
	case "reject", "rejected":
		targetStatus = "rejected"
		if strings.TrimSpace(req.RejectionReason) == "" {
			response.BadRequest(w, "Reason for Rejection is mandatory", "REJECTION_REASON_REQUIRED")
			return
		}
	case "request_info", "additional_info_required", "info_requested":
		targetStatus = "additional_info_required"
	case "suspend", "suspended":
		targetStatus = "suspended"
		if strings.TrimSpace(req.RejectionReason) == "" {
			response.BadRequest(w, "Reason for Suspension is mandatory", "SUSPENSION_REASON_REQUIRED")
			return
		}
	case "unsuspend", "unsuspended":
		targetStatus = "approved"
	case "under_review":
		targetStatus = "under_review"
	default:
		response.BadRequest(w, fmt.Sprintf("Invalid review status or action: '%s'. Valid values: approved, rejected, additional_info_required, suspended, unsuspend", targetStatus))
		return
	}

	notes := req.ReviewNotes
	if notes == "" {
		notes = req.Notes
	}

	claims, _ := GetAdminClaims(r)
	if err := h.service.ReviewGlobalVendorRegistration(r.Context(), id, targetStatus, req.RejectionReason, notes, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{
		"message": "Global vendor registration reviewed successfully",
		"status":  targetStatus,
	})
}

type suspendGlobalReq struct {
	Reason string `json:"reason"`
}

func (h *Handler) HandleSuspendGlobalVendorRegistration(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid global registration ID")
		return
	}
	var req suspendGlobalReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	if strings.TrimSpace(req.Reason) == "" {
		response.BadRequest(w, "Reason for Suspension is mandatory", "SUSPENSION_REASON_REQUIRED")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.SuspendGlobalVendorRegistration(r.Context(), id, req.Reason, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{
		"message": "Vendor suspended successfully",
		"status":  "suspended",
	})
}

type unsuspendGlobalReq struct {
	Notes string `json:"notes"`
}

func (h *Handler) HandleUnsuspendGlobalVendorRegistration(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid global registration ID")
		return
	}
	var req unsuspendGlobalReq
	_ = json.NewDecoder(r.Body).Decode(&req)
	claims, _ := GetAdminClaims(r)
	if err := h.service.UnsuspendGlobalVendorRegistration(r.Context(), id, req.Notes, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{
		"message": "Vendor unsuspended successfully",
		"status":  "approved",
	})
}

func (h *Handler) HandleListGlobalVendorHistory(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid global registration ID")
		return
	}
	history, err := h.service.ListGlobalVendorHistory(r.Context(), id)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, history)
}

type requestCorrectionReq struct {
	FieldID    string `json:"field_id"`
	FieldLabel string `json:"field_label"`
	Reason     string `json:"reason"`
}

func (h *Handler) HandleRequestGlobalVendorCorrection(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid global registration ID")
		return
	}
	var req requestCorrectionReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	if strings.TrimSpace(req.Reason) == "" {
		response.BadRequest(w, "Correction explanation reason is mandatory", "CORRECTION_REASON_REQUIRED")
		return
	}
	if strings.TrimSpace(req.FieldID) == "" {
		response.BadRequest(w, "Field ID is required", "FIELD_ID_REQUIRED")
		return
	}
	flabel := req.FieldLabel
	if flabel == "" {
		flabel = req.FieldID
	}
	corrReq := &models.GlobalVendorCorrectionRequest{
		RegistrationID: id,
		FieldID:        req.FieldID,
		FieldLabel:     flabel,
		Reason:         req.Reason,
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.RequestGlobalVendorCorrection(r.Context(), corrReq, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, corrReq)
}

func (h *Handler) HandleListGlobalVendorCorrections(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid global registration ID")
		return
	}
	list, err := h.service.ListGlobalVendorCorrections(r.Context(), id)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, list)
}

type reviewCorrectionReq struct {
	Confirmed bool `json:"confirmed"`
}

func (h *Handler) HandleReviewGlobalVendorCorrection(w http.ResponseWriter, r *http.Request) {
	corrIdStr := r.PathValue("corrId")
	corrID, err := uuid.Parse(corrIdStr)
	if err != nil {
		response.BadRequest(w, "Invalid correction ID")
		return
	}
	var req reviewCorrectionReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.ReviewGlobalVendorCorrection(r.Context(), corrID, req.Confirmed, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"message":   "Correction review recorded",
		"confirmed": req.Confirmed,
	})
}

type directEditReq struct {
	Reason  string                 `json:"reason"`
	Changes map[string]interface{} `json:"changes"`
}

func (h *Handler) HandleDirectEditGlobalVendorRegistration(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid global registration ID")
		return
	}
	var req directEditReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	if strings.TrimSpace(req.Reason) == "" {
		response.BadRequest(w, "Direct edit reason is mandatory", "DIRECT_EDIT_REASON_REQUIRED")
		return
	}
	if len(req.Changes) == 0 {
		response.BadRequest(w, "Changes map cannot be empty", "EMPTY_CHANGES")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.DirectEditGlobalVendorRegistration(r.Context(), id, req.Reason, req.Changes, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{
		"message": "Global registration updated successfully by admin",
	})
}

type triggerReverificationReq struct {
	FormVersion int        `json:"form_version"`
	Deadline    *time.Time `json:"deadline,omitempty"`
	Reason      string     `json:"reason"`
}

func (h *Handler) HandleTriggerGlobalFormReverification(w http.ResponseWriter, r *http.Request) {
	var req triggerReverificationReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	if req.FormVersion <= 0 {
		response.BadRequest(w, "form_version must be greater than 0")
		return
	}
	claims, _ := GetAdminClaims(r)
	count, err := h.service.TriggerGlobalFormReverification(r.Context(), req.FormVersion, req.Deadline, req.Reason, claims, r.RemoteAddr)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"message":          "Reverification triggered for affected vendors",
		"affected_vendors": count,
		"form_version":     req.FormVersion,
	})
}

// -----------------------------------------------------------------------------
// Vendor Category Suggestions Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleListCategorySuggestions(w http.ResponseWriter, r *http.Request) {
	status := r.URL.Query().Get("status")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))
	if limit <= 0 {
		limit = 20
	}

	list, total, err := h.service.ListCategorySuggestions(r.Context(), status, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items":  list,
		"total":  total,
		"limit":  limit,
		"offset": offset,
	})
}

type approveSuggReq struct {
	MainServiceID    *uuid.UUID `json:"main_service_id,omitempty"`
	ParentCategoryID *uuid.UUID `json:"parent_category_id,omitempty"`
	Name             string     `json:"name,omitempty"`
	OfferingType     string     `json:"offering_type,omitempty"`
	Notes            string     `json:"notes,omitempty"`
}

func (h *Handler) HandleApproveCategorySuggestion(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid suggestion ID")
		return
	}
	var req approveSuggReq
	if r.Body != nil {
		_ = json.NewDecoder(r.Body).Decode(&req)
	}
	opts := &database.ApproveSuggestionOptions{
		MainServiceID:    req.MainServiceID,
		ParentCategoryID: req.ParentCategoryID,
		Name:             req.Name,
		OfferingType:     req.OfferingType,
		Notes:            req.Notes,
	}
	claims, _ := GetAdminClaims(r)
	cat, err := h.service.ApproveCategorySuggestion(r.Context(), id, opts, claims, r.RemoteAddr)
	if err != nil {
		if errors.Is(err, database.ErrDuplicateCategory) {
			response.Error(w, http.StatusConflict, "DUPLICATE_CATEGORY", err.Error())
			return
		}
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, cat)
}

func (h *Handler) HandleRequestChangesCategorySuggestion(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid suggestion ID")
		return
	}
	var req rejectSuggReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	if strings.TrimSpace(req.Notes) == "" {
		response.BadRequest(w, "Feedback notes are required when requesting changes")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.RequestChangesCategorySuggestion(r.Context(), id, strings.TrimSpace(req.Notes), claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Changes requested on category suggestion"})
}

type rejectSuggReq struct {
	Notes string `json:"notes"`
}

func (h *Handler) HandleRejectCategorySuggestion(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid suggestion ID")
		return
	}
	var req rejectSuggReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.RejectCategorySuggestion(r.Context(), id, req.Notes, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Category suggestion rejected"})
}

// -----------------------------------------------------------------------------
// Notification Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleListNotifications(w http.ResponseWriter, r *http.Request) {
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))
	if limit <= 0 {
		limit = 50
	}
	list, total, err := h.service.ListNotifications(r.Context(), limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items":  list,
		"total":  total,
		"limit":  limit,
		"offset": offset,
	})
}

type createNotificationReq struct {
	Title         string `json:"title"`
	Message       string `json:"message"`
	TargetRole    string `json:"target_role"`
	IsBroadcast   bool   `json:"is_broadcast"`
	ReferenceType string `json:"reference_type,omitempty"`
}

func (h *Handler) HandleCreateNotification(w http.ResponseWriter, r *http.Request) {
	var req createNotificationReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	if strings.TrimSpace(req.Title) == "" || strings.TrimSpace(req.Message) == "" {
		response.BadRequest(w, "Title and message are required")
		return
	}
	if req.TargetRole == "" {
		req.TargetRole = "all"
	}
	claims, _ := GetAdminClaims(r)
	notif := &models.AdminNotification{
		Title:         req.Title,
		Message:       req.Message,
		TargetRole:    req.TargetRole,
		IsBroadcast:   req.IsBroadcast,
		ReferenceType: req.ReferenceType,
	}
	if err := h.service.CreateNotification(r.Context(), notif, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.Created(w, notif)
}

func (h *Handler) HandleMarkNotificationRead(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid notification ID")
		return
	}
	if err := h.service.MarkNotificationRead(r.Context(), id); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Notification marked as read"})
}

// -----------------------------------------------------------------------------
// Listing & Price Change Request Handlers
// -----------------------------------------------------------------------------

func (h *Handler) HandleListListingUpdateRequests(w http.ResponseWriter, r *http.Request) {
	status := r.URL.Query().Get("status")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))
	if limit <= 0 {
		limit = 50
	}
	list, total, err := h.service.ListListingUpdateRequests(r.Context(), status, limit, offset)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"items":  list,
		"total":  total,
		"limit":  limit,
		"offset": offset,
	})
}

func (h *Handler) HandleGetListingUpdateRequest(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid update request ID")
		return
	}
	req, err := h.service.GetListingUpdateRequest(r.Context(), id)
	if err != nil {
		if errors.Is(err, database.ErrNotFound) {
			response.NotFound(w, "Listing update request not found")
			return
		}
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, req)
}

type reviewListingUpdateReq struct {
	Status     string `json:"status"` // approved, rejected
	AdminNotes string `json:"admin_notes,omitempty"`
}

func (h *Handler) HandleReviewListingUpdateRequest(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "Invalid update request ID")
		return
	}
	var req reviewListingUpdateReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	if req.Status != "approved" && req.Status != "rejected" {
		response.BadRequest(w, "Status must be 'approved' or 'rejected'")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.ReviewListingUpdateRequest(r.Context(), id, req.Status, req.AdminNotes, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": fmt.Sprintf("Listing update request %s", req.Status)})
}

// -----------------------------------------------------------------------------
// Dynamic Service Components & Requirements (Phase 2 Handlers)
// -----------------------------------------------------------------------------

func (h *Handler) HandleListServiceComponents(w http.ResponseWriter, r *http.Request) {
	onlyActive := r.URL.Query().Get("active_only") == "true"
	comps, err := h.service.ListServiceComponents(r.Context(), onlyActive)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"items": comps})
}

func (h *Handler) HandleGetServiceComponent(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid component ID")
		return
	}
	comp, err := h.service.GetServiceComponent(r.Context(), id)
	if err != nil {
		response.NotFound(w, "Component not found")
		return
	}
	response.OK(w, comp)
}

func (h *Handler) HandleCreateServiceComponent(w http.ResponseWriter, r *http.Request) {
	var req models.CreateServiceComponentRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	comp, err := h.service.CreateServiceComponent(r.Context(), &req, claims, r.RemoteAddr)
	if err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.Created(w, comp)
}

func (h *Handler) HandleUpdateServiceComponent(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid component ID")
		return
	}
	var req models.UpdateServiceComponentRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	comp, err := h.service.UpdateServiceComponent(r.Context(), id, &req, claims, r.RemoteAddr)
	if err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.OK(w, comp)
}

func (h *Handler) HandleListComponentsForService(w http.ResponseWriter, r *http.Request) {
	serviceID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid service ID")
		return
	}
	mappings, err := h.service.ListComponentsForService(r.Context(), serviceID)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"items": mappings})
}

func (h *Handler) HandleListServicesForComponent(w http.ResponseWriter, r *http.Request) {
	componentID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid component ID")
		return
	}
	mappings, err := h.service.ListServicesForComponent(r.Context(), componentID)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"items": mappings})
}

func (h *Handler) HandleMapComponentToService(w http.ResponseWriter, r *http.Request) {
	serviceID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid service ID")
		return
	}
	var req models.MapComponentRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.MapComponentToService(r.Context(), serviceID, &req, claims, r.RemoteAddr); err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Component mapped to service successfully"})
}

func (h *Handler) HandleConfigureServiceAddons(w http.ResponseWriter, r *http.Request) {
	serviceID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid service ID")
		return
	}
	var req models.ConfigureServiceAddonsRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	mappings, err := h.service.ConfigureServiceAddons(r.Context(), serviceID, &req, claims, r.RemoteAddr)
	if err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{
		"message": "Add-on services configured successfully",
		"items":   mappings,
	})
}

func (h *Handler) HandleRemoveComponentFromService(w http.ResponseWriter, r *http.Request) {
	serviceID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid service ID")
		return
	}
	componentID, err := uuid.Parse(r.PathValue("component_id"))
	if err != nil {
		response.BadRequest(w, "Invalid component ID")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.RemoveComponentFromService(r.Context(), serviceID, componentID, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Component mapping removed successfully"})
}

func (h *Handler) HandleListRequirementFields(w http.ResponseWriter, r *http.Request) {
	componentID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid component ID")
		return
	}
	fields, err := h.service.ListRequirementFields(r.Context(), componentID)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"items": fields})
}

func (h *Handler) HandleCreateRequirementField(w http.ResponseWriter, r *http.Request) {
	componentID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid component ID")
		return
	}
	var req models.CreateRequirementFieldRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	field, err := h.service.CreateRequirementField(r.Context(), componentID, &req, claims, r.RemoteAddr)
	if err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.Created(w, field)
}

func (h *Handler) HandleUpdateRequirementField(w http.ResponseWriter, r *http.Request) {
	fieldID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid field ID")
		return
	}
	var req models.CreateRequirementFieldRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	field, err := h.service.UpdateRequirementField(r.Context(), fieldID, &req, claims, r.RemoteAddr)
	if err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.OK(w, field)
}

func (h *Handler) HandleReorderRequirementFields(w http.ResponseWriter, r *http.Request) {
	componentID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid component ID")
		return
	}
	var req models.ReorderRequirementFieldsRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.ReorderRequirementFields(r.Context(), componentID, req.FieldIDs, claims, r.RemoteAddr); err != nil {
		response.BadRequest(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Requirement fields reordered successfully"})
}

func (h *Handler) HandleDeleteRequirementField(w http.ResponseWriter, r *http.Request) {
	fieldID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid field ID")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.DeleteRequirementField(r.Context(), fieldID, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Requirement field deleted successfully"})
}

func (h *Handler) HandleGetComponentFormDefinition(w http.ResponseWriter, r *http.Request) {
	compID, err := uuid.Parse(r.PathValue("componentId"))
	if err != nil {
		response.BadRequest(w, "Invalid component UUID")
		return
	}
	form, err := h.service.GetComponentFormDefinition(r.Context(), compID)
	if err != nil {
		if errors.Is(err, database.ErrNotFound) {
			response.OK(w, models.FormDefinition{
				ID:          uuid.Nil,
				ComponentID: &compID,
				FormType:    "component_requirement",
				Title:       "Component Requirement Form",
				Status:      "draft",
				Version:     1,
				Schema:      json.RawMessage(`{"fields":[]}`),
			})
			return
		}
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, form)
}

func (h *Handler) HandleSaveComponentFormDefinition(w http.ResponseWriter, r *http.Request) {
	compID, err := uuid.Parse(r.PathValue("componentId"))
	if err != nil {
		response.BadRequest(w, "Invalid component UUID")
		return
	}
	var form models.FormDefinition
	if err := json.NewDecoder(r.Body).Decode(&form); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	form.ComponentID = &compID
	form.CategoryID = nil
	form.FormType = "component_requirement"
	if form.Status == "" {
		form.Status = "published"
	}
	if form.Version <= 0 {
		form.Version = 1
	}
	if form.Title == "" {
		form.Title = "Component Requirement Form"
	}
	claims, _ := GetAdminClaims(r)
	res, err := h.service.SaveFormDefinition(r.Context(), &form, claims, r.RemoteAddr)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, res)
}

func (h *Handler) HandleListIncidentServices(w http.ResponseWriter, r *http.Request) {
	onlyActive := r.URL.Query().Get("active_only") != "false"
	services, err := h.service.ListIncidentSupportServices(r.Context(), onlyActive)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, services)
}

func (h *Handler) HandleGetIncidentServicesForService(w http.ResponseWriter, r *http.Request) {
	serviceID, err := uuid.Parse(r.PathValue("serviceId"))
	if err != nil {
		response.BadRequest(w, "Invalid service UUID")
		return
	}
	mappings, err := h.service.GetIncidentSupportServicesForService(r.Context(), serviceID)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, mappings)
}

func (h *Handler) HandleMapIncidentServiceToService(w http.ResponseWriter, r *http.Request) {
	serviceID, err := uuid.Parse(r.PathValue("serviceId"))
	if err != nil {
		response.BadRequest(w, "Invalid service UUID")
		return
	}
	var mapping models.MainServiceIncidentMapping
	if err := json.NewDecoder(r.Body).Decode(&mapping); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	mapping.MainServiceID = serviceID
	if mapping.SuggestionTrigger == "" {
		mapping.SuggestionTrigger = "CHECKOUT"
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.MapIncidentServiceToMainService(r.Context(), &mapping, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Incident service mapped successfully"})
}

func (h *Handler) HandleRemoveIncidentServiceFromService(w http.ResponseWriter, r *http.Request) {
	serviceID, err := uuid.Parse(r.PathValue("serviceId"))
	if err != nil {
		response.BadRequest(w, "Invalid service UUID")
		return
	}
	incidentID, err := uuid.Parse(r.PathValue("incidentId"))
	if err != nil {
		response.BadRequest(w, "Invalid incident service UUID")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.RemoveIncidentServiceFromMainService(r.Context(), serviceID, incidentID, claims, r.RemoteAddr); err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]string{"message": "Incident service mapping removed successfully"})
}

func (h *Handler) HandleGetDocumentSignedURL(w http.ResponseWriter, r *http.Request) {
	vaultPath := r.URL.Query().Get("path")
	signedURL, err := h.service.GetDocumentSignedURL(r.Context(), vaultPath)
	if err != nil {
		switch {
		case errors.Is(err, storage.ErrDocumentNotFound):
			response.NotFound(w, err.Error())
		case errors.Is(err, storage.ErrStorageNotConfigured):
			response.InternalServerError(w, "Document storage service is not configured")
		default:
			response.BadRequest(w, err.Error())
		}
		return
	}
	response.OK(w, map[string]interface{}{
		"signed_url": signedURL,
		"expires_in": 120,
	})
}

// -----------------------------------------------------------------------------
// Promotional Banners & Carousel Configuration Handlers
// -----------------------------------------------------------------------------

type promotionalBannerReq struct {
	Name                  string     `json:"name"`
	ImageURL              string     `json:"image_url"`
	Title                 string     `json:"title"`
	Subtitle              string     `json:"subtitle"`
	ButtonText            string     `json:"button_text"`
	DestinationType       string     `json:"destination_type"`
	DestinationCategoryID *uuid.UUID `json:"destination_category_id"`
	DisplayOrder          int        `json:"display_order"`
	StartsAt              *time.Time `json:"starts_at"`
	EndsAt                *time.Time `json:"ends_at"`
	IsActive              *bool      `json:"is_active"`
	IsPublished           *bool      `json:"is_published"`
}

type promotionalBannerStatusReq struct {
	IsActive    *bool `json:"is_active"`
	IsPublished *bool `json:"is_published"`
}

func writeBannerServiceError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, database.ErrNotFound):
		response.NotFound(w, "Promotional banner not found")
	case errors.Is(err, ErrBannerValidation):
		response.BadRequest(w, err.Error())
	default:
		response.InternalServerError(w, err.Error())
	}
}

func (h *Handler) HandleListPromotionalBanners(w http.ResponseWriter, r *http.Request) {
	banners, err := h.service.ListPromotionalBanners(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, map[string]interface{}{"items": banners})
}

func (h *Handler) HandleGetPromotionalBanner(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid banner UUID")
		return
	}
	banner, err := h.service.GetPromotionalBanner(r.Context(), id)
	if err != nil {
		writeBannerServiceError(w, err)
		return
	}
	response.OK(w, banner)
}

func (h *Handler) HandleCreatePromotionalBanner(w http.ResponseWriter, r *http.Request) {
	var req promotionalBannerReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	isActive := true
	if req.IsActive != nil {
		isActive = *req.IsActive
	}
	isPublished := false
	if req.IsPublished != nil {
		isPublished = *req.IsPublished
	}
	banner := &models.PromotionalBanner{
		Name:                  req.Name,
		ImageURL:              req.ImageURL,
		Title:                 req.Title,
		Subtitle:              req.Subtitle,
		ButtonText:            req.ButtonText,
		DestinationType:       req.DestinationType,
		DestinationCategoryID: req.DestinationCategoryID,
		DisplayOrder:          req.DisplayOrder,
		StartsAt:              req.StartsAt,
		EndsAt:                req.EndsAt,
		IsActive:              isActive,
		IsPublished:           isPublished,
	}
	claims, _ := GetAdminClaims(r)
	created, err := h.service.CreatePromotionalBanner(r.Context(), banner, claims, r.RemoteAddr)
	if err != nil {
		writeBannerServiceError(w, err)
		return
	}
	response.Created(w, created)
}

func (h *Handler) HandleUpdatePromotionalBanner(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid banner UUID")
		return
	}
	var req promotionalBannerReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	existing, getErr := h.service.GetPromotionalBanner(r.Context(), id)
	if getErr != nil {
		writeBannerServiceError(w, getErr)
		return
	}
	isActive := existing.IsActive
	if req.IsActive != nil {
		isActive = *req.IsActive
	}
	isPublished := existing.IsPublished
	if req.IsPublished != nil {
		isPublished = *req.IsPublished
	}
	banner := &models.PromotionalBanner{
		Name:                  req.Name,
		ImageURL:              req.ImageURL,
		Title:                 req.Title,
		Subtitle:              req.Subtitle,
		ButtonText:            req.ButtonText,
		DestinationType:       req.DestinationType,
		DestinationCategoryID: req.DestinationCategoryID,
		DisplayOrder:          req.DisplayOrder,
		StartsAt:              req.StartsAt,
		EndsAt:                req.EndsAt,
		IsActive:              isActive,
		IsPublished:           isPublished,
	}
	claims, _ := GetAdminClaims(r)
	updated, err := h.service.UpdatePromotionalBanner(r.Context(), id, banner, claims, r.RemoteAddr)
	if err != nil {
		writeBannerServiceError(w, err)
		return
	}
	response.OK(w, updated)
}

func (h *Handler) HandleUpdatePromotionalBannerStatus(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid banner UUID")
		return
	}
	var req promotionalBannerStatusReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	updated, err := h.service.UpdatePromotionalBannerStatus(r.Context(), id, req.IsActive, req.IsPublished, claims, r.RemoteAddr)
	if err != nil {
		writeBannerServiceError(w, err)
		return
	}
	response.OK(w, updated)
}

func (h *Handler) HandleDeletePromotionalBanner(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid banner UUID")
		return
	}
	claims, _ := GetAdminClaims(r)
	if err := h.service.DeletePromotionalBanner(r.Context(), id, claims, r.RemoteAddr); err != nil {
		writeBannerServiceError(w, err)
		return
	}
	response.OK(w, map[string]string{"message": "Promotional banner deleted"})
}

func (h *Handler) HandleGetBannerCarouselConfig(w http.ResponseWriter, r *http.Request) {
	cfg, err := h.service.GetBannerCarouselConfig(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, cfg)
}

func (h *Handler) HandleUpdateBannerCarouselConfig(w http.ResponseWriter, r *http.Request) {
	var raw map[string]interface{}
	if err := json.NewDecoder(r.Body).Decode(&raw); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}
	claims, _ := GetAdminClaims(r)
	cfg, err := h.service.UpdateBannerCarouselConfig(r.Context(), raw, claims, r.RemoteAddr)
	if err != nil {
		writeBannerServiceError(w, err)
		return
	}
	response.OK(w, cfg)
}

type homeSectionItemReq struct {
	ID           string `json:"id"`
	CategoryID   string `json:"category_id"`
	DisplayOrder int    `json:"display_order"`
	IsActive     bool   `json:"is_active"`
}

type updateHomeSectionReq struct {
	Items []homeSectionItemReq `json:"items"`
}

func (h *Handler) HandleListHomeServiceSections(w http.ResponseWriter, r *http.Request) {
	res, err := h.service.ListHomeServiceSections(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, res)
}

func (h *Handler) HandleUpdateHomeServiceSection(w http.ResponseWriter, r *http.Request) {
	sectionType := r.PathValue("sectionType")
	var req updateHomeSectionReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid JSON payload")
		return
	}

	items := make([]*models.HomeServiceSectionItem, 0, len(req.Items))
	for i, rawItem := range req.Items {
		catID, err := uuid.Parse(strings.TrimSpace(rawItem.CategoryID))
		if err != nil {
			response.BadRequest(w, fmt.Sprintf("Invalid category_id on item %d", i))
			return
		}
		var itemID uuid.UUID
		if strings.TrimSpace(rawItem.ID) != "" {
			if parsed, err := uuid.Parse(strings.TrimSpace(rawItem.ID)); err == nil {
				itemID = parsed
			}
		}
		items = append(items, &models.HomeServiceSectionItem{
			ID:           itemID,
			SectionType:  sectionType,
			CategoryID:   catID,
			DisplayOrder: i,
			IsActive:     rawItem.IsActive,
		})
	}

	claims, _ := GetAdminClaims(r)
	saved, err := h.service.UpdateHomeServiceSection(r.Context(), sectionType, items, claims, r.RemoteAddr)
	if err != nil {
		writeBannerServiceError(w, err)
		return
	}
	response.OK(w, map[string]interface{}{
		"section_type": sectionType,
		"items":        saved,
	})
}

package database

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
)

var (
	ErrNotFound                 = errors.New("record not found")
	ErrAlreadyExists            = errors.New("record already exists")
	ErrDuplicateCategory        = errors.New("an active global category or service with this name or slug already exists")
	ErrChallengeAlreadyConsumed = errors.New("challenge already consumed, expired or locked out")
	ErrSessionAlreadyRevoked    = errors.New("session already revoked or expired")
	ErrStockVersionConflict     = errors.New("stock was modified concurrently by another operation; please refresh and retry")
	ErrNegativeStock            = errors.New("available stock cannot become negative")
	ErrInsufficientStock        = errors.New("insufficient available stock")
	ErrStockNotConfigured       = errors.New("available stock has not been configured yet for this listing")
	ErrInvalidQuantityRule      = errors.New("requested quantity violates listing MOQ, maximum, lot, or step rules")
	ErrUnauthorizedStockAccess  = errors.New("unauthorized: you cannot modify inventory for another vendor's listing")
	ErrInvalidTrackingMode      = errors.New("stock_tracking_mode is incompatible with listing_type")
	ErrRentalWindowOverlap      = errors.New("requested rental dates exceed available fleet units")
)

// InsufficientStockDetail explains an exact stock shortage for customer feedback & vendor alternatives.
type InsufficientStockDetail struct {
	ListingID    uuid.UUID `json:"listing_id"`
	ListingTitle string    `json:"listing_title"`
	RequestedQty float64   `json:"requested_qty"`
	AvailableQty float64   `json:"available_qty"`
	Unit         string    `json:"unit"`
}

// InsufficientStockError wraps ErrInsufficientStock with structured shortage metadata.
type InsufficientStockError struct {
	Detail InsufficientStockDetail
}

func (e *InsufficientStockError) Error() string {
	return fmt.Sprintf("Only %.2f %s are available for '%s' (requested %.2f)", e.Detail.AvailableQty, e.Detail.Unit, e.Detail.ListingTitle, e.Detail.RequestedQty)
}

func (e *InsufficientStockError) Unwrap() error {
	return ErrInsufficientStock
}

// AdjustListingStockParams specifies an atomic vendor or admin stock adjustment.
type AdjustListingStockParams struct {
	ListingID              uuid.UUID
	ActorID                uuid.UUID
	ActorType              string // vendor | admin
	Mode                   string // delta | set_available | config_only
	Delta                  float64
	AvailableStock         *float64
	StockTrackingMode      string
	LowStockThreshold      *float64
	ClearLowStockThreshold bool
	QuantityStep           *float64
	ExpectedVersion        *int
	Reason                 string
	IdempotencyKey         string
}

// StockReservationItem requests atomic reservation for one order line inside a transaction.
type StockReservationItem struct {
	OrderID        uuid.UUID
	MasterOrderID  *uuid.UUID
	CustomerID     uuid.UUID
	ListingID      uuid.UUID
	Quantity       float64
	RentalStartAt  *time.Time
	RentalEndAt    *time.Time
	IdempotencyKey string
	Reason         string
}

// StockReservationOutcome describes the post-reservation stock_state for an order line.
type StockReservationOutcome struct {
	ListingID          uuid.UUID
	OrderID            uuid.UUID
	StockTrackingMode  string
	StockState         string // reserved | none
	AvailableAfter     *float64
	LowStockCrossed    bool
	OutOfStockCrossed  bool
	EffectiveThreshold float64
}

// ApproveSuggestionOptions allows Admin to reassign or refine a vendor's
// service proposal before promoting it to the global Admin catalogue.
type ApproveSuggestionOptions struct {
	MainServiceID    *uuid.UUID
	ParentCategoryID *uuid.UUID
	Name             string
	OfferingType     string
	Notes            string
}

// Store defines the aggregated data store interface.
type Store interface {
	Users() UserRepository
	PendingRegistrations() PendingRegistrationRepository
	OTPChallenges() OTPChallengeRepository
	Sessions() SessionRepository
	DevTestNumbers() DevTestNumberRepository
	Admin() AdminRepository
	Vendor() VendorRepository
	Orders() OrderRepository
	Packages() PackageRepository
	Inventory() InventoryRepository
	WithTx(ctx context.Context, fn func(tx Store) error) error
	Close() error
	Ping(ctx context.Context) error
}

// UserRepository handles persistence for user accounts and customer address books.
type UserRepository interface {
	FindByID(ctx context.Context, id uuid.UUID) (*models.User, error)
	FindByPhone(ctx context.Context, phone string) (*models.User, error)
	FindByEmail(ctx context.Context, email string) (*models.User, error)
	Create(ctx context.Context, user *models.User) error
	Update(ctx context.Context, user *models.User) error

	// Customer Addresses
	ListCustomerAddresses(ctx context.Context, customerID uuid.UUID) ([]*models.CustomerAddress, error)
	GetCustomerAddress(ctx context.Context, customerID, addressID uuid.UUID) (*models.CustomerAddress, error)
	CreateCustomerAddress(ctx context.Context, addr *models.CustomerAddress) error
	UpdateCustomerAddress(ctx context.Context, addr *models.CustomerAddress) error
	DeleteCustomerAddress(ctx context.Context, customerID, addressID uuid.UUID) error
	SetDefaultCustomerAddress(ctx context.Context, customerID, addressID uuid.UUID) error
}

// PendingRegistrationRepository manages unverified registration sessions.
type PendingRegistrationRepository interface {
	CreateOrReplace(ctx context.Context, reg *models.PendingRegistration) error
	FindByTokenHash(ctx context.Context, tokenHash string) (*models.PendingRegistration, error)
	FindByMobile(ctx context.Context, mobile string) (*models.PendingRegistration, error)
	Delete(ctx context.Context, id uuid.UUID) error
}

// OTPChallengeRepository manages isolated OTP verification challenges.
type OTPChallengeRepository interface {
	Create(ctx context.Context, challenge *models.OTPChallenge) error
	FindLatestActive(ctx context.Context, purpose models.OTPPurpose, destination string) (*models.OTPChallenge, error)
	IncrementFailedAttempts(ctx context.Context, id uuid.UUID) (int, error)
	MarkConsumed(ctx context.Context, id uuid.UUID, verifiedAt time.Time) error
	Delete(ctx context.Context, id uuid.UUID) error
}

// DevTestNumberRepository handles development-only test number configurations.
type DevTestNumberRepository interface {
	FindByPhone(ctx context.Context, phone string) (*models.DevTestNumber, error)
	Set(ctx context.Context, entry *models.DevTestNumber) error
}

// SessionRepository manages refresh tokens.
type SessionRepository interface {
	Create(ctx context.Context, session *models.Session) error
	FindByTokenHash(ctx context.Context, tokenHash string) (*models.Session, error)
	Revoke(ctx context.Context, id uuid.UUID) error
	RevokeAllForUser(ctx context.Context, userID uuid.UUID) error
}

// AdminRepository provides administrative data access across all 14 modules.
type AdminRepository interface {
	// 1. Admin Authentication & RBAC
	FindAdminByID(ctx context.Context, id uuid.UUID) (*models.AdminUser, error)
	FindAdminByEmailOrPhone(ctx context.Context, identifier string) (*models.AdminUser, error)
	CreateAdmin(ctx context.Context, admin *models.AdminUser) error
	UpdateAdmin(ctx context.Context, admin *models.AdminUser) error
	ListAdmins(ctx context.Context) ([]*models.AdminUser, error)
	RecordAdminFailedLogin(ctx context.Context, id uuid.UUID, lockUntil *time.Time) error
	ResetAdminFailedLogins(ctx context.Context, id uuid.UUID) error
	CreateAdminSession(ctx context.Context, session *models.AdminSession) error
	FindAdminSessionByTokenHash(ctx context.Context, tokenHash string) (*models.AdminSession, error)
	RevokeAdminSession(ctx context.Context, id uuid.UUID) error

	// 2. Dashboard KPIs & Aggregations (Live Postgres counts only)
	GetDashboardMetrics(ctx context.Context) (*models.AdminDashboardMetrics, error)

	// 3. People Management (Unified app_users accounts)
	ListPeople(ctx context.Context, search string, limit, offset int) ([]*models.User, int64, error)
	GetPersonDetails(ctx context.Context, id uuid.UUID) (*models.User, []*models.AdminOrder, []*models.VendorApplication, []*models.ProductListing, error)
	SetPersonStatus(ctx context.Context, id uuid.UUID, isSuspended bool) error

	// 4. Vendor Applications & Global Registrations
	ListVendorApplications(ctx context.Context, status string, limit, offset int) ([]*models.VendorApplication, int64, error)
	GetVendorApplication(ctx context.Context, id uuid.UUID) (*models.VendorApplication, error)
	UpdateVendorApplication(ctx context.Context, app *models.VendorApplication) error
	DeleteVendorApplication(ctx context.Context, id uuid.UUID) error
	ListGlobalVendorRegistrations(ctx context.Context, status string, limit, offset int) ([]*models.GlobalVendorRegistration, int64, error)
	GetGlobalVendorRegistration(ctx context.Context, id uuid.UUID) (*models.GlobalVendorRegistration, error)
	ReviewGlobalVendorRegistration(ctx context.Context, id uuid.UUID, status, rejectionReason, reviewNotes string, adminID uuid.UUID) error
	SuspendGlobalVendorRegistration(ctx context.Context, id uuid.UUID, reason string, adminID uuid.UUID) error
	UnsuspendGlobalVendorRegistration(ctx context.Context, id uuid.UUID, notes string, adminID uuid.UUID) error
	RequestGlobalVendorCorrection(ctx context.Context, req *models.GlobalVendorCorrectionRequest) error
	ListGlobalVendorCorrections(ctx context.Context, registrationID uuid.UUID) ([]*models.GlobalVendorCorrectionRequest, error)
	ReviewGlobalVendorCorrection(ctx context.Context, correctionID uuid.UUID, confirmed bool, adminID uuid.UUID) error
	DirectEditGlobalVendorRegistration(ctx context.Context, registrationID uuid.UUID, reason string, changes map[string]interface{}, adminID uuid.UUID, adminName string) error
	ListGlobalVendorHistory(ctx context.Context, registrationID uuid.UUID) ([]*models.GlobalVendorRegistrationHistory, error)
	TriggerGlobalFormReverification(ctx context.Context, formVersion int, deadline *time.Time, reason string, adminID uuid.UUID) (int, error)
	ListCategorySuggestions(ctx context.Context, status string, limit, offset int) ([]*models.VendorCategorySuggestion, int64, error)
	ApproveCategorySuggestion(ctx context.Context, id uuid.UUID, opts *ApproveSuggestionOptions, adminID uuid.UUID) (*models.ServiceCategory, error)
	RequestChangesCategorySuggestion(ctx context.Context, id uuid.UUID, notes string, adminID uuid.UUID) error
	RejectCategorySuggestion(ctx context.Context, id uuid.UUID, notes string, adminID uuid.UUID) error

	// 5. Services & Categories (Unlimited depth hierarchy)
	ListCategories(ctx context.Context) ([]*models.ServiceCategory, error)
	CreateCategory(ctx context.Context, cat *models.ServiceCategory) error
	UpdateCategory(ctx context.Context, cat *models.ServiceCategory) error
	DeleteCategory(ctx context.Context, id uuid.UUID) error
	ArchiveMainService(ctx context.Context, id uuid.UUID) error
	RestoreMainService(ctx context.Context, id uuid.UUID) error
	GetCategoryDeleteImpact(ctx context.Context, id uuid.UUID) (*models.CategoryDeleteImpact, error)
	PermanentDeleteMainService(ctx context.Context, id uuid.UUID, adminID *uuid.UUID, reason string) (*models.PermanentDeleteResult, error)

	// 6. Dynamic Form Definitions
	ListFormDefinitions(ctx context.Context) ([]*models.FormDefinition, error)
	GetFormDefinition(ctx context.Context, categoryID *uuid.UUID) (*models.FormDefinition, error)
	GetComponentFormDefinition(ctx context.Context, componentID uuid.UUID) (*models.FormDefinition, error)
	SaveFormDefinition(ctx context.Context, form *models.FormDefinition) error
	UpdateFormStatus(ctx context.Context, formID uuid.UUID, status string) error

	// 7. Products & Listings
	ListListings(ctx context.Context, status string, limit, offset int) ([]*models.ProductListing, int64, error)
	GetListing(ctx context.Context, id uuid.UUID) (*models.ProductListing, error)
	CreateListing(ctx context.Context, listing *models.ProductListing) error
	UpdateListing(ctx context.Context, id uuid.UUID, listing *models.ProductListing) error
	DeleteListing(ctx context.Context, id uuid.UUID) error
	UpdateListingApproval(ctx context.Context, id uuid.UUID, status string) error
	UpdateListingApprovalWithNotes(ctx context.Context, id uuid.UUID, status, notes string) error
	UpdateListingActiveStatus(ctx context.Context, id uuid.UUID, isActive bool) error
	AddListingImage(ctx context.Context, id uuid.UUID, imageURL string) error
	RemoveListingImage(ctx context.Context, id uuid.UUID, imageURL string) error
	ReorderListingImages(ctx context.Context, id uuid.UUID, images []string) error

	// 8. Bookings & Orders
	ListOrders(ctx context.Context, status string, search string, limit, offset int) ([]*models.AdminOrder, int64, error)
	GetOrder(ctx context.Context, id uuid.UUID) (*models.AdminOrder, error)
	UpdateOrderDispute(ctx context.Context, id uuid.UUID, resolution string, adminID uuid.UUID) error

	// 9. Requests & Quotations
	ListQuotationRequests(ctx context.Context, status string, limit, offset int) ([]*models.QuotationRequest, int64, error)
	GetQuotationRequest(ctx context.Context, id uuid.UUID) (*models.QuotationRequest, error)

	// 10. Payments & Commission
	ListPayments(ctx context.Context, paymentType, status string, limit, offset int) ([]*models.PaymentRecord, int64, error)
	ListCommissionRules(ctx context.Context) ([]*models.CommissionRule, error)
	SetCommissionRule(ctx context.Context, rule *models.CommissionRule) error

	// 11. Audit Logs
	CreateAuditLog(ctx context.Context, log *models.AuditLog) error
	ListAuditLogs(ctx context.Context, entityType, action string, limit, offset int) ([]*models.AuditLog, int64, error)

	// 12. Settings
	GetSettings(ctx context.Context) (map[string]interface{}, error)
	UpdateSetting(ctx context.Context, key string, val interface{}, adminID uuid.UUID) error

	// 13. Notifications
	ListNotifications(ctx context.Context, limit, offset int) ([]*models.AdminNotification, int64, error)
	CreateNotification(ctx context.Context, notif *models.AdminNotification) error
	MarkNotificationRead(ctx context.Context, id uuid.UUID) error

	// 14. Listing & Price Change Requests
	ListListingUpdateRequests(ctx context.Context, status string, limit, offset int) ([]*models.ListingUpdateRequest, int64, error)
	GetListingUpdateRequest(ctx context.Context, id uuid.UUID) (*models.ListingUpdateRequest, error)
	ReviewListingUpdateRequest(ctx context.Context, id uuid.UUID, status, adminNotes string, adminID uuid.UUID) error

	// 15. Promotional Banners
	ListPromotionalBanners(ctx context.Context, includeInactive bool) ([]*models.PromotionalBanner, error)
	GetPromotionalBanner(ctx context.Context, id uuid.UUID) (*models.PromotionalBanner, error)
	CreatePromotionalBanner(ctx context.Context, banner *models.PromotionalBanner) error
	UpdatePromotionalBanner(ctx context.Context, banner *models.PromotionalBanner) error
	SoftDeletePromotionalBanner(ctx context.Context, id uuid.UUID, adminID *uuid.UUID) error
	CountActiveImageURLReferences(ctx context.Context, imageURL string, excludeBannerID *uuid.UUID) (int64, error)

	// 16. Home Service Sections (Our Services & Popular Services)
	ListHomeServiceSections(ctx context.Context, sectionType string) ([]*models.HomeServiceSectionItem, error)
	ReplaceHomeServiceSection(ctx context.Context, sectionType string, items []*models.HomeServiceSectionItem) error
}

// VendorCategoryReorderItem defines sort_order update for one vendor-owned group.
type VendorCategoryReorderItem struct {
	ID        uuid.UUID
	SortOrder int
}

// VendorRepository provides vendor-facing data access for onboarding and service applications.
type VendorRepository interface {
	GetGlobalVendorRegistration(ctx context.Context, userID uuid.UUID) (*models.GlobalVendorRegistration, error)
	SaveGlobalVendorDraft(ctx context.Context, reg *models.GlobalVendorRegistration) error
	SubmitGlobalVendorRegistration(ctx context.Context, reg *models.GlobalVendorRegistration) error
	GetGlobalVendorForm(ctx context.Context) (*models.FormDefinition, error)
	ListAvailableMainServices(ctx context.Context) ([]*models.ServiceCategory, error)
	GetServiceCategoryByID(ctx context.Context, id uuid.UUID) (*models.ServiceCategory, error)
	GetServiceForm(ctx context.Context, serviceID uuid.UUID) (*models.FormDefinition, error)
	CreateServiceApplication(ctx context.Context, app *models.VendorApplication) error
	ListVendorServiceApplications(ctx context.Context, userID uuid.UUID) ([]*models.VendorApplication, error)
	GetVendorServiceApplication(ctx context.Context, userID uuid.UUID, serviceID uuid.UUID) (*models.VendorApplication, error)
	CreateCategorySuggestion(ctx context.Context, sugg *models.VendorCategorySuggestion) error
	ListVendorCategorySuggestions(ctx context.Context, applicationID uuid.UUID) ([]*models.VendorCategorySuggestion, error)
	GetRootServiceAncestor(ctx context.Context, categoryID uuid.UUID) (uuid.UUID, error)
	IsCategoryChainActive(ctx context.Context, categoryID uuid.UUID) (bool, error)
	CreateListing(ctx context.Context, listing *models.ProductListing) error
	ListVendorListings(ctx context.Context, vendorID uuid.UUID) ([]*models.ProductListing, error)
	GetListing(ctx context.Context, listingID uuid.UUID) (*models.ProductListing, error)
	ListVendorCategories(ctx context.Context, vendorID uuid.UUID, mainServiceID *uuid.UUID) ([]*models.VendorCategory, error)
	ListPublicVendorCategories(ctx context.Context, vendorID uuid.UUID) ([]*models.VendorCategory, error)
	GetVendorCategoryByID(ctx context.Context, id uuid.UUID) (*models.VendorCategory, error)
	CreateVendorCategory(ctx context.Context, cat *models.VendorCategory) error
	UpdateVendorCategory(ctx context.Context, cat *models.VendorCategory) error
	ReorderVendorCategories(ctx context.Context, vendorID uuid.UUID, items []VendorCategoryReorderItem) error
	CountVendorCategoryChildren(ctx context.Context, categoryID uuid.UUID) (int, error)
	DeleteVendorCategory(ctx context.Context, vendorID, categoryID uuid.UUID) error
	AssignListingVendorCategory(ctx context.Context, vendorID, listingID uuid.UUID, vendorCategoryID *uuid.UUID) error
	CreateListingUpdateRequest(ctx context.Context, req *models.ListingUpdateRequest) error
	ListVendorListingUpdateRequests(ctx context.Context, vendorID uuid.UUID) ([]*models.ListingUpdateRequest, error)
	ListVendorNotifications(ctx context.Context, userID uuid.UUID) ([]*models.VendorNotification, error)
	CreateNotification(ctx context.Context, n *models.VendorNotification) error
	MarkVendorNotificationRead(ctx context.Context, userID, notificationID uuid.UUID) error
	MarkAllVendorNotificationsRead(ctx context.Context, userID uuid.UUID) error
	ListPendingCorrectionsForVendor(ctx context.Context, userID uuid.UUID) ([]*models.GlobalVendorCorrectionRequest, error)
	SubmitVendorCorrections(ctx context.Context, userID uuid.UUID, corrections map[string]interface{}) error
	ResubmitGlobalRegistration(ctx context.Context, userID uuid.UUID, reg *models.GlobalVendorRegistration) error
	UpdateVendorBusinessLocation(ctx context.Context, userID uuid.UUID, businessAddress json.RawMessage, operatingLocations []string) (*models.GlobalVendorRegistration, error)
}

func mergeVendorLocationFormData(existingFormData, businessAddress json.RawMessage, operatingLocations []string) json.RawMessage {
	var formMap map[string]interface{}
	if len(existingFormData) > 0 {
		_ = json.Unmarshal(existingFormData, &formMap)
	}
	if formMap == nil {
		formMap = make(map[string]interface{})
	}
	var addrMap map[string]interface{}
	if len(businessAddress) > 0 {
		_ = json.Unmarshal(businessAddress, &addrMap)
	}
	if addrMap != nil {
		formMap["business_address"] = addrMap
		formMap["operating_address"] = addrMap
		if v, ok := addrMap["latitude"]; ok {
			formMap["latitude"] = v
		}
		if v, ok := addrMap["longitude"]; ok {
			formMap["longitude"] = v
		}
		if v, ok := addrMap["coverage_radius_km"]; ok {
			formMap["coverage_radius_km"] = v
		}
	}
	if len(operatingLocations) > 0 {
		formMap["operating_locations"] = operatingLocations
	}
	merged, err := json.Marshal(formMap)
	if err != nil {
		return existingFormData
	}
	return merged
}

// OrderRepository handles commercial product orders, service bookings, and append-only status trails.
type OrderRepository interface {
	CreateProductOrder(ctx context.Context, order *models.AdminOrder) error
	CreateServiceBooking(ctx context.Context, order *models.AdminOrder, booking *models.ServiceBooking) error
	GetOrder(ctx context.Context, orderID uuid.UUID) (*models.AdminOrder, *models.ServiceBooking, error)
	ListCustomerOrders(ctx context.Context, customerID uuid.UUID) ([]*models.AdminOrder, error)
	ListVendorIncomingOrders(ctx context.Context, vendorID uuid.UUID) ([]*models.AdminOrder, error)
	TransitionOrderStatus(ctx context.Context, orderID uuid.UUID, fromStatus, toStatus string, actorType string, actorID *uuid.UUID, reason string) error
	TransitionBookingStatus(ctx context.Context, bookingID uuid.UUID, fromStatus, toStatus string, actorType string, actorID *uuid.UUID, reason string) error
	RescheduleBooking(ctx context.Context, bookingID uuid.UUID, newDate string, newStart, newEnd time.Time, timezone string, actorType string, actorID *uuid.UUID, reason string) error
	GetStatusHistory(ctx context.Context, orderID uuid.UUID) ([]*models.OrderStatusHistory, error)
	UpdateOrderDeliveryAddress(ctx context.Context, orderID uuid.UUID, newDetails json.RawMessage, newBookingAddress json.RawMessage) error
	ReplaceOrderVendor(ctx context.Context, orderID, newVendorID, newListingID uuid.UUID, newTotalAmount float64, newStatus string, newDetails json.RawMessage) error
	ListSubOrdersByMasterOrderID(ctx context.Context, masterOrderID uuid.UUID) ([]*models.AdminOrder, error)
	ListExpiredReservedOrders(ctx context.Context, now time.Time) ([]*models.AdminOrder, error)
}

// PackageRepository handles persistence for reusable components, dynamic schemas,
// offerings, multi-vendor master orders, dynamic stage instances, trips, and additional requests.
type PackageRepository interface {
	// Service Components
	CreateServiceComponent(ctx context.Context, comp *models.ServiceComponent) error
	GetServiceComponent(ctx context.Context, id uuid.UUID) (*models.ServiceComponent, error)
	GetServiceComponentByKey(ctx context.Context, key string) (*models.ServiceComponent, error)
	ListServiceComponents(ctx context.Context, onlyActive bool) ([]*models.ServiceComponent, error)
	UpdateServiceComponent(ctx context.Context, comp *models.ServiceComponent) error
	DeleteServiceComponent(ctx context.Context, id uuid.UUID) (bool, error)

	// Component Mappings
	MapComponentToService(ctx context.Context, mapping *models.ServiceComponentMapping) error
	ListComponentsForService(ctx context.Context, serviceID uuid.UUID) ([]*models.ServiceComponentMapping, error)
	ListServicesForComponent(ctx context.Context, componentID uuid.UUID) ([]map[string]interface{}, error)
	RemoveComponentFromService(ctx context.Context, serviceID, componentID uuid.UUID) error

	// Requirement Fields
	CreateRequirementField(ctx context.Context, field *models.ComponentRequirementField) error
	ListRequirementFields(ctx context.Context, componentID uuid.UUID) ([]*models.ComponentRequirementField, error)
	UpdateRequirementField(ctx context.Context, field *models.ComponentRequirementField) error
	ReorderRequirementFields(ctx context.Context, componentID uuid.UUID, fieldIDs []uuid.UUID) error
	DeleteRequirementField(ctx context.Context, id uuid.UUID) error

	// Vendor Listing Components
	SaveVendorListingComponent(ctx context.Context, vlc *models.VendorListingComponent) error
	ListComponentsForListing(ctx context.Context, listingID uuid.UUID) ([]*models.VendorListingComponent, error)

	// Listing Variations (Amazon-style)
	SaveListingVariations(ctx context.Context, listingID uuid.UUID, variations []*models.ListingVariation) ([]*models.ListingVariation, error)
	ListVariationsForListing(ctx context.Context, listingID uuid.UUID) ([]*models.ListingVariation, error)
	ListVariationsForListings(ctx context.Context, listingIDs []uuid.UUID) (map[uuid.UUID][]*models.ListingVariation, error)
	GetListingVariation(ctx context.Context, variationID uuid.UUID) (*models.ListingVariation, error)

	// Master Orders
	CreateMasterOrder(ctx context.Context, mo *models.MasterOrder) error
	GetMasterOrder(ctx context.Context, id uuid.UUID) (*models.MasterOrder, error)
	FindMasterOrderByIdempotencyKey(ctx context.Context, customerID uuid.UUID, idempotencyKey string) (*models.MasterOrder, error)
	UpdateMasterOrderPaymentStatus(ctx context.Context, masterOrderID uuid.UUID, status, paymentReference string) error
	ListCustomerMasterOrders(ctx context.Context, customerID uuid.UUID) ([]*models.MasterOrder, error)

	// Order Selected Components
	SaveOrderSelectedComponents(ctx context.Context, orderID uuid.UUID, components []*models.OrderSelectedComponent) error
	ListOrderSelectedComponents(ctx context.Context, orderID uuid.UUID) ([]*models.OrderSelectedComponent, error)
	UpdateOrderComponentFulfillment(ctx context.Context, orderID, componentID uuid.UUID, details json.RawMessage, submittedBy uuid.UUID) (*models.OrderSelectedComponent, error)

	// Order Dynamic Stages
	CreateOrderStageInstances(ctx context.Context, stages []*models.OrderStageInstance) error
	ListOrderStageInstances(ctx context.Context, orderID uuid.UUID) ([]*models.OrderStageInstance, error)
	UpdateOrderStageStatus(ctx context.Context, stageID uuid.UUID, status string, completedBy *uuid.UUID, metadata json.RawMessage) error

	// Fulfillment Trips
	CreateFulfillmentTrip(ctx context.Context, trip *models.OrderFulfillmentTrip) error
	GetFulfillmentTrip(ctx context.Context, tripID uuid.UUID) (*models.OrderFulfillmentTrip, error)
	ListFulfillmentTrips(ctx context.Context, orderID uuid.UUID) ([]*models.OrderFulfillmentTrip, error)
	UpdateFulfillmentTripStatus(ctx context.Context, tripID uuid.UUID, status string, proofPhotos json.RawMessage) error

	// Additional Requests (Foundations for Phase 6)
	CreateAdditionalRequest(ctx context.Context, req *models.OrderAdditionalRequest) error
	GetAdditionalRequest(ctx context.Context, reqID uuid.UUID) (*models.OrderAdditionalRequest, error)
	ListAdditionalRequests(ctx context.Context, orderID uuid.UUID) ([]*models.OrderAdditionalRequest, error)
	UpdateAdditionalRequestStatus(ctx context.Context, reqID uuid.UUID, status string, resolutionMode string, fee float64, auxiliaryVendorID *uuid.UUID) error

	// Incident Support Services (Catalog & Main Service Mappings)
	ListIncidentSupportServices(ctx context.Context, onlyActive bool) ([]*models.IncidentSupportService, error)
	GetIncidentSupportServicesForService(ctx context.Context, serviceID uuid.UUID) ([]*models.MainServiceIncidentMapping, error)
	MapIncidentServiceToMainService(ctx context.Context, mapping *models.MainServiceIncidentMapping) error
	RemoveIncidentServiceFromMainService(ctx context.Context, mainServiceID, incidentServiceID uuid.UUID) error
}

// InventoryRepository handles the immutable inventory ledger, atomic stock
// adjustments/reservations/restorations, rental concurrency locks, and audits.
type InventoryRepository interface {
	AppendLedgerEntry(ctx context.Context, entry *models.InventoryLedgerEntry) error
	ListLedgerEntries(ctx context.Context, listingID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error)
	ListVendorLedgerEntries(ctx context.Context, vendorID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error)
	AuditInventoryData(ctx context.Context) (*models.InventoryDataAuditReport, error)

	AdjustListingStock(ctx context.Context, params AdjustListingStockParams) (*models.ProductListing, error)
	ReserveOrderStock(ctx context.Context, items []StockReservationItem) ([]StockReservationOutcome, error)
	CommitOrderStock(ctx context.Context, orderID uuid.UUID, actorType string, actorID *uuid.UUID, idempotencyKey string) error
	RestoreOrderStock(ctx context.Context, orderID uuid.UUID, actorType string, actorID *uuid.UUID, reason, changeType, idempotencyKey string) (bool, error)
	GetRentalReservedUnits(ctx context.Context, listingID uuid.UUID, startAt, endAt time.Time) (float64, error)
	CountBookingSlotUsage(ctx context.Context, listingID, vendorID uuid.UUID, serviceDate string, startAt, endAt time.Time) (slotCount int, dailyCount int, err error)
	GetSystemSettingJSON(ctx context.Context, key string) (json.RawMessage, error)
}

// ResolveActiveComponentsForCategory returns components mapped to the category or
// its root Main Service, excluding any components disabled in category booking_rules.
func ResolveActiveComponentsForCategory(ctx context.Context, store Store, categoryID uuid.UUID) ([]*models.ServiceComponentMapping, error) {
	if store == nil || categoryID == uuid.Nil {
		return nil, nil
	}

	excluded := make(map[string]bool)
	var chainIDs []uuid.UUID
	visited := make(map[uuid.UUID]bool)
	currID := categoryID

	for i := 0; i < 16 && currID != uuid.Nil && !visited[currID]; i++ {
		visited[currID] = true
		chainIDs = append(chainIDs, currID)

		cat, err := store.Vendor().GetServiceCategoryByID(ctx, currID)
		if err != nil || cat == nil {
			break
		}
		if len(cat.BookingRules) > 0 {
			var rules map[string]interface{}
			if err := json.Unmarshal(cat.BookingRules, &rules); err == nil && rules != nil {
				if rawExcl, ok := rules["excluded_component_ids"].([]interface{}); ok {
					for _, v := range rawExcl {
						if s := strings.TrimSpace(fmt.Sprint(v)); s != "" {
							excluded[s] = true
						}
					}
				}
				if rawComps, ok := rules["service_components"].([]interface{}); ok {
					for _, raw := range rawComps {
						if m, ok := raw.(map[string]interface{}); ok {
							if enabled, has := m["is_enabled"].(bool); has && !enabled {
								if cid := strings.TrimSpace(fmt.Sprint(m["component_id"])); cid != "" {
									excluded[cid] = true
								}
							}
						}
					}
				}
			}
		}
		if cat.ParentID == nil || *cat.ParentID == uuid.Nil {
			break
		}
		currID = *cat.ParentID
	}

	mappings, err := store.Packages().ListComponentsForService(ctx, categoryID)
	if err != nil {
		return nil, err
	}
	if len(mappings) == 0 && len(chainIDs) > 1 {
		for _, ancID := range chainIDs[1:] {
			ancMappings, ancErr := store.Packages().ListComponentsForService(ctx, ancID)
			if ancErr == nil && len(ancMappings) > 0 {
				mappings = ancMappings
				break
			}
		}
	}

	if len(excluded) == 0 {
		return mappings, nil
	}
	filtered := make([]*models.ServiceComponentMapping, 0, len(mappings))
	for _, m := range mappings {
		if m != nil && !excluded[m.ComponentID.String()] {
			filtered = append(filtered, m)
		}
	}
	return filtered, nil
}

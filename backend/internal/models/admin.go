package models

import (
	"encoding/json"
	"time"

	"github.com/golang-jwt/jwt/v5"
	"github.com/google/uuid"
)

// AdminRole represents authorization tiers for administrative access.
type AdminRole string

const (
	AdminRoleSuper      AdminRole = "super_admin"
	AdminRoleOperations AdminRole = "operations_admin"
	AdminRoleFinance    AdminRole = "finance_admin"
)

// AdminUser represents a platform administrator.
type AdminUser struct {
	ID                  uuid.UUID  `json:"id"`
	Email               string     `json:"email"`
	Phone               string     `json:"phone"`
	PasswordHash        string     `json:"-"`
	FullName            string     `json:"full_name"`
	Role                AdminRole  `json:"role"`
	IsActive            bool       `json:"is_active"`
	FailedLoginAttempts int        `json:"failed_login_attempts"`
	LockedUntil         *time.Time `json:"locked_until,omitempty"`
	LastLoginAt         *time.Time `json:"last_login_at,omitempty"`
	CreatedAt           time.Time  `json:"created_at"`
	UpdatedAt           time.Time  `json:"updated_at"`
}

// AdminSession represents a refresh token session for an admin.
type AdminSession struct {
	ID        uuid.UUID  `json:"id"`
	AdminID   uuid.UUID  `json:"admin_id"`
	TokenHash string     `json:"-"`
	ExpiresAt time.Time  `json:"expires_at"`
	CreatedAt time.Time  `json:"created_at"`
	RevokedAt *time.Time `json:"revoked_at,omitempty"`
}

// AdminClaims defines JWT claims for administrators.
type AdminClaims struct {
	AdminID  string    `json:"sub"`
	Email    string    `json:"email"`
	Phone    string    `json:"phone"`
	FullName string    `json:"full_name"`
	Role     AdminRole `json:"role"`
	jwt.RegisteredClaims
}

// AuditLog tracks every administrative change.
type AuditLog struct {
	ID         uuid.UUID       `json:"id"`
	AdminID    *uuid.UUID      `json:"admin_id,omitempty"`
	AdminName  string          `json:"admin_name"`
	AdminRole  string          `json:"admin_role"`
	Action     string          `json:"action"`
	EntityType string          `json:"entity_type"`
	EntityID   string          `json:"entity_id"`
	OldValues  json.RawMessage `json:"old_values,omitempty"`
	NewValues  json.RawMessage `json:"new_values,omitempty"`
	IPAddress  string          `json:"ip_address,omitempty"`
	CreatedAt  time.Time       `json:"created_at"`
}

// ServiceCategory represents a hierarchical service or product category.
type ServiceCategory struct {
	ID                    uuid.UUID          `json:"id"`
	ParentID              *uuid.UUID         `json:"parent_id,omitempty"`
	Name                  string             `json:"name"`
	Slug                  string             `json:"slug"`
	Description           string             `json:"description,omitempty"`
	IconURL               string             `json:"icon_url,omitempty"`
	IsActive              bool               `json:"is_active"`
	SortOrder             int                `json:"sort_order"`
	CategoryType          string             `json:"category_type"`
	PermittedListingTypes []string           `json:"permitted_listing_types"`
	AllowListings         bool               `json:"allow_listings"`
	BookingRules          json.RawMessage    `json:"booking_rules,omitempty"`
	ArchivedAt            *time.Time         `json:"archived_at,omitempty"`
	DeletedAt             *time.Time         `json:"deleted_at,omitempty"`
	DeletedBy             *uuid.UUID         `json:"deleted_by,omitempty"`
	DeletionReason        string             `json:"deletion_reason,omitempty"`
	Children              []*ServiceCategory `json:"children,omitempty"`
	CreatedAt             time.Time          `json:"created_at"`
	UpdatedAt             time.Time          `json:"updated_at"`
}

type CategoryDeleteImpact struct {
	CategoryID          uuid.UUID `json:"category_id"`
	CategoryName        string    `json:"category_name"`
	SubcategoriesCount  int       `json:"subcategories_count"`
	PredefinedCount     int       `json:"predefined_services_count"`
	ComponentMappings   int       `json:"component_mappings_count"`
	FormDefinitions     int       `json:"form_definitions_count"`
	PricingCommission   int       `json:"pricing_commission_count"`
	VendorListingsCount int       `json:"vendor_listings_count"`
	VendorAppsCount     int       `json:"vendor_applications_count"`
	SuggestionsCount    int       `json:"suggestions_count"`
	QuotationReqCount   int       `json:"quotation_requests_count"`
	DisputeTicketsCount int       `json:"dispute_tickets_count"`
	OrdersCount         int       `json:"orders_count"`
	BookingsCount       int       `json:"bookings_count"`
	PaymentRecordsCount int       `json:"payment_records_count"`
	HasBusinessRecords  bool      `json:"has_business_records"`
	DeletionMode        string    `json:"deletion_mode"` // "physical" or "soft_delete"
}

type PermanentDeleteCategoryRequest struct {
	Reason      string `json:"reason"`
	ConfirmName string `json:"confirm_name"`
}

type PermanentDeleteResult struct {
	CategoryID         uuid.UUID             `json:"category_id"`
	CategoryName       string                `json:"category_name"`
	Mode               string                `json:"mode"` // "physical" or "soft_delete"
	Impact             *CategoryDeleteImpact `json:"impact"`
	ExclusiveImageURLs []string              `json:"-"`
}

// ExplicitBackwardCompatibleListingTypes maps legacy category_type values to explicit permitted_listing_types
// when a category has not yet configured permitted_listing_types explicitly.
func ExplicitBackwardCompatibleListingTypes(categoryType string) []string {
	switch categoryType {
	case "container", "category_only":
		return []string{}
	case "bookable_service", "appointment_booking":
		return []string{"appointment_booking"}
	case "direct_enquiry", "custom_quote":
		return []string{"direct_enquiry"}
	case "rental":
		return []string{"rental"}
	case "product_installation":
		return []string{"product_installation"}
	case "hybrid":
		return []string{"product_installation", "direct_order", "appointment_booking"}
	case "direct_order", "product_category":
		return []string{"direct_order"}
	default:
		return []string{}
	}
}

// FormDefinition defines dynamic application forms for global vendor onboarding or service qualification.
type FormDefinition struct {
	ID            uuid.UUID       `json:"id"`
	CategoryID    *uuid.UUID      `json:"category_id,omitempty"`
	CategoryName  string          `json:"category_name,omitempty"`
	ComponentID   *uuid.UUID      `json:"component_id,omitempty"`
	ComponentName string          `json:"component_name,omitempty"`
	FormType      string          `json:"form_type"` // global_vendor_registration, service_qualification, component_requirement
	Title         string          `json:"title"`
	Description   string          `json:"description,omitempty"`
	Status        string          `json:"status"` // draft, published, archived
	Version       int             `json:"version"`
	Schema        json.RawMessage `json:"schema"`
	CreatedBy     *uuid.UUID      `json:"created_by,omitempty"`
	CreatedAt     time.Time       `json:"created_at"`
	UpdatedAt     time.Time       `json:"updated_at"`
}

// VendorApplication represents a vendor's registration and verification review.
type VendorApplication struct {
	ID                   uuid.UUID       `json:"id"`
	UserID               uuid.UUID       `json:"user_id"`
	UserFullName         string          `json:"user_full_name,omitempty"`
	UserPhone            string          `json:"user_phone,omitempty"`
	UserEmail            string          `json:"user_email,omitempty"`
	GlobalRegistrationID *uuid.UUID      `json:"global_registration_id,omitempty"`
	CategoryID           *uuid.UUID      `json:"category_id,omitempty"`
	CategoryName         string          `json:"category_name,omitempty"`
	BusinessName         string          `json:"business_name"`
	BusinessType         string          `json:"business_type,omitempty"`
	FormVersion          int             `json:"form_version"`
	Status               string          `json:"status"` // pending, under_review, approved, rejected, info_requested, archived
	SubmittedData        json.RawMessage `json:"submitted_data"`
	Documents            json.RawMessage `json:"documents"`
	RejectionReason      string          `json:"rejection_reason,omitempty"`
	InfoRequestNotes     string          `json:"info_request_notes,omitempty"`
	ReviewedBy           *uuid.UUID      `json:"reviewed_by,omitempty"`
	ReviewedAt           *time.Time      `json:"reviewed_at,omitempty"`
	CreatedAt            time.Time       `json:"created_at"`
	UpdatedAt            time.Time       `json:"updated_at"`
}

// GlobalVendorRegistration represents Stage 1 verified vendor legal & business identity.
type GlobalVendorRegistration struct {
	ID                      uuid.UUID       `json:"id"`
	UserID                  uuid.UUID       `json:"user_id"`
	UserFullName            string          `json:"user_full_name,omitempty"`
	UserPhone               string          `json:"user_phone,omitempty"`
	UserEmail               string          `json:"user_email,omitempty"`
	LegalName               string          `json:"legal_name"`
	BusinessName            string          `json:"business_name"`
	BusinessType            string          `json:"business_type"`
	BusinessAddress         json.RawMessage `json:"business_address"`
	OperatingLocations      []string        `json:"operating_locations"`
	ContactPhone            string          `json:"contact_phone"`
	ContactEmail            string          `json:"contact_email,omitempty"`
	PANNumber               string          `json:"pan_number,omitempty"`
	GSTNumber               string          `json:"gst_number,omitempty"`
	AadhaarLast4            string          `json:"aadhaar_last4,omitempty"`
	Documents               json.RawMessage `json:"documents"`
	FormData                json.RawMessage `json:"form_data,omitempty"`
	FormVersion             int             `json:"form_version,omitempty"`
	Status                  string          `json:"status"` // draft, legacy_pending_review, submitted, under_review, additional_info_required, approved, rejected, suspended, correction_requested, correction_submitted, reverification_required
	RejectionReason         string          `json:"rejection_reason,omitempty"`
	ReviewNotes             string          `json:"review_notes,omitempty"`
	ReviewedBy              *uuid.UUID      `json:"reviewed_by,omitempty"`
	ReviewedAt              *time.Time      `json:"reviewed_at,omitempty"`
	SubmittedAt             *time.Time      `json:"submitted_at,omitempty"`
	SuspendedAt             *time.Time      `json:"suspended_at,omitempty"`
	UnsuspendedAt           *time.Time      `json:"unsuspended_at,omitempty"`
	ReverifiedAt            *time.Time      `json:"reverified_at,omitempty"`
	CorrectionNotes         string          `json:"correction_notes,omitempty"`
	LastApprovedFormVersion int             `json:"last_approved_form_version,omitempty"`
	CreatedAt               time.Time       `json:"created_at"`
	UpdatedAt               time.Time       `json:"updated_at"`
}

// GlobalVendorRegistrationHistory tracks all status transitions, rejections, suspensions, edits, and resubmissions.
type GlobalVendorRegistrationHistory struct {
	ID               uuid.UUID       `json:"id"`
	RegistrationID   uuid.UUID       `json:"registration_id"`
	UserID           uuid.UUID       `json:"user_id"`
	Action           string          `json:"action"` // submitted, approved, rejected, suspended, unsuspended, correction_requested, correction_submitted, admin_direct_edit, reverification_required
	PreviousStatus   string          `json:"previous_status,omitempty"`
	NewStatus        string          `json:"new_status"`
	Reason           string          `json:"reason,omitempty"`
	Notes            string          `json:"notes,omitempty"`
	FormVersion      int             `json:"form_version"`
	FormDataSnapshot json.RawMessage `json:"form_data_snapshot"`
	ChangedFields    json.RawMessage `json:"changed_fields,omitempty"`
	ActorType        string          `json:"actor_type"` // admin, vendor, system
	ActorID          *uuid.UUID      `json:"actor_id,omitempty"`
	ActorName        string          `json:"actor_name,omitempty"`
	CreatedAt        time.Time       `json:"created_at"`
}

// GlobalVendorCorrectionRequest represents a field-level correction flagged by Admin.
type GlobalVendorCorrectionRequest struct {
	ID             uuid.UUID       `json:"id"`
	RegistrationID uuid.UUID       `json:"registration_id"`
	UserID         uuid.UUID       `json:"user_id"`
	AdminID        uuid.UUID       `json:"admin_id"`
	FieldID        string          `json:"field_id"`
	FieldLabel     string          `json:"field_label"`
	Reason         string          `json:"reason"`
	Status         string          `json:"status"` // pending, submitted, confirmed, rejected
	PreviousValue  json.RawMessage `json:"previous_value,omitempty"`
	ProposedValue  json.RawMessage `json:"proposed_value,omitempty"`
	ReviewedAt     *time.Time      `json:"reviewed_at,omitempty"`
	CreatedAt      time.Time       `json:"created_at"`
	UpdatedAt      time.Time       `json:"updated_at"`
}

// GlobalVendorAdminEdit records direct Admin edits on vendor registration.
type GlobalVendorAdminEdit struct {
	ID             uuid.UUID       `json:"id"`
	RegistrationID uuid.UUID       `json:"registration_id"`
	AdminID        uuid.UUID       `json:"admin_id"`
	AdminName      string          `json:"admin_name,omitempty"`
	Reason         string          `json:"reason"`
	Changes        json.RawMessage `json:"changes"`
	CreatedAt      time.Time       `json:"created_at"`
}

// VendorNotification represents persistent in-app notifications for vendors.
type VendorNotification struct {
	ID               uuid.UUID       `json:"id"`
	UserID           uuid.UUID       `json:"user_id"`
	NotificationType string          `json:"notification_type"`
	Title            string          `json:"title"`
	Message          string          `json:"message"`
	Metadata         json.RawMessage `json:"metadata,omitempty"`
	IsRead           bool            `json:"is_read"`
	ActionType       string          `json:"action_type,omitempty"`
	Category         string          `json:"category,omitempty"`
	CreatedAt        time.Time       `json:"created_at"`
	ReadAt           *time.Time      `json:"read_at,omitempty"`
}

// NotificationSummary provides unread notification counts grouped by classification.
type NotificationSummary struct {
	TotalUnread    int `json:"total_unread"`
	CustomerUnread int `json:"customer_unread"`
	VendorUnread   int `json:"vendor_unread"`
	AccountUnread  int `json:"account_unread"`
}

// VendorCategorySuggestion represents a subcategory suggested by a vendor during service application.
type VendorCategorySuggestion struct {
	ID                 uuid.UUID  `json:"id"`
	ApplicationID      uuid.UUID  `json:"application_id"`
	MainServiceID      uuid.UUID  `json:"main_service_id"`
	MainServiceName    string     `json:"main_service_name,omitempty"`
	ParentCategoryID   *uuid.UUID `json:"parent_category_id,omitempty"`
	ParentCategoryName string     `json:"parent_category_name,omitempty"`
	Name               string     `json:"name"`
	Slug               string     `json:"slug"`
	Description        string     `json:"description,omitempty"`
	OfferingType       string     `json:"offering_type"`
	Status             string     `json:"status"` // pending, approved, rejected
	AdminNotes         string     `json:"admin_notes,omitempty"`
	PromotedCategoryID *uuid.UUID `json:"promoted_category_id,omitempty"`
	ReviewedBy         *uuid.UUID `json:"reviewed_by,omitempty"`
	ReviewedAt         *time.Time `json:"reviewed_at,omitempty"`
	CreatedAt          time.Time  `json:"created_at"`
	UpdatedAt          time.Time  `json:"updated_at"`
}

// VendorCategory represents a vendor-owned organizational group/subcategory scoped to
// one vendor and one approved root Admin Main Service.
type VendorCategory struct {
	ID            uuid.UUID  `json:"id"`
	VendorID      uuid.UUID  `json:"vendor_id"`
	MainServiceID uuid.UUID  `json:"main_service_id"`
	ParentID      *uuid.UUID `json:"parent_id,omitempty"`
	Name          string     `json:"name"`
	Description   string     `json:"description,omitempty"`
	SortOrder     int        `json:"sort_order"`
	IsActive      bool       `json:"is_active"`
	CreatedAt     time.Time  `json:"created_at"`
	UpdatedAt     time.Time  `json:"updated_at"`
}

// ProductListing represents vendor products or services configured on the platform.
type ProductListing struct {
	ID                 uuid.UUID       `json:"id"`
	VendorID           uuid.UUID       `json:"vendor_id"`
	VendorName         string          `json:"vendor_name,omitempty"`
	CategoryID         uuid.UUID       `json:"category_id"`
	CategoryName       string          `json:"category_name,omitempty"`
	VendorCategoryID   *uuid.UUID      `json:"vendor_category_id,omitempty"`
	VendorCategoryName string          `json:"vendor_category_name,omitempty"`
	VendorCategoryPath string          `json:"vendor_category_path,omitempty"`
	Title              string          `json:"title"`
	Description        string          `json:"description,omitempty"`
	ListingType        string          `json:"listing_type"`
	UnitPrice          float64         `json:"unit_price"`
	RegularPrice       float64         `json:"regular_price"`
	DiscountType       string          `json:"discount_type"` // none, percentage, fixed
	DiscountValue      float64         `json:"discount_value"`
	FinalPrice         float64         `json:"final_price"`
	PricingUnit        string          `json:"pricing_unit"`
	MinOrderQuantity   float64         `json:"min_order_quantity"`
	MaxOrderQuantity   *float64        `json:"max_order_quantity,omitempty"`
	MinOrderValue      *float64        `json:"min_order_value,omitempty"`
	AvailableStock     *float64        `json:"available_stock,omitempty"`
	StockTrackingMode  string          `json:"stock_tracking_mode,omitempty"`
	ReservedStock      float64         `json:"reserved_stock,omitempty"`
	LowStockThreshold  *float64        `json:"low_stock_threshold,omitempty"`
	QuantityStep       float64         `json:"quantity_step,omitempty"`
	StockVersion       int             `json:"stock_version,omitempty"`
	HasTransportation  bool            `json:"has_transportation"`
	TransportationFee  float64         `json:"transportation_fee"`
	IsActive           bool            `json:"is_active"`
	ApprovalStatus     string          `json:"approval_status"`
	ReviewNotes        string          `json:"review_notes,omitempty"`
	ServiceRules       json.RawMessage `json:"service_rules,omitempty"`
	Images             []string        `json:"images"`
	DeletedAt          *time.Time      `json:"deleted_at,omitempty"`
	CreatedAt          time.Time       `json:"created_at"`
	UpdatedAt          time.Time       `json:"updated_at"`
}

// CustomerAddress represents a customer's saved physical delivery location.
type CustomerAddress struct {
	ID          uuid.UUID `json:"id"`
	UserID      uuid.UUID `json:"user_id"`
	Label       string    `json:"label"`
	FullAddress string    `json:"full_address"`
	Landmark    string    `json:"landmark,omitempty"`
	City        string    `json:"city"`
	PostalCode  string    `json:"postal_code"`
	Latitude    *float64  `json:"latitude,omitempty"`
	Longitude   *float64  `json:"longitude,omitempty"`
	IsDefault   bool      `json:"is_default"`
	CreatedAt   time.Time `json:"created_at"`
	UpdatedAt   time.Time `json:"updated_at"`
}

// ListingUpdateRequest represents a vendor's requested price change or listing detail update.
type ListingUpdateRequest struct {
	ID             uuid.UUID       `json:"id"`
	ListingID      uuid.UUID       `json:"listing_id"`
	ListingTitle   string          `json:"listing_title,omitempty"`
	VendorID       uuid.UUID       `json:"vendor_id"`
	VendorName     string          `json:"vendor_name,omitempty"`
	RequestType    string          `json:"request_type"` // price_change, details_update, full_update
	OldValues      json.RawMessage `json:"old_values"`
	ProposedValues json.RawMessage `json:"proposed_values"`
	Status         string          `json:"status"` // pending, approved, rejected
	AdminNotes     string          `json:"admin_notes,omitempty"`
	ReviewedBy     *uuid.UUID      `json:"reviewed_by,omitempty"`
	ReviewedAt     *time.Time      `json:"reviewed_at,omitempty"`
	CreatedAt      time.Time       `json:"created_at"`
	UpdatedAt      time.Time       `json:"updated_at"`
}

// AdminNotification represents a persisted administrative notification or alert.
type AdminNotification struct {
	ID            uuid.UUID  `json:"id"`
	Title         string     `json:"title"`
	Message       string     `json:"message"`
	TargetRole    string     `json:"target_role"`
	IsBroadcast   bool       `json:"is_broadcast"`
	ReferenceType string     `json:"reference_type,omitempty"`
	ReferenceID   *uuid.UUID `json:"reference_id,omitempty"`
	IsRead        bool       `json:"is_read"`
	CreatedBy     *uuid.UUID `json:"created_by,omitempty"`
	CreatedAt     time.Time  `json:"created_at"`
}

// ServiceBooking represents an appointment-based service booking.
type ServiceBooking struct {
	ID                  uuid.UUID       `json:"id"`
	OrderID             uuid.UUID       `json:"order_id"`
	CustomerID          uuid.UUID       `json:"customer_id"`
	CustomerName        string          `json:"customer_name,omitempty"`
	CustomerPhone       string          `json:"customer_phone,omitempty"`
	VendorID            uuid.UUID       `json:"vendor_id"`
	VendorName          string          `json:"vendor_name,omitempty"`
	VendorPhone         string          `json:"vendor_phone,omitempty"`
	ServiceDate         string          `json:"service_date"`
	Timezone            string          `json:"timezone"`
	StartAt             time.Time       `json:"start_at"`
	EndAt               time.Time       `json:"end_at"`
	DurationMinutes     int             `json:"duration_minutes"`
	ServiceAddress      json.RawMessage `json:"service_address"`
	BookingStatus       string          `json:"booking_status"` // requested, confirmed, rescheduled, in_service, completed, cancelled, no_show
	RescheduleCount     int             `json:"reschedule_count"`
	SpecialInstructions string          `json:"special_instructions,omitempty"`
	CreatedAt           time.Time       `json:"created_at"`
	UpdatedAt           time.Time       `json:"updated_at"`
}

// OrderStatusHistory tracks immutable state transitions for orders and bookings.
type OrderStatusHistory struct {
	ID               uuid.UUID       `json:"id"`
	OrderID          uuid.UUID       `json:"order_id"`
	BookingID        *uuid.UUID      `json:"booking_id,omitempty"`
	EntityType       string          `json:"entity_type"` // order, booking
	PreviousStatus   string          `json:"previous_status"`
	NewStatus        string          `json:"new_status"`
	ChangedByUserID  *uuid.UUID      `json:"changed_by_user_id,omitempty"`
	ChangedByAdminID *uuid.UUID      `json:"changed_by_admin_id,omitempty"`
	ActorType        string          `json:"actor_type"` // customer, vendor, admin, system
	Reason           string          `json:"reason,omitempty"`
	Metadata         json.RawMessage `json:"metadata,omitempty"`
	CreatedAt        time.Time       `json:"created_at"`
}

// AdminOrder represents an order viewed from the administrator perspective.
type AdminOrder struct {
	ID                    uuid.UUID       `json:"id"`
	OrderType             string          `json:"order_type"` // product_order, service_booking, hybrid
	CustomerID            uuid.UUID       `json:"customer_id"`
	CustomerName          string          `json:"customer_name,omitempty"`
	CustomerPhone         string          `json:"customer_phone,omitempty"`
	VendorID              uuid.UUID       `json:"vendor_id"`
	VendorName            string          `json:"vendor_name,omitempty"`
	VendorBusinessName    string          `json:"vendor_business_name,omitempty"`
	VendorPhone           string          `json:"vendor_phone,omitempty"`
	ListingID             *uuid.UUID      `json:"listing_id,omitempty"`
	ListingTitle          string          `json:"listing_title,omitempty"`
	ListingImage          string          `json:"listing_image,omitempty"`
	ListingImages         []string        `json:"listing_images,omitempty"`
	Status                string          `json:"status"`
	TotalAmount           float64         `json:"total_amount"`
	CommissionAmount      float64         `json:"commission_amount"`
	PaymentMethod         string          `json:"payment_method,omitempty"`
	PaymentStatus         string          `json:"payment_status,omitempty"`
	PaymentVerified       bool            `json:"payment_verified"`
	PaidAmount            float64         `json:"paid_amount,omitempty"`
	OrderDetails          json.RawMessage `json:"order_details"`
	Booking               *ServiceBooking `json:"booking,omitempty"`
	DisputeReason         string          `json:"dispute_reason,omitempty"`
	DisputeResolution     string          `json:"dispute_resolution,omitempty"`
	ResolvedBy            *uuid.UUID      `json:"resolved_by,omitempty"`
	ResolvedAt            *time.Time      `json:"resolved_at,omitempty"`
	MasterOrderID         *uuid.UUID      `json:"master_order_id,omitempty"`
	StackRole             string          `json:"stack_role,omitempty"`
	ParentOrderID         *uuid.UUID      `json:"parent_order_id,omitempty"`
	LinkedComponentID     *uuid.UUID      `json:"linked_component_id,omitempty"`
	PickupAddress         json.RawMessage `json:"pickup_address,omitempty"`
	LoadSummary           json.RawMessage `json:"load_summary,omitempty"`
	VariationID           *uuid.UUID      `json:"variation_id,omitempty"`
	VariationLabel        string          `json:"variation_label,omitempty"`
	ConfigurationSnapshot json.RawMessage `json:"configuration_snapshot,omitempty"`
	FulfillmentType       string          `json:"fulfillment_type,omitempty"`
	StockState            string          `json:"stock_state,omitempty"`
	PaymentExpiresAt      *time.Time      `json:"payment_expires_at,omitempty"`
	VendorResponseDueAt   *time.Time      `json:"vendor_response_due_at,omitempty"`
	IdempotencyKey        string          `json:"idempotency_key,omitempty"`
	CreatedAt             time.Time       `json:"created_at"`
	UpdatedAt             time.Time       `json:"updated_at"`
}

// QuotationRequest represents an RFQ submitted by a customer.
type QuotationRequest struct {
	ID           uuid.UUID       `json:"id"`
	CustomerID   uuid.UUID       `json:"customer_id"`
	CustomerName string          `json:"customer_name,omitempty"`
	CategoryID   *uuid.UUID      `json:"category_id,omitempty"`
	CategoryName string          `json:"category_name,omitempty"`
	Title        string          `json:"title"`
	Details      json.RawMessage `json:"details"`
	Status       string          `json:"status"`
	Quotations   []*Quotation    `json:"quotations,omitempty"`
	CreatedAt    time.Time       `json:"created_at"`
	UpdatedAt    time.Time       `json:"updated_at"`
}

// Quotation represents a vendor's bid on a customer's quotation request.
type Quotation struct {
	ID           uuid.UUID `json:"id"`
	RequestID    uuid.UUID `json:"request_id"`
	VendorID     uuid.UUID `json:"vendor_id"`
	VendorName   string    `json:"vendor_name,omitempty"`
	OfferedPrice float64   `json:"offered_price"`
	Notes        string    `json:"notes,omitempty"`
	Status       string    `json:"status"`
	CreatedAt    time.Time `json:"created_at"`
	UpdatedAt    time.Time `json:"updated_at"`
}

// PaymentRecord represents a financial ledger entry.
type PaymentRecord struct {
	ID              uuid.UUID  `json:"id"`
	OrderID         *uuid.UUID `json:"order_id,omitempty"`
	PayerID         *uuid.UUID `json:"payer_id,omitempty"`
	PayerName       string     `json:"payer_name,omitempty"`
	Amount          float64    `json:"amount"`
	PaymentType     string     `json:"payment_type"`
	Status          string     `json:"status"`
	ReferenceNumber string     `json:"reference_number,omitempty"`
	Notes           string     `json:"notes,omitempty"`
	CreatedAt       time.Time  `json:"created_at"`
}

// CommissionRule defines category-specific platform commission.
type CommissionRule struct {
	ID                uuid.UUID  `json:"id"`
	CategoryID        *uuid.UUID `json:"category_id,omitempty"`
	CategoryName      string     `json:"category_name,omitempty"`
	CommissionPercent float64    `json:"commission_percent"`
	FixedFee          float64    `json:"fixed_fee"`
	IsActive          bool       `json:"is_active"`
	CreatedAt         time.Time  `json:"created_at"`
	UpdatedAt         time.Time  `json:"updated_at"`
}

// AdminDashboardMetrics holds real-time aggregated counts from PostgreSQL.
type AdminDashboardMetrics struct {
	TotalPeople                int64       `json:"total_people"`
	ActiveVendors              int64       `json:"active_vendors"`
	PendingVendorApplications  int64       `json:"pending_vendor_applications"`
	PendingCategorySuggestions int64       `json:"pending_category_suggestions"`
	PendingListingUpdates      int64       `json:"pending_listing_updates"`
	TotalServices              int64       `json:"total_services"`
	TotalCategories            int64       `json:"total_categories"`
	TotalListings              int64       `json:"total_listings"`
	TotalOrders                int64       `json:"total_orders"`
	PendingOrders              int64       `json:"pending_orders"`
	CompletedOrders            int64       `json:"completed_orders"`
	CancelledOrders            int64       `json:"cancelled_orders"`
	PendingQuoteRequests       int64       `json:"pending_quote_requests"`
	UnreadNotifications        int64       `json:"unread_notifications"`
	TotalPaymentVolume         float64     `json:"total_payment_volume"`
	RecentActivity             []*AuditLog `json:"recent_activity"`
}

// AdminAuthResponse returns tokens and profile upon admin authentication.
type AdminAuthResponse struct {
	Admin  *AdminUser  `json:"admin"`
	Tokens *AuthTokens `json:"tokens"`
}

const (
	BannerDestinationNone              = "none"
	BannerDestinationMainService       = "main_service"
	BannerDestinationCategory          = "category"
	BannerDestinationPredefinedService = "predefined_service"

	BannerCarouselConfigSettingKey = "banner_carousel_config"
	MinBannerRotationSeconds       = 2
	MaxBannerRotationSeconds       = 60
	DefaultBannerRotationSeconds   = 5
)

// PromotionalBanner represents an Admin-configured promotional banner shown on Customer Home.
type PromotionalBanner struct {
	ID                      uuid.UUID  `json:"id"`
	Name                    string     `json:"name"`
	ImageURL                string     `json:"image_url"`
	Title                   string     `json:"title,omitempty"`
	Subtitle                string     `json:"subtitle,omitempty"`
	ButtonText              string     `json:"button_text,omitempty"`
	DestinationType         string     `json:"destination_type"`
	DestinationCategoryID   *uuid.UUID `json:"destination_category_id,omitempty"`
	DestinationCategoryName string     `json:"destination_category_name,omitempty"`
	DestinationAvailable    bool       `json:"destination_available"`
	DisplayOrder            int        `json:"display_order"`
	StartsAt                *time.Time `json:"starts_at,omitempty"`
	EndsAt                  *time.Time `json:"ends_at,omitempty"`
	IsActive                bool       `json:"is_active"`
	IsPublished             bool       `json:"is_published"`
	CreatedBy               *uuid.UUID `json:"created_by,omitempty"`
	UpdatedBy               *uuid.UUID `json:"updated_by,omitempty"`
	CreatedAt               time.Time  `json:"created_at"`
	UpdatedAt               time.Time  `json:"updated_at"`
	DeletedAt               *time.Time `json:"deleted_at,omitempty"`
}

// BannerCarouselConfig controls Customer Home promotional banner carousel playback.
type BannerCarouselConfig struct {
	AutoRotateEnabled       bool `json:"auto_rotate_enabled"`
	RotationIntervalSeconds int  `json:"rotation_interval_seconds"`
	ManualNavigationEnabled bool `json:"manual_navigation_enabled"`
}

// PublicPromotionalBannersResponse is the Customer-facing payload for Home banners and playback settings.
type PublicPromotionalBannersResponse struct {
	Banners        []*PromotionalBanner `json:"banners"`
	CarouselConfig BannerCarouselConfig `json:"carousel_config"`
}

// DefaultBannerCarouselConfig returns safe defaults when system_settings is not yet customized.
func DefaultBannerCarouselConfig() BannerCarouselConfig {
	return BannerCarouselConfig{
		AutoRotateEnabled:       true,
		RotationIntervalSeconds: DefaultBannerRotationSeconds,
		ManualNavigationEnabled: true,
	}
}

// ParseAndValidateBannerCarouselConfig validates and normalizes carousel settings stored in system_settings.
func ParseAndValidateBannerCarouselConfig(raw interface{}) (BannerCarouselConfig, error) {
	cfg := DefaultBannerCarouselConfig()
	if raw == nil {
		return cfg, jsonError("banner_carousel_config value is required")
	}

	b, err := json.Marshal(raw)
	if err != nil {
		return cfg, jsonError("invalid banner_carousel_config format")
	}

	var m map[string]interface{}
	if err := json.Unmarshal(b, &m); err != nil {
		return cfg, jsonError("banner_carousel_config must be a JSON object")
	}

	if v, ok := m["auto_rotate_enabled"]; ok {
		bVal, isBool := v.(bool)
		if !isBool {
			return cfg, jsonError("auto_rotate_enabled must be a boolean")
		}
		cfg.AutoRotateEnabled = bVal
	}
	if v, ok := m["manual_navigation_enabled"]; ok {
		bVal, isBool := v.(bool)
		if !isBool {
			return cfg, jsonError("manual_navigation_enabled must be a boolean")
		}
		cfg.ManualNavigationEnabled = bVal
	}
	if v, ok := m["rotation_interval_seconds"]; ok {
		fVal, isNum := v.(float64)
		if !isNum || fVal < float64(MinBannerRotationSeconds) || fVal > float64(MaxBannerRotationSeconds) {
			return cfg, jsonError("rotation_interval_seconds must be between 2 and 60 seconds")
		}
		if fVal != float64(int(fVal)) {
			return cfg, jsonError("rotation_interval_seconds must be a whole number")
		}
		cfg.RotationIntervalSeconds = int(fVal)
	}

	return cfg, nil
}

type modelValidationError string

func (e modelValidationError) Error() string { return string(e) }

func jsonError(msg string) error { return modelValidationError(msg) }

// IsCategoryContainer matches Admin catalogue rules distinguishing structural containers/subcategories
// from predefined services without relying on allow_listings alone.
func (c *ServiceCategory) IsCategoryContainer() bool {
	if c == nil {
		return false
	}
	return c.CategoryType == "container" || c.CategoryType == "category_only"
}

// BannerDestinationMatches reports whether this ServiceCategory node satisfies the exact tier
// required by destType according to Admin catalogue rules.
func (c *ServiceCategory) BannerDestinationMatches(destType string) bool {
	if c == nil {
		return false
	}
	switch destType {
	case BannerDestinationMainService:
		return c.ParentID == nil
	case BannerDestinationCategory:
		return c.ParentID != nil && c.IsCategoryContainer()
	case BannerDestinationPredefinedService:
		return c.ParentID != nil && !c.IsCategoryContainer()
	default:
		return false
	}
}

// IsCategoryChainAvailable verifies that a ServiceCategory and all ancestors up to the root
// Main Service are active, unarchived, and not soft-deleted.
func IsCategoryChainAvailable(c *ServiceCategory, byID map[uuid.UUID]*ServiceCategory) bool {
	curr := c
	for i := 0; i < 20 && curr != nil; i++ {
		if !curr.IsActive || curr.ArchivedAt != nil || curr.DeletedAt != nil {
			return false
		}
		if curr.ParentID == nil {
			return true
		}
		parent, ok := byID[*curr.ParentID]
		if !ok {
			return false
		}
		curr = parent
	}
	return false
}

const (
	HomeSectionOurServices     = "our_services"
	HomeSectionPopularServices = "popular_services"
)

// HomeServiceSectionItem represents an Admin-configured Main Service entry inside
// Customer Home's Our Services or Popular Services section.
type HomeServiceSectionItem struct {
	ID             uuid.UUID       `json:"id"`
	SectionType    string          `json:"section_type"`
	CategoryID     uuid.UUID       `json:"category_id"`
	DisplayOrder   int             `json:"display_order"`
	IsActive       bool            `json:"is_active"`
	Name           string          `json:"name,omitempty"`
	Slug           string          `json:"slug,omitempty"`
	IconURL        string          `json:"icon_url,omitempty"`
	BookingRules   json.RawMessage `json:"booking_rules,omitempty"`
	CategoryActive bool            `json:"category_is_active"`
	OptionCount    int             `json:"option_count"`
	VendorCount    int             `json:"vendor_count"`
	BookingCount   int             `json:"booking_count,omitempty"`
	WithinRadius   *bool           `json:"within_radius,omitempty"`
	CreatedAt      time.Time       `json:"created_at"`
	UpdatedAt      time.Time       `json:"updated_at"`
}

// HomeServiceSectionsResponse returns configured Our Services and Popular Services.
type HomeServiceSectionsResponse struct {
	OurServices      []*HomeServiceSectionItem `json:"our_services"`
	PopularServices  []*HomeServiceSectionItem `json:"popular_services"`
	PopularSource    string                    `json:"popular_source,omitempty"`
	LocationVerified bool                      `json:"location_verified"`
	LocationNotice   string                    `json:"location_notice,omitempty"`
}

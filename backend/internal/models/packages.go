package models

import (
	"encoding/json"
	"time"

	"github.com/google/uuid"
)

// PricingType constants for ServiceComponent
const (
	PricingTypeUnitMultiplier = "unit_multiplier"
	PricingTypeFixedFlat      = "fixed_flat"
	PricingTypeDistanceMatrix = "distance_matrix"
	PricingTypeTieredSlab     = "tiered_slab"
	PricingTypeCustomQuote    = "custom_quote"
)

// StageStatus constants for OrderStageInstance
const (
	StageStatusPending   = "PENDING"
	StageStatusActive    = "ACTIVE"
	StageStatusCompleted = "COMPLETED"
	StageStatusSkipped   = "SKIPPED"
)

// AssignedRole constants for OrderStageInstance
const (
	StageRoleVendor   = "VENDOR"
	StageRoleDriver   = "DRIVER"
	StageRoleCustomer = "CUSTOMER"
	StageRoleAdmin    = "ADMIN"
)

// TripStatus constants for OrderFulfillmentTrip
const (
	TripStatusCreated    = "CREATED"
	TripStatusAssigned   = "ASSIGNED"
	TripStatusLoading    = "LOADING"
	TripStatusDispatched = "DISPATCHED"
	TripStatusInTransit  = "IN_TRANSIT"
	TripStatusOnHold     = "ON_HOLD_BREAKDOWN"
	TripStatusArrived    = "ARRIVED"
	TripStatusDelivered  = "DELIVERED"
	TripStatusFailed     = "FAILED"
	TripStatusCancelled  = "CANCELLED"
)

// AdditionalRequestType constants
const (
	RequestTypeBreakdownAssistance = "BREAKDOWN_ASSISTANCE"
	RequestTypeExtraLabour         = "EXTRA_LABOUR"
	RequestTypeEquipmentSupport    = "EQUIPMENT_SUPPORT"
	RequestTypeExtraMaterial       = "EXTRA_MATERIAL"
)

// AdditionalRequestStatus constants
const (
	RequestStatusRequested               = "REQUESTED"
	RequestStatusPendingCustomerApproval = "PENDING_CUSTOMER_APPROVAL"
	RequestStatusCustomerApproved        = "CUSTOMER_APPROVED"
	RequestStatusCustomerDeclined        = "CUSTOMER_DECLINED"
	RequestStatusApproved                = "APPROVED"
	RequestStatusDispatched              = "DISPATCHED"
	RequestStatusResolved                = "RESOLVED"
	RequestStatusRejected                = "REJECTED"
	RequestStatusCancelled               = "CANCELLED"
)

// ResolutionMode constants
const (
	ResolutionModeSelfResolve      = "SELF_RESOLVE"
	ResolutionModePlatformDispatch = "PLATFORM_DISPATCH"
)

// ProvisionMode constants
const (
	ProvisionModeVendorProvided   = "VENDOR_PROVIDED"
	ProvisionModeCustomerArranged = "CUSTOMER_ARRANGED"
	ProvisionModeNotApplicable    = "NOT_APPLICABLE"
)

// AppliesTo constants for ComponentRequirementField
const (
	AppliesToWhenVendorProvides   = "WHEN_VENDOR_PROVIDES"
	AppliesToWhenCustomerArranges = "WHEN_CUSTOMER_ARRANGES"
	AppliesToAlways               = "ALWAYS"
	AppliesToResponsibleParty     = "RESPONSIBLE_PARTY"
)

// PriceControl constants for ServiceComponentMapping
const (
	PriceControlAdminFixed       = "ADMIN_FIXED"
	PriceControlVendorConfigured = "VENDOR_CONFIGURED"
	PriceControlFree             = "FREE"
)

// OfferingMode constants for VendorListingComponent
const (
	OfferingModeIncludedInBase   = "INCLUDED_IN_BASE"
	OfferingModeOptionalAddon    = "OPTIONAL_ADDON"
	OfferingModeCustomerArranged = "CUSTOMER_ARRANGED"
	OfferingModeNotOffered       = "NOT_OFFERED"
)

// ServiceComponent represents an Admin-defined modular service building block.
type ServiceComponent struct {
	ID                      uuid.UUID                    `json:"id"`
	ComponentKey            string                       `json:"component_key"`
	DisplayName             string                       `json:"display_name"`
	Description             string                       `json:"description,omitempty"`
	IconName                string                       `json:"icon_name,omitempty"`
	PricingType             string                       `json:"pricing_type"`
	LinkedServiceID         *uuid.UUID                   `json:"linked_service_id,omitempty"`
	IsActive                bool                         `json:"is_active"`
	RequiresApproval        bool                         `json:"requires_approval"`
	SortOrder               int                          `json:"sort_order"`
	CanVendorProvide        bool                         `json:"can_vendor_provide"`
	CanCustomerArrange      bool                         `json:"can_customer_arrange"`
	AllowExclusion          bool                         `json:"allow_exclusion"`
	CustomerArrangementMode string                       `json:"customer_arrangement_mode"` // REQUIRED, OPTIONAL, NONE
	RequirementFields       []*ComponentRequirementField `json:"requirement_fields,omitempty"`
	DeletedAt               *time.Time                   `json:"deleted_at,omitempty"`
	CreatedAt               time.Time                    `json:"created_at"`
	UpdatedAt               time.Time                    `json:"updated_at"`
}

// ServiceComponentMapping scopes a ServiceComponent to a Main Service category.
type ServiceComponentMapping struct {
	ID                    uuid.UUID         `json:"id"`
	MainServiceID         uuid.UUID         `json:"main_service_id"`
	ComponentID           uuid.UUID         `json:"component_id"`
	Component             *ServiceComponent `json:"component,omitempty"`
	IsMandatory           bool              `json:"is_mandatory"`
	IsDefaultSelected     bool              `json:"is_default_selected"`
	IsChargeable          bool              `json:"is_chargeable"`
	PriceControl          string            `json:"price_control"` // ADMIN_FIXED, VENDOR_CONFIGURED, FREE
	AdminFixedPrice       float64           `json:"admin_fixed_price"`
	PermittedPricingTypes json.RawMessage   `json:"permitted_pricing_types,omitempty"`
	AllowVendorInclusion  bool              `json:"allow_vendor_inclusion"`
	AllowVendorOptional   bool              `json:"allow_vendor_optional"`
	AllowCustomerArranged bool              `json:"allow_customer_arranged"`
	AllowExclusion        bool              `json:"allow_exclusion"`
	AllowPartnerVendor    bool              `json:"allow_partner_vendor"`
	DependencyRules       json.RawMessage   `json:"dependency_rules,omitempty"`
	MinQuantity           *float64          `json:"min_quantity,omitempty"`
	MaxQuantity           *float64          `json:"max_quantity,omitempty"`
	CreatedAt             time.Time         `json:"created_at"`
}

// ComponentRequirementField defines dynamic customer questions for a component.
type ComponentRequirementField struct {
	ID              uuid.UUID       `json:"id"`
	ComponentID     uuid.UUID       `json:"component_id"`
	FieldKey        string          `json:"field_key"`
	FieldLabel      string          `json:"field_label"`
	FieldType       string          `json:"field_type"` // text, phone, number, date, time, select, location, image, boolean
	IsRequired      bool            `json:"is_required"`
	AppliesTo       string          `json:"applies_to"` // WHEN_VENDOR_PROVIDES, WHEN_CUSTOMER_ARRANGES, ALWAYS
	Placeholder     string          `json:"placeholder,omitempty"`
	HelpText        string          `json:"help_text,omitempty"`
	Options         json.RawMessage `json:"options,omitempty"`
	ValidationRules json.RawMessage `json:"validation_rules,omitempty"`
	SortOrder       int             `json:"sort_order"`
	CreatedAt       time.Time       `json:"created_at"`
}

// VendorListingComponent represents a vendor's offering and custom pricing for a component on a listing.
type VendorListingComponent struct {
	ID              uuid.UUID         `json:"id"`
	ListingID       uuid.UUID         `json:"listing_id"`
	ComponentID     uuid.UUID         `json:"component_id"`
	Component       *ServiceComponent `json:"component,omitempty"`
	IsEnabled       bool              `json:"is_enabled"`
	OfferingMode    string            `json:"offering_mode"`  // INCLUDED_IN_BASE, OPTIONAL_ADDON, CUSTOMER_ARRANGED, NOT_OFFERED
	ProvisionMode   string            `json:"provision_mode"` // VENDOR_PROVIDED, CUSTOMER_ARRANGED, NOT_APPLICABLE
	PricingConfig   json.RawMessage   `json:"pricing_config"`
	ServiceRadiusKM *float64          `json:"service_radius_km,omitempty"`
	CreatedAt       time.Time         `json:"created_at"`
	UpdatedAt       time.Time         `json:"updated_at"`
}

// MasterOrder aggregates multiple vendor sub-orders in a single checkout session.
type MasterOrder struct {
	ID               uuid.UUID     `json:"id"`
	CustomerID       uuid.UUID     `json:"customer_id"`
	CustomerName     string        `json:"customer_name,omitempty"`
	CustomerPhone    string        `json:"customer_phone,omitempty"`
	PaymentReference string        `json:"payment_reference,omitempty"`
	PaymentStatus    string        `json:"payment_status"` // pending, paid, failed, refunded, partially_refunded
	GrandTotal       float64       `json:"grand_total"`
	IdempotencyKey   string        `json:"idempotency_key,omitempty"`
	PaymentExpiresAt *time.Time    `json:"payment_expires_at,omitempty"`
	SubOrders        []*AdminOrder `json:"sub_orders,omitempty"`
	CreatedAt        time.Time     `json:"created_at"`
	UpdatedAt        time.Time     `json:"updated_at"`
}

// OrderSelectedComponent stores customer component choices and dynamic inputs for an order.
type OrderSelectedComponent struct {
	ID                           uuid.UUID                    `json:"id"`
	OrderID                      uuid.UUID                    `json:"order_id"`
	ComponentID                  uuid.UUID                    `json:"component_id"`
	ComponentKey                 string                       `json:"component_key"`
	DisplayName                  string                       `json:"display_name,omitempty"`
	ProvisionMode                string                       `json:"provision_mode"` // VENDOR_PROVIDED, CUSTOMER_ARRANGED, NOT_APPLICABLE
	UnitPrice                    float64                      `json:"unit_price"`
	TotalPrice                   float64                      `json:"total_price"`
	CustomerInputs               json.RawMessage              `json:"customer_inputs"`
	VendorFulfillmentDetails     json.RawMessage              `json:"vendor_fulfillment_details"`
	VendorFulfillmentSubmittedAt *time.Time                   `json:"vendor_fulfillment_submitted_at,omitempty"`
	VendorFulfillmentSubmittedBy *uuid.UUID                   `json:"vendor_fulfillment_submitted_by,omitempty"`
	RequirementFields            []*ComponentRequirementField `json:"requirement_fields,omitempty"`
	CreatedAt                    time.Time                    `json:"created_at"`
}

type UpdateOrderComponentFulfillmentRequest struct {
	Details map[string]interface{} `json:"details"`
}

// OrderStageInstance represents a dynamic lifecycle stage generated for an order.
type OrderStageInstance struct {
	ID            uuid.UUID       `json:"id"`
	OrderID       uuid.UUID       `json:"order_id"`
	StageKey      string          `json:"stage_key"`
	StageName     string          `json:"stage_name"`
	SequenceOrder int             `json:"sequence_order"`
	Status        string          `json:"status"`        // PENDING, ACTIVE, COMPLETED, SKIPPED
	AssignedRole  string          `json:"assigned_role"` // VENDOR, DRIVER, CUSTOMER, ADMIN
	CompletedAt   *time.Time      `json:"completed_at,omitempty"`
	CompletedBy   *uuid.UUID      `json:"completed_by,omitempty"`
	Metadata      json.RawMessage `json:"metadata,omitempty"`
	CreatedAt     time.Time       `json:"created_at"`
}

// OrderFulfillmentTrip represents one delivery truckload / trip consignment for an order.
type OrderFulfillmentTrip struct {
	ID                  uuid.UUID       `json:"id"`
	OrderID             uuid.UUID       `json:"order_id"`
	TripNumber          int             `json:"trip_number"`
	DispatchedQuantity  float64         `json:"dispatched_quantity"`
	DriverID            *uuid.UUID      `json:"driver_id,omitempty"`
	DriverName          string          `json:"driver_name,omitempty"`
	DriverPhone         string          `json:"driver_phone,omitempty"`
	VehicleRegistration string          `json:"vehicle_registration,omitempty"`
	TripStatus          string          `json:"trip_status"`                // ASSIGNED, LOADING, IN_TRANSIT, ARRIVED, DELIVERED, FAILED
	VerificationPinHash string          `json:"-"`                          // Not exposed in JSON
	VerificationPin     string          `json:"verification_pin,omitempty"` // Exposed only to authorized customer/vendor
	ProofPhotos         json.RawMessage `json:"proof_photos,omitempty"`
	DepartedAt          *time.Time      `json:"departed_at,omitempty"`
	DeliveredAt         *time.Time      `json:"delivered_at,omitempty"`
	CreatedAt           time.Time       `json:"created_at"`
}

// OrderAdditionalRequest represents on-site labor or in-transit incident/breakdown requests.
type OrderAdditionalRequest struct {
	ID                uuid.UUID  `json:"id"`
	OrderID           uuid.UUID  `json:"order_id"`
	TripID            *uuid.UUID `json:"trip_id,omitempty"`
	RequestedBy       uuid.UUID  `json:"requested_by"`
	RequestType       string     `json:"request_type"` // BREAKDOWN_ASSISTANCE, EXTRA_LABOUR, EQUIPMENT_SUPPORT, EXTRA_MATERIAL
	Description       string     `json:"description"`
	Status            string     `json:"status"`                    // REQUESTED, APPROVED, DISPATCHED, RESOLVED, REJECTED
	ResolutionMode    string     `json:"resolution_mode,omitempty"` // SELF_RESOLVE, PLATFORM_DISPATCH
	AdditionalFee     float64    `json:"additional_fee"`
	AuxiliaryVendorID *uuid.UUID `json:"auxiliary_vendor_id,omitempty"`
	Latitude          *float64   `json:"latitude,omitempty"`
	Longitude         *float64   `json:"longitude,omitempty"`
	CreatedAt         time.Time  `json:"created_at"`
	ResolvedAt        *time.Time `json:"resolved_at,omitempty"`
}

// Admin Component Request DTOs
type CreateServiceComponentRequest struct {
	ComponentKey     string     `json:"component_key"`
	DisplayName      string     `json:"display_name"`
	Description      string     `json:"description"`
	IconName         string     `json:"icon_name"`
	PricingType      string     `json:"pricing_type"`
	LinkedServiceID  *uuid.UUID `json:"linked_service_id,omitempty"`
	RequiresApproval bool       `json:"requires_approval"`
	SortOrder        int        `json:"sort_order"`
}

type UpdateServiceComponentRequest struct {
	DisplayName      string     `json:"display_name"`
	Description      string     `json:"description"`
	IconName         string     `json:"icon_name"`
	PricingType      string     `json:"pricing_type"`
	LinkedServiceID  *uuid.UUID `json:"linked_service_id,omitempty"`
	IsActive         bool       `json:"is_active"`
	RequiresApproval bool       `json:"requires_approval"`
	SortOrder        int        `json:"sort_order"`
}

type MapComponentRequest struct {
	ComponentID           uuid.UUID       `json:"component_id"`
	IsMandatory           bool            `json:"is_mandatory"`
	IsDefaultSelected     bool            `json:"is_default_selected"`
	IsChargeable          bool            `json:"is_chargeable"`
	PriceControl          string          `json:"price_control"` // ADMIN_FIXED, VENDOR_CONFIGURED, FREE
	AdminFixedPrice       float64         `json:"admin_fixed_price"`
	PermittedPricingTypes json.RawMessage `json:"permitted_pricing_types,omitempty"`
	AllowVendorInclusion  bool            `json:"allow_vendor_inclusion"`
	AllowVendorOptional   bool            `json:"allow_vendor_optional"`
	AllowCustomerArranged bool            `json:"allow_customer_arranged"`
	AllowExclusion        bool            `json:"allow_exclusion"`
	AllowPartnerVendor    *bool           `json:"allow_partner_vendor,omitempty"`
	DependencyRules       json.RawMessage `json:"dependency_rules"`
	MinQuantity           *float64        `json:"min_quantity,omitempty"`
	MaxQuantity           *float64        `json:"max_quantity,omitempty"`
}

// ServiceAddonConfigItem links an existing Service (Main Service / Category) as an
// Add-on Service for a target Main Service in one atomic Admin configuration call.
type ServiceAddonConfigItem struct {
	AddonServiceID        uuid.UUID `json:"addon_service_id"`
	IsMandatory           bool      `json:"is_mandatory"`
	AllowVendorInclusion  bool      `json:"allow_vendor_inclusion"`
	AllowVendorOptional   bool      `json:"allow_vendor_optional"`
	AllowCustomerArranged bool      `json:"allow_customer_arranged"`
	AllowPartnerVendor    bool      `json:"allow_partner_vendor"`
}

type ConfigureServiceAddonsRequest struct {
	Addons []ServiceAddonConfigItem `json:"addons"`
}

type CreateRequirementFieldRequest struct {
	FieldKey        string          `json:"field_key"`
	FieldLabel      string          `json:"field_label"`
	FieldType       string          `json:"field_type"`
	IsRequired      bool            `json:"is_required"`
	AppliesTo       string          `json:"applies_to"`
	Placeholder     string          `json:"placeholder"`
	HelpText        string          `json:"help_text"`
	Options         json.RawMessage `json:"options"`
	ValidationRules json.RawMessage `json:"validation_rules"`
	SortOrder       int             `json:"sort_order"`
}

type ReorderRequirementFieldsRequest struct {
	FieldIDs []uuid.UUID `json:"field_ids"`
}

// Phase 5 Fulfillment Trip & Dynamic Stage Request DTOs
type CreateFulfillmentTripRequest struct {
	TripNumber          int        `json:"trip_number"`
	DispatchedQuantity  float64    `json:"dispatched_quantity"`
	DriverID            *uuid.UUID `json:"driver_id,omitempty"`
	DriverName          string     `json:"driver_name"`
	DriverPhone         string     `json:"driver_phone"`
	VehicleRegistration string     `json:"vehicle_registration"`
	VerificationPin     string     `json:"verification_pin,omitempty"`
}

type VerifyFulfillmentTripRequest struct {
	VerificationPin string   `json:"verification_pin"`
	ProofPhotos     []string `json:"proof_photos,omitempty"`
	Notes           string   `json:"notes,omitempty"`
}

type CompleteOrderStageRequest struct {
	VerificationPin string                 `json:"verification_pin,omitempty"`
	Metadata        map[string]interface{} `json:"metadata,omitempty"`
}

// Phase 6 Additional Support & Emergency Incident Request DTOs
type CreateAdditionalSupportRequest struct {
	TripID         *uuid.UUID `json:"trip_id,omitempty"`
	RequestType    string     `json:"request_type"` // BREAKDOWN_ASSISTANCE, EXTRA_LABOUR, EQUIPMENT_SUPPORT, EXTRA_MATERIAL
	Description    string     `json:"description"`
	ResolutionMode string     `json:"resolution_mode,omitempty"` // SELF_RESOLVE, PLATFORM_DISPATCH
	Latitude       *float64   `json:"latitude,omitempty"`
	Longitude      *float64   `json:"longitude,omitempty"`
}

type ResolveAdditionalSupportRequest struct {
	Status            string     `json:"status"` // APPROVED, DISPATCHED, RESOLVED, REJECTED
	ResolutionMode    string     `json:"resolution_mode,omitempty"`
	AdditionalFee     float64    `json:"additional_fee"`
	AuxiliaryVendorID *uuid.UUID `json:"auxiliary_vendor_id,omitempty"`
}

type CustomerIncidentDecisionRequest struct {
	Action string `json:"action"` // APPROVE, DECLINE
	Notes  string `json:"notes,omitempty"`
}

// Incident Support Services & Main Service Mappings
type IncidentSupportService struct {
	ID               uuid.UUID  `json:"id"`
	ServiceCode      string     `json:"service_code"`
	DisplayName      string     `json:"display_name"`
	Description      string     `json:"description,omitempty"`
	IconName         string     `json:"icon_name,omitempty"`
	TargetCategoryID *uuid.UUID `json:"target_category_id,omitempty"`
	IsActive         bool       `json:"is_active"`
	SortOrder        int        `json:"sort_order"`
	CreatedAt        time.Time  `json:"created_at"`
	UpdatedAt        time.Time  `json:"updated_at"`
}

type MainServiceIncidentMapping struct {
	ID                uuid.UUID               `json:"id"`
	MainServiceID     uuid.UUID               `json:"main_service_id"`
	IncidentServiceID uuid.UUID               `json:"incident_service_id"`
	IncidentService   *IncidentSupportService `json:"incident_service,omitempty"`
	SuggestionTrigger string                  `json:"suggestion_trigger"` // CHECKOUT, ACTIVE_ORDER, IN_TRANSIT, ALWAYS
	PromptHeadline    string                  `json:"prompt_headline"`
	PromptMessage     string                  `json:"prompt_message"`
	IsActive          bool                    `json:"is_active"`
	CreatedAt         time.Time               `json:"created_at"`
}

// ListingVariation represents an Amazon-style product variation (e.g. "4 inch", "6 inch", "Grade A")
// under a single product_listings row with its own price, MOQ, stock, and optional image.
type ListingVariation struct {
	ID                uuid.UUID       `json:"id"`
	ListingID         uuid.UUID       `json:"listing_id"`
	VariationName     string          `json:"variation_name"`
	Attributes        json.RawMessage `json:"attributes,omitempty"`
	SKU               string          `json:"sku,omitempty"`
	UnitPrice         float64         `json:"unit_price"`
	RegularPrice      *float64        `json:"regular_price,omitempty"`
	MinOrderQuantity  float64         `json:"min_order_quantity"`
	AvailableStock    *float64        `json:"available_stock,omitempty"`
	ReservedStock     float64         `json:"reserved_stock"`
	StockTrackingMode string          `json:"stock_tracking_mode"`
	ImageURL          string          `json:"image_url,omitempty"`
	SortOrder         int             `json:"sort_order"`
	IsActive          bool            `json:"is_active"`
	CreatedAt         time.Time       `json:"created_at"`
	UpdatedAt         time.Time       `json:"updated_at"`
	DeletedAt         *time.Time      `json:"deleted_at,omitempty"`
}

type SaveListingVariationsRequest struct {
	Variations []*ListingVariation `json:"variations"`
}

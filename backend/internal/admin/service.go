package admin

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/storage"

	"github.com/golang-jwt/jwt/v5"
	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
)

var (
	ErrAdminNotFound       = errors.New("admin account not found")
	ErrAdminLocked         = errors.New("admin account is locked due to too many failed attempts")
	ErrAdminInactive       = errors.New("admin account has been deactivated")
	ErrInvalidCredentials  = errors.New("invalid email/phone or password")
	ErrInvalidRefreshToken = errors.New("invalid or expired refresh token")
)

type Service interface {
	// Auth
	Login(ctx context.Context, identifier, password, ipAddress string) (*models.AdminAuthResponse, error)
	RefreshToken(ctx context.Context, refreshToken string) (*models.AuthTokens, error)
	Logout(ctx context.Context, refreshToken string) error
	GetAdminProfile(ctx context.Context, adminID uuid.UUID) (*models.AdminUser, error)

	// Dashboard
	GetMetrics(ctx context.Context) (*models.AdminDashboardMetrics, error)

	// People
	ListPeople(ctx context.Context, search string, limit, offset int) ([]*models.User, int64, error)
	GetPersonDetails(ctx context.Context, id uuid.UUID) (*models.User, []*models.AdminOrder, []*models.VendorApplication, []*models.ProductListing, error)
	SetPersonStatus(ctx context.Context, id uuid.UUID, isSuspended bool, actor *models.AdminClaims, ip string) error

	// Vendor Applications
	ListVendorApplications(ctx context.Context, status string, limit, offset int) ([]*models.VendorApplication, int64, error)
	GetVendorApplication(ctx context.Context, id uuid.UUID) (*models.VendorApplication, error)
	ApproveVendorApplication(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error
	RejectVendorApplication(ctx context.Context, id uuid.UUID, reason string, actor *models.AdminClaims, ip string) error
	RequestInfoVendorApplication(ctx context.Context, id uuid.UUID, notes string, actor *models.AdminClaims, ip string) error
	DeleteVendorApplication(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error

	// Global Vendor Registrations (Stage 1)
	ListGlobalVendorRegistrations(ctx context.Context, status string, limit, offset int) ([]*models.GlobalVendorRegistration, int64, error)
	GetGlobalVendorRegistration(ctx context.Context, id uuid.UUID) (*models.GlobalVendorRegistration, error)
	ReviewGlobalVendorRegistration(ctx context.Context, id uuid.UUID, status, rejectionReason, reviewNotes string, actor *models.AdminClaims, ip string) error
	SuspendGlobalVendorRegistration(ctx context.Context, id uuid.UUID, reason string, actor *models.AdminClaims, ip string) error
	UnsuspendGlobalVendorRegistration(ctx context.Context, id uuid.UUID, notes string, actor *models.AdminClaims, ip string) error
	RequestGlobalVendorCorrection(ctx context.Context, req *models.GlobalVendorCorrectionRequest, actor *models.AdminClaims, ip string) error
	ListGlobalVendorCorrections(ctx context.Context, registrationID uuid.UUID) ([]*models.GlobalVendorCorrectionRequest, error)
	ReviewGlobalVendorCorrection(ctx context.Context, correctionID uuid.UUID, confirmed bool, actor *models.AdminClaims, ip string) error
	DirectEditGlobalVendorRegistration(ctx context.Context, registrationID uuid.UUID, reason string, changes map[string]interface{}, actor *models.AdminClaims, ip string) error
	ListGlobalVendorHistory(ctx context.Context, registrationID uuid.UUID) ([]*models.GlobalVendorRegistrationHistory, error)
	TriggerGlobalFormReverification(ctx context.Context, formVersion int, deadline *time.Time, reason string, actor *models.AdminClaims, ip string) (int, error)

	// Vendor Category Suggestions
	ListCategorySuggestions(ctx context.Context, status string, limit, offset int) ([]*models.VendorCategorySuggestion, int64, error)
	ApproveCategorySuggestion(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) (*models.ServiceCategory, error)
	RejectCategorySuggestion(ctx context.Context, id uuid.UUID, notes string, actor *models.AdminClaims, ip string) error

	// Categories
	ListCategoriesTree(ctx context.Context) ([]*models.ServiceCategory, error)
	CreateCategory(ctx context.Context, cat *models.ServiceCategory, actor *models.AdminClaims, ip string) (*models.ServiceCategory, error)
	UpdateCategory(ctx context.Context, cat *models.ServiceCategory, actor *models.AdminClaims, ip string) (*models.ServiceCategory, error)
	DeleteCategory(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error

	// Form Builder
	ListFormDefinitions(ctx context.Context) ([]*models.FormDefinition, error)
	GetFormDefinition(ctx context.Context, categoryID *uuid.UUID) (*models.FormDefinition, error)
	GetComponentFormDefinition(ctx context.Context, componentID uuid.UUID) (*models.FormDefinition, error)
	SaveFormDefinition(ctx context.Context, form *models.FormDefinition, actor *models.AdminClaims, ip string) (*models.FormDefinition, error)
	UpdateFormStatus(ctx context.Context, formID uuid.UUID, status string, actor *models.AdminClaims, ip string) error

	// Listings
	ListListings(ctx context.Context, status string, limit, offset int) ([]*models.ProductListing, int64, error)
	GetListing(ctx context.Context, id uuid.UUID) (*models.ProductListing, error)
	CreateListing(ctx context.Context, listing *models.ProductListing, actor *models.AdminClaims, ip string) (*models.ProductListing, error)
	UpdateListing(ctx context.Context, id uuid.UUID, listing *models.ProductListing, actor *models.AdminClaims, ip string) (*models.ProductListing, error)
	DeleteListing(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error
	UpdateListingApproval(ctx context.Context, id uuid.UUID, approvalStatus string, actor *models.AdminClaims, ip string) error
	UpdateListingApprovalWithNotes(ctx context.Context, id uuid.UUID, approvalStatus, reviewNotes string, actor *models.AdminClaims, ip string) error
	UpdateListingStatus(ctx context.Context, id uuid.UUID, isActive bool, actor *models.AdminClaims, ip string) error
	AddListingImage(ctx context.Context, id uuid.UUID, imageURL string, actor *models.AdminClaims, ip string) error
	RemoveListingImage(ctx context.Context, id uuid.UUID, imageURL string, actor *models.AdminClaims, ip string) error

	// Orders
	ListOrders(ctx context.Context, status, search string, limit, offset int) ([]*models.AdminOrder, int64, error)
	GetOrder(ctx context.Context, id uuid.UUID) (*models.AdminOrder, error)
	GetOrderStatusHistory(ctx context.Context, id uuid.UUID) ([]*models.OrderStatusHistory, error)
	ResolveOrderDispute(ctx context.Context, id uuid.UUID, resolution string, actor *models.AdminClaims, ip string) error

	// Requests & Quotes
	ListQuotationRequests(ctx context.Context, status string, limit, offset int) ([]*models.QuotationRequest, int64, error)
	GetQuotationRequest(ctx context.Context, id uuid.UUID) (*models.QuotationRequest, error)

	// Payments & Commission
	ListPayments(ctx context.Context, paymentType, status string, limit, offset int) ([]*models.PaymentRecord, int64, error)
	ListCommissionRules(ctx context.Context) ([]*models.CommissionRule, error)
	SetCommissionRule(ctx context.Context, rule *models.CommissionRule, actor *models.AdminClaims, ip string) error

	// Admin Management
	ListAdmins(ctx context.Context) ([]*models.AdminUser, error)
	CreateAdmin(ctx context.Context, admin *models.AdminUser, password string, actor *models.AdminClaims, ip string) (*models.AdminUser, error)
	UpdateAdmin(ctx context.Context, admin *models.AdminUser, actor *models.AdminClaims, ip string) (*models.AdminUser, error)

	// Audit Logs
	ListAuditLogs(ctx context.Context, entityType, action string, limit, offset int) ([]*models.AuditLog, int64, error)

	// Settings
	GetSettings(ctx context.Context) (map[string]interface{}, error)
	UpdateSetting(ctx context.Context, key string, val interface{}, actor *models.AdminClaims, ip string) error

	// Notifications
	ListNotifications(ctx context.Context, limit, offset int) ([]*models.AdminNotification, int64, error)
	CreateNotification(ctx context.Context, notif *models.AdminNotification, actor *models.AdminClaims, ip string) error
	MarkNotificationRead(ctx context.Context, id uuid.UUID) error

	// Listing & Price Change Requests
	ListListingUpdateRequests(ctx context.Context, status string, limit, offset int) ([]*models.ListingUpdateRequest, int64, error)
	GetListingUpdateRequest(ctx context.Context, id uuid.UUID) (*models.ListingUpdateRequest, error)
	ReviewListingUpdateRequest(ctx context.Context, id uuid.UUID, status, adminNotes string, actor *models.AdminClaims, ip string) error

	// Dynamic Service Components & Requirements (Phase 2)
	ListServiceComponents(ctx context.Context, onlyActive bool) ([]*models.ServiceComponent, error)
	GetServiceComponent(ctx context.Context, id uuid.UUID) (*models.ServiceComponent, error)
	CreateServiceComponent(ctx context.Context, req *models.CreateServiceComponentRequest, actor *models.AdminClaims, ip string) (*models.ServiceComponent, error)
	UpdateServiceComponent(ctx context.Context, id uuid.UUID, req *models.UpdateServiceComponentRequest, actor *models.AdminClaims, ip string) (*models.ServiceComponent, error)
	DeleteServiceComponent(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) (bool, error)
	ListComponentsForService(ctx context.Context, serviceID uuid.UUID) ([]*models.ServiceComponentMapping, error)
	ListServicesForComponent(ctx context.Context, componentID uuid.UUID) ([]map[string]interface{}, error)
	MapComponentToService(ctx context.Context, serviceID uuid.UUID, req *models.MapComponentRequest, actor *models.AdminClaims, ip string) error
	RemoveComponentFromService(ctx context.Context, serviceID, componentID uuid.UUID, actor *models.AdminClaims, ip string) error
	ListRequirementFields(ctx context.Context, componentID uuid.UUID) ([]*models.ComponentRequirementField, error)
	CreateRequirementField(ctx context.Context, componentID uuid.UUID, req *models.CreateRequirementFieldRequest, actor *models.AdminClaims, ip string) (*models.ComponentRequirementField, error)
	UpdateRequirementField(ctx context.Context, id uuid.UUID, req *models.CreateRequirementFieldRequest, actor *models.AdminClaims, ip string) (*models.ComponentRequirementField, error)
	ReorderRequirementFields(ctx context.Context, componentID uuid.UUID, fieldIDs []uuid.UUID, actor *models.AdminClaims, ip string) error
	DeleteRequirementField(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error

	// Incident Support Services
	ListIncidentSupportServices(ctx context.Context, onlyActive bool) ([]*models.IncidentSupportService, error)
	GetIncidentSupportServicesForService(ctx context.Context, serviceID uuid.UUID) ([]*models.MainServiceIncidentMapping, error)
	MapIncidentServiceToMainService(ctx context.Context, mapping *models.MainServiceIncidentMapping, actor *models.AdminClaims, ip string) error
	RemoveIncidentServiceFromMainService(ctx context.Context, mainServiceID, incidentServiceID uuid.UUID, actor *models.AdminClaims, ip string) error

	// Document Preview / Signed URL
	GetDocumentSignedURL(ctx context.Context, vaultPath string) (string, error)
}

type adminService struct {
	store             database.Store
	docStorage        storage.DocumentStorage
	jwtSecret         []byte
	jwtExpiryMinutes  int
	refreshExpiryDays int
}

func NewService(store database.Store, jwtSecret string, jwtExpiryMinutes, refreshExpiryDays int) Service {
	return NewServiceWithStorage(store, storage.UnconfiguredDocumentStorage{}, jwtSecret, jwtExpiryMinutes, refreshExpiryDays)
}

func NewServiceWithStorage(store database.Store, docStorage storage.DocumentStorage, jwtSecret string, jwtExpiryMinutes, refreshExpiryDays int) Service {
	if jwtExpiryMinutes <= 0 {
		jwtExpiryMinutes = 60
	}
	if refreshExpiryDays <= 0 {
		refreshExpiryDays = 30
	}
	if docStorage == nil {
		docStorage = storage.UnconfiguredDocumentStorage{}
	}
	return &adminService{
		store:             store,
		docStorage:        docStorage,
		jwtSecret:         []byte(jwtSecret),
		jwtExpiryMinutes:  jwtExpiryMinutes,
		refreshExpiryDays: refreshExpiryDays,
	}
}

// -----------------------------------------------------------------------------
// Authentication Logic
// -----------------------------------------------------------------------------

func (s *adminService) Login(ctx context.Context, identifier, password, ipAddress string) (*models.AdminAuthResponse, error) {
	admin, err := s.store.Admin().FindAdminByEmailOrPhone(ctx, identifier)
	if err != nil {
		return nil, ErrInvalidCredentials
	}

	if !admin.IsActive {
		return nil, ErrAdminInactive
	}

	if admin.LockedUntil != nil && time.Now().UTC().Before(*admin.LockedUntil) {
		return nil, ErrAdminLocked
	}

	// Compare bcrypt password hash
	if err := bcrypt.CompareHashAndPassword([]byte(admin.PasswordHash), []byte(password)); err != nil {
		// Increment failed attempts
		lockoutThreshold := 5
		var lockUntil *time.Time
		if admin.FailedLoginAttempts+1 >= lockoutThreshold {
			t := time.Now().UTC().Add(15 * time.Minute)
			lockUntil = &t
		}
		_ = s.store.Admin().RecordAdminFailedLogin(ctx, admin.ID, lockUntil)
		return nil, ErrInvalidCredentials
	}

	// Reset failed attempts upon successful authentication
	_ = s.store.Admin().ResetAdminFailedLogins(ctx, admin.ID)

	// Generate tokens
	tokens, err := s.generateTokens(ctx, admin)
	if err != nil {
		return nil, err
	}

	// Audit log
	_ = s.logAction(ctx, admin.ID, admin.FullName, string(admin.Role), "LOGIN", "admin", admin.ID.String(), nil, nil, ipAddress)

	return &models.AdminAuthResponse{
		Admin:  admin,
		Tokens: tokens,
	}, nil
}

func (s *adminService) RefreshToken(ctx context.Context, refreshToken string) (*models.AuthTokens, error) {
	tokenHash := hashToken(refreshToken)
	session, err := s.store.Admin().FindAdminSessionByTokenHash(ctx, tokenHash)
	if err != nil {
		return nil, ErrInvalidRefreshToken
	}

	admin, err := s.store.Admin().FindAdminByID(ctx, session.AdminID)
	if err != nil || !admin.IsActive {
		return nil, ErrAdminInactive
	}

	// Revoke old session and issue new pair
	_ = s.store.Admin().RevokeAdminSession(ctx, session.ID)
	return s.generateTokens(ctx, admin)
}

func (s *adminService) Logout(ctx context.Context, refreshToken string) error {
	tokenHash := hashToken(refreshToken)
	session, err := s.store.Admin().FindAdminSessionByTokenHash(ctx, tokenHash)
	if err != nil {
		return nil
	}
	return s.store.Admin().RevokeAdminSession(ctx, session.ID)
}

func (s *adminService) GetAdminProfile(ctx context.Context, adminID uuid.UUID) (*models.AdminUser, error) {
	return s.store.Admin().FindAdminByID(ctx, adminID)
}

func (s *adminService) generateTokens(ctx context.Context, admin *models.AdminUser) (*models.AuthTokens, error) {
	now := time.Now().UTC()
	accessExpiry := now.Add(time.Duration(s.jwtExpiryMinutes) * time.Minute)

	claims := &models.AdminClaims{
		AdminID:  admin.ID.String(),
		Email:    admin.Email,
		Phone:    admin.Phone,
		FullName: admin.FullName,
		Role:     admin.Role,
		RegisteredClaims: jwt.RegisteredClaims{
			Subject:   admin.ID.String(),
			IssuedAt:  jwt.NewNumericDate(now),
			ExpiresAt: jwt.NewNumericDate(accessExpiry),
			Issuer:    "dodo-universe-admin-backend",
		},
	}

	token := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	signedAccess, err := token.SignedString(s.jwtSecret)
	if err != nil {
		return nil, fmt.Errorf("failed to sign admin access token: %w", err)
	}

	// Generate refresh token
	bytes := make([]byte, 32)
	_, _ = rand.Read(bytes)
	rawRefreshToken := hex.EncodeToString(bytes)
	tokenHash := hashToken(rawRefreshToken)

	session := &models.AdminSession{
		ID:        uuid.New(),
		AdminID:   admin.ID,
		TokenHash: tokenHash,
		ExpiresAt: now.AddDate(0, 0, s.refreshExpiryDays),
		CreatedAt: now,
	}

	if err := s.store.Admin().CreateAdminSession(ctx, session); err != nil {
		return nil, fmt.Errorf("failed to create admin session: %w", err)
	}

	return &models.AuthTokens{
		AccessToken:  signedAccess,
		RefreshToken: rawRefreshToken,
		TokenType:    "Bearer",
		ExpiresIn:    int64(s.jwtExpiryMinutes * 60),
	}, nil
}

func hashToken(token string) string {
	h := sha256.Sum256([]byte(token))
	return hex.EncodeToString(h[:])
}

func (s *adminService) logAction(ctx context.Context, adminID uuid.UUID, adminName, adminRole, action, entityType, entityID string, oldVal, newVal interface{}, ip string) error {
	var oldBytes, newBytes []byte
	if oldVal != nil {
		oldBytes, _ = json.Marshal(oldVal)
	}
	if newVal != nil {
		newBytes, _ = json.Marshal(newVal)
	}

	return s.store.Admin().CreateAuditLog(ctx, &models.AuditLog{
		ID:         uuid.New(),
		AdminID:    &adminID,
		AdminName:  adminName,
		AdminRole:  adminRole,
		Action:     action,
		EntityType: entityType,
		EntityID:   entityID,
		OldValues:  oldBytes,
		NewValues:  newBytes,
		IPAddress:  ip,
		CreatedAt:  time.Now().UTC(),
	})
}

// -----------------------------------------------------------------------------
// Dashboard Metrics
// -----------------------------------------------------------------------------

func (s *adminService) GetMetrics(ctx context.Context) (*models.AdminDashboardMetrics, error) {
	return s.store.Admin().GetDashboardMetrics(ctx)
}

// -----------------------------------------------------------------------------
// People Management
// -----------------------------------------------------------------------------

func (s *adminService) ListPeople(ctx context.Context, search string, limit, offset int) ([]*models.User, int64, error) {
	return s.store.Admin().ListPeople(ctx, search, limit, offset)
}

func (s *adminService) GetPersonDetails(ctx context.Context, id uuid.UUID) (*models.User, []*models.AdminOrder, []*models.VendorApplication, []*models.ProductListing, error) {
	return s.store.Admin().GetPersonDetails(ctx, id)
}

func (s *adminService) SetPersonStatus(ctx context.Context, id uuid.UUID, isSuspended bool, actor *models.AdminClaims, ip string) error {
	action := "ACTIVATE"
	if isSuspended {
		action = "SUSPEND"
	}
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().SetPersonStatus(ctx, id, isSuspended)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), action, "user", id.String(), nil, map[string]bool{"suspended": isSuspended}, ip)
	}
	return err
}

// -----------------------------------------------------------------------------
// Vendor Applications
// -----------------------------------------------------------------------------

func (s *adminService) ListVendorApplications(ctx context.Context, status string, limit, offset int) ([]*models.VendorApplication, int64, error) {
	return s.store.Admin().ListVendorApplications(ctx, status, limit, offset)
}

func (s *adminService) GetVendorApplication(ctx context.Context, id uuid.UUID) (*models.VendorApplication, error) {
	return s.store.Admin().GetVendorApplication(ctx, id)
}

func toF64(v interface{}) float64 {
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
		var f float64
		_, _ = fmt.Sscanf(val, "%f", &f)
		return f
	default:
		return 0.0
	}
}

func (s *adminService) ApproveVendorApplication(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error {
	app, err := s.store.Admin().GetVendorApplication(ctx, id)
	if err != nil {
		return err
	}
	actorID, _ := uuid.Parse(actor.AdminID)
	app.Status = "approved"
	app.ReviewedBy = &actorID
	err = s.store.Admin().UpdateVendorApplication(ctx, app)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "APPROVE", "vendor_application", id.String(), nil, app, ip)

		// Automatically create or activate approved vendor product listings for customized catalogue items
		var sData map[string]interface{}
		if len(app.SubmittedData) > 0 && json.Unmarshal(app.SubmittedData, &sData) == nil {
			allCats, _ := s.store.Admin().ListCategories(ctx)
			catMap := make(map[uuid.UUID]*models.ServiceCategory)
			for _, c := range allCats {
				catMap[c.ID] = c
			}
			existingListings, _ := s.store.Vendor().ListVendorListings(ctx, app.UserID)

			if customRaw, ok := sData["customized_listings"].(map[string]interface{}); ok && len(customRaw) > 0 {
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
					title, _ := itemMap["product_name"].(string)
					if title == "" {
						title, _ = itemMap["item_name"].(string)
					}
					if (title == "" || title == "Product Listing" || len(title) == 36) && catMap[catID] != nil {
						title = catMap[catID].Name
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

					var existingID *uuid.UUID
					for _, el := range existingListings {
						if el.CategoryID == catID {
							existingID = &el.ID
							break
						}
					}

					if existingID != nil {
						_ = s.store.Admin().UpdateListingApproval(ctx, *existingID, "approved")
						_ = s.store.Admin().UpdateListingActiveStatus(ctx, *existingID, true)
					} else {
						listing := &models.ProductListing{
							ID:               uuid.New(),
							VendorID:         app.UserID,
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
							IsActive:         true,
							ApprovalStatus:   "approved",
							CreatedAt:        time.Now().UTC(),
							UpdatedAt:        time.Now().UTC(),
						}
						_ = s.store.Vendor().CreateListing(ctx, listing)
					}
				}
			}

			// Also process selected_subcategories if any were not included in customized_listings
			if subCatsRaw, ok := sData["selected_subcategories"].([]interface{}); ok {
				existingListings, _ = s.store.Vendor().ListVendorListings(ctx, app.UserID)
				for _, subRaw := range subCatsRaw {
					subIDStr, _ := subRaw.(string)
					subID, err := uuid.Parse(subIDStr)
					if err != nil {
						continue
					}
					alreadyExists := false
					for _, el := range existingListings {
						if el.CategoryID == subID {
							alreadyExists = true
							_ = s.store.Admin().UpdateListingApproval(ctx, el.ID, "approved")
							_ = s.store.Admin().UpdateListingActiveStatus(ctx, el.ID, true)
							break
						}
					}
					if alreadyExists {
						continue
					}
					c, exists := catMap[subID]
					if !exists {
						continue
					}
					title := c.Name
					listingType := "direct_order"
					if c.CategoryType == "bookable_service" || c.CategoryType == "appointment_booking" {
						listingType = "appointment_booking"
					} else if c.CategoryType == "direct_enquiry" {
						listingType = "direct_enquiry"
					}

					var rules map[string]interface{}
					if len(c.BookingRules) > 0 {
						_ = json.Unmarshal(c.BookingRules, &rules)
					}
					regP := toF64(rules["price"])
					if regP == 0 {
						regP = toF64(rules["regular_price"])
					}
					unit, _ := rules["pricing_unit"].(string)
					if unit == "" {
						unit = "piece"
					}
					moq := toF64(rules["min_order_quantity"])
					if moq <= 0 {
						moq = 1.0
					}
					var defaultStock float64 = 9999
					listing := &models.ProductListing{
						ID:               uuid.New(),
						VendorID:         app.UserID,
						CategoryID:       subID,
						Title:            title,
						Description:      c.Description,
						ListingType:      listingType,
						UnitPrice:        regP,
						RegularPrice:     regP,
						DiscountType:     "none",
						DiscountValue:    0,
						FinalPrice:       regP,
						PricingUnit:      unit,
						MinOrderQuantity: moq,
						AvailableStock:   &defaultStock,
						IsActive:         true,
						ApprovalStatus:   "approved",
						CreatedAt:        time.Now().UTC(),
						UpdatedAt:        time.Now().UTC(),
					}
					_ = s.store.Vendor().CreateListing(ctx, listing)
				}
			}
		}
	}
	return err
}

func (s *adminService) RejectVendorApplication(ctx context.Context, id uuid.UUID, reason string, actor *models.AdminClaims, ip string) error {
	app, err := s.store.Admin().GetVendorApplication(ctx, id)
	if err != nil {
		return err
	}
	actorID, _ := uuid.Parse(actor.AdminID)
	app.Status = "rejected"
	app.RejectionReason = reason
	app.ReviewedBy = &actorID
	err = s.store.Admin().UpdateVendorApplication(ctx, app)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REJECT", "vendor_application", id.String(), nil, app, ip)
		existingListings, _ := s.store.Vendor().ListVendorListings(ctx, app.UserID)
		for _, el := range existingListings {
			catMatch := false
			if app.CategoryID != nil && el.CategoryID == *app.CategoryID {
				catMatch = true
			}
			if el.ApprovalStatus == "pending" || catMatch {
				_ = s.store.Admin().UpdateListingApproval(ctx, el.ID, "rejected")
				_ = s.store.Admin().UpdateListingActiveStatus(ctx, el.ID, false)
			}
		}
	}
	return err
}

func (s *adminService) DeleteVendorApplication(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error {
	app, err := s.store.Admin().GetVendorApplication(ctx, id)
	if err != nil {
		return err
	}
	actorID, _ := uuid.Parse(actor.AdminID)
	err = s.store.Admin().DeleteVendorApplication(ctx, id)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "DELETE", "vendor_application", id.String(), app, nil, ip)
	}
	return err
}

func (s *adminService) RequestInfoVendorApplication(ctx context.Context, id uuid.UUID, notes string, actor *models.AdminClaims, ip string) error {
	app, err := s.store.Admin().GetVendorApplication(ctx, id)
	if err != nil {
		return err
	}
	actorID, _ := uuid.Parse(actor.AdminID)
	app.Status = "info_requested"
	app.InfoRequestNotes = notes
	app.ReviewedBy = &actorID
	err = s.store.Admin().UpdateVendorApplication(ctx, app)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REQUEST_INFO", "vendor_application", id.String(), nil, app, ip)
	}
	return err
}

func (s *adminService) ListGlobalVendorRegistrations(ctx context.Context, status string, limit, offset int) ([]*models.GlobalVendorRegistration, int64, error) {
	return s.store.Admin().ListGlobalVendorRegistrations(ctx, status, limit, offset)
}

func (s *adminService) GetGlobalVendorRegistration(ctx context.Context, id uuid.UUID) (*models.GlobalVendorRegistration, error) {
	return s.store.Admin().GetGlobalVendorRegistration(ctx, id)
}

func (s *adminService) ReviewGlobalVendorRegistration(ctx context.Context, id uuid.UUID, status, rejectionReason, reviewNotes string, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().ReviewGlobalVendorRegistration(ctx, id, status, rejectionReason, reviewNotes, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REVIEW_GLOBAL_VENDOR", "global_vendor_registration", id.String(), nil, map[string]string{
			"status":           status,
			"rejection_reason": rejectionReason,
			"review_notes":     reviewNotes,
		}, ip)
	}
	return err
}

func (s *adminService) SuspendGlobalVendorRegistration(ctx context.Context, id uuid.UUID, reason string, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().SuspendGlobalVendorRegistration(ctx, id, reason, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "SUSPEND_GLOBAL_VENDOR", "global_vendor_registration", id.String(), nil, map[string]string{
			"reason": reason,
		}, ip)
	}
	return err
}

func (s *adminService) UnsuspendGlobalVendorRegistration(ctx context.Context, id uuid.UUID, notes string, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().UnsuspendGlobalVendorRegistration(ctx, id, notes, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "UNSUSPEND_GLOBAL_VENDOR", "global_vendor_registration", id.String(), nil, map[string]string{
			"notes": notes,
		}, ip)
	}
	return err
}

func (s *adminService) RequestGlobalVendorCorrection(ctx context.Context, req *models.GlobalVendorCorrectionRequest, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	req.AdminID = actorID
	err := s.store.Admin().RequestGlobalVendorCorrection(ctx, req)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REQUEST_VENDOR_CORRECTION", "global_vendor_correction_requests", req.ID.String(), nil, req, ip)
	}
	return err
}

func (s *adminService) ListGlobalVendorCorrections(ctx context.Context, registrationID uuid.UUID) ([]*models.GlobalVendorCorrectionRequest, error) {
	return s.store.Admin().ListGlobalVendorCorrections(ctx, registrationID)
}

func (s *adminService) ReviewGlobalVendorCorrection(ctx context.Context, correctionID uuid.UUID, confirmed bool, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().ReviewGlobalVendorCorrection(ctx, correctionID, confirmed, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REVIEW_VENDOR_CORRECTION", "global_vendor_correction_requests", correctionID.String(), nil, map[string]interface{}{
			"confirmed": confirmed,
		}, ip)
	}
	return err
}

func (s *adminService) DirectEditGlobalVendorRegistration(ctx context.Context, registrationID uuid.UUID, reason string, changes map[string]interface{}, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().DirectEditGlobalVendorRegistration(ctx, registrationID, reason, changes, actorID, actor.FullName)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "DIRECT_EDIT_GLOBAL_VENDOR", "global_vendor_registration", registrationID.String(), nil, map[string]interface{}{
			"reason":  reason,
			"changes": changes,
		}, ip)
	}
	return err
}

func (s *adminService) ListGlobalVendorHistory(ctx context.Context, registrationID uuid.UUID) ([]*models.GlobalVendorRegistrationHistory, error) {
	return s.store.Admin().ListGlobalVendorHistory(ctx, registrationID)
}

func (s *adminService) TriggerGlobalFormReverification(ctx context.Context, formVersion int, deadline *time.Time, reason string, actor *models.AdminClaims, ip string) (int, error) {
	actorID, _ := uuid.Parse(actor.AdminID)
	count, err := s.store.Admin().TriggerGlobalFormReverification(ctx, formVersion, deadline, reason, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "TRIGGER_GLOBAL_REVERIFICATION", "form_definition", "", nil, map[string]interface{}{
			"form_version":     formVersion,
			"affected_vendors": count,
			"reason":           reason,
		}, ip)
	}
	return count, err
}

func (s *adminService) ListCategorySuggestions(ctx context.Context, status string, limit, offset int) ([]*models.VendorCategorySuggestion, int64, error) {
	return s.store.Admin().ListCategorySuggestions(ctx, status, limit, offset)
}

func (s *adminService) ApproveCategorySuggestion(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) (*models.ServiceCategory, error) {
	actorID, _ := uuid.Parse(actor.AdminID)
	cat, err := s.store.Admin().ApproveCategorySuggestion(ctx, id, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "APPROVE_CATEGORY_SUGGESTION", "vendor_category_suggestion", id.String(), nil, cat, ip)
	}
	return cat, err
}

func (s *adminService) RejectCategorySuggestion(ctx context.Context, id uuid.UUID, notes string, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().RejectCategorySuggestion(ctx, id, notes, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REJECT_CATEGORY_SUGGESTION", "vendor_category_suggestion", id.String(), nil, map[string]string{"notes": notes}, ip)
	}
	return err
}

// -----------------------------------------------------------------------------
// Services & Categories Tree Hierarchy
// -----------------------------------------------------------------------------

func (s *adminService) ListCategoriesTree(ctx context.Context) ([]*models.ServiceCategory, error) {
	flat, err := s.store.Admin().ListCategories(ctx)
	if err != nil {
		return nil, err
	}

	categoryMap := make(map[uuid.UUID]*models.ServiceCategory)
	for _, c := range flat {
		categoryMap[c.ID] = c
	}

	rootCategories := make([]*models.ServiceCategory, 0)
	for _, c := range flat {
		if c.ParentID == nil {
			rootCategories = append(rootCategories, c)
		} else {
			if parent, exists := categoryMap[*c.ParentID]; exists {
				parent.Children = append(parent.Children, c)
			} else {
				rootCategories = append(rootCategories, c)
			}
		}
	}

	return rootCategories, nil
}

func (s *adminService) CreateCategory(ctx context.Context, cat *models.ServiceCategory, actor *models.AdminClaims, ip string) (*models.ServiceCategory, error) {
	if cat.Slug == "" {
		cat.Slug = strings.ToLower(strings.ReplaceAll(cat.Name, " ", "-"))
	}
	err := s.store.Admin().CreateCategory(ctx, cat)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "CREATE", "category", cat.ID.String(), nil, cat, ip)
	}
	return cat, err
}

func (s *adminService) UpdateCategory(ctx context.Context, cat *models.ServiceCategory, actor *models.AdminClaims, ip string) (*models.ServiceCategory, error) {
	err := s.store.Admin().UpdateCategory(ctx, cat)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "UPDATE", "category", cat.ID.String(), nil, cat, ip)
	}
	return cat, err
}

func (s *adminService) DeleteCategory(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error {
	err := s.store.Admin().DeleteCategory(ctx, id)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "DELETE", "category", id.String(), nil, nil, ip)
	}
	return err
}

// -----------------------------------------------------------------------------
// Dynamic Form Definitions (Global Registration + Main Service Verification Only)
// -----------------------------------------------------------------------------

func (s *adminService) ListFormDefinitions(ctx context.Context) ([]*models.FormDefinition, error) {
	return s.store.Admin().ListFormDefinitions(ctx)
}

func (s *adminService) GetFormDefinition(ctx context.Context, categoryID *uuid.UUID) (*models.FormDefinition, error) {
	return s.store.Admin().GetFormDefinition(ctx, categoryID)
}

func (s *adminService) GetComponentFormDefinition(ctx context.Context, componentID uuid.UUID) (*models.FormDefinition, error) {
	return s.store.Admin().GetComponentFormDefinition(ctx, componentID)
}

func (s *adminService) SaveFormDefinition(ctx context.Context, form *models.FormDefinition, actor *models.AdminClaims, ip string) (*models.FormDefinition, error) {
	actorID, _ := uuid.Parse(actor.AdminID)
	form.CreatedBy = &actorID
	err := s.store.Admin().SaveFormDefinition(ctx, form)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "SAVE", "form_definition", form.ID.String(), nil, form, ip)
	}
	return form, err
}

func (s *adminService) UpdateFormStatus(ctx context.Context, formID uuid.UUID, status string, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().UpdateFormStatus(ctx, formID, status)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "UPDATE_STATUS", "form_definition", formID.String(), nil, map[string]string{"status": status}, ip)
	}
	return err
}

// -----------------------------------------------------------------------------
// Listings
// -----------------------------------------------------------------------------

func (s *adminService) ListListings(ctx context.Context, status string, limit, offset int) ([]*models.ProductListing, int64, error) {
	return s.store.Admin().ListListings(ctx, status, limit, offset)
}

func (s *adminService) GetListing(ctx context.Context, id uuid.UUID) (*models.ProductListing, error) {
	return s.store.Admin().GetListing(ctx, id)
}

func (s *adminService) CreateListing(ctx context.Context, listing *models.ProductListing, actor *models.AdminClaims, ip string) (*models.ProductListing, error) {
	if listing.ID == uuid.Nil {
		listing.ID = uuid.New()
	}
	if listing.ApprovalStatus == "" {
		listing.ApprovalStatus = "approved"
	}
	err := s.store.Admin().CreateListing(ctx, listing)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "CREATE_LISTING", "listing", listing.ID.String(), nil, listing, ip)
	}
	return listing, err
}

func (s *adminService) UpdateListing(ctx context.Context, id uuid.UUID, listing *models.ProductListing, actor *models.AdminClaims, ip string) (*models.ProductListing, error) {
	err := s.store.Admin().UpdateListing(ctx, id, listing)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "UPDATE_LISTING", "listing", id.String(), nil, listing, ip)
	}
	return listing, err
}

func (s *adminService) DeleteListing(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error {
	err := s.store.Admin().DeleteListing(ctx, id)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "DELETE_LISTING", "listing", id.String(), nil, nil, ip)
	}
	return err
}

func (s *adminService) AddListingImage(ctx context.Context, id uuid.UUID, imageURL string, actor *models.AdminClaims, ip string) error {
	err := s.store.Admin().AddListingImage(ctx, id, imageURL)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "ADD_LISTING_IMAGE", "listing", id.String(), nil, map[string]string{"image_url": imageURL}, ip)
	}
	return err
}

func (s *adminService) RemoveListingImage(ctx context.Context, id uuid.UUID, imageURL string, actor *models.AdminClaims, ip string) error {
	err := s.store.Admin().RemoveListingImage(ctx, id, imageURL)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REMOVE_LISTING_IMAGE", "listing", id.String(), nil, map[string]string{"image_url": imageURL}, ip)
	}
	return err
}

func (s *adminService) UpdateListingApproval(ctx context.Context, id uuid.UUID, approvalStatus string, actor *models.AdminClaims, ip string) error {
	return s.UpdateListingApprovalWithNotes(ctx, id, approvalStatus, "", actor, ip)
}

func (s *adminService) UpdateListingApprovalWithNotes(ctx context.Context, id uuid.UUID, approvalStatus, reviewNotes string, actor *models.AdminClaims, ip string) error {
	switch approvalStatus {
	case "approved", "rejected", "changes_requested", "pending":
	default:
		return fmt.Errorf("invalid approval status: %s", approvalStatus)
	}

	existing, getErr := s.store.Admin().GetListing(ctx, id)
	var prevStatus, prevNotes string
	if getErr == nil && existing != nil {
		prevStatus = existing.ApprovalStatus
		prevNotes = existing.ReviewNotes
	}
	err := s.store.Admin().UpdateListingApprovalWithNotes(ctx, id, approvalStatus, reviewNotes)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "APPROVE_LISTING", "listing", id.String(), nil, map[string]string{"approval": approvalStatus, "review_notes": reviewNotes}, ip)

		// Emit a single vendor notification only when the moderation outcome actually changes.
		if getErr == nil && existing != nil && existing.VendorID != uuid.Nil {
			statusChanged := prevStatus != approvalStatus
			notesChanged := reviewNotes != "" && prevNotes != reviewNotes
			if (statusChanged || notesChanged) && (approvalStatus == "approved" || approvalStatus == "rejected" || approvalStatus == "changes_requested") {
				var notifType, title, msg string
				switch approvalStatus {
				case "approved":
					notifType = "listing_approved"
					title = fmt.Sprintf("Listing Approved: %s", existing.Title)
					msg = fmt.Sprintf("Your listing \"%s\" has been approved and is now live for customers.", existing.Title)
				case "rejected":
					notifType = "listing_rejected"
					title = fmt.Sprintf("Listing Rejected: %s", existing.Title)
					msg = fmt.Sprintf("Your listing \"%s\" was rejected.", existing.Title)
					if reviewNotes != "" {
						msg = fmt.Sprintf("%s Reason: %s", msg, reviewNotes)
					}
				case "changes_requested":
					notifType = "listing_changes_requested"
					title = fmt.Sprintf("Changes Requested: %s", existing.Title)
					msg = fmt.Sprintf("Admin requested changes on \"%s\".", existing.Title)
					if reviewNotes != "" {
						msg = fmt.Sprintf("%s Notes: %s", msg, reviewNotes)
					}
				}
				metaBytes, _ := json.Marshal(map[string]string{
					"recipient_role":  "vendor",
					"listing_id":      existing.ID.String(),
					"approval_status": approvalStatus,
					"review_notes":    reviewNotes,
				})
				_ = s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
					UserID:           existing.VendorID,
					NotificationType: notifType,
					Title:            title,
					Message:          msg,
					Metadata:         metaBytes,
					ActionType:       "listing_moderation",
				})
			}
		}
	}
	return err
}

func (s *adminService) UpdateListingStatus(ctx context.Context, id uuid.UUID, isActive bool, actor *models.AdminClaims, ip string) error {
	err := s.store.Admin().UpdateListingActiveStatus(ctx, id, isActive)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "UPDATE_LISTING_STATUS", "listing", id.String(), nil, map[string]bool{"active": isActive}, ip)
	}
	return err
}

// -----------------------------------------------------------------------------
// Orders
// -----------------------------------------------------------------------------

func (s *adminService) ListOrders(ctx context.Context, status, search string, limit, offset int) ([]*models.AdminOrder, int64, error) {
	return s.store.Admin().ListOrders(ctx, status, search, limit, offset)
}

func (s *adminService) GetOrder(ctx context.Context, id uuid.UUID) (*models.AdminOrder, error) {
	return s.store.Admin().GetOrder(ctx, id)
}

func (s *adminService) GetOrderStatusHistory(ctx context.Context, id uuid.UUID) ([]*models.OrderStatusHistory, error) {
	return s.store.Orders().GetStatusHistory(ctx, id)
}

func (s *adminService) ResolveOrderDispute(ctx context.Context, id uuid.UUID, resolution string, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().UpdateOrderDispute(ctx, id, resolution, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "RESOLVE_DISPUTE", "order", id.String(), nil, map[string]string{"resolution": resolution}, ip)
	}
	return err
}

// -----------------------------------------------------------------------------
// Requests & Quotations
// -----------------------------------------------------------------------------

func (s *adminService) ListQuotationRequests(ctx context.Context, status string, limit, offset int) ([]*models.QuotationRequest, int64, error) {
	return s.store.Admin().ListQuotationRequests(ctx, status, limit, offset)
}

func (s *adminService) GetQuotationRequest(ctx context.Context, id uuid.UUID) (*models.QuotationRequest, error) {
	return s.store.Admin().GetQuotationRequest(ctx, id)
}

// -----------------------------------------------------------------------------
// Payments & Commission
// -----------------------------------------------------------------------------

func (s *adminService) ListPayments(ctx context.Context, paymentType, status string, limit, offset int) ([]*models.PaymentRecord, int64, error) {
	return s.store.Admin().ListPayments(ctx, paymentType, status, limit, offset)
}

func (s *adminService) ListCommissionRules(ctx context.Context) ([]*models.CommissionRule, error) {
	return s.store.Admin().ListCommissionRules(ctx)
}

func (s *adminService) SetCommissionRule(ctx context.Context, rule *models.CommissionRule, actor *models.AdminClaims, ip string) error {
	err := s.store.Admin().SetCommissionRule(ctx, rule)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "SET_COMMISSION", "commission_rule", rule.ID.String(), nil, rule, ip)
	}
	return err
}

// -----------------------------------------------------------------------------
// Admin Management (Super Admin only)
// -----------------------------------------------------------------------------

func (s *adminService) ListAdmins(ctx context.Context) ([]*models.AdminUser, error) {
	return s.store.Admin().ListAdmins(ctx)
}

func (s *adminService) CreateAdmin(ctx context.Context, admin *models.AdminUser, password string, actor *models.AdminClaims, ip string) (*models.AdminUser, error) {
	hash, err := bcrypt.GenerateFromPassword([]byte(password), bcrypt.DefaultCost)
	if err != nil {
		return nil, fmt.Errorf("failed to hash password: %w", err)
	}
	admin.PasswordHash = string(hash)
	err = s.store.Admin().CreateAdmin(ctx, admin)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "CREATE_ADMIN", "admin", admin.ID.String(), nil, admin, ip)
	}
	return admin, err
}

func (s *adminService) UpdateAdmin(ctx context.Context, admin *models.AdminUser, actor *models.AdminClaims, ip string) (*models.AdminUser, error) {
	err := s.store.Admin().UpdateAdmin(ctx, admin)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "UPDATE_ADMIN", "admin", admin.ID.String(), nil, admin, ip)
	}
	return admin, err
}

// -----------------------------------------------------------------------------
// Audit Logs
// -----------------------------------------------------------------------------

func (s *adminService) ListAuditLogs(ctx context.Context, entityType, action string, limit, offset int) ([]*models.AuditLog, int64, error) {
	return s.store.Admin().ListAuditLogs(ctx, entityType, action, limit, offset)
}

// -----------------------------------------------------------------------------
// Settings
// -----------------------------------------------------------------------------

func (s *adminService) GetSettings(ctx context.Context) (map[string]interface{}, error) {
	return s.store.Admin().GetSettings(ctx)
}

func (s *adminService) UpdateSetting(ctx context.Context, key string, val interface{}, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().UpdateSetting(ctx, key, val, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "UPDATE_SETTING", "setting", key, nil, val, ip)
	}
	return err
}

// -----------------------------------------------------------------------------
// Notifications
// -----------------------------------------------------------------------------

func (s *adminService) ListNotifications(ctx context.Context, limit, offset int) ([]*models.AdminNotification, int64, error) {
	return s.store.Admin().ListNotifications(ctx, limit, offset)
}

func (s *adminService) CreateNotification(ctx context.Context, notif *models.AdminNotification, actor *models.AdminClaims, ip string) error {
	if actor != nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		notif.CreatedBy = &actorID
	}
	err := s.store.Admin().CreateNotification(ctx, notif)
	if err == nil && actor != nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "CREATE_NOTIFICATION", "notification", notif.ID.String(), nil, notif.Title, ip)
	}
	return err
}

func (s *adminService) MarkNotificationRead(ctx context.Context, id uuid.UUID) error {
	return s.store.Admin().MarkNotificationRead(ctx, id)
}

// -----------------------------------------------------------------------------
// Listing & Price Change Requests
// -----------------------------------------------------------------------------

func (s *adminService) ListListingUpdateRequests(ctx context.Context, status string, limit, offset int) ([]*models.ListingUpdateRequest, int64, error) {
	return s.store.Admin().ListListingUpdateRequests(ctx, status, limit, offset)
}

func (s *adminService) GetListingUpdateRequest(ctx context.Context, id uuid.UUID) (*models.ListingUpdateRequest, error) {
	return s.store.Admin().GetListingUpdateRequest(ctx, id)
}

func (s *adminService) ReviewListingUpdateRequest(ctx context.Context, id uuid.UUID, status, adminNotes string, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().ReviewListingUpdateRequest(ctx, id, status, adminNotes, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REVIEW_LISTING_UPDATE", "listing_update_request", id.String(), nil, map[string]string{"status": status, "notes": adminNotes}, ip)
	}
	return err
}

// -----------------------------------------------------------------------------
// Dynamic Service Components & Requirements (Phase 2)
// -----------------------------------------------------------------------------

func (s *adminService) ListServiceComponents(ctx context.Context, onlyActive bool) ([]*models.ServiceComponent, error) {
	return s.store.Packages().ListServiceComponents(ctx, onlyActive)
}

func (s *adminService) GetServiceComponent(ctx context.Context, id uuid.UUID) (*models.ServiceComponent, error) {
	return s.store.Packages().GetServiceComponent(ctx, id)
}

func (s *adminService) CreateServiceComponent(ctx context.Context, req *models.CreateServiceComponentRequest, actor *models.AdminClaims, ip string) (*models.ServiceComponent, error) {
	if req.ComponentKey == "" || req.DisplayName == "" {
		return nil, errors.New("component_key and display_name are required")
	}
	pType := req.PricingType
	if pType == "" {
		pType = models.PricingTypeUnitMultiplier
	}

	comp := &models.ServiceComponent{
		ID:               uuid.New(),
		ComponentKey:     strings.ToLower(strings.TrimSpace(req.ComponentKey)),
		DisplayName:      strings.TrimSpace(req.DisplayName),
		Description:      strings.TrimSpace(req.Description),
		IconName:         strings.TrimSpace(req.IconName),
		PricingType:      pType,
		IsActive:         true,
		RequiresApproval: req.RequiresApproval,
		SortOrder:        req.SortOrder,
	}

	if err := s.store.Packages().CreateServiceComponent(ctx, comp); err != nil {
		return nil, err
	}

	actorID, _ := uuid.Parse(actor.AdminID)
	_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "CREATE_SERVICE_COMPONENT", "service_component", comp.ID.String(), nil, comp, ip)

	return comp, nil
}

func (s *adminService) UpdateServiceComponent(ctx context.Context, id uuid.UUID, req *models.UpdateServiceComponentRequest, actor *models.AdminClaims, ip string) (*models.ServiceComponent, error) {
	existing, err := s.store.Packages().GetServiceComponent(ctx, id)
	if err != nil {
		return nil, err
	}

	oldCopy := *existing

	if req.DisplayName != "" {
		existing.DisplayName = strings.TrimSpace(req.DisplayName)
	}
	existing.Description = strings.TrimSpace(req.Description)
	existing.IconName = strings.TrimSpace(req.IconName)
	if req.PricingType != "" {
		existing.PricingType = req.PricingType
	}
	existing.IsActive = req.IsActive
	existing.RequiresApproval = req.RequiresApproval
	existing.SortOrder = req.SortOrder

	if err := s.store.Packages().UpdateServiceComponent(ctx, existing); err != nil {
		return nil, err
	}

	actorID, _ := uuid.Parse(actor.AdminID)
	_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "UPDATE_SERVICE_COMPONENT", "service_component", id.String(), oldCopy, existing, ip)

	return existing, nil
}

func (s *adminService) DeleteServiceComponent(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) (bool, error) {
	isHardDeleted, err := s.store.Packages().DeleteServiceComponent(ctx, id)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		action := "ARCHIVE_SERVICE_COMPONENT"
		if isHardDeleted {
			action = "DELETE_SERVICE_COMPONENT"
		}
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), action, "service_component", id.String(), nil, map[string]bool{"hard_deleted": isHardDeleted}, ip)
	}
	return isHardDeleted, err
}

func (s *adminService) ListComponentsForService(ctx context.Context, serviceID uuid.UUID) ([]*models.ServiceComponentMapping, error) {
	return s.store.Packages().ListComponentsForService(ctx, serviceID)
}

func (s *adminService) ListServicesForComponent(ctx context.Context, componentID uuid.UUID) ([]map[string]interface{}, error) {
	return s.store.Packages().ListServicesForComponent(ctx, componentID)
}

func (s *adminService) MapComponentToService(ctx context.Context, serviceID uuid.UUID, req *models.MapComponentRequest, actor *models.AdminClaims, ip string) error {
	if req.ComponentID == uuid.Nil {
		return errors.New("component_id is required")
	}

	priceControl := req.PriceControl
	if priceControl == "" {
		priceControl = models.PriceControlVendorConfigured
	}
	if priceControl == models.PriceControlAdminFixed && req.AdminFixedPrice < 0 {
		return errors.New("admin_fixed_price cannot be negative")
	}

	permittedTypes := req.PermittedPricingTypes
	if len(permittedTypes) == 0 {
		permittedTypes = []byte(`["fixed_flat", "unit_multiplier", "distance_matrix"]`)
	}

	mapping := &models.ServiceComponentMapping{
		ID:                    uuid.New(),
		MainServiceID:         serviceID,
		ComponentID:           req.ComponentID,
		IsMandatory:           req.IsMandatory,
		IsDefaultSelected:     req.IsDefaultSelected,
		IsChargeable:          req.IsChargeable,
		PriceControl:          priceControl,
		AdminFixedPrice:       req.AdminFixedPrice,
		PermittedPricingTypes: permittedTypes,
		AllowVendorInclusion:  req.AllowVendorInclusion,
		AllowVendorOptional:   req.AllowVendorOptional,
		AllowCustomerArranged: req.AllowCustomerArranged,
		AllowExclusion:        req.AllowExclusion,
		DependencyRules:       req.DependencyRules,
		MinQuantity:           req.MinQuantity,
		MaxQuantity:           req.MaxQuantity,
	}

	if err := s.store.Packages().MapComponentToService(ctx, mapping); err != nil {
		return err
	}

	actorID, _ := uuid.Parse(actor.AdminID)
	_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "MAP_SERVICE_COMPONENT", "service_component_mapping", mapping.ID.String(), nil, mapping, ip)

	return nil
}

func (s *adminService) RemoveComponentFromService(ctx context.Context, serviceID, componentID uuid.UUID, actor *models.AdminClaims, ip string) error {
	if err := s.store.Packages().RemoveComponentFromService(ctx, serviceID, componentID); err != nil {
		return err
	}

	actorID, _ := uuid.Parse(actor.AdminID)
	_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REMOVE_SERVICE_COMPONENT_MAPPING", "service_component_mapping", serviceID.String()+"_"+componentID.String(), nil, nil, ip)

	return nil
}

func (s *adminService) ListRequirementFields(ctx context.Context, componentID uuid.UUID) ([]*models.ComponentRequirementField, error) {
	return s.store.Packages().ListRequirementFields(ctx, componentID)
}

func (s *adminService) CreateRequirementField(ctx context.Context, componentID uuid.UUID, req *models.CreateRequirementFieldRequest, actor *models.AdminClaims, ip string) (*models.ComponentRequirementField, error) {
	if req.FieldKey == "" || req.FieldLabel == "" || req.FieldType == "" {
		return nil, errors.New("field_key, field_label, and field_type are required")
	}

	appliesTo := strings.TrimSpace(req.AppliesTo)
	if appliesTo == "" {
		appliesTo = models.AppliesToAlways
	}

	field := &models.ComponentRequirementField{
		ID:              uuid.New(),
		ComponentID:     componentID,
		FieldKey:        strings.ToLower(strings.TrimSpace(req.FieldKey)),
		FieldLabel:      strings.TrimSpace(req.FieldLabel),
		FieldType:       req.FieldType,
		IsRequired:      req.IsRequired,
		AppliesTo:       appliesTo,
		Placeholder:     strings.TrimSpace(req.Placeholder),
		HelpText:        strings.TrimSpace(req.HelpText),
		Options:         req.Options,
		ValidationRules: req.ValidationRules,
		SortOrder:       req.SortOrder,
	}

	if err := s.store.Packages().CreateRequirementField(ctx, field); err != nil {
		return nil, err
	}

	actorID, _ := uuid.Parse(actor.AdminID)
	_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "CREATE_REQUIREMENT_FIELD", "component_requirement_field", field.ID.String(), nil, field, ip)

	return field, nil
}

func (s *adminService) UpdateRequirementField(ctx context.Context, id uuid.UUID, req *models.CreateRequirementFieldRequest, actor *models.AdminClaims, ip string) (*models.ComponentRequirementField, error) {
	if req.FieldKey == "" || req.FieldLabel == "" || req.FieldType == "" {
		return nil, errors.New("field_key, field_label, and field_type are required")
	}
	appliesTo := strings.TrimSpace(req.AppliesTo)
	if appliesTo == "" {
		appliesTo = models.AppliesToAlways
	}
	field := &models.ComponentRequirementField{
		ID:              id,
		FieldKey:        strings.ToLower(strings.TrimSpace(req.FieldKey)),
		FieldLabel:      strings.TrimSpace(req.FieldLabel),
		FieldType:       req.FieldType,
		IsRequired:      req.IsRequired,
		AppliesTo:       appliesTo,
		Placeholder:     strings.TrimSpace(req.Placeholder),
		HelpText:        strings.TrimSpace(req.HelpText),
		Options:         req.Options,
		ValidationRules: req.ValidationRules,
		SortOrder:       req.SortOrder,
	}
	if err := s.store.Packages().UpdateRequirementField(ctx, field); err != nil {
		return nil, err
	}
	actorID, _ := uuid.Parse(actor.AdminID)
	_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "UPDATE_REQUIREMENT_FIELD", "component_requirement_field", id.String(), nil, field, ip)
	return field, nil
}

func (s *adminService) ReorderRequirementFields(ctx context.Context, componentID uuid.UUID, fieldIDs []uuid.UUID, actor *models.AdminClaims, ip string) error {
	if err := s.store.Packages().ReorderRequirementFields(ctx, componentID, fieldIDs); err != nil {
		return err
	}
	actorID, _ := uuid.Parse(actor.AdminID)
	_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REORDER_REQUIREMENT_FIELDS", "service_component", componentID.String(), nil, fieldIDs, ip)
	return nil
}

func (s *adminService) DeleteRequirementField(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error {
	if err := s.store.Packages().DeleteRequirementField(ctx, id); err != nil {
		return err
	}

	actorID, _ := uuid.Parse(actor.AdminID)
	_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "DELETE_REQUIREMENT_FIELD", "component_requirement_field", id.String(), nil, nil, ip)

	return nil
}

func (s *adminService) ListIncidentSupportServices(ctx context.Context, onlyActive bool) ([]*models.IncidentSupportService, error) {
	return s.store.Packages().ListIncidentSupportServices(ctx, onlyActive)
}

func (s *adminService) GetIncidentSupportServicesForService(ctx context.Context, serviceID uuid.UUID) ([]*models.MainServiceIncidentMapping, error) {
	return s.store.Packages().GetIncidentSupportServicesForService(ctx, serviceID)
}

func (s *adminService) MapIncidentServiceToMainService(ctx context.Context, mapping *models.MainServiceIncidentMapping, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Packages().MapIncidentServiceToMainService(ctx, mapping)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "MAP_INCIDENT_SERVICE", "main_service_incident_mappings", mapping.MainServiceID.String(), nil, mapping, ip)
	}
	return err
}

func (s *adminService) RemoveIncidentServiceFromMainService(ctx context.Context, mainServiceID, incidentServiceID uuid.UUID, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Packages().RemoveIncidentServiceFromMainService(ctx, mainServiceID, incidentServiceID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REMOVE_INCIDENT_SERVICE", "main_service_incident_mappings", mainServiceID.String(), nil, map[string]string{"incident_service_id": incidentServiceID.String()}, ip)
	}
	return err
}

func (s *adminService) GetDocumentSignedURL(ctx context.Context, vaultPath string) (string, error) {
	cleanPath := strings.TrimLeft(strings.TrimSpace(vaultPath), "/")
	if cleanPath == "" || strings.Contains(cleanPath, "..") || !strings.HasPrefix(cleanPath, "vault/") {
		return "", errors.New("invalid document path")
	}
	return s.docStorage.CreateSignedURL(ctx, cleanPath, 120)
}


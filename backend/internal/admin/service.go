package admin

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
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
	ApproveCategorySuggestion(ctx context.Context, id uuid.UUID, opts *database.ApproveSuggestionOptions, actor *models.AdminClaims, ip string) (*models.ServiceCategory, error)
	RequestChangesCategorySuggestion(ctx context.Context, id uuid.UUID, notes string, actor *models.AdminClaims, ip string) error
	RejectCategorySuggestion(ctx context.Context, id uuid.UUID, notes string, actor *models.AdminClaims, ip string) error

	// Categories
	ListCategoriesTree(ctx context.Context) ([]*models.ServiceCategory, error)
	CreateCategory(ctx context.Context, cat *models.ServiceCategory, actor *models.AdminClaims, ip string) (*models.ServiceCategory, error)
	UpdateCategory(ctx context.Context, cat *models.ServiceCategory, actor *models.AdminClaims, ip string) (*models.ServiceCategory, error)
	DeleteCategory(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error
	ArchiveMainService(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error
	RestoreMainService(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error
	GetCategoryDeleteImpact(ctx context.Context, id uuid.UUID) (*models.CategoryDeleteImpact, error)
	PermanentDeleteMainService(ctx context.Context, id uuid.UUID, req *models.PermanentDeleteCategoryRequest, actor *models.AdminClaims, ip string) (*models.PermanentDeleteResult, error)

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
	ReorderListingImages(ctx context.Context, id uuid.UUID, images []string, actor *models.AdminClaims, ip string) ([]string, error)
	UploadAdminImage(ctx context.Context, folder, filename string, r io.Reader, actor *models.AdminClaims, ip string) (string, error)

	// Inventory Monitoring
	GetInventoryOverview(ctx context.Context) (*AdminInventoryOverview, error)
	GetListingStockLedger(ctx context.Context, listingID uuid.UUID, limit, offset int) ([]*models.InventoryLedgerEntry, error)
	AdminAdjustListingStock(ctx context.Context, listingID uuid.UUID, req *models.AdjustStockRequest, actor *models.AdminClaims, ip string) (*models.ProductListing, error)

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
	ConfigureServiceAddons(ctx context.Context, mainServiceID uuid.UUID, req *models.ConfigureServiceAddonsRequest, actor *models.AdminClaims, ip string) ([]*models.ServiceComponentMapping, error)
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

	// Promotional Banners & Carousel Configuration
	ListPromotionalBanners(ctx context.Context) ([]*models.PromotionalBanner, error)
	GetPromotionalBanner(ctx context.Context, id uuid.UUID) (*models.PromotionalBanner, error)
	CreatePromotionalBanner(ctx context.Context, banner *models.PromotionalBanner, actor *models.AdminClaims, ip string) (*models.PromotionalBanner, error)
	UpdatePromotionalBanner(ctx context.Context, id uuid.UUID, banner *models.PromotionalBanner, actor *models.AdminClaims, ip string) (*models.PromotionalBanner, error)
	UpdatePromotionalBannerStatus(ctx context.Context, id uuid.UUID, isActive *bool, isPublished *bool, actor *models.AdminClaims, ip string) (*models.PromotionalBanner, error)
	DeletePromotionalBanner(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error
	GetBannerCarouselConfig(ctx context.Context) (models.BannerCarouselConfig, error)
	UpdateBannerCarouselConfig(ctx context.Context, raw interface{}, actor *models.AdminClaims, ip string) (models.BannerCarouselConfig, error)

	// Home Service Sections (Our Services & Popular Services)
	ListHomeServiceSections(ctx context.Context) (*models.HomeServiceSectionsResponse, error)
	UpdateHomeServiceSection(ctx context.Context, sectionType string, items []*models.HomeServiceSectionItem, actor *models.AdminClaims, ip string) ([]*models.HomeServiceSectionItem, error)
}

type adminService struct {
	store             database.Store
	docStorage        storage.DocumentStorage
	imageStorage      storage.ImageStorage
	jwtSecret         []byte
	jwtExpiryMinutes  int
	refreshExpiryDays int
}

func NewService(store database.Store, jwtSecret string, jwtExpiryMinutes, refreshExpiryDays int) Service {
	return NewServiceWithStorages(store, storage.UnconfiguredDocumentStorage{}, nil, jwtSecret, jwtExpiryMinutes, refreshExpiryDays)
}

func NewServiceWithStorage(store database.Store, docStorage storage.DocumentStorage, jwtSecret string, jwtExpiryMinutes, refreshExpiryDays int) Service {
	return NewServiceWithStorages(store, docStorage, nil, jwtSecret, jwtExpiryMinutes, refreshExpiryDays)
}

func NewServiceWithStorages(store database.Store, docStorage storage.DocumentStorage, imageStorage storage.ImageStorage, jwtSecret string, jwtExpiryMinutes, refreshExpiryDays int) Service {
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
		imageStorage:      imageStorage,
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
		if rerr := s.store.Admin().RecordAdminFailedLogin(ctx, admin.ID, lockUntil); rerr != nil {
			log.Printf("admin: failed to record failed login for admin %s: %v", admin.ID, rerr)
		}
		return nil, ErrInvalidCredentials
	}

	// Reset failed attempts upon successful authentication
	if rerr := s.store.Admin().ResetAdminFailedLogins(ctx, admin.ID); rerr != nil {
		log.Printf("admin: failed to reset failed login count for admin %s: %v", admin.ID, rerr)
	}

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
	if strings.TrimSpace(refreshToken) == "" {
		return nil, ErrInvalidRefreshToken
	}

	tokenHash := hashToken(refreshToken)
	var tokens *models.AuthTokens

	err := s.store.WithTx(ctx, func(tx database.Store) error {
		session, err := tx.Admin().FindAdminSessionByTokenHash(ctx, tokenHash)
		if err != nil || session == nil {
			return ErrInvalidRefreshToken
		}
		if session.RevokedAt != nil || time.Now().UTC().After(session.ExpiresAt) {
			return ErrInvalidRefreshToken
		}

		admin, err := tx.Admin().FindAdminByID(ctx, session.AdminID)
		if err != nil || admin == nil || !admin.IsActive {
			return ErrAdminInactive
		}

		// Revoke old session and issue new pair atomically inside the transaction
		if err := tx.Admin().RevokeAdminSession(ctx, session.ID); err != nil {
			return fmt.Errorf("failed to revoke previous admin session: %w", err)
		}

		newTokens, err := s.generateTokensWithStore(ctx, tx, admin)
		if err != nil {
			return err
		}
		tokens = newTokens
		return nil
	})
	if err != nil {
		return nil, err
	}
	return tokens, nil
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
	return s.generateTokensWithStore(ctx, s.store, admin)
}

func (s *adminService) generateTokensWithStore(ctx context.Context, store database.Store, admin *models.AdminUser) (*models.AuthTokens, error) {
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

	if err := store.Admin().CreateAdminSession(ctx, session); err != nil {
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

	err = s.store.WithTx(ctx, func(txStore database.Store) error {
		if uerr := txStore.Admin().UpdateVendorApplication(ctx, app); uerr != nil {
			return uerr
		}

		// Automatically create or activate approved vendor product listings for customized catalogue items
		var sData map[string]interface{}
		if len(app.SubmittedData) > 0 && json.Unmarshal(app.SubmittedData, &sData) == nil {
			allCats, cerr := txStore.Admin().ListCategories(ctx)
			if cerr != nil {
				return fmt.Errorf("failed to list categories while approving application %s: %w", id, cerr)
			}
			catMap := make(map[uuid.UUID]*models.ServiceCategory)
			for _, c := range allCats {
				catMap[c.ID] = c
			}
			existingListings, lerr := txStore.Vendor().ListVendorListings(ctx, app.UserID)
			if lerr != nil {
				return fmt.Errorf("failed to list existing vendor listings for %s: %w", app.UserID, lerr)
			}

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
						if uerr := txStore.Admin().UpdateListingApproval(ctx, *existingID, "approved"); uerr != nil {
							return fmt.Errorf("failed to approve listing %s: %w", *existingID, uerr)
						}
						if uerr := txStore.Admin().UpdateListingActiveStatus(ctx, *existingID, true); uerr != nil {
							return fmt.Errorf("failed to activate listing %s: %w", *existingID, uerr)
						}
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
						if cerr := txStore.Vendor().CreateListing(ctx, listing); cerr != nil {
							return fmt.Errorf("failed to create listing for category %s: %w", catID, cerr)
						}
					}
				}
			}

			// Note: selected_subcategories only grants vendor qualification/permission
			// to create listings under those categories. We intentionally do NOT
			// auto-create placeholder ₹0 / Stock 9999 ProductListing rows here;
			// vendors must explicitly add real products/services with actual pricing.
		}
		return nil
	})
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "APPROVE", "vendor_application", id.String(), nil, app, ip)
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
	err = s.store.WithTx(ctx, func(txStore database.Store) error {
		if uerr := txStore.Admin().UpdateVendorApplication(ctx, app); uerr != nil {
			return uerr
		}
		existingListings, lerr := txStore.Vendor().ListVendorListings(ctx, app.UserID)
		if lerr != nil {
			return fmt.Errorf("failed to list vendor listings for rejection of %s: %w", id, lerr)
		}
		for _, el := range existingListings {
			catMatch := false
			if app.CategoryID != nil && el.CategoryID == *app.CategoryID {
				catMatch = true
			}
			if el.ApprovalStatus == "pending" || catMatch {
				if uerr := txStore.Admin().UpdateListingApproval(ctx, el.ID, "rejected"); uerr != nil {
					return fmt.Errorf("failed to reject listing %s: %w", el.ID, uerr)
				}
				if uerr := txStore.Admin().UpdateListingActiveStatus(ctx, el.ID, false); uerr != nil {
					return fmt.Errorf("failed to deactivate listing %s: %w", el.ID, uerr)
				}
			}
		}
		return nil
	})
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REJECT", "vendor_application", id.String(), nil, app, ip)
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

func (s *adminService) ApproveCategorySuggestion(ctx context.Context, id uuid.UUID, opts *database.ApproveSuggestionOptions, actor *models.AdminClaims, ip string) (*models.ServiceCategory, error) {
	actorID, _ := uuid.Parse(actor.AdminID)
	cat, err := s.store.Admin().ApproveCategorySuggestion(ctx, id, opts, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "APPROVE_CATEGORY_SUGGESTION", "vendor_category_suggestion", id.String(), nil, cat, ip)
	}
	return cat, err
}

func (s *adminService) RequestChangesCategorySuggestion(ctx context.Context, id uuid.UUID, notes string, actor *models.AdminClaims, ip string) error {
	actorID, _ := uuid.Parse(actor.AdminID)
	err := s.store.Admin().RequestChangesCategorySuggestion(ctx, id, notes, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REQUEST_CHANGES_CATEGORY_SUGGESTION", "vendor_category_suggestion", id.String(), nil, map[string]string{"notes": notes}, ip)
	}
	return err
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
	if strings.TrimSpace(cat.Slug) == "" {
		cat.Slug = strings.ToLower(strings.ReplaceAll(strings.TrimSpace(cat.Name), " ", "-"))
	} else {
		cat.Slug = strings.ToLower(strings.TrimSpace(cat.Slug))
	}

	allCats, listErr := s.store.Admin().ListCategories(ctx)
	if listErr == nil {
		var parentSlug string
		existingSlugs := make(map[string]bool, len(allCats))
		for _, p := range allCats {
			existingSlugs[strings.ToLower(p.Slug)] = true

			// Check if this is the target parent
			if cat.ParentID != nil && *cat.ParentID != uuid.Nil && p.ID == *cat.ParentID {
				parentSlug = strings.ToLower(strings.TrimSpace(p.Slug))
				isRootMain := p.ParentID == nil || *p.ParentID == uuid.Nil
				isContainer := isRootMain || p.CategoryType == "" || p.CategoryType == "container" || p.CategoryType == "category_only"
				if !isContainer && p.AllowListings {
					return nil, errors.New("cannot add subcategories or child items inside a final service/product with cost")
				}
			}

			// Block exact duplicate active name under the same parent
			sameParent := (cat.ParentID == nil && p.ParentID == nil) ||
				(cat.ParentID != nil && p.ParentID != nil && *cat.ParentID == *p.ParentID)
			if sameParent && p.DeletedAt == nil && p.ArchivedAt == nil &&
				strings.EqualFold(strings.TrimSpace(p.Name), strings.TrimSpace(cat.Name)) {
				return nil, fmt.Errorf("a category or service named %q already exists here", strings.TrimSpace(cat.Name))
			}
		}

		// Auto-deduplicate global slug (e.g., same service name under two different subcategories)
		if existingSlugs[cat.Slug] {
			base := cat.Slug
			if parentSlug != "" && !existingSlugs[parentSlug+"-"+base] {
				cat.Slug = parentSlug + "-" + base
			} else {
				for i := 2; i <= 1000; i++ {
					candidate := fmt.Sprintf("%s-%d", base, i)
					if !existingSlugs[candidate] {
						cat.Slug = candidate
						break
					}
				}
			}
		}
	}

	err := s.store.Admin().CreateCategory(ctx, cat)
	if err == nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "CREATE", "category", cat.ID.String(), nil, cat, ip)
	}
	return cat, err
}

func (s *adminService) UpdateCategory(ctx context.Context, cat *models.ServiceCategory, actor *models.AdminClaims, ip string) (*models.ServiceCategory, error) {
	// Prevent converting a parent folder that already has children into a leaf service/product.
	isLeafTarget := cat.ParentID != nil && *cat.ParentID != uuid.Nil &&
		cat.CategoryType != "container" && cat.CategoryType != "category_only"
	if isLeafTarget {
		allCats, err := s.store.Admin().ListCategories(ctx)
		if err == nil {
			for _, child := range allCats {
				if child.ParentID != nil && *child.ParentID == cat.ID && child.DeletedAt == nil {
					return nil, errors.New("cannot convert a subcategory with child items into a final service/product")
				}
			}
		}
	}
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

func (s *adminService) ArchiveMainService(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error {
	if err := s.store.Admin().ArchiveMainService(ctx, id); err != nil {
		return err
	}
	if actor != nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "ARCHIVE", "main_service", id.String(), nil, nil, ip)
	}
	return nil
}

func (s *adminService) RestoreMainService(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error {
	if err := s.store.Admin().RestoreMainService(ctx, id); err != nil {
		return err
	}
	if actor != nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "RESTORE", "main_service", id.String(), nil, nil, ip)
	}
	return nil
}

func (s *adminService) GetCategoryDeleteImpact(ctx context.Context, id uuid.UUID) (*models.CategoryDeleteImpact, error) {
	return s.store.Admin().GetCategoryDeleteImpact(ctx, id)
}

func (s *adminService) PermanentDeleteMainService(ctx context.Context, id uuid.UUID, req *models.PermanentDeleteCategoryRequest, actor *models.AdminClaims, ip string) (*models.PermanentDeleteResult, error) {
	if req == nil || strings.TrimSpace(req.Reason) == "" {
		return nil, fmt.Errorf("deletion reason is required")
	}
	impact, err := s.store.Admin().GetCategoryDeleteImpact(ctx, id)
	if err != nil {
		return nil, err
	}
	if !strings.EqualFold(strings.TrimSpace(req.ConfirmName), strings.TrimSpace(impact.CategoryName)) {
		return nil, fmt.Errorf("confirmation name does not match Main Service name %q", impact.CategoryName)
	}

	var adminIDPtr *uuid.UUID
	if actor != nil {
		if parsed, parseErr := uuid.Parse(actor.AdminID); parseErr == nil {
			adminIDPtr = &parsed
		}
	}

	res, err := s.store.Admin().PermanentDeleteMainService(ctx, id, adminIDPtr, strings.TrimSpace(req.Reason))
	if err != nil {
		return nil, err
	}

	// Safe storage cleanup ONLY after DB transaction commits and ONLY for exclusive category images
	if res.Mode == "physical" && s.imageStorage != nil {
		for _, imgURL := range res.ExclusiveImageURLs {
			if objPath, ok := s.imageStorage.ExtractObjectPath(imgURL); ok && strings.HasPrefix(objPath, "categories/") {
				_ = s.imageStorage.DeleteImage(ctx, objPath)
			}
		}
	}
	return res, nil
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
		if s.imageStorage != nil {
			if objPath, ok := s.imageStorage.ExtractObjectPath(imageURL); ok {
				_ = s.imageStorage.DeleteImage(ctx, objPath)
			}
		}
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REMOVE_LISTING_IMAGE", "listing", id.String(), nil, map[string]string{"image_url": imageURL}, ip)
	}
	return err
}

func (s *adminService) ReorderListingImages(ctx context.Context, id uuid.UUID, images []string, actor *models.AdminClaims, ip string) ([]string, error) {
	if err := s.store.Admin().ReorderListingImages(ctx, id, images); err != nil {
		return nil, err
	}
	updated, err := s.store.Admin().GetListing(ctx, id)
	if err != nil {
		return nil, err
	}
	actorID, _ := uuid.Parse(actor.AdminID)
	_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "REORDER_LISTING_IMAGES", "listing", id.String(), nil, map[string]interface{}{"images": updated.Images}, ip)
	return updated.Images, nil
}

func (s *adminService) UploadAdminImage(ctx context.Context, folder, filename string, r io.Reader, actor *models.AdminClaims, ip string) (string, error) {
	if s.imageStorage == nil {
		return "", storage.ErrStorageNotConfigured
	}
	data, contentType, ext, err := storage.ValidateAndReadImage(filename, r)
	if err != nil {
		return "", err
	}
	safeFolder := strings.Trim(strings.ToLower(strings.TrimSpace(folder)), "/")
	switch safeFolder {
	case "categories", "listings", "services", "banners":
	default:
		safeFolder = "categories"
	}
	objectPath := fmt.Sprintf("admin/%s/%s%s", safeFolder, uuid.NewString(), ext)
	url, err := s.imageStorage.UploadImage(ctx, objectPath, contentType, data)
	if err == nil && actor != nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "UPLOAD_ADMIN_IMAGE", "image", objectPath, nil, map[string]string{"image_url": url}, ip)
	}
	return url, err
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
				if nerr := s.store.Vendor().CreateNotification(ctx, &models.VendorNotification{
					UserID:           existing.VendorID,
					NotificationType: notifType,
					Title:            title,
					Message:          msg,
					Metadata:         metaBytes,
					ActionType:       "listing_moderation",
				}); nerr != nil {
					log.Printf("admin: failed to create %s notification for listing %s (vendor %s): %v", notifType, existing.ID, existing.VendorID, nerr)
				}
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
	cleanKey := strings.TrimSpace(key)
	if cleanKey == "" {
		return fmt.Errorf("%w: setting key is required", ErrBannerValidation)
	}
	storeVal := val
	if cleanKey == models.BannerCarouselConfigSettingKey {
		cfg, err := models.ParseAndValidateBannerCarouselConfig(val)
		if err != nil {
			return fmt.Errorf("%w: %s", ErrBannerValidation, err.Error())
		}
		storeVal = cfg
	}

	var actorID uuid.UUID
	var actorName, actorRole string
	if actor != nil {
		actorID, _ = uuid.Parse(actor.AdminID)
		actorName = actor.FullName
		actorRole = string(actor.Role)
	}
	err := s.store.Admin().UpdateSetting(ctx, cleanKey, storeVal, actorID)
	if err == nil {
		_ = s.logAction(ctx, actorID, actorName, actorRole, "UPDATE_SETTING", "setting", cleanKey, nil, storeVal, ip)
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
		LinkedServiceID:  req.LinkedServiceID,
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
	if req.LinkedServiceID != nil {
		existing.LinkedServiceID = req.LinkedServiceID
	}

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

	allowPartnerVendor := true
	if req.AllowPartnerVendor != nil {
		allowPartnerVendor = *req.AllowPartnerVendor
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
		AllowPartnerVendor:    allowPartnerVendor,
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

func (s *adminService) ConfigureServiceAddons(ctx context.Context, mainServiceID uuid.UUID, req *models.ConfigureServiceAddonsRequest, actor *models.AdminClaims, ip string) ([]*models.ServiceComponentMapping, error) {
	if mainServiceID == uuid.Nil {
		return nil, errors.New("main service ID is required")
	}
	if req == nil {
		return nil, errors.New("request payload is required")
	}

	allCats, err := s.store.Admin().ListCategories(ctx)
	if err != nil {
		return nil, fmt.Errorf("failed to load services: %w", err)
	}
	catMap := make(map[uuid.UUID]*models.ServiceCategory, len(allCats))
	for _, cat := range allCats {
		catMap[cat.ID] = cat
	}
	if _, ok := catMap[mainServiceID]; !ok {
		return nil, errors.New("main service not found")
	}

	allComps, err := s.store.Packages().ListServiceComponents(ctx, false)
	if err != nil {
		return nil, fmt.Errorf("failed to load service components: %w", err)
	}
	byLinkedService := make(map[uuid.UUID]*models.ServiceComponent)
	byKey := make(map[string]*models.ServiceComponent)
	for _, comp := range allComps {
		byKey[strings.ToLower(strings.TrimSpace(comp.ComponentKey))] = comp
		if comp.LinkedServiceID != nil && *comp.LinkedServiceID != uuid.Nil {
			byLinkedService[*comp.LinkedServiceID] = comp
		}
	}

	existingMappings, err := s.store.Packages().ListComponentsForService(ctx, mainServiceID)
	if err != nil {
		return nil, fmt.Errorf("failed to load existing add-on mappings: %w", err)
	}
	existingByComp := make(map[uuid.UUID]*models.ServiceComponentMapping, len(existingMappings))
	for _, m := range existingMappings {
		existingByComp[m.ComponentID] = m
	}

	desiredCompIDs := make(map[uuid.UUID]bool, len(req.Addons))

	for idx, item := range req.Addons {
		if item.AddonServiceID == uuid.Nil {
			return nil, errors.New("addon_service_id is required")
		}
		if item.AddonServiceID == mainServiceID {
			return nil, errors.New("a service cannot be linked as an add-on to itself")
		}
		addonCat, ok := catMap[item.AddonServiceID]
		if !ok {
			return nil, fmt.Errorf("add-on service %s not found", item.AddonServiceID.String())
		}

		comp := byLinkedService[item.AddonServiceID]
		if comp == nil {
			key := strings.ToLower(strings.TrimSpace(addonCat.Slug))
			if key == "" {
				key = strings.ToLower(strings.ReplaceAll(strings.TrimSpace(addonCat.Name), " ", "_"))
			}
			key = strings.ReplaceAll(key, "-", "_")

			if existingByKey, found := byKey[key]; found && (existingByKey.LinkedServiceID == nil || *existingByKey.LinkedServiceID == item.AddonServiceID) {
				comp = existingByKey
				addonID := item.AddonServiceID
				comp.LinkedServiceID = &addonID
				comp.IsActive = true
				if err := s.store.Packages().UpdateServiceComponent(ctx, comp); err != nil {
					return nil, fmt.Errorf("failed to link existing component %s: %w", comp.ComponentKey, err)
				}
				byLinkedService[item.AddonServiceID] = comp
			} else {
				// Ensure unique component_key if a different linked service already took this key
				candidateKey := key
				for suffix := 2; byKey[candidateKey] != nil; suffix++ {
					candidateKey = fmt.Sprintf("%s_%d", key, suffix)
				}
				if len(candidateKey) > 60 {
					candidateKey = candidateKey[:60]
				}
				iconName := "category"
				lowerName := strings.ToLower(strings.TrimSpace(addonCat.Name))
				switch {
				case strings.Contains(lowerName, "transport") || strings.Contains(lowerName, "truck") || strings.Contains(lowerName, "delivery"):
					iconName = "local_shipping"
				case strings.Contains(lowerName, "labour") || strings.Contains(lowerName, "labor") || strings.Contains(lowerName, "load"):
					iconName = "engineering"
				case strings.Contains(lowerName, "driver"):
					iconName = "drive_eta"
				}
				addonID := item.AddonServiceID
				comp = &models.ServiceComponent{
					ID:              uuid.New(),
					ComponentKey:    candidateKey,
					DisplayName:     strings.TrimSpace(addonCat.Name),
					Description:     strings.TrimSpace(addonCat.Description),
					IconName:        iconName,
					PricingType:     models.PricingTypeFixedFlat,
					IsActive:        true,
					SortOrder:       idx,
					LinkedServiceID: &addonID,
				}
				if err := s.store.Packages().CreateServiceComponent(ctx, comp); err != nil {
					return nil, fmt.Errorf("failed to create add-on component for %s: %w", addonCat.Name, err)
				}
				byKey[candidateKey] = comp
				byLinkedService[item.AddonServiceID] = comp
			}
		}

		desiredCompIDs[comp.ID] = true

		priceControl := models.PriceControlVendorConfigured
		adminFixedPrice := 0.0
		permittedTypes := []byte(`["fixed_flat", "unit_multiplier", "distance_matrix"]`)
		var depRules []byte
		var minQty *float64
		var maxQty *float64
		isChargeable := true
		isDefaultSelected := item.IsMandatory
		if prev, hasPrev := existingByComp[comp.ID]; hasPrev {
			if prev.PriceControl != "" {
				priceControl = prev.PriceControl
			}
			adminFixedPrice = prev.AdminFixedPrice
			if len(prev.PermittedPricingTypes) > 0 {
				permittedTypes = prev.PermittedPricingTypes
			}
			depRules = prev.DependencyRules
			minQty = prev.MinQuantity
			maxQty = prev.MaxQuantity
			isChargeable = prev.IsChargeable
			isDefaultSelected = prev.IsDefaultSelected || item.IsMandatory
		}

		mapping := &models.ServiceComponentMapping{
			ID:                    uuid.New(),
			MainServiceID:         mainServiceID,
			ComponentID:           comp.ID,
			IsMandatory:           item.IsMandatory,
			IsDefaultSelected:     isDefaultSelected,
			IsChargeable:          isChargeable,
			PriceControl:          priceControl,
			AdminFixedPrice:       adminFixedPrice,
			PermittedPricingTypes: permittedTypes,
			AllowVendorInclusion:  item.AllowVendorInclusion,
			AllowVendorOptional:   item.AllowVendorOptional,
			AllowCustomerArranged: item.AllowCustomerArranged,
			AllowPartnerVendor:    item.AllowPartnerVendor,
			AllowExclusion:        !item.IsMandatory,
			DependencyRules:       depRules,
			MinQuantity:           minQty,
			MaxQuantity:           maxQty,
		}
		if err := s.store.Packages().MapComponentToService(ctx, mapping); err != nil {
			return nil, fmt.Errorf("failed to save add-on mapping for %s: %w", addonCat.Name, err)
		}
	}

	for _, existing := range existingMappings {
		if !desiredCompIDs[existing.ComponentID] {
			if err := s.store.Packages().RemoveComponentFromService(ctx, mainServiceID, existing.ComponentID); err != nil {
				return nil, fmt.Errorf("failed to remove unlinked add-on: %w", err)
			}
		}
	}

	if actor != nil {
		actorID, _ := uuid.Parse(actor.AdminID)
		_ = s.logAction(ctx, actorID, actor.FullName, string(actor.Role), "CONFIGURE_SERVICE_ADDONS", "service_component_mapping", mainServiceID.String(), nil, req, ip)
	}

	return s.store.Packages().ListComponentsForService(ctx, mainServiceID)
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

// -----------------------------------------------------------------------------
// Promotional Banners & Carousel Configuration
// -----------------------------------------------------------------------------

// ErrBannerValidation indicates client input failed banner or carousel config validation.
var ErrBannerValidation = errors.New("banner validation error")

func bannerActorInfo(actor *models.AdminClaims) (uuid.UUID, *uuid.UUID, string, string) {
	if actor == nil {
		return uuid.Nil, nil, "", ""
	}
	parsed, err := uuid.Parse(actor.AdminID)
	if err != nil || parsed == uuid.Nil {
		return uuid.Nil, nil, actor.FullName, string(actor.Role)
	}
	return parsed, &parsed, actor.FullName, string(actor.Role)
}

func (s *adminService) buildCategoryLookup(ctx context.Context) (map[uuid.UUID]*models.ServiceCategory, error) {
	cats, err := s.store.Admin().ListCategories(ctx)
	if err != nil {
		return nil, err
	}
	byID := make(map[uuid.UUID]*models.ServiceCategory, len(cats))
	for _, c := range cats {
		byID[c.ID] = c
	}
	return byID, nil
}

func hydrateBannerAvailability(b *models.PromotionalBanner, byID map[uuid.UUID]*models.ServiceCategory) {
	if b == nil {
		return
	}
	if b.DestinationType == models.BannerDestinationNone {
		b.DestinationAvailable = b.DestinationCategoryID == nil
		b.DestinationCategoryName = ""
		return
	}
	if b.DestinationCategoryID == nil {
		b.DestinationAvailable = false
		return
	}
	target, ok := byID[*b.DestinationCategoryID]
	if !ok {
		b.DestinationAvailable = false
		return
	}
	b.DestinationCategoryName = target.Name
	b.DestinationAvailable = models.IsCategoryChainAvailable(target, byID) &&
		target.BannerDestinationMatches(b.DestinationType)
}

func validateBannerPayload(b *models.PromotionalBanner, byID map[uuid.UUID]*models.ServiceCategory) error {
	if b == nil {
		return fmt.Errorf("%w: banner payload is required", ErrBannerValidation)
	}
	b.Name = strings.TrimSpace(b.Name)
	b.ImageURL = strings.TrimSpace(b.ImageURL)
	b.Title = strings.TrimSpace(b.Title)
	b.Subtitle = strings.TrimSpace(b.Subtitle)
	b.ButtonText = strings.TrimSpace(b.ButtonText)
	b.DestinationType = strings.TrimSpace(strings.ToLower(b.DestinationType))
	if b.DestinationType == "" {
		b.DestinationType = models.BannerDestinationNone
	}

	if b.Name == "" {
		return fmt.Errorf("%w: banner name is required", ErrBannerValidation)
	}
	if b.ImageURL == "" {
		return fmt.Errorf("%w: banner image_url is required", ErrBannerValidation)
	}
	if b.StartsAt != nil && b.EndsAt != nil && !b.EndsAt.After(*b.StartsAt) {
		return fmt.Errorf("%w: ends_at must be after starts_at", ErrBannerValidation)
	}

	switch b.DestinationType {
	case models.BannerDestinationNone:
		if b.DestinationCategoryID != nil && *b.DestinationCategoryID != uuid.Nil {
			return fmt.Errorf("%w: destination_category_id must be omitted when destination_type is none", ErrBannerValidation)
		}
		b.DestinationCategoryID = nil
		b.DestinationCategoryName = ""
		b.DestinationAvailable = true
		return nil
	case models.BannerDestinationMainService, models.BannerDestinationCategory, models.BannerDestinationPredefinedService:
		if b.DestinationCategoryID == nil || *b.DestinationCategoryID == uuid.Nil {
			return fmt.Errorf("%w: destination_category_id is required for destination_type %q", ErrBannerValidation, b.DestinationType)
		}
		target, ok := byID[*b.DestinationCategoryID]
		if !ok {
			return fmt.Errorf("%w: selected destination does not exist", ErrBannerValidation)
		}
		if !models.IsCategoryChainAvailable(target, byID) {
			return fmt.Errorf("%w: selected destination or its parent hierarchy is inactive, archived, or deleted", ErrBannerValidation)
		}
		if !target.BannerDestinationMatches(b.DestinationType) {
			return fmt.Errorf("%w: selected catalogue node does not match destination_type %q", ErrBannerValidation, b.DestinationType)
		}
		b.DestinationCategoryName = target.Name
		b.DestinationAvailable = true
		return nil
	default:
		return fmt.Errorf("%w: invalid destination_type %q", ErrBannerValidation, b.DestinationType)
	}
}

func (s *adminService) cleanupUnusedBannerImage(ctx context.Context, oldImageURL string) {
	if s.imageStorage == nil {
		return
	}
	trimmed := strings.TrimSpace(oldImageURL)
	if trimmed == "" {
		return
	}
	objPath, ok := s.imageStorage.ExtractObjectPath(trimmed)
	if !ok || !strings.HasPrefix(objPath, "admin/banners/") {
		return
	}
	refs, err := s.store.Admin().CountActiveImageURLReferences(ctx, trimmed, nil)
	if err != nil || refs > 0 {
		return
	}
	_ = s.imageStorage.DeleteImage(ctx, objPath)
}

func (s *adminService) ListPromotionalBanners(ctx context.Context) ([]*models.PromotionalBanner, error) {
	banners, err := s.store.Admin().ListPromotionalBanners(ctx, true)
	if err != nil {
		return nil, err
	}
	byID, err := s.buildCategoryLookup(ctx)
	if err != nil {
		return nil, err
	}
	if banners == nil {
		banners = []*models.PromotionalBanner{}
	}
	for _, b := range banners {
		hydrateBannerAvailability(b, byID)
	}
	return banners, nil
}

func (s *adminService) GetPromotionalBanner(ctx context.Context, id uuid.UUID) (*models.PromotionalBanner, error) {
	b, err := s.store.Admin().GetPromotionalBanner(ctx, id)
	if err != nil {
		return nil, err
	}
	byID, err := s.buildCategoryLookup(ctx)
	if err != nil {
		return nil, err
	}
	hydrateBannerAvailability(b, byID)
	return b, nil
}

func (s *adminService) CreatePromotionalBanner(ctx context.Context, banner *models.PromotionalBanner, actor *models.AdminClaims, ip string) (*models.PromotionalBanner, error) {
	byID, err := s.buildCategoryLookup(ctx)
	if err != nil {
		return nil, err
	}
	if err := validateBannerPayload(banner, byID); err != nil {
		return nil, err
	}

	actorID, actorPtr, actorName, actorRole := bannerActorInfo(actor)
	banner.CreatedBy = actorPtr
	banner.UpdatedBy = actorPtr

	if err := s.store.Admin().CreatePromotionalBanner(ctx, banner); err != nil {
		return nil, err
	}
	_ = s.logAction(ctx, actorID, actorName, actorRole, "CREATE", "promotional_banner", banner.ID.String(), nil, banner, ip)
	if banner.IsPublished {
		_ = s.logAction(ctx, actorID, actorName, actorRole, "PUBLISH", "promotional_banner", banner.ID.String(), nil, map[string]bool{"is_published": true}, ip)
	}
	return banner, nil
}

func (s *adminService) UpdatePromotionalBanner(ctx context.Context, id uuid.UUID, input *models.PromotionalBanner, actor *models.AdminClaims, ip string) (*models.PromotionalBanner, error) {
	oldBanner, err := s.store.Admin().GetPromotionalBanner(ctx, id)
	if err != nil {
		return nil, err
	}
	byID, err := s.buildCategoryLookup(ctx)
	if err != nil {
		return nil, err
	}
	if input == nil {
		return nil, fmt.Errorf("%w: banner payload is required", ErrBannerValidation)
	}

	updated := *input
	updated.ID = id
	updated.CreatedAt = oldBanner.CreatedAt
	updated.CreatedBy = oldBanner.CreatedBy

	if err := validateBannerPayload(&updated, byID); err != nil {
		return nil, err
	}

	actorID, actorPtr, actorName, actorRole := bannerActorInfo(actor)
	updated.UpdatedBy = actorPtr

	if err := s.store.Admin().UpdatePromotionalBanner(ctx, &updated); err != nil {
		return nil, err
	}

	_ = s.logAction(ctx, actorID, actorName, actorRole, "UPDATE", "promotional_banner", id.String(), oldBanner, &updated, ip)
	if !oldBanner.IsPublished && updated.IsPublished {
		_ = s.logAction(ctx, actorID, actorName, actorRole, "PUBLISH", "promotional_banner", id.String(), map[string]bool{"is_published": false}, map[string]bool{"is_published": true}, ip)
	} else if oldBanner.IsPublished && !updated.IsPublished {
		_ = s.logAction(ctx, actorID, actorName, actorRole, "UNPUBLISH", "promotional_banner", id.String(), map[string]bool{"is_published": true}, map[string]bool{"is_published": false}, ip)
	}

	if oldBanner.ImageURL != updated.ImageURL {
		s.cleanupUnusedBannerImage(ctx, oldBanner.ImageURL)
	}
	return &updated, nil
}

func (s *adminService) UpdatePromotionalBannerStatus(ctx context.Context, id uuid.UUID, isActive *bool, isPublished *bool, actor *models.AdminClaims, ip string) (*models.PromotionalBanner, error) {
	if isActive == nil && isPublished == nil {
		return nil, fmt.Errorf("%w: at least one of is_active or is_published must be provided", ErrBannerValidation)
	}
	oldBanner, err := s.store.Admin().GetPromotionalBanner(ctx, id)
	if err != nil {
		return nil, err
	}

	updated := *oldBanner
	if isActive != nil {
		updated.IsActive = *isActive
	}
	if isPublished != nil {
		updated.IsPublished = *isPublished
	}

	byID, err := s.buildCategoryLookup(ctx)
	if err != nil {
		return nil, err
	}

	// Only allow activating or publishing when the destination hierarchy is currently valid
	if (isActive != nil && updated.IsActive) || (isPublished != nil && updated.IsPublished) {
		if err := validateBannerPayload(&updated, byID); err != nil {
			return nil, err
		}
	} else {
		hydrateBannerAvailability(&updated, byID)
	}

	actorID, actorPtr, actorName, actorRole := bannerActorInfo(actor)
	updated.UpdatedBy = actorPtr

	if err := s.store.Admin().UpdatePromotionalBanner(ctx, &updated); err != nil {
		return nil, err
	}

	if isPublished != nil && oldBanner.IsPublished != updated.IsPublished {
		action := "UNPUBLISH"
		if updated.IsPublished {
			action = "PUBLISH"
		}
		_ = s.logAction(ctx, actorID, actorName, actorRole, action, "promotional_banner", id.String(), oldBanner, &updated, ip)
	}
	if isActive != nil && oldBanner.IsActive != updated.IsActive {
		action := "DEACTIVATE"
		if updated.IsActive {
			action = "ACTIVATE"
		}
		_ = s.logAction(ctx, actorID, actorName, actorRole, action, "promotional_banner", id.String(), oldBanner, &updated, ip)
	}

	return &updated, nil
}

func (s *adminService) DeletePromotionalBanner(ctx context.Context, id uuid.UUID, actor *models.AdminClaims, ip string) error {
	oldBanner, err := s.store.Admin().GetPromotionalBanner(ctx, id)
	if err != nil {
		return err
	}
	actorID, actorPtr, actorName, actorRole := bannerActorInfo(actor)
	if err := s.store.Admin().SoftDeletePromotionalBanner(ctx, id, actorPtr); err != nil {
		return err
	}
	_ = s.logAction(ctx, actorID, actorName, actorRole, "DELETE", "promotional_banner", id.String(), oldBanner, nil, ip)
	s.cleanupUnusedBannerImage(ctx, oldBanner.ImageURL)
	return nil
}

func (s *adminService) GetBannerCarouselConfig(ctx context.Context) (models.BannerCarouselConfig, error) {
	settings, err := s.store.Admin().GetSettings(ctx)
	if err != nil {
		return models.DefaultBannerCarouselConfig(), err
	}
	raw, exists := settings[models.BannerCarouselConfigSettingKey]
	if !exists || raw == nil {
		return models.DefaultBannerCarouselConfig(), nil
	}
	cfg, parseErr := models.ParseAndValidateBannerCarouselConfig(raw)
	if parseErr != nil {
		return models.DefaultBannerCarouselConfig(), nil
	}
	return cfg, nil
}

func (s *adminService) UpdateBannerCarouselConfig(ctx context.Context, raw interface{}, actor *models.AdminClaims, ip string) (models.BannerCarouselConfig, error) {
	cfg, err := models.ParseAndValidateBannerCarouselConfig(raw)
	if err != nil {
		return cfg, fmt.Errorf("%w: %s", ErrBannerValidation, err.Error())
	}
	if err := s.UpdateSetting(ctx, models.BannerCarouselConfigSettingKey, cfg, actor, ip); err != nil {
		return cfg, err
	}
	return cfg, nil
}

func isValidHomeSectionType(sectionType string) bool {
	return sectionType == models.HomeSectionOurServices || sectionType == models.HomeSectionPopularServices
}

func (s *adminService) ListHomeServiceSections(ctx context.Context) (*models.HomeServiceSectionsResponse, error) {
	items, err := s.store.Admin().ListHomeServiceSections(ctx, "")
	if err != nil {
		return nil, err
	}
	resp := &models.HomeServiceSectionsResponse{
		OurServices:     make([]*models.HomeServiceSectionItem, 0),
		PopularServices: make([]*models.HomeServiceSectionItem, 0),
	}
	for _, it := range items {
		if it.SectionType == models.HomeSectionOurServices {
			resp.OurServices = append(resp.OurServices, it)
		} else if it.SectionType == models.HomeSectionPopularServices {
			resp.PopularServices = append(resp.PopularServices, it)
		}
	}
	return resp, nil
}

func (s *adminService) UpdateHomeServiceSection(ctx context.Context, sectionType string, items []*models.HomeServiceSectionItem, actor *models.AdminClaims, ip string) ([]*models.HomeServiceSectionItem, error) {
	sec := strings.TrimSpace(sectionType)
	if !isValidHomeSectionType(sec) {
		return nil, fmt.Errorf("%w: invalid section_type %q (expected 'our_services' or 'popular_services')", ErrBannerValidation, sectionType)
	}

	cats, err := s.store.Admin().ListCategories(ctx)
	if err != nil {
		return nil, err
	}
	catByID := make(map[uuid.UUID]*models.ServiceCategory, len(cats))
	for _, c := range cats {
		catByID[c.ID] = c
	}

	seen := make(map[uuid.UUID]bool, len(items))
	validated := make([]*models.HomeServiceSectionItem, 0, len(items))
	for idx, it := range items {
		if it == nil || it.CategoryID == uuid.Nil {
			return nil, fmt.Errorf("%w: item %d is missing category_id", ErrBannerValidation, idx)
		}
		if seen[it.CategoryID] {
			return nil, fmt.Errorf("%w: duplicate Main Service selected in %s", ErrBannerValidation, sec)
		}
		cat, ok := catByID[it.CategoryID]
		if !ok || cat.DeletedAt != nil {
			return nil, fmt.Errorf("%w: Main Service %s was not found", ErrBannerValidation, it.CategoryID)
		}
		if cat.ParentID != nil {
			return nil, fmt.Errorf("%w: only top-level Main Services may be added to %s (cannot add subcategory or Predefined Service %q)", ErrBannerValidation, sec, cat.Name)
		}
		if cat.ArchivedAt != nil {
			return nil, fmt.Errorf("%w: archived Main Service %q cannot be added to %s", ErrBannerValidation, cat.Name, sec)
		}
		seen[it.CategoryID] = true
		validated = append(validated, &models.HomeServiceSectionItem{
			ID:           it.ID,
			SectionType:  sec,
			CategoryID:   it.CategoryID,
			DisplayOrder: idx,
			IsActive:     it.IsActive,
		})
	}

	oldItems, _ := s.store.Admin().ListHomeServiceSections(ctx, sec)
	if err := s.store.Admin().ReplaceHomeServiceSection(ctx, sec, validated); err != nil {
		return nil, err
	}
	saved, err := s.store.Admin().ListHomeServiceSections(ctx, sec)
	if err != nil {
		return nil, err
	}
	actorID, _, actorName, actorRole := bannerActorInfo(actor)
	_ = s.logAction(ctx, actorID, actorName, actorRole, "UPDATE", "home_service_section", sec, oldItems, saved, ip)
	return saved, nil
}

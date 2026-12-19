package database

import (
	"context"
	"encoding/json"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"

	"dodo-universe-backend/internal/models"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
)

type memoryAdminRepo struct {
	mu            sync.RWMutex
	admins        map[uuid.UUID]*models.AdminUser
	adminSessions map[uuid.UUID]*models.AdminSession
	auditLogs     []*models.AuditLog
	categories    map[uuid.UUID]*models.ServiceCategory
	forms         map[uuid.UUID]*models.FormDefinition
	vendorApps    map[uuid.UUID]*models.VendorApplication
	listings      map[uuid.UUID]*models.ProductListing
	orders        map[uuid.UUID]*models.AdminOrder
	requests      map[uuid.UUID]*models.QuotationRequest
	payments      map[uuid.UUID]*models.PaymentRecord
	commissions   map[uuid.UUID]*models.CommissionRule
	banners       map[uuid.UUID]*models.PromotionalBanner
	homeSections  map[string][]*models.HomeServiceSectionItem
	notifications []*models.AdminNotification
	settings      map[string]interface{}
	store         *MemoryStore
}

var (
	globalMemAdminOnce sync.Once
	globalMemAdmin     *memoryAdminRepo
)

func (m *MemoryStore) Admin() AdminRepository {
	globalMemAdminOnce.Do(func() {
		hash, _ := bcrypt.GenerateFromPassword([]byte("Admin@123456!"), bcrypt.DefaultCost)
		defaultAdminID := uuid.MustParse("00000000-0000-0000-0000-000000000001")
		defaultAdmin := &models.AdminUser{
			ID:           defaultAdminID,
			Email:        "admin@dodouniverse.com",
			Phone:        "+919999999999",
			FullName:     "Super Administrator",
			Role:         models.AdminRoleSuper,
			PasswordHash: string(hash),
			IsActive:     true,
			CreatedAt:    time.Now().UTC(),
			UpdatedAt:    time.Now().UTC(),
		}

		adminsMap := make(map[uuid.UUID]*models.AdminUser)
		adminsMap[defaultAdminID] = defaultAdmin

		globalMemAdmin = &memoryAdminRepo{
			admins:        adminsMap,
			adminSessions: make(map[uuid.UUID]*models.AdminSession),
			auditLogs:     make([]*models.AuditLog, 0),
			categories:    make(map[uuid.UUID]*models.ServiceCategory),
			forms:         make(map[uuid.UUID]*models.FormDefinition),
			vendorApps:    make(map[uuid.UUID]*models.VendorApplication),
			listings:      make(map[uuid.UUID]*models.ProductListing),
			orders:        make(map[uuid.UUID]*models.AdminOrder),
			requests:      make(map[uuid.UUID]*models.QuotationRequest),
			payments:      make(map[uuid.UUID]*models.PaymentRecord),
			commissions:   make(map[uuid.UUID]*models.CommissionRule),
			banners:       make(map[uuid.UUID]*models.PromotionalBanner),
			homeSections:  make(map[string][]*models.HomeServiceSectionItem),
			settings: map[string]interface{}{
				"platform_maintenance_mode":           map[string]interface{}{"enabled": false, "message": "Scheduled maintenance in progress"},
				"default_commission_rate":             map[string]interface{}{"percent": 10.0, "fixed_fee": 0.0},
				"allowed_upload_formats":              map[string]interface{}{"images": []string{"jpg", "jpeg", "png", "webp"}, "documents": []string{"pdf", "doc", "docx"}},
				models.BannerCarouselConfigSettingKey: models.DefaultBannerCarouselConfig(),
			},
			store: m,
		}
	})
	return globalMemAdmin
}

func (r *memoryAdminRepo) FindAdminByID(ctx context.Context, id uuid.UUID) (*models.AdminUser, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	a, ok := r.admins[id]
	if !ok {
		return nil, ErrNotFound
	}
	return a, nil
}

func (r *memoryAdminRepo) FindAdminByEmailOrPhone(ctx context.Context, identifier string) (*models.AdminUser, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	norm := strings.TrimSpace(strings.ToLower(identifier))
	for _, a := range r.admins {
		if strings.ToLower(a.Email) == norm || a.Phone == identifier {
			return a, nil
		}
	}
	return nil, ErrNotFound
}

func (r *memoryAdminRepo) CreateAdmin(ctx context.Context, admin *models.AdminUser) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if admin.ID == uuid.Nil {
		admin.ID = uuid.New()
	}
	now := time.Now().UTC()
	admin.CreatedAt = now
	admin.UpdatedAt = now
	r.admins[admin.ID] = admin
	return nil
}

func (r *memoryAdminRepo) UpdateAdmin(ctx context.Context, admin *models.AdminUser) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	admin.UpdatedAt = time.Now().UTC()
	r.admins[admin.ID] = admin
	return nil
}

func (r *memoryAdminRepo) ListAdmins(ctx context.Context) ([]*models.AdminUser, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var list []*models.AdminUser
	for _, a := range r.admins {
		list = append(list, a)
	}
	return list, nil
}

func (r *memoryAdminRepo) RecordAdminFailedLogin(ctx context.Context, id uuid.UUID, lockUntil *time.Time) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if a, ok := r.admins[id]; ok {
		a.FailedLoginAttempts++
		a.LockedUntil = lockUntil
		a.UpdatedAt = time.Now().UTC()
	}
	return nil
}

func (r *memoryAdminRepo) ResetAdminFailedLogins(ctx context.Context, id uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if a, ok := r.admins[id]; ok {
		a.FailedLoginAttempts = 0
		a.LockedUntil = nil
		now := time.Now().UTC()
		a.LastLoginAt = &now
		a.UpdatedAt = now
	}
	return nil
}

func (r *memoryAdminRepo) CreateAdminSession(ctx context.Context, session *models.AdminSession) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.adminSessions[session.ID] = session
	return nil
}

func (r *memoryAdminRepo) FindAdminSessionByTokenHash(ctx context.Context, tokenHash string) (*models.AdminSession, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	for _, s := range r.adminSessions {
		if s.TokenHash == tokenHash {
			if s.RevokedAt != nil || time.Now().UTC().After(s.ExpiresAt) {
				return nil, ErrSessionAlreadyRevoked
			}
			return s, nil
		}
	}
	return nil, ErrNotFound
}

func (r *memoryAdminRepo) RevokeAdminSession(ctx context.Context, id uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if s, ok := r.adminSessions[id]; ok {
		now := time.Now().UTC()
		s.RevokedAt = &now
	}
	return nil
}

func (r *memoryAdminRepo) GetDashboardMetrics(ctx context.Context) (*models.AdminDashboardMetrics, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	var activeV, pendV, pendOrd, compOrd, cancOrd, unreadNotifs int64
	for _, va := range r.vendorApps {
		if va.Status == "approved" {
			activeV++
		} else if va.Status == "pending" {
			pendV++
		}
	}
	for _, o := range r.orders {
		if o.Status == "pending" {
			pendOrd++
		} else if o.Status == "completed" {
			compOrd++
		} else if o.Status == "cancelled" {
			cancOrd++
		}
	}
	for _, n := range r.notifications {
		if n != nil && !n.IsRead {
			unreadNotifs++
		}
	}

	return &models.AdminDashboardMetrics{
		TotalPeople:               int64(len(r.store.users)),
		ActiveVendors:             activeV,
		PendingVendorApplications: pendV,
		TotalServices:             int64(len(r.categories)),
		TotalCategories:           int64(len(r.categories)),
		TotalListings:             int64(len(r.listings)),
		TotalOrders:               int64(len(r.orders)),
		PendingOrders:             pendOrd,
		CompletedOrders:           compOrd,
		CancelledOrders:           cancOrd,
		PendingQuoteRequests:      int64(len(r.requests)),
		UnreadNotifications:       unreadNotifs,
		TotalPaymentVolume:        0,
		RecentActivity:            r.auditLogs,
	}, nil
}

func (r *memoryAdminRepo) ListPeople(ctx context.Context, search string, limit, offset int) ([]*models.User, int64, error) {
	r.store.mu.RLock()
	defer r.store.mu.RUnlock()
	var list []*models.User
	for _, u := range r.store.users {
		if search == "" || strings.Contains(strings.ToLower(u.FullName), strings.ToLower(search)) || strings.Contains(u.Phone, search) {
			list = append(list, u)
		}
	}
	total := int64(len(list))
	if offset > len(list) {
		return []*models.User{}, total, nil
	}
	end := offset + limit
	if end > len(list) {
		end = len(list)
	}
	return list[offset:end], total, nil
}

func (r *memoryAdminRepo) GetPersonDetails(ctx context.Context, id uuid.UUID) (*models.User, []*models.AdminOrder, []*models.VendorApplication, []*models.ProductListing, error) {
	u, err := r.store.Users().FindByID(ctx, id)
	if err != nil {
		return nil, nil, nil, nil, err
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	var orders []*models.AdminOrder
	for _, o := range r.orders {
		if o.CustomerID == id || o.VendorID == id {
			orders = append(orders, o)
		}
	}
	var apps []*models.VendorApplication
	for _, a := range r.vendorApps {
		if a.UserID == id {
			apps = append(apps, a)
		}
	}
	var listings []*models.ProductListing
	for _, l := range r.listings {
		if l.VendorID == id {
			listings = append(listings, l)
		}
	}
	return u, orders, apps, listings, nil
}

func (r *memoryAdminRepo) SetPersonStatus(ctx context.Context, id uuid.UUID, isSuspended bool) error {
	u, err := r.store.Users().FindByID(ctx, id)
	if err != nil {
		return err
	}
	if isSuspended {
		u.Role = "suspended"
	} else {
		u.Role = models.RoleUser
	}
	return r.store.Users().Update(ctx, u)
}

func (r *memoryAdminRepo) ListVendorApplications(ctx context.Context, status string, limit, offset int) ([]*models.VendorApplication, int64, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var list []*models.VendorApplication
	for _, a := range r.vendorApps {
		if status == "" || a.Status == status {
			list = append(list, a)
		}
	}
	total := int64(len(list))
	if offset > len(list) {
		return []*models.VendorApplication{}, total, nil
	}
	end := offset + limit
	if end > len(list) {
		end = len(list)
	}
	return list[offset:end], total, nil
}

func (r *memoryAdminRepo) GetVendorApplication(ctx context.Context, id uuid.UUID) (*models.VendorApplication, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	a, ok := r.vendorApps[id]
	if !ok {
		return nil, ErrNotFound
	}
	return a, nil
}

func (r *memoryAdminRepo) UpdateVendorApplication(ctx context.Context, app *models.VendorApplication) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	app.UpdatedAt = time.Now().UTC()
	r.vendorApps[app.ID] = app
	return nil
}

func (r *memoryAdminRepo) DeleteVendorApplication(ctx context.Context, id uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	delete(r.vendorApps, id)
	return nil
}

func (r *memoryAdminRepo) ListCategories(ctx context.Context) ([]*models.ServiceCategory, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var list []*models.ServiceCategory
	for _, c := range r.categories {
		if c.DeletedAt == nil {
			list = append(list, c)
		}
	}
	return list, nil
}

func (r *memoryAdminRepo) CreateCategory(ctx context.Context, cat *models.ServiceCategory) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if cat.ID == uuid.Nil {
		cat.ID = uuid.New()
	}
	now := time.Now().UTC()
	cat.CreatedAt = now
	cat.UpdatedAt = now

	// Enforce parent-child active status: cannot be active if parent is inactive
	if cat.IsActive && cat.ParentID != nil {
		curr := *cat.ParentID
		for {
			p, exists := r.categories[curr]
			if !exists {
				break
			}
			if !p.IsActive {
				cat.IsActive = false
				break
			}
			if p.ParentID == nil {
				break
			}
			curr = *p.ParentID
		}
	}

	r.categories[cat.ID] = cat
	return nil
}

func (r *memoryAdminRepo) UpdateCategory(ctx context.Context, cat *models.ServiceCategory) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	// Enforce parent-child active status: cannot activate if parent is inactive
	if cat.IsActive && cat.ParentID != nil {
		curr := *cat.ParentID
		for {
			p, exists := r.categories[curr]
			if !exists {
				break
			}
			if !p.IsActive {
				return fmt.Errorf("cannot activate category: parent category is inactive")
			}
			if p.ParentID == nil {
				break
			}
			curr = *p.ParentID
		}
	}

	cat.UpdatedAt = time.Now().UTC()
	r.categories[cat.ID] = cat

	if !cat.IsActive {
		var deactivateChildren func(parentID uuid.UUID)
		deactivateChildren = func(parentID uuid.UUID) {
			for _, c := range r.categories {
				if c.ParentID != nil && *c.ParentID == parentID {
					c.IsActive = false
					c.UpdatedAt = time.Now().UTC()
					deactivateChildren(c.ID)
				}
			}
		}
		deactivateChildren(cat.ID)
	}

	return nil
}

func (r *memoryAdminRepo) DeleteCategory(ctx context.Context, id uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	delete(r.categories, id)
	return nil
}

func (r *memoryAdminRepo) collectSubtreeIDsLocked(rootID uuid.UUID) map[uuid.UUID]bool {
	ids := map[uuid.UUID]bool{rootID: true}
	changed := true
	for changed {
		changed = false
		for _, c := range r.categories {
			if c.ParentID != nil && ids[*c.ParentID] && !ids[c.ID] {
				ids[c.ID] = true
				changed = true
			}
		}
	}
	return ids
}

func (r *memoryAdminRepo) ArchiveMainService(ctx context.Context, id uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	cat, ok := r.categories[id]
	if !ok || cat.ParentID != nil || cat.DeletedAt != nil {
		return ErrNotFound
	}
	now := time.Now().UTC()
	cat.ArchivedAt = &now
	cat.UpdatedAt = now
	return nil
}

func (r *memoryAdminRepo) RestoreMainService(ctx context.Context, id uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	cat, ok := r.categories[id]
	if !ok || cat.ParentID != nil || cat.DeletedAt != nil {
		return ErrNotFound
	}
	cat.ArchivedAt = nil
	cat.UpdatedAt = time.Now().UTC()
	return nil
}

func (r *memoryAdminRepo) computeDeleteImpactLocked(id uuid.UUID, requireRoot bool) (*models.CategoryDeleteImpact, error) {
	cat, ok := r.categories[id]
	if !ok || cat.DeletedAt != nil {
		return nil, ErrNotFound
	}
	if requireRoot && cat.ParentID != nil {
		return nil, fmt.Errorf("only root Main Services can be permanently deleted here")
	}
	subtree := r.collectSubtreeIDsLocked(id)
	impact := &models.CategoryDeleteImpact{
		CategoryID:   id,
		CategoryName: cat.Name,
	}
	for cid := range subtree {
		if cid == id {
			continue
		}
		if c, exists := r.categories[cid]; exists && c.DeletedAt == nil {
			if (c.CategoryType == "container" || c.CategoryType == "category_only") && !c.AllowListings {
				impact.SubcategoriesCount++
			} else {
				impact.PredefinedCount++
			}
		}
	}
	listingIDs := map[uuid.UUID]bool{}
	for _, pl := range r.listings {
		if subtree[pl.CategoryID] {
			impact.VendorListingsCount++
			listingIDs[pl.ID] = true
		}
	}
	for _, va := range r.vendorApps {
		if va.CategoryID != nil && subtree[*va.CategoryID] {
			impact.VendorAppsCount++
		}
	}
	for _, o := range r.orders {
		matched := o.ListingID != nil && listingIDs[*o.ListingID]
		if !matched && len(o.OrderDetails) > 0 {
			var det map[string]interface{}
			if err := json.Unmarshal(o.OrderDetails, &det); err == nil {
				if cidStr, ok := det["category_id"].(string); ok {
					if parsedCID, parseErr := uuid.Parse(cidStr); parseErr == nil && subtree[parsedCID] {
						matched = true
					}
				}
			}
		}
		if matched {
			impact.OrdersCount++
			if o.OrderType == "service_booking" {
				impact.BookingsCount++
			}
		}
	}
	for _, f := range r.forms {
		if f.CategoryID != nil && subtree[*f.CategoryID] {
			impact.FormDefinitions++
		}
	}
	impact.HasBusinessRecords = impact.VendorListingsCount > 0 || impact.VendorAppsCount > 0 || impact.OrdersCount > 0
	if impact.HasBusinessRecords {
		impact.DeletionMode = "soft_delete"
	} else {
		impact.DeletionMode = "physical"
	}
	return impact, nil
}

func (r *memoryAdminRepo) GetCategoryDeleteImpact(ctx context.Context, id uuid.UUID) (*models.CategoryDeleteImpact, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.computeDeleteImpactLocked(id, false)
}

func (r *memoryAdminRepo) PermanentDeleteMainService(ctx context.Context, id uuid.UUID, adminID *uuid.UUID, reason string) (*models.PermanentDeleteResult, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	impact, err := r.computeDeleteImpactLocked(id, true)
	if err != nil {
		return nil, err
	}
	subtree := r.collectSubtreeIDsLocked(id)
	now := time.Now().UTC()
	res := &models.PermanentDeleteResult{
		CategoryID:   id,
		CategoryName: impact.CategoryName,
		Mode:         impact.DeletionMode,
		Impact:       impact,
	}
	if impact.HasBusinessRecords {
		for cid := range subtree {
			if c, exists := r.categories[cid]; exists {
				c.DeletedAt = &now
				c.IsActive = false
				c.ArchivedAt = nil
				c.DeletedBy = adminID
				c.DeletionReason = reason
				c.UpdatedAt = now
			}
		}
		for _, pl := range r.listings {
			if subtree[pl.CategoryID] {
				pl.IsActive = false
				pl.UpdatedAt = now
			}
		}
	} else {
		for cid := range subtree {
			if c, exists := r.categories[cid]; exists && c.IconURL != "" {
				res.ExclusiveImageURLs = append(res.ExclusiveImageURLs, c.IconURL)
			}
			delete(r.categories, cid)
		}
	}
	details, _ := json.Marshal(map[string]interface{}{
		"main_service_id":   id.String(),
		"main_service_name": impact.CategoryName,
		"deletion_mode":     res.Mode,
		"reason":            reason,
		"impact":            impact,
	})
	r.auditLogs = append(r.auditLogs, &models.AuditLog{
		ID:         uuid.New(),
		AdminID:    adminID,
		AdminName:  "Admin",
		AdminRole:  "super_admin",
		Action:     "permanent_delete_main_service",
		EntityType: "service_category",
		EntityID:   id.String(),
		NewValues:  details,
		CreatedAt:  now,
	})
	return res, nil
}

func (r *memoryAdminRepo) ListFormDefinitions(ctx context.Context) ([]*models.FormDefinition, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	list := make([]*models.FormDefinition, 0, len(r.forms))
	for _, f := range r.forms {
		list = append(list, f)
	}
	return list, nil
}

func (r *memoryAdminRepo) GetFormDefinition(ctx context.Context, categoryID *uuid.UUID) (*models.FormDefinition, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	for _, f := range r.forms {
		if categoryID == nil && (f.CategoryID == nil || f.FormType == "global_vendor_registration") {
			return f, nil
		}
		if categoryID != nil && f.CategoryID != nil && *f.CategoryID == *categoryID {
			return f, nil
		}
	}
	return nil, ErrNotFound
}

func (r *memoryAdminRepo) GetComponentFormDefinition(ctx context.Context, componentID uuid.UUID) (*models.FormDefinition, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	for _, f := range r.forms {
		if f.ComponentID != nil && *f.ComponentID == componentID {
			return f, nil
		}
	}
	return nil, ErrNotFound
}

func (r *memoryAdminRepo) SaveFormDefinition(ctx context.Context, form *models.FormDefinition) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if form.ID == uuid.Nil {
		form.ID = uuid.New()
	}
	now := time.Now().UTC()
	form.CreatedAt = now
	form.UpdatedAt = now
	r.forms[form.ID] = form
	return nil
}

func (r *memoryAdminRepo) UpdateFormStatus(ctx context.Context, formID uuid.UUID, status string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if f, exists := r.forms[formID]; exists {
		f.Status = status
		f.UpdatedAt = time.Now().UTC()
		return nil
	}
	return ErrNotFound
}

func (r *memoryAdminRepo) ListListings(ctx context.Context, status string, limit, offset int) ([]*models.ProductListing, int64, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var list []*models.ProductListing
	for _, l := range r.listings {
		if status == "" || l.ApprovalStatus == status {
			list = append(list, l)
		}
	}
	total := int64(len(list))
	if offset > len(list) {
		return []*models.ProductListing{}, total, nil
	}
	end := offset + limit
	if end > len(list) {
		end = len(list)
	}
	return list[offset:end], total, nil
}

func (r *memoryAdminRepo) UpdateListingApproval(ctx context.Context, id uuid.UUID, status string) error {
	return r.UpdateListingApprovalWithNotes(ctx, id, status, "")
}

func (r *memoryAdminRepo) UpdateListingApprovalWithNotes(ctx context.Context, id uuid.UUID, status, notes string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if l, ok := r.listings[id]; ok {
		l.ApprovalStatus = status
		l.IsActive = status == "approved"
		if notes != "" {
			l.ReviewNotes = notes
		}
		l.UpdatedAt = time.Now().UTC()
	}
	return nil
}

func (r *memoryAdminRepo) UpdateListingActiveStatus(ctx context.Context, id uuid.UUID, isActive bool) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if l, ok := r.listings[id]; ok {
		l.IsActive = isActive
		l.UpdatedAt = time.Now().UTC()
	}
	if memVendor != nil {
		memVendor.mu.Lock()
		if vl, ok := memVendor.listings[id]; ok {
			vl.IsActive = isActive
			vl.UpdatedAt = time.Now().UTC()
		}
		memVendor.mu.Unlock()
	}
	return nil
}

func (r *memoryAdminRepo) GetListing(ctx context.Context, id uuid.UUID) (*models.ProductListing, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	if l, ok := r.listings[id]; ok {
		return l, nil
	}
	return nil, ErrNotFound
}

func normalizeListingInventoryDefaults(listing *models.ProductListing) {
	if listing == nil {
		return
	}
	if !models.IsValidStockTrackingMode(listing.StockTrackingMode) {
		if derived, err := models.DefaultStockTrackingModeForListingType(listing.ListingType); err == nil {
			listing.StockTrackingMode = derived
		} else if listing.AvailableStock != nil {
			listing.StockTrackingMode = models.StockModeTracked
		} else {
			listing.StockTrackingMode = models.StockModeUntracked
		}
	}
	if listing.QuantityStep <= 0 {
		listing.QuantityStep = 1.0
	}
	if listing.StockVersion <= 0 {
		listing.StockVersion = 1
	}
}

func (r *memoryAdminRepo) CreateListing(ctx context.Context, listing *models.ProductListing) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if listing.ID == uuid.Nil {
		listing.ID = uuid.New()
	}
	normalizeListingInventoryDefaults(listing)
	listing.CreatedAt = time.Now().UTC()
	listing.UpdatedAt = time.Now().UTC()
	r.listings[listing.ID] = listing
	return nil
}

func (r *memoryAdminRepo) UpdateListing(ctx context.Context, id uuid.UUID, listing *models.ProductListing) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if existing, ok := r.listings[id]; ok {
		listing.ID = id
		listing.ReservedStock = existing.ReservedStock
		normalizeListingInventoryDefaults(listing)
		if existing.StockVersion > 0 {
			listing.StockVersion = existing.StockVersion + 1
		}
		listing.CreatedAt = existing.CreatedAt
		listing.UpdatedAt = time.Now().UTC()
		r.listings[id] = listing
		if memVendor != nil {
			memVendor.mu.Lock()
			memVendor.listings[id] = listing
			memVendor.mu.Unlock()
		}
		return nil
	}
	return ErrNotFound
}

func (r *memoryAdminRepo) DeleteListing(ctx context.Context, id uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if l, ok := r.listings[id]; ok {
		now := time.Now().UTC()
		l.IsActive = false
		l.ApprovalStatus = "archived"
		l.DeletedAt = &now
		l.UpdatedAt = now
		return nil
	}
	return ErrNotFound
}

func (r *memoryAdminRepo) AddListingImage(ctx context.Context, id uuid.UUID, imageURL string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if l, ok := r.listings[id]; ok {
		l.Images = append(l.Images, imageURL)
		l.UpdatedAt = time.Now().UTC()
		return nil
	}
	return ErrNotFound
}

func (r *memoryAdminRepo) RemoveListingImage(ctx context.Context, id uuid.UUID, imageURL string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if l, ok := r.listings[id]; ok {
		var updated []string
		for _, img := range l.Images {
			if img != imageURL {
				updated = append(updated, img)
			}
		}
		l.Images = updated
		l.UpdatedAt = time.Now().UTC()
		return nil
	}
	return ErrNotFound
}

func (r *memoryAdminRepo) ReorderListingImages(ctx context.Context, id uuid.UUID, images []string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if l, ok := r.listings[id]; ok {
		cp := make([]string, len(images))
		copy(cp, images)
		l.Images = cp
		l.UpdatedAt = time.Now().UTC()
		return nil
	}
	return ErrNotFound
}

func (r *memoryAdminRepo) ListOrders(ctx context.Context, status string, search string, limit, offset int) ([]*models.AdminOrder, int64, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var list []*models.AdminOrder
	for _, o := range r.orders {
		if status == "" || o.Status == status {
			list = append(list, o)
		}
	}
	total := int64(len(list))
	if offset > len(list) {
		return []*models.AdminOrder{}, total, nil
	}
	end := offset + limit
	if end > len(list) {
		end = len(list)
	}
	return list[offset:end], total, nil
}

func (r *memoryAdminRepo) GetOrder(ctx context.Context, id uuid.UUID) (*models.AdminOrder, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	o, ok := r.orders[id]
	if !ok {
		return nil, ErrNotFound
	}
	return o, nil
}

func (r *memoryAdminRepo) UpdateOrderDispute(ctx context.Context, id uuid.UUID, resolution string, adminID uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if o, ok := r.orders[id]; ok {
		o.DisputeResolution = resolution
		o.ResolvedBy = &adminID
		now := time.Now().UTC()
		o.ResolvedAt = &now
		o.Status = "completed"
		o.UpdatedAt = now
	}
	return nil
}

func (r *memoryAdminRepo) ListQuotationRequests(ctx context.Context, status string, limit, offset int) ([]*models.QuotationRequest, int64, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var list []*models.QuotationRequest
	for _, req := range r.requests {
		if status == "" || req.Status == status {
			list = append(list, req)
		}
	}
	total := int64(len(list))
	if offset > len(list) {
		return []*models.QuotationRequest{}, total, nil
	}
	end := offset + limit
	if end > len(list) {
		end = len(list)
	}
	return list[offset:end], total, nil
}

func (r *memoryAdminRepo) GetQuotationRequest(ctx context.Context, id uuid.UUID) (*models.QuotationRequest, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	req, ok := r.requests[id]
	if !ok {
		return nil, ErrNotFound
	}
	return req, nil
}

func (r *memoryAdminRepo) ListPayments(ctx context.Context, paymentType, status string, limit, offset int) ([]*models.PaymentRecord, int64, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var list []*models.PaymentRecord
	for _, p := range r.payments {
		if (paymentType == "" || p.PaymentType == paymentType) && (status == "" || p.Status == status) {
			list = append(list, p)
		}
	}
	total := int64(len(list))
	if offset > len(list) {
		return []*models.PaymentRecord{}, total, nil
	}
	end := offset + limit
	if end > len(list) {
		end = len(list)
	}
	return list[offset:end], total, nil
}

func (r *memoryAdminRepo) ListCommissionRules(ctx context.Context) ([]*models.CommissionRule, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var list []*models.CommissionRule
	for _, cr := range r.commissions {
		list = append(list, cr)
	}
	return list, nil
}

func (r *memoryAdminRepo) SetCommissionRule(ctx context.Context, rule *models.CommissionRule) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if rule.ID == uuid.Nil {
		rule.ID = uuid.New()
	}
	now := time.Now().UTC()
	rule.CreatedAt = now
	rule.UpdatedAt = now
	r.commissions[rule.ID] = rule
	return nil
}

func (r *memoryAdminRepo) CreateAuditLog(ctx context.Context, log *models.AuditLog) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if log.ID == uuid.Nil {
		log.ID = uuid.New()
	}
	log.CreatedAt = time.Now().UTC()
	r.auditLogs = append([]*models.AuditLog{log}, r.auditLogs...)
	return nil
}

func (r *memoryAdminRepo) ListAuditLogs(ctx context.Context, entityType, action string, limit, offset int) ([]*models.AuditLog, int64, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var list []*models.AuditLog
	for _, l := range r.auditLogs {
		if (entityType == "" || l.EntityType == entityType) && (action == "" || l.Action == action) {
			list = append(list, l)
		}
	}
	total := int64(len(list))
	if offset > len(list) {
		return []*models.AuditLog{}, total, nil
	}
	end := offset + limit
	if end > len(list) {
		end = len(list)
	}
	return list[offset:end], total, nil
}

func (r *memoryAdminRepo) GetSettings(ctx context.Context) (map[string]interface{}, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	res := make(map[string]interface{})
	for k, v := range r.settings {
		res[k] = v
	}
	return res, nil
}

func (r *memoryAdminRepo) UpdateSetting(ctx context.Context, key string, val interface{}, adminID uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.settings[key] = val
	return nil
}

func (r *memoryAdminRepo) ListGlobalVendorRegistrations(ctx context.Context, status string, limit, offset int) ([]*models.GlobalVendorRegistration, int64, error) {
	return []*models.GlobalVendorRegistration{}, 0, nil
}

func (r *memoryAdminRepo) GetGlobalVendorRegistration(ctx context.Context, id uuid.UUID) (*models.GlobalVendorRegistration, error) {
	return nil, ErrNotFound
}

func (r *memoryAdminRepo) ReviewGlobalVendorRegistration(ctx context.Context, id uuid.UUID, status, rejectionReason, reviewNotes string, adminID uuid.UUID) error {
	return nil
}

func (r *memoryAdminRepo) SuspendGlobalVendorRegistration(ctx context.Context, id uuid.UUID, reason string, adminID uuid.UUID) error {
	return nil
}

func (r *memoryAdminRepo) UnsuspendGlobalVendorRegistration(ctx context.Context, id uuid.UUID, notes string, adminID uuid.UUID) error {
	return nil
}

func (r *memoryAdminRepo) RequestGlobalVendorCorrection(ctx context.Context, req *models.GlobalVendorCorrectionRequest) error {
	return nil
}

func (r *memoryAdminRepo) ListGlobalVendorCorrections(ctx context.Context, registrationID uuid.UUID) ([]*models.GlobalVendorCorrectionRequest, error) {
	return []*models.GlobalVendorCorrectionRequest{}, nil
}

func (r *memoryAdminRepo) ReviewGlobalVendorCorrection(ctx context.Context, correctionID uuid.UUID, confirmed bool, adminID uuid.UUID) error {
	return nil
}

func (r *memoryAdminRepo) DirectEditGlobalVendorRegistration(ctx context.Context, registrationID uuid.UUID, reason string, changes map[string]interface{}, adminID uuid.UUID, adminName string) error {
	return nil
}

func (r *memoryAdminRepo) ListGlobalVendorHistory(ctx context.Context, registrationID uuid.UUID) ([]*models.GlobalVendorRegistrationHistory, error) {
	return []*models.GlobalVendorRegistrationHistory{}, nil
}

func (r *memoryAdminRepo) TriggerGlobalFormReverification(ctx context.Context, formVersion int, deadline *time.Time, reason string, adminID uuid.UUID) (int, error) {
	return 0, nil
}

func (r *memoryAdminRepo) ListCategorySuggestions(ctx context.Context, status string, limit, offset int) ([]*models.VendorCategorySuggestion, int64, error) {
	return []*models.VendorCategorySuggestion{}, 0, nil
}

func (r *memoryAdminRepo) ApproveCategorySuggestion(ctx context.Context, id uuid.UUID, opts *ApproveSuggestionOptions, adminID uuid.UUID) (*models.ServiceCategory, error) {
	return nil, ErrNotFound
}

func (r *memoryAdminRepo) RequestChangesCategorySuggestion(ctx context.Context, id uuid.UUID, notes string, adminID uuid.UUID) error {
	return nil
}

func (r *memoryAdminRepo) RejectCategorySuggestion(ctx context.Context, id uuid.UUID, notes string, adminID uuid.UUID) error {
	return nil
}

func (r *memoryAdminRepo) ListNotifications(ctx context.Context, limit, offset int) ([]*models.AdminNotification, int64, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	total := int64(len(r.notifications))
	if offset >= len(r.notifications) {
		return []*models.AdminNotification{}, total, nil
	}
	end := len(r.notifications)
	if limit > 0 && offset+limit < end {
		end = offset + limit
	}
	out := make([]*models.AdminNotification, 0, end-offset)
	for _, n := range r.notifications[offset:end] {
		cp := *n
		out = append(out, &cp)
	}
	return out, total, nil
}

func (r *memoryAdminRepo) CreateNotification(ctx context.Context, notif *models.AdminNotification) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	cp := *notif
	if cp.ID == uuid.Nil {
		cp.ID = uuid.New()
	}
	if cp.CreatedAt.IsZero() {
		cp.CreatedAt = time.Now().UTC()
	}
	r.notifications = append([]*models.AdminNotification{&cp}, r.notifications...)
	notif.ID = cp.ID
	return nil
}

func (r *memoryAdminRepo) MarkNotificationRead(ctx context.Context, id uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	for _, n := range r.notifications {
		if n.ID == id {
			n.IsRead = true
			return nil
		}
	}
	return ErrNotFound
}

func (r *memoryAdminRepo) ListListingUpdateRequests(ctx context.Context, status string, limit, offset int) ([]*models.ListingUpdateRequest, int64, error) {
	return []*models.ListingUpdateRequest{}, 0, nil
}

func (r *memoryAdminRepo) GetListingUpdateRequest(ctx context.Context, id uuid.UUID) (*models.ListingUpdateRequest, error) {
	return nil, ErrNotFound
}

func (r *memoryAdminRepo) ReviewListingUpdateRequest(ctx context.Context, id uuid.UUID, status, adminNotes string, adminID uuid.UUID) error {
	return nil
}

// -----------------------------------------------------------------------------
// 15. Promotional Banners
// -----------------------------------------------------------------------------

func clonePromotionalBanner(src *models.PromotionalBanner) *models.PromotionalBanner {
	if src == nil {
		return nil
	}
	cp := *src
	if src.DestinationCategoryID != nil {
		v := *src.DestinationCategoryID
		cp.DestinationCategoryID = &v
	}
	if src.StartsAt != nil {
		v := *src.StartsAt
		cp.StartsAt = &v
	}
	if src.EndsAt != nil {
		v := *src.EndsAt
		cp.EndsAt = &v
	}
	if src.CreatedBy != nil {
		v := *src.CreatedBy
		cp.CreatedBy = &v
	}
	if src.UpdatedBy != nil {
		v := *src.UpdatedBy
		cp.UpdatedBy = &v
	}
	if src.DeletedAt != nil {
		v := *src.DeletedAt
		cp.DeletedAt = &v
	}
	return &cp
}

func (r *memoryAdminRepo) ListPromotionalBanners(ctx context.Context, includeInactive bool) ([]*models.PromotionalBanner, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	var out []*models.PromotionalBanner
	for _, b := range r.banners {
		if b.DeletedAt != nil {
			continue
		}
		if !includeInactive && (!b.IsActive || !b.IsPublished) {
			continue
		}
		cp := clonePromotionalBanner(b)
		if cp.DestinationCategoryID != nil {
			if c, ok := r.categories[*cp.DestinationCategoryID]; ok && c.DeletedAt == nil {
				cp.DestinationCategoryName = c.Name
			}
		}
		out = append(out, cp)
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].DisplayOrder != out[j].DisplayOrder {
			return out[i].DisplayOrder < out[j].DisplayOrder
		}
		return out[i].CreatedAt.After(out[j].CreatedAt)
	})
	return out, nil
}

func (r *memoryAdminRepo) GetPromotionalBanner(ctx context.Context, id uuid.UUID) (*models.PromotionalBanner, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	b, ok := r.banners[id]
	if !ok || b.DeletedAt != nil {
		return nil, ErrNotFound
	}
	cp := clonePromotionalBanner(b)
	if cp.DestinationCategoryID != nil {
		if c, ok := r.categories[*cp.DestinationCategoryID]; ok && c.DeletedAt == nil {
			cp.DestinationCategoryName = c.Name
		}
	}
	return cp, nil
}

func (r *memoryAdminRepo) CreatePromotionalBanner(ctx context.Context, banner *models.PromotionalBanner) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	if r.banners == nil {
		r.banners = make(map[uuid.UUID]*models.PromotionalBanner)
	}
	if banner.ID == uuid.Nil {
		banner.ID = uuid.New()
	}
	now := time.Now().UTC()
	banner.CreatedAt = now
	banner.UpdatedAt = now
	r.banners[banner.ID] = clonePromotionalBanner(banner)
	return nil
}

func (r *memoryAdminRepo) UpdatePromotionalBanner(ctx context.Context, banner *models.PromotionalBanner) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	existing, ok := r.banners[banner.ID]
	if !ok || existing.DeletedAt != nil {
		return ErrNotFound
	}
	now := time.Now().UTC()
	banner.CreatedAt = existing.CreatedAt
	banner.CreatedBy = existing.CreatedBy
	banner.UpdatedAt = now
	r.banners[banner.ID] = clonePromotionalBanner(banner)
	return nil
}

func (r *memoryAdminRepo) SoftDeletePromotionalBanner(ctx context.Context, id uuid.UUID, adminID *uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	existing, ok := r.banners[id]
	if !ok || existing.DeletedAt != nil {
		return ErrNotFound
	}
	now := time.Now().UTC()
	existing.IsActive = false
	existing.IsPublished = false
	existing.DeletedAt = &now
	existing.UpdatedAt = now
	if adminID != nil {
		v := *adminID
		existing.UpdatedBy = &v
	}
	return nil
}

func (r *memoryAdminRepo) CountActiveImageURLReferences(ctx context.Context, imageURL string, excludeBannerID *uuid.UUID) (int64, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	trimmed := strings.TrimSpace(imageURL)
	if trimmed == "" {
		return 0, nil
	}
	var count int64
	for id, b := range r.banners {
		if b.DeletedAt != nil {
			continue
		}
		if excludeBannerID != nil && id == *excludeBannerID {
			continue
		}
		if strings.TrimSpace(b.ImageURL) == trimmed {
			count++
		}
	}
	for _, c := range r.categories {
		if c.DeletedAt == nil && strings.TrimSpace(c.IconURL) == trimmed {
			count++
		}
	}
	for _, l := range r.listings {
		if l.DeletedAt != nil {
			continue
		}
		for _, img := range l.Images {
			if strings.TrimSpace(img) == trimmed {
				count++
				break
			}
		}
	}
	return count, nil
}

func (r *memoryAdminRepo) ListHomeServiceSections(ctx context.Context, sectionType string) ([]*models.HomeServiceSectionItem, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	out := make([]*models.HomeServiceSectionItem, 0)
	for sec, items := range r.homeSections {
		if sectionType != "" && sec != sectionType {
			continue
		}
		for _, item := range items {
			c, ok := r.categories[item.CategoryID]
			if !ok || c.DeletedAt != nil {
				continue
			}
			cp := *item
			cp.Name = c.Name
			cp.Slug = c.Slug
			cp.IconURL = c.IconURL
			cp.BookingRules = c.BookingRules
			cp.CategoryActive = c.IsActive && c.ArchivedAt == nil && c.DeletedAt == nil
			out = append(out, &cp)
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].SectionType != out[j].SectionType {
			return out[i].SectionType < out[j].SectionType
		}
		if out[i].DisplayOrder != out[j].DisplayOrder {
			return out[i].DisplayOrder < out[j].DisplayOrder
		}
		return out[i].CreatedAt.Before(out[j].CreatedAt)
	})
	return out, nil
}

func (r *memoryAdminRepo) ReplaceHomeServiceSection(ctx context.Context, sectionType string, items []*models.HomeServiceSectionItem) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	if r.homeSections == nil {
		r.homeSections = make(map[string][]*models.HomeServiceSectionItem)
	}
	now := time.Now().UTC()
	stored := make([]*models.HomeServiceSectionItem, 0, len(items))
	for i, it := range items {
		id := it.ID
		if id == uuid.Nil {
			id = uuid.New()
		}
		cp := &models.HomeServiceSectionItem{
			ID:           id,
			SectionType:  sectionType,
			CategoryID:   it.CategoryID,
			DisplayOrder: i,
			IsActive:     it.IsActive,
			CreatedAt:    now,
			UpdatedAt:    now,
		}
		stored = append(stored, cp)
	}
	r.homeSections[sectionType] = stored
	return nil
}

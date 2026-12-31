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
)

type memoryVendorRepo struct {
	mu               sync.RWMutex
	globalRegs       map[uuid.UUID]*models.GlobalVendorRegistration
	serviceApps      map[string]*models.VendorApplication
	suggestions      map[uuid.UUID]*models.VendorCategorySuggestion
	vendorCategories map[uuid.UUID]*models.VendorCategory
	listings         map[uuid.UUID]*models.ProductListing
	notifications    []*models.VendorNotification
}

type memoryOrderRepo struct {
	mu       sync.RWMutex
	orders   map[uuid.UUID]*models.AdminOrder
	bookings map[uuid.UUID]*models.ServiceBooking
	history  map[uuid.UUID][]*models.OrderStatusHistory
}

var (
	memVendorOnce sync.Once
	memVendor     *memoryVendorRepo
	memOrderOnce  sync.Once
	memOrder      *memoryOrderRepo
)

func (m *MemoryStore) Vendor() VendorRepository {
	memVendorOnce.Do(func() {
		memVendor = &memoryVendorRepo{
			globalRegs:       make(map[uuid.UUID]*models.GlobalVendorRegistration),
			serviceApps:      make(map[string]*models.VendorApplication),
			suggestions:      make(map[uuid.UUID]*models.VendorCategorySuggestion),
			vendorCategories: make(map[uuid.UUID]*models.VendorCategory),
			listings:         make(map[uuid.UUID]*models.ProductListing),
		}
	})
	return memVendor
}

func (m *MemoryStore) Orders() OrderRepository {
	memOrderOnce.Do(func() {
		memOrder = &memoryOrderRepo{
			orders:   make(map[uuid.UUID]*models.AdminOrder),
			bookings: make(map[uuid.UUID]*models.ServiceBooking),
			history:  make(map[uuid.UUID][]*models.OrderStatusHistory),
		}
	})
	return memOrder
}

func (t *memoryTxStore) Vendor() VendorRepository {
	return t.parent.Vendor()
}

func (t *memoryTxStore) Orders() OrderRepository {
	return t.parent.Orders()
}

// -----------------------------------------------------------------------------
// Vendor Repository Methods
// -----------------------------------------------------------------------------

func (r *memoryVendorRepo) GetGlobalVendorRegistration(ctx context.Context, userID uuid.UUID) (*models.GlobalVendorRegistration, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	reg, ok := r.globalRegs[userID]
	if !ok {
		return nil, ErrNotFound
	}
	return reg, nil
}

func (r *memoryVendorRepo) SaveGlobalVendorDraft(ctx context.Context, reg *models.GlobalVendorRegistration) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if reg.ID == uuid.Nil {
		reg.ID = uuid.New()
	}
	now := time.Now().UTC()
	reg.UpdatedAt = now
	if reg.CreatedAt.IsZero() {
		reg.CreatedAt = now
	}
	r.globalRegs[reg.UserID] = reg
	return nil
}

func (r *memoryVendorRepo) SubmitGlobalVendorRegistration(ctx context.Context, reg *models.GlobalVendorRegistration) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if reg.ID == uuid.Nil {
		reg.ID = uuid.New()
	}
	now := time.Now().UTC()
	reg.Status = "pending_review"
	reg.SubmittedAt = &now
	reg.UpdatedAt = now
	if reg.CreatedAt.IsZero() {
		reg.CreatedAt = now
	}
	r.globalRegs[reg.UserID] = reg
	return nil
}

func (r *memoryVendorRepo) ListAvailableMainServices(ctx context.Context) ([]*models.ServiceCategory, error) {
	if globalMemAdmin != nil {
		globalMemAdmin.mu.RLock()
		defer globalMemAdmin.mu.RUnlock()
		var res []*models.ServiceCategory
		for _, c := range globalMemAdmin.categories {
			if c.ParentID == nil && c.IsActive {
				res = append(res, c)
			}
		}
		return res, nil
	}
	return []*models.ServiceCategory{}, nil
}

func (r *memoryVendorRepo) GetServiceCategoryByID(ctx context.Context, id uuid.UUID) (*models.ServiceCategory, error) {
	if globalMemAdmin != nil {
		globalMemAdmin.mu.RLock()
		defer globalMemAdmin.mu.RUnlock()
		if cat, ok := globalMemAdmin.categories[id]; ok {
			cp := *cat
			return &cp, nil
		}
	}
	return nil, fmt.Errorf("service category not found")
}

func (r *memoryVendorRepo) GetServiceForm(ctx context.Context, serviceID uuid.UUID) (*models.FormDefinition, error) {
	return &models.FormDefinition{
		ID:         uuid.New(),
		CategoryID: &serviceID,
		FormType:   "service_qualification",
		Title:      "Service Verification Form",
		Status:     "published",
		Version:    1,
		Schema:     []byte(`{"fields":[]}`),
	}, nil
}

func (r *memoryVendorRepo) GetGlobalVendorForm(ctx context.Context) (*models.FormDefinition, error) {
	if globalMemAdmin != nil {
		globalMemAdmin.mu.RLock()
		var best *models.FormDefinition
		for _, f := range globalMemAdmin.forms {
			if f.CategoryID == nil && f.FormType == "global_vendor_registration" && f.Status == "published" {
				if best == nil || f.Version > best.Version {
					best = f
				}
			}
		}
		globalMemAdmin.mu.RUnlock()
		if best != nil {
			return best, nil
		}
	}
	return &models.FormDefinition{
		ID:       uuid.New(),
		FormType: "global_vendor_registration",
		Title:    "Global Vendor Registration Form",
		Status:   "published",
		Version:  1,
		Schema:   []byte(`{"fields":[]}`),
	}, nil
}

func (r *memoryVendorRepo) CreateServiceApplication(ctx context.Context, app *models.VendorApplication) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if app.ID == uuid.Nil {
		app.ID = uuid.New()
	}
	catIDStr := ""
	if app.CategoryID != nil {
		catIDStr = app.CategoryID.String()
	}
	key := fmt.Sprintf("%s:%s", app.UserID.String(), catIDStr)
	r.serviceApps[key] = app
	return nil
}

func (r *memoryVendorRepo) ListVendorServiceApplications(ctx context.Context, userID uuid.UUID) ([]*models.VendorApplication, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var res []*models.VendorApplication
	for _, app := range r.serviceApps {
		if app.UserID == userID {
			res = append(res, app)
		}
	}
	return res, nil
}

func (r *memoryVendorRepo) GetVendorServiceApplication(ctx context.Context, userID uuid.UUID, serviceID uuid.UUID) (*models.VendorApplication, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	key := fmt.Sprintf("%s:%s", userID.String(), serviceID.String())
	if app, ok := r.serviceApps[key]; ok {
		return app, nil
	}
	return nil, ErrNotFound
}

func (r *memoryVendorRepo) CreateCategorySuggestion(ctx context.Context, sugg *models.VendorCategorySuggestion) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if sugg.ID == uuid.Nil {
		sugg.ID = uuid.New()
	}
	sugg.Status = "pending"
	r.suggestions[sugg.ID] = sugg
	return nil
}

func (r *memoryVendorRepo) ListVendorCategorySuggestions(ctx context.Context, applicationID uuid.UUID) ([]*models.VendorCategorySuggestion, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var res []*models.VendorCategorySuggestion
	for _, s := range r.suggestions {
		if s.ApplicationID == applicationID {
			res = append(res, s)
		}
	}
	return res, nil
}

func (r *memoryVendorRepo) GetRootServiceAncestor(ctx context.Context, categoryID uuid.UUID) (uuid.UUID, error) {
	if globalMemAdmin != nil {
		globalMemAdmin.mu.RLock()
		defer globalMemAdmin.mu.RUnlock()
		currID := categoryID
		for i := 0; i < 20; i++ {
			cat, ok := globalMemAdmin.categories[currID]
			if !ok {
				return currID, nil
			}
			if cat.ParentID == nil {
				return cat.ID, nil
			}
			currID = *cat.ParentID
		}
	}
	return categoryID, nil
}

func (r *memoryVendorRepo) IsCategoryChainActive(ctx context.Context, categoryID uuid.UUID) (bool, error) {
	if globalMemAdmin != nil {
		globalMemAdmin.mu.RLock()
		defer globalMemAdmin.mu.RUnlock()
		currID := categoryID
		for i := 0; i < 20; i++ {
			cat, ok := globalMemAdmin.categories[currID]
			if !ok {
				return i == 0, nil
			}
			if !cat.IsActive || cat.ArchivedAt != nil || cat.DeletedAt != nil {
				return false, nil
			}
			if cat.ParentID == nil {
				return true, nil
			}
			currID = *cat.ParentID
		}
	}
	return true, nil
}

func (r *memoryVendorRepo) CreateListing(ctx context.Context, listing *models.ProductListing) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if listing.ID == uuid.Nil {
		listing.ID = uuid.New()
	}
	if listing.ApprovalStatus == "" {
		listing.ApprovalStatus = "approved"
	}
	normalizeListingInventoryDefaults(listing)
	r.listings[listing.ID] = listing
	if globalMemAdmin != nil {
		globalMemAdmin.mu.Lock()
		globalMemAdmin.listings[listing.ID] = listing
		globalMemAdmin.mu.Unlock()
	}
	return nil
}

func (r *memoryVendorRepo) ListVendorListings(ctx context.Context, vendorID uuid.UUID) ([]*models.ProductListing, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var res []*models.ProductListing
	for _, l := range r.listings {
		if l.VendorID == vendorID {
			cp := *l
			if cp.VendorCategoryID != nil && r.vendorCategories != nil {
				if vc, ok := r.vendorCategories[*cp.VendorCategoryID]; ok {
					cp.VendorCategoryName = vc.Name
				}
			}
			res = append(res, &cp)
		}
	}
	return res, nil
}

func (r *memoryVendorRepo) GetListing(ctx context.Context, listingID uuid.UUID) (*models.ProductListing, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	if l, ok := r.listings[listingID]; ok {
		cp := *l
		if cp.VendorCategoryID != nil && r.vendorCategories != nil {
			if vc, ok := r.vendorCategories[*cp.VendorCategoryID]; ok {
				cp.VendorCategoryName = vc.Name
			}
		}
		return &cp, nil
	}
	return nil, ErrNotFound
}

func (r *memoryVendorRepo) ListVendorCategories(ctx context.Context, vendorID uuid.UUID, mainServiceID *uuid.UUID) ([]*models.VendorCategory, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]*models.VendorCategory, 0)
	for _, vc := range r.vendorCategories {
		if vc.VendorID != vendorID {
			continue
		}
		if mainServiceID != nil && vc.MainServiceID != *mainServiceID {
			continue
		}
		cp := *vc
		out = append(out, &cp)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].SortOrder != out[j].SortOrder {
			return out[i].SortOrder < out[j].SortOrder
		}
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out, nil
}

func (r *memoryVendorRepo) ListPublicVendorCategories(ctx context.Context, vendorID uuid.UUID) ([]*models.VendorCategory, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]*models.VendorCategory, 0)
	for _, vc := range r.vendorCategories {
		if vc.VendorID != vendorID || !vc.IsActive {
			continue
		}
		cp := *vc
		out = append(out, &cp)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].SortOrder != out[j].SortOrder {
			return out[i].SortOrder < out[j].SortOrder
		}
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out, nil
}

func (r *memoryVendorRepo) GetVendorCategoryByID(ctx context.Context, id uuid.UUID) (*models.VendorCategory, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	if r.vendorCategories != nil {
		if vc, ok := r.vendorCategories[id]; ok {
			cp := *vc
			return &cp, nil
		}
	}
	return nil, ErrNotFound
}

func (r *memoryVendorRepo) CreateVendorCategory(ctx context.Context, cat *models.VendorCategory) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.vendorCategories == nil {
		r.vendorCategories = make(map[uuid.UUID]*models.VendorCategory)
	}
	now := time.Now().UTC()
	if cat.ID == uuid.Nil {
		cat.ID = uuid.New()
	}
	cat.CreatedAt = now
	cat.UpdatedAt = now
	cp := *cat
	r.vendorCategories[cp.ID] = &cp
	return nil
}

func (r *memoryVendorRepo) UpdateVendorCategory(ctx context.Context, cat *models.VendorCategory) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.vendorCategories == nil {
		return ErrNotFound
	}
	existing, ok := r.vendorCategories[cat.ID]
	if !ok || existing.VendorID != cat.VendorID {
		return ErrNotFound
	}
	now := time.Now().UTC()
	cat.UpdatedAt = now
	cp := *cat
	cp.CreatedAt = existing.CreatedAt
	r.vendorCategories[cat.ID] = &cp
	return nil
}

func (r *memoryVendorRepo) ReorderVendorCategories(ctx context.Context, vendorID uuid.UUID, items []VendorCategoryReorderItem) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.vendorCategories == nil {
		return nil
	}
	now := time.Now().UTC()
	for _, it := range items {
		if vc, ok := r.vendorCategories[it.ID]; ok && vc.VendorID == vendorID {
			vc.SortOrder = it.SortOrder
			vc.UpdatedAt = now
		}
	}
	return nil
}

func (r *memoryVendorRepo) CountVendorCategoryChildren(ctx context.Context, categoryID uuid.UUID) (int, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	count := 0
	for _, vc := range r.vendorCategories {
		if vc.ParentID != nil && *vc.ParentID == categoryID {
			count++
		}
	}
	return count, nil
}

func (r *memoryVendorRepo) DeleteVendorCategory(ctx context.Context, vendorID, categoryID uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.vendorCategories == nil {
		return ErrNotFound
	}
	vc, ok := r.vendorCategories[categoryID]
	if !ok || vc.VendorID != vendorID {
		return ErrNotFound
	}
	for _, c := range r.vendorCategories {
		if c.ParentID != nil && *c.ParentID == categoryID {
			return fmt.Errorf("cannot delete category with nested child categories")
		}
	}
	now := time.Now().UTC()
	for _, l := range r.listings {
		if l.VendorID == vendorID && l.VendorCategoryID != nil && *l.VendorCategoryID == categoryID {
			l.VendorCategoryID = nil
			l.VendorCategoryName = ""
			l.UpdatedAt = now
		}
	}
	if globalMemAdmin != nil {
		globalMemAdmin.mu.Lock()
		for _, l := range globalMemAdmin.listings {
			if l.VendorID == vendorID && l.VendorCategoryID != nil && *l.VendorCategoryID == categoryID {
				l.VendorCategoryID = nil
				l.VendorCategoryName = ""
				l.UpdatedAt = now
			}
		}
		globalMemAdmin.mu.Unlock()
	}
	delete(r.vendorCategories, categoryID)
	return nil
}

func (r *memoryVendorRepo) AssignListingVendorCategory(ctx context.Context, vendorID, listingID uuid.UUID, vendorCategoryID *uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	l, ok := r.listings[listingID]
	if !ok || l.VendorID != vendorID {
		return ErrNotFound
	}
	now := time.Now().UTC()
	l.VendorCategoryID = vendorCategoryID
	l.VendorCategoryName = ""
	if vendorCategoryID != nil && r.vendorCategories != nil {
		if vc, vcOK := r.vendorCategories[*vendorCategoryID]; vcOK {
			l.VendorCategoryName = vc.Name
		}
	}
	l.UpdatedAt = now
	if globalMemAdmin != nil {
		globalMemAdmin.mu.Lock()
		if al, aok := globalMemAdmin.listings[listingID]; aok {
			al.VendorCategoryID = l.VendorCategoryID
			al.VendorCategoryName = l.VendorCategoryName
			al.UpdatedAt = now
		}
		globalMemAdmin.mu.Unlock()
	}
	return nil
}

func (r *memoryVendorRepo) CreateListingUpdateRequest(ctx context.Context, req *models.ListingUpdateRequest) error {
	return nil
}

func (r *memoryVendorRepo) ListVendorListingUpdateRequests(ctx context.Context, vendorID uuid.UUID) ([]*models.ListingUpdateRequest, error) {
	return []*models.ListingUpdateRequest{}, nil
}

func (r *memoryVendorRepo) ListVendorNotifications(ctx context.Context, userID uuid.UUID) ([]*models.VendorNotification, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]*models.VendorNotification, 0)
	for _, n := range r.notifications {
		if n.UserID == userID {
			out = append(out, n)
		}
	}
	return out, nil
}

func (r *memoryVendorRepo) CreateNotification(ctx context.Context, n *models.VendorNotification) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if n.ID == uuid.Nil {
		n.ID = uuid.New()
	}
	if n.CreatedAt.IsZero() {
		n.CreatedAt = time.Now().UTC()
	}
	r.notifications = append(r.notifications, n)
	return nil
}

func (r *memoryVendorRepo) MarkVendorNotificationRead(ctx context.Context, userID, notificationID uuid.UUID) error {
	return nil
}

func (r *memoryVendorRepo) MarkAllVendorNotificationsRead(ctx context.Context, userID uuid.UUID) error {
	return nil
}

func (r *memoryVendorRepo) ListPendingCorrectionsForVendor(ctx context.Context, userID uuid.UUID) ([]*models.GlobalVendorCorrectionRequest, error) {
	return []*models.GlobalVendorCorrectionRequest{}, nil
}

func (r *memoryVendorRepo) SubmitVendorCorrections(ctx context.Context, userID uuid.UUID, corrections map[string]interface{}) error {
	return nil
}

func (r *memoryVendorRepo) ResubmitGlobalRegistration(ctx context.Context, userID uuid.UUID, reg *models.GlobalVendorRegistration) error {
	return r.SubmitGlobalVendorRegistration(ctx, reg)
}

func (r *memoryVendorRepo) UpdateVendorBusinessLocation(ctx context.Context, userID uuid.UUID, businessAddress json.RawMessage, operatingLocations []string) (*models.GlobalVendorRegistration, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	reg, ok := r.globalRegs[userID]
	if !ok {
		return nil, ErrNotFound
	}
	if len(businessAddress) == 0 {
		businessAddress = []byte("{}")
	}
	opLocs := operatingLocations
	if len(opLocs) == 0 {
		opLocs = reg.OperatingLocations
	}
	reg.BusinessAddress = businessAddress
	reg.OperatingLocations = opLocs
	reg.FormData = mergeVendorLocationFormData(reg.FormData, businessAddress, opLocs)
	reg.UpdatedAt = time.Now().UTC()
	return reg, nil
}

// -----------------------------------------------------------------------------
// Order Repository Methods
// -----------------------------------------------------------------------------

func (r *memoryOrderRepo) CreateProductOrder(ctx context.Context, order *models.AdminOrder) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if order.ID == uuid.Nil {
		order.ID = uuid.New()
	}
	now := time.Now().UTC()
	order.CreatedAt = now
	order.UpdatedAt = now
	order.Status = "pending"
	r.orders[order.ID] = order
	if globalMemAdmin != nil {
		globalMemAdmin.mu.Lock()
		globalMemAdmin.orders[order.ID] = order
		globalMemAdmin.mu.Unlock()
	}

	hist := &models.OrderStatusHistory{
		ID:              uuid.New(),
		OrderID:         order.ID,
		EntityType:      "order",
		PreviousStatus:  "",
		NewStatus:       "pending",
		ActorType:       "customer",
		ChangedByUserID: &order.CustomerID,
		Reason:          "Order placed",
		CreatedAt:       now,
	}
	r.history[order.ID] = append(r.history[order.ID], hist)
	return nil
}

func (r *memoryOrderRepo) CreateServiceBooking(ctx context.Context, order *models.AdminOrder, booking *models.ServiceBooking) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	// Check exclusion constraint: overlapping bookings for same vendor
	for _, b := range r.bookings {
		if b.VendorID == booking.VendorID && (b.BookingStatus == "confirmed" || b.BookingStatus == "in_service") {
			// Overlap condition: start < existing.End && end > existing.Start
			if booking.StartAt.Before(b.EndAt) && booking.EndAt.After(b.StartAt) {
				return ErrSlotUnavailable
			}
		}
	}

	if order.ID == uuid.Nil {
		order.ID = uuid.New()
	}
	if booking.ID == uuid.Nil {
		booking.ID = uuid.New()
	}
	now := time.Now().UTC()
	order.CreatedAt = now
	order.UpdatedAt = now
	order.Status = "confirmed"

	booking.OrderID = order.ID
	booking.CreatedAt = now
	booking.UpdatedAt = now
	booking.BookingStatus = "confirmed"

	r.orders[order.ID] = order
	r.bookings[booking.ID] = booking
	if globalMemAdmin != nil {
		globalMemAdmin.mu.Lock()
		globalMemAdmin.orders[order.ID] = order
		globalMemAdmin.mu.Unlock()
	}

	hist := &models.OrderStatusHistory{
		ID:              uuid.New(),
		OrderID:         order.ID,
		BookingID:       &booking.ID,
		EntityType:      "booking",
		PreviousStatus:  "",
		NewStatus:       "confirmed",
		ActorType:       "customer",
		ChangedByUserID: &order.CustomerID,
		Reason:          "Appointment booked",
		CreatedAt:       now,
	}
	r.history[order.ID] = append(r.history[order.ID], hist)
	return nil
}

func (r *memoryOrderRepo) enrichMemOrder(o *models.AdminOrder) *models.AdminOrder {
	if o == nil {
		return nil
	}
	cp := *o
	// Resolve registered business name when present in memoryVendorRepo.
	if memVendor != nil {
		memVendor.mu.RLock()
		if gvr, ok := memVendor.globalRegs[cp.VendorID]; ok && gvr != nil && gvr.BusinessName != "" {
			cp.VendorName = gvr.BusinessName
			cp.VendorBusinessName = gvr.BusinessName
		}
		if cp.ListingID != nil {
			if l, ok := memVendor.listings[*cp.ListingID]; ok && l != nil && len(l.Images) > 0 {
				cp.ListingImages = append([]string{}, l.Images...)
				cp.ListingImage = l.Images[0]
			}
		}
		memVendor.mu.RUnlock()
	}

	// Extract selected payment_method (never invent one).
	for _, raw := range [][]byte{cp.ConfigurationSnapshot, cp.OrderDetails} {
		if len(raw) == 0 {
			continue
		}
		var m map[string]interface{}
		if json.Unmarshal(raw, &m) == nil {
			if pm, ok := m["payment_method"].(string); ok && pm != "" {
				cp.PaymentMethod = pm
				break
			}
		}
	}
	if cp.PaymentStatus == "" {
		cp.PaymentStatus = "not_recorded"
		cp.PaymentVerified = false
		cp.PaidAmount = 0
	}

	for _, b := range r.bookings {
		if b.OrderID == cp.ID {
			bCp := *b
			bCp.VendorName = cp.VendorName
			cp.Booking = &bCp
			break
		}
	}
	return &cp
}

func (r *memoryOrderRepo) ListSubOrdersByMasterOrderID(_ context.Context, masterOrderID uuid.UUID) ([]*models.AdminOrder, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var out []*models.AdminOrder
	for _, o := range r.orders {
		if o.MasterOrderID != nil && *o.MasterOrderID == masterOrderID {
			out = append(out, r.enrichMemOrder(o))
		}
	}
	return out, nil
}

func (r *memoryOrderRepo) ListExpiredReservedOrders(_ context.Context, now time.Time) ([]*models.AdminOrder, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	nowUTC := now.UTC()
	var out []*models.AdminOrder
	for _, o := range r.orders {
		if o.StockState != models.OrderStockStateReserved || o.Status != "pending" {
			continue
		}
		payStatus := "pending"
		if o.MasterOrderID != nil && globalMemoryPackageRepo != nil {
			globalMemoryPackageRepo.mu.RLock()
			if mo, ok := globalMemoryPackageRepo.masterOrders[*o.MasterOrderID]; ok && mo != nil {
				payStatus = mo.PaymentStatus
			}
			globalMemoryPackageRepo.mu.RUnlock()
		}
		onlineExpired := o.PaymentExpiresAt != nil && !o.PaymentExpiresAt.After(nowUTC) && (payStatus == "pending" || payStatus == "failed")
		vendorExpired := o.VendorResponseDueAt != nil && !o.VendorResponseDueAt.After(nowUTC)
		if onlineExpired || vendorExpired {
			cp := r.enrichMemOrder(o)
			cp.PaymentStatus = payStatus
			out = append(out, cp)
		}
	}
	return out, nil
}

func (r *memoryOrderRepo) GetOrder(ctx context.Context, orderID uuid.UUID) (*models.AdminOrder, *models.ServiceBooking, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	order, ok := r.orders[orderID]
	if !ok {
		return nil, nil, ErrNotFound
	}
	enriched := r.enrichMemOrder(order)
	return enriched, enriched.Booking, nil
}

func (r *memoryOrderRepo) ListCustomerOrders(ctx context.Context, customerID uuid.UUID) ([]*models.AdminOrder, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var res []*models.AdminOrder
	for _, o := range r.orders {
		if o.CustomerID == customerID {
			res = append(res, r.enrichMemOrder(o))
		}
	}
	return res, nil
}

func (r *memoryOrderRepo) ListVendorIncomingOrders(ctx context.Context, vendorID uuid.UUID) ([]*models.AdminOrder, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var res []*models.AdminOrder
	for _, o := range r.orders {
		if o.VendorID == vendorID {
			res = append(res, r.enrichMemOrder(o))
		}
	}
	return res, nil
}

func (r *memoryOrderRepo) TransitionOrderStatus(ctx context.Context, orderID uuid.UUID, fromStatus, toStatus string, actorType string, actorID *uuid.UUID, reason string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	order, ok := r.orders[orderID]
	if !ok {
		return ErrNotFound
	}
	if order.Status != fromStatus {
		return ErrInvalidTransition
	}
	old := order.Status
	order.Status = toStatus
	order.UpdatedAt = time.Now().UTC()

	hist := &models.OrderStatusHistory{
		ID:              uuid.New(),
		OrderID:         orderID,
		EntityType:      "order",
		PreviousStatus:  old,
		NewStatus:       toStatus,
		ActorType:       actorType,
		ChangedByUserID: actorID,
		Reason:          reason,
		CreatedAt:       time.Now().UTC(),
	}
	r.history[orderID] = append(r.history[orderID], hist)
	return nil
}

func (r *memoryOrderRepo) TransitionBookingStatus(ctx context.Context, bookingID uuid.UUID, fromStatus, toStatus string, actorType string, actorID *uuid.UUID, reason string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	booking, ok := r.bookings[bookingID]
	if !ok {
		return ErrNotFound
	}
	if booking.BookingStatus != fromStatus {
		return ErrInvalidTransition
	}
	old := booking.BookingStatus
	bookingTarget := toStatus
	if toStatus == "rejected" {
		bookingTarget = "cancelled"
	}
	booking.BookingStatus = bookingTarget
	booking.UpdatedAt = time.Now().UTC()

	if ord, ok := r.orders[booking.OrderID]; ok && ord != nil {
		if toStatus == "confirmed" || toStatus == "in_service" || toStatus == "completed" || toStatus == "cancelled" || toStatus == "rejected" {
			ord.Status = toStatus
			ord.UpdatedAt = time.Now().UTC()
		}
	}

	hist := &models.OrderStatusHistory{
		ID:              uuid.New(),
		OrderID:         booking.OrderID,
		BookingID:       &bookingID,
		EntityType:      "booking",
		PreviousStatus:  old,
		NewStatus:       toStatus,
		ActorType:       actorType,
		ChangedByUserID: actorID,
		Reason:          reason,
		CreatedAt:       time.Now().UTC(),
	}
	r.history[booking.OrderID] = append(r.history[booking.OrderID], hist)
	return nil
}

func (r *memoryOrderRepo) RescheduleBooking(ctx context.Context, bookingID uuid.UUID, newDate string, newStart, newEnd time.Time, timezone string, actorType string, actorID *uuid.UUID, reason string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	booking, ok := r.bookings[bookingID]
	if !ok {
		return ErrNotFound
	}

	if booking.RescheduleCount >= 3 {
		return fmt.Errorf("reschedule limit reached (maximum 3 reschedules allowed)")
	}

	// Collision check for new slot
	for id, b := range r.bookings {
		if id != bookingID && b.VendorID == booking.VendorID && (b.BookingStatus == "confirmed" || b.BookingStatus == "in_service") {
			if newStart.Before(b.EndAt) && newEnd.After(b.StartAt) {
				return ErrSlotUnavailable
			}
		}
	}

	old := booking.BookingStatus
	booking.ServiceDate = newDate
	booking.StartAt = newStart
	booking.EndAt = newEnd
	booking.Timezone = timezone
	booking.RescheduleCount++
	booking.UpdatedAt = time.Now().UTC()

	hist := &models.OrderStatusHistory{
		ID:              uuid.New(),
		OrderID:         booking.OrderID,
		BookingID:       &bookingID,
		EntityType:      "booking",
		PreviousStatus:  old,
		NewStatus:       "rescheduled",
		ActorType:       actorType,
		ChangedByUserID: actorID,
		Reason:          fmt.Sprintf("Rescheduled: %s", reason),
		CreatedAt:       time.Now().UTC(),
	}
	r.history[booking.OrderID] = append(r.history[booking.OrderID], hist)
	return nil
}

func (r *memoryOrderRepo) GetStatusHistory(ctx context.Context, orderID uuid.UUID) ([]*models.OrderStatusHistory, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.history[orderID], nil
}

func (r *memoryOrderRepo) UpdateOrderDeliveryAddress(ctx context.Context, orderID uuid.UUID, newDetails json.RawMessage, newBookingAddress json.RawMessage) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	o, ok := r.orders[orderID]
	if !ok {
		return ErrNotFound
	}
	o.OrderDetails = newDetails
	o.UpdatedAt = time.Now().UTC()
	if len(newBookingAddress) > 0 {
		for _, b := range r.bookings {
			if b.OrderID == orderID {
				b.ServiceAddress = newBookingAddress
				b.UpdatedAt = time.Now().UTC()
				break
			}
		}
	}
	return nil
}

func (r *memoryOrderRepo) ReplaceOrderVendor(ctx context.Context, orderID, newVendorID, newListingID uuid.UUID, newTotalAmount float64, newStatus string, newDetails json.RawMessage) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	o, ok := r.orders[orderID]
	if !ok {
		return ErrNotFound
	}
	o.VendorID = newVendorID
	lid := newListingID
	o.ListingID = &lid
	o.TotalAmount = newTotalAmount
	if newStatus != "" {
		o.Status = newStatus
	}
	if len(newDetails) > 0 {
		o.OrderDetails = newDetails
	}
	o.UpdatedAt = time.Now().UTC()
	return nil
}

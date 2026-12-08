package admin

import (
	"context"
	"testing"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
)

func setupTestService(t *testing.T) (Service, database.Store) {
	t.Helper()
	store := database.NewMemoryStore()
	svc := NewService(store, "test-jwt-secret-key-32-chars-long!", 60, 30)
	return svc, store
}

func TestAdminAuth_LoginAndLockout(t *testing.T) {
	svc, store := setupTestService(t)
	ctx := context.Background()

	hash, _ := bcrypt.GenerateFromPassword([]byte("Secret123!"), bcrypt.DefaultCost)
	admin := &models.AdminUser{
		ID:           uuid.New(),
		Email:        "super@dodouniverse.com",
		Phone:        "+919876543210",
		FullName:     "Chief Administrator",
		Role:         models.AdminRoleSuper,
		PasswordHash: string(hash),
		IsActive:     true,
	}
	if err := store.Admin().CreateAdmin(ctx, admin); err != nil {
		t.Fatalf("Failed to create admin: %v", err)
	}

	// 1. Successful login
	resp, err := svc.Login(ctx, "super@dodouniverse.com", "Secret123!", "127.0.0.1")
	if err != nil {
		t.Fatalf("Expected successful login, got: %v", err)
	}
	if resp.Tokens.AccessToken == "" || resp.Tokens.RefreshToken == "" {
		t.Fatalf("Expected tokens to be populated")
	}

	// 2. Failed login with wrong password
	_, err = svc.Login(ctx, "super@dodouniverse.com", "WrongPassword", "127.0.0.1")
	if err != ErrInvalidCredentials {
		t.Fatalf("Expected ErrInvalidCredentials, got: %v", err)
	}

	// 3. Failed attempts lockout (4 more failures -> 5 total)
	for i := 0; i < 4; i++ {
		_, _ = svc.Login(ctx, "super@dodouniverse.com", "WrongPassword", "127.0.0.1")
	}

	// 4. Now locked out
	_, err = svc.Login(ctx, "super@dodouniverse.com", "Secret123!", "127.0.0.1")
	if err != ErrAdminLocked {
		t.Fatalf("Expected ErrAdminLocked after 5 failures, got: %v", err)
	}
}

func TestAdminAuth_RefreshTokenAndLogout(t *testing.T) {
	svc, store := setupTestService(t)
	ctx := context.Background()

	hash, _ := bcrypt.GenerateFromPassword([]byte("Secret123!"), bcrypt.DefaultCost)
	admin := &models.AdminUser{
		ID:           uuid.New(),
		Email:        "ops@dodouniverse.com",
		Phone:        "+919876543211",
		FullName:     "Operations Admin",
		Role:         models.AdminRoleOperations,
		PasswordHash: string(hash),
		IsActive:     true,
	}
	_ = store.Admin().CreateAdmin(ctx, admin)

	resp, err := svc.Login(ctx, "ops@dodouniverse.com", "Secret123!", "127.0.0.1")
	if err != nil {
		t.Fatalf("Login failed: %v", err)
	}

	// Refresh token
	newTokens, err := svc.RefreshToken(ctx, resp.Tokens.RefreshToken)
	if err != nil {
		t.Fatalf("RefreshToken failed: %v", err)
	}
	if newTokens.AccessToken == "" {
		t.Fatalf("Expected new access token")
	}

	// Old refresh token must now be revoked
	_, err = svc.RefreshToken(ctx, resp.Tokens.RefreshToken)
	if err == nil {
		t.Fatalf("Expected old refresh token to fail after rotation")
	}

	// Logout with new token
	if err := svc.Logout(ctx, newTokens.RefreshToken); err != nil {
		t.Fatalf("Logout failed: %v", err)
	}

	// Token must be revoked after logout
	_, err = svc.RefreshToken(ctx, newTokens.RefreshToken)
	if err == nil {
		t.Fatalf("Expected token to fail after logout")
	}
}

func TestAdmin_CategoriesHierarchy(t *testing.T) {
	svc, _ := setupTestService(t)
	ctx := context.Background()

	actor := &models.AdminClaims{
		AdminID:  uuid.New().String(),
		FullName: "Super Admin",
		Role:     models.AdminRoleSuper,
	}

	// Create root category (Bricks)
	root, err := svc.CreateCategory(ctx, &models.ServiceCategory{
		Name:         "Bricks",
		CategoryType: "container",
	}, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("Failed to create root category: %v", err)
	}

	// Create level 1 child (Red Clay Bricks)
	child1, err := svc.CreateCategory(ctx, &models.ServiceCategory{
		ParentID:     &root.ID,
		Name:         "Red Clay Bricks",
		CategoryType: "product_category",
	}, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("Failed to create child 1: %v", err)
	}

	// Create level 2 child (Material + Transportation)
	_, err = svc.CreateCategory(ctx, &models.ServiceCategory{
		ParentID:      &child1.ID,
		Name:          "Material + Transportation",
		CategoryType:  "bookable_service",
		AllowListings: true,
	}, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("Failed to create child 2: %v", err)
	}

	// Verify tree hierarchy
	tree, err := svc.ListCategoriesTree(ctx)
	if err != nil {
		t.Fatalf("Failed to list tree: %v", err)
	}

	if len(tree) != 1 {
		t.Fatalf("Expected 1 root category, got %d", len(tree))
	}
	if len(tree[0].Children) != 1 {
		t.Fatalf("Expected 1 level-1 child, got %d", len(tree[0].Children))
	}
	if len(tree[0].Children[0].Children) != 1 {
		t.Fatalf("Expected 1 level-2 child, got %d", len(tree[0].Children[0].Children))
	}
}

func TestAdmin_DashboardMetricsZeroFakeData(t *testing.T) {
	svc, _ := setupTestService(t)
	ctx := context.Background()

	// Metrics on empty database must return exact 0 values, never fabricated numbers
	metrics, err := svc.GetMetrics(ctx)
	if err != nil {
		t.Fatalf("Failed to get metrics: %v", err)
	}

	if metrics.TotalPeople != 0 {
		t.Fatalf("Expected TotalPeople=0, got %d", metrics.TotalPeople)
	}
	if metrics.TotalOrders != 0 {
		t.Fatalf("Expected TotalOrders=0, got %d", metrics.TotalOrders)
	}
	if metrics.ActiveVendors != 0 {
		t.Fatalf("Expected ActiveVendors=0, got %d", metrics.ActiveVendors)
	}
}

func TestAdmin_ListingModerationNotificationsAndDeduplication(t *testing.T) {
	svc, store := setupTestService(t)
	ctx := context.Background()

	vendorID := uuid.New()
	otherVendorID := uuid.New()
	listingID := uuid.New()
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID:             listingID,
		VendorID:       vendorID,
		CategoryID:     uuid.New(),
		Title:          "Red Clay Bricks Premium",
		ListingType:    "direct_order",
		UnitPrice:      12.50,
		PricingUnit:    "piece",
		ApprovalStatus: "pending",
		IsActive:       false,
	})

	claims := &models.AdminClaims{
		AdminID:  uuid.New().String(),
		FullName: "Test Admin",
		Role:     "super_admin",
	}

	// 1. Request changes with review notes -> emits 1 vendor notification
	if err := svc.UpdateListingApprovalWithNotes(ctx, listingID, "changes_requested", "Please add MOQ and clear photos", claims, "127.0.0.1"); err != nil {
		t.Fatalf("UpdateListingApprovalWithNotes failed: %v", err)
	}
	notifs, _ := store.Vendor().ListVendorNotifications(ctx, vendorID)
	if len(notifs) != 1 {
		t.Fatalf("expected 1 notification, got %d", len(notifs))
	}
	if notifs[0].NotificationType != "listing_changes_requested" {
		t.Fatalf("expected listing_changes_requested, got %s", notifs[0].NotificationType)
	}
	if notifs[0].UserID != vendorID {
		t.Fatalf("expected notification for vendor %s, got %s", vendorID, notifs[0].UserID)
	}

	// 2. Repeated identical moderation call -> must NOT emit duplicate notification
	if err := svc.UpdateListingApprovalWithNotes(ctx, listingID, "changes_requested", "Please add MOQ and clear photos", claims, "127.0.0.1"); err != nil {
		t.Fatalf("repeated UpdateListingApprovalWithNotes failed: %v", err)
	}
	notifs, _ = store.Vendor().ListVendorNotifications(ctx, vendorID)
	if len(notifs) != 1 {
		t.Fatalf("expected still 1 notification (no duplicate), got %d", len(notifs))
	}

	// 3. Approve -> emits 2nd notification; other vendor receives 0
	if err := svc.UpdateListingApprovalWithNotes(ctx, listingID, "approved", "", claims, "127.0.0.1"); err != nil {
		t.Fatalf("approve failed: %v", err)
	}
	notifs, _ = store.Vendor().ListVendorNotifications(ctx, vendorID)
	if len(notifs) != 2 {
		t.Fatalf("expected 2 notifications after approval, got %d", len(notifs))
	}
	otherNotifs, _ := store.Vendor().ListVendorNotifications(ctx, otherVendorID)
	if len(otherNotifs) != 0 {
		t.Fatalf("expected 0 notifications for unrelated vendor, got %d", len(otherNotifs))
	}
}

func TestMainServiceArchiveRestoreAndPermanentDelete(t *testing.T) {
	store := database.NewMemoryStore()
	svc := NewService(store, "test-secret", 60, 7)
	ctx := context.Background()
	claims := &models.AdminClaims{
		AdminID:  uuid.New().String(),
		FullName: "Test Admin",
		Role:     "super_admin",
	}

	// 1. Create Main Service -> Subcategory -> Predefined Service
	mainID := uuid.New()
	subID := uuid.New()
	leafActiveID := uuid.New()
	leafInactiveID := uuid.New()

	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{
		ID:           mainID,
		Name:         "Construction",
		Slug:         "construction-arch-" + mainID.String()[:8],
		IsActive:     true,
		CategoryType: "container",
	}, claims, "127.0.0.1")
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{
		ID:           subID,
		ParentID:     &mainID,
		Name:         "Bricks",
		Slug:         "bricks-arch-" + subID.String()[:8],
		IsActive:     true,
		CategoryType: "container",
	}, claims, "127.0.0.1")
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{
		ID:            leafActiveID,
		ParentID:      &subID,
		Name:          "Red Clay Bricks",
		Slug:          "red-clay-" + leafActiveID.String()[:8],
		IsActive:      true,
		CategoryType:  "product_category",
		AllowListings: true,
	}, claims, "127.0.0.1")
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{
		ID:            leafInactiveID,
		ParentID:      &subID,
		Name:          "Old Bricks",
		Slug:          "old-bricks-" + leafInactiveID.String()[:8],
		IsActive:      false,
		CategoryType:  "product_category",
		AllowListings: true,
	}, claims, "127.0.0.1")

	// 2. Archive Main Service -> entire chain unavailable, child is_active preserved
	if err := svc.ArchiveMainService(ctx, mainID, claims, "127.0.0.1"); err != nil {
		t.Fatalf("ArchiveMainService failed: %v", err)
	}
	active, err := store.Vendor().IsCategoryChainActive(ctx, leafActiveID)
	if err != nil || active {
		t.Fatalf("expected archived Main Service descendant chain to be inactive, got active=%v err=%v", active, err)
	}

	// 3. Restore Main Service -> active leaf is available again, inactive leaf remains inactive
	if err := svc.RestoreMainService(ctx, mainID, claims, "127.0.0.1"); err != nil {
		t.Fatalf("RestoreMainService failed: %v", err)
	}
	active, _ = store.Vendor().IsCategoryChainActive(ctx, leafActiveID)
	if !active {
		t.Fatalf("expected restored active leaf chain to be active")
	}
	inactiveStill, _ := store.Vendor().IsCategoryChainActive(ctx, leafInactiveID)
	if inactiveStill {
		t.Fatalf("expected previously inactive leaf to remain inactive after restore")
	}

	// 4. Permanent Delete validation (requires reason and exact confirm_name)
	if _, err := svc.PermanentDeleteMainService(ctx, mainID, &models.PermanentDeleteCategoryRequest{
		Reason:      "",
		ConfirmName: "Construction",
	}, claims, "127.0.0.1"); err == nil {
		t.Fatalf("expected error when deletion reason is empty")
	}
	if _, err := svc.PermanentDeleteMainService(ctx, mainID, &models.PermanentDeleteCategoryRequest{
		Reason:      "Duplicate test category",
		ConfirmName: "Wrong Name",
	}, claims, "127.0.0.1"); err == nil {
		t.Fatalf("expected error when confirm_name does not match")
	}

	// 5. Unused Main Service -> physical deletion + audit log preserved
	res, err := svc.PermanentDeleteMainService(ctx, mainID, &models.PermanentDeleteCategoryRequest{
		Reason:      "Created by mistake",
		ConfirmName: "Construction",
	}, claims, "127.0.0.1")
	if err != nil {
		t.Fatalf("PermanentDeleteMainService (physical) failed: %v", err)
	}
	if res.Mode != "physical" {
		t.Fatalf("expected physical deletion mode, got %s", res.Mode)
	}
	logs, _, _ := store.Admin().ListAuditLogs(ctx, "", "", 20, 0)
	foundAudit := false
	for _, l := range logs {
		if l.Action == "permanent_delete_main_service" && l.EntityID == mainID.String() {
			foundAudit = true
			break
		}
	}
	if !foundAudit {
		t.Fatalf("expected permanent_delete_main_service audit log to survive physical deletion")
	}

	// 6. Main Service with Vendor Listing -> irreversible soft_delete preserving listing & order safety
	usedMainID := uuid.New()
	usedLeafID := uuid.New()
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{
		ID:           usedMainID,
		Name:         "Transport",
		Slug:         "transport-del-" + usedMainID.String()[:8],
		IsActive:     true,
		CategoryType: "container",
	}, claims, "127.0.0.1")
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{
		ID:            usedLeafID,
		ParentID:      &usedMainID,
		Name:          "Truck Delivery",
		Slug:          "truck-del-" + usedLeafID.String()[:8],
		IsActive:      true,
		CategoryType:  "product_category",
		AllowListings: true,
	}, claims, "127.0.0.1")
	listingID := uuid.New()
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID:             listingID,
		VendorID:       uuid.New(),
		CategoryID:     usedLeafID,
		Title:          "10-Ton Truck",
		ListingType:    "direct_order",
		UnitPrice:      2500,
		PricingUnit:    "trip",
		ApprovalStatus: "approved",
		IsActive:       true,
	})

	softRes, err := svc.PermanentDeleteMainService(ctx, usedMainID, &models.PermanentDeleteCategoryRequest{
		Reason:      "Discontinued line",
		ConfirmName: "Transport",
	}, claims, "127.0.0.1")
	if err != nil {
		t.Fatalf("PermanentDeleteMainService (soft_delete) failed: %v", err)
	}
	if softRes.Mode != "soft_delete" {
		t.Fatalf("expected soft_delete when listing exists, got %s", softRes.Mode)
	}
	if activeAfter, _ := store.Vendor().IsCategoryChainActive(ctx, usedLeafID); activeAfter {
		t.Fatalf("expected soft-deleted Main Service chain to be inactive")
	}
	catsAfter, _ := store.Admin().ListCategories(ctx)
	for _, c := range catsAfter {
		if c.ID == usedMainID || c.ID == usedLeafID {
			t.Fatalf("expected soft-deleted categories to be hidden from ListCategories")
		}
	}
}

func TestSubcategoryDeleteImpactPreviewAndRootOnlyPermanentDelete(t *testing.T) {
	store := database.NewMemoryStore()
	svc := NewService(store, "test-secret", 60, 7)
	ctx := context.Background()
	claims := &models.AdminClaims{AdminID: uuid.New().String(), FullName: "Test Admin", Role: "super_admin"}

	mainID, subID, leafID := uuid.New(), uuid.New(), uuid.New()
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{ID: mainID, Name: "Agriculture", Slug: "agri-" + mainID.String()[:8], IsActive: true, CategoryType: "container"}, claims, "127.0.0.1")
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{ID: subID, ParentID: &mainID, Name: "Seeds", Slug: "seeds-" + subID.String()[:8], IsActive: true, CategoryType: "container"}, claims, "127.0.0.1")
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{ID: leafID, ParentID: &subID, Name: "Vegetable Seeds", Slug: "veg-" + leafID.String()[:8], IsActive: true, CategoryType: "product_category", AllowListings: true}, claims, "127.0.0.1")
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID: uuid.New(), VendorID: uuid.New(), CategoryID: leafID, Title: "Tomato Seeds",
		ListingType: "direct_order", UnitPrice: 40, PricingUnit: "packet", ApprovalStatus: "approved", IsActive: true,
	})

	// Impact preview now works on a non-root Subcategory
	impact, err := svc.GetCategoryDeleteImpact(ctx, subID)
	if err != nil {
		t.Fatalf("expected impact preview on subcategory, got error: %v", err)
	}
	if impact.PredefinedCount != 1 {
		t.Fatalf("expected 1 predefined service under subcategory, got %d", impact.PredefinedCount)
	}
	if impact.VendorListingsCount != 1 || !impact.HasBusinessRecords || impact.DeletionMode != "soft_delete" {
		t.Fatalf("expected listing to force soft_delete mode, got listings=%d mode=%s", impact.VendorListingsCount, impact.DeletionMode)
	}

	// Main Service permanent delete must still reject non-root nodes
	if _, err := svc.PermanentDeleteMainService(ctx, subID, &models.PermanentDeleteCategoryRequest{
		Reason: "test", ConfirmName: "Seeds",
	}, claims, "127.0.0.1"); err == nil {
		t.Fatalf("expected permanent Main Service delete to reject a non-root subcategory")
	}
}

func TestMainServiceDeleteImpactAndOrderPreservation(t *testing.T) {
	store := database.NewMemoryStore()
	svc := NewService(store, "test-secret", 60, 7)
	ctx := context.Background()
	claims := &models.AdminClaims{AdminID: uuid.New().String(), FullName: "Test Admin", Role: "super_admin"}

	// 1. Main Service with ZERO dependencies
	emptyMainID := uuid.New()
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{
		ID: emptyMainID, Name: "test", Slug: "test-" + emptyMainID.String()[:8],
		IsActive: true, CategoryType: "container",
	}, claims, "127.0.0.1")

	emptyImpact, err := svc.GetCategoryDeleteImpact(ctx, emptyMainID)
	if err != nil {
		t.Fatalf("GetCategoryDeleteImpact (empty) failed: %v", err)
	}
	if emptyImpact.HasBusinessRecords || emptyImpact.DeletionMode != "physical" || emptyImpact.SubcategoriesCount != 0 || emptyImpact.PredefinedCount != 0 {
		t.Fatalf("expected clean physical impact on empty Main Service, got %+v", emptyImpact)
	}

	// 2. Main Service with categories + nested categories + predefined services, zero business refs
	hierMainID, catID, nestedID, leafID := uuid.New(), uuid.New(), uuid.New(), uuid.New()
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{ID: hierMainID, Name: "Home Services", Slug: "hs-" + hierMainID.String()[:8], IsActive: true, CategoryType: "container"}, claims, "127.0.0.1")
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{ID: catID, ParentID: &hierMainID, Name: "Plumbing", Slug: "plumb-" + catID.String()[:8], IsActive: true, CategoryType: "container"}, claims, "127.0.0.1")
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{ID: nestedID, ParentID: &catID, Name: "Repairs", Slug: "repairs-" + nestedID.String()[:8], IsActive: true, CategoryType: "container"}, claims, "127.0.0.1")
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{ID: leafID, ParentID: &nestedID, Name: "Tap Fix", Slug: "tap-" + leafID.String()[:8], IsActive: true, CategoryType: "bookable_service", AllowListings: true}, claims, "127.0.0.1")

	hierImpact, err := svc.GetCategoryDeleteImpact(ctx, hierMainID)
	if err != nil {
		t.Fatalf("GetCategoryDeleteImpact (hierarchy) failed: %v", err)
	}
	if hierImpact.SubcategoriesCount != 2 || hierImpact.PredefinedCount != 1 || hierImpact.DeletionMode != "physical" {
		t.Fatalf("unexpected hierarchy impact: %+v", hierImpact)
	}

	// 3. Main Service with Vendor listing + Historical Product Order + Service Booking
	custID := uuid.New()
	vendID := uuid.New()
	bizMainID, bizLeafID := uuid.New(), uuid.New()
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{ID: bizMainID, Name: "Construction", Slug: "con-" + bizMainID.String()[:8], IsActive: true, CategoryType: "container"}, claims, "127.0.0.1")
	_, _ = svc.CreateCategory(ctx, &models.ServiceCategory{ID: bizLeafID, ParentID: &bizMainID, Name: "Bricks", Slug: "brk-" + bizLeafID.String()[:8], IsActive: true, CategoryType: "product_category", AllowListings: true}, claims, "127.0.0.1")

	listingID := uuid.New()
	_ = store.Admin().CreateListing(ctx, &models.ProductListing{
		ID: listingID, VendorID: vendID, CategoryID: bizLeafID, Title: "Red Clay Bricks",
		ListingType: "direct_order", UnitPrice: 12, PricingUnit: "piece", ApprovalStatus: "approved", IsActive: true,
	})
	prodOrderID, bookOrderID := uuid.New(), uuid.New()
	_ = store.Orders().CreateProductOrder(ctx, &models.AdminOrder{
		ID: prodOrderID, OrderType: "product_order", CustomerID: custID, VendorID: vendID,
		ListingID: &listingID, ListingTitle: "Red Clay Bricks", Status: "completed", TotalAmount: 1200,
	})
	_ = store.Orders().CreateProductOrder(ctx, &models.AdminOrder{
		ID: bookOrderID, OrderType: "service_booking", CustomerID: custID, VendorID: vendID,
		ListingID: &listingID, ListingTitle: "Red Clay Bricks Inspection", Status: "confirmed", TotalAmount: 500,
	})

	bizImpact, err := svc.GetCategoryDeleteImpact(ctx, bizMainID)
	if err != nil {
		t.Fatalf("GetCategoryDeleteImpact (business refs) failed: %v", err)
	}
	if bizImpact.VendorListingsCount != 1 || bizImpact.OrdersCount != 2 || bizImpact.BookingsCount != 1 || !bizImpact.HasBusinessRecords || bizImpact.DeletionMode != "soft_delete" {
		t.Fatalf("expected listing + 2 orders + 1 booking in impact, got %+v", bizImpact)
	}

	delRes, err := svc.PermanentDeleteMainService(ctx, bizMainID, &models.PermanentDeleteCategoryRequest{
		Reason: "Service retired", ConfirmName: "Construction",
	}, claims, "127.0.0.1")
	if err != nil || delRes.Mode != "soft_delete" {
		t.Fatalf("expected soft_delete, got res=%+v err=%v", delRes, err)
	}

	// Verify historical orders & bookings remain completely preserved
	preservedProd, _, err := store.Orders().GetOrder(ctx, prodOrderID)
	if err != nil || preservedProd == nil || preservedProd.TotalAmount != 1200 {
		t.Fatalf("expected historical product order preserved, got order=%+v err=%v", preservedProd, err)
	}
	preservedBook, _, err := store.Orders().GetOrder(ctx, bookOrderID)
	if err != nil || preservedBook == nil || preservedBook.TotalAmount != 500 {
		t.Fatalf("expected historical booking order preserved, got order=%+v err=%v", preservedBook, err)
	}
}

func TestAdmin_DashboardMetrics_UnreadNotificationsCount(t *testing.T) {
	svc, store := setupTestService(t)
	ctx := context.Background()

	before, err := svc.GetMetrics(ctx)
	if err != nil {
		t.Fatalf("GetMetrics failed: %v", err)
	}
	baseline := before.UnreadNotifications

	n1 := &models.AdminNotification{
		ID:            uuid.New(),
		Title:         "New Vendor Application",
		Message:       "Yamini Traders submitted Stage 1.",
		ReferenceType: "vendor_application",
		IsRead:        false,
	}
	n2 := &models.AdminNotification{
		ID:            uuid.New(),
		Title:         "New Order Alert",
		Message:       "Order placed for Red Bricks.",
		ReferenceType: "order",
		IsRead:        false,
	}
	if err := store.Admin().CreateNotification(ctx, n1); err != nil {
		t.Fatalf("CreateNotification n1 failed: %v", err)
	}
	if err := store.Admin().CreateNotification(ctx, n2); err != nil {
		t.Fatalf("CreateNotification n2 failed: %v", err)
	}

	afterCreate, err := svc.GetMetrics(ctx)
	if err != nil {
		t.Fatalf("GetMetrics after create failed: %v", err)
	}
	if afterCreate.UnreadNotifications != baseline+2 {
		t.Fatalf("expected UnreadNotifications=%d, got %d", baseline+2, afterCreate.UnreadNotifications)
	}

	if err := store.Admin().MarkNotificationRead(ctx, n1.ID); err != nil {
		t.Fatalf("MarkNotificationRead failed: %v", err)
	}

	afterRead, err := svc.GetMetrics(ctx)
	if err != nil {
		t.Fatalf("GetMetrics after read failed: %v", err)
	}
	if afterRead.UnreadNotifications != baseline+1 {
		t.Fatalf("expected UnreadNotifications=%d after marking one read, got %d", baseline+1, afterRead.UnreadNotifications)
	}
}

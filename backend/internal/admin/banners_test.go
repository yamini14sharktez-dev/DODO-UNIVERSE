package admin

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/storage"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
)

func setupBannerTestEnv(t *testing.T) (Service, database.Store, *storage.MemoryImageStorage, *models.AdminClaims) {
	t.Helper()
	store := database.NewMemoryStore()
	docStore := storage.NewMemoryDocumentStorage()
	imgStore := storage.NewMemoryImageStorage()
	svc := NewServiceWithStorages(store, docStore, imgStore, "test-jwt-secret-key-32-chars-long!", 60, 30)

	claims := &models.AdminClaims{
		AdminID:  uuid.NewString(),
		FullName: "Banner Admin",
		Role:     models.AdminRoleSuper,
	}
	return svc, store, imgStore, claims
}

func seedBannerCatalogue(t *testing.T, svc Service, claims *models.AdminClaims) (rootID, subID, catOnlySubID, predefBookableID, predefNoAllowID, archivedRootID, archivedChildID uuid.UUID) {
	t.Helper()
	ctx := context.Background()
	sfx := uuid.NewString()[:8]

	rootID = uuid.New()
	subID = uuid.New()
	catOnlySubID = uuid.New()
	predefBookableID = uuid.New()
	predefNoAllowID = uuid.New()
	archivedRootID = uuid.New()
	archivedChildID = uuid.New()

	cats := []*models.ServiceCategory{
		{ID: rootID, Name: "Home Services " + sfx, Slug: "home-services-" + sfx, IsActive: true, CategoryType: "container", AllowListings: false},
		{ID: subID, ParentID: &rootID, Name: "Plumbing " + sfx, Slug: "plumbing-" + sfx, IsActive: true, CategoryType: "container", AllowListings: false},
		{ID: catOnlySubID, ParentID: &rootID, Name: "Electrical " + sfx, Slug: "electrical-" + sfx, IsActive: true, CategoryType: "category_only", AllowListings: true},
		{ID: predefBookableID, ParentID: &subID, Name: "Tap Repair " + sfx, Slug: "tap-repair-" + sfx, IsActive: true, CategoryType: "bookable_service", AllowListings: true},
		{ID: predefNoAllowID, ParentID: &subID, Name: "Pipe Survey " + sfx, Slug: "pipe-survey-" + sfx, IsActive: true, CategoryType: "product_category", AllowListings: false},
		{ID: archivedRootID, Name: "Old Vertical " + sfx, Slug: "old-vertical-" + sfx, IsActive: true, CategoryType: "container", AllowListings: false},
		{ID: archivedChildID, ParentID: &archivedRootID, Name: "Archived Service " + sfx, Slug: "arch-svc-" + sfx, IsActive: true, CategoryType: "bookable_service", AllowListings: true},
	}
	for _, c := range cats {
		if _, err := svc.CreateCategory(ctx, c, claims, "127.0.0.1"); err != nil {
			t.Fatalf("seed CreateCategory %s failed: %v", c.Name, err)
		}
	}
	if err := svc.ArchiveMainService(ctx, archivedRootID, claims, "127.0.0.1"); err != nil {
		t.Fatalf("seed ArchiveMainService failed: %v", err)
	}
	return
}

func TestPromotionalBanners_DestinationValidationAndSchedule(t *testing.T) {
	svc, store, _, claims := setupBannerTestEnv(t)
	ctx := context.Background()
	rootID, subID, catOnlySubID, predefID, predefNoAllowID, archivedRootID, archivedChildID := seedBannerCatalogue(t, svc, claims)

	validImg := "https://example.com/static/banner-ok.png"

	// 1. "none" with non-nil destination_category_id must fail
	if _, err := svc.CreatePromotionalBanner(ctx, &models.PromotionalBanner{
		Name:                  "Invalid None",
		ImageURL:              validImg,
		DestinationType:       models.BannerDestinationNone,
		DestinationCategoryID: &rootID,
	}, claims, "127.0.0.1"); !errors.Is(err, ErrBannerValidation) {
		t.Fatalf("expected ErrBannerValidation for none with destination_category_id, got %v", err)
	}

	// 2. "main_service" rejects subcategory or archived root
	if _, err := svc.CreatePromotionalBanner(ctx, &models.PromotionalBanner{
		Name:                  "SubAsMain",
		ImageURL:              validImg,
		DestinationType:       models.BannerDestinationMainService,
		DestinationCategoryID: &subID,
	}, claims, "127.0.0.1"); !errors.Is(err, ErrBannerValidation) {
		t.Fatalf("expected ErrBannerValidation when passing subcategory as main_service, got %v", err)
	}
	if _, err := svc.CreatePromotionalBanner(ctx, &models.PromotionalBanner{
		Name:                  "ArchivedMain",
		ImageURL:              validImg,
		DestinationType:       models.BannerDestinationMainService,
		DestinationCategoryID: &archivedRootID,
	}, claims, "127.0.0.1"); !errors.Is(err, ErrBannerValidation) {
		t.Fatalf("expected ErrBannerValidation for archived main_service, got %v", err)
	}

	// 3. "category" rejects root and predefined_service; accepts container and category_only even if allow_listings differs
	if _, err := svc.CreatePromotionalBanner(ctx, &models.PromotionalBanner{
		Name:                  "MainAsCategory",
		ImageURL:              validImg,
		DestinationType:       models.BannerDestinationCategory,
		DestinationCategoryID: &rootID,
	}, claims, "127.0.0.1"); !errors.Is(err, ErrBannerValidation) {
		t.Fatalf("expected ErrBannerValidation when passing root Main Service as category, got %v", err)
	}
	if _, err := svc.CreatePromotionalBanner(ctx, &models.PromotionalBanner{
		Name:                  "PredefAsCategory",
		ImageURL:              validImg,
		DestinationType:       models.BannerDestinationCategory,
		DestinationCategoryID: &predefID,
	}, claims, "127.0.0.1"); !errors.Is(err, ErrBannerValidation) {
		t.Fatalf("expected ErrBannerValidation when passing predefined service as category, got %v", err)
	}
	catOnlyBanner, err := svc.CreatePromotionalBanner(ctx, &models.PromotionalBanner{
		Name:                  "CatOnly Banner",
		ImageURL:              validImg,
		DestinationType:       models.BannerDestinationCategory,
		DestinationCategoryID: &catOnlySubID,
		IsActive:              true,
		IsPublished:           true,
	}, claims, "127.0.0.1")
	if err != nil || !catOnlyBanner.DestinationAvailable {
		t.Fatalf("expected category_only subcategory to succeed as category destination, got err=%v banner=%+v", err, catOnlyBanner)
	}

	// 4. "predefined_service" must work based on Admin catalogue rules (not allow_listings alone)
	// and must reject archived parent chains.
	if _, err := svc.CreatePromotionalBanner(ctx, &models.PromotionalBanner{
		Name:                  "ArchivedChainPredef",
		ImageURL:              validImg,
		DestinationType:       models.BannerDestinationPredefinedService,
		DestinationCategoryID: &archivedChildID,
	}, claims, "127.0.0.1"); !errors.Is(err, ErrBannerValidation) {
		t.Fatalf("expected ErrBannerValidation for predefined service under archived Main Service, got %v", err)
	}
	predefBanner, err := svc.CreatePromotionalBanner(ctx, &models.PromotionalBanner{
		Name:                  "Predefined NoAllow Banner",
		ImageURL:              validImg,
		DestinationType:       models.BannerDestinationPredefinedService,
		DestinationCategoryID: &predefNoAllowID,
		IsActive:              true,
		IsPublished:           false,
	}, claims, "127.0.0.1")
	if err != nil {
		t.Fatalf("expected predefined service with product_category type (allow_listings=false) to pass validation, got: %v", err)
	}

	// 5. ends_at <= starts_at rejected
	now := time.Now().UTC()
	earlier := now.Add(-1 * time.Hour)
	if _, err := svc.CreatePromotionalBanner(ctx, &models.PromotionalBanner{
		Name:            "Bad Schedule",
		ImageURL:        validImg,
		DestinationType: models.BannerDestinationNone,
		StartsAt:        &now,
		EndsAt:          &earlier,
	}, claims, "127.0.0.1"); !errors.Is(err, ErrBannerValidation) {
		t.Fatalf("expected ErrBannerValidation for ends_at <= starts_at, got %v", err)
	}

	// 6. Verify Update & Status update UpdatedAt and emit CREATE, UPDATE, PUBLISH, UNPUBLISH, ACTIVATE/DEACTIVATE, DELETE audit logs
	firstUpdatedAt := predefBanner.UpdatedAt
	time.Sleep(2 * time.Millisecond)
	updatedBanner, err := svc.UpdatePromotionalBanner(ctx, predefBanner.ID, &models.PromotionalBanner{
		Name:                  "Predefined Banner Renamed",
		ImageURL:              validImg,
		Title:                 "Quick Pipe Check",
		DestinationType:       models.BannerDestinationMainService,
		DestinationCategoryID: &rootID,
		IsActive:              true,
		IsPublished:           true,
	}, claims, "127.0.0.1")
	if err != nil {
		t.Fatalf("UpdatePromotionalBanner failed: %v", err)
	}
	if !updatedBanner.UpdatedAt.After(firstUpdatedAt) {
		t.Fatalf("expected UpdatedAt to advance on update (%v -> %v)", firstUpdatedAt, updatedBanner.UpdatedAt)
	}

	f := false
	statusUpdated, err := svc.UpdatePromotionalBannerStatus(ctx, updatedBanner.ID, nil, &f, claims, "127.0.0.1")
	if err != nil || statusUpdated.IsPublished {
		t.Fatalf("expected unpublish via status update, got err=%v published=%v", err, statusUpdated.IsPublished)
	}

	if err := svc.DeletePromotionalBanner(ctx, catOnlyBanner.ID, claims, "127.0.0.1"); err != nil {
		t.Fatalf("DeletePromotionalBanner failed: %v", err)
	}

	logs, _, err := store.Admin().ListAuditLogs(ctx, "promotional_banner", "", 100, 0)
	if err != nil {
		t.Fatalf("ListAuditLogs failed: %v", err)
	}
	actions := map[string]bool{}
	for _, l := range logs {
		actions[l.Action] = true
	}
	for _, want := range []string{"CREATE", "UPDATE", "PUBLISH", "UNPUBLISH", "DELETE"} {
		if !actions[want] {
			t.Fatalf("expected audit log action %q for promotional_banner, found actions: %+v", want, actions)
		}
	}
}

func TestPromotionalBanners_SafeExclusiveImageCleanup(t *testing.T) {
	svc, _, imgStore, claims := setupBannerTestEnv(t)
	ctx := context.Background()

	pngBytes := []byte{0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02}
	img1URL, err := svc.UploadAdminImage(ctx, "banners", "hero1.png", bytes.NewReader(pngBytes), claims, "127.0.0.1")
	if err != nil {
		t.Fatalf("UploadAdminImage 1 failed: %v", err)
	}
	img2URL, err := svc.UploadAdminImage(ctx, "banners", "hero2.png", bytes.NewReader(pngBytes), claims, "127.0.0.1")
	if err != nil {
		t.Fatalf("UploadAdminImage 2 failed: %v", err)
	}

	obj1, ok1 := imgStore.ExtractObjectPath(img1URL)
	obj2, ok2 := imgStore.ExtractObjectPath(img2URL)
	if !ok1 || !ok2 || !strings.HasPrefix(obj1, "admin/banners/") {
		t.Fatalf("expected admin/banners/ paths, got %q %q", obj1, obj2)
	}

	b1, err := svc.CreatePromotionalBanner(ctx, &models.PromotionalBanner{
		Name:            "Shared A",
		ImageURL:        img1URL,
		DestinationType: models.BannerDestinationNone,
	}, claims, "127.0.0.1")
	if err != nil {
		t.Fatalf("Create b1 failed: %v", err)
	}
	b2, err := svc.CreatePromotionalBanner(ctx, &models.PromotionalBanner{
		Name:            "Shared B",
		ImageURL:        img1URL,
		DestinationType: models.BannerDestinationNone,
	}, claims, "127.0.0.1")
	if err != nil {
		t.Fatalf("Create b2 failed: %v", err)
	}

	// Replace b1 image from img1 -> img2: img1 MUST stay because b2 still uses it!
	if _, err := svc.UpdatePromotionalBanner(ctx, b1.ID, &models.PromotionalBanner{
		Name:            "Shared A Replaced",
		ImageURL:        img2URL,
		DestinationType: models.BannerDestinationNone,
	}, claims, "127.0.0.1"); err != nil {
		t.Fatalf("Update b1 failed: %v", err)
	}
	if !imgStore.HasObject(obj1) {
		t.Fatalf("img1 must NOT be deleted while b2 still references it")
	}
	if !imgStore.HasObject(obj2) {
		t.Fatalf("img2 must exist in storage")
	}

	// Delete b2: now img1 has zero references -> MUST be deleted from storage!
	if err := svc.DeletePromotionalBanner(ctx, b2.ID, claims, "127.0.0.1"); err != nil {
		t.Fatalf("Delete b2 failed: %v", err)
	}
	if imgStore.HasObject(obj1) {
		t.Fatalf("img1 should have been deleted once no active banner references it")
	}
	if !imgStore.HasObject(obj2) {
		t.Fatalf("img2 should remain while b1 references it")
	}

	// Delete b1: img2 MUST now be deleted from storage!
	if err := svc.DeletePromotionalBanner(ctx, b1.ID, claims, "127.0.0.1"); err != nil {
		t.Fatalf("Delete b1 failed: %v", err)
	}
	if imgStore.HasObject(obj2) {
		t.Fatalf("img2 should have been deleted when exclusive owner b1 was deleted")
	}
}

func TestPromotionalBanners_HandlerAuthAndCarouselConfigBounds(t *testing.T) {
	svc, store, _, _ := setupBannerTestEnv(t)
	ctx := context.Background()

	hash, _ := bcrypt.GenerateFromPassword([]byte("BannerSecret123!"), bcrypt.DefaultCost)
	adm := &models.AdminUser{
		ID:           uuid.New(),
		Email:        "banner-ops-" + uuid.NewString()[:6] + "@dodouniverse.com",
		Phone:        "+919988" + uuid.NewString()[:6],
		FullName:     "Banner Operations Admin",
		Role:         models.AdminRoleOperations,
		PasswordHash: string(hash),
		IsActive:     true,
	}
	if err := store.Admin().CreateAdmin(ctx, adm); err != nil {
		t.Fatalf("CreateAdmin failed: %v", err)
	}
	authResp, err := svc.Login(ctx, adm.Email, "BannerSecret123!", "127.0.0.1")
	if err != nil {
		t.Fatalf("Admin Login failed: %v", err)
	}
	token := authResp.Tokens.AccessToken

	mux := http.NewServeMux()
	NewHandler(svc).RegisterRoutes(mux, Authenticate("test-jwt-secret-key-32-chars-long!"))

	// 1. Unauthenticated requests MUST return 401
	unauthReq := httptest.NewRequest(http.MethodGet, "/api/v1/admin/banners", nil)
	unauthRec := httptest.NewRecorder()
	mux.ServeHTTP(unauthRec, unauthReq)
	if unauthRec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 Unauthorized without admin token, got %d", unauthRec.Code)
	}

	// 2. Reject out-of-bounds carousel intervals via PUT /banners/carousel-config and PUT /settings
	for _, badBody := range []string{
		`{"auto_rotate_enabled":true,"rotation_interval_seconds":1,"manual_navigation_enabled":true}`,
		`{"auto_rotate_enabled":true,"rotation_interval_seconds":61,"manual_navigation_enabled":true}`,
		`{"auto_rotate_enabled":true,"rotation_interval_seconds":4.5,"manual_navigation_enabled":true}`,
	} {
		req := httptest.NewRequest(http.MethodPut, "/api/v1/admin/banners/carousel-config", strings.NewReader(badBody))
		req.Header.Set("Authorization", "Bearer "+token)
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, req)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("expected 400 BadRequest for %s, got %d (%s)", badBody, rec.Code, rec.Body.String())
		}
	}

	settingsBad := `{"key":"banner_carousel_config","value":{"auto_rotate_enabled":true,"rotation_interval_seconds":90,"manual_navigation_enabled":true}}`
	reqSetBad := httptest.NewRequest(http.MethodPut, "/api/v1/admin/settings", strings.NewReader(settingsBad))
	reqSetBad.Header.Set("Authorization", "Bearer "+token)
	recSetBad := httptest.NewRecorder()
	mux.ServeHTTP(recSetBad, reqSetBad)
	if recSetBad.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 BadRequest on /settings for invalid banner_carousel_config, got %d", recSetBad.Code)
	}

	// 3. Valid update succeeds
	goodBody := `{"auto_rotate_enabled":false,"rotation_interval_seconds":12,"manual_navigation_enabled":true}`
	reqGood := httptest.NewRequest(http.MethodPut, "/api/v1/admin/banners/carousel-config", strings.NewReader(goodBody))
	reqGood.Header.Set("Authorization", "Bearer "+token)
	recGood := httptest.NewRecorder()
	mux.ServeHTTP(recGood, reqGood)
	if recGood.Code != http.StatusOK {
		t.Fatalf("expected 200 OK for valid carousel config, got %d (%s)", recGood.Code, recGood.Body.String())
	}
	var parsed struct {
		Data models.BannerCarouselConfig `json:"data"`
	}
	if err := json.Unmarshal(recGood.Body.Bytes(), &parsed); err != nil {
		t.Fatalf("decode carousel config failed: %v", err)
	}
	if parsed.Data.AutoRotateEnabled || parsed.Data.RotationIntervalSeconds != 12 || !parsed.Data.ManualNavigationEnabled {
		t.Fatalf("unexpected saved carousel config: %+v", parsed.Data)
	}
}

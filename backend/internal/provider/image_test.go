package provider_test

import (
	"bytes"
	"context"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/provider"
	"dodo-universe-backend/internal/storage"

	"github.com/google/uuid"
)

func setupImageTest(t *testing.T) (*http.ServeMux, database.Store, *storage.MemoryImageStorage, uuid.UUID, uuid.UUID) {
	t.Helper()
	store := database.NewMemoryStore()
	docStorage := storage.NewMemoryDocumentStorage()
	imgStorage := storage.NewMemoryImageStorage()
	svc := provider.NewServiceWithStorages(store, docStorage, imgStorage)
	h := provider.NewHandler(svc, store)

	vendorID := uuid.New()
	otherVendorID := uuid.New()
	for idx, id := range []uuid.UUID{vendorID, otherVendorID} {
		_ = store.Users().Create(context.Background(), &models.User{
			ID:                     id,
			Phone:                  "+91987654321" + string(rune('0'+idx)),
			FullName:               "Vendor",
			Role:                   models.RoleProvider,
			IsRegistrationComplete: true,
		})
		_ = store.Vendor().SaveGlobalVendorDraft(context.Background(), &models.GlobalVendorRegistration{
			UserID:       id,
			Status:       "approved",
			LegalName:    "Vendor Biz",
			BusinessName: "Vendor Biz",
		})
	}

	mux := http.NewServeMux()
	h.RegisterRoutes(mux, authMiddleware(vendorID, models.RoleProvider))
	return mux, store, imgStorage, vendorID, otherVendorID
}

func makeMultipartImageRequest(t *testing.T, targetURL, fieldName, filename string, content []byte) *http.Request {
	t.Helper()
	var buf bytes.Buffer
	mw := multipart.NewWriter(&buf)
	if err := mw.WriteField("folder", "listings"); err != nil {
		t.Fatalf("WriteField failed: %v", err)
	}
	fw, err := mw.CreateFormFile(fieldName, filename)
	if err != nil {
		t.Fatalf("CreateFormFile failed: %v", err)
	}
	if _, err := fw.Write(content); err != nil {
		t.Fatalf("Write failed: %v", err)
	}
	if err := mw.Close(); err != nil {
		t.Fatalf("Close failed: %v", err)
	}
	req := httptest.NewRequest(http.MethodPost, targetURL, &buf)
	req.Header.Set("Content-Type", mw.FormDataContentType())
	return req
}

func TestProviderImageUploadReorderDeleteAndOwnership(t *testing.T) {
	mux, store, imgStorage, vendorID, otherVendorID := setupImageTest(t)

	// Minimal valid PNG header
	pngBytes := []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 13, 'I', 'H', 'D', 'R'}

	// 1. Valid upload
	req := makeMultipartImageRequest(t, "/api/v1/vendor/images/upload", "image", "photo.png", pngBytes)
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on upload, got %d: %s", rec.Code, rec.Body.String())
	}
	var upResp struct {
		Success bool `json:"success"`
		Data    struct {
			ImageURL string `json:"image_url"`
		} `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &upResp); err != nil {
		t.Fatalf("decode upload response: %v", err)
	}
	if upResp.Data.ImageURL == "" {
		t.Fatalf("expected non-empty image_url")
	}
	objPath1, ok := imgStorage.ExtractObjectPath(upResp.Data.ImageURL)
	if !ok || !imgStorage.HasObject(objPath1) {
		t.Fatalf("expected uploaded object %q in memory image storage", upResp.Data.ImageURL)
	}

	// 2. Upload second image
	req2 := makeMultipartImageRequest(t, "/api/v1/vendor/images/upload", "image", "second.png", pngBytes)
	rec2 := httptest.NewRecorder()
	mux.ServeHTTP(rec2, req2)
	if rec2.Code != http.StatusOK {
		t.Fatalf("expected 200 on second upload, got %d", rec2.Code)
	}
	var upResp2 struct {
		Data struct {
			ImageURL string `json:"image_url"`
		} `json:"data"`
	}
	_ = json.Unmarshal(rec2.Body.Bytes(), &upResp2)
	url1 := upResp.Data.ImageURL
	url2 := upResp2.Data.ImageURL

	// 3. Reject spoofed MIME content
	badReq := makeMultipartImageRequest(t, "/api/v1/vendor/images/upload", "image", "fake.png", []byte("not-a-png"))
	badRec := httptest.NewRecorder()
	mux.ServeHTTP(badRec, badReq)
	if badRec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for spoofed image content, got %d", badRec.Code)
	}

	// 4. Create listing owned by vendorID
	listingID := uuid.New()
	listing := &models.ProductListing{
		ID:             listingID,
		VendorID:       vendorID,
		CategoryID:     uuid.New(),
		Title:          "Organic Honey",
		ListingType:    "direct_order",
		UnitPrice:      299,
		ApprovalStatus: "approved",
		IsActive:       true,
	}
	if err := store.Admin().CreateListing(context.Background(), listing); err != nil {
		t.Fatalf("Admin.CreateListing failed: %v", err)
	}
	if err := store.Vendor().CreateListing(context.Background(), listing); err != nil {
		t.Fatalf("Vendor.CreateListing failed: %v", err)
	}

	// Add url1 & url2
	for _, u := range []string{url1, url2} {
		body, _ := json.Marshal(map[string]string{"image_url": u})
		r := httptest.NewRequest(http.MethodPost, "/api/v1/vendor/listings/"+listingID.String()+"/images", bytes.NewReader(body))
		w := httptest.NewRecorder()
		mux.ServeHTTP(w, r)
		if w.Code != http.StatusOK {
			t.Fatalf("add image failed (%d): %s", w.Code, w.Body.String())
		}
	}

	// 5. Reorder images: [url2, url1]
	reorderBody, _ := json.Marshal(map[string][]string{"images": {url2, url1}})
	rReorder := httptest.NewRequest(http.MethodPut, "/api/v1/vendor/listings/"+listingID.String()+"/images/reorder", bytes.NewReader(reorderBody))
	wReorder := httptest.NewRecorder()
	mux.ServeHTTP(wReorder, rReorder)
	if wReorder.Code != http.StatusOK {
		t.Fatalf("reorder failed (%d): %s", wReorder.Code, wReorder.Body.String())
	}
	var reorderResp struct {
		Data struct {
			Images []string `json:"images"`
		} `json:"data"`
	}
	_ = json.Unmarshal(wReorder.Body.Bytes(), &reorderResp)
	if len(reorderResp.Data.Images) != 2 || reorderResp.Data.Images[0] != url2 || reorderResp.Data.Images[1] != url1 {
		t.Fatalf("unexpected reordered images: %+v", reorderResp.Data.Images)
	}

	// 6. Delete url1 -> removes from listing AND deletes from storage
	rDel := httptest.NewRequest(http.MethodDelete, "/api/v1/vendor/listings/"+listingID.String()+"/images?image_url="+url.QueryEscape(url1), nil)
	wDel := httptest.NewRecorder()
	mux.ServeHTTP(wDel, rDel)
	if wDel.Code != http.StatusOK {
		t.Fatalf("delete image failed (%d): %s", wDel.Code, wDel.Body.String())
	}
	if imgStorage.HasObject(objPath1) {
		t.Fatalf("expected deleted image %q to be removed from storage", objPath1)
	}

	// 7. Ownership check: otherVendorID cannot reorder or delete vendorID's listing images
	otherMux := http.NewServeMux()
	svc := provider.NewServiceWithStorages(store, storage.NewMemoryDocumentStorage(), imgStorage)
	provider.NewHandler(svc, store).RegisterRoutes(otherMux, authMiddleware(otherVendorID, models.RoleProvider))

	rForbidden := httptest.NewRequest(http.MethodPut, "/api/v1/vendor/listings/"+listingID.String()+"/images/reorder", bytes.NewReader(reorderBody))
	wForbidden := httptest.NewRecorder()
	otherMux.ServeHTTP(wForbidden, rForbidden)
	if wForbidden.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for other vendor reorder, got %d: %s", wForbidden.Code, wForbidden.Body.String())
	}
}

package storage_test

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"dodo-universe-backend/internal/admin"
	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/provider"
	"dodo-universe-backend/internal/storage"

	"github.com/google/uuid"
)

var (
	samplePDFBytes  = []byte("%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF\n")
	sampleJPEGBytes = []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01}
	samplePNGBytes  = []byte{0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D}
)

func TestValidateAndReadDocument(t *testing.T) {
	if _, ct, ext, err := storage.ValidateAndReadDocument("kyc.pdf", bytes.NewReader(samplePDFBytes)); err != nil || ct != "application/pdf" || ext != ".pdf" {
		t.Fatalf("expected valid PDF, got ct=%q ext=%q err=%v", ct, ext, err)
	}
	if _, ct, ext, err := storage.ValidateAndReadDocument("photo.jpg", bytes.NewReader(sampleJPEGBytes)); err != nil || ct != "image/jpeg" || ext != ".jpg" {
		t.Fatalf("expected valid JPEG, got ct=%q ext=%q err=%v", ct, ext, err)
	}
	if _, ct, ext, err := storage.ValidateAndReadDocument("scan.png", bytes.NewReader(samplePNGBytes)); err != nil || ct != "image/png" || ext != ".png" {
		t.Fatalf("expected valid PNG, got ct=%q ext=%q err=%v", ct, ext, err)
	}

	// Reject unsupported extension
	if _, _, _, err := storage.ValidateAndReadDocument("malware.exe", bytes.NewReader(samplePDFBytes)); err == nil {
		t.Fatal("expected unsupported extension to be rejected")
	}

	// Reject spoofed extension (plain text named .pdf)
	if _, _, _, err := storage.ValidateAndReadDocument("spoof.pdf", strings.NewReader("not a real pdf")); err == nil {
		t.Fatal("expected spoofed PDF bytes to be rejected")
	}

	// Reject empty file
	if _, _, _, err := storage.ValidateAndReadDocument("empty.pdf", bytes.NewReader(nil)); err == nil {
		t.Fatal("expected empty file to be rejected")
	}

	// Reject oversized file (> 10MB)
	oversized := make([]byte, storage.MaxDocumentSizeBytes+1)
	copy(oversized, samplePDFBytes)
	if _, _, _, err := storage.ValidateAndReadDocument("huge.pdf", bytes.NewReader(oversized)); err == nil {
		t.Fatal("expected >10MB file to be rejected")
	}
}

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) {
	return f(r)
}

func TestSupabaseDocumentStorage_UploadDownloadAndSignedURL(t *testing.T) {
	var uploadedPath string
	var uploadedAuth string
	var uploadedBody []byte

	const fakeBaseURL = "https://mock-supabase.local"
	client := &http.Client{
		Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			switch {
			case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/storage/v1/object/sign/vendor-documents/"):
				return &http.Response{
					StatusCode: http.StatusOK,
					Header:     http.Header{"Content-Type": []string{"application/json"}},
					Body:       io.NopCloser(strings.NewReader(`{"signedURL":"/object/sign/vendor-documents/vault/u1/kyc_1234.pdf?token=abc"}`)),
				}, nil
			case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/storage/v1/object/vendor-documents/"):
				uploadedPath = r.URL.Path
				uploadedAuth = r.Header.Get("Authorization")
				uploadedBody, _ = io.ReadAll(r.Body)
				return &http.Response{
					StatusCode: http.StatusOK,
					Body:       io.NopCloser(strings.NewReader(`{"Key":"vendor-documents/vault/u1/kyc_1234.pdf"}`)),
				}, nil
			default:
				return &http.Response{
					StatusCode: http.StatusNotFound,
					Body:       io.NopCloser(strings.NewReader("")),
				}, nil
			}
		}),
	}

	st, err := storage.NewSupabaseDocumentStorage(fakeBaseURL, "test-service-role-secret", "vendor-documents", client)
	if err != nil {
		t.Fatalf("NewSupabaseDocumentStorage failed: %v", err)
	}

	if err := st.Upload(context.Background(), "vault/u1/kyc_1234.pdf", "application/pdf", samplePDFBytes); err != nil {
		t.Fatalf("Upload failed: %v", err)
	}
	if uploadedAuth != "Bearer test-service-role-secret" {
		t.Fatalf("expected service_role bearer header, got %q", uploadedAuth)
	}
	if !strings.HasSuffix(uploadedPath, "/vault/u1/kyc_1234.pdf") {
		t.Fatalf("unexpected upload path: %s", uploadedPath)
	}
	if !bytes.Equal(uploadedBody, samplePDFBytes) {
		t.Fatal("uploaded bytes did not match original PDF bytes")
	}

	signedURL, err := st.CreateSignedURL(context.Background(), "vault/u1/kyc_1234.pdf", 120)
	if err != nil {
		t.Fatalf("CreateSignedURL failed: %v", err)
	}
	if !strings.HasPrefix(signedURL, fakeBaseURL+"/storage/v1/object/sign/vendor-documents/") {
		t.Fatalf("unexpected signed URL: %s", signedURL)
	}
}

func TestDocumentUploadOwnershipAndAdminSignedURL(t *testing.T) {
	store := database.NewMemoryStore()
	docStore := storage.NewMemoryDocumentStorage()
	provSvc := provider.NewServiceWithStorage(store, docStore)
	adminSvc := admin.NewServiceWithStorage(store, docStore, "test-jwt-secret-key-at-least-32-chars", 60, 30)
	provHandler := provider.NewHandler(provSvc, store)
	adminHandler := admin.NewHandler(adminSvc)

	vendorA := uuid.New()
	vendorB := uuid.New()

	docInfo, err := provSvc.SaveDocumentFile(context.Background(), vendorA, "kyc_document", "license.pdf", bytes.NewReader(samplePDFBytes))
	if err != nil {
		t.Fatalf("SaveDocumentFile failed: %v", err)
	}
	vaultPath, _ := docInfo["vault_path"].(string)
	if vaultPath == "" {
		t.Fatal("expected non-empty vault_path")
	}

	// Verify actual bytes persisted
	storedBytes, ct, err := docStore.Download(context.Background(), vaultPath)
	if err != nil || ct != "application/pdf" || !bytes.Equal(storedBytes, samplePDFBytes) {
		t.Fatalf("expected persisted PDF bytes in storage, got err=%v ct=%q len=%d", err, ct, len(storedBytes))
	}

	// Owner vendor can get signed URL
	reqOwner := httptest.NewRequest(http.MethodGet, "/api/v1/vendor/documents/signed-url?path="+vaultPath, nil)
	reqOwner = reqOwner.WithContext(middleware.WithClaims(reqOwner.Context(), &models.UserClaims{UserID: vendorA.String()}))
	rrOwner := httptest.NewRecorder()
	provHandler.HandleGetDocumentSignedURL(rrOwner, reqOwner)
	if rrOwner.Code != http.StatusOK {
		t.Fatalf("expected 200 for owner signed-url, got %d: %s", rrOwner.Code, rrOwner.Body.String())
	}

	// Another vendor is forbidden (403)
	reqOther := httptest.NewRequest(http.MethodGet, "/api/v1/vendor/documents/signed-url?path="+vaultPath, nil)
	reqOther = reqOther.WithContext(middleware.WithClaims(reqOther.Context(), &models.UserClaims{UserID: vendorB.String()}))
	rrOther := httptest.NewRecorder()
	provHandler.HandleGetDocumentSignedURL(rrOther, reqOther)
	if rrOther.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for non-owner vendor, got %d: %s", rrOther.Code, rrOther.Body.String())
	}

	// Admin can get signed URL
	reqAdmin := httptest.NewRequest(http.MethodGet, "/api/v1/admin/documents/signed-url?path="+vaultPath, nil)
	rrAdmin := httptest.NewRecorder()
	adminHandler.HandleGetDocumentSignedURL(rrAdmin, reqAdmin)
	if rrAdmin.Code != http.StatusOK {
		t.Fatalf("expected 200 for admin signed-url, got %d: %s", rrAdmin.Code, rrAdmin.Body.String())
	}
	var adminResp struct {
		Success bool              `json:"success"`
		Data    map[string]string `json:"data"`
	}
	_ = json.Unmarshal(rrAdmin.Body.Bytes(), &adminResp)
	if adminResp.Data["signed_url"] == "" {
		t.Fatalf("expected signed_url in admin response, got %s", rrAdmin.Body.String())
	}

	// Missing document returns 404 for Admin (e.g., legacy placeholder path)
	reqMissing := httptest.NewRequest(http.MethodGet, "/api/v1/admin/documents/signed-url?path=vault/legacy_sample.pdf", nil)
	rrMissing := httptest.NewRecorder()
	adminHandler.HandleGetDocumentSignedURL(rrMissing, reqMissing)
	if rrMissing.Code != http.StatusNotFound {
		t.Fatalf("expected 404 for missing document, got %d: %s", rrMissing.Code, rrMissing.Body.String())
	}
}

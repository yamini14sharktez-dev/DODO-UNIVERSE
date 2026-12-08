package storage_test

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"

	"dodo-universe-backend/internal/storage"
)

type imgRoundTripFunc func(*http.Request) (*http.Response, error)

func (f imgRoundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) {
	return f(r)
}

func TestValidateAndReadImage(t *testing.T) {
	// Valid PNG magic bytes
	pngBytes := []byte{0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00}
	data, mime, ext, err := storage.ValidateAndReadImage("bricks.png", bytes.NewReader(pngBytes))
	if err != nil || mime != "image/png" || ext != ".png" || len(data) != len(pngBytes) {
		t.Fatalf("expected valid PNG, got mime=%s ext=%s err=%v", mime, ext, err)
	}

	// Valid JPEG magic bytes
	jpgBytes := []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46}
	_, mime, ext, err = storage.ValidateAndReadImage("cement.jpeg", bytes.NewReader(jpgBytes))
	if err != nil || mime != "image/jpeg" || ext != ".jpg" {
		t.Fatalf("expected valid JPEG, got mime=%s ext=%s err=%v", mime, ext, err)
	}

	// Spoofed extension (PDF bytes disguised as .png) must be rejected
	pdfBytes := []byte("%PDF-1.4\n%fake")
	if _, _, _, err := storage.ValidateAndReadImage("evil.png", bytes.NewReader(pdfBytes)); !errors.Is(err, storage.ErrInvalidImageType) {
		t.Fatalf("expected ErrInvalidImageType for spoofed png, got %v", err)
	}

	// Oversized image (> 5 MiB) must be rejected
	oversized := make([]byte, storage.MaxImageSizeBytes+10)
	copy(oversized, pngBytes)
	if _, _, _, err := storage.ValidateAndReadImage("big.png", bytes.NewReader(oversized)); !errors.Is(err, storage.ErrImageTooLarge) {
		t.Fatalf("expected ErrImageTooLarge, got %v", err)
	}
}

func TestSupabaseImageStorage_UploadAndDelete(t *testing.T) {
	var uploadedPath, deletedPath string
	client := &http.Client{
		Transport: imgRoundTripFunc(func(r *http.Request) (*http.Response, error) {
			if r.Method == http.MethodPost {
				uploadedPath = r.URL.Path
				return &http.Response{
					StatusCode: http.StatusOK,
					Body:       io.NopCloser(strings.NewReader(`{"Key":"ok"}`)),
					Header:     make(http.Header),
				}, nil
			}
			if r.Method == http.MethodDelete {
				deletedPath = r.URL.Path
				return &http.Response{
					StatusCode: http.StatusOK,
					Body:       io.NopCloser(strings.NewReader(`{}`)),
					Header:     make(http.Header),
				}, nil
			}
			return &http.Response{StatusCode: http.StatusMethodNotAllowed, Body: io.NopCloser(strings.NewReader("")), Header: make(http.Header)}, nil
		}),
	}

	st, err := storage.NewSupabaseImageStorage("https://proj.supabase.co", "service-key", "marketplace-images", client)
	if err != nil {
		t.Fatalf("init failed: %v", err)
	}

	url, err := st.UploadImage(context.Background(), "vendors/v1/img.png", "image/png", []byte{0x89, 0x50, 0x4E, 0x47})
	if err != nil {
		t.Fatalf("upload failed: %v", err)
	}
	if uploadedPath != "/storage/v1/object/marketplace-images/vendors/v1/img.png" {
		t.Fatalf("unexpected upload path: %s", uploadedPath)
	}
	if url != "https://proj.supabase.co/storage/v1/object/public/marketplace-images/vendors/v1/img.png" {
		t.Fatalf("unexpected public URL: %s", url)
	}

	objPath, ok := st.ExtractObjectPath(url)
	if !ok || objPath != "vendors/v1/img.png" {
		t.Fatalf("extract object path failed: ok=%v path=%s", ok, objPath)
	}

	if err := st.DeleteImage(context.Background(), objPath); err != nil {
		t.Fatalf("delete failed: %v", err)
	}
	if deletedPath != "/storage/v1/object/marketplace-images/vendors/v1/img.png" {
		t.Fatalf("unexpected delete path: %s", deletedPath)
	}
}

func TestSupabaseImageStorage_AutoCreatesMissingBucket(t *testing.T) {
	bucketCreated := false
	uploadAttempts := 0
	client := &http.Client{
		Transport: roundTripFunc(func(req *http.Request) (*http.Response, error) {
			switch {
			case req.Method == http.MethodPost && req.URL.Path == "/storage/v1/bucket":
				bucketCreated = true
				return &http.Response{
					StatusCode: http.StatusOK,
					Body:       io.NopCloser(strings.NewReader(`{"name":"marketplace-images"}`)),
					Header:     make(http.Header),
				}, nil
			case req.Method == http.MethodPost && strings.HasPrefix(req.URL.Path, "/storage/v1/object/"):
				uploadAttempts++
				if !bucketCreated {
					return &http.Response{
						StatusCode: http.StatusBadRequest,
						Body:       io.NopCloser(strings.NewReader(`{"statusCode":"404","error":"Bucket not found","code":"NoSuchBucket"}`)),
						Header:     make(http.Header),
					}, nil
				}
				return &http.Response{
					StatusCode: http.StatusOK,
					Body:       io.NopCloser(strings.NewReader(`{"Key":"marketplace-images/categories/bricks.png"}`)),
					Header:     make(http.Header),
				}, nil
			default:
				return &http.Response{
					StatusCode: http.StatusNotFound,
					Body:       io.NopCloser(strings.NewReader("not found")),
					Header:     make(http.Header),
				}, nil
			}
		}),
	}

	st, err := storage.NewSupabaseImageStorage("https://proj.supabase.co", "service-key", "marketplace-images", client)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}

	url, err := st.UploadImage(context.Background(), "categories/bricks.png", "image/png", []byte("pngdata"))
	if err != nil {
		t.Fatalf("expected upload to succeed after auto-creating bucket, got: %v", err)
	}
	if !bucketCreated {
		t.Fatalf("expected bucket creation API call")
	}
	if uploadAttempts != 2 {
		t.Fatalf("expected 2 upload attempts, got %d", uploadAttempts)
	}
	if url != "https://proj.supabase.co/storage/v1/object/public/marketplace-images/categories/bricks.png" {
		t.Fatalf("unexpected public URL: %s", url)
	}
}

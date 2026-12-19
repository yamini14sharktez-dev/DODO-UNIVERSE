package storage

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const (
	// MaxImageSizeBytes is the maximum allowed marketplace image size (5 MiB).
	MaxImageSizeBytes = 5 << 20
	// DefaultMarketplaceImagesBucket is the public Supabase Storage bucket for marketplace images.
	DefaultMarketplaceImagesBucket = "marketplace-images"
)

var (
	ErrInvalidImageType = errors.New("unsupported image format; only JPEG, PNG, and WebP images are allowed")
	ErrEmptyImage       = errors.New("image file is empty")
	ErrImageTooLarge    = errors.New("image size exceeds 5MB limit")
)

// ImageStorage abstracts persistent storage for public marketplace images.
type ImageStorage interface {
	UploadImage(ctx context.Context, objectPath, contentType string, data []byte) (publicURL string, err error)
	DeleteImage(ctx context.Context, objectPath string) error
	ExtractObjectPath(publicURL string) (string, bool)
}

// ValidateAndReadImage reads image bytes up to MaxImageSizeBytes and validates
// both file extension and magic-byte MIME signature (JPEG, PNG, WebP).
func ValidateAndReadImage(filename string, r io.Reader) ([]byte, string, string, error) {
	if r == nil {
		return nil, "", "", ErrEmptyImage
	}
	ext := strings.ToLower(strings.TrimSpace(filepath.Ext(filename)))
	switch ext {
	case ".jpg", ".jpeg", ".png", ".webp":
	default:
		return nil, "", "", ErrInvalidImageType
	}

	limited := io.LimitReader(r, MaxImageSizeBytes+1)
	data, err := io.ReadAll(limited)
	if err != nil {
		return nil, "", "", fmt.Errorf("failed to read image: %w", err)
	}
	if len(data) == 0 {
		return nil, "", "", ErrEmptyImage
	}
	if len(data) > MaxImageSizeBytes {
		return nil, "", "", ErrImageTooLarge
	}

	detected := http.DetectContentType(data)
	switch {
	case (ext == ".jpg" || ext == ".jpeg") && detected == "image/jpeg":
		return data, "image/jpeg", ".jpg", nil
	case ext == ".png" && detected == "image/png":
		return data, "image/png", ".png", nil
	case ext == ".webp" && detected == "image/webp":
		return data, "image/webp", ".webp", nil
	default:
		return nil, "", "", ErrInvalidImageType
	}
}

// SupabaseImageStorage persists public marketplace images in Supabase Storage.
type SupabaseImageStorage struct {
	supabaseURL    string
	serviceRoleKey string
	bucket         string
	httpClient     *http.Client
}

func NewSupabaseImageStorage(supabaseURL, serviceRoleKey, bucket string, httpClient *http.Client) (*SupabaseImageStorage, error) {
	u := strings.TrimRight(strings.TrimSpace(supabaseURL), "/")
	k := strings.TrimSpace(serviceRoleKey)
	if u == "" || k == "" {
		return nil, ErrStorageNotConfigured
	}
	b := strings.TrimSpace(bucket)
	if b == "" {
		b = DefaultMarketplaceImagesBucket
	}
	if httpClient == nil {
		httpClient = &http.Client{Timeout: 30 * time.Second}
	}
	return &SupabaseImageStorage{
		supabaseURL:    u,
		serviceRoleKey: k,
		bucket:         b,
		httpClient:     httpClient,
	}, nil
}

func (s *SupabaseImageStorage) ensureBucket(ctx context.Context) error {
	endpoint := fmt.Sprintf("%s/storage/v1/bucket", s.supabaseURL)
	payload, err := json.Marshal(map[string]interface{}{
		"id":                 s.bucket,
		"name":               s.bucket,
		"public":             true,
		"file_size_limit":    MaxImageSizeBytes,
		"allowed_mime_types": []string{"image/jpeg", "image/png", "image/webp"},
	})
	if err != nil {
		return err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(payload))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+s.serviceRoleKey)
	req.Header.Set("apikey", s.serviceRoleKey)
	req.Header.Set("Content-Type", "application/json")

	resp, err := s.httpClient.Do(req)
	if err != nil {
		return fmt.Errorf("supabase create bucket failed: %w", err)
	}
	defer resp.Body.Close()

	// 200/201 created, 409 already exists
	if (resp.StatusCode >= 200 && resp.StatusCode < 300) || resp.StatusCode == http.StatusConflict {
		return nil
	}
	bodyBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 1024))
	return fmt.Errorf("supabase create bucket returned HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(bodyBytes)))
}

func (s *SupabaseImageStorage) uploadOnce(ctx context.Context, cleanPath, contentType string, data []byte) (int, string, error) {
	endpoint := fmt.Sprintf("%s/storage/v1/object/%s/%s", s.supabaseURL, s.bucket, cleanPath)

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(data))
	if err != nil {
		return 0, "", err
	}
	req.Header.Set("Authorization", "Bearer "+s.serviceRoleKey)
	req.Header.Set("apikey", s.serviceRoleKey)
	req.Header.Set("Content-Type", contentType)
	req.Header.Set("x-upsert", "true")

	resp, err := s.httpClient.Do(req)
	if err != nil {
		return 0, "", fmt.Errorf("supabase image upload failed: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		bodyBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 1024))
		return resp.StatusCode, strings.TrimSpace(string(bodyBytes)), nil
	}
	return resp.StatusCode, "", nil
}

func (s *SupabaseImageStorage) UploadImage(ctx context.Context, objectPath, contentType string, data []byte) (string, error) {
	cleanPath := strings.TrimLeft(strings.TrimSpace(objectPath), "/")
	status, errBody, err := s.uploadOnce(ctx, cleanPath, contentType, data)
	if err != nil {
		return "", err
	}

	if (status == http.StatusBadRequest || status == http.StatusNotFound) &&
		(strings.Contains(errBody, "NoSuchBucket") || strings.Contains(errBody, "Bucket not found")) {
		if ensureErr := s.ensureBucket(ctx); ensureErr == nil {
			status, errBody, err = s.uploadOnce(ctx, cleanPath, contentType, data)
			if err != nil {
				return "", err
			}
		}
	}

	if status < 200 || status >= 300 {
		return "", fmt.Errorf("supabase image upload returned HTTP %d: %s", status, errBody)
	}

	publicURL := fmt.Sprintf("%s/storage/v1/object/public/%s/%s", s.supabaseURL, s.bucket, cleanPath)
	return publicURL, nil
}

func (s *SupabaseImageStorage) DeleteImage(ctx context.Context, objectPath string) error {
	cleanPath := strings.TrimLeft(strings.TrimSpace(objectPath), "/")
	if cleanPath == "" {
		return nil
	}
	endpoint := fmt.Sprintf("%s/storage/v1/object/%s/%s", s.supabaseURL, s.bucket, cleanPath)
	req, err := http.NewRequestWithContext(ctx, http.MethodDelete, endpoint, nil)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+s.serviceRoleKey)
	req.Header.Set("apikey", s.serviceRoleKey)

	resp, err := s.httpClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusNoContent && resp.StatusCode != http.StatusNotFound {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 1024))
		return fmt.Errorf("supabase image delete failed (%d): %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}
	return nil
}

func (s *SupabaseImageStorage) ExtractObjectPath(publicURL string) (string, bool) {
	prefix := fmt.Sprintf("%s/storage/v1/object/public/%s/", s.supabaseURL, s.bucket)
	if strings.HasPrefix(publicURL, prefix) {
		return strings.TrimPrefix(publicURL, prefix), true
	}
	return "", false
}

// MemoryImageStorage is an in-memory ImageStorage for development and unit tests.
type MemoryImageStorage struct {
	mu      sync.RWMutex
	objects map[string][]byte
	baseURL string
}

func NewMemoryImageStorage() *MemoryImageStorage {
	return &MemoryImageStorage{
		objects: make(map[string][]byte),
		baseURL: "https://memory.local/storage/v1/object/public/" + DefaultMarketplaceImagesBucket,
	}
}

func (m *MemoryImageStorage) UploadImage(ctx context.Context, objectPath, contentType string, data []byte) (string, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	clean := strings.TrimLeft(strings.TrimSpace(objectPath), "/")
	cp := make([]byte, len(data))
	copy(cp, data)
	m.objects[clean] = cp
	return m.baseURL + "/" + clean, nil
}

func (m *MemoryImageStorage) DeleteImage(ctx context.Context, objectPath string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	delete(m.objects, strings.TrimLeft(strings.TrimSpace(objectPath), "/"))
	return nil
}

func (m *MemoryImageStorage) ExtractObjectPath(publicURL string) (string, bool) {
	prefix := m.baseURL + "/"
	if strings.HasPrefix(publicURL, prefix) {
		return strings.TrimPrefix(publicURL, prefix), true
	}
	return "", false
}

func (m *MemoryImageStorage) HasObject(objectPath string) bool {
	m.mu.RLock()
	defer m.mu.RUnlock()
	_, ok := m.objects[strings.TrimLeft(strings.TrimSpace(objectPath), "/")]
	return ok
}

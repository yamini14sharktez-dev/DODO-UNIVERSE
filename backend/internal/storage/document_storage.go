package storage

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

const (
	// MaxDocumentSizeBytes is the maximum allowed document upload size (10 MiB).
	MaxDocumentSizeBytes = 10 << 20
	// DefaultVendorDocumentsBucket is the private Supabase Storage bucket for vendor documents.
	DefaultVendorDocumentsBucket = "vendor-documents"
)

var (
	ErrDocumentNotFound      = errors.New("document not found in storage")
	ErrStorageNotConfigured  = errors.New("document storage is not configured: SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required")
	ErrInvalidDocumentType   = errors.New("unsupported file type; only PDF, JPG, and PNG documents are allowed")
	ErrEmptyDocument         = errors.New("document file is empty")
	ErrDocumentTooLarge      = errors.New("file size exceeds 10MB limit")
	docTypeSanitizer         = regexp.MustCompile(`[^a-zA-Z0-9_-]+`)
)

// DocumentStorage abstracts persistent byte storage for private vendor documents.
type DocumentStorage interface {
	Upload(ctx context.Context, objectPath, contentType string, data []byte) error
	Download(ctx context.Context, objectPath string) (data []byte, contentType string, err error)
	CreateSignedURL(ctx context.Context, objectPath string, expiresInSeconds int) (string, error)
}

// SanitizeDocType normalizes doc_type into a safe path segment.
func SanitizeDocType(docType string) string {
	cleaned := docTypeSanitizer.ReplaceAllString(strings.TrimSpace(docType), "_")
	cleaned = strings.Trim(cleaned, "_-")
	if cleaned == "" {
		return "identity_doc"
	}
	return cleaned
}

// ValidateAndReadDocument reads document bytes up to MaxDocumentSizeBytes and validates
// both file extension and magic-byte MIME signature (PDF, JPEG, PNG).
func ValidateAndReadDocument(filename string, r io.Reader) ([]byte, string, string, error) {
	if r == nil {
		return nil, "", "", ErrEmptyDocument
	}
	ext := strings.ToLower(strings.TrimSpace(filepath.Ext(filename)))
	switch ext {
	case ".pdf", ".jpg", ".jpeg", ".png":
	default:
		return nil, "", "", ErrInvalidDocumentType
	}

	limited := io.LimitReader(r, MaxDocumentSizeBytes+1)
	data, err := io.ReadAll(limited)
	if err != nil {
		return nil, "", "", fmt.Errorf("failed to read document: %w", err)
	}
	if len(data) == 0 {
		return nil, "", "", ErrEmptyDocument
	}
	if len(data) > MaxDocumentSizeBytes {
		return nil, "", "", ErrDocumentTooLarge
	}

	detected := http.DetectContentType(data)
	switch {
	case ext == ".pdf" && detected == "application/pdf":
		return data, "application/pdf", ext, nil
	case (ext == ".jpg" || ext == ".jpeg") && detected == "image/jpeg":
		return data, "image/jpeg", ext, nil
	case ext == ".png" && detected == "image/png":
		return data, "image/png", ext, nil
	default:
		return nil, "", "", ErrInvalidDocumentType
	}
}

// SupabaseDocumentStorage persists private vendor documents in Supabase Storage
// using server-side service_role credentials.
type SupabaseDocumentStorage struct {
	baseURL        string
	serviceRoleKey string
	bucket         string
	client         *http.Client
}

// NewSupabaseDocumentStorage creates a Supabase Storage client for private document operations.
func NewSupabaseDocumentStorage(supabaseURL, serviceRoleKey, bucket string, client *http.Client) (*SupabaseDocumentStorage, error) {
	u := strings.TrimRight(strings.TrimSpace(supabaseURL), "/")
	k := strings.TrimSpace(serviceRoleKey)
	b := strings.TrimSpace(bucket)
	if b == "" {
		b = DefaultVendorDocumentsBucket
	}
	if u == "" || k == "" {
		return nil, ErrStorageNotConfigured
	}
	if client == nil {
		client = &http.Client{Timeout: 30 * time.Second}
	}
	return &SupabaseDocumentStorage{
		baseURL:        u,
		serviceRoleKey: k,
		bucket:         b,
		client:         client,
	}, nil
}

func escapeObjectPath(objectPath string) string {
	parts := strings.Split(strings.TrimLeft(objectPath, "/"), "/")
	for i, p := range parts {
		parts[i] = url.PathEscape(p)
	}
	return strings.Join(parts, "/")
}

func (s *SupabaseDocumentStorage) Upload(ctx context.Context, objectPath, contentType string, data []byte) error {
	endpoint := fmt.Sprintf("%s/storage/v1/object/%s/%s", s.baseURL, url.PathEscape(s.bucket), escapeObjectPath(objectPath))
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(data))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+s.serviceRoleKey)
	req.Header.Set("apikey", s.serviceRoleKey)
	req.Header.Set("Content-Type", contentType)
	req.Header.Set("x-upsert", "false")

	resp, err := s.client.Do(req)
	if err != nil {
		return fmt.Errorf("supabase storage upload failed: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return fmt.Errorf("supabase storage upload returned %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}
	return nil
}

func (s *SupabaseDocumentStorage) Download(ctx context.Context, objectPath string) ([]byte, string, error) {
	endpoint := fmt.Sprintf("%s/storage/v1/object/%s/%s", s.baseURL, url.PathEscape(s.bucket), escapeObjectPath(objectPath))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, "", err
	}
	req.Header.Set("Authorization", "Bearer "+s.serviceRoleKey)
	req.Header.Set("apikey", s.serviceRoleKey)

	resp, err := s.client.Do(req)
	if err != nil {
		return nil, "", fmt.Errorf("supabase storage download failed: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode == http.StatusNotFound || resp.StatusCode == http.StatusBadRequest {
		return nil, "", ErrDocumentNotFound
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return nil, "", fmt.Errorf("supabase storage download returned %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}

	data, err := io.ReadAll(io.LimitReader(resp.Body, MaxDocumentSizeBytes+1))
	if err != nil {
		return nil, "", err
	}
	ct := resp.Header.Get("Content-Type")
	if ct == "" {
		ct = http.DetectContentType(data)
	}
	return data, ct, nil
}

func (s *SupabaseDocumentStorage) CreateSignedURL(ctx context.Context, objectPath string, expiresInSeconds int) (string, error) {
	if expiresInSeconds <= 0 {
		expiresInSeconds = 120
	}
	endpoint := fmt.Sprintf("%s/storage/v1/object/sign/%s/%s", s.baseURL, url.PathEscape(s.bucket), escapeObjectPath(objectPath))
	payload, _ := json.Marshal(map[string]int{"expiresIn": expiresInSeconds})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(payload))
	if err != nil {
		return "", err
	}
	req.Header.Set("Authorization", "Bearer "+s.serviceRoleKey)
	req.Header.Set("apikey", s.serviceRoleKey)
	req.Header.Set("Content-Type", "application/json")

	resp, err := s.client.Do(req)
	if err != nil {
		return "", fmt.Errorf("supabase signed url request failed: %w", err)
	}
	defer resp.Body.Close()

	body, _ := io.ReadAll(io.LimitReader(resp.Body, 8192))
	if resp.StatusCode == http.StatusNotFound {
		return "", ErrDocumentNotFound
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", fmt.Errorf("supabase signed url returned %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}

	var parsed struct {
		SignedURL string `json:"signedURL"`
	}
	if err := json.Unmarshal(body, &parsed); err != nil || strings.TrimSpace(parsed.SignedURL) == "" {
		return "", errors.New("supabase signed url response missing signedURL")
	}
	if strings.HasPrefix(parsed.SignedURL, "http://") || strings.HasPrefix(parsed.SignedURL, "https://") {
		return parsed.SignedURL, nil
	}
	if strings.HasPrefix(parsed.SignedURL, "/storage/v1") {
		return s.baseURL + parsed.SignedURL, nil
	}
	return s.baseURL + "/storage/v1" + parsed.SignedURL, nil
}

// MemoryDocumentStorage stores document bytes in memory for automated tests.
type MemoryDocumentStorage struct {
	mu    sync.RWMutex
	files map[string]storedObject
}

type storedObject struct {
	data        []byte
	contentType string
}

// NewMemoryDocumentStorage creates an in-memory DocumentStorage for tests.
func NewMemoryDocumentStorage() *MemoryDocumentStorage {
	return &MemoryDocumentStorage{files: make(map[string]storedObject)}
}

func (m *MemoryDocumentStorage) Upload(_ context.Context, objectPath, contentType string, data []byte) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	cp := make([]byte, len(data))
	copy(cp, data)
	m.files[objectPath] = storedObject{data: cp, contentType: contentType}
	return nil
}

func (m *MemoryDocumentStorage) Download(_ context.Context, objectPath string) ([]byte, string, error) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	obj, ok := m.files[objectPath]
	if !ok {
		return nil, "", ErrDocumentNotFound
	}
	cp := make([]byte, len(obj.data))
	copy(cp, obj.data)
	return cp, obj.contentType, nil
}

func (m *MemoryDocumentStorage) CreateSignedURL(_ context.Context, objectPath string, expiresInSeconds int) (string, error) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	if _, ok := m.files[objectPath]; !ok {
		return "", ErrDocumentNotFound
	}
	return fmt.Sprintf("https://storage.test.local/signed/%s?expires=%d", escapeObjectPath(objectPath), expiresInSeconds), nil
}

// UnconfiguredDocumentStorage rejects operations when storage credentials are missing.
type UnconfiguredDocumentStorage struct{}

func (UnconfiguredDocumentStorage) Upload(context.Context, string, string, []byte) error {
	return ErrStorageNotConfigured
}

func (UnconfiguredDocumentStorage) Download(context.Context, string) ([]byte, string, error) {
	return nil, "", ErrStorageNotConfigured
}

func (UnconfiguredDocumentStorage) CreateSignedURL(context.Context, string, int) (string, error) {
	return "", ErrStorageNotConfigured
}

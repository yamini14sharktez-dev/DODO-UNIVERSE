package requestquote

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"sync"
	"time"

	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/pkg/response"
	"github.com/google/uuid"
)

type CustomRequest struct {
	ID         uuid.UUID              `json:"id"`
	CustomerID uuid.UUID              `json:"customer_id"`
	CategoryID *uuid.UUID             `json:"category_id,omitempty"`
	Title      string                 `json:"title"`
	Details    map[string]interface{} `json:"details"`
	Status     string                 `json:"status"` // open, responded, closed, cancelled
	Quotations []*VendorQuotation     `json:"quotations,omitempty"`
	CreatedAt  time.Time              `json:"created_at"`
	UpdatedAt  time.Time              `json:"updated_at"`
}

type VendorQuotation struct {
	ID           uuid.UUID `json:"id"`
	RequestID    uuid.UUID `json:"request_id"`
	VendorID     uuid.UUID `json:"vendor_id"`
	VendorName   string    `json:"vendor_name,omitempty"`
	OfferedPrice float64   `json:"offered_price"`
	Notes        string    `json:"notes"`
	Status       string    `json:"status"` // pending, accepted, rejected
	CreatedAt    time.Time `json:"created_at"`
	UpdatedAt    time.Time `json:"updated_at"`
}

type CreateRequestInput struct {
	CategoryID *uuid.UUID             `json:"category_id,omitempty"`
	Title      string                 `json:"title"`
	Details    map[string]interface{} `json:"details"`
}

type SubmitQuotationInput struct {
	OfferedPrice float64 `json:"offered_price"`
	Notes        string  `json:"notes"`
}

type RespondQuotationInput struct {
	Action string `json:"action"` // accept, reject
}

type Repository interface {
	CreateRequest(ctx context.Context, req *CustomRequest) error
	ListCustomerRequests(ctx context.Context, customerID uuid.UUID) ([]*CustomRequest, error)
	ListOpenRequests(ctx context.Context) ([]*CustomRequest, error)
	GetRequestByID(ctx context.Context, requestID uuid.UUID) (*CustomRequest, error)
	SubmitQuotation(ctx context.Context, q *VendorQuotation) error
	RespondToQuotation(ctx context.Context, requestID, quoteID, customerID uuid.UUID, action string) (*VendorQuotation, error)
}

type Service interface {
	CreateRequest(ctx context.Context, customerID uuid.UUID, req *CreateRequestInput) (*CustomRequest, error)
	ListCustomerRequests(ctx context.Context, customerID uuid.UUID) ([]*CustomRequest, error)
	ListOpenRequests(ctx context.Context) ([]*CustomRequest, error)
	GetCustomerRequest(ctx context.Context, customerID, requestID uuid.UUID) (*CustomRequest, error)
	SubmitQuotation(ctx context.Context, vendorID, requestID uuid.UUID, req *SubmitQuotationInput) (*VendorQuotation, error)
	RespondToQuotation(ctx context.Context, customerID, requestID, quoteID uuid.UUID, action string) (*VendorQuotation, error)
}

type requestService struct {
	repo Repository
}

func NewService() Service {
	return &requestService{repo: NewMemoryRepository()}
}

func NewServiceWithRepo(repo Repository) Service {
	if repo == nil {
		repo = NewMemoryRepository()
	}
	return &requestService{repo: repo}
}

func (s *requestService) CreateRequest(ctx context.Context, customerID uuid.UUID, req *CreateRequestInput) (*CustomRequest, error) {
	if req == nil || strings.TrimSpace(req.Title) == "" {
		return nil, errors.New("title is required")
	}
	details := req.Details
	if details == nil {
		details = map[string]interface{}{}
	}
	item := &CustomRequest{
		ID:         uuid.New(),
		CustomerID: customerID,
		CategoryID: req.CategoryID,
		Title:      strings.TrimSpace(req.Title),
		Details:    details,
		Status:     "open",
		CreatedAt:  time.Now().UTC(),
		UpdatedAt:  time.Now().UTC(),
	}
	if err := s.repo.CreateRequest(ctx, item); err != nil {
		return nil, err
	}
	return item, nil
}

func (s *requestService) ListCustomerRequests(ctx context.Context, customerID uuid.UUID) ([]*CustomRequest, error) {
	return s.repo.ListCustomerRequests(ctx, customerID)
}

func (s *requestService) ListOpenRequests(ctx context.Context) ([]*CustomRequest, error) {
	return s.repo.ListOpenRequests(ctx)
}

func (s *requestService) GetCustomerRequest(ctx context.Context, customerID, requestID uuid.UUID) (*CustomRequest, error) {
	item, err := s.repo.GetRequestByID(ctx, requestID)
	if err != nil {
		return nil, err
	}
	if item.CustomerID != customerID {
		return nil, errors.New("forbidden: request belongs to another customer")
	}
	return item, nil
}

func (s *requestService) SubmitQuotation(ctx context.Context, vendorID, requestID uuid.UUID, req *SubmitQuotationInput) (*VendorQuotation, error) {
	if req == nil || req.OfferedPrice <= 0 {
		return nil, errors.New("offered_price must be greater than zero")
	}
	parent, err := s.repo.GetRequestByID(ctx, requestID)
	if err != nil {
		return nil, err
	}
	if parent.Status == "closed" || parent.Status == "cancelled" {
		return nil, errors.New("request is no longer open for quotations")
	}
	q := &VendorQuotation{
		ID:           uuid.New(),
		RequestID:    requestID,
		VendorID:     vendorID,
		OfferedPrice: req.OfferedPrice,
		Notes:        strings.TrimSpace(req.Notes),
		Status:       "pending",
		CreatedAt:    time.Now().UTC(),
		UpdatedAt:    time.Now().UTC(),
	}
	if err := s.repo.SubmitQuotation(ctx, q); err != nil {
		return nil, err
	}
	return q, nil
}

func (s *requestService) RespondToQuotation(ctx context.Context, customerID, requestID, quoteID uuid.UUID, action string) (*VendorQuotation, error) {
	act := strings.ToLower(strings.TrimSpace(action))
	if act != "accept" && act != "reject" {
		return nil, errors.New("action must be accept or reject")
	}
	return s.repo.RespondToQuotation(ctx, requestID, quoteID, customerID, act)
}

// -----------------------------------------------------------------------------
// HTTP Handlers
// -----------------------------------------------------------------------------

type Handler struct {
	service Service
}

func NewHandler(service Service) *Handler {
	return &Handler{service: service}
}

func (h *Handler) RegisterRoutes(mux *http.ServeMux, authMiddleware func(http.Handler) http.Handler) {
	mux.Handle("GET /api/v1/requests", authMiddleware(http.HandlerFunc(h.HandleListRequests)))
	mux.Handle("POST /api/v1/requests", authMiddleware(http.HandlerFunc(h.HandleCreateRequest)))
	mux.Handle("GET /api/v1/requests/{id}", authMiddleware(http.HandlerFunc(h.HandleGetRequest)))
	mux.Handle("PATCH /api/v1/requests/{id}/quotations/{quoteId}", authMiddleware(http.HandlerFunc(h.HandleRespondQuotation)))

	mux.Handle("GET /api/v1/vendor/requests/open", authMiddleware(http.HandlerFunc(h.HandleListOpenRequests)))
	mux.Handle("POST /api/v1/vendor/requests/{id}/quote", authMiddleware(http.HandlerFunc(h.HandleSubmitQuotation)))
}

func (h *Handler) HandleListRequests(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	reqs, err := h.service.ListCustomerRequests(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	if reqs == nil {
		reqs = []*CustomRequest{}
	}
	response.OK(w, reqs)
}

func (h *Handler) HandleCreateRequest(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req CreateRequestInput
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid request payload", "INVALID_PAYLOAD")
		return
	}
	created, err := h.service.CreateRequest(r.Context(), uid, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "CREATE_FAILED")
		return
	}
	response.OK(w, created)
}

func (h *Handler) HandleGetRequest(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	reqID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid request ID", "INVALID_ID")
		return
	}
	item, err := h.service.GetCustomerRequest(r.Context(), uid, reqID)
	if err != nil {
		response.BadRequest(w, err.Error(), "NOT_FOUND")
		return
	}
	response.OK(w, item)
}

func (h *Handler) HandleListOpenRequests(w http.ResponseWriter, r *http.Request) {
	items, err := h.service.ListOpenRequests(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	if items == nil {
		items = []*CustomRequest{}
	}
	response.OK(w, items)
}

func (h *Handler) HandleSubmitQuotation(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	vendorID, _ := uuid.Parse(claims.UserID)
	reqID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid request ID", "INVALID_ID")
		return
	}
	var req SubmitQuotationInput
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid quotation payload", "INVALID_PAYLOAD")
		return
	}
	q, err := h.service.SubmitQuotation(r.Context(), vendorID, reqID, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "QUOTATION_FAILED")
		return
	}
	response.OK(w, q)
}

func (h *Handler) HandleRespondQuotation(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	customerID, _ := uuid.Parse(claims.UserID)
	reqID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid request ID", "INVALID_ID")
		return
	}
	quoteID, err := uuid.Parse(r.PathValue("quoteId"))
	if err != nil {
		response.BadRequest(w, "Invalid quotation ID", "INVALID_ID")
		return
	}
	var req RespondQuotationInput
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid response payload", "INVALID_PAYLOAD")
		return
	}
	q, err := h.service.RespondToQuotation(r.Context(), customerID, reqID, quoteID, req.Action)
	if err != nil {
		response.BadRequest(w, err.Error(), "RESPONSE_FAILED")
		return
	}
	response.OK(w, q)
}

// -----------------------------------------------------------------------------
// In-Memory & PostgreSQL Repositories
// -----------------------------------------------------------------------------

type memoryRequestRepo struct {
	mu         sync.RWMutex
	requests   map[uuid.UUID]*CustomRequest
	quotations map[uuid.UUID][]*VendorQuotation
}

func NewMemoryRepository() Repository {
	return &memoryRequestRepo{
		requests:   make(map[uuid.UUID]*CustomRequest),
		quotations: make(map[uuid.UUID][]*VendorQuotation),
	}
}

func (r *memoryRequestRepo) CreateRequest(ctx context.Context, req *CustomRequest) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.requests[req.ID] = req
	return nil
}

func (r *memoryRequestRepo) ListCustomerRequests(ctx context.Context, customerID uuid.UUID) ([]*CustomRequest, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var out []*CustomRequest
	for _, req := range r.requests {
		if req.CustomerID == customerID {
			cp := *req
			cp.Quotations = r.quotations[req.ID]
			out = append(out, &cp)
		}
	}
	return out, nil
}

func (r *memoryRequestRepo) ListOpenRequests(ctx context.Context) ([]*CustomRequest, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var out []*CustomRequest
	for _, req := range r.requests {
		if req.Status == "open" || req.Status == "responded" {
			out = append(out, req)
		}
	}
	return out, nil
}

func (r *memoryRequestRepo) GetRequestByID(ctx context.Context, requestID uuid.UUID) (*CustomRequest, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	req, ok := r.requests[requestID]
	if !ok {
		return nil, errors.New("quotation request not found")
	}
	cp := *req
	cp.Quotations = r.quotations[requestID]
	return &cp, nil
}

func (r *memoryRequestRepo) SubmitQuotation(ctx context.Context, q *VendorQuotation) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	req, ok := r.requests[q.RequestID]
	if !ok {
		return errors.New("quotation request not found")
	}
	r.quotations[q.RequestID] = append(r.quotations[q.RequestID], q)
	req.Status = "responded"
	req.UpdatedAt = time.Now().UTC()
	return nil
}

func (r *memoryRequestRepo) RespondToQuotation(ctx context.Context, requestID, quoteID, customerID uuid.UUID, action string) (*VendorQuotation, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	req, ok := r.requests[requestID]
	if !ok || req.CustomerID != customerID {
		return nil, errors.New("quotation request not found")
	}
	for _, q := range r.quotations[requestID] {
		if q.ID == quoteID {
			if action == "accept" {
				q.Status = "accepted"
				req.Status = "closed"
			} else {
				q.Status = "rejected"
			}
			q.UpdatedAt = time.Now().UTC()
			req.UpdatedAt = q.UpdatedAt
			return q, nil
		}
	}
	return nil, errors.New("quotation not found")
}

type pgRequestQuoteRepo struct {
	db *sql.DB
}

func NewPostgresRepository(db *sql.DB) Repository {
	return &pgRequestQuoteRepo{db: db}
}

func (r *pgRequestQuoteRepo) CreateRequest(ctx context.Context, req *CustomRequest) error {
	detailsBytes, _ := json.Marshal(req.Details)
	_, err := r.db.ExecContext(ctx, `
		INSERT INTO public.quotation_requests (id, customer_id, category_id, title, details, status, created_at, updated_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
	`, req.ID, req.CustomerID, req.CategoryID, req.Title, detailsBytes, req.Status, req.CreatedAt, req.UpdatedAt)
	return err
}

func (r *pgRequestQuoteRepo) ListCustomerRequests(ctx context.Context, customerID uuid.UUID) ([]*CustomRequest, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT id, customer_id, category_id, title, details, status, created_at, updated_at
		FROM public.quotation_requests
		WHERE customer_id = $1
		ORDER BY created_at DESC
	`, customerID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var list []*CustomRequest
	for rows.Next() {
		item := &CustomRequest{}
		var rawDetails []byte
		if err := rows.Scan(&item.ID, &item.CustomerID, &item.CategoryID, &item.Title, &rawDetails, &item.Status, &item.CreatedAt, &item.UpdatedAt); err != nil {
			return nil, err
		}
		_ = json.Unmarshal(rawDetails, &item.Details)
		list = append(list, item)
	}
	return list, nil
}

func (r *pgRequestQuoteRepo) ListOpenRequests(ctx context.Context) ([]*CustomRequest, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT id, customer_id, category_id, title, details, status, created_at, updated_at
		FROM public.quotation_requests
		WHERE status IN ('open', 'responded')
		ORDER BY created_at DESC
		LIMIT 50
	`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var list []*CustomRequest
	for rows.Next() {
		item := &CustomRequest{}
		var rawDetails []byte
		if err := rows.Scan(&item.ID, &item.CustomerID, &item.CategoryID, &item.Title, &rawDetails, &item.Status, &item.CreatedAt, &item.UpdatedAt); err != nil {
			return nil, err
		}
		_ = json.Unmarshal(rawDetails, &item.Details)
		list = append(list, item)
	}
	return list, nil
}

func (r *pgRequestQuoteRepo) GetRequestByID(ctx context.Context, requestID uuid.UUID) (*CustomRequest, error) {
	item := &CustomRequest{}
	var rawDetails []byte
	err := r.db.QueryRowContext(ctx, `
		SELECT id, customer_id, category_id, title, details, status, created_at, updated_at
		FROM public.quotation_requests WHERE id = $1
	`, requestID).Scan(&item.ID, &item.CustomerID, &item.CategoryID, &item.Title, &rawDetails, &item.Status, &item.CreatedAt, &item.UpdatedAt)
	if err != nil {
		return nil, err
	}
	_ = json.Unmarshal(rawDetails, &item.Details)

	qRows, err := r.db.QueryContext(ctx, `
		SELECT q.id, q.request_id, q.vendor_id, COALESCE(u.full_name, ''), q.offered_price, COALESCE(q.notes, ''), q.status, q.created_at, q.updated_at
		FROM public.quotations q
		LEFT JOIN public.app_users u ON u.id = q.vendor_id
		WHERE q.request_id = $1
		ORDER BY q.created_at DESC
	`, requestID)
	if err == nil {
		defer qRows.Close()
		for qRows.Next() {
			q := &VendorQuotation{}
			if err := qRows.Scan(&q.ID, &q.RequestID, &q.VendorID, &q.VendorName, &q.OfferedPrice, &q.Notes, &q.Status, &q.CreatedAt, &q.UpdatedAt); err == nil {
				item.Quotations = append(item.Quotations, q)
			}
		}
	}
	return item, nil
}

func (r *pgRequestQuoteRepo) SubmitQuotation(ctx context.Context, q *VendorQuotation) error {
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	_, err = tx.ExecContext(ctx, `
		INSERT INTO public.quotations (id, request_id, vendor_id, offered_price, notes, status, created_at, updated_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
	`, q.ID, q.RequestID, q.VendorID, q.OfferedPrice, q.Notes, q.Status, q.CreatedAt, q.UpdatedAt)
	if err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, `
		UPDATE public.quotation_requests SET status = 'responded', updated_at = pg_catalog.now() WHERE id = $1
	`, q.RequestID)
	if err != nil {
		return err
	}
	return tx.Commit()
}

func (r *pgRequestQuoteRepo) RespondToQuotation(ctx context.Context, requestID, quoteID, customerID uuid.UUID, action string) (*VendorQuotation, error) {
	var ownerID uuid.UUID
	if err := r.db.QueryRowContext(ctx, `SELECT customer_id FROM public.quotation_requests WHERE id = $1`, requestID).Scan(&ownerID); err != nil {
		return nil, err
	}
	if ownerID != customerID {
		return nil, errors.New("forbidden")
	}
	qStatus := "rejected"
	if action == "accept" {
		qStatus = "accepted"
	}
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.ExecContext(ctx, `UPDATE public.quotations SET status = $2, updated_at = pg_catalog.now() WHERE id = $1 AND request_id = $3`, quoteID, qStatus, requestID); err != nil {
		return nil, err
	}
	if qStatus == "accepted" {
		_, _ = tx.ExecContext(ctx, `UPDATE public.quotation_requests SET status = 'closed', updated_at = pg_catalog.now() WHERE id = $1`, requestID)
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	var out VendorQuotation
	err = r.db.QueryRowContext(ctx, `
		SELECT id, request_id, vendor_id, offered_price, COALESCE(notes, ''), status, created_at, updated_at
		FROM public.quotations WHERE id = $1
	`, quoteID).Scan(&out.ID, &out.RequestID, &out.VendorID, &out.OfferedPrice, &out.Notes, &out.Status, &out.CreatedAt, &out.UpdatedAt)
	return &out, err
}

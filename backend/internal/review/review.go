package review

import (
	"context"
	"database/sql"
	"encoding/csv"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"sync"
	"time"

	"dodo-universe-backend/internal/admin"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/pkg/response"
	"github.com/google/uuid"
)

type Review struct {
	ID         uuid.UUID  `json:"id"`
	OrderID    *uuid.UUID `json:"order_id,omitempty"`
	AuthorID   uuid.UUID  `json:"author_id"`
	AuthorName string     `json:"author_name,omitempty"`
	TargetID   uuid.UUID  `json:"target_id"`
	TargetName string     `json:"target_name,omitempty"`
	Rating     int        `json:"rating"`
	Comment    string     `json:"comment"`
	Status     string     `json:"status"` // published, flagged, hidden
	CreatedAt  time.Time  `json:"created_at"`
	UpdatedAt  time.Time  `json:"updated_at"`
}

type Report struct {
	ID              uuid.UUID  `json:"id"`
	ComplainantID   uuid.UUID  `json:"complainant_id"`
	ComplainantName string     `json:"complainant_name,omitempty"`
	OrderID         *uuid.UUID `json:"order_id,omitempty"`
	Subject         string     `json:"subject"`
	Description     string     `json:"description"`
	Status          string     `json:"status"` // open, under_investigation, resolved, dismissed
	ResolutionNotes string     `json:"resolution_notes,omitempty"`
	ResolvedBy      *uuid.UUID `json:"resolved_by,omitempty"`
	ResolvedAt      *time.Time `json:"resolved_at,omitempty"`
	CreatedAt       time.Time  `json:"created_at"`
	UpdatedAt       time.Time  `json:"updated_at"`
}

type CreateReviewInput struct {
	OrderID  uuid.UUID `json:"order_id"`
	TargetID uuid.UUID `json:"target_id"`
	Rating   int       `json:"rating"`
	Comment  string    `json:"comment"`
}

type CreateReportInput struct {
	OrderID     *uuid.UUID `json:"order_id,omitempty"`
	Subject     string     `json:"subject"`
	Description string     `json:"description"`
}

type ModerateReviewInput struct {
	Status string `json:"status"` // published, flagged, hidden
}

type UpdateReportInput struct {
	Status          string `json:"status"` // open, under_investigation, resolved, dismissed
	ResolutionNotes string `json:"resolution_notes"`
}

type Repository interface {
	VerifyOrderCompletedForCustomer(ctx context.Context, orderID, customerID uuid.UUID) (vendorID uuid.UUID, ok bool, err error)
	CreateReview(ctx context.Context, rev *Review) error
	ListPublishedReviews(ctx context.Context, targetID, orderID *uuid.UUID) ([]*Review, float64, error)
	ListAllReviews(ctx context.Context, status string) ([]*Review, error)
	ModerateReview(ctx context.Context, reviewID uuid.UUID, status string) (*Review, error)

	CreateReport(ctx context.Context, rep *Report) error
	ListAllReports(ctx context.Context, status string) ([]*Report, error)
	UpdateReport(ctx context.Context, reportID, adminID uuid.UUID, status, notes string) (*Report, error)
}

type Service interface {
	SubmitReview(ctx context.Context, customerID uuid.UUID, req *CreateReviewInput) (*Review, error)
	ListPublishedReviews(ctx context.Context, targetID, orderID *uuid.UUID) (map[string]interface{}, error)
	ListAllReviews(ctx context.Context, status string) ([]*Review, error)
	ModerateReview(ctx context.Context, reviewID uuid.UUID, status string) (*Review, error)

	SubmitReport(ctx context.Context, userID uuid.UUID, req *CreateReportInput) (*Report, error)
	ListAllReports(ctx context.Context, status string) ([]*Report, error)
	UpdateReport(ctx context.Context, reportID, adminID uuid.UUID, req *UpdateReportInput) (*Report, error)
}

type reviewService struct {
	repo Repository
}

func NewService(repo Repository) Service {
	if repo == nil {
		repo = NewMemoryRepository()
	}
	return &reviewService{repo: repo}
}

func (s *reviewService) SubmitReview(ctx context.Context, customerID uuid.UUID, req *CreateReviewInput) (*Review, error) {
	if req == nil || req.OrderID == uuid.Nil {
		return nil, errors.New("order_id is required")
	}
	if req.Rating < 1 || req.Rating > 5 {
		return nil, errors.New("rating must be between 1 and 5")
	}
	vendorID, ok, err := s.repo.VerifyOrderCompletedForCustomer(ctx, req.OrderID, customerID)
	if err != nil {
		return nil, err
	}
	if !ok {
		return nil, errors.New("only completed orders belonging to you can be reviewed")
	}
	target := req.TargetID
	if target == uuid.Nil {
		target = vendorID
	}
	rev := &Review{
		ID:        uuid.New(),
		OrderID:   &req.OrderID,
		AuthorID:  customerID,
		TargetID:  target,
		Rating:    req.Rating,
		Comment:   strings.TrimSpace(req.Comment),
		Status:    "published",
		CreatedAt: time.Now().UTC(),
		UpdatedAt: time.Now().UTC(),
	}
	if err := s.repo.CreateReview(ctx, rev); err != nil {
		return nil, err
	}
	return rev, nil
}

func (s *reviewService) ListPublishedReviews(ctx context.Context, targetID, orderID *uuid.UUID) (map[string]interface{}, error) {
	items, avg, err := s.repo.ListPublishedReviews(ctx, targetID, orderID)
	if err != nil {
		return nil, err
	}
	if items == nil {
		items = []*Review{}
	}
	return map[string]interface{}{
		"items":          items,
		"average_rating": avg,
		"total_count":    len(items),
	}, nil
}

func (s *reviewService) ListAllReviews(ctx context.Context, status string) ([]*Review, error) {
	return s.repo.ListAllReviews(ctx, status)
}

func (s *reviewService) ModerateReview(ctx context.Context, reviewID uuid.UUID, status string) (*Review, error) {
	st := strings.ToLower(strings.TrimSpace(status))
	if st != "published" && st != "flagged" && st != "hidden" {
		return nil, errors.New("status must be published, flagged, or hidden")
	}
	return s.repo.ModerateReview(ctx, reviewID, st)
}

func (s *reviewService) SubmitReport(ctx context.Context, userID uuid.UUID, req *CreateReportInput) (*Report, error) {
	if req == nil || strings.TrimSpace(req.Subject) == "" || strings.TrimSpace(req.Description) == "" {
		return nil, errors.New("subject and description are required")
	}
	rep := &Report{
		ID:            uuid.New(),
		ComplainantID: userID,
		OrderID:       req.OrderID,
		Subject:       strings.TrimSpace(req.Subject),
		Description:   strings.TrimSpace(req.Description),
		Status:        "open",
		CreatedAt:     time.Now().UTC(),
		UpdatedAt:     time.Now().UTC(),
	}
	if err := s.repo.CreateReport(ctx, rep); err != nil {
		return nil, err
	}
	return rep, nil
}

func (s *reviewService) ListAllReports(ctx context.Context, status string) ([]*Report, error) {
	return s.repo.ListAllReports(ctx, status)
}

func (s *reviewService) UpdateReport(ctx context.Context, reportID, adminID uuid.UUID, req *UpdateReportInput) (*Report, error) {
	if req == nil {
		return nil, errors.New("update payload is required")
	}
	st := strings.ToLower(strings.TrimSpace(req.Status))
	if st != "open" && st != "under_investigation" && st != "resolved" && st != "dismissed" {
		return nil, errors.New("invalid report status")
	}
	return s.repo.UpdateReport(ctx, reportID, adminID, st, strings.TrimSpace(req.ResolutionNotes))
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
	mux.HandleFunc("GET /api/v1/reviews", h.HandleListPublishedReviews)
	mux.Handle("POST /api/v1/reviews", authMiddleware(http.HandlerFunc(h.HandleSubmitReview)))
	mux.Handle("POST /api/v1/reports", authMiddleware(http.HandlerFunc(h.HandleSubmitReport)))
}

func (h *Handler) RegisterAdminRoutes(mux *http.ServeMux, adminAuth func(http.Handler) http.Handler) {
	mux.Handle("GET /api/v1/admin/reviews", adminAuth(http.HandlerFunc(h.HandleAdminListReviews)))
	mux.Handle("PATCH /api/v1/admin/reviews/{id}", adminAuth(http.HandlerFunc(h.HandleAdminModerateReview)))
	mux.Handle("GET /api/v1/admin/reports", adminAuth(http.HandlerFunc(h.HandleAdminListReports)))
	mux.Handle("PATCH /api/v1/admin/reports/{id}", adminAuth(http.HandlerFunc(h.HandleAdminUpdateReport)))
	mux.Handle("GET /api/v1/admin/reviews/export", adminAuth(http.HandlerFunc(h.HandleAdminExportCSV)))
}

func (h *Handler) HandleListPublishedReviews(w http.ResponseWriter, r *http.Request) {
	var targetID, orderID *uuid.UUID
	if t := strings.TrimSpace(r.URL.Query().Get("target_id")); t != "" {
		if id, err := uuid.Parse(t); err == nil {
			targetID = &id
		}
	}
	if o := strings.TrimSpace(r.URL.Query().Get("order_id")); o != "" {
		if id, err := uuid.Parse(o); err == nil {
			orderID = &id
		}
	}
	res, err := h.service.ListPublishedReviews(r.Context(), targetID, orderID)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, res)
}

func (h *Handler) HandleSubmitReview(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req CreateReviewInput
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid review payload", "INVALID_PAYLOAD")
		return
	}
	rev, err := h.service.SubmitReview(r.Context(), uid, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "REVIEW_FAILED")
		return
	}
	response.OK(w, rev)
}

func (h *Handler) HandleSubmitReport(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req CreateReportInput
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid report payload", "INVALID_PAYLOAD")
		return
	}
	rep, err := h.service.SubmitReport(r.Context(), uid, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "REPORT_FAILED")
		return
	}
	response.OK(w, rep)
}

func (h *Handler) HandleAdminListReviews(w http.ResponseWriter, r *http.Request) {
	status := strings.TrimSpace(r.URL.Query().Get("status"))
	items, err := h.service.ListAllReviews(r.Context(), status)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	if items == nil {
		items = []*Review{}
	}
	response.OK(w, map[string]interface{}{"items": items})
}

func (h *Handler) HandleAdminModerateReview(w http.ResponseWriter, r *http.Request) {
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid review ID", "INVALID_ID")
		return
	}
	var req ModerateReviewInput
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid moderation payload", "INVALID_PAYLOAD")
		return
	}
	rev, err := h.service.ModerateReview(r.Context(), id, req.Status)
	if err != nil {
		response.BadRequest(w, err.Error(), "MODERATION_FAILED")
		return
	}
	response.OK(w, rev)
}

func (h *Handler) HandleAdminListReports(w http.ResponseWriter, r *http.Request) {
	status := strings.TrimSpace(r.URL.Query().Get("status"))
	items, err := h.service.ListAllReports(r.Context(), status)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	if items == nil {
		items = []*Report{}
	}
	response.OK(w, map[string]interface{}{"items": items})
}

func (h *Handler) HandleAdminUpdateReport(w http.ResponseWriter, r *http.Request) {
	claims, ok := admin.GetAdminClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	adminID, _ := uuid.Parse(claims.AdminID)
	id, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid report ID", "INVALID_ID")
		return
	}
	var req UpdateReportInput
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid report update payload", "INVALID_PAYLOAD")
		return
	}
	rep, err := h.service.UpdateReport(r.Context(), id, adminID, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "REPORT_UPDATE_FAILED")
		return
	}
	response.OK(w, rep)
}

func (h *Handler) HandleAdminExportCSV(w http.ResponseWriter, r *http.Request) {
	reviews, err := h.service.ListAllReviews(r.Context(), "")
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	reports, err := h.service.ListAllReports(r.Context(), "")
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}

	w.Header().Set("Content-Type", "text/csv; charset=utf-8")
	w.Header().Set("Content-Disposition", `attachment; filename="dodo_reviews_reports.csv"`)
	cw := csv.NewWriter(w)
	_ = cw.Write([]string{"RecordType", "ID", "OrderID", "Status", "RatingOrSubject", "CommentOrDescription", "CreatedAt"})
	for _, rev := range reviews {
		oid := ""
		if rev.OrderID != nil {
			oid = rev.OrderID.String()
		}
		_ = cw.Write([]string{"REVIEW", rev.ID.String(), oid, rev.Status, fmt.Sprintf("%d", rev.Rating), rev.Comment, rev.CreatedAt.Format(time.RFC3339)})
	}
	for _, rep := range reports {
		oid := ""
		if rep.OrderID != nil {
			oid = rep.OrderID.String()
		}
		_ = cw.Write([]string{"REPORT", rep.ID.String(), oid, rep.Status, rep.Subject, rep.Description, rep.CreatedAt.Format(time.RFC3339)})
	}
	cw.Flush()
}

// -----------------------------------------------------------------------------
// In-Memory & PostgreSQL Repositories
// -----------------------------------------------------------------------------

type MemoryReviewRepo struct {
	mu              sync.RWMutex
	CompletedOrders map[uuid.UUID]struct {
		CustomerID uuid.UUID
		VendorID   uuid.UUID
	}
	reviews []*Review
	reports []*Report
}

func NewMemoryRepository() *MemoryReviewRepo {
	return &MemoryReviewRepo{
		CompletedOrders: make(map[uuid.UUID]struct {
			CustomerID uuid.UUID
			VendorID   uuid.UUID
		}),
	}
}

func (r *MemoryReviewRepo) VerifyOrderCompletedForCustomer(ctx context.Context, orderID, customerID uuid.UUID) (uuid.UUID, bool, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	o, ok := r.CompletedOrders[orderID]
	if !ok || o.CustomerID != customerID {
		return uuid.Nil, false, nil
	}
	return o.VendorID, true, nil
}

func (r *MemoryReviewRepo) CreateReview(ctx context.Context, rev *Review) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.reviews = append(r.reviews, rev)
	return nil
}

func (r *MemoryReviewRepo) ListPublishedReviews(ctx context.Context, targetID, orderID *uuid.UUID) ([]*Review, float64, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var out []*Review
	var sum int
	for _, rev := range r.reviews {
		if rev.Status != "published" {
			continue
		}
		if targetID != nil && rev.TargetID != *targetID {
			continue
		}
		if orderID != nil && (rev.OrderID == nil || *rev.OrderID != *orderID) {
			continue
		}
		out = append(out, rev)
		sum += rev.Rating
	}
	avg := 0.0
	if len(out) > 0 {
		avg = float64(sum) / float64(len(out))
	}
	return out, avg, nil
}

func (r *MemoryReviewRepo) ListAllReviews(ctx context.Context, status string) ([]*Review, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var out []*Review
	for _, rev := range r.reviews {
		if status == "" || strings.EqualFold(rev.Status, status) {
			out = append(out, rev)
		}
	}
	return out, nil
}

func (r *MemoryReviewRepo) ModerateReview(ctx context.Context, reviewID uuid.UUID, status string) (*Review, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	for _, rev := range r.reviews {
		if rev.ID == reviewID {
			rev.Status = status
			rev.UpdatedAt = time.Now().UTC()
			return rev, nil
		}
	}
	return nil, errors.New("review not found")
}

func (r *MemoryReviewRepo) CreateReport(ctx context.Context, rep *Report) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.reports = append(r.reports, rep)
	return nil
}

func (r *MemoryReviewRepo) ListAllReports(ctx context.Context, status string) ([]*Report, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var out []*Report
	for _, rep := range r.reports {
		if status == "" || strings.EqualFold(rep.Status, status) {
			out = append(out, rep)
		}
	}
	return out, nil
}

func (r *MemoryReviewRepo) UpdateReport(ctx context.Context, reportID, adminID uuid.UUID, status, notes string) (*Report, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	for _, rep := range r.reports {
		if rep.ID == reportID {
			rep.Status = status
			rep.ResolutionNotes = notes
			rep.ResolvedBy = &adminID
			now := time.Now().UTC()
			rep.ResolvedAt = &now
			rep.UpdatedAt = now
			return rep, nil
		}
	}
	return nil, errors.New("report not found")
}

type pgReviewRepo struct {
	db *sql.DB
}

func NewPostgresRepository(db *sql.DB) Repository {
	return &pgReviewRepo{db: db}
}

func (r *pgReviewRepo) VerifyOrderCompletedForCustomer(ctx context.Context, orderID, customerID uuid.UUID) (uuid.UUID, bool, error) {
	var vendorID uuid.UUID
	var status string
	err := r.db.QueryRowContext(ctx, `
		SELECT vendor_id, status FROM public.orders WHERE id = $1 AND customer_id = $2
	`, orderID, customerID).Scan(&vendorID, &status)
	if errors.Is(err, sql.ErrNoRows) {
		return uuid.Nil, false, nil
	}
	if err != nil {
		return uuid.Nil, false, err
	}
	return vendorID, strings.EqualFold(status, "completed"), nil
}

func (r *pgReviewRepo) CreateReview(ctx context.Context, rev *Review) error {
	_, err := r.db.ExecContext(ctx, `
		INSERT INTO public.platform_reviews (id, order_id, author_id, target_id, rating, comment, status, created_at, updated_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
	`, rev.ID, rev.OrderID, rev.AuthorID, rev.TargetID, rev.Rating, rev.Comment, rev.Status, rev.CreatedAt, rev.UpdatedAt)
	return err
}

func (r *pgReviewRepo) ListPublishedReviews(ctx context.Context, targetID, orderID *uuid.UUID) ([]*Review, float64, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT r.id, r.order_id, r.author_id, COALESCE(u.full_name, ''), r.target_id, COALESCE(t.full_name, ''),
		       r.rating, COALESCE(r.comment, ''), r.status, r.created_at, r.updated_at
		FROM public.platform_reviews r
		LEFT JOIN public.app_users u ON u.id = r.author_id
		LEFT JOIN public.app_users t ON t.id = r.target_id
		WHERE r.status = 'published'
		  AND ($1::uuid IS NULL OR r.target_id = $1)
		  AND ($2::uuid IS NULL OR r.order_id = $2)
		ORDER BY r.created_at DESC
	`, targetID, orderID)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()
	var list []*Review
	var sum int
	for rows.Next() {
		rev := &Review{}
		if err := rows.Scan(&rev.ID, &rev.OrderID, &rev.AuthorID, &rev.AuthorName, &rev.TargetID, &rev.TargetName, &rev.Rating, &rev.Comment, &rev.Status, &rev.CreatedAt, &rev.UpdatedAt); err != nil {
			return nil, 0, err
		}
		list = append(list, rev)
		sum += rev.Rating
	}
	avg := 0.0
	if len(list) > 0 {
		avg = float64(sum) / float64(len(list))
	}
	return list, avg, nil
}

func (r *pgReviewRepo) ListAllReviews(ctx context.Context, status string) ([]*Review, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT r.id, r.order_id, r.author_id, COALESCE(u.full_name, ''), r.target_id, COALESCE(t.full_name, ''),
		       r.rating, COALESCE(r.comment, ''), r.status, r.created_at, r.updated_at
		FROM public.platform_reviews r
		LEFT JOIN public.app_users u ON u.id = r.author_id
		LEFT JOIN public.app_users t ON t.id = r.target_id
		WHERE ($1 = '' OR r.status = $1)
		ORDER BY r.created_at DESC
	`, status)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var list []*Review
	for rows.Next() {
		rev := &Review{}
		if err := rows.Scan(&rev.ID, &rev.OrderID, &rev.AuthorID, &rev.AuthorName, &rev.TargetID, &rev.TargetName, &rev.Rating, &rev.Comment, &rev.Status, &rev.CreatedAt, &rev.UpdatedAt); err != nil {
			return nil, err
		}
		list = append(list, rev)
	}
	return list, nil
}

func (r *pgReviewRepo) ModerateReview(ctx context.Context, reviewID uuid.UUID, status string) (*Review, error) {
	_, err := r.db.ExecContext(ctx, `
		UPDATE public.platform_reviews SET status = $2, updated_at = pg_catalog.now() WHERE id = $1
	`, reviewID, status)
	if err != nil {
		return nil, err
	}
	var rev Review
	err = r.db.QueryRowContext(ctx, `
		SELECT id, order_id, author_id, target_id, rating, COALESCE(comment, ''), status, created_at, updated_at
		FROM public.platform_reviews WHERE id = $1
	`, reviewID).Scan(&rev.ID, &rev.OrderID, &rev.AuthorID, &rev.TargetID, &rev.Rating, &rev.Comment, &rev.Status, &rev.CreatedAt, &rev.UpdatedAt)
	return &rev, err
}

func (r *pgReviewRepo) CreateReport(ctx context.Context, rep *Report) error {
	_, err := r.db.ExecContext(ctx, `
		INSERT INTO public.platform_complaints (id, complainant_id, order_id, subject, description, status, created_at, updated_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
	`, rep.ID, rep.ComplainantID, rep.OrderID, rep.Subject, rep.Description, rep.Status, rep.CreatedAt, rep.UpdatedAt)
	return err
}

func (r *pgReviewRepo) ListAllReports(ctx context.Context, status string) ([]*Report, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT c.id, c.complainant_id, COALESCE(u.full_name, ''), c.order_id, c.subject, c.description,
		       c.status, COALESCE(c.resolution_notes, ''), c.resolved_by, c.resolved_at, c.created_at, c.updated_at
		FROM public.platform_complaints c
		LEFT JOIN public.app_users u ON u.id = c.complainant_id
		WHERE ($1 = '' OR c.status = $1)
		ORDER BY c.created_at DESC
	`, status)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var list []*Report
	for rows.Next() {
		rep := &Report{}
		if err := rows.Scan(&rep.ID, &rep.ComplainantID, &rep.ComplainantName, &rep.OrderID, &rep.Subject, &rep.Description, &rep.Status, &rep.ResolutionNotes, &rep.ResolvedBy, &rep.ResolvedAt, &rep.CreatedAt, &rep.UpdatedAt); err != nil {
			return nil, err
		}
		list = append(list, rep)
	}
	return list, nil
}

func (r *pgReviewRepo) UpdateReport(ctx context.Context, reportID, adminID uuid.UUID, status, notes string) (*Report, error) {
	_, err := r.db.ExecContext(ctx, `
		UPDATE public.platform_complaints
		SET status = $2,
		    resolution_notes = $3,
		    resolved_by = $4,
		    resolved_at = CASE WHEN $2 IN ('resolved', 'dismissed') THEN pg_catalog.now() ELSE resolved_at END,
		    updated_at = pg_catalog.now()
		WHERE id = $1
	`, reportID, status, notes, adminID)
	if err != nil {
		return nil, err
	}
	var rep Report
	err = r.db.QueryRowContext(ctx, `
		SELECT id, complainant_id, order_id, subject, description, status, COALESCE(resolution_notes, ''), resolved_by, resolved_at, created_at, updated_at
		FROM public.platform_complaints WHERE id = $1
	`, reportID).Scan(&rep.ID, &rep.ComplainantID, &rep.OrderID, &rep.Subject, &rep.Description, &rep.Status, &rep.ResolutionNotes, &rep.ResolvedBy, &rep.ResolvedAt, &rep.CreatedAt, &rep.UpdatedAt)
	return &rep, err
}

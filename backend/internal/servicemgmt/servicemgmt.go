package servicemgmt

import (
	"context"
	"net/http"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/pkg/response"
	"github.com/google/uuid"
)

type Service interface {
	ListMainServices(ctx context.Context) ([]*models.ServiceCategory, error)
	ListCategoryTree(ctx context.Context, parentID *uuid.UUID) ([]*models.ServiceCategory, error)
	GetCategory(ctx context.Context, id uuid.UUID) (*models.ServiceCategory, error)
	ListListingsByCategory(ctx context.Context, categoryID uuid.UUID) ([]*models.ProductListing, error)
}

type serviceMgmt struct {
	store database.Store
}

func NewService(store database.Store) Service {
	return &serviceMgmt{store: store}
}

func (s *serviceMgmt) ListMainServices(ctx context.Context) ([]*models.ServiceCategory, error) {
	return s.store.Vendor().ListAvailableMainServices(ctx)
}

func (s *serviceMgmt) ListCategoryTree(ctx context.Context, parentID *uuid.UUID) ([]*models.ServiceCategory, error) {
	all, err := s.store.Admin().ListCategories(ctx)
	if err != nil {
		return nil, err
	}

	var filtered []*models.ServiceCategory
	for _, c := range all {
		if !c.IsActive {
			continue
		}
		if parentID == nil {
			if c.ParentID == nil {
				filtered = append(filtered, c)
			}
		} else {
			if c.ParentID != nil && *c.ParentID == *parentID {
				filtered = append(filtered, c)
			}
		}
	}
	return filtered, nil
}

func (s *serviceMgmt) GetCategory(ctx context.Context, id uuid.UUID) (*models.ServiceCategory, error) {
	all, err := s.store.Admin().ListCategories(ctx)
	if err != nil {
		return nil, err
	}
	for _, c := range all {
		if c.ID == id {
			return c, nil
		}
	}
	return nil, database.ErrNotFound
}

func (s *serviceMgmt) ListListingsByCategory(ctx context.Context, categoryID uuid.UUID) ([]*models.ProductListing, error) {
	all, _, err := s.store.Admin().ListListings(ctx, "approved", 100, 0)
	if err != nil {
		return nil, err
	}
	var filtered []*models.ProductListing
	for _, l := range all {
		if l.CategoryID == categoryID && l.IsActive {
			filtered = append(filtered, l)
		}
	}
	return filtered, nil
}

type Handler struct {
	service Service
}

func NewHandler(service Service) *Handler {
	return &Handler{service: service}
}

func (h *Handler) RegisterRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/services/categories", h.HandleListCategories)
	mux.HandleFunc("GET /api/v1/catalog/services", h.HandleListServices)
	mux.HandleFunc("GET /api/v1/catalog/categories", h.HandleListCategoryTree)
	mux.HandleFunc("GET /api/v1/catalog/categories/{id}", h.HandleGetCategory)
	mux.HandleFunc("GET /api/v1/catalog/categories/{id}/listings", h.HandleListCategoryListings)
}

func (h *Handler) HandleListCategories(w http.ResponseWriter, r *http.Request) {
	cats, err := h.service.ListMainServices(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, cats)
}

func (h *Handler) HandleListServices(w http.ResponseWriter, r *http.Request) {
	services, err := h.service.ListMainServices(r.Context())
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, services)
}

func (h *Handler) HandleListCategoryTree(w http.ResponseWriter, r *http.Request) {
	pIDStr := r.URL.Query().Get("parent_id")
	var parentID *uuid.UUID
	if pIDStr != "" {
		parsed, err := uuid.Parse(pIDStr)
		if err == nil {
			parentID = &parsed
		}
	}
	tree, err := h.service.ListCategoryTree(r.Context(), parentID)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, tree)
}

func (h *Handler) HandleGetCategory(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "INVALID_ID", "Invalid category ID")
		return
	}
	cat, err := h.service.GetCategory(r.Context(), id)
	if err != nil {
		response.NotFound(w, "Category not found")
		return
	}
	response.OK(w, cat)
}

func (h *Handler) HandleListCategoryListings(w http.ResponseWriter, r *http.Request) {
	idStr := r.PathValue("id")
	id, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(w, "INVALID_ID", "Invalid category ID")
		return
	}
	listings, err := h.service.ListListingsByCategory(r.Context(), id)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, listings)
}

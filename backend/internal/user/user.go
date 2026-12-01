package user

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/pkg/response"
	"github.com/google/uuid"
)

type CreateAddressRequest struct {
	Label       string   `json:"label"`
	FullAddress string   `json:"full_address"`
	Landmark    string   `json:"landmark,omitempty"`
	City        string   `json:"city"`
	PostalCode  string   `json:"postal_code"`
	Latitude    *float64 `json:"latitude,omitempty"`
	Longitude   *float64 `json:"longitude,omitempty"`
	IsDefault   bool     `json:"is_default"`
}

type UpdateAddressRequest struct {
	Label       string   `json:"label"`
	FullAddress string   `json:"full_address"`
	Landmark    string   `json:"landmark,omitempty"`
	City        string   `json:"city"`
	PostalCode  string   `json:"postal_code"`
	Latitude    *float64 `json:"latitude,omitempty"`
	Longitude   *float64 `json:"longitude,omitempty"`
	IsDefault   bool     `json:"is_default"`
}

// Service defines User business logic.
type Service interface {
	GetProfile(ctx context.Context, userID uuid.UUID) (*models.User, error)
	UpdateProfile(ctx context.Context, userID uuid.UUID, fullName string) (*models.User, error)

	// Customer Saved Addresses
	ListAddresses(ctx context.Context, userID uuid.UUID) ([]*models.CustomerAddress, error)
	GetAddress(ctx context.Context, userID, addressID uuid.UUID) (*models.CustomerAddress, error)
	CreateAddress(ctx context.Context, userID uuid.UUID, req *CreateAddressRequest) (*models.CustomerAddress, error)
	UpdateAddress(ctx context.Context, userID, addressID uuid.UUID, req *UpdateAddressRequest) (*models.CustomerAddress, error)
	DeleteAddress(ctx context.Context, userID, addressID uuid.UUID) error
	SetDefaultAddress(ctx context.Context, userID, addressID uuid.UUID) error
}

type userService struct {
	store database.Store
}

// NewService creates a new User Service.
func NewService(store database.Store) Service {
	return &userService{store: store}
}

func (s *userService) GetProfile(ctx context.Context, userID uuid.UUID) (*models.User, error) {
	return s.store.Users().FindByID(ctx, userID)
}

func (s *userService) UpdateProfile(ctx context.Context, userID uuid.UUID, fullName string) (*models.User, error) {
	u, err := s.store.Users().FindByID(ctx, userID)
	if err != nil {
		return nil, err
	}
	u.FullName = fullName
	if err := s.store.Users().Update(ctx, u); err != nil {
		return nil, err
	}
	return u, nil
}

func (s *userService) ListAddresses(ctx context.Context, userID uuid.UUID) ([]*models.CustomerAddress, error) {
	return s.store.Users().ListCustomerAddresses(ctx, userID)
}

func (s *userService) GetAddress(ctx context.Context, userID, addressID uuid.UUID) (*models.CustomerAddress, error) {
	return s.store.Users().GetCustomerAddress(ctx, userID, addressID)
}

func (s *userService) CreateAddress(ctx context.Context, userID uuid.UUID, req *CreateAddressRequest) (*models.CustomerAddress, error) {
	if strings.TrimSpace(req.FullAddress) == "" {
		return nil, errors.New("full_address is required")
	}
	label := strings.TrimSpace(req.Label)
	if label == "" {
		label = "Home"
	}
	city := strings.TrimSpace(req.City)
	if city == "" {
		city = "Hyderabad"
	}
	addr := &models.CustomerAddress{
		ID:          uuid.New(),
		UserID:      userID,
		Label:       label,
		FullAddress: req.FullAddress,
		Landmark:    req.Landmark,
		City:        city,
		PostalCode:  req.PostalCode,
		Latitude:    req.Latitude,
		Longitude:   req.Longitude,
		IsDefault:   req.IsDefault,
	}
	if err := s.store.Users().CreateCustomerAddress(ctx, addr); err != nil {
		return nil, err
	}
	return addr, nil
}

func (s *userService) UpdateAddress(ctx context.Context, userID, addressID uuid.UUID, req *UpdateAddressRequest) (*models.CustomerAddress, error) {
	addr, err := s.store.Users().GetCustomerAddress(ctx, userID, addressID)
	if err != nil {
		return nil, err
	}
	if strings.TrimSpace(req.FullAddress) != "" {
		addr.FullAddress = req.FullAddress
	}
	if strings.TrimSpace(req.Label) != "" {
		addr.Label = req.Label
	}
	if strings.TrimSpace(req.City) != "" {
		addr.City = req.City
	}
	if strings.TrimSpace(req.PostalCode) != "" {
		addr.PostalCode = req.PostalCode
	}
	addr.Landmark = req.Landmark
	if req.Latitude != nil {
		addr.Latitude = req.Latitude
	}
	if req.Longitude != nil {
		addr.Longitude = req.Longitude
	}
	addr.IsDefault = req.IsDefault

	if err := s.store.Users().UpdateCustomerAddress(ctx, addr); err != nil {
		return nil, err
	}
	return addr, nil
}

func (s *userService) DeleteAddress(ctx context.Context, userID, addressID uuid.UUID) error {
	return s.store.Users().DeleteCustomerAddress(ctx, userID, addressID)
}

func (s *userService) SetDefaultAddress(ctx context.Context, userID, addressID uuid.UUID) error {
	return s.store.Users().SetDefaultCustomerAddress(ctx, userID, addressID)
}

// Handler provides HTTP endpoints for User Service.
type Handler struct {
	service Service
}

// NewHandler creates a User HTTP handler.
func NewHandler(service Service) *Handler {
	return &Handler{service: service}
}

// RegisterRoutes registers User routes onto the servemux.
func (h *Handler) RegisterRoutes(mux *http.ServeMux, authMiddleware func(http.Handler) http.Handler) {
	mux.Handle("GET /api/v1/users/profile", authMiddleware(http.HandlerFunc(h.HandleGetProfile)))

	// Customer Addresses Book
	mux.Handle("GET /api/v1/customer/addresses", authMiddleware(http.HandlerFunc(h.HandleListAddresses)))
	mux.Handle("POST /api/v1/customer/addresses", authMiddleware(http.HandlerFunc(h.HandleCreateAddress)))
	mux.Handle("PUT /api/v1/customer/addresses/{id}", authMiddleware(http.HandlerFunc(h.HandleUpdateAddress)))
	mux.Handle("DELETE /api/v1/customer/addresses/{id}", authMiddleware(http.HandlerFunc(h.HandleDeleteAddress)))
	mux.Handle("PUT /api/v1/customer/addresses/{id}/default", authMiddleware(http.HandlerFunc(h.HandleSetDefaultAddress)))
}

func (h *Handler) HandleGetProfile(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	profile, err := h.service.GetProfile(r.Context(), uid)
	if err != nil {
		response.NotFound(w, "Profile not found")
		return
	}
	response.OK(w, profile)
}

func (h *Handler) HandleListAddresses(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	list, err := h.service.ListAddresses(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	if list == nil {
		list = []*models.CustomerAddress{}
	}
	response.OK(w, map[string]interface{}{"items": list})
}

func (h *Handler) HandleCreateAddress(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req CreateAddressRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid address payload", "INVALID_PAYLOAD")
		return
	}
	addr, err := h.service.CreateAddress(r.Context(), uid, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "CREATE_FAILED")
		return
	}
	response.OK(w, addr)
}

func (h *Handler) HandleUpdateAddress(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	addrID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid address ID", "INVALID_ADDRESS_ID")
		return
	}
	var req UpdateAddressRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid address payload", "INVALID_PAYLOAD")
		return
	}
	addr, err := h.service.UpdateAddress(r.Context(), uid, addrID, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "UPDATE_FAILED")
		return
	}
	response.OK(w, addr)
}

func (h *Handler) HandleDeleteAddress(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	addrID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid address ID", "INVALID_ADDRESS_ID")
		return
	}
	if err := h.service.DeleteAddress(r.Context(), uid, addrID); err != nil {
		response.BadRequest(w, err.Error(), "DELETE_FAILED")
		return
	}
	response.OK(w, map[string]string{"message": "Address deleted successfully"})
}

func (h *Handler) HandleSetDefaultAddress(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	addrID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid address ID", "INVALID_ADDRESS_ID")
		return
	}
	if err := h.service.SetDefaultAddress(r.Context(), uid, addrID); err != nil {
		response.BadRequest(w, err.Error(), "DEFAULT_FAILED")
		return
	}
	response.OK(w, map[string]string{"message": "Default address updated successfully"})
}


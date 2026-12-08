package user

import (
	"context"
	"encoding/json"
	"errors"
	"math"
	"net/http"
	"strings"
	"unicode/utf8"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/pkg/response"
	"github.com/google/uuid"
)

type CreateAddressRequest struct {
	Label        string   `json:"label"`
	FullAddress  string   `json:"full_address"`
	AddressLine1 string   `json:"address_line1,omitempty"`
	AddressLine2 string   `json:"address_line2,omitempty"`
	Landmark     string   `json:"landmark,omitempty"`
	City         string   `json:"city"`
	State        string   `json:"state,omitempty"`
	PostalCode   string   `json:"postal_code"`
	Latitude     *float64 `json:"latitude,omitempty"`
	Longitude    *float64 `json:"longitude,omitempty"`
	IsDefault    bool     `json:"is_default"`
}

type UpdateAddressRequest struct {
	Label        string   `json:"label"`
	FullAddress  string   `json:"full_address"`
	AddressLine1 string   `json:"address_line1,omitempty"`
	AddressLine2 string   `json:"address_line2,omitempty"`
	Landmark     string   `json:"landmark,omitempty"`
	City         string   `json:"city"`
	State        string   `json:"state,omitempty"`
	PostalCode   string   `json:"postal_code"`
	Latitude     *float64 `json:"latitude,omitempty"`
	Longitude    *float64 `json:"longitude,omitempty"`
	IsDefault    bool     `json:"is_default"`
}

type UpdateProfileRequest struct {
	FullName string `json:"full_name"`
}

func resolveFullAddress(fullAddress, line1, line2, city, state, postal string) string {
	if trimmed := strings.TrimSpace(fullAddress); trimmed != "" {
		return trimmed
	}
	parts := make([]string, 0, 5)
	for _, p := range []string{line1, line2, city, state, postal} {
		if t := strings.TrimSpace(p); t != "" {
			parts = append(parts, t)
		}
	}
	return strings.Join(parts, ", ")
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
	trimmed := strings.TrimSpace(fullName)
	if trimmed == "" {
		return nil, errors.New("full_name is required")
	}
	u, err := s.store.Users().FindByID(ctx, userID)
	if err != nil {
		return nil, err
	}
	u.FullName = trimmed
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

func validateAddressFields(label, city, postalCode string, lat, lon *float64) error {
	if utf8.RuneCountInString(label) > 32 {
		return errors.New("label must not exceed 32 characters")
	}
	if utf8.RuneCountInString(city) > 64 {
		return errors.New("city must not exceed 64 characters")
	}
	if utf8.RuneCountInString(postalCode) > 16 {
		return errors.New("postal_code must not exceed 16 characters")
	}
	if lat != nil && (math.IsNaN(*lat) || math.IsInf(*lat, 0) || *lat < -90 || *lat > 90) {
		return errors.New("latitude must be between -90 and 90")
	}
	if lon != nil && (math.IsNaN(*lon) || math.IsInf(*lon, 0) || *lon < -180 || *lon > 180) {
		return errors.New("longitude must be between -180 and 180")
	}
	return nil
}

func (s *userService) CreateAddress(ctx context.Context, userID uuid.UUID, req *CreateAddressRequest) (*models.CustomerAddress, error) {
	city := strings.TrimSpace(req.City)
	if city == "" {
		return nil, errors.New("city is required")
	}
	postalCode := strings.TrimSpace(req.PostalCode)
	if postalCode == "" {
		return nil, errors.New("postal_code is required")
	}
	fullAddress := resolveFullAddress(req.FullAddress, req.AddressLine1, req.AddressLine2, city, req.State, postalCode)
	if fullAddress == "" {
		return nil, errors.New("full_address or address_line1 is required")
	}
	label := strings.TrimSpace(req.Label)
	if label == "" {
		label = "Home"
	}
	if err := validateAddressFields(label, city, postalCode, req.Latitude, req.Longitude); err != nil {
		return nil, err
	}
	landmark := strings.TrimSpace(req.Landmark)
	if landmark == "" {
		landmark = strings.TrimSpace(req.AddressLine2)
	}
	addr := &models.CustomerAddress{
		ID:          uuid.New(),
		UserID:      userID,
		Label:       label,
		FullAddress: fullAddress,
		Landmark:    landmark,
		City:        city,
		PostalCode:  postalCode,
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
	if c := strings.TrimSpace(req.City); c != "" {
		addr.City = c
	}
	if l := strings.TrimSpace(req.Label); l != "" {
		addr.Label = l
	}
	if p := strings.TrimSpace(req.PostalCode); p != "" {
		addr.PostalCode = p
	}
	resolvedFull := resolveFullAddress(req.FullAddress, req.AddressLine1, req.AddressLine2, addr.City, req.State, addr.PostalCode)
	if resolvedFull != "" {
		addr.FullAddress = resolvedFull
	}
	if lm := strings.TrimSpace(req.Landmark); lm != "" {
		addr.Landmark = lm
	} else if l2 := strings.TrimSpace(req.AddressLine2); l2 != "" {
		addr.Landmark = l2
	}
	if req.Latitude != nil {
		addr.Latitude = req.Latitude
	}
	if req.Longitude != nil {
		addr.Longitude = req.Longitude
	}
	if err := validateAddressFields(addr.Label, addr.City, addr.PostalCode, addr.Latitude, addr.Longitude); err != nil {
		return nil, err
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
	mux.Handle("PUT /api/v1/users/profile", authMiddleware(http.HandlerFunc(h.HandleUpdateProfile)))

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

func (h *Handler) HandleUpdateProfile(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, err := uuid.Parse(claims.UserID)
	if err != nil {
		response.Unauthorized(w, "Invalid user token")
		return
	}
	var req UpdateProfileRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid profile payload", "INVALID_PAYLOAD")
		return
	}
	updated, err := h.service.UpdateProfile(r.Context(), uid, req.FullName)
	if err != nil {
		response.BadRequest(w, err.Error(), "UPDATE_FAILED")
		return
	}
	response.OK(w, updated)
}

func parseUserClaimUUID(r *http.Request) (uuid.UUID, bool) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		return uuid.Nil, false
	}
	uid, err := uuid.Parse(claims.UserID)
	if err != nil || uid == uuid.Nil {
		return uuid.Nil, false
	}
	return uid, true
}

func (h *Handler) HandleListAddresses(w http.ResponseWriter, r *http.Request) {
	uid, ok := parseUserClaimUUID(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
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
	uid, ok := parseUserClaimUUID(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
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
	uid, ok := parseUserClaimUUID(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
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
		if errors.Is(err, database.ErrNotFound) {
			response.NotFound(w, "Address not found")
			return
		}
		response.BadRequest(w, err.Error(), "UPDATE_FAILED")
		return
	}
	response.OK(w, addr)
}

func (h *Handler) HandleDeleteAddress(w http.ResponseWriter, r *http.Request) {
	uid, ok := parseUserClaimUUID(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	addrID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid address ID", "INVALID_ADDRESS_ID")
		return
	}
	if err := h.service.DeleteAddress(r.Context(), uid, addrID); err != nil {
		if errors.Is(err, database.ErrNotFound) {
			response.NotFound(w, "Address not found")
			return
		}
		response.BadRequest(w, err.Error(), "DELETE_FAILED")
		return
	}
	response.OK(w, map[string]string{"message": "Address deleted successfully"})
}

func (h *Handler) HandleSetDefaultAddress(w http.ResponseWriter, r *http.Request) {
	uid, ok := parseUserClaimUUID(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	addrID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid address ID", "INVALID_ADDRESS_ID")
		return
	}
	if err := h.service.SetDefaultAddress(r.Context(), uid, addrID); err != nil {
		if errors.Is(err, database.ErrNotFound) {
			response.NotFound(w, "Address not found")
			return
		}
		response.BadRequest(w, err.Error(), "DEFAULT_FAILED")
		return
	}
	response.OK(w, map[string]string{"message": "Default address updated successfully"})
}


package admin

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"dodo-universe-backend/internal/models"
	"github.com/golang-jwt/jwt/v5"
	"github.com/google/uuid"
)

func TestAdminAuthenticateRejectsUserJWT(t *testing.T) {
	secret := "shared-secret-key-at-least-32-bytes-long!"

	// Craft a valid customer/user JWT signed with the SAME secret
	userClaims := &models.UserClaims{
		UserID:   uuid.New().String(),
		Phone:    "+919876543210",
		FullName: "Regular Customer",
		Role:     models.RoleUser,
		RegisteredClaims: jwt.RegisteredClaims{
			Subject:   uuid.New().String(),
			Issuer:    "dodo-universe-backend",
			IssuedAt:  jwt.NewNumericDate(time.Now().UTC()),
			ExpiresAt: jwt.NewNumericDate(time.Now().UTC().Add(time.Hour)),
		},
	}
	userToken, err := jwt.NewWithClaims(jwt.SigningMethodHS256, userClaims).SignedString([]byte(secret))
	if err != nil {
		t.Fatalf("failed to sign user token: %v", err)
	}

	called := false
	protected := Authenticate(secret)(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		called = true
		w.WriteHeader(http.StatusOK)
	}))

	req := httptest.NewRequest(http.MethodGet, "/api/v1/admin/dashboard/metrics", nil)
	req.Header.Set("Authorization", "Bearer "+userToken)
	rr := httptest.NewRecorder()
	protected.ServeHTTP(rr, req)

	if called {
		t.Fatal("expected admin middleware to reject user JWT, but handler was called")
	}
	if rr.Code != http.StatusUnauthorized && rr.Code != http.StatusForbidden {
		t.Fatalf("expected 401 or 403 for user JWT on admin route, got %d", rr.Code)
	}
}

func TestAdminAuthenticateAcceptsValidAdminJWT(t *testing.T) {
	secret := "shared-secret-key-at-least-32-bytes-long!"

	adminClaims := &models.AdminClaims{
		AdminID:  uuid.New().String(),
		Email:    "admin@dodouniverse.com",
		FullName: "Super Admin",
		Role:     models.AdminRoleSuper,
		RegisteredClaims: jwt.RegisteredClaims{
			Subject:   uuid.New().String(),
			Issuer:    "dodo-universe-admin-backend",
			IssuedAt:  jwt.NewNumericDate(time.Now().UTC()),
			ExpiresAt: jwt.NewNumericDate(time.Now().UTC().Add(time.Hour)),
		},
	}
	adminToken, err := jwt.NewWithClaims(jwt.SigningMethodHS256, adminClaims).SignedString([]byte(secret))
	if err != nil {
		t.Fatalf("failed to sign admin token: %v", err)
	}

	called := false
	protected := Authenticate(secret)(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		called = true
		claims, ok := GetAdminClaims(r)
		if !ok || claims.Role != models.AdminRoleSuper {
			t.Errorf("expected super_admin claims in context")
		}
		w.WriteHeader(http.StatusOK)
	}))

	req := httptest.NewRequest(http.MethodGet, "/api/v1/admin/dashboard/metrics", nil)
	req.Header.Set("Authorization", "Bearer "+adminToken)
	rr := httptest.NewRecorder()
	protected.ServeHTTP(rr, req)

	if !called || rr.Code != http.StatusOK {
		t.Fatalf("expected 200 OK for valid admin JWT, got %d (called=%v)", rr.Code, called)
	}
}

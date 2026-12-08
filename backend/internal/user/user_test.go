package user

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"dodo-universe-backend/internal/auth"
	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
)

func setupUserTestMux(t *testing.T) (*http.ServeMux, database.Store, string, uuid.UUID) {
	t.Helper()
	store := database.NewMemoryStore()
	uid := uuid.New()
	email := "user@example.com"
	u := &models.User{
		ID:       uid,
		FullName: "Original Name",
		Email:    &email,
		Phone:    "+919876543210",
		Role:     models.RoleCustomer,
	}
	if err := store.Users().Create(context.Background(), u); err != nil {
		t.Fatalf("failed to seed user: %v", err)
	}

	tm := auth.NewTokenManager("test-secret-32-chars-minimum-len", 60, 7)
	token, err := tm.GenerateAccessToken(u)
	if err != nil {
		t.Fatalf("failed to generate token: %v", err)
	}

	mux := http.NewServeMux()
	NewHandler(NewService(store)).RegisterRoutes(mux, middleware.Authenticate("test-secret-32-chars-minimum-len"))
	return mux, store, token, uid
}

func TestAddressBookLifecycle_NoHardcodedCityFallback(t *testing.T) {
	mux, _, token, _ := setupUserTestMux(t)

	// 1. Missing city must fail (no Hyderabad fallback)
	missingCityBody := []byte(`{"label":"Home","address_line1":"12 MG Road","postal_code":"560001"}`)
	req := httptest.NewRequest(http.MethodPost, "/api/v1/customer/addresses", bytes.NewReader(missingCityBody))
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when city is missing, got %d: %s", rec.Code, rec.Body.String())
	}

	// 2. Create address using address_line1 + city + postal_code (without explicit full_address)
	createBody := []byte(`{"label":"Site A","address_line1":"12 MG Road","address_line2":"Near Metro","city":"Bengaluru","state":"Karnataka","postal_code":"560001","is_default":true}`)
	req = httptest.NewRequest(http.MethodPost, "/api/v1/customer/addresses", bytes.NewReader(createBody))
	req.Header.Set("Authorization", "Bearer "+token)
	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 creating address, got %d: %s", rec.Code, rec.Body.String())
	}

	var createResp struct {
		Success bool                   `json:"success"`
		Data    models.CustomerAddress `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &createResp); err != nil {
		t.Fatalf("decode create resp: %v", err)
	}
	if createResp.Data.FullAddress == "" || createResp.Data.City != "Bengaluru" {
		t.Fatalf("unexpected created address: %+v", createResp.Data)
	}
	addrID := createResp.Data.ID.String()

	// 3. Update address
	updateBody := []byte(`{"label":"Site B","address_line1":"44 Residency Rd","city":"Mysuru","postal_code":"570001","is_default":true}`)
	req = httptest.NewRequest(http.MethodPut, "/api/v1/customer/addresses/"+addrID, bytes.NewReader(updateBody))
	req.Header.Set("Authorization", "Bearer "+token)
	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 updating address, got %d: %s", rec.Code, rec.Body.String())
	}

	// 4. Set default
	req = httptest.NewRequest(http.MethodPut, "/api/v1/customer/addresses/"+addrID+"/default", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 setting default, got %d: %s", rec.Code, rec.Body.String())
	}

	// 5. Delete address
	req = httptest.NewRequest(http.MethodDelete, "/api/v1/customer/addresses/"+addrID, nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 deleting address, got %d: %s", rec.Code, rec.Body.String())
	}
}

func TestUpdateProfile_AuthenticatedOnly(t *testing.T) {
	mux, store, token, uid := setupUserTestMux(t)

	// 1. Unauthenticated must fail
	req := httptest.NewRequest(http.MethodPut, "/api/v1/users/profile", bytes.NewReader([]byte(`{"full_name":"Hacker"}`)))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 unauthenticated, got %d", rec.Code)
	}

	// 2. Empty full_name rejected
	req = httptest.NewRequest(http.MethodPut, "/api/v1/users/profile", bytes.NewReader([]byte(`{"full_name":"   "}`)))
	req.Header.Set("Authorization", "Bearer "+token)
	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 on blank full_name, got %d", rec.Code)
	}

	// 3. Valid update updates own profile
	req = httptest.NewRequest(http.MethodPut, "/api/v1/users/profile", bytes.NewReader([]byte(`{"full_name":"Yamini Updated"}`)))
	req.Header.Set("Authorization", "Bearer "+token)
	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on valid profile update, got %d: %s", rec.Code, rec.Body.String())
	}

	updated, err := store.Users().FindByID(context.Background(), uid)
	if err != nil || updated.FullName != "Yamini Updated" {
		t.Fatalf("expected updated name in store, got %+v (err=%v)", updated, err)
	}
}

func TestAddressBookOwnershipIsolationAndDefaults(t *testing.T) {
	mux, store, tokenA, _ := setupUserTestMux(t)

	// Create a second distinct customer (Customer B) on the same store.
	uidB := uuid.New()
	emailB := "customer_b@example.com"
	userB := &models.User{
		ID:       uidB,
		FullName: "Customer B",
		Email:    &emailB,
		Phone:    "+919876500002",
		Role:     models.RoleCustomer,
	}
	if err := store.Users().Create(context.Background(), userB); err != nil {
		t.Fatalf("failed to seed user B: %v", err)
	}
	tm := auth.NewTokenManager("test-secret-32-chars-minimum-len", 60, 7)
	tokenB, err := tm.GenerateAccessToken(userB)
	if err != nil {
		t.Fatalf("failed to generate token B: %v", err)
	}

	// Customer A adds Home (default) then Work (also default -> Home must unset).
	homeReq := httptest.NewRequest(http.MethodPost, "/api/v1/customer/addresses", bytes.NewReader([]byte(
		`{"label":"Home","full_address":"Plot 12, Madhapur, Hyderabad, 500081","city":"Hyderabad","postal_code":"500081","is_default":true}`,
	)))
	homeReq.Header.Set("Authorization", "Bearer "+tokenA)
	homeRec := httptest.NewRecorder()
	mux.ServeHTTP(homeRec, homeReq)
	if homeRec.Code != http.StatusOK {
		t.Fatalf("expected 200 creating Home, got %d: %s", homeRec.Code, homeRec.Body.String())
	}
	var homeWrap struct {
		Data models.CustomerAddress `json:"data"`
	}
	_ = json.Unmarshal(homeRec.Body.Bytes(), &homeWrap)
	homeID := homeWrap.Data.ID.String()

	workReq := httptest.NewRequest(http.MethodPost, "/api/v1/customer/addresses", bytes.NewReader([]byte(
		`{"label":"Work","full_address":"Suite 5, HITEC City, Hyderabad, 500081","city":"Hyderabad","postal_code":"500081","is_default":true}`,
	)))
	workReq.Header.Set("Authorization", "Bearer "+tokenA)
	workRec := httptest.NewRecorder()
	mux.ServeHTTP(workRec, workReq)
	if workRec.Code != http.StatusOK {
		t.Fatalf("expected 200 creating Work, got %d: %s", workRec.Code, workRec.Body.String())
	}

	// Customer A lists: Work should be first & default, Home non-default.
	listReqA := httptest.NewRequest(http.MethodGet, "/api/v1/customer/addresses", nil)
	listReqA.Header.Set("Authorization", "Bearer "+tokenA)
	listRecA := httptest.NewRecorder()
	mux.ServeHTTP(listRecA, listReqA)
	if listRecA.Code != http.StatusOK {
		t.Fatalf("expected 200 listing A, got %d", listRecA.Code)
	}
	var listWrap struct {
		Data struct {
			Items []models.CustomerAddress `json:"items"`
		} `json:"data"`
	}
	_ = json.Unmarshal(listRecA.Body.Bytes(), &listWrap)
	if len(listWrap.Data.Items) != 2 {
		t.Fatalf("expected 2 items for Customer A, got %d", len(listWrap.Data.Items))
	}
	if listWrap.Data.Items[0].Label != "Work" || !listWrap.Data.Items[0].IsDefault {
		t.Fatalf("expected Work first as default, got %+v", listWrap.Data.Items[0])
	}
	if listWrap.Data.Items[1].IsDefault {
		t.Fatalf("expected Home default flag cleared when Work added as default")
	}

	// Customer B sees empty address list (ownership isolation).
	listReqB := httptest.NewRequest(http.MethodGet, "/api/v1/customer/addresses", nil)
	listReqB.Header.Set("Authorization", "Bearer "+tokenB)
	listRecB := httptest.NewRecorder()
	mux.ServeHTTP(listRecB, listReqB)
	if listRecB.Code != http.StatusOK {
		t.Fatalf("expected 200 listing B, got %d", listRecB.Code)
	}
	var listWrapB struct {
		Data struct {
			Items []models.CustomerAddress `json:"items"`
		} `json:"data"`
	}
	_ = json.Unmarshal(listRecB.Body.Bytes(), &listWrapB)
	if len(listWrapB.Data.Items) != 0 {
		t.Fatalf("expected 0 items for Customer B, got %d", len(listWrapB.Data.Items))
	}

	// Customer B cannot update, set default, or delete Customer A's address.
	bUpd := httptest.NewRequest(http.MethodPut, "/api/v1/customer/addresses/"+homeID, bytes.NewReader([]byte(`{"label":"Hijack"}`)))
	bUpd.Header.Set("Authorization", "Bearer "+tokenB)
	bUpdRec := httptest.NewRecorder()
	mux.ServeHTTP(bUpdRec, bUpd)
	if bUpdRec.Code != http.StatusNotFound {
		t.Fatalf("expected 404 when Customer B updates A's address, got %d", bUpdRec.Code)
	}

	bDef := httptest.NewRequest(http.MethodPut, "/api/v1/customer/addresses/"+homeID+"/default", nil)
	bDef.Header.Set("Authorization", "Bearer "+tokenB)
	bDefRec := httptest.NewRecorder()
	mux.ServeHTTP(bDefRec, bDef)
	if bDefRec.Code != http.StatusNotFound {
		t.Fatalf("expected 404 when Customer B sets default on A's address, got %d", bDefRec.Code)
	}

	bDel := httptest.NewRequest(http.MethodDelete, "/api/v1/customer/addresses/"+homeID, nil)
	bDel.Header.Set("Authorization", "Bearer "+tokenB)
	bDelRec := httptest.NewRecorder()
	mux.ServeHTTP(bDelRec, bDel)
	if bDelRec.Code != http.StatusNotFound {
		t.Fatalf("expected 404 when Customer B deletes A's address, got %d", bDelRec.Code)
	}

	// Customer A updates Home and sets it back as default without creating duplicates.
	aUpd := httptest.NewRequest(http.MethodPut, "/api/v1/customer/addresses/"+homeID, bytes.NewReader([]byte(`{"full_address":"Updated Plot 12, Madhapur, Hyderabad, 500081","is_default":true}`)))
	aUpd.Header.Set("Authorization", "Bearer "+tokenA)
	aUpdRec := httptest.NewRecorder()
	mux.ServeHTTP(aUpdRec, aUpd)
	if aUpdRec.Code != http.StatusOK {
		t.Fatalf("expected 200 updating A's Home address, got %d: %s", aUpdRec.Code, aUpdRec.Body.String())
	}

	listRecA2 := httptest.NewRecorder()
	mux.ServeHTTP(listRecA2, listReqA)
	_ = json.Unmarshal(listRecA2.Body.Bytes(), &listWrap)
	if len(listWrap.Data.Items) != 2 || listWrap.Data.Items[0].ID.String() != homeID || !listWrap.Data.Items[0].IsDefault {
		t.Fatalf("expected Home back as default without duplicates, got %+v", listWrap.Data.Items)
	}
}

func TestAddressBookValidation(t *testing.T) {
	mux, _, token, _ := setupUserTestMux(t)

	cases := []struct {
		name string
		body string
	}{
		{"missing_city", `{"label":"Home","full_address":"Plot 1","postal_code":"500081"}`},
		{"missing_postal", `{"label":"Home","full_address":"Plot 1","city":"Hyderabad"}`},
		{"label_too_long", `{"label":"ThisLabelIsFarLongerThanThirtyTwoCharacters","full_address":"Plot 1","city":"Hyderabad","postal_code":"500081"}`},
		{"invalid_lat", `{"label":"Home","full_address":"Plot 1","city":"Hyderabad","postal_code":"500081","latitude":95.0,"longitude":78.4}`},
		{"invalid_lon", `{"label":"Home","full_address":"Plot 1","city":"Hyderabad","postal_code":"500081","latitude":17.4,"longitude":190.0}`},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			req := httptest.NewRequest(http.MethodPost, "/api/v1/customer/addresses", bytes.NewReader([]byte(tc.body)))
			req.Header.Set("Authorization", "Bearer "+token)
			rec := httptest.NewRecorder()
			mux.ServeHTTP(rec, req)
			if rec.Code != http.StatusBadRequest {
				t.Fatalf("case %s: expected 400, got %d: %s", tc.name, rec.Code, rec.Body.String())
			}
		})
	}
}

package location

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestLocationService_SearchAndReverse(t *testing.T) {
	svc := NewService()
	ctx := context.Background()

	// 1. Search for a query
	results, err := svc.Search(ctx, "Gachibowli", 5)
	if err != nil {
		t.Fatalf("Search failed: %v", err)
	}
	if len(results) == 0 {
		t.Fatalf("Expected at least 1 result for Gachibowli, got 0")
	}

	first := results[0]
	if first.Title == "" || first.Latitude == 0 || first.Longitude == 0 {
		t.Errorf("Expected valid title and non-zero lat/lng, got: %+v", first)
	}

	// 2. Reverse geocode
	rev, err := svc.Reverse(ctx, 17.4401, 78.3489)
	if err != nil {
		t.Fatalf("Reverse failed: %v", err)
	}
	if rev.City == "" {
		t.Errorf("Expected city to be populated, got: %+v", rev)
	}
}

func TestLocationHandler_HTTP(t *testing.T) {
	svc := NewService()
	h := NewHandler(svc)
	mux := http.NewServeMux()
	h.RegisterRoutes(mux)

	// Test GET /api/v1/location/search?q=Hitec
	req := httptest.NewRequest(http.MethodGet, "/api/v1/location/search?q=Hitec", nil)
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)

	if w.Code != http.StatusOK {
		t.Errorf("Expected status 200, got %d", w.Code)
	}

	// Test GET /api/v1/location/reverse?lat=17.44&lon=78.34
	req2 := httptest.NewRequest(http.MethodGet, "/api/v1/location/reverse?lat=17.44&lon=78.34", nil)
	w2 := httptest.NewRecorder()
	mux.ServeHTTP(w2, req2)

	if w2.Code != http.StatusOK {
		t.Errorf("Expected status 200, got %d", w2.Code)
	}
}

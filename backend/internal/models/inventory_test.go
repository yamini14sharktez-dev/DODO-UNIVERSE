package models

import "testing"

func TestDefaultStockTrackingModeForListingType(t *testing.T) {
	cases := []struct {
		listingType string
		wantMode    string
		wantErr     bool
	}{
		{"direct_order", StockModeTracked, false},
		{"product_installation", StockModeTracked, false},
		{"rental", StockModeTracked, false},
		{"product_only", StockModeTracked, false},
		{"product_transportation", StockModeTracked, false},
		{"appointment_booking", StockModeUntracked, false},
		{"bookable_service", StockModeUntracked, false},
		{"direct_enquiry", StockModeUntracked, false},
		{"custom_quote", StockModeUntracked, false},
		{"UNKNOWN_TYPE", "", true},
		{"", "", true},
	}

	for _, tc := range cases {
		got, err := DefaultStockTrackingModeForListingType(tc.listingType)
		if (err != nil) != tc.wantErr {
			t.Fatalf("listing_type=%q: expected err=%v, got %v", tc.listingType, tc.wantErr, err)
		}
		if got != tc.wantMode {
			t.Fatalf("listing_type=%q: expected mode %q, got %q", tc.listingType, tc.wantMode, got)
		}
	}
}

func TestComputeEffectiveLowStockThreshold(t *testing.T) {
	floatPtr := func(v float64) *float64 { return &v }

	// Unlimited & untracked always return 0
	if got := ComputeEffectiveLowStockThreshold(StockModeUnlimited, "direct_order", "piece", 100, floatPtr(1000), floatPtr(250), nil); got != 0 {
		t.Fatalf("unlimited mode should return 0, got %v", got)
	}
	if got := ComputeEffectiveLowStockThreshold(StockModeUntracked, "appointment_booking", "session", 1, nil, nil, nil); got != 0 {
		t.Fatalf("untracked mode should return 0, got %v", got)
	}

	// Explicit threshold overrides unit-aware default (including 0 to mute)
	if got := ComputeEffectiveLowStockThreshold(StockModeTracked, "direct_order", "piece", 100, floatPtr(5000), floatPtr(0), nil); got != 0 {
		t.Fatalf("explicit 0 threshold should disable alert, got %v", got)
	}
	if got := ComputeEffectiveLowStockThreshold(StockModeTracked, "direct_order", "piece", 100, floatPtr(5000), floatPtr(1200), nil); got != 1200 {
		t.Fatalf("explicit threshold 1200 expected, got %v", got)
	}

	// Piece defaults: max(500, 2 * MOQ)
	if got := ComputeEffectiveLowStockThreshold(StockModeTracked, "direct_order", "piece", 100, floatPtr(190000), nil, nil); got != 500 {
		t.Fatalf("piece MOQ=100 expected 500 floor, got %v", got)
	}
	if got := ComputeEffectiveLowStockThreshold(StockModeTracked, "direct_order", "piece", 500, floatPtr(190000), nil, nil); got != 1000 {
		t.Fatalf("piece MOQ=500 expected 2*MOQ=1000, got %v", got)
	}

	// Lot defaults: max(2, 2 * MOQ)
	if got := ComputeEffectiveLowStockThreshold(StockModeTracked, "direct_order", "lot", 1, floatPtr(20), nil, nil); got != 2 {
		t.Fatalf("lot MOQ=1 expected 2 lots, got %v", got)
	}

	// Bag defaults: max(20, 2 * MOQ)
	if got := ComputeEffectiveLowStockThreshold(StockModeTracked, "direct_order", "bag", 5, floatPtr(200), nil, nil); got != 20 {
		t.Fatalf("bag MOQ=5 expected 20 bags, got %v", got)
	}

	// Rental fleet defaults: 20% of fleet (min 1)
	if got := ComputeEffectiveLowStockThreshold(StockModeTracked, "rental", "day", 1, floatPtr(10), nil, nil); got != 2 {
		t.Fatalf("rental stock=10 expected 20%%=2, got %v", got)
	}
}

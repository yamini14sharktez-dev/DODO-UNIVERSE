package requestquote_test

import (
	"context"
	"testing"

	"dodo-universe-backend/internal/requestquote"
	"github.com/google/uuid"
)

func TestRFQ_FullLifecycle(t *testing.T) {
	ctx := context.Background()
	customerID := uuid.New()
	vendorID := uuid.New()
	svc := requestquote.NewService()

	// 1. Customer creates RFQ
	req, err := svc.CreateRequest(ctx, customerID, &requestquote.CreateRequestInput{
		Title: "5000 Red Clay Bricks to Hitech City",
		Details: map[string]interface{}{
			"quantity": 5000,
			"unit":     "piece",
		},
	})
	if err != nil || req.Status != "open" {
		t.Fatalf("expected open RFQ, got %+v (err=%v)", req, err)
	}

	// 2. Vendor submits quotation
	quote, err := svc.SubmitQuotation(ctx, vendorID, req.ID, &requestquote.SubmitQuotationInput{
		OfferedPrice: 54000.0,
		Notes:        "Includes unloading",
	})
	if err != nil || quote.Status != "pending" {
		t.Fatalf("expected pending quotation, got %+v (err=%v)", quote, err)
	}

	// 3. Customer accepts quotation -> closes request
	accepted, err := svc.RespondToQuotation(ctx, customerID, req.ID, quote.ID, "accept")
	if err != nil || accepted.Status != "accepted" {
		t.Fatalf("expected accepted quotation, got %+v (err=%v)", accepted, err)
	}
	loaded, err := svc.GetCustomerRequest(ctx, customerID, req.ID)
	if err != nil || loaded.Status != "closed" {
		t.Fatalf("expected closed request after acceptance, got %+v (err=%v)", loaded, err)
	}
}

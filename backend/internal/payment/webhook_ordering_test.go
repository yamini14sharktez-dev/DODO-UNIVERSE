package payment_test

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/internal/order"
	"dodo-universe-backend/internal/payment"
	"github.com/google/uuid"
)

func TestWebhookOrdering_LateFailedCannotCancelPaidOrCapturedOrder(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()
	orderSvc := order.NewService(store)

	custID := uuid.New()
	vendorID := uuid.New()
	catID := uuid.New()
	listingID := uuid.New()
	avail := 10.0

	_ = store.Admin().CreateCategory(ctx, &models.ServiceCategory{
		ID: catID, Name: "Bricks Webhook Test", Slug: "bricks-wh", CategoryType: "direct_order", IsActive: true,
	})
	_ = store.Vendor().SaveGlobalVendorDraft(ctx, &models.GlobalVendorRegistration{
		UserID: vendorID, BusinessName: "Webhook Brick Co", Status: "approved",
	})
	_ = store.Vendor().CreateListing(ctx, &models.ProductListing{
		ID: listingID, VendorID: vendorID, CategoryID: catID, Title: "Red Bricks",
		ListingType: "direct_order", PricingUnit: "piece", UnitPrice: 10, FinalPrice: 10,
		MinOrderQuantity: 1, AvailableStock: &avail, StockTrackingMode: models.StockModeTracked,
		IsActive: true, ApprovalStatus: "approved",
	})

	checkoutRes, err := orderSvc.ProcessCheckout(ctx, custID, &order.CheckoutRequest{
		PaymentMethod:      "UPI",
		AwaitOnlinePayment: true,
		Items:              []*order.CheckoutItemRequest{{ListingID: listingID, Quantity: 3}},
	})
	if err != nil {
		t.Fatalf("checkout failed: %v", err)
	}
	subID := checkoutRes.SubOrders[0].ID

	// Case A: Razorpay API reports "captured" when delayed "payment.failed" webhook arrives while local record is still pending
	rzpStatusMode := "captured"
	httpClient := &http.Client{
		Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			switch {
			case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/orders"):
				return &http.Response{
					StatusCode: http.StatusOK,
					Body:       io.NopCloser(strings.NewReader(`{"id":"order_rzp_wh_1","entity":"order","amount":10000,"currency":"INR","status":"created"}`)),
					Header:     make(http.Header),
				}, nil
			case r.Method == http.MethodGet && strings.HasSuffix(r.URL.Path, "/orders/order_rzp_wh_1/payments"):
				body := `{"items":[{"id":"pay_cap_1","order_id":"order_rzp_wh_1","status":"` + rzpStatusMode + `","captured":` + map[string]string{"captured": "true", "failed": "false"}[rzpStatusMode] + `}]}`
				return &http.Response{
					StatusCode: http.StatusOK,
					Body:       io.NopCloser(strings.NewReader(body)),
					Header:     make(http.Header),
				}, nil
			}
			return &http.Response{StatusCode: http.StatusNotFound, Body: io.NopCloser(strings.NewReader(`{}`)), Header: make(http.Header)}, nil
		}),
	}
	gw := payment.NewRazorpayClient("rzp_key", "rzp_sec", "wh_sec", "https://api.razorpay.com/v1", httpClient)
	payRepo := payment.NewMemoryRepository()
	paySvc := payment.NewServiceWithStore(payRepo, gw, store)

	if _, err := paySvc.CreatePaymentOrder(ctx, custID, &payment.CreatePaymentOrderRequest{
		MasterOrderID: &checkoutRes.MasterOrderID,
		Amount:        checkoutRes.GrandTotal,
	}); err != nil {
		t.Fatalf("CreatePaymentOrder failed: %v", err)
	}

	failPayload := []byte(`{"event":"payment.failed","created_at":1700000001,"payload":{"payment":{"entity":{"id":"pay_fail_old","order_id":"order_rzp_wh_1","status":"failed","error_description":"initial attempt timeout"}}}}`)
	failSig := hmacHex("wh_sec", string(failPayload))
	if err := paySvc.HandleWebhook(ctx, failPayload, failSig); err != nil {
		t.Fatalf("webhook handle failed: %v", err)
	}

	// Verify MasterOrder became PAID (not failed), order stayed pending, and stock stayed 7 avail / 3 reserved
	mo, _ := store.Packages().GetMasterOrder(ctx, checkoutRes.MasterOrderID)
	if mo.PaymentStatus != "paid" {
		t.Fatalf("expected out-of-order failed webhook to promote captured payment to 'paid', got %q", mo.PaymentStatus)
	}
	ordAfter, _, _ := store.Orders().GetOrder(ctx, subID)
	if ordAfter.Status != "pending" {
		t.Fatalf("expected order to remain active/pending, got %s", ordAfter.Status)
	}
	plAfter, _ := store.Admin().GetListing(ctx, listingID)
	if *plAfter.AvailableStock != 7 || plAfter.ReservedStock != 3 {
		t.Fatalf("expected stock untouched at avail=7 reserved=3, got avail=%v reserved=%v", *plAfter.AvailableStock, plAfter.ReservedStock)
	}

	// Case B: Genuine payment failure (Razorpay confirms failed) -> restores stock ONCE
	rzpStatusMode = "failed"
	checkoutRes2, err := orderSvc.ProcessCheckout(ctx, custID, &order.CheckoutRequest{
		PaymentMethod:      "UPI",
		AwaitOnlinePayment: true,
		Items:              []*order.CheckoutItemRequest{{ListingID: listingID, Quantity: 2}},
	})
	if err != nil {
		t.Fatalf("checkout2 failed: %v", err)
	}
	httpClient2 := &http.Client{
		Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			if r.Method == http.MethodPost {
				return &http.Response{
					StatusCode: http.StatusOK,
					Body:       io.NopCloser(strings.NewReader(`{"id":"order_rzp_wh_2","entity":"order","amount":10000,"currency":"INR","status":"created"}`)),
					Header:     make(http.Header),
				}, nil
			}
			return &http.Response{
				StatusCode: http.StatusOK,
				Body:       io.NopCloser(strings.NewReader(`{"items":[{"id":"pay_fail_2","order_id":"order_rzp_wh_2","status":"failed","captured":false}]}`)),
				Header:     make(http.Header),
			}, nil
		}),
	}
	gw2 := payment.NewRazorpayClient("rzp_key", "rzp_sec", "wh_sec", "https://api.razorpay.com/v1", httpClient2)
	paySvc2 := payment.NewServiceWithStore(payment.NewMemoryRepository(), gw2, store)
	_, _ = paySvc2.CreatePaymentOrder(ctx, custID, &payment.CreatePaymentOrderRequest{
		MasterOrderID: &checkoutRes2.MasterOrderID,
		Amount:        checkoutRes2.GrandTotal,
	})
	fail2 := []byte(`{"event":"payment.failed","created_at":` + jsonNumber(time.Now().Unix()) + `,"payload":{"payment":{"entity":{"id":"pay_fail_2","order_id":"order_rzp_wh_2","status":"failed","error_description":"insufficient funds"}}}}`)
	sig2 := hmacHex("wh_sec", string(fail2))
	if err := paySvc2.HandleWebhook(ctx, fail2, sig2); err != nil {
		t.Fatalf("true failure webhook failed: %v", err)
	}
	// Duplicate delivery must not double restore
	_ = paySvc2.HandleWebhook(ctx, fail2, sig2)

	plFinal, _ := store.Admin().GetListing(ctx, listingID)
	if *plFinal.AvailableStock != 7 || plFinal.ReservedStock != 3 {
		t.Fatalf("expected failed order2 (2 units) restored cleanly to avail=7 reserved=3, got avail=%v reserved=%v", *plFinal.AvailableStock, plFinal.ReservedStock)
	}
}

func jsonNumber(v int64) string {
	b, _ := json.Marshal(v)
	return string(b)
}

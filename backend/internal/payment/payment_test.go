package payment_test

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"

	"dodo-universe-backend/internal/payment"
	"github.com/google/uuid"
)

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) {
	return f(r)
}

func hmacHex(secret, payload string) string {
	mac := hmac.New(sha256.New, []byte(secret))
	_, _ = mac.Write([]byte(payload))
	return hex.EncodeToString(mac.Sum(nil))
}

func TestPaymentOrder_VerifyAndWebhookIdempotency(t *testing.T) {
	ctx := context.Background()
	payerID := uuid.New()
	masterOrderID := uuid.New()

	// 1. Unconfigured gateway must return ErrGatewayNotConfigured (never fake success)
	unconfiguredSvc := payment.NewServiceWithDeps(payment.NewMemoryRepository(), payment.NewRazorpayClient("", "", "", "", nil))
	_, err := unconfiguredSvc.CreatePaymentOrder(ctx, payerID, &payment.CreatePaymentOrderRequest{
		MasterOrderID: &masterOrderID,
		Amount:        1320.00,
	})
	if !errors.Is(err, payment.ErrGatewayNotConfigured) {
		t.Fatalf("expected ErrGatewayNotConfigured, got %v", err)
	}

	// 2. Configured sandbox client creates order + verifies HMAC signature
	httpClient := &http.Client{
		Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			return &http.Response{
				StatusCode: http.StatusOK,
				Body:       io.NopCloser(strings.NewReader(`{"id":"order_rzp_test_1","entity":"order","amount":132000,"currency":"INR","status":"created"}`)),
				Header:     make(http.Header),
			}, nil
		}),
	}
	gw := payment.NewRazorpayClient("rzp_test_key", "rzp_test_secret", "wh_secret_123", "https://api.razorpay.com/v1", httpClient)
	svc := payment.NewServiceWithDeps(payment.NewMemoryRepository(), gw)

	created, err := svc.CreatePaymentOrder(ctx, payerID, &payment.CreatePaymentOrderRequest{
		MasterOrderID: &masterOrderID,
		Amount:        1320.00,
		Currency:      "INR",
	})
	if err != nil {
		t.Fatalf("create payment order failed: %v", err)
	}
	if created.GatewayOrderID != "order_rzp_test_1" || created.AmountPaise != 132000 || created.Status != "pending" {
		t.Fatalf("unexpected created order: %+v", created)
	}

	// Tampered signature must fail
	if _, err := svc.VerifyPayment(ctx, payerID, &payment.VerifyPaymentRequest{
		GatewayOrderID:   "order_rzp_test_1",
		GatewayPaymentID: "pay_test_1",
		GatewaySignature: "bad_sig",
	}); !errors.Is(err, payment.ErrInvalidSignature) {
		t.Fatalf("expected ErrInvalidSignature, got %v", err)
	}

	// Valid signature marks payment successful
	validSig := hmacHex("rzp_test_secret", "order_rzp_test_1|pay_test_1")
	verified, err := svc.VerifyPayment(ctx, payerID, &payment.VerifyPaymentRequest{
		GatewayOrderID:   "order_rzp_test_1",
		GatewayPaymentID: "pay_test_1",
		GatewaySignature: validSig,
	})
	if err != nil || verified.Status != "successful" {
		t.Fatalf("expected verified successful payment, got %+v (err=%v)", verified, err)
	}

	// Webhook signature & idempotency
	whPayload := []byte(`{"event":"payment.captured","created_at":1700000000,"payload":{"payment":{"entity":{"id":"pay_test_1","order_id":"order_rzp_test_1","status":"captured"}}}}`)
	if err := svc.HandleWebhook(ctx, whPayload, "wrong"); !errors.Is(err, payment.ErrInvalidSignature) {
		t.Fatalf("expected ErrInvalidSignature on invalid webhook signature, got %v", err)
	}
	whSig := hmacHex("wh_secret_123", string(whPayload))
	if err := svc.HandleWebhook(ctx, whPayload, whSig); err != nil {
		t.Fatalf("expected valid webhook to succeed, got %v", err)
	}
	if err := svc.HandleWebhook(ctx, whPayload, whSig); err != nil {
		t.Fatalf("expected duplicate webhook to be idempotent, got %v", err)
	}
}

func TestVendorWallet_LedgerAndPayoutLifecycle(t *testing.T) {
	ctx := context.Background()
	vendorID := uuid.New()
	adminID := uuid.New()
	orderID := uuid.New()

	svc := payment.NewServiceWithDeps(payment.NewMemoryRepository(), nil)

	// Credit ₹1000 gross -> 10% commission = ₹100 -> ₹900 available
	if err := svc.CreditOrderEarnings(ctx, vendorID, orderID, 1000.0); err != nil {
		t.Fatalf("credit earnings failed: %v", err)
	}
	// Duplicate credit for same order must be ignored
	if err := svc.CreditOrderEarnings(ctx, vendorID, orderID, 1000.0); err != nil {
		t.Fatalf("duplicate credit should be idempotent, got %v", err)
	}

	wallet, err := svc.GetWallet(ctx, vendorID)
	if err != nil {
		t.Fatalf("get wallet failed: %v", err)
	}
	if wallet.TotalEarned != 1000.0 || wallet.CommissionDeducted != 100.0 || wallet.Available != 900.0 {
		t.Fatalf("unexpected wallet balance: %+v", wallet)
	}

	// Payout request exceeding available balance must fail
	if _, err := svc.RequestPayout(ctx, vendorID, &payment.RequestPayoutInput{Amount: 950.0}); err == nil {
		t.Fatalf("expected error requesting payout above available balance")
	}

	// Valid payout request of ₹500
	payout, err := svc.RequestPayout(ctx, vendorID, &payment.RequestPayoutInput{Amount: 500.0})
	if err != nil || payout.Status != "pending" {
		t.Fatalf("expected pending payout, got %+v (err=%v)", payout, err)
	}

	// Available drops to 400 while 500 is pending
	wallet, _ = svc.GetWallet(ctx, vendorID)
	if wallet.Available != 400.0 || wallet.Pending != 500.0 {
		t.Fatalf("expected available=400 pending=500, got %+v", wallet)
	}

	// Admin settles payout -> TotalWithdrawn=500, Available=400, Pending=0
	settled, err := svc.ReviewPayout(ctx, payout.ID, adminID, &payment.ReviewPayoutInput{
		Action:        "settle",
		BankReference: "UTR123456789",
	})
	if err != nil || settled.Status != "settled" {
		t.Fatalf("expected settled payout, got %+v (err=%v)", settled, err)
	}
	wallet, _ = svc.GetWallet(ctx, vendorID)
	if wallet.TotalWithdrawn != 500.0 || wallet.Available != 400.0 || wallet.Pending != 0.0 {
		t.Fatalf("unexpected post-settlement wallet: %+v", wallet)
	}
}

package payment_test

import (
	"context"
	"errors"
	"testing"

	"dodo-universe-backend/internal/payment"
	"github.com/google/uuid"
)

type failingCommissionRepo struct {
	payment.Repository
	commissionErr    error
	recordWebhookErr error
}

func (f *failingCommissionRepo) GetOrderCommissionRate(_ context.Context, _ uuid.UUID) (float64, float64, error) {
	return 0, 0, f.commissionErr
}

func (f *failingCommissionRepo) RecordWebhookEvent(_ context.Context, _, _ string) error {
	return f.recordWebhookErr
}

func TestCreditOrderEarnings_PropagatesCommissionLookupError(t *testing.T) {
	sentinel := errors.New("db relation missing")
	repo := &failingCommissionRepo{
		Repository:    payment.NewMemoryRepository(),
		commissionErr: sentinel,
	}
	svc := payment.NewServiceWithDeps(repo, nil)

	err := svc.CreditOrderEarnings(context.Background(), uuid.New(), uuid.New(), 1000.0)
	if !errors.Is(err, sentinel) {
		t.Fatalf("expected commission lookup error %v to propagate, got %v", sentinel, err)
	}
}

func TestHandleWebhook_PropagatesRecordWebhookEventError(t *testing.T) {
	ctx := context.Background()
	sentinel := errors.New("webhook persistence failed")
	base := payment.NewMemoryRepository()
	masterOrderID := uuid.New()
	if err := base.CreatePaymentRecord(ctx, &payment.PaymentRecord{
		ID:             uuid.New(),
		MasterOrderID:  &masterOrderID,
		PayerID:        uuid.New(),
		Amount:         500,
		PaymentType:    "order_payment",
		Status:         "pending",
		Gateway:        "razorpay",
		GatewayOrderID: "order_rzp_err_1",
	}); err != nil {
		t.Fatalf("seed payment record failed: %v", err)
	}

	repo := &failingCommissionRepo{
		Repository:       base,
		recordWebhookErr: sentinel,
	}
	gw := payment.NewRazorpayClient("key", "sec", "wh_sec", "https://api.razorpay.com/v1", nil)
	svc := payment.NewServiceWithDeps(repo, gw)

	payload := []byte(`{"event":"payment.captured","created_at":1700000099,"payload":{"payment":{"entity":{"id":"pay_err_1","order_id":"order_rzp_err_1","status":"captured"}}}}`)
	sig := hmacHex("wh_sec", string(payload))

	err := svc.HandleWebhook(ctx, payload, sig)
	if !errors.Is(err, sentinel) {
		t.Fatalf("expected RecordWebhookEvent error %v to propagate, got %v", sentinel, err)
	}
}

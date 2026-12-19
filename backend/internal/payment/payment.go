package payment

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math"
	"net/http"
	"strings"
	"sync"
	"time"

	"dodo-universe-backend/internal/admin"
	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/models"
	"dodo-universe-backend/pkg/response"
	"github.com/google/uuid"
)

type WalletBalance struct {
	UserID             uuid.UUID `json:"user_id"`
	Available          float64   `json:"available"`
	Pending            float64   `json:"pending"`
	TotalEarned        float64   `json:"total_earned"`
	CommissionDeducted float64   `json:"commission_deducted"`
	TotalWithdrawn     float64   `json:"total_withdrawn"`
	Currency           string    `json:"currency"`
}

type PaymentRecord struct {
	ID               uuid.UUID  `json:"id"`
	OrderID          *uuid.UUID `json:"order_id,omitempty"`
	MasterOrderID    *uuid.UUID `json:"master_order_id,omitempty"`
	PayerID          uuid.UUID  `json:"payer_id"`
	Amount           float64    `json:"amount"`
	PaymentType      string     `json:"payment_type"` // order_payment, vendor_payout, refund
	Status           string     `json:"status"`       // pending, successful, failed
	Gateway          string     `json:"gateway"`
	GatewayOrderID   string     `json:"gateway_order_id,omitempty"`
	GatewayPaymentID string     `json:"gateway_payment_id,omitempty"`
	WebhookEventID   string     `json:"webhook_event_id,omitempty"`
	ReferenceNumber  string     `json:"reference_number,omitempty"`
	Notes            string     `json:"notes,omitempty"`
	CreatedAt        time.Time  `json:"created_at"`
}

type VendorLedgerEntry struct {
	ID              uuid.UUID  `json:"id"`
	VendorID        uuid.UUID  `json:"vendor_id"`
	OrderID         *uuid.UUID `json:"order_id,omitempty"`
	PayoutRequestID *uuid.UUID `json:"payout_request_id,omitempty"`
	EntryType       string     `json:"entry_type"` // order_credit, commission_debit, refund_debit, payout_debit
	Amount          float64    `json:"amount"`
	Description     string     `json:"description"`
	CreatedAt       time.Time  `json:"created_at"`
}

type VendorPayoutRequest struct {
	ID            uuid.UUID  `json:"id"`
	VendorID      uuid.UUID  `json:"vendor_id"`
	VendorName    string     `json:"vendor_name,omitempty"`
	Amount        float64    `json:"amount"`
	Status        string     `json:"status"` // pending, approved, rejected, settled
	BankReference string     `json:"bank_reference"`
	AdminNotes    string     `json:"admin_notes"`
	ReviewedBy    *uuid.UUID `json:"reviewed_by,omitempty"`
	ReviewedAt    *time.Time `json:"reviewed_at,omitempty"`
	SettledAt     *time.Time `json:"settled_at,omitempty"`
	CreatedAt     time.Time  `json:"created_at"`
	UpdatedAt     time.Time  `json:"updated_at"`
}

type CreatePaymentOrderRequest struct {
	MasterOrderID *uuid.UUID `json:"master_order_id,omitempty"`
	OrderID       *uuid.UUID `json:"order_id,omitempty"`
	Amount        float64    `json:"amount"`
	Currency      string     `json:"currency"`
	Notes         string     `json:"notes,omitempty"`
}

type CreatePaymentOrderResponse struct {
	PaymentRecordID uuid.UUID `json:"payment_record_id"`
	Gateway         string    `json:"gateway"`
	GatewayOrderID  string    `json:"gateway_order_id"`
	KeyID           string    `json:"key_id"`
	AmountPaise     int64     `json:"amount_paise"`
	Currency        string    `json:"currency"`
	Status          string    `json:"status"`
}

type VerifyPaymentRequest struct {
	GatewayOrderID   string `json:"gateway_order_id"`
	GatewayPaymentID string `json:"gateway_payment_id"`
	GatewaySignature string `json:"gateway_signature"`
}

type RequestPayoutInput struct {
	Amount float64 `json:"amount"`
	Notes  string  `json:"notes,omitempty"`
}

type ReviewPayoutInput struct {
	Action        string `json:"action"` // approve, reject, settle
	BankReference string `json:"bank_reference,omitempty"`
	AdminNotes    string `json:"admin_notes,omitempty"`
}

type RefundInput struct {
	OrderID uuid.UUID `json:"order_id"`
	Amount  float64   `json:"amount,omitempty"`
	Reason  string    `json:"reason,omitempty"`
}

type Repository interface {
	CreatePaymentRecord(ctx context.Context, rec *PaymentRecord) error
	GetPaymentByGatewayOrderID(ctx context.Context, gatewayOrderID string) (*PaymentRecord, error)
	GetSuccessfulPaymentByOrderID(ctx context.Context, orderID uuid.UUID) (*PaymentRecord, error)
	MarkPaymentVerified(ctx context.Context, gatewayOrderID, gatewayPaymentID, signature string) (*PaymentRecord, error)
	MarkPaymentFailed(ctx context.Context, gatewayOrderID, reason string) error
	HasWebhookEvent(ctx context.Context, eventID string) (bool, error)
	RecordWebhookEvent(ctx context.Context, gatewayOrderID, eventID string) error

	GetVendorWalletSummary(ctx context.Context, vendorID uuid.UUID) (*WalletBalance, error)
	ListVendorLedger(ctx context.Context, vendorID uuid.UUID) ([]*VendorLedgerEntry, error)
	RecordOrderCompletionEarnings(ctx context.Context, vendorID, orderID uuid.UUID, grossAmount, commissionAmount float64) error
	RecordOrderRefundDebit(ctx context.Context, vendorID, orderID uuid.UUID, amount float64, reason string) error
	GetOrderCommissionRate(ctx context.Context, orderID uuid.UUID) (percent float64, fixedFee float64, err error)

	CreatePayoutRequest(ctx context.Context, req *VendorPayoutRequest) error
	ListVendorPayoutRequests(ctx context.Context, vendorID uuid.UUID) ([]*VendorPayoutRequest, error)
	ListAllPayoutRequests(ctx context.Context, status string) ([]*VendorPayoutRequest, error)
	ReviewPayoutRequest(ctx context.Context, payoutID, adminID uuid.UUID, action, bankRef, notes string) (*VendorPayoutRequest, error)
}

type Service interface {
	CreatePaymentOrder(ctx context.Context, payerID uuid.UUID, req *CreatePaymentOrderRequest) (*CreatePaymentOrderResponse, error)
	VerifyPayment(ctx context.Context, payerID uuid.UUID, req *VerifyPaymentRequest) (*PaymentRecord, error)
	HandleWebhook(ctx context.Context, rawBody []byte, signature string) error
	ProcessRefund(ctx context.Context, actorID uuid.UUID, req *RefundInput) (*PaymentRecord, error)

	GetWallet(ctx context.Context, userID uuid.UUID) (*WalletBalance, error)
	ListVendorTransactions(ctx context.Context, vendorID uuid.UUID) (map[string]interface{}, error)
	CreditOrderEarnings(ctx context.Context, vendorID, orderID uuid.UUID, grossAmount float64) error
	RequestPayout(ctx context.Context, vendorID uuid.UUID, req *RequestPayoutInput) (*VendorPayoutRequest, error)
	ListAllPayouts(ctx context.Context, status string) ([]*VendorPayoutRequest, error)
	ReviewPayout(ctx context.Context, payoutID, adminID uuid.UUID, req *ReviewPayoutInput) (*VendorPayoutRequest, error)
}

type paymentService struct {
	repo    Repository
	gateway GatewayClient
	store   database.Store
}

func NewService() Service {
	return &paymentService{
		repo:    NewMemoryRepository(),
		gateway: NewRazorpayClient("", "", "", "", nil),
	}
}

func NewServiceWithDeps(repo Repository, gateway GatewayClient) Service {
	return NewServiceWithStore(repo, gateway, nil)
}

func NewServiceWithStore(repo Repository, gateway GatewayClient, store database.Store) Service {
	if repo == nil {
		repo = NewMemoryRepository()
	}
	if gateway == nil {
		gateway = NewRazorpayClient("", "", "", "", nil)
	}
	return &paymentService{repo: repo, gateway: gateway, store: store}
}

func round2(v float64) float64 {
	return math.Round(v*100) / 100
}

func (s *paymentService) CreatePaymentOrder(ctx context.Context, payerID uuid.UUID, req *CreatePaymentOrderRequest) (*CreatePaymentOrderResponse, error) {
	if req == nil || req.Amount <= 0 {
		return nil, errors.New("amount must be greater than zero")
	}
	if !s.gateway.IsConfigured() {
		return nil, ErrGatewayNotConfigured
	}
	currency := strings.ToUpper(strings.TrimSpace(req.Currency))
	if currency == "" {
		currency = "INR"
	}
	amountPaise := int64(math.Round(req.Amount * 100))
	receipt := fmt.Sprintf("dodo_%s", uuid.New().String()[:12])

	rzpOrder, err := s.gateway.CreateOrder(ctx, amountPaise, currency, receipt)
	if err != nil {
		return nil, err
	}

	rec := &PaymentRecord{
		ID:              uuid.New(),
		OrderID:         req.OrderID,
		MasterOrderID:   req.MasterOrderID,
		PayerID:         payerID,
		Amount:          round2(req.Amount),
		PaymentType:     "order_payment",
		Status:          "pending",
		Gateway:         "razorpay",
		GatewayOrderID:  rzpOrder.ID,
		ReferenceNumber: rzpOrder.ID,
		Notes:           strings.TrimSpace(req.Notes),
		CreatedAt:       time.Now().UTC(),
	}
	if err := s.repo.CreatePaymentRecord(ctx, rec); err != nil {
		return nil, err
	}

	return &CreatePaymentOrderResponse{
		PaymentRecordID: rec.ID,
		Gateway:         "razorpay",
		GatewayOrderID:  rzpOrder.ID,
		KeyID:           s.gateway.KeyID(),
		AmountPaise:     amountPaise,
		Currency:        currency,
		Status:          rec.Status,
	}, nil
}

func (s *paymentService) VerifyPayment(ctx context.Context, payerID uuid.UUID, req *VerifyPaymentRequest) (*PaymentRecord, error) {
	if req == nil || strings.TrimSpace(req.GatewayOrderID) == "" || strings.TrimSpace(req.GatewayPaymentID) == "" || strings.TrimSpace(req.GatewaySignature) == "" {
		return nil, errors.New("gateway_order_id, gateway_payment_id, and gateway_signature are required")
	}
	existing, err := s.repo.GetPaymentByGatewayOrderID(ctx, req.GatewayOrderID)
	if err != nil {
		return nil, err
	}
	if existing.PayerID != payerID {
		return nil, errors.New("forbidden: payment does not belong to user")
	}
	if existing.Status == "successful" {
		return existing, nil
	}
	if !s.gateway.VerifyPaymentSignature(req.GatewayOrderID, req.GatewayPaymentID, req.GatewaySignature) {
		// Verify with Razorpay before permanently marking failed when already pending.
		if merr := s.repo.MarkPaymentFailed(ctx, req.GatewayOrderID, "signature verification failed"); merr != nil {
			log.Printf("payment: failed to mark payment %s failed after invalid signature: %v", req.GatewayOrderID, merr)
		}
		return nil, ErrInvalidSignature
	}
	rec, err := s.repo.MarkPaymentVerified(ctx, req.GatewayOrderID, req.GatewayPaymentID, req.GatewaySignature)
	if err != nil {
		return nil, err
	}
	if err := s.onPaymentCapturedSyncOrders(ctx, rec); err != nil {
		return nil, fmt.Errorf("payment verified but failed to sync orders: %w", err)
	}
	return rec, nil
}

func (s *paymentService) HandleWebhook(ctx context.Context, rawBody []byte, signature string) error {
	if !s.gateway.VerifyWebhookSignature(rawBody, signature) {
		return ErrInvalidSignature
	}

	var envelope struct {
		Event   string `json:"event"`
		Account string `json:"account_id"`
		Payload struct {
			Payment struct {
				Entity struct {
					ID      string `json:"id"`
					OrderID string `json:"order_id"`
					Status  string `json:"status"`
					Error   string `json:"error_description"`
				} `json:"entity"`
			} `json:"payment"`
		} `json:"payload"`
		CreatedAt int64 `json:"created_at"`
	}
	if err := json.Unmarshal(rawBody, &envelope); err != nil {
		return fmt.Errorf("invalid webhook payload: %w", err)
	}

	payEntity := envelope.Payload.Payment.Entity
	eventID := fmt.Sprintf("%s:%s:%s:%d", envelope.Event, payEntity.OrderID, payEntity.ID, envelope.CreatedAt)
	if seen, err := s.repo.HasWebhookEvent(ctx, eventID); err == nil && seen {
		return nil // Idempotent duplicate webhook
	}

	switch envelope.Event {
	case "payment.captured", "order.paid":
		if payEntity.OrderID != "" {
			rec, err := s.repo.MarkPaymentVerified(ctx, payEntity.OrderID, payEntity.ID, signature)
			if err != nil {
				return err
			}
			if err := s.onPaymentCapturedSyncOrders(ctx, rec); err != nil {
				return fmt.Errorf("webhook payment sync failed for %s: %w", payEntity.OrderID, err)
			}
			if err := s.repo.RecordWebhookEvent(ctx, payEntity.OrderID, eventID); err != nil {
				return fmt.Errorf("failed to record webhook event %s: %w", eventID, err)
			}
		}

	case "payment.failed":
		if payEntity.OrderID != "" {
			// Strict monotonic state precedence:
			// 1. If local record is ALREADY successful (or MasterOrder already paid),
			//    an out-of-order payment.failed webhook MUST NOT fail/cancel/restore stock.
			existing, getErr := s.repo.GetPaymentByGatewayOrderID(ctx, payEntity.OrderID)
			if getErr == nil && existing != nil && existing.Status == "successful" {
				if err := s.repo.RecordWebhookEvent(ctx, payEntity.OrderID, eventID); err != nil {
					return fmt.Errorf("failed to record webhook event %s: %w", eventID, err)
				}
				return nil
			}
			if getErr == nil && existing != nil && existing.MasterOrderID != nil && s.store != nil && s.store.Packages() != nil {
				if mo, moErr := s.store.Packages().GetMasterOrder(ctx, *existing.MasterOrderID); moErr == nil && mo != nil && mo.PaymentStatus == "paid" {
					if err := s.repo.RecordWebhookEvent(ctx, payEntity.OrderID, eventID); err != nil {
						return fmt.Errorf("failed to record webhook event %s: %w", eventID, err)
					}
					return nil
				}
			}

			// 2. When still pending, query Razorpay API directly to detect any out-of-order
			//    captured/authorized payment before cancelling/restoring stock.
			if s.gateway != nil && s.gateway.IsConfigured() {
				if gwPayments, fetchErr := s.gateway.FetchOrderPayments(ctx, payEntity.OrderID); fetchErr == nil {
					for _, gp := range gwPayments {
						st := strings.ToLower(strings.TrimSpace(gp.Status))
						if st == "captured" || st == "authorized" || gp.Captured {
							rec, verr := s.repo.MarkPaymentVerified(ctx, payEntity.OrderID, gp.ID, signature)
							if verr != nil {
								return fmt.Errorf("failed to promote captured payment %s: %w", payEntity.OrderID, verr)
							}
							if err := s.onPaymentCapturedSyncOrders(ctx, rec); err != nil {
								return fmt.Errorf("failed to sync promoted payment %s: %w", payEntity.OrderID, err)
							}
							if err := s.repo.RecordWebhookEvent(ctx, payEntity.OrderID, eventID); err != nil {
								return fmt.Errorf("failed to record webhook event %s: %w", eventID, err)
							}
							return nil
						}
					}
				} else {
					log.Printf("payment: failed to fetch gateway payments for %s before failing: %v", payEntity.OrderID, fetchErr)
				}
			}

			reason := payEntity.Error
			if reason == "" {
				reason = "payment failed at gateway"
			}
			if err := s.repo.MarkPaymentFailed(ctx, payEntity.OrderID, reason); err != nil {
				return fmt.Errorf("failed to mark payment %s failed: %w", payEntity.OrderID, err)
			}
			if err := s.onPaymentFailedRestoreOrders(ctx, payEntity.OrderID, reason); err != nil {
				return fmt.Errorf("failed to restore orders for failed payment %s: %w", payEntity.OrderID, err)
			}
			if err := s.repo.RecordWebhookEvent(ctx, payEntity.OrderID, eventID); err != nil {
				return fmt.Errorf("failed to record webhook event %s: %w", eventID, err)
			}
		}
	}
	return nil
}

func (s *paymentService) onPaymentCapturedSyncOrders(ctx context.Context, rec *PaymentRecord) error {
	if s.store == nil || rec == nil {
		return nil
	}
	if rec.MasterOrderID != nil && s.store.Packages() != nil {
		if err := s.store.Packages().UpdateMasterOrderPaymentStatus(ctx, *rec.MasterOrderID, "paid", rec.GatewayPaymentID); err != nil {
			return fmt.Errorf("failed to mark master order %s paid: %w", *rec.MasterOrderID, err)
		}
		if s.store.Orders() != nil {
			subs, err := s.store.Orders().ListSubOrdersByMasterOrderID(ctx, *rec.MasterOrderID)
			if err != nil {
				return fmt.Errorf("failed to list sub-orders for master order %s: %w", *rec.MasterOrderID, err)
			}
			var refundErrs []error
			for _, so := range subs {
				if so == nil {
					continue
				}
				// Safe handling for late payment.captured arriving AFTER 20-min order expiry:
				// if an order was already expired/cancelled and its stock restored, trigger an
				// automatic gateway refund instead of overselling or leaving negative stock.
				if so.Status == "cancelled" && so.StockState == models.OrderStockStateRestored && rec.GatewayPaymentID != "" && s.gateway != nil && s.gateway.IsConfigured() {
					if _, rerr := s.gateway.CreateRefund(ctx, rec.GatewayPaymentID, int64(math.Round(so.TotalAmount*100)), map[string]string{
						"order_id": so.ID.String(),
						"reason":   "Auto-refund: payment captured after 20-minute unpaid order expiry",
					}); rerr != nil {
						log.Printf("payment: auto-refund failed for expired order %s (payment %s): %v", so.ID, rec.GatewayPaymentID, rerr)
						refundErrs = append(refundErrs, fmt.Errorf("auto-refund failed for order %s: %w", so.ID, rerr))
					}
				}
			}
			if len(refundErrs) > 0 {
				return errors.Join(refundErrs...)
			}
		}
	}
	return nil
}

func (s *paymentService) onPaymentFailedRestoreOrders(ctx context.Context, gatewayOrderID, reason string) error {
	if s.store == nil {
		return nil
	}
	rec, err := s.repo.GetPaymentByGatewayOrderID(ctx, gatewayOrderID)
	if err != nil {
		return fmt.Errorf("failed to look up payment %s for failure restore: %w", gatewayOrderID, err)
	}
	if rec == nil {
		return nil
	}

	var targetOrders []*models.AdminOrder
	if rec.MasterOrderID != nil && s.store.Orders() != nil {
		subs, serr := s.store.Orders().ListSubOrdersByMasterOrderID(ctx, *rec.MasterOrderID)
		if serr != nil {
			return fmt.Errorf("failed to list sub-orders for failed master order %s: %w", *rec.MasterOrderID, serr)
		}
		targetOrders = subs
		if s.store.Packages() != nil {
			if err := s.store.Packages().UpdateMasterOrderPaymentStatus(ctx, *rec.MasterOrderID, "failed", ""); err != nil {
				return fmt.Errorf("failed to mark master order %s failed: %w", *rec.MasterOrderID, err)
			}
		}
	} else if rec.OrderID != nil && s.store.Orders() != nil {
		ord, _, oerr := s.store.Orders().GetOrder(ctx, *rec.OrderID)
		if oerr != nil {
			return fmt.Errorf("failed to get order %s for failure restore: %w", *rec.OrderID, oerr)
		}
		if ord != nil {
			targetOrders = []*models.AdminOrder{ord}
		}
	}

	var errs []error
	for _, o := range targetOrders {
		if o == nil || o.Status != "pending" {
			continue
		}
		if err := s.store.Orders().TransitionOrderStatus(ctx, o.ID, o.Status, "cancelled", "system", nil, "Payment failed: "+reason); err != nil {
			log.Printf("payment: failed to cancel order %s after payment failure %s: %v", o.ID, gatewayOrderID, err)
			errs = append(errs, fmt.Errorf("failed to cancel order %s: %w", o.ID, err))
			continue
		}
		if s.store.Inventory() != nil {
			if _, rerr := s.store.Inventory().RestoreOrderStock(ctx, o.ID, "webhook", nil, "Payment failed: "+reason, models.LedgerChangeOrderRestore, fmt.Sprintf("webhook_fail:%s:%s", gatewayOrderID, o.ID)); rerr != nil {
				log.Printf("payment: failed to restore stock for order %s after payment failure %s: %v", o.ID, gatewayOrderID, rerr)
				errs = append(errs, fmt.Errorf("failed to restore stock for order %s: %w", o.ID, rerr))
			}
		}
	}
	return errors.Join(errs...)
}

func (s *paymentService) ProcessRefund(ctx context.Context, actorID uuid.UUID, req *RefundInput) (*PaymentRecord, error) {
	if req == nil || req.OrderID == uuid.Nil {
		return nil, errors.New("order_id is required")
	}
	orig, err := s.repo.GetSuccessfulPaymentByOrderID(ctx, req.OrderID)
	if err != nil {
		return nil, err
	}
	refundAmt := req.Amount
	if refundAmt <= 0 || refundAmt > orig.Amount {
		refundAmt = orig.Amount
	}
	if orig.GatewayPaymentID != "" && s.gateway.IsConfigured() {
		rzpRefund, err := s.gateway.CreateRefund(ctx, orig.GatewayPaymentID, int64(math.Round(refundAmt*100)), map[string]string{
			"order_id": req.OrderID.String(),
			"reason":   req.Reason,
		})
		if err != nil {
			return nil, err
		}
		orig.ReferenceNumber = rzpRefund.ID
	}

	refundRec := &PaymentRecord{
		ID:              uuid.New(),
		OrderID:         &req.OrderID,
		MasterOrderID:   orig.MasterOrderID,
		PayerID:         orig.PayerID,
		Amount:          round2(refundAmt),
		PaymentType:     "refund",
		Status:          "successful",
		Gateway:         orig.Gateway,
		ReferenceNumber: orig.ReferenceNumber,
		Notes:           strings.TrimSpace(req.Reason),
		CreatedAt:       time.Now().UTC(),
	}
	if err := s.repo.CreatePaymentRecord(ctx, refundRec); err != nil {
		return nil, err
	}
	return refundRec, nil
}

func (s *paymentService) GetWallet(ctx context.Context, userID uuid.UUID) (*WalletBalance, error) {
	return s.repo.GetVendorWalletSummary(ctx, userID)
}

func (s *paymentService) ListVendorTransactions(ctx context.Context, vendorID uuid.UUID) (map[string]interface{}, error) {
	summary, err := s.repo.GetVendorWalletSummary(ctx, vendorID)
	if err != nil {
		return nil, err
	}
	ledger, err := s.repo.ListVendorLedger(ctx, vendorID)
	if err != nil {
		return nil, err
	}
	payouts, err := s.repo.ListVendorPayoutRequests(ctx, vendorID)
	if err != nil {
		return nil, err
	}
	return map[string]interface{}{
		"wallet":  summary,
		"ledger":  ledger,
		"payouts": payouts,
	}, nil
}

func (s *paymentService) CreditOrderEarnings(ctx context.Context, vendorID, orderID uuid.UUID, grossAmount float64) error {
	if vendorID == uuid.Nil || orderID == uuid.Nil || grossAmount <= 0 {
		return errors.New("invalid vendor/order earnings parameters")
	}
	pct, fixed, err := s.repo.GetOrderCommissionRate(ctx, orderID)
	if err != nil {
		return fmt.Errorf("failed to resolve commission rate for order %s: %w", orderID, err)
	}
	commission := round2((grossAmount * pct / 100.0) + fixed)
	if commission > grossAmount {
		commission = grossAmount
	}
	return s.repo.RecordOrderCompletionEarnings(ctx, vendorID, orderID, round2(grossAmount), commission)
}

func (s *paymentService) RequestPayout(ctx context.Context, vendorID uuid.UUID, req *RequestPayoutInput) (*VendorPayoutRequest, error) {
	if req == nil || req.Amount <= 0 {
		return nil, errors.New("payout amount must be greater than zero")
	}
	wallet, err := s.repo.GetVendorWalletSummary(ctx, vendorID)
	if err != nil {
		return nil, err
	}
	if req.Amount > wallet.Available {
		return nil, fmt.Errorf("requested amount (₹%.2f) exceeds available balance (₹%.2f)", req.Amount, wallet.Available)
	}
	pr := &VendorPayoutRequest{
		ID:         uuid.New(),
		VendorID:   vendorID,
		Amount:     round2(req.Amount),
		Status:     "pending",
		AdminNotes: strings.TrimSpace(req.Notes),
		CreatedAt:  time.Now().UTC(),
		UpdatedAt:  time.Now().UTC(),
	}
	if err := s.repo.CreatePayoutRequest(ctx, pr); err != nil {
		return nil, err
	}
	return pr, nil
}

func (s *paymentService) ListAllPayouts(ctx context.Context, status string) ([]*VendorPayoutRequest, error) {
	return s.repo.ListAllPayoutRequests(ctx, status)
}

func (s *paymentService) ReviewPayout(ctx context.Context, payoutID, adminID uuid.UUID, req *ReviewPayoutInput) (*VendorPayoutRequest, error) {
	if req == nil {
		return nil, errors.New("review payload is required")
	}
	action := strings.ToLower(strings.TrimSpace(req.Action))
	if action != "approve" && action != "reject" && action != "settle" {
		return nil, errors.New("action must be approve, reject, or settle")
	}
	return s.repo.ReviewPayoutRequest(ctx, payoutID, adminID, action, strings.TrimSpace(req.BankReference), strings.TrimSpace(req.AdminNotes))
}

// -----------------------------------------------------------------------------
// HTTP Handlers
// -----------------------------------------------------------------------------

type Handler struct {
	service Service
}

func NewHandler(service Service) *Handler {
	return &Handler{service: service}
}

func (h *Handler) RegisterRoutes(mux *http.ServeMux, authMiddleware func(http.Handler) http.Handler) {
	mux.Handle("GET /api/v1/payments/wallet", authMiddleware(http.HandlerFunc(h.HandleGetWallet)))
	mux.Handle("POST /api/v1/payments/orders", authMiddleware(http.HandlerFunc(h.HandleCreatePaymentOrder)))
	mux.Handle("POST /api/v1/payments/verify", authMiddleware(http.HandlerFunc(h.HandleVerifyPayment)))
	mux.HandleFunc("POST /api/v1/payments/webhook", h.HandleWebhook)

	mux.Handle("GET /api/v1/vendor/wallet/transactions", authMiddleware(http.HandlerFunc(h.HandleListVendorTransactions)))
	mux.Handle("POST /api/v1/vendor/payouts/request", authMiddleware(http.HandlerFunc(h.HandleRequestPayout)))
}

// RegisterAdminRoutes registers admin payout review routes behind adminAuth middleware.
func (h *Handler) RegisterAdminRoutes(mux *http.ServeMux, adminAuth func(http.Handler) http.Handler) {
	mux.Handle("GET /api/v1/admin/finance/payouts", adminAuth(http.HandlerFunc(h.HandleAdminListPayouts)))
	mux.Handle("POST /api/v1/admin/finance/payouts/{id}/review", adminAuth(http.HandlerFunc(h.HandleAdminReviewPayout)))
}

func (h *Handler) HandleGetWallet(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	wallet, err := h.service.GetWallet(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, wallet)
}

func (h *Handler) HandleCreatePaymentOrder(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req CreatePaymentOrderRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid payment order payload", "INVALID_PAYLOAD")
		return
	}
	res, err := h.service.CreatePaymentOrder(r.Context(), uid, &req)
	if err != nil {
		if errors.Is(err, ErrGatewayNotConfigured) {
			response.Error(w, http.StatusServiceUnavailable, "GATEWAY_NOT_CONFIGURED", err.Error())
			return
		}
		response.BadRequest(w, err.Error(), "PAYMENT_ORDER_FAILED")
		return
	}
	response.OK(w, res)
}

func (h *Handler) HandleVerifyPayment(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req VerifyPaymentRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid payment verification payload", "INVALID_PAYLOAD")
		return
	}
	rec, err := h.service.VerifyPayment(r.Context(), uid, &req)
	if err != nil {
		if errors.Is(err, ErrInvalidSignature) {
			response.BadRequest(w, err.Error(), "INVALID_SIGNATURE")
			return
		}
		response.BadRequest(w, err.Error(), "VERIFICATION_FAILED")
		return
	}
	response.OK(w, rec)
}

func (h *Handler) HandleWebhook(w http.ResponseWriter, r *http.Request) {
	raw, err := io.ReadAll(io.LimitReader(r.Body, 1<<20))
	if err != nil {
		response.BadRequest(w, "Failed to read webhook body", "INVALID_BODY")
		return
	}
	sig := r.Header.Get("X-Razorpay-Signature")
	if err := h.service.HandleWebhook(r.Context(), raw, sig); err != nil {
		if errors.Is(err, ErrInvalidSignature) {
			response.Unauthorized(w, "Invalid webhook signature")
			return
		}
		response.BadRequest(w, err.Error(), "WEBHOOK_FAILED")
		return
	}
	response.OK(w, map[string]string{"status": "ok"})
}

func (h *Handler) HandleListVendorTransactions(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	data, err := h.service.ListVendorTransactions(r.Context(), uid)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	response.OK(w, data)
}

func (h *Handler) HandleRequestPayout(w http.ResponseWriter, r *http.Request) {
	claims, ok := middleware.GetClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	uid, _ := uuid.Parse(claims.UserID)
	var req RequestPayoutInput
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid payout payload", "INVALID_PAYLOAD")
		return
	}
	pr, err := h.service.RequestPayout(r.Context(), uid, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "PAYOUT_REQUEST_FAILED")
		return
	}
	response.OK(w, pr)
}

func (h *Handler) HandleAdminListPayouts(w http.ResponseWriter, r *http.Request) {
	status := strings.TrimSpace(r.URL.Query().Get("status"))
	list, err := h.service.ListAllPayouts(r.Context(), status)
	if err != nil {
		response.InternalServerError(w, err.Error())
		return
	}
	if list == nil {
		list = []*VendorPayoutRequest{}
	}
	response.OK(w, map[string]interface{}{"items": list})
}

func (h *Handler) HandleAdminReviewPayout(w http.ResponseWriter, r *http.Request) {
	claims, ok := admin.GetAdminClaims(r)
	if !ok {
		response.Unauthorized(w, "Unauthorized")
		return
	}
	adminID, _ := uuid.Parse(claims.AdminID)
	payoutID, err := uuid.Parse(r.PathValue("id"))
	if err != nil {
		response.BadRequest(w, "Invalid payout ID", "INVALID_ID")
		return
	}
	var req ReviewPayoutInput
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		response.BadRequest(w, "Invalid review payload", "INVALID_PAYLOAD")
		return
	}
	pr, err := h.service.ReviewPayout(r.Context(), payoutID, adminID, &req)
	if err != nil {
		response.BadRequest(w, err.Error(), "PAYOUT_REVIEW_FAILED")
		return
	}
	response.OK(w, pr)
}

// -----------------------------------------------------------------------------
// In-Memory & PostgreSQL Repositories
// -----------------------------------------------------------------------------

type memoryPaymentRepo struct {
	mu         sync.RWMutex
	payments   map[string]*PaymentRecord
	webhooks   map[string]bool
	ledger     []*VendorLedgerEntry
	ledgerKeys map[string]bool
	payouts    map[uuid.UUID]*VendorPayoutRequest
}

func NewMemoryRepository() Repository {
	return &memoryPaymentRepo{
		payments:   make(map[string]*PaymentRecord),
		webhooks:   make(map[string]bool),
		ledgerKeys: make(map[string]bool),
		payouts:    make(map[uuid.UUID]*VendorPayoutRequest),
	}
}

func (r *memoryPaymentRepo) CreatePaymentRecord(ctx context.Context, rec *PaymentRecord) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.payments[rec.GatewayOrderID] = rec
	return nil
}

func (r *memoryPaymentRepo) GetPaymentByGatewayOrderID(ctx context.Context, gatewayOrderID string) (*PaymentRecord, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	rec, ok := r.payments[gatewayOrderID]
	if !ok {
		return nil, errors.New("payment record not found")
	}
	return rec, nil
}

func (r *memoryPaymentRepo) GetSuccessfulPaymentByOrderID(ctx context.Context, orderID uuid.UUID) (*PaymentRecord, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	for _, p := range r.payments {
		if p.OrderID != nil && *p.OrderID == orderID && p.Status == "successful" && p.PaymentType == "order_payment" {
			return p, nil
		}
	}
	return nil, errors.New("no successful payment found for order")
}

func (r *memoryPaymentRepo) MarkPaymentVerified(ctx context.Context, gatewayOrderID, gatewayPaymentID, signature string) (*PaymentRecord, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	rec, ok := r.payments[gatewayOrderID]
	if !ok {
		return nil, errors.New("payment record not found")
	}
	rec.Status = "successful"
	rec.GatewayPaymentID = gatewayPaymentID
	rec.ReferenceNumber = gatewayPaymentID
	return rec, nil
}

func (r *memoryPaymentRepo) MarkPaymentFailed(ctx context.Context, gatewayOrderID, reason string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if rec, ok := r.payments[gatewayOrderID]; ok && rec.Status != "successful" {
		rec.Status = "failed"
		rec.Notes = reason
	}
	return nil
}

func (r *memoryPaymentRepo) HasWebhookEvent(ctx context.Context, eventID string) (bool, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.webhooks[eventID], nil
}

func (r *memoryPaymentRepo) RecordWebhookEvent(ctx context.Context, gatewayOrderID, eventID string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.webhooks[eventID] = true
	if rec, ok := r.payments[gatewayOrderID]; ok {
		rec.WebhookEventID = eventID
	}
	return nil
}

func (r *memoryPaymentRepo) GetVendorWalletSummary(ctx context.Context, vendorID uuid.UUID) (*WalletBalance, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var earned, commission, withdrawn, refunds float64
	for _, e := range r.ledger {
		if e.VendorID != vendorID {
			continue
		}
		switch e.EntryType {
		case "order_credit":
			earned += e.Amount
		case "commission_debit":
			commission += e.Amount
		case "refund_debit":
			refunds += e.Amount
		case "payout_debit":
			withdrawn += e.Amount
		}
	}
	var reserved float64
	for _, p := range r.payouts {
		if p.VendorID == vendorID && (p.Status == "pending" || p.Status == "approved") {
			reserved += p.Amount
		}
	}
	avail := round2(earned - commission - refunds - withdrawn - reserved)
	if avail < 0 {
		avail = 0
	}
	return &WalletBalance{
		UserID:             vendorID,
		Available:          avail,
		Pending:            round2(reserved),
		TotalEarned:        round2(earned),
		CommissionDeducted: round2(commission),
		TotalWithdrawn:     round2(withdrawn),
		Currency:           "INR",
	}, nil
}

func (r *memoryPaymentRepo) ListVendorLedger(ctx context.Context, vendorID uuid.UUID) ([]*VendorLedgerEntry, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var out []*VendorLedgerEntry
	for _, e := range r.ledger {
		if e.VendorID == vendorID {
			out = append(out, e)
		}
	}
	return out, nil
}

func (r *memoryPaymentRepo) RecordOrderCompletionEarnings(ctx context.Context, vendorID, orderID uuid.UUID, grossAmount, commissionAmount float64) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	creditKey := fmt.Sprintf("%s:%s:order_credit", vendorID, orderID)
	if r.ledgerKeys[creditKey] {
		return nil // Prevent duplicate credit
	}
	r.ledgerKeys[creditKey] = true
	r.ledger = append(r.ledger, &VendorLedgerEntry{
		ID:          uuid.New(),
		VendorID:    vendorID,
		OrderID:     &orderID,
		EntryType:   "order_credit",
		Amount:      grossAmount,
		Description: "Completed order gross earnings",
		CreatedAt:   time.Now().UTC(),
	})
	if commissionAmount > 0 {
		commKey := fmt.Sprintf("%s:%s:commission_debit", vendorID, orderID)
		r.ledgerKeys[commKey] = true
		r.ledger = append(r.ledger, &VendorLedgerEntry{
			ID:          uuid.New(),
			VendorID:    vendorID,
			OrderID:     &orderID,
			EntryType:   "commission_debit",
			Amount:      commissionAmount,
			Description: "Platform commission",
			CreatedAt:   time.Now().UTC(),
		})
	}
	return nil
}

func (r *memoryPaymentRepo) RecordOrderRefundDebit(ctx context.Context, vendorID, orderID uuid.UUID, amount float64, reason string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	key := fmt.Sprintf("%s:%s:refund_debit", vendorID, orderID)
	if r.ledgerKeys[key] {
		return nil
	}
	r.ledgerKeys[key] = true
	r.ledger = append(r.ledger, &VendorLedgerEntry{
		ID:          uuid.New(),
		VendorID:    vendorID,
		OrderID:     &orderID,
		EntryType:   "refund_debit",
		Amount:      amount,
		Description: reason,
		CreatedAt:   time.Now().UTC(),
	})
	return nil
}

func (r *memoryPaymentRepo) GetOrderCommissionRate(ctx context.Context, orderID uuid.UUID) (float64, float64, error) {
	return 10.0, 0.0, nil
}

func (r *memoryPaymentRepo) CreatePayoutRequest(ctx context.Context, req *VendorPayoutRequest) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.payouts[req.ID] = req
	return nil
}

func (r *memoryPaymentRepo) ListVendorPayoutRequests(ctx context.Context, vendorID uuid.UUID) ([]*VendorPayoutRequest, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var out []*VendorPayoutRequest
	for _, p := range r.payouts {
		if p.VendorID == vendorID {
			out = append(out, p)
		}
	}
	return out, nil
}

func (r *memoryPaymentRepo) ListAllPayoutRequests(ctx context.Context, status string) ([]*VendorPayoutRequest, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var out []*VendorPayoutRequest
	for _, p := range r.payouts {
		if status == "" || strings.EqualFold(p.Status, status) {
			out = append(out, p)
		}
	}
	return out, nil
}

func (r *memoryPaymentRepo) ReviewPayoutRequest(ctx context.Context, payoutID, adminID uuid.UUID, action, bankRef, notes string) (*VendorPayoutRequest, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	pr, ok := r.payouts[payoutID]
	if !ok {
		return nil, errors.New("payout request not found")
	}
	now := time.Now().UTC()
	pr.ReviewedBy = &adminID
	pr.ReviewedAt = &now
	pr.UpdatedAt = now
	if notes != "" {
		pr.AdminNotes = notes
	}
	if bankRef != "" {
		pr.BankReference = bankRef
	}
	switch action {
	case "approve":
		pr.Status = "approved"
	case "reject":
		pr.Status = "rejected"
	case "settle":
		pr.Status = "settled"
		pr.SettledAt = &now
		key := fmt.Sprintf("%s:%s:payout_debit", pr.VendorID, pr.ID)
		if !r.ledgerKeys[key] {
			r.ledgerKeys[key] = true
			r.ledger = append(r.ledger, &VendorLedgerEntry{
				ID:              uuid.New(),
				VendorID:        pr.VendorID,
				PayoutRequestID: &pr.ID,
				EntryType:       "payout_debit",
				Amount:          pr.Amount,
				Description:     "Settled vendor payout",
				CreatedAt:       now,
			})
		}
	}
	return pr, nil
}

type pgPaymentRepo struct {
	db *sql.DB
}

func NewPostgresRepository(db *sql.DB) Repository {
	return &pgPaymentRepo{db: db}
}

func (r *pgPaymentRepo) CreatePaymentRecord(ctx context.Context, rec *PaymentRecord) error {
	_, err := r.db.ExecContext(ctx, `
		INSERT INTO public.payment_records
			(id, order_id, master_order_id, payer_id, amount, payment_type, status, gateway, gateway_order_id, gateway_payment_id, reference_number, notes, created_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, NULLIF($9, ''), NULLIF($10, ''), NULLIF($11, ''), $12, $13)
	`, rec.ID, rec.OrderID, rec.MasterOrderID, rec.PayerID, rec.Amount, rec.PaymentType, rec.Status, rec.Gateway, rec.GatewayOrderID, rec.GatewayPaymentID, rec.ReferenceNumber, rec.Notes, rec.CreatedAt)
	return err
}

func (r *pgPaymentRepo) GetPaymentByGatewayOrderID(ctx context.Context, gatewayOrderID string) (*PaymentRecord, error) {
	row := r.db.QueryRowContext(ctx, `
		SELECT id, order_id, master_order_id, payer_id, amount, payment_type, status,
		       COALESCE(gateway, 'razorpay'), COALESCE(gateway_order_id, ''), COALESCE(gateway_payment_id, ''),
		       COALESCE(reference_number, ''), COALESCE(notes, ''), created_at
		FROM public.payment_records
		WHERE gateway_order_id = $1
		LIMIT 1
	`, gatewayOrderID)
	rec := &PaymentRecord{}
	if err := row.Scan(&rec.ID, &rec.OrderID, &rec.MasterOrderID, &rec.PayerID, &rec.Amount, &rec.PaymentType, &rec.Status, &rec.Gateway, &rec.GatewayOrderID, &rec.GatewayPaymentID, &rec.ReferenceNumber, &rec.Notes, &rec.CreatedAt); err != nil {
		return nil, err
	}
	return rec, nil
}

func (r *pgPaymentRepo) GetSuccessfulPaymentByOrderID(ctx context.Context, orderID uuid.UUID) (*PaymentRecord, error) {
	row := r.db.QueryRowContext(ctx, `
		SELECT id, order_id, master_order_id, payer_id, amount, payment_type, status,
		       COALESCE(gateway, 'razorpay'), COALESCE(gateway_order_id, ''), COALESCE(gateway_payment_id, ''),
		       COALESCE(reference_number, ''), COALESCE(notes, ''), created_at
		FROM public.payment_records
		WHERE (
			order_id = $1
			OR master_order_id = (SELECT master_order_id FROM public.orders WHERE id = $1)
		)
		  AND payment_type = 'order_payment'
		  AND status = 'successful'
		ORDER BY created_at DESC
		LIMIT 1
	`, orderID)
	rec := &PaymentRecord{}
	if err := row.Scan(&rec.ID, &rec.OrderID, &rec.MasterOrderID, &rec.PayerID, &rec.Amount, &rec.PaymentType, &rec.Status, &rec.Gateway, &rec.GatewayOrderID, &rec.GatewayPaymentID, &rec.ReferenceNumber, &rec.Notes, &rec.CreatedAt); err != nil {
		return nil, err
	}
	return rec, nil
}

func (r *pgPaymentRepo) MarkPaymentVerified(ctx context.Context, gatewayOrderID, gatewayPaymentID, signature string) (*PaymentRecord, error) {
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()

	_, err = tx.ExecContext(ctx, `
		UPDATE public.payment_records
		SET status = 'successful',
		    gateway_payment_id = $2,
		    gateway_signature = $3,
		    reference_number = $2
		WHERE gateway_order_id = $1
	`, gatewayOrderID, gatewayPaymentID, signature)
	if err != nil {
		return nil, err
	}

	if _, err := tx.ExecContext(ctx, `
		UPDATE public.master_orders mo
		SET payment_status = 'paid',
		    payment_expires_at = NULL,
		    updated_at = NOW()
		FROM public.payment_records pr
		WHERE pr.gateway_order_id = $1 AND pr.master_order_id = mo.id
	`, gatewayOrderID); err != nil {
		return nil, fmt.Errorf("failed to mark master order paid for gateway order %s: %w", gatewayOrderID, err)
	}

	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return r.GetPaymentByGatewayOrderID(ctx, gatewayOrderID)
}

func (r *pgPaymentRepo) MarkPaymentFailed(ctx context.Context, gatewayOrderID, reason string) error {
	_, err := r.db.ExecContext(ctx, `
		UPDATE public.payment_records
		SET status = 'failed', notes = $2
		WHERE gateway_order_id = $1 AND status = 'pending'
	`, gatewayOrderID, reason)
	return err
}

func (r *pgPaymentRepo) HasWebhookEvent(ctx context.Context, eventID string) (bool, error) {
	var count int
	err := r.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM public.payment_webhook_events WHERE event_id = $1`, eventID).Scan(&count)
	if err != nil {
		// Graceful fallback if query runs in a legacy schema before payment_webhook_events
		var legacyCount int
		if lerr := r.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM public.payment_records WHERE webhook_event_id = $1`, eventID).Scan(&legacyCount); lerr == nil {
			return legacyCount > 0, nil
		}
		return false, err
	}
	return count > 0, nil
}

func (r *pgPaymentRepo) RecordWebhookEvent(ctx context.Context, gatewayOrderID, eventID string) error {
	_, err := r.db.ExecContext(ctx, `
		INSERT INTO public.payment_webhook_events (event_id, gateway, event_type, gateway_order_id, processing_status, processed_at)
		VALUES ($1, 'razorpay', split_part($1, ':', 1), NULLIF($2, ''), 'processed', NOW())
		ON CONFLICT (event_id) DO NOTHING
	`, eventID, gatewayOrderID)
	if err == nil {
		if _, uerr := r.db.ExecContext(ctx, `UPDATE public.payment_records SET webhook_event_id = $2 WHERE gateway_order_id = $1`, gatewayOrderID, eventID); uerr != nil {
			log.Printf("payment: failed to attach webhook_event_id %s to payment_records for %s: %v", eventID, gatewayOrderID, uerr)
		}
	}
	return err
}

func (r *pgPaymentRepo) GetVendorWalletSummary(ctx context.Context, vendorID uuid.UUID) (*WalletBalance, error) {
	var earned, commission, refunds, withdrawn, reserved, pendingOrders float64
	if err := r.db.QueryRowContext(ctx, `
		SELECT
			COALESCE(SUM(CASE WHEN entry_type = 'order_credit' THEN amount ELSE 0 END), 0),
			COALESCE(SUM(CASE WHEN entry_type = 'commission_debit' THEN amount ELSE 0 END), 0),
			COALESCE(SUM(CASE WHEN entry_type = 'refund_debit' THEN amount ELSE 0 END), 0),
			COALESCE(SUM(CASE WHEN entry_type = 'payout_debit' THEN amount ELSE 0 END), 0)
		FROM public.vendor_ledger_entries
		WHERE vendor_id = $1
	`, vendorID).Scan(&earned, &commission, &refunds, &withdrawn); err != nil {
		return nil, fmt.Errorf("failed to query vendor ledger summary: %w", err)
	}

	if err := r.db.QueryRowContext(ctx, `
		SELECT COALESCE(SUM(amount), 0)
		FROM public.vendor_payout_requests
		WHERE vendor_id = $1 AND status IN ('pending', 'approved')
	`, vendorID).Scan(&reserved); err != nil {
		return nil, fmt.Errorf("failed to query vendor reserved payouts: %w", err)
	}

	if err := r.db.QueryRowContext(ctx, `
		SELECT COALESCE(SUM(total_amount), 0)
		FROM public.orders
		WHERE vendor_id = $1 AND status IN ('confirmed', 'processing', 'in_service', 'ready_for_delivery', 'out_for_delivery', 'shipped')
	`, vendorID).Scan(&pendingOrders); err != nil {
		return nil, fmt.Errorf("failed to query vendor pending orders: %w", err)
	}

	avail := round2(earned - commission - refunds - withdrawn - reserved)
	if avail < 0 {
		avail = 0
	}
	return &WalletBalance{
		UserID:             vendorID,
		Available:          avail,
		Pending:            round2(pendingOrders + reserved),
		TotalEarned:        round2(earned),
		CommissionDeducted: round2(commission),
		TotalWithdrawn:     round2(withdrawn),
		Currency:           "INR",
	}, nil
}

func (r *pgPaymentRepo) ListVendorLedger(ctx context.Context, vendorID uuid.UUID) ([]*VendorLedgerEntry, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT id, vendor_id, order_id, payout_request_id, entry_type, amount, description, created_at
		FROM public.vendor_ledger_entries
		WHERE vendor_id = $1
		ORDER BY created_at DESC
		LIMIT 100
	`, vendorID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var list []*VendorLedgerEntry
	for rows.Next() {
		e := &VendorLedgerEntry{}
		if err := rows.Scan(&e.ID, &e.VendorID, &e.OrderID, &e.PayoutRequestID, &e.EntryType, &e.Amount, &e.Description, &e.CreatedAt); err != nil {
			return nil, err
		}
		list = append(list, e)
	}
	return list, nil
}

func (r *pgPaymentRepo) RecordOrderCompletionEarnings(ctx context.Context, vendorID, orderID uuid.UUID, grossAmount, commissionAmount float64) error {
	_, err := r.db.ExecContext(ctx, `
		INSERT INTO public.vendor_ledger_entries (id, vendor_id, order_id, entry_type, amount, description)
		VALUES ($1, $2, $3, 'order_credit', $4, 'Completed order gross earnings')
		ON CONFLICT DO NOTHING
	`, uuid.New(), vendorID, orderID, grossAmount)
	if err != nil {
		return err
	}
	if commissionAmount > 0 {
		_, err = r.db.ExecContext(ctx, `
			INSERT INTO public.vendor_ledger_entries (id, vendor_id, order_id, entry_type, amount, description)
			VALUES ($1, $2, $3, 'commission_debit', $4, 'Platform commission')
			ON CONFLICT DO NOTHING
		`, uuid.New(), vendorID, orderID, commissionAmount)
	}
	return err
}

func (r *pgPaymentRepo) RecordOrderRefundDebit(ctx context.Context, vendorID, orderID uuid.UUID, amount float64, reason string) error {
	_, err := r.db.ExecContext(ctx, `
		INSERT INTO public.vendor_ledger_entries (id, vendor_id, order_id, entry_type, amount, description)
		VALUES ($1, $2, $3, 'refund_debit', $4, $5)
		ON CONFLICT DO NOTHING
	`, uuid.New(), vendorID, orderID, amount, reason)
	return err
}

func (r *pgPaymentRepo) GetOrderCommissionRate(ctx context.Context, orderID uuid.UUID) (float64, float64, error) {
	var pct, fixed float64
	err := r.db.QueryRowContext(ctx, `
		SELECT cr.commission_percent, cr.fixed_fee
		FROM public.orders o
		LEFT JOIN public.product_listings pl ON pl.id = o.listing_id
		JOIN public.commission_rules cr
		  ON cr.is_active = TRUE
		 AND (cr.category_id = pl.category_id OR cr.category_id IS NULL)
		WHERE o.id = $1
		ORDER BY (cr.category_id IS NULL) ASC, cr.updated_at DESC
		LIMIT 1
	`, orderID).Scan(&pct, &fixed)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return 10.0, 0.0, nil
		}
		return 0.0, 0.0, fmt.Errorf("failed to query commission rule for order %s: %w", orderID, err)
	}
	return pct, fixed, nil
}

func (r *pgPaymentRepo) CreatePayoutRequest(ctx context.Context, req *VendorPayoutRequest) error {
	_, err := r.db.ExecContext(ctx, `
		INSERT INTO public.vendor_payout_requests (id, vendor_id, amount, status, bank_reference, admin_notes, created_at, updated_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
	`, req.ID, req.VendorID, req.Amount, req.Status, req.BankReference, req.AdminNotes, req.CreatedAt, req.UpdatedAt)
	return err
}

func (r *pgPaymentRepo) ListVendorPayoutRequests(ctx context.Context, vendorID uuid.UUID) ([]*VendorPayoutRequest, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT id, vendor_id, amount, status, bank_reference, admin_notes, reviewed_by, reviewed_at, settled_at, created_at, updated_at
		FROM public.vendor_payout_requests
		WHERE vendor_id = $1
		ORDER BY created_at DESC
	`, vendorID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var list []*VendorPayoutRequest
	for rows.Next() {
		p := &VendorPayoutRequest{}
		if err := rows.Scan(&p.ID, &p.VendorID, &p.Amount, &p.Status, &p.BankReference, &p.AdminNotes, &p.ReviewedBy, &p.ReviewedAt, &p.SettledAt, &p.CreatedAt, &p.UpdatedAt); err != nil {
			return nil, err
		}
		list = append(list, p)
	}
	return list, nil
}

func (r *pgPaymentRepo) ListAllPayoutRequests(ctx context.Context, status string) ([]*VendorPayoutRequest, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT p.id, p.vendor_id, COALESCE(u.full_name, ''), p.amount, p.status, p.bank_reference, p.admin_notes, p.reviewed_by, p.reviewed_at, p.settled_at, p.created_at, p.updated_at
		FROM public.vendor_payout_requests p
		LEFT JOIN public.app_users u ON u.id = p.vendor_id
		WHERE ($1 = '' OR p.status = $1)
		ORDER BY p.created_at DESC
	`, status)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var list []*VendorPayoutRequest
	for rows.Next() {
		p := &VendorPayoutRequest{}
		if err := rows.Scan(&p.ID, &p.VendorID, &p.VendorName, &p.Amount, &p.Status, &p.BankReference, &p.AdminNotes, &p.ReviewedBy, &p.ReviewedAt, &p.SettledAt, &p.CreatedAt, &p.UpdatedAt); err != nil {
			return nil, err
		}
		list = append(list, p)
	}
	return list, nil
}

func (r *pgPaymentRepo) ReviewPayoutRequest(ctx context.Context, payoutID, adminID uuid.UUID, action, bankRef, notes string) (*VendorPayoutRequest, error) {
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()

	var vendorID uuid.UUID
	var amount float64
	if err := tx.QueryRowContext(ctx, `SELECT vendor_id, amount FROM public.vendor_payout_requests WHERE id = $1`, payoutID).Scan(&vendorID, &amount); err != nil {
		return nil, err
	}

	newStatus := "approved"
	if action == "reject" {
		newStatus = "rejected"
	} else if action == "settle" {
		newStatus = "settled"
	}

	_, err = tx.ExecContext(ctx, `
		UPDATE public.vendor_payout_requests
		SET status = $2,
		    bank_reference = COALESCE(NULLIF($3, ''), bank_reference),
		    admin_notes = COALESCE(NULLIF($4, ''), admin_notes),
		    reviewed_by = $5,
		    reviewed_at = pg_catalog.now(),
		    settled_at = CASE WHEN $2 = 'settled' THEN pg_catalog.now() ELSE settled_at END,
		    updated_at = pg_catalog.now()
		WHERE id = $1
	`, payoutID, newStatus, bankRef, notes, adminID)
	if err != nil {
		return nil, err
	}

	if newStatus == "settled" {
		_, err = tx.ExecContext(ctx, `
			INSERT INTO public.vendor_ledger_entries (id, vendor_id, payout_request_id, entry_type, amount, description)
			VALUES ($1, $2, $3, 'payout_debit', $4, 'Settled vendor payout')
			ON CONFLICT DO NOTHING
		`, uuid.New(), vendorID, payoutID, amount)
		if err != nil {
			return nil, err
		}
		_, err = tx.ExecContext(ctx, `
			INSERT INTO public.payment_records (id, payer_id, amount, payment_type, status, gateway, reference_number, notes)
			VALUES ($1, $2, $3, 'vendor_payout', 'successful', 'bank_transfer', $4, $5)
		`, uuid.New(), vendorID, amount, bankRef, notes)
		if err != nil {
			return nil, err
		}
	}

	if err := tx.Commit(); err != nil {
		return nil, err
	}

	var out VendorPayoutRequest
	err = r.db.QueryRowContext(ctx, `
		SELECT id, vendor_id, amount, status, bank_reference, admin_notes, reviewed_by, reviewed_at, settled_at, created_at, updated_at
		FROM public.vendor_payout_requests WHERE id = $1
	`, payoutID).Scan(&out.ID, &out.VendorID, &out.Amount, &out.Status, &out.BankReference, &out.AdminNotes, &out.ReviewedBy, &out.ReviewedAt, &out.SettledAt, &out.CreatedAt, &out.UpdatedAt)
	return &out, err
}

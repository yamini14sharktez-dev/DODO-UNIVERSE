package payment

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

var (
	ErrGatewayNotConfigured = errors.New("razorpay credentials are not configured")
	ErrInvalidSignature     = errors.New("invalid razorpay signature")
)

type RazorpayOrderResponse struct {
	ID       string `json:"id"`
	Entity   string `json:"entity"`
	Amount   int64  `json:"amount"`
	Currency string `json:"currency"`
	Receipt  string `json:"receipt"`
	Status   string `json:"status"`
}

type RazorpayRefundResponse struct {
	ID        string `json:"id"`
	Entity    string `json:"entity"`
	Amount    int64  `json:"amount"`
	PaymentID string `json:"payment_id"`
	Status    string `json:"status"`
}

type RazorpayPaymentEntity struct {
	ID               string `json:"id"`
	OrderID          string `json:"order_id"`
	Status           string `json:"status"` // created, authorized, captured, refunded, failed
	Amount           int64  `json:"amount"`
	Currency         string `json:"currency"`
	Method           string `json:"method"`
	Captured         bool   `json:"captured"`
	ErrorDescription string `json:"error_description"`
}

// GatewayClient abstracts Razorpay HTTP operations for testability.
type GatewayClient interface {
	IsConfigured() bool
	KeyID() string
	CreateOrder(ctx context.Context, amountPaise int64, currency, receipt string) (*RazorpayOrderResponse, error)
	VerifyPaymentSignature(orderID, paymentID, signature string) bool
	VerifyWebhookSignature(rawBody []byte, signature string) bool
	CreateRefund(ctx context.Context, paymentID string, amountPaise int64, notes map[string]string) (*RazorpayRefundResponse, error)
	FetchOrderPayments(ctx context.Context, gatewayOrderID string) ([]RazorpayPaymentEntity, error)
	FetchPayment(ctx context.Context, gatewayPaymentID string) (*RazorpayPaymentEntity, error)
}

type RazorpayClient struct {
	keyID         string
	keySecret     string
	webhookSecret string
	baseURL       string
	httpClient    *http.Client
}

func NewRazorpayClient(keyID, keySecret, webhookSecret, baseURL string, httpClient *http.Client) *RazorpayClient {
	if strings.TrimSpace(baseURL) == "" {
		baseURL = "https://api.razorpay.com/v1"
	}
	if httpClient == nil {
		httpClient = &http.Client{Timeout: 15 * time.Second}
	}
	return &RazorpayClient{
		keyID:         strings.TrimSpace(keyID),
		keySecret:     strings.TrimSpace(keySecret),
		webhookSecret: strings.TrimSpace(webhookSecret),
		baseURL:       strings.TrimRight(strings.TrimSpace(baseURL), "/"),
		httpClient:    httpClient,
	}
}

func (c *RazorpayClient) IsConfigured() bool {
	return c.keyID != "" && c.keySecret != ""
}

func (c *RazorpayClient) KeyID() string {
	return c.keyID
}

func (c *RazorpayClient) authHeader() string {
	creds := base64.StdEncoding.EncodeToString([]byte(c.keyID + ":" + c.keySecret))
	return "Basic " + creds
}

func (c *RazorpayClient) CreateOrder(ctx context.Context, amountPaise int64, currency, receipt string) (*RazorpayOrderResponse, error) {
	if !c.IsConfigured() {
		return nil, ErrGatewayNotConfigured
	}
	if amountPaise <= 0 {
		return nil, errors.New("amount must be greater than zero")
	}
	if strings.TrimSpace(currency) == "" {
		currency = "INR"
	}

	payload := map[string]interface{}{
		"amount":   amountPaise,
		"currency": currency,
		"receipt":  receipt,
	}
	bodyBytes, err := json.Marshal(payload)
	if err != nil {
		return nil, err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.baseURL+"/orders", bytes.NewReader(bodyBytes))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", c.authHeader())

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("razorpay create order failed: %w", err)
	}
	defer resp.Body.Close()

	respBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("razorpay returned HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(respBytes)))
	}

	var out RazorpayOrderResponse
	if err := json.Unmarshal(respBytes, &out); err != nil {
		return nil, err
	}
	return &out, nil
}

func (c *RazorpayClient) VerifyPaymentSignature(orderID, paymentID, signature string) bool {
	if c.keySecret == "" || orderID == "" || paymentID == "" || signature == "" {
		return false
	}
	mac := hmac.New(sha256.New, []byte(c.keySecret))
	_, _ = mac.Write([]byte(orderID + "|" + paymentID))
	expected := hex.EncodeToString(mac.Sum(nil))
	return hmac.Equal([]byte(expected), []byte(strings.TrimSpace(signature)))
}

func (c *RazorpayClient) VerifyWebhookSignature(rawBody []byte, signature string) bool {
	if c.webhookSecret == "" || len(rawBody) == 0 || signature == "" {
		return false
	}
	mac := hmac.New(sha256.New, []byte(c.webhookSecret))
	_, _ = mac.Write(rawBody)
	expected := hex.EncodeToString(mac.Sum(nil))
	return hmac.Equal([]byte(expected), []byte(strings.TrimSpace(signature)))
}

func (c *RazorpayClient) CreateRefund(ctx context.Context, paymentID string, amountPaise int64, notes map[string]string) (*RazorpayRefundResponse, error) {
	if !c.IsConfigured() {
		return nil, ErrGatewayNotConfigured
	}
	if strings.TrimSpace(paymentID) == "" {
		return nil, errors.New("payment_id is required for refund")
	}

	payload := map[string]interface{}{}
	if amountPaise > 0 {
		payload["amount"] = amountPaise
	}
	if len(notes) > 0 {
		payload["notes"] = notes
	}
	bodyBytes, err := json.Marshal(payload)
	if err != nil {
		return nil, err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.baseURL+"/payments/"+strings.TrimSpace(paymentID)+"/refund", bytes.NewReader(bodyBytes))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", c.authHeader())

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("razorpay refund failed: %w", err)
	}
	defer resp.Body.Close()

	respBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("razorpay refund returned HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(respBytes)))
	}

	var out RazorpayRefundResponse
	if err := json.Unmarshal(respBytes, &out); err != nil {
		return nil, err
	}
	return &out, nil
}

func (c *RazorpayClient) FetchOrderPayments(ctx context.Context, gatewayOrderID string) ([]RazorpayPaymentEntity, error) {
	if !c.IsConfigured() {
		return nil, ErrGatewayNotConfigured
	}
	oid := strings.TrimSpace(gatewayOrderID)
	if oid == "" {
		return nil, errors.New("gateway_order_id is required")
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.baseURL+"/orders/"+oid+"/payments", nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", c.authHeader())

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("razorpay fetch order payments failed: %w", err)
	}
	defer resp.Body.Close()

	respBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 16384))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("razorpay fetch order payments returned HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(respBytes)))
	}

	var envelope struct {
		Items []RazorpayPaymentEntity `json:"items"`
	}
	if err := json.Unmarshal(respBytes, &envelope); err != nil {
		return nil, err
	}
	return envelope.Items, nil
}

func (c *RazorpayClient) FetchPayment(ctx context.Context, gatewayPaymentID string) (*RazorpayPaymentEntity, error) {
	if !c.IsConfigured() {
		return nil, ErrGatewayNotConfigured
	}
	pid := strings.TrimSpace(gatewayPaymentID)
	if pid == "" {
		return nil, errors.New("gateway_payment_id is required")
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.baseURL+"/payments/"+pid, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", c.authHeader())

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("razorpay fetch payment failed: %w", err)
	}
	defer resp.Body.Close()

	respBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 8192))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("razorpay fetch payment returned HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(respBytes)))
	}

	var entity RazorpayPaymentEntity
	if err := json.Unmarshal(respBytes, &entity); err != nil {
		return nil, err
	}
	return &entity, nil
}

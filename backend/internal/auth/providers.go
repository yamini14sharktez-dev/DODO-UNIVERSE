package auth

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

// OTPSMSProvider is an optional extension of SMSProvider for template-based
// Indian DLT gateways (such as MSG91 Flow API) that accept the OTP variable directly.
type OTPSMSProvider interface {
	SMSProvider
	SendOTPSMS(ctx context.Context, to, otp, message string) error
}

// MSG91SMSProvider dispatches Indian DLT-compliant SMS OTPs via MSG91 Flow API.
type MSG91SMSProvider struct {
	authKey    string
	templateID string
	senderID   string
	baseURL    string
	httpClient *http.Client
}

// NewMSG91SMSProvider creates a new MSG91 SMS provider.
func NewMSG91SMSProvider(authKey, templateID, senderID, baseURL string, httpClient *http.Client) *MSG91SMSProvider {
	if strings.TrimSpace(baseURL) == "" {
		baseURL = "https://control.msg91.com/api/v5/flow/"
	}
	if httpClient == nil {
		httpClient = &http.Client{Timeout: 10 * time.Second}
	}
	return &MSG91SMSProvider{
		authKey:    strings.TrimSpace(authKey),
		templateID: strings.TrimSpace(templateID),
		senderID:   strings.TrimSpace(senderID),
		baseURL:    strings.TrimSpace(baseURL),
		httpClient: httpClient,
	}
}

// normalizeIndianMobile converts 10-digit or +91 numbers to MSG91's 91XXXXXXXXXX format.
func normalizeIndianMobile(phone string) string {
	digits := strings.Map(func(r rune) rune {
		if r >= '0' && r <= '9' {
			return r
		}
		return -1
	}, strings.TrimSpace(phone))
	if len(digits) == 10 {
		return "91" + digits
	}
	return digits
}

// SendSMS satisfies SMSProvider by forwarding to SendOTPSMS without a separate OTP variable.
func (m *MSG91SMSProvider) SendSMS(ctx context.Context, to, message string) error {
	return m.SendOTPSMS(ctx, to, "", message)
}

// SendOTPSMS dispatches an OTP SMS using MSG91's DLT Flow API.
func (m *MSG91SMSProvider) SendOTPSMS(ctx context.Context, to, otp, message string) error {
	if m.authKey == "" || m.templateID == "" {
		return fmt.Errorf("MSG91_AUTH_KEY and MSG91_TEMPLATE_ID are required")
	}

	mobile := normalizeIndianMobile(to)
	if len(mobile) < 10 {
		return fmt.Errorf("invalid recipient mobile number")
	}

	recipient := map[string]interface{}{
		"mobiles": mobile,
	}
	if strings.TrimSpace(otp) != "" {
		recipient["var1"] = strings.TrimSpace(otp)
		recipient["otp"] = strings.TrimSpace(otp)
	}
	if strings.TrimSpace(message) != "" {
		recipient["message"] = message
	}

	payload := map[string]interface{}{
		"template_id": m.templateID,
		"short_url":   "0",
		"recipients":  []map[string]interface{}{recipient},
	}
	if m.senderID != "" {
		payload["sender"] = m.senderID
	}

	bodyBytes, err := json.Marshal(payload)
	if err != nil {
		return err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, m.baseURL, bytes.NewReader(bodyBytes))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("authkey", m.authKey)

	resp, err := m.httpClient.Do(req)
	if err != nil {
		return fmt.Errorf("msg91 request failed: %w", err)
	}
	defer resp.Body.Close()

	respBody, _ := io.ReadAll(io.LimitReader(resp.Body, 2048))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("msg91 returned HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(respBody)))
	}
	return nil
}

// ResendEmailProvider dispatches transactional OTP emails via Resend's REST API.
type ResendEmailProvider struct {
	apiKey     string
	from       string
	baseURL    string
	httpClient *http.Client
}

// NewResendEmailProvider creates a new Resend email provider.
func NewResendEmailProvider(apiKey, from, baseURL string, httpClient *http.Client) *ResendEmailProvider {
	if strings.TrimSpace(baseURL) == "" {
		baseURL = "https://api.resend.com/emails"
	}
	if httpClient == nil {
		httpClient = &http.Client{Timeout: 10 * time.Second}
	}
	return &ResendEmailProvider{
		apiKey:     strings.TrimSpace(apiKey),
		from:       strings.TrimSpace(from),
		baseURL:    strings.TrimSpace(baseURL),
		httpClient: httpClient,
	}
}

// SendEmail sends a plain-text transactional email via Resend.
func (r *ResendEmailProvider) SendEmail(ctx context.Context, to, subject, body string) error {
	if r.apiKey == "" || r.from == "" {
		return fmt.Errorf("RESEND_API_KEY and EMAIL_FROM are required")
	}

	payload := map[string]interface{}{
		"from":    r.from,
		"to":      []string{strings.TrimSpace(to)},
		"subject": subject,
		"text":    body,
	}
	bodyBytes, err := json.Marshal(payload)
	if err != nil {
		return err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, r.baseURL, bytes.NewReader(bodyBytes))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+r.apiKey)

	resp, err := r.httpClient.Do(req)
	if err != nil {
		return fmt.Errorf("resend request failed: %w", err)
	}
	defer resp.Body.Close()

	respBody, _ := io.ReadAll(io.LimitReader(resp.Body, 2048))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("resend returned HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(respBody)))
	}
	return nil
}

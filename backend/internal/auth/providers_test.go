package auth_test

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"testing"

	"dodo-universe-backend/internal/auth"
)

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) {
	return f(r)
}

func TestMSG91SMSProvider_SuccessAndFailure(t *testing.T) {
	var capturedAuthKey string
	var capturedBody map[string]interface{}

	client := &http.Client{
		Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			capturedAuthKey = r.Header.Get("authkey")
			_ = json.NewDecoder(r.Body).Decode(&capturedBody)
			return &http.Response{
				StatusCode: http.StatusOK,
				Body:       io.NopCloser(strings.NewReader(`{"type":"success"}`)),
				Header:     make(http.Header),
			}, nil
		}),
	}

	prov := auth.NewMSG91SMSProvider("msg91-test-key", "tmpl-123", "DODOUN", "https://control.msg91.com/api/v5/flow/", client)
	if err := prov.SendOTPSMS(context.Background(), "9876543210", "482910", "Your OTP is 482910"); err != nil {
		t.Fatalf("expected MSG91 dispatch success, got: %v", err)
	}
	if capturedAuthKey != "msg91-test-key" {
		t.Fatalf("expected authkey header, got %q", capturedAuthKey)
	}
	if capturedBody["template_id"] != "tmpl-123" || capturedBody["sender"] != "DODOUN" {
		t.Fatalf("unexpected MSG91 payload: %+v", capturedBody)
	}
	recips := capturedBody["recipients"].([]interface{})
	first := recips[0].(map[string]interface{})
	if first["mobiles"] != "919876543210" || first["otp"] != "482910" {
		t.Fatalf("unexpected recipient formatting: %+v", first)
	}

	// Failure status propagates error
	failClient := &http.Client{
		Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			return &http.Response{
				StatusCode: http.StatusUnauthorized,
				Body:       io.NopCloser(strings.NewReader(`{"message":"invalid authkey"}`)),
				Header:     make(http.Header),
			}, nil
		}),
	}
	failProv := auth.NewMSG91SMSProvider("bad", "tmpl", "DODOUN", "https://control.msg91.com/api/v5/flow/", failClient)
	if err := failProv.SendOTPSMS(context.Background(), "9876543210", "111111", "OTP"); err == nil {
		t.Fatalf("expected error on 401 from MSG91")
	}
}

func TestResendEmailProvider_SuccessAndFailure(t *testing.T) {
	var capturedAuth string
	var capturedBody map[string]interface{}

	client := &http.Client{
		Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			capturedAuth = r.Header.Get("Authorization")
			_ = json.NewDecoder(r.Body).Decode(&capturedBody)
			return &http.Response{
				StatusCode: http.StatusOK,
				Body:       io.NopCloser(strings.NewReader(`{"id":"email_123"}`)),
				Header:     make(http.Header),
			}, nil
		}),
	}

	prov := auth.NewResendEmailProvider("re_test_key", "noreply@dodouniverse.com", "https://api.resend.com/emails", client)
	if err := prov.SendEmail(context.Background(), "user@example.com", "Verify Email", "Code: 654321"); err != nil {
		t.Fatalf("expected Resend dispatch success, got: %v", err)
	}
	if capturedAuth != "Bearer re_test_key" {
		t.Fatalf("expected Bearer auth header, got %q", capturedAuth)
	}
	if capturedBody["subject"] != "Verify Email" {
		t.Fatalf("unexpected Resend payload: %+v", capturedBody)
	}
}

func TestOTPProvider_ProductionDisablesDevOTPAndRequiresProviders(t *testing.T) {
	recorder := auth.NewInMemDeliveryRecorder()
	prodOTP := auth.NewOTPProvider(false, "123456", nil, nil, nil, recorder)

	// Dev OTP must NOT verify in production
	hash, err := prodOTP.HashOTP("789012")
	if err != nil {
		t.Fatalf("hash failed: %v", err)
	}
	if prodOTP.VerifyOTP(context.Background(), "9876543210", "123456", hash) {
		t.Fatalf("dev fallback OTP 123456 must never succeed in production")
	}
	if !prodOTP.VerifyOTP(context.Background(), "9876543210", "789012", hash) {
		t.Fatalf("valid hashed OTP should succeed in production")
	}

	// Missing providers in production must return error (and never record to devRecorder)
	if err := prodOTP.SendSMS(context.Background(), "9876543210", "msg", "789012"); err == nil {
		t.Fatalf("expected error when SMS provider is nil in production")
	}
	if _, recorded := recorder.GetLastSMS("9876543210"); recorded {
		t.Fatalf("production OTP must never be recorded to devRecorder")
	}
}

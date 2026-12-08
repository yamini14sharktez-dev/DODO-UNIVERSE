package database

import (
	"context"
	"database/sql"
	"database/sql/driver"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"

	"dodo-universe-backend/internal/config"
	"dodo-universe-backend/internal/models"

	"github.com/google/uuid"
)

type capturedExec struct {
	query string
	args  []driver.NamedValue
}

type stubState struct {
	mu           sync.Mutex
	execs        []capturedExec
	queries      []capturedExec
	returnID     string
	returnNoRows bool
	getRow       []driver.Value
}

type stubDriver struct {
	state *stubState
}

func (d *stubDriver) Open(name string) (driver.Conn, error) {
	return &stubConn{state: d.state}, nil
}

type stubConn struct {
	state *stubState
}

func (c *stubConn) Prepare(query string) (driver.Stmt, error) {
	return nil, errors.New("not implemented")
}
func (c *stubConn) Close() error              { return nil }
func (c *stubConn) Begin() (driver.Tx, error) { return nil, errors.New("not implemented") }

func (c *stubConn) ExecContext(_ context.Context, query string, args []driver.NamedValue) (driver.Result, error) {
	c.state.mu.Lock()
	defer c.state.mu.Unlock()
	c.state.execs = append(c.state.execs, capturedExec{query: query, args: args})
	return driver.RowsAffected(1), nil
}

func (c *stubConn) QueryContext(_ context.Context, query string, args []driver.NamedValue) (driver.Rows, error) {
	c.state.mu.Lock()
	defer c.state.mu.Unlock()
	c.state.queries = append(c.state.queries, capturedExec{query: query, args: args})

	if strings.Contains(query, "RETURNING id") {
		if c.state.returnNoRows {
			return &stubRows{cols: []string{"id"}, rows: nil}, nil
		}
		return &stubRows{
			cols: []string{"id"},
			rows: [][]driver.Value{{c.state.returnID}},
		}, nil
	}

	if strings.Contains(query, "FROM public.global_vendor_registrations gvr") {
		return &stubRows{
			cols: []string{
				"id", "user_id", "full_name", "phone", "email",
				"legal_name", "business_name", "business_type",
				"business_address", "operating_locations", "contact_phone",
				"contact_email", "pan_number", "gst_number",
				"aadhaar_last4", "documents", "form_data", "form_version",
				"status", "rejection_reason", "review_notes",
				"reviewed_by", "reviewed_at", "submitted_at", "created_at", "updated_at",
			},
			rows: [][]driver.Value{c.state.getRow},
		}, nil
	}

	return &stubRows{cols: []string{"ok"}, rows: nil}, nil
}

type stubRows struct {
	cols []string
	rows [][]driver.Value
	idx  int
}

func (r *stubRows) Columns() []string { return r.cols }
func (r *stubRows) Close() error      { return nil }
func (r *stubRows) Next(dest []driver.Value) error {
	if r.idx >= len(r.rows) {
		return io.EOF
	}
	copy(dest, r.rows[r.idx])
	r.idx++
	return nil
}

var (
	stubDriverMu    sync.Mutex
	stubDriverCount int
)

func openStubDB(state *stubState) *sql.DB {
	stubDriverMu.Lock()
	stubDriverCount++
	name := fmt.Sprintf("vendor_stub_%d", stubDriverCount)
	stubDriverMu.Unlock()

	sql.Register(name, &stubDriver{state: state})
	db, err := sql.Open(name, "")
	if err != nil {
		panic(err)
	}
	return db
}

func TestPgVendorRepo_GlobalVendorRegistrationSQLRegression(t *testing.T) {
	ctx := context.Background()
	existingID := uuid.New()
	userID := uuid.New()
	now := time.Now().UTC()

	state := &stubState{
		returnID: existingID.String(),
		getRow: []driver.Value{
			existingID.String(), userID.String(), "Jane Doe", "+919876543210", "jane@example.com",
			"Jane Legal", "Jane Traders", "proprietorship",
			[]byte(`{"street":"123 Main Rd","city":"Hyderabad","latitude":17.44,"longitude":78.34,"coverage_radius_km":10}`),
			"{Hyderabad}", "+919876543210",
			"jane@example.com", "ABCDE1234F", "36ABCDE1234F1Z5",
			"1234", []byte(`[{"doc_type":"kyc_document","url":"vault/kyc.pdf"}]`),
			[]byte(`{"legal_name":"Jane Legal"}`), int64(2),
			"submitted", "", "",
			nil, nil, now, now, now,
		},
	}
	db := openStubDB(state)
	defer db.Close()

	repo := (&PostgresStore{db: db}).Vendor()

	// 1. Test SaveGlobalVendorDraft with nil OperatingLocations
	draft := &models.GlobalVendorRegistration{
		UserID:       userID,
		LegalName:    "Jane Legal",
		BusinessName: "Jane Traders",
		FormData:     json.RawMessage(`{"legal_name":"Jane Legal"}`),
		FormVersion:  2,
	}
	if err := repo.SaveGlobalVendorDraft(ctx, draft); err != nil {
		t.Fatalf("SaveGlobalVendorDraft failed: %v", err)
	}
	if len(state.execs) != 1 {
		t.Fatalf("expected 1 exec for SaveGlobalVendorDraft, got %d", len(state.execs))
	}
	draftQuery := state.execs[0].query
	if count := strings.Count(strings.ToUpper(draftQuery), "WHERE "); count != 1 {
		t.Fatalf("expected exactly 1 WHERE clause in SaveGlobalVendorDraft, got %d", count)
	}
	// Arg 7 (index 6) is operating_locations pq.Array; ensure it is "{}" and not nil
	if state.execs[0].args[6].Value != "{}" {
		t.Fatalf("expected non-nil empty array '{}' for nil OperatingLocations, got %#v", state.execs[0].args[6].Value)
	}

	// 2. Test SubmitGlobalVendorRegistration SQL regression (previously had duplicate WHERE clauses)
	submit := &models.GlobalVendorRegistration{
		UserID:             userID,
		LegalName:          "Jane Legal",
		BusinessName:       "Jane Traders",
		BusinessType:       "proprietorship",
		BusinessAddress:    json.RawMessage(`{"street":"123 Main Rd","city":"Hyderabad","latitude":17.44,"longitude":78.34,"coverage_radius_km":10}`),
		OperatingLocations: []string{"Hyderabad"},
		ContactPhone:       "+919876543210",
		ContactEmail:       "jane@example.com",
		PANNumber:          "ABCDE1234F",
		GSTNumber:          "36ABCDE1234F1Z5",
		AadhaarLast4:       "1234",
		Documents:          json.RawMessage(`[{"doc_type":"kyc_document","url":"vault/kyc.pdf"}]`),
		FormData:           json.RawMessage(`{"legal_name":"Jane Legal"}`),
		FormVersion:        2,
	}
	if err := repo.SubmitGlobalVendorRegistration(ctx, submit); err != nil {
		t.Fatalf("SubmitGlobalVendorRegistration failed: %v", err)
	}
	if len(state.queries) != 1 {
		t.Fatalf("expected 1 QueryRow for SubmitGlobalVendorRegistration, got %d", len(state.queries))
	}
	submitQuery := state.queries[0].query
	consecutiveWhere := regexp.MustCompile(`(?is)\bWHERE\b.*\bWHERE\b`)
	if consecutiveWhere.MatchString(submitQuery) {
		t.Fatalf("regression detected: multiple WHERE clauses in SubmitGlobalVendorRegistration query:\n%s", submitQuery)
	}
	for _, status := range []string{
		"'draft'",
		"'additional_info_required'",
		"'legacy_pending_review'",
		"'rejected'",
		"'reverification_required'",
		"'correction_requested'",
	} {
		if !strings.Contains(submitQuery, status) {
			t.Fatalf("expected status %s in SubmitGlobalVendorRegistration WHERE clause", status)
		}
	}
	if !strings.Contains(submitQuery, "RETURNING id") {
		t.Fatalf("expected RETURNING id in SubmitGlobalVendorRegistration query")
	}
	if submit.ID != existingID {
		t.Fatalf("expected reg.ID to be populated with existing DB ID %s, got %s", existingID, submit.ID)
	}

	// 3. Test SubmitGlobalVendorRegistration returns state error when WHERE prevents update
	state.mu.Lock()
	state.returnNoRows = true
	state.mu.Unlock()
	err := repo.SubmitGlobalVendorRegistration(ctx, submit)
	if err == nil || !strings.Contains(err.Error(), "cannot submit registration in its current state") {
		t.Fatalf("expected state transition error when no rows returned, got %v", err)
	}

	// 4. Test GetGlobalVendorRegistration retrieval
	fetched, err := repo.GetGlobalVendorRegistration(ctx, userID)
	if err != nil {
		t.Fatalf("GetGlobalVendorRegistration failed: %v", err)
	}
	if fetched.ID != existingID || fetched.BusinessName != "Jane Traders" || fetched.Status != "submitted" {
		t.Fatalf("unexpected retrieved registration: %+v", fetched)
	}
	if len(fetched.OperatingLocations) != 1 || fetched.OperatingLocations[0] != "Hyderabad" {
		t.Fatalf("unexpected operating locations: %+v", fetched.OperatingLocations)
	}
}

func TestPgVendorRepo_GlobalVendorRegistrationPostgresIntegration(t *testing.T) {
	if os.Getenv("RUN_POSTGRES_TESTS") != "1" {
		t.Skip("set RUN_POSTGRES_TESTS=1 to run live PostgreSQL integration test")
	}

	_ = config.LoadEnv()
	cfg, err := config.Load()
	if err != nil {
		t.Fatalf("config load failed: %v", err)
	}
	if cfg.DatabaseURL == "" {
		t.Skip("DATABASE_URL is not configured")
	}

	store, err := NewPostgresStore(cfg.DatabaseURL)
	if err != nil {
		t.Fatalf("NewPostgresStore failed: %v", err)
	}
	defer store.Close()

	ctx := context.Background()
	errTestRollback := errors.New("rollback integration test transaction")

	err = store.WithTx(ctx, func(txStore Store) error {
		vendorRepo := txStore.Vendor()

		// 1. Draft -> Update Draft -> Final Submit -> Retrieve
		user1 := &models.User{
			ID:                     uuid.New(),
			Phone:                  fmt.Sprintf("+9199%08d", time.Now().UnixNano()%100000000),
			FullName:               "Test Draft Vendor",
			Role:                   models.RoleProvider,
			IsRegistrationComplete: true,
		}
		if err := txStore.Users().Create(ctx, user1); err != nil {
			return fmt.Errorf("create user1: %w", err)
		}

		draft := &models.GlobalVendorRegistration{
			UserID:       user1.ID,
			LegalName:    "Test Legal Draft",
			BusinessName: "Draft Business",
			PANNumber:    "ABCDE1234F",
			FormData:     json.RawMessage(`{"legal_name":"Test Legal Draft","business_name":"Draft Business"}`),
			FormVersion:  1,
		}
		if err := vendorRepo.SaveGlobalVendorDraft(ctx, draft); err != nil {
			return fmt.Errorf("SaveGlobalVendorDraft (initial): %w", err)
		}

		fetchedDraft, err := vendorRepo.GetGlobalVendorRegistration(ctx, user1.ID)
		if err != nil {
			return fmt.Errorf("GetGlobalVendorRegistration (after draft): %w", err)
		}
		if fetchedDraft.Status != "draft" || fetchedDraft.LegalName != "Test Legal Draft" || fetchedDraft.BusinessName != "Draft Business" {
			return fmt.Errorf("unexpected draft record: %+v", fetchedDraft)
		}

		// Update draft with partial address
		draft.BusinessName = "Updated Draft Business"
		draft.BusinessAddress = json.RawMessage(`{"street":"100 Road","city":"Hyderabad"}`)
		draft.OperatingLocations = []string{"Hyderabad"}
		if err := vendorRepo.SaveGlobalVendorDraft(ctx, draft); err != nil {
			return fmt.Errorf("SaveGlobalVendorDraft (update): %w", err)
		}

		// Final submission (triggers ON CONFLICT (user_id) DO UPDATE ... WHERE ...)
		submitReg := &models.GlobalVendorRegistration{
			UserID:             user1.ID,
			LegalName:          "Test Legal Final",
			BusinessName:       "Final Business Name",
			BusinessType:       "pvt_ltd",
			BusinessAddress:    json.RawMessage(`{"street":"123 Market St","city":"Hyderabad","latitude":17.4401,"longitude":78.3489,"coverage_radius_km":12}`),
			OperatingLocations: []string{"Hyderabad"},
			ContactPhone:       user1.Phone,
			ContactEmail:       "vendor-test@example.com",
			PANNumber:          "ABCDE1234F",
			GSTNumber:          "36ABCDE1234F1Z5",
			Documents:          json.RawMessage(`[{"doc_type":"kyc_document","url":"vault/kyc.pdf","filename":"kyc.pdf"}]`),
			FormData:           json.RawMessage(`{"legal_name":"Test Legal Final","business_name":"Final Business Name","custom_field":"val1"}`),
			FormVersion:        2,
		}
		if err := vendorRepo.SubmitGlobalVendorRegistration(ctx, submitReg); err != nil {
			return fmt.Errorf("SubmitGlobalVendorRegistration (from draft): %w", err)
		}
		if submitReg.ID != fetchedDraft.ID {
			return fmt.Errorf("expected submitted ID %s to match draft ID %s", submitReg.ID, fetchedDraft.ID)
		}

		fetchedFinal, err := vendorRepo.GetGlobalVendorRegistration(ctx, user1.ID)
		if err != nil {
			return fmt.Errorf("GetGlobalVendorRegistration (after submit): %w", err)
		}
		if fetchedFinal.Status != "submitted" || fetchedFinal.SubmittedAt == nil {
			return fmt.Errorf("expected submitted status and timestamp, got status=%s submitted_at=%v", fetchedFinal.Status, fetchedFinal.SubmittedAt)
		}
		if fetchedFinal.BusinessName != "Final Business Name" || fetchedFinal.BusinessType != "pvt_ltd" || fetchedFinal.FormVersion != 2 {
			return fmt.Errorf("unexpected submitted fields: %+v", fetchedFinal)
		}

		// Attempting to submit again while already 'submitted' must be rejected by WHERE guard
		if err := vendorRepo.SubmitGlobalVendorRegistration(ctx, submitReg); err == nil || !strings.Contains(err.Error(), "cannot submit registration in its current state") {
			return fmt.Errorf("expected rejection for duplicate submit while status='submitted', got %v", err)
		}

		// 2. Direct Submit without prior draft
		user2 := &models.User{
			ID:                     uuid.New(),
			Phone:                  fmt.Sprintf("+9198%08d", time.Now().UnixNano()%100000000),
			FullName:               "Test Direct Vendor",
			Role:                   models.RoleProvider,
			IsRegistrationComplete: true,
		}
		if err := txStore.Users().Create(ctx, user2); err != nil {
			return fmt.Errorf("create user2: %w", err)
		}

		directReg := &models.GlobalVendorRegistration{
			UserID:             user2.ID,
			LegalName:          "Direct Legal Name",
			BusinessName:       "Direct Business",
			BusinessType:       "individual",
			BusinessAddress:    json.RawMessage(`{"street":"456 Park Ave","city":"Hyderabad","latitude":17.45,"longitude":78.35,"coverage_radius_km":8}`),
			OperatingLocations: []string{"Hyderabad"},
			ContactPhone:       user2.Phone,
			Documents:          json.RawMessage(`[{"doc_type":"kyc_document","url":"vault/direct_kyc.pdf"}]`),
			FormData:           json.RawMessage(`{"legal_name":"Direct Legal Name"}`),
			FormVersion:        1,
		}
		if err := vendorRepo.SubmitGlobalVendorRegistration(ctx, directReg); err != nil {
			return fmt.Errorf("SubmitGlobalVendorRegistration (direct): %w", err)
		}
		fetchedDirect, err := vendorRepo.GetGlobalVendorRegistration(ctx, user2.ID)
		if err != nil {
			return fmt.Errorf("GetGlobalVendorRegistration (direct): %w", err)
		}
		if fetchedDirect.Status != "submitted" || fetchedDirect.LegalName != "Direct Legal Name" {
			return fmt.Errorf("unexpected direct registration: %+v", fetchedDirect)
		}

		return errTestRollback
	})

	if !errors.Is(err, errTestRollback) {
		t.Fatalf("integration test failed: %v", err)
	}
}

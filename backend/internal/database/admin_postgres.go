package database

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"dodo-universe-backend/internal/models"

	"github.com/google/uuid"
	"github.com/lib/pq"
)

type pgAdminRepo struct {
	db *sql.DB
	tx *sql.Tx
}

func (p *PostgresStore) Admin() AdminRepository {
	return &pgAdminRepo{db: p.db, tx: p.tx}
}

func (r *pgAdminRepo) q() queryExec {
	return getExec(r.db, r.tx)
}

// -----------------------------------------------------------------------------
// 1. Admin Authentication & RBAC
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) FindAdminByID(ctx context.Context, id uuid.UUID) (*models.AdminUser, error) {
	query := `
		SELECT id, email, phone, password_hash, full_name, role, is_active, 
		       failed_login_attempts, locked_until, last_login_at, created_at, updated_at
		FROM public.admin_users
		WHERE id = $1
	`
	u := &models.AdminUser{}
	var roleStr string
	err := r.q().QueryRowContext(ctx, query, id).Scan(
		&u.ID, &u.Email, &u.Phone, &u.PasswordHash, &u.FullName, &roleStr,
		&u.IsActive, &u.FailedLoginAttempts, &u.LockedUntil, &u.LastLoginAt,
		&u.CreatedAt, &u.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, fmt.Errorf("failed to find admin by id: %w", err)
	}
	u.Role = models.AdminRole(roleStr)
	return u, nil
}

func (r *pgAdminRepo) FindAdminByEmailOrPhone(ctx context.Context, identifier string) (*models.AdminUser, error) {
	norm := strings.TrimSpace(strings.ToLower(identifier))
	query := `
		SELECT id, email, phone, password_hash, full_name, role, is_active, 
		       failed_login_attempts, locked_until, last_login_at, created_at, updated_at
		FROM public.admin_users
		WHERE LOWER(email) = $1 OR phone = $1
	`
	u := &models.AdminUser{}
	var roleStr string
	err := r.q().QueryRowContext(ctx, query, norm).Scan(
		&u.ID, &u.Email, &u.Phone, &u.PasswordHash, &u.FullName, &roleStr,
		&u.IsActive, &u.FailedLoginAttempts, &u.LockedUntil, &u.LastLoginAt,
		&u.CreatedAt, &u.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, fmt.Errorf("failed to find admin by identifier: %w", err)
	}
	u.Role = models.AdminRole(roleStr)
	return u, nil
}

func (r *pgAdminRepo) CreateAdmin(ctx context.Context, a *models.AdminUser) error {
	query := `
		INSERT INTO public.admin_users (
			id, email, phone, password_hash, full_name, role, is_active, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
	`
	if a.ID == uuid.Nil {
		a.ID = uuid.New()
	}
	now := time.Now().UTC()
	a.CreatedAt = now
	a.UpdatedAt = now

	_, err := r.q().ExecContext(ctx, query,
		a.ID, a.Email, a.Phone, a.PasswordHash, a.FullName, string(a.Role),
		a.IsActive, a.CreatedAt, a.UpdatedAt,
	)
	if err != nil {
		return fmt.Errorf("failed to create admin user: %w", err)
	}
	return nil
}

func (r *pgAdminRepo) UpdateAdmin(ctx context.Context, a *models.AdminUser) error {
	query := `
		UPDATE public.admin_users
		SET email = $2, phone = $3, full_name = $4, role = $5, is_active = $6,
		    password_hash = $7, failed_login_attempts = $8, locked_until = $9, updated_at = NOW()
		WHERE id = $1
	`
	_, err := r.q().ExecContext(ctx, query,
		a.ID, a.Email, a.Phone, a.FullName, string(a.Role), a.IsActive,
		a.PasswordHash, a.FailedLoginAttempts, a.LockedUntil,
	)
	if err != nil {
		return fmt.Errorf("failed to update admin user: %w", err)
	}
	return nil
}

func (r *pgAdminRepo) ListAdmins(ctx context.Context) ([]*models.AdminUser, error) {
	query := `
		SELECT id, email, phone, full_name, role, is_active, last_login_at, created_at, updated_at
		FROM public.admin_users
		ORDER BY created_at ASC
	`
	rows, err := r.q().QueryContext(ctx, query)
	if err != nil {
		return nil, fmt.Errorf("failed to query admin users: %w", err)
	}
	defer rows.Close()

	var list []*models.AdminUser
	for rows.Next() {
		u := &models.AdminUser{}
		var roleStr string
		if err := rows.Scan(
			&u.ID, &u.Email, &u.Phone, &u.FullName, &roleStr, &u.IsActive,
			&u.LastLoginAt, &u.CreatedAt, &u.UpdatedAt,
		); err != nil {
			return nil, err
		}
		u.Role = models.AdminRole(roleStr)
		list = append(list, u)
	}
	return list, nil
}

func (r *pgAdminRepo) RecordAdminFailedLogin(ctx context.Context, id uuid.UUID, lockUntil *time.Time) error {
	query := `
		UPDATE public.admin_users
		SET failed_login_attempts = failed_login_attempts + 1,
		    locked_until = $2,
		    updated_at = NOW()
		WHERE id = $1
	`
	_, err := r.q().ExecContext(ctx, query, id, lockUntil)
	return err
}

func (r *pgAdminRepo) ResetAdminFailedLogins(ctx context.Context, id uuid.UUID) error {
	now := time.Now().UTC()
	query := `
		UPDATE public.admin_users
		SET failed_login_attempts = 0,
		    locked_until = NULL,
		    last_login_at = $2,
		    updated_at = NOW()
		WHERE id = $1
	`
	_, err := r.q().ExecContext(ctx, query, id, now)
	return err
}

func (r *pgAdminRepo) CreateAdminSession(ctx context.Context, s *models.AdminSession) error {
	query := `
		INSERT INTO public.admin_sessions (id, admin_id, token_hash, expires_at, created_at)
		VALUES ($1, $2, $3, $4, $5)
	`
	_, err := r.q().ExecContext(ctx, query, s.ID, s.AdminID, s.TokenHash, s.ExpiresAt, s.CreatedAt)
	return err
}

func (r *pgAdminRepo) FindAdminSessionByTokenHash(ctx context.Context, tokenHash string) (*models.AdminSession, error) {
	query := `
		SELECT id, admin_id, token_hash, expires_at, created_at, revoked_at
		FROM public.admin_sessions
		WHERE token_hash = $1
	`
	s := &models.AdminSession{}
	err := r.q().QueryRowContext(ctx, query, tokenHash).Scan(
		&s.ID, &s.AdminID, &s.TokenHash, &s.ExpiresAt, &s.CreatedAt, &s.RevokedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	if s.RevokedAt != nil || time.Now().UTC().After(s.ExpiresAt) {
		return nil, ErrSessionAlreadyRevoked
	}
	return s, nil
}

func (r *pgAdminRepo) RevokeAdminSession(ctx context.Context, id uuid.UUID) error {
	query := `UPDATE public.admin_sessions SET revoked_at = NOW() WHERE id = $1`
	_, err := r.q().ExecContext(ctx, query, id)
	return err
}

// -----------------------------------------------------------------------------
// 2. Dashboard KPIs & Aggregations (Live Postgres counts only)
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) GetDashboardMetrics(ctx context.Context) (*models.AdminDashboardMetrics, error) {
	m := &models.AdminDashboardMetrics{}

	// Query live table counts directly without any fabrication
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.app_users`).Scan(&m.TotalPeople)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.vendor_applications WHERE status = 'approved'`).Scan(&m.ActiveVendors)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.vendor_applications WHERE status = 'pending'`).Scan(&m.PendingVendorApplications)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.vendor_category_suggestions WHERE status = 'pending'`).Scan(&m.PendingCategorySuggestions)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.listing_update_requests WHERE status = 'pending'`).Scan(&m.PendingListingUpdates)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.service_categories WHERE category_type NOT IN ('container', 'category_only') OR allow_listings = TRUE`).Scan(&m.TotalServices)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.service_categories`).Scan(&m.TotalCategories)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.product_listings WHERE is_active = TRUE`).Scan(&m.TotalListings)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.orders`).Scan(&m.TotalOrders)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.orders WHERE status = 'pending'`).Scan(&m.PendingOrders)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.orders WHERE status = 'completed'`).Scan(&m.CompletedOrders)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.orders WHERE status = 'cancelled'`).Scan(&m.CancelledOrders)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.quotation_requests WHERE status = 'open'`).Scan(&m.PendingQuoteRequests)
	_ = r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.admin_notifications WHERE is_read = FALSE`).Scan(&m.UnreadNotifications)

	var vol sql.NullFloat64
	_ = r.q().QueryRowContext(ctx, `SELECT SUM(amount) FROM public.payment_records WHERE status = 'successful'`).Scan(&vol)
	if vol.Valid {
		m.TotalPaymentVolume = vol.Float64
	}

	// Fetch recent audit logs
	recent, _, err := r.ListAuditLogs(ctx, "", "", 10, 0)
	if err == nil {
		m.RecentActivity = recent
	} else {
		m.RecentActivity = []*models.AuditLog{}
	}

	return m, nil
}

// -----------------------------------------------------------------------------
// 3. People Management (Unified app_users accounts)
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) ListPeople(ctx context.Context, search string, limit, offset int) ([]*models.User, int64, error) {
	if limit <= 0 {
		limit = 20
	}
	searchClause := ""
	var args []interface{}
	argIdx := 1

	if search != "" {
		searchClause = fmt.Sprintf("WHERE (LOWER(full_name) LIKE $%d OR phone LIKE $%d OR LOWER(email) LIKE $%d)", argIdx, argIdx, argIdx)
		args = append(args, "%"+strings.ToLower(search)+"%")
		argIdx++
	}

	countQuery := fmt.Sprintf("SELECT COUNT(*) FROM public.app_users %s", searchClause)
	var total int64
	if err := r.q().QueryRowContext(ctx, countQuery, args...).Scan(&total); err != nil {
		return nil, 0, err
	}

	query := fmt.Sprintf(`
		SELECT id, phone, phone_confirmed_at, email, email_confirmed_at, full_name, role, is_registration_complete, created_at, updated_at
		FROM public.app_users
		%s
		ORDER BY created_at DESC
		LIMIT $%d OFFSET $%d
	`, searchClause, argIdx, argIdx+1)

	args = append(args, limit, offset)
	rows, err := r.q().QueryContext(ctx, query, args...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()

	var users []*models.User
	for rows.Next() {
		u := &models.User{}
		var roleStr string
		if err := rows.Scan(
			&u.ID, &u.Phone, &u.PhoneConfirmedAt, &u.Email, &u.EmailConfirmedAt,
			&u.FullName, &roleStr, &u.IsRegistrationComplete, &u.CreatedAt, &u.UpdatedAt,
		); err != nil {
			return nil, 0, err
		}
		u.Role = models.UserRole(roleStr)
		users = append(users, u)
	}

	return users, total, nil
}

func (r *pgAdminRepo) GetPersonDetails(ctx context.Context, id uuid.UUID) (*models.User, []*models.AdminOrder, []*models.VendorApplication, []*models.ProductListing, error) {
	// 1. Fetch user
	userQuery := `
		SELECT id, phone, phone_confirmed_at, email, email_confirmed_at, full_name, role, is_registration_complete, created_at, updated_at
		FROM public.app_users
		WHERE id = $1
	`
	u := &models.User{}
	var roleStr string
	err := r.q().QueryRowContext(ctx, userQuery, id).Scan(
		&u.ID, &u.Phone, &u.PhoneConfirmedAt, &u.Email, &u.EmailConfirmedAt,
		&u.FullName, &roleStr, &u.IsRegistrationComplete, &u.CreatedAt, &u.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, nil, nil, nil, ErrNotFound
		}
		return nil, nil, nil, nil, err
	}
	u.Role = models.UserRole(roleStr)

	// 2. Fetch customer & vendor orders
	ordersQuery := `
		SELECT o.id, o.customer_id, cu.full_name, cu.phone, o.vendor_id, vu.full_name, vu.phone,
		       o.listing_id, COALESCE(pl.title, ''), o.status, o.total_amount, o.commission_amount, 
		       o.order_details, o.created_at, o.updated_at
		FROM public.orders o
		LEFT JOIN public.app_users cu ON cu.id = o.customer_id
		LEFT JOIN public.app_users vu ON vu.id = o.vendor_id
		LEFT JOIN public.product_listings pl ON pl.id = o.listing_id
		WHERE o.customer_id = $1 OR o.vendor_id = $1
		ORDER BY o.created_at DESC
		LIMIT 50
	`
	oRows, err := r.q().QueryContext(ctx, ordersQuery, id)
	var orders []*models.AdminOrder
	if err == nil {
		defer oRows.Close()
		for oRows.Next() {
			ao := &models.AdminOrder{}
			var details []byte
			_ = oRows.Scan(
				&ao.ID, &ao.CustomerID, &ao.CustomerName, &ao.CustomerPhone,
				&ao.VendorID, &ao.VendorName, &ao.VendorPhone,
				&ao.ListingID, &ao.ListingTitle, &ao.Status, &ao.TotalAmount, &ao.CommissionAmount,
				&details, &ao.CreatedAt, &ao.UpdatedAt,
			)
			ao.OrderDetails = details
			orders = append(orders, ao)
		}
	}

	// 3. Fetch vendor applications
	appQuery := `
		SELECT va.id, va.user_id, va.business_name, va.business_type, va.status, 
		       va.submitted_data, va.documents, va.created_at, va.updated_at
		FROM public.vendor_applications va
		WHERE va.user_id = $1
		ORDER BY va.created_at DESC
	`
	aRows, err := r.q().QueryContext(ctx, appQuery, id)
	var apps []*models.VendorApplication
	if err == nil {
		defer aRows.Close()
		for aRows.Next() {
			va := &models.VendorApplication{}
			var subData, docs []byte
			_ = aRows.Scan(
				&va.ID, &va.UserID, &va.BusinessName, &va.BusinessType, &va.Status,
				&subData, &docs, &va.CreatedAt, &va.UpdatedAt,
			)
			va.SubmittedData = subData
			va.Documents = docs
			apps = append(apps, va)
		}
	}

	// 4. Fetch vendor product listings
	listQuery := `
		SELECT pl.id, pl.vendor_id, pl.category_id, COALESCE(sc.name, ''), pl.title, pl.description,
		       pl.listing_type, pl.unit_price, pl.pricing_unit, pl.min_order_quantity,
		       pl.has_transportation, pl.transportation_fee, pl.is_active, pl.approval_status,
		       pl.created_at, pl.updated_at
		FROM public.product_listings pl
		LEFT JOIN public.service_categories sc ON sc.id = pl.category_id
		WHERE pl.vendor_id = $1
		ORDER BY pl.created_at DESC
	`
	lRows, err := r.q().QueryContext(ctx, listQuery, id)
	var listings []*models.ProductListing
	if err == nil {
		defer lRows.Close()
		for lRows.Next() {
			pl := &models.ProductListing{}
			_ = lRows.Scan(
				&pl.ID, &pl.VendorID, &pl.CategoryID, &pl.CategoryName, &pl.Title, &pl.Description,
				&pl.ListingType, &pl.UnitPrice, &pl.PricingUnit, &pl.MinOrderQuantity,
				&pl.HasTransportation, &pl.TransportationFee, &pl.IsActive, &pl.ApprovalStatus,
				&pl.CreatedAt, &pl.UpdatedAt,
			)
			listings = append(listings, pl)
		}
	}

	return u, orders, apps, listings, nil
}

func (r *pgAdminRepo) SetPersonStatus(ctx context.Context, id uuid.UUID, isSuspended bool) error {
	newRole := models.RoleUser
	if isSuspended {
		newRole = "suspended"
	}
	_, err := r.q().ExecContext(ctx, "UPDATE public.app_users SET role = $2, updated_at = NOW() WHERE id = $1", id, newRole)
	return err
}

// -----------------------------------------------------------------------------
// 4. Vendor Applications
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) ListVendorApplications(ctx context.Context, status string, limit, offset int) ([]*models.VendorApplication, int64, error) {
	if limit <= 0 {
		limit = 20
	}
	statusClause := ""
	var args []interface{}
	argIdx := 1

	if status != "" {
		statusClause = fmt.Sprintf("WHERE va.status = $%d", argIdx)
		args = append(args, status)
		argIdx++
	}

	countQuery := fmt.Sprintf("SELECT COUNT(*) FROM public.vendor_applications va %s", statusClause)
	var total int64
	if err := r.q().QueryRowContext(ctx, countQuery, args...).Scan(&total); err != nil {
		return nil, 0, err
	}

	query := fmt.Sprintf(`
		SELECT va.id, va.user_id, COALESCE(u.full_name, ''), COALESCE(u.phone, ''), COALESCE(u.email, ''),
		       va.category_id, COALESCE(sc.name, ''), va.business_name, COALESCE(va.business_type, ''), va.status,
		       COALESCE(va.submitted_data, '{}'::jsonb), COALESCE(va.documents, '[]'::jsonb),
		       COALESCE(va.rejection_reason, ''), COALESCE(va.info_request_notes, ''),
		       va.reviewed_by, va.reviewed_at, va.created_at, va.updated_at
		FROM public.vendor_applications va
		LEFT JOIN public.app_users u ON u.id = va.user_id
		LEFT JOIN public.service_categories sc ON sc.id = va.category_id
		%s
		ORDER BY va.created_at DESC
		LIMIT $%d OFFSET $%d
	`, statusClause, argIdx, argIdx+1)

	args = append(args, limit, offset)
	rows, err := r.q().QueryContext(ctx, query, args...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()

	var list []*models.VendorApplication
	for rows.Next() {
		va := &models.VendorApplication{}
		var subData, docs []byte
		var catID, revBy *uuid.UUID
		if err := rows.Scan(
			&va.ID, &va.UserID, &va.UserFullName, &va.UserPhone, &va.UserEmail,
			&catID, &va.CategoryName, &va.BusinessName, &va.BusinessType, &va.Status,
			&subData, &docs, &va.RejectionReason, &va.InfoRequestNotes,
			&revBy, &va.ReviewedAt, &va.CreatedAt, &va.UpdatedAt,
		); err != nil {
			return nil, 0, err
		}
		va.CategoryID = catID
		va.ReviewedBy = revBy
		va.SubmittedData = subData
		va.Documents = docs
		list = append(list, va)
	}

	return list, total, nil
}

func (r *pgAdminRepo) GetVendorApplication(ctx context.Context, id uuid.UUID) (*models.VendorApplication, error) {
	query := `
		SELECT va.id, va.user_id, COALESCE(u.full_name, ''), COALESCE(u.phone, ''), COALESCE(u.email, ''),
		       va.category_id, COALESCE(sc.name, ''), va.business_name, COALESCE(va.business_type, ''), va.status,
		       COALESCE(va.submitted_data, '{}'::jsonb), COALESCE(va.documents, '[]'::jsonb),
		       COALESCE(va.rejection_reason, ''), COALESCE(va.info_request_notes, ''),
		       va.reviewed_by, va.reviewed_at, va.created_at, va.updated_at
		FROM public.vendor_applications va
		LEFT JOIN public.app_users u ON u.id = va.user_id
		LEFT JOIN public.service_categories sc ON sc.id = va.category_id
		WHERE va.id = $1
	`
	va := &models.VendorApplication{}
	var subData, docs []byte
	var catID, revBy *uuid.UUID
	err := r.q().QueryRowContext(ctx, query, id).Scan(
		&va.ID, &va.UserID, &va.UserFullName, &va.UserPhone, &va.UserEmail,
		&catID, &va.CategoryName, &va.BusinessName, &va.BusinessType, &va.Status,
		&subData, &docs, &va.RejectionReason, &va.InfoRequestNotes,
		&revBy, &va.ReviewedAt, &va.CreatedAt, &va.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	va.CategoryID = catID
	va.ReviewedBy = revBy
	va.SubmittedData = subData
	va.Documents = docs
	return va, nil
}

func (r *pgAdminRepo) UpdateVendorApplication(ctx context.Context, app *models.VendorApplication) error {
	now := time.Now().UTC()
	query := `
		UPDATE public.vendor_applications
		SET status = $2, rejection_reason = $3, info_request_notes = $4,
		    reviewed_by = $5, reviewed_at = $6, updated_at = $7
		WHERE id = $1
	`
	_, err := r.q().ExecContext(ctx, query,
		app.ID, app.Status, app.RejectionReason, app.InfoRequestNotes,
		app.ReviewedBy, now, now,
	)
	return err
}

func (r *pgAdminRepo) DeleteVendorApplication(ctx context.Context, id uuid.UUID) error {
	_, err := r.q().ExecContext(ctx, "DELETE FROM public.vendor_applications WHERE id = $1", id)
	return err
}

func (r *pgAdminRepo) ListGlobalVendorRegistrations(ctx context.Context, status string, limit, offset int) ([]*models.GlobalVendorRegistration, int64, error) {
	where := ""
	args := []interface{}{}
	argIdx := 1
	if status != "" {
		where = fmt.Sprintf("WHERE gvr.status = $%d", argIdx)
		args = append(args, status)
		argIdx++
	}

	countQuery := fmt.Sprintf("SELECT COUNT(*) FROM public.global_vendor_registrations gvr %s", where)
	var total int64
	err := r.q().QueryRowContext(ctx, countQuery, args...).Scan(&total)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to count global vendor registrations: %w", err)
	}

	query := fmt.Sprintf(`
		SELECT gvr.id, gvr.user_id, COALESCE(u.full_name, ''), COALESCE(u.phone, ''), COALESCE(u.email, ''),
		       COALESCE(gvr.legal_name, ''), gvr.business_name, COALESCE(gvr.business_type, ''),
		       gvr.business_address, gvr.operating_locations, COALESCE(gvr.contact_phone, ''),
		       COALESCE(gvr.contact_email, ''), COALESCE(gvr.pan_number, ''), COALESCE(gvr.gst_number, ''),
		       COALESCE(gvr.aadhaar_last4, ''), gvr.documents, gvr.status,
		       COALESCE(gvr.rejection_reason, ''), COALESCE(gvr.review_notes, ''),
		       gvr.reviewed_by, gvr.reviewed_at, gvr.submitted_at, gvr.created_at, gvr.updated_at
		FROM public.global_vendor_registrations gvr
		LEFT JOIN public.app_users u ON gvr.user_id = u.id
		%s
		ORDER BY gvr.created_at DESC
		LIMIT $%d OFFSET $%d
	`, where, argIdx, argIdx+1)
	args = append(args, limit, offset)

	rows, err := r.q().QueryContext(ctx, query, args...)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to query global vendor registrations: %w", err)
	}
	defer rows.Close()

	var list []*models.GlobalVendorRegistration
	for rows.Next() {
		reg := &models.GlobalVendorRegistration{}
		var bAddr, docs []byte
		var opLocs []string
		var revBy *uuid.UUID
		if err := rows.Scan(
			&reg.ID, &reg.UserID, &reg.UserFullName, &reg.UserPhone, &reg.UserEmail,
			&reg.LegalName, &reg.BusinessName, &reg.BusinessType,
			&bAddr, pq.Array(&opLocs), &reg.ContactPhone,
			&reg.ContactEmail, &reg.PANNumber, &reg.GSTNumber,
			&reg.AadhaarLast4, &docs, &reg.Status,
			&reg.RejectionReason, &reg.ReviewNotes,
			&revBy, &reg.ReviewedAt, &reg.SubmittedAt, &reg.CreatedAt, &reg.UpdatedAt,
		); err != nil {
			return nil, 0, err
		}
		reg.BusinessAddress = bAddr
		reg.OperatingLocations = opLocs
		reg.Documents = docs
		reg.ReviewedBy = revBy
		list = append(list, reg)
	}
	return list, total, nil
}

func (r *pgAdminRepo) GetGlobalVendorRegistration(ctx context.Context, id uuid.UUID) (*models.GlobalVendorRegistration, error) {
	query := `
		SELECT gvr.id, gvr.user_id, COALESCE(u.full_name, ''), COALESCE(u.phone, ''), COALESCE(u.email, ''),
		       COALESCE(gvr.legal_name, ''), gvr.business_name, COALESCE(gvr.business_type, ''),
		       gvr.business_address, gvr.operating_locations, COALESCE(gvr.contact_phone, ''),
		       COALESCE(gvr.contact_email, ''), COALESCE(gvr.pan_number, ''), COALESCE(gvr.gst_number, ''),
		       COALESCE(gvr.aadhaar_last4, ''), gvr.documents, COALESCE(gvr.form_data, '{}'::jsonb), COALESCE(gvr.form_version, 1),
		       gvr.status,
		       COALESCE(gvr.rejection_reason, ''), COALESCE(gvr.review_notes, ''),
		       gvr.reviewed_by, gvr.reviewed_at, gvr.submitted_at, gvr.created_at, gvr.updated_at
		FROM public.global_vendor_registrations gvr
		LEFT JOIN public.app_users u ON gvr.user_id = u.id
		WHERE gvr.id = $1
	`
	reg := &models.GlobalVendorRegistration{}
	var bAddr, docs, fData []byte
	var opLocs []string
	var revBy *uuid.UUID

	err := r.q().QueryRowContext(ctx, query, id).Scan(
		&reg.ID, &reg.UserID, &reg.UserFullName, &reg.UserPhone, &reg.UserEmail,
		&reg.LegalName, &reg.BusinessName, &reg.BusinessType,
		&bAddr, pq.Array(&opLocs), &reg.ContactPhone,
		&reg.ContactEmail, &reg.PANNumber, &reg.GSTNumber,
		&reg.AadhaarLast4, &docs, &fData, &reg.FormVersion, &reg.Status,
		&reg.RejectionReason, &reg.ReviewNotes,
		&revBy, &reg.ReviewedAt, &reg.SubmittedAt, &reg.CreatedAt, &reg.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, fmt.Errorf("failed to get global vendor registration: %w", err)
	}
	reg.BusinessAddress = bAddr
	reg.OperatingLocations = opLocs
	reg.Documents = docs
	reg.FormData = fData
	reg.ReviewedBy = revBy
	return reg, nil
}

func (r *pgAdminRepo) ReviewGlobalVendorRegistration(ctx context.Context, id uuid.UUID, status, rejectionReason, reviewNotes string, adminID uuid.UUID) error {
	now := time.Now().UTC()
	if status == "rejected" && strings.TrimSpace(rejectionReason) == "" {
		return errors.New("rejection reason is mandatory")
	}

	cur, err := r.GetGlobalVendorRegistration(ctx, id)
	if err != nil {
		return err
	}

	var userID uuid.UUID
	if status == "rejected" {
		err = r.q().QueryRowContext(ctx, `
			UPDATE public.global_vendor_registrations
			SET status = $2, rejection_reason = $3, review_notes = $4,
			    reviewed_by = $5, reviewed_at = $6, updated_at = $6
			WHERE id = $1
			RETURNING user_id
		`, id, status, rejectionReason, reviewNotes, adminID, now).Scan(&userID)
		if err != nil {
			return fmt.Errorf("failed to update global registration review: %w", err)
		}

		_, _ = r.q().ExecContext(ctx, "UPDATE public.app_users SET role = 'customer', updated_at = NOW() WHERE id = $1", userID)
		_, _ = r.q().ExecContext(ctx, "UPDATE public.product_listings SET is_active = FALSE WHERE vendor_id = $1", userID)

		_, _ = r.q().ExecContext(ctx, `
			INSERT INTO public.global_vendor_registration_history (
				registration_id, user_id, action, previous_status, new_status, reason, notes,
				form_version, form_data_snapshot, actor_type, actor_id, created_at
			) VALUES ($1, $2, 'rejected', $3, 'rejected', $4, $5, $6, $7, 'admin', $8, $9)
		`, id, userID, cur.Status, rejectionReason, reviewNotes, cur.FormVersion, cur.FormData, adminID, now)

		metaJSON, _ := json.Marshal(map[string]interface{}{
			"rejection_reason": rejectionReason,
			"rejected_at":      now.Format(time.RFC3339),
			"registration_id":  id.String(),
		})
		_, _ = r.q().ExecContext(ctx, `
			INSERT INTO public.vendor_notifications (
				user_id, notification_type, title, message, metadata, is_read, action_type, created_at
			) VALUES ($1, 'registration_rejected', $2, $3, $4, FALSE, 'edit_registration', $5)
		`, userID, "Your Global Vendor Registration needs correction",
			fmt.Sprintf("Your registration has been reviewed by our Admin team and could not be approved. Reason: %s. Please review the reason, make the required corrections and resubmit your registration.", rejectionReason),
			metaJSON, now)

	} else if status == "approved" {
		err = r.q().QueryRowContext(ctx, `
			UPDATE public.global_vendor_registrations
			SET status = 'approved', review_notes = $2, rejection_reason = '',
			    last_approved_form_version = form_version,
			    reviewed_by = $3, reviewed_at = $4, updated_at = $4
			WHERE id = $1
			RETURNING user_id
		`, id, reviewNotes, adminID, now).Scan(&userID)
		if err != nil {
			return fmt.Errorf("failed to update global registration review: %w", err)
		}

		_, _ = r.q().ExecContext(ctx, "UPDATE public.app_users SET role = 'provider', updated_at = NOW() WHERE id = $1", userID)

		_, _ = r.q().ExecContext(ctx, `
			INSERT INTO public.global_vendor_registration_history (
				registration_id, user_id, action, previous_status, new_status, notes,
				form_version, form_data_snapshot, actor_type, actor_id, created_at
			) VALUES ($1, $2, 'approved', $3, 'approved', $4, $5, $6, 'admin', $7, $8)
		`, id, userID, cur.Status, reviewNotes, cur.FormVersion, cur.FormData, adminID, now)

		_, _ = r.q().ExecContext(ctx, `
			INSERT INTO public.vendor_notifications (
				user_id, notification_type, title, message, metadata, is_read, action_type, created_at
			) VALUES ($1, 'registration_approved', $2, $3, '{}'::jsonb, FALSE, 'view_status', $4)
		`, userID, "Global Vendor Registration Approved",
			"Congratulations! Your Global Vendor Registration has been approved. You can now apply for service categories and publish listings.",
			now)
	} else {
		err = r.q().QueryRowContext(ctx, `
			UPDATE public.global_vendor_registrations
			SET status = $2, rejection_reason = $3, review_notes = $4,
			    reviewed_by = $5, reviewed_at = $6, updated_at = $6
			WHERE id = $1
			RETURNING user_id
		`, id, status, rejectionReason, reviewNotes, adminID, now).Scan(&userID)
		if err != nil {
			return fmt.Errorf("failed to update global registration review: %w", err)
		}
	}
	return nil
}

func (r *pgAdminRepo) SuspendGlobalVendorRegistration(ctx context.Context, id uuid.UUID, reason string, adminID uuid.UUID) error {
	if strings.TrimSpace(reason) == "" {
		return errors.New("suspension reason is mandatory")
	}
	cur, err := r.GetGlobalVendorRegistration(ctx, id)
	if err != nil {
		return err
	}
	if cur.Status != "approved" {
		return fmt.Errorf("cannot suspend vendor in %s status; vendor must be approved first", cur.Status)
	}

	now := time.Now().UTC()
	var userID uuid.UUID
	err = r.q().QueryRowContext(ctx, `
		UPDATE public.global_vendor_registrations
		SET status = 'suspended', suspended_at = $2, rejection_reason = $3,
		    reviewed_by = $4, updated_at = $2
		WHERE id = $1
		RETURNING user_id
	`, id, now, reason, adminID).Scan(&userID)
	if err != nil {
		return fmt.Errorf("failed to suspend global vendor registration: %w", err)
	}

	_, _ = r.q().ExecContext(ctx, "UPDATE public.app_users SET role = 'customer', updated_at = NOW() WHERE id = $1", userID)
	_, _ = r.q().ExecContext(ctx, "UPDATE public.product_listings SET is_active = FALSE WHERE vendor_id = $1", userID)

	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.global_vendor_registration_history (
			registration_id, user_id, action, previous_status, new_status, reason,
			form_version, form_data_snapshot, actor_type, actor_id, created_at
		) VALUES ($1, $2, 'suspended', 'approved', 'suspended', $3, $4, $5, 'admin', $6, $7)
	`, id, userID, reason, cur.FormVersion, cur.FormData, adminID, now)

	metaJSON, _ := json.Marshal(map[string]interface{}{
		"suspension_reason": reason,
		"suspended_at":      now.Format(time.RFC3339),
	})
	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.vendor_notifications (
			user_id, notification_type, title, message, metadata, is_read, action_type, created_at
		) VALUES ($1, 'registration_suspended', $2, $3, $4, FALSE, 'view_status', $5)
	`, userID, "Global Vendor Registration Suspended",
		fmt.Sprintf("Your vendor registration has been suspended by Admin. Reason: %s. All vendor services are temporarily unavailable.", reason),
		metaJSON, now)

	return nil
}

func (r *pgAdminRepo) UnsuspendGlobalVendorRegistration(ctx context.Context, id uuid.UUID, notes string, adminID uuid.UUID) error {
	cur, err := r.GetGlobalVendorRegistration(ctx, id)
	if err != nil {
		return err
	}
	if cur.Status != "suspended" {
		return fmt.Errorf("cannot unsuspend vendor in %s status; vendor must be suspended", cur.Status)
	}

	now := time.Now().UTC()
	var userID uuid.UUID
	err = r.q().QueryRowContext(ctx, `
		UPDATE public.global_vendor_registrations
		SET status = 'approved', unsuspended_at = $2, rejection_reason = '', review_notes = $3,
		    reviewed_by = $4, updated_at = $2
		WHERE id = $1
		RETURNING user_id
	`, id, now, notes, adminID).Scan(&userID)
	if err != nil {
		return fmt.Errorf("failed to unsuspend global vendor registration: %w", err)
	}

	_, _ = r.q().ExecContext(ctx, "UPDATE public.app_users SET role = 'provider', updated_at = NOW() WHERE id = $1", userID)

	// Restore ONLY eligible listings where listing is approved AND the vendor's stage 2 service application is approved!
	_, _ = r.q().ExecContext(ctx, `
		UPDATE public.product_listings pl
		SET is_active = TRUE
		FROM public.vendor_applications va
		WHERE pl.vendor_id = $1
		  AND pl.approval_status = 'approved'
		  AND va.user_id = pl.vendor_id
		  AND va.status = 'approved'
		  AND (va.category_id = pl.category_id OR va.category_id IS NULL)
	`, userID)

	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.global_vendor_registration_history (
			registration_id, user_id, action, previous_status, new_status, notes,
			form_version, form_data_snapshot, actor_type, actor_id, created_at
		) VALUES ($1, $2, 'unsuspended', 'suspended', 'approved', $3, $4, $5, 'admin', $6, $7)
	`, id, userID, notes, cur.FormVersion, cur.FormData, adminID, now)

	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.vendor_notifications (
			user_id, notification_type, title, message, metadata, is_read, action_type, created_at
		) VALUES ($1, 'registration_unsuspended', $2, $3, '{}'::jsonb, FALSE, 'view_status', $4)
	`, userID, "Vendor Account Reinstated",
		"Your vendor registration has been unsuspended. Your approved services and listings are active again.",
		now)

	return nil
}

func (r *pgAdminRepo) RequestGlobalVendorCorrection(ctx context.Context, req *models.GlobalVendorCorrectionRequest) error {
	if strings.TrimSpace(req.Reason) == "" {
		return errors.New("correction reason is mandatory")
	}
	if strings.TrimSpace(req.FieldID) == "" {
		return errors.New("field_id is required")
	}
	cur, err := r.GetGlobalVendorRegistration(ctx, req.RegistrationID)
	if err != nil {
		return err
	}

	now := time.Now().UTC()
	req.ID = uuid.New()
	req.CreatedAt = now
	req.UpdatedAt = now
	req.Status = "pending"
	req.UserID = cur.UserID

	prevValJSON := []byte("null")
	if len(cur.FormData) > 0 {
		var fMap map[string]interface{}
		if err := json.Unmarshal(cur.FormData, &fMap); err == nil {
			if v, ok := fMap[req.FieldID]; ok {
				prevValJSON, _ = json.Marshal(v)
			}
		}
	}
	req.PreviousValue = prevValJSON

	_, err = r.q().ExecContext(ctx, `
		INSERT INTO public.global_vendor_correction_requests (
			id, registration_id, user_id, admin_id, field_id, field_label, reason,
			status, previous_value, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, 'pending', $8, $9, $9)
	`, req.ID, req.RegistrationID, req.UserID, req.AdminID, req.FieldID, req.FieldLabel, req.Reason, prevValJSON, now)
	if err != nil {
		return fmt.Errorf("failed to create correction request: %w", err)
	}

	_, _ = r.q().ExecContext(ctx, `
		UPDATE public.global_vendor_registrations
		SET status = 'correction_requested', correction_notes = $2, updated_at = $3
		WHERE id = $1
	`, req.RegistrationID, req.Reason, now)

	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.global_vendor_registration_history (
			registration_id, user_id, action, previous_status, new_status, reason,
			form_version, form_data_snapshot, actor_type, actor_id, created_at
		) VALUES ($1, $2, 'correction_requested', $3, 'correction_requested', $4, $5, $6, 'admin', $7, $8)
	`, req.RegistrationID, req.UserID, cur.Status, req.Reason, cur.FormVersion, cur.FormData, req.AdminID, now)

	metaJSON, _ := json.Marshal(map[string]interface{}{
		"field_id":        req.FieldID,
		"field_label":     req.FieldLabel,
		"reason":          req.Reason,
		"registration_id": req.RegistrationID.String(),
	})
	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.vendor_notifications (
			user_id, notification_type, title, message, metadata, is_read, action_type, created_at
		) VALUES ($1, 'registration_correction_requested', $2, $3, $4, FALSE, 'review_correction', $5)
	`, req.UserID, "Information Correction Requested",
		fmt.Sprintf("Admin requested correction for '%s'. Reason: %s", req.FieldLabel, req.Reason),
		metaJSON, now)

	return nil
}

func (r *pgAdminRepo) ListGlobalVendorCorrections(ctx context.Context, registrationID uuid.UUID) ([]*models.GlobalVendorCorrectionRequest, error) {
	rows, err := r.q().QueryContext(ctx, `
		SELECT id, registration_id, user_id, admin_id, field_id, field_label, reason,
		       status, COALESCE(previous_value, 'null'::jsonb), COALESCE(proposed_value, 'null'::jsonb),
		       reviewed_at, created_at, updated_at
		FROM public.global_vendor_correction_requests
		WHERE registration_id = $1
		ORDER BY created_at DESC
	`, registrationID)
	if err != nil {
		return nil, fmt.Errorf("failed to list correction requests: %w", err)
	}
	defer rows.Close()

	var list []*models.GlobalVendorCorrectionRequest
	for rows.Next() {
		c := &models.GlobalVendorCorrectionRequest{}
		var prevVal, propVal []byte
		if err := rows.Scan(
			&c.ID, &c.RegistrationID, &c.UserID, &c.AdminID, &c.FieldID, &c.FieldLabel, &c.Reason,
			&c.Status, &prevVal, &propVal, &c.ReviewedAt, &c.CreatedAt, &c.UpdatedAt,
		); err != nil {
			return nil, err
		}
		c.PreviousValue = prevVal
		c.ProposedValue = propVal
		list = append(list, c)
	}
	return list, nil
}

func (r *pgAdminRepo) ReviewGlobalVendorCorrection(ctx context.Context, correctionID uuid.UUID, confirmed bool, adminID uuid.UUID) error {
	now := time.Now().UTC()
	var regID, userID uuid.UUID
	var fieldID string
	var propVal []byte

	err := r.q().QueryRowContext(ctx, `
		SELECT registration_id, user_id, field_id, COALESCE(proposed_value, 'null'::jsonb)
		FROM public.global_vendor_correction_requests
		WHERE id = $1
	`, correctionID).Scan(&regID, &userID, &fieldID, &propVal)
	if err != nil {
		return fmt.Errorf("correction request not found: %w", err)
	}

	newStatus := "rejected"
	if confirmed {
		newStatus = "confirmed"
	}

	_, err = r.q().ExecContext(ctx, `
		UPDATE public.global_vendor_correction_requests
		SET status = $2, reviewed_at = $3, updated_at = $3
		WHERE id = $1
	`, correctionID, newStatus, now)
	if err != nil {
		return fmt.Errorf("failed to update correction request: %w", err)
	}

	if confirmed {
		_, _ = r.q().ExecContext(ctx, `
			UPDATE public.global_vendor_registrations
			SET status = 'approved', updated_at = $2
			WHERE id = $1
		`, regID, now)

		_, _ = r.q().ExecContext(ctx, `
			INSERT INTO public.global_vendor_registration_history (
				registration_id, user_id, action, previous_status, new_status, notes,
				actor_type, actor_id, created_at
			) VALUES ($1, $2, 'correction_confirmed', 'correction_submitted', 'approved', $3, 'admin', $4, $5)
		`, regID, userID, fmt.Sprintf("Admin confirmed correction for %s", fieldID), adminID, now)

		_, _ = r.q().ExecContext(ctx, `
			INSERT INTO public.vendor_notifications (
				user_id, notification_type, title, message, metadata, is_read, action_type, created_at
			) VALUES ($1, 'correction_confirmed', $2, $3, '{}'::jsonb, FALSE, 'view_status', $4)
		`, userID, "Correction Confirmed & Registration Approved",
			fmt.Sprintf("Your submitted correction for %s was reviewed and confirmed by Admin.", fieldID), now)
	}

	return nil
}

func (r *pgAdminRepo) DirectEditGlobalVendorRegistration(ctx context.Context, registrationID uuid.UUID, reason string, changes map[string]interface{}, adminID uuid.UUID, adminName string) error {
	if strings.TrimSpace(reason) == "" {
		return errors.New("reason is mandatory for direct admin editing")
	}
	cur, err := r.GetGlobalVendorRegistration(ctx, registrationID)
	if err != nil {
		return err
	}

	now := time.Now().UTC()
	changesJSON, _ := json.Marshal(changes)

	var currentData map[string]interface{}
	if len(cur.FormData) > 0 {
		_ = json.Unmarshal(cur.FormData, &currentData)
	}
	if currentData == nil {
		currentData = make(map[string]interface{})
	}
	for k, v := range changes {
		currentData[k] = v
	}
	mergedJSON, _ := json.Marshal(currentData)

	_, err = r.q().ExecContext(ctx, `
		UPDATE public.global_vendor_registrations
		SET form_data = $2, updated_at = $3
		WHERE id = $1
	`, registrationID, mergedJSON, now)
	if err != nil {
		return fmt.Errorf("failed to apply direct edit: %w", err)
	}

	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.global_vendor_admin_edits (
			registration_id, admin_id, admin_name, reason, changes, created_at
		) VALUES ($1, $2, $3, $4, $5, $6)
	`, registrationID, adminID, adminName, reason, changesJSON, now)

	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.global_vendor_registration_history (
			registration_id, user_id, action, previous_status, new_status, reason,
			form_version, form_data_snapshot, changed_fields, actor_type, actor_id, actor_name, created_at
		) VALUES ($1, $2, 'admin_direct_edit', $3, $3, $4, $5, $6, $7, 'admin', $8, $9, $10)
	`, registrationID, cur.UserID, cur.Status, reason, cur.FormVersion, mergedJSON, changesJSON, adminID, adminName, now)

	metaJSON, _ := json.Marshal(map[string]interface{}{
		"reason":    reason,
		"changes":   changes,
		"edited_by": adminName,
		"edited_at": now.Format(time.RFC3339),
	})
	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.vendor_notifications (
			user_id, notification_type, title, message, metadata, is_read, action_type, created_at
		) VALUES ($1, 'admin_direct_edit', $2, $3, $4, FALSE, 'view_status', $5)
	`, cur.UserID, "Registration Details Updated by Admin",
		fmt.Sprintf("Your registration details were modified directly by Admin (%s). Reason: %s", adminName, reason),
		metaJSON, now)

	return nil
}

func (r *pgAdminRepo) ListGlobalVendorHistory(ctx context.Context, registrationID uuid.UUID) ([]*models.GlobalVendorRegistrationHistory, error) {
	rows, err := r.q().QueryContext(ctx, `
		SELECT id, registration_id, user_id, action, COALESCE(previous_status, ''), new_status,
		       COALESCE(reason, ''), COALESCE(notes, ''), form_version,
		       COALESCE(form_data_snapshot, '{}'::jsonb), COALESCE(changed_fields, '[]'::jsonb),
		       actor_type, actor_id, COALESCE(actor_name, ''), created_at
		FROM public.global_vendor_registration_history
		WHERE registration_id = $1
		ORDER BY created_at DESC
	`, registrationID)
	if err != nil {
		return nil, fmt.Errorf("failed to query registration history: %w", err)
	}
	defer rows.Close()

	var list []*models.GlobalVendorRegistrationHistory
	for rows.Next() {
		h := &models.GlobalVendorRegistrationHistory{}
		var fSnap, cFields []byte
		var aID *uuid.UUID
		if err := rows.Scan(
			&h.ID, &h.RegistrationID, &h.UserID, &h.Action, &h.PreviousStatus, &h.NewStatus,
			&h.Reason, &h.Notes, &h.FormVersion, &fSnap, &cFields,
			&h.ActorType, &aID, &h.ActorName, &h.CreatedAt,
		); err != nil {
			return nil, err
		}
		h.FormDataSnapshot = fSnap
		h.ChangedFields = cFields
		h.ActorID = aID
		list = append(list, h)
	}
	return list, nil
}

func (r *pgAdminRepo) TriggerGlobalFormReverification(ctx context.Context, formVersion int, deadline *time.Time, reason string, adminID uuid.UUID) (int, error) {
	now := time.Now().UTC()
	rows, err := r.q().QueryContext(ctx, `
		SELECT id, user_id, form_version, form_data
		FROM public.global_vendor_registrations
		WHERE status = 'approved' AND (form_version < $1 OR last_approved_form_version < $1)
	`, formVersion)
	if err != nil {
		return 0, fmt.Errorf("failed to query affected vendors: %w", err)
	}
	defer rows.Close()

	type affectedVendor struct {
		id     uuid.UUID
		userID uuid.UUID
		fVer   int
		fData  []byte
	}
	var vendors []affectedVendor
	for rows.Next() {
		var v affectedVendor
		if err := rows.Scan(&v.id, &v.userID, &v.fVer, &v.fData); err == nil {
			vendors = append(vendors, v)
		}
	}

	for _, v := range vendors {
		_, _ = r.q().ExecContext(ctx, `
			UPDATE public.global_vendor_registrations
			SET status = 'reverification_required', updated_at = $2
			WHERE id = $1
		`, v.id, now)

		_, _ = r.q().ExecContext(ctx, `
			INSERT INTO public.global_vendor_registration_history (
				registration_id, user_id, action, previous_status, new_status, reason,
				form_version, form_data_snapshot, actor_type, actor_id, created_at
			) VALUES ($1, $2, 'reverification_required', 'approved', 'reverification_required', $3, $4, $5, 'admin', $6, $7)
		`, v.id, v.userID, reason, v.fVer, v.fData, adminID, now)

		metaJSON, _ := json.Marshal(map[string]interface{}{
			"new_form_version": formVersion,
			"reason":           reason,
			"deadline":         deadline,
		})
		_, _ = r.q().ExecContext(ctx, `
			INSERT INTO public.vendor_notifications (
				user_id, notification_type, title, message, metadata, is_read, action_type, created_at
			) VALUES ($1, 'form_update_reverification', $2, $3, $4, FALSE, 'edit_registration', $5)
		`, v.userID, "Global Vendor Registration Form Updated",
			"The Global Vendor Registration form has been updated with new requirements. Please review and update your information.",
			metaJSON, now)
	}

	return len(vendors), nil
}

func (r *pgAdminRepo) ListCategorySuggestions(ctx context.Context, status string, limit, offset int) ([]*models.VendorCategorySuggestion, int64, error) {
	where := ""
	args := []interface{}{}
	argIdx := 1
	if status != "" {
		where = fmt.Sprintf("WHERE s.status = $%d", argIdx)
		args = append(args, status)
		argIdx++
	}

	countQuery := fmt.Sprintf("SELECT COUNT(*) FROM public.vendor_category_suggestions s %s", where)
	var total int64
	err := r.q().QueryRowContext(ctx, countQuery, args...).Scan(&total)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to count category suggestions: %w", err)
	}

	query := fmt.Sprintf(`
		SELECT s.id, s.application_id, s.main_service_id, ms.name, s.parent_category_id,
		       COALESCE(pc.name, 'None'), s.name, s.slug, COALESCE(s.description, ''),
		       s.offering_type, s.status, COALESCE(s.admin_notes, ''), s.promoted_category_id,
		       s.reviewed_by, s.reviewed_at, s.created_at, s.updated_at
		FROM public.vendor_category_suggestions s
		JOIN public.service_categories ms ON s.main_service_id = ms.id
		LEFT JOIN public.service_categories pc ON s.parent_category_id = pc.id
		%s
		ORDER BY s.created_at DESC
		LIMIT $%d OFFSET $%d
	`, where, argIdx, argIdx+1)
	args = append(args, limit, offset)

	rows, err := r.q().QueryContext(ctx, query, args...)
	if err != nil {
		return nil, 0, fmt.Errorf("failed to query category suggestions: %w", err)
	}
	defer rows.Close()

	var list []*models.VendorCategorySuggestion
	for rows.Next() {
		s := &models.VendorCategorySuggestion{}
		var pID, promID, revBy *uuid.UUID
		if err := rows.Scan(
			&s.ID, &s.ApplicationID, &s.MainServiceID, &s.MainServiceName, &pID,
			&s.ParentCategoryName, &s.Name, &s.Slug, &s.Description,
			&s.OfferingType, &s.Status, &s.AdminNotes, &promID,
			&revBy, &s.ReviewedAt, &s.CreatedAt, &s.UpdatedAt,
		); err != nil {
			return nil, 0, err
		}
		s.ParentCategoryID = pID
		s.PromotedCategoryID = promID
		s.ReviewedBy = revBy
		list = append(list, s)
	}
	return list, total, nil
}

func (r *pgAdminRepo) ApproveCategorySuggestion(ctx context.Context, id uuid.UUID, opts *ApproveSuggestionOptions, adminID uuid.UUID) (*models.ServiceCategory, error) {
	now := time.Now().UTC()
	var sugg models.VendorCategorySuggestion
	var pID *uuid.UUID

	err := r.q().QueryRowContext(ctx, `
		SELECT id, main_service_id, parent_category_id, name, slug, COALESCE(description, ''), offering_type
		FROM public.vendor_category_suggestions WHERE id = $1
	`, id).Scan(&sugg.ID, &sugg.MainServiceID, &pID, &sugg.Name, &sugg.Slug, &sugg.Description, &sugg.OfferingType)
	if err != nil {
		return nil, fmt.Errorf("suggestion not found: %w", err)
	}

	// Apply optional Admin overrides for target Main Service, Parent Category, Name, OfferingType
	finalMainID := sugg.MainServiceID
	finalParentID := pID
	finalName := strings.TrimSpace(sugg.Name)
	finalOfferingType := sugg.OfferingType
	adminNotes := ""

	if opts != nil {
		if opts.MainServiceID != nil && *opts.MainServiceID != uuid.Nil {
			finalMainID = *opts.MainServiceID
		}
		if opts.ParentCategoryID != nil && *opts.ParentCategoryID != uuid.Nil {
			finalParentID = opts.ParentCategoryID
		}
		if strings.TrimSpace(opts.Name) != "" {
			finalName = strings.TrimSpace(opts.Name)
		}
		if strings.TrimSpace(opts.OfferingType) != "" {
			finalOfferingType = strings.TrimSpace(opts.OfferingType)
		}
		adminNotes = strings.TrimSpace(opts.Notes)
	}

	targetParent := finalMainID
	if finalParentID != nil && *finalParentID != uuid.Nil {
		targetParent = *finalParentID
	}

	// Generate clean slug from final name
	finalSlug := strings.ToLower(finalName)
	finalSlug = strings.ReplaceAll(finalSlug, " ", "-")
	if finalSlug == "" {
		finalSlug = sugg.Slug
	}

	// Duplicate guard: prevent creating duplicate active global categories/services
	var existingID uuid.UUID
	dupErr := r.q().QueryRowContext(ctx, `
		SELECT id FROM public.service_categories
		WHERE deleted_at IS NULL
		  AND archived_at IS NULL
		  AND (LOWER(slug) = LOWER($1) OR (parent_id = $2 AND LOWER(TRIM(name)) = LOWER(TRIM($3))))
		LIMIT 1
	`, finalSlug, targetParent, finalName).Scan(&existingID)
	if dupErr == nil && existingID != uuid.Nil {
		return nil, ErrDuplicateCategory
	}

	newCatID := uuid.New()
	allowListings := finalOfferingType != "container"
	pTypesList := models.ExplicitBackwardCompatibleListingTypes(finalOfferingType)
	pTypesBytes, _ := json.Marshal(pTypesList)
	bRules := []byte(`{"requires_date": false, "requires_time_slot": false, "duration_minutes": 0, "location_type": "none"}`)

	// Guarantee globally unique slug even against archived/soft-deleted rows
	baseSlug := finalSlug
	for attempt := 0; attempt < 20; attempt++ {
		var exists bool
		_ = r.q().QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM public.service_categories WHERE LOWER(slug) = LOWER($1))`, finalSlug).Scan(&exists)
		if !exists {
			break
		}
		if attempt < 18 {
			finalSlug = fmt.Sprintf("%s-%d", baseSlug, attempt+2)
		} else {
			finalSlug = fmt.Sprintf("%s-%s", baseSlug, newCatID.String()[:6])
		}
	}

	catQuery := `
		INSERT INTO public.service_categories (
			id, parent_id, name, slug, description, is_active, sort_order, category_type, permitted_listing_types, allow_listings, booking_rules, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, TRUE, 0, $6, $7, $8, $9, $10, $10)
		RETURNING id
	`
	err = r.q().QueryRowContext(ctx, catQuery,
		newCatID, targetParent, finalName, finalSlug, sugg.Description, finalOfferingType, pTypesBytes, allowListings, bRules, now,
	).Scan(&newCatID)
	if err != nil {
		return nil, fmt.Errorf("failed to create promoted category: %w", err)
	}

	_, err = r.q().ExecContext(ctx, `
		UPDATE public.vendor_category_suggestions
		SET status = 'approved',
		    main_service_id = $2,
		    parent_category_id = $3,
		    name = $4,
		    slug = $5,
		    offering_type = $6,
		    admin_notes = CASE WHEN $7 <> '' THEN $7 ELSE admin_notes END,
		    promoted_category_id = $8,
		    reviewed_by = $9,
		    reviewed_at = $10,
		    updated_at = $10
		WHERE id = $1
	`, id, finalMainID, finalParentID, finalName, finalSlug, finalOfferingType, adminNotes, newCatID, adminID, now)
	if err != nil {
		return nil, fmt.Errorf("failed to update suggestion status: %w", err)
	}

	return &models.ServiceCategory{
		ID:            newCatID,
		ParentID:      &targetParent,
		Name:          finalName,
		Slug:          finalSlug,
		Description:   sugg.Description,
		CategoryType:  finalOfferingType,
		AllowListings: allowListings,
		IsActive:      true,
		CreatedAt:     now,
		UpdatedAt:     now,
	}, nil
}

func (r *pgAdminRepo) RequestChangesCategorySuggestion(ctx context.Context, id uuid.UUID, notes string, adminID uuid.UUID) error {
	now := time.Now().UTC()
	_, err := r.q().ExecContext(ctx, `
		UPDATE public.vendor_category_suggestions
		SET status = 'changes_requested', admin_notes = $2, reviewed_by = $3, reviewed_at = $4, updated_at = $4
		WHERE id = $1
	`, id, notes, adminID, now)
	if err != nil {
		return fmt.Errorf("failed to request changes on category suggestion: %w", err)
	}
	return nil
}

func (r *pgAdminRepo) RejectCategorySuggestion(ctx context.Context, id uuid.UUID, notes string, adminID uuid.UUID) error {
	now := time.Now().UTC()
	_, err := r.q().ExecContext(ctx, `
		UPDATE public.vendor_category_suggestions
		SET status = 'rejected', admin_notes = $2, reviewed_by = $3, reviewed_at = $4, updated_at = $4
		WHERE id = $1
	`, id, notes, adminID, now)
	if err != nil {
		return fmt.Errorf("failed to reject category suggestion: %w", err)
	}
	return nil
}

// -----------------------------------------------------------------------------
// 5. Services & Categories (Unlimited Hierarchical Nesting)
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) ListCategories(ctx context.Context) ([]*models.ServiceCategory, error) {
	query := `
		SELECT id, parent_id, name, slug, COALESCE(description, ''), COALESCE(icon_url, ''), is_active, 
		       sort_order, category_type, COALESCE(permitted_listing_types, '[]'::jsonb), allow_listings, COALESCE(booking_rules, '{}'::jsonb),
		       archived_at, deleted_at, deleted_by, COALESCE(deletion_reason, ''),
		       created_at, updated_at
		FROM public.service_categories
		WHERE deleted_at IS NULL
		ORDER BY sort_order ASC, name ASC
	`
	rows, err := r.q().QueryContext(ctx, query)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	all := make([]*models.ServiceCategory, 0)
	for rows.Next() {
		c := &models.ServiceCategory{}
		var pTypes, bRules []byte
		if err := rows.Scan(
			&c.ID, &c.ParentID, &c.Name, &c.Slug, &c.Description, &c.IconURL,
			&c.IsActive, &c.SortOrder, &c.CategoryType, &pTypes, &c.AllowListings, &bRules,
			&c.ArchivedAt, &c.DeletedAt, &c.DeletedBy, &c.DeletionReason,
			&c.CreatedAt, &c.UpdatedAt,
		); err != nil {
			return nil, err
		}
		if len(pTypes) > 0 {
			_ = json.Unmarshal(pTypes, &c.PermittedListingTypes)
		}
		if len(c.PermittedListingTypes) == 0 {
			c.PermittedListingTypes = models.ExplicitBackwardCompatibleListingTypes(c.CategoryType)
		}
		c.BookingRules = bRules
		c.Children = []*models.ServiceCategory{}
		all = append(all, c)
	}

	return all, nil
}

func (r *pgAdminRepo) CreateCategory(ctx context.Context, cat *models.ServiceCategory) error {
	query := `
		INSERT INTO public.service_categories (
			id, parent_id, name, slug, description, icon_url, is_active, sort_order, category_type, permitted_listing_types, allow_listings, booking_rules, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
	`
	if cat.ID == uuid.Nil {
		cat.ID = uuid.New()
	}
	now := time.Now().UTC()
	cat.CreatedAt = now
	cat.UpdatedAt = now
	bRules := cat.BookingRules
	if len(bRules) == 0 {
		bRules = []byte(`{"requires_date": false, "requires_time_slot": false, "duration_minutes": 0, "location_type": "none"}`)
	}
	pTypesList := cat.PermittedListingTypes
	if pTypesList == nil {
		pTypesList = models.ExplicitBackwardCompatibleListingTypes(cat.CategoryType)
	}
	pTypesBytes, _ := json.Marshal(pTypesList)

	// Enforce: Child category cannot be active if parent or any ancestor is inactive
	if cat.IsActive && cat.ParentID != nil {
		var inactiveAncestorCount int
		ancestorQuery := `
			WITH RECURSIVE cat_anc AS (
				SELECT id, parent_id, is_active FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT sc.id, sc.parent_id, sc.is_active FROM public.service_categories sc
				JOIN cat_anc ca ON sc.id = ca.parent_id
			)
			SELECT COUNT(*) FROM cat_anc WHERE is_active = FALSE;
		`
		_ = r.q().QueryRowContext(ctx, ancestorQuery, *cat.ParentID).Scan(&inactiveAncestorCount)
		if inactiveAncestorCount > 0 {
			cat.IsActive = false
		}
	}

	// Guarantee globally unique slug even against soft-deleted or archived rows in public.service_categories
	baseSlug := cat.Slug
	for attempt := 0; attempt < 20; attempt++ {
		var exists bool
		_ = r.q().QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM public.service_categories WHERE LOWER(slug) = LOWER($1))`, cat.Slug).Scan(&exists)
		if !exists {
			break
		}
		if attempt < 18 {
			cat.Slug = fmt.Sprintf("%s-%d", baseSlug, attempt+2)
		} else {
			cat.Slug = fmt.Sprintf("%s-%s", baseSlug, cat.ID.String()[:6])
		}
	}

	_, err := r.q().ExecContext(ctx, query,
		cat.ID, cat.ParentID, cat.Name, cat.Slug, cat.Description, cat.IconURL,
		cat.IsActive, cat.SortOrder, cat.CategoryType, pTypesBytes, cat.AllowListings, bRules,
		cat.CreatedAt, cat.UpdatedAt,
	)
	return err
}

func (r *pgAdminRepo) UpdateCategory(ctx context.Context, cat *models.ServiceCategory) error {
	// First fetch existing record so partial updates (e.g. toggling is_active) don't overwrite non-empty fields with zero values
	var existing models.ServiceCategory
	var parentID *uuid.UUID
	var desc, icon sql.NullString
	var pTypes, bRules []byte
	row := r.q().QueryRowContext(ctx, `
		SELECT id, parent_id, name, slug, description, icon_url, is_active, sort_order, category_type, COALESCE(permitted_listing_types, '[]'::jsonb), allow_listings, booking_rules
		FROM public.service_categories WHERE id = $1`, cat.ID)
	err := row.Scan(
		&existing.ID, &parentID, &existing.Name, &existing.Slug, &desc, &icon,
		&existing.IsActive, &existing.SortOrder, &existing.CategoryType, &pTypes, &existing.AllowListings, &bRules,
	)
	if err == nil {
		if len(pTypes) > 0 {
			_ = json.Unmarshal(pTypes, &existing.PermittedListingTypes)
		}
		if cat.Name == "" {
			cat.Name = existing.Name
		}
		if cat.Slug == "" {
			cat.Slug = existing.Slug
		}
		if cat.CategoryType == "" {
			cat.CategoryType = existing.CategoryType
		}
		if cat.PermittedListingTypes == nil {
			cat.PermittedListingTypes = existing.PermittedListingTypes
		}
		if cat.ParentID == nil && parentID != nil {
			cat.ParentID = parentID
		}
		if cat.Description == "" && desc.Valid {
			cat.Description = desc.String
		}
		if cat.IconURL == "" && icon.Valid {
			cat.IconURL = icon.String
		}
		if len(cat.BookingRules) == 0 && len(bRules) > 0 {
			cat.BookingRules = bRules
		}
	}

	if cat.CategoryType == "" {
		cat.CategoryType = "category_only"
	}
	if cat.PermittedListingTypes == nil {
		cat.PermittedListingTypes = models.ExplicitBackwardCompatibleListingTypes(cat.CategoryType)
	}
	pTypesBytes, _ := json.Marshal(cat.PermittedListingTypes)

	// Enforce parent-child active status: If category is being made active, all ancestors must be active!
	effectiveParentID := cat.ParentID
	if effectiveParentID == nil {
		effectiveParentID = parentID
	}
	if cat.IsActive && effectiveParentID != nil {
		var inactiveAncestorCount int
		ancestorQuery := `
			WITH RECURSIVE cat_anc AS (
				SELECT id, parent_id, is_active FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT sc.id, sc.parent_id, sc.is_active FROM public.service_categories sc
				JOIN cat_anc ca ON sc.id = ca.parent_id
			)
			SELECT COUNT(*) FROM cat_anc WHERE is_active = FALSE;
		`
		_ = r.q().QueryRowContext(ctx, ancestorQuery, *effectiveParentID).Scan(&inactiveAncestorCount)
		if inactiveAncestorCount > 0 {
			return fmt.Errorf("cannot activate category: parent category is inactive")
		}
	}
	bRulesToSave := cat.BookingRules
	if len(bRulesToSave) == 0 {
		bRulesToSave = []byte(`{"requires_date": false, "requires_time_slot": false, "duration_minutes": 0, "location_type": "none"}`)
	}
	query := `
		UPDATE public.service_categories
		SET parent_id = $2, name = $3, slug = $4, description = $5, icon_url = $6,
		    is_active = $7, sort_order = $8, category_type = $9, permitted_listing_types = $10, allow_listings = $11,
		    booking_rules = $12, updated_at = NOW()
		WHERE id = $1
	`
	_, err = r.q().ExecContext(ctx, query,
		cat.ID, cat.ParentID, cat.Name, cat.Slug, cat.Description, cat.IconURL,
		cat.IsActive, cat.SortOrder, cat.CategoryType, pTypesBytes, cat.AllowListings, bRulesToSave,
	)
	if err != nil {
		return err
	}

	// If a main service / category is deactivated, recursively deactivate all its subcategories and listings!
	if !cat.IsActive {
		cascadeCatQuery := `
			WITH RECURSIVE cat_tree AS (
				SELECT id FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT c.id FROM public.service_categories c
				INNER JOIN cat_tree ct ON c.parent_id = ct.id
			)
			UPDATE public.service_categories
			SET is_active = FALSE, updated_at = NOW()
			WHERE id IN (SELECT id FROM cat_tree);
		`
		if _, err := r.q().ExecContext(ctx, cascadeCatQuery, cat.ID); err != nil {
			return fmt.Errorf("failed to cascade category deactivation: %w", err)
		}

		cascadeListingsQuery := `
			WITH RECURSIVE cat_tree AS (
				SELECT id FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT c.id FROM public.service_categories c
				INNER JOIN cat_tree ct ON c.parent_id = ct.id
			)
			UPDATE public.product_listings
			SET is_active = FALSE, updated_at = NOW()
			WHERE category_id IN (SELECT id FROM cat_tree);
		`
		if _, err := r.q().ExecContext(ctx, cascadeListingsQuery, cat.ID); err != nil {
			return fmt.Errorf("failed to cascade listing deactivation for category: %w", err)
		}
	}

	return nil
}

func (r *pgAdminRepo) DeleteCategory(ctx context.Context, id uuid.UUID) error {
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("failed to start category deletion transaction: %w", err)
	}
	defer tx.Rollback()

	// 1. Check ALL business/historical dependencies across the subtree (shared with permanent-delete impact)
	impact, err := r.computeDeleteImpactTx(ctx, tx, id, false)
	if err != nil {
		return err
	}

	// 2. If referenced by orders, bookings, payments, listings, applications, quotations, disputes,
	//    or incident services, safely deactivate the branch instead of destroying any business record.
	if impact.HasBusinessRecords {
		if _, err := tx.ExecContext(ctx, `
			WITH RECURSIVE cat_tree AS (
				SELECT id FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id
			)
			UPDATE public.service_categories
			SET is_active = FALSE, updated_at = NOW()
			WHERE id IN (SELECT id FROM cat_tree) AND is_active = TRUE
		`, id); err != nil {
			return fmt.Errorf("failed archiving referenced category: %w", err)
		}
		return tx.Commit()
	}

	// 3. Unused category branch (verified: zero business references). Remove catalogue configuration
	//    only, then hard-delete inside the transaction. Every table here exists in the live schema.
	cleanupQueries := []string{
		`DELETE FROM public.service_component_mappings WHERE main_service_id IN (
			WITH RECURSIVE cat_tree AS (
				SELECT id FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id
			) SELECT id FROM cat_tree
		)`,
		`DELETE FROM public.form_definitions WHERE category_id IN (
			WITH RECURSIVE cat_tree AS (
				SELECT id FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id
			) SELECT id FROM cat_tree
		)`,
		`DELETE FROM public.commission_rules WHERE category_id IN (
			WITH RECURSIVE cat_tree AS (
				SELECT id FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id
			) SELECT id FROM cat_tree
		)`,
		`DELETE FROM public.main_service_incident_mappings WHERE main_service_id IN (
			WITH RECURSIVE cat_tree AS (
				SELECT id FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id
			) SELECT id FROM cat_tree
		)`,
		`DELETE FROM public.service_categories WHERE id IN (
			WITH RECURSIVE cat_tree AS (
				SELECT id FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id
			) SELECT id FROM cat_tree
		)`,
	}

	for _, q := range cleanupQueries {
		if _, err := tx.ExecContext(ctx, q, id); err != nil {
			return fmt.Errorf("failed during category deletion cleanup: %w", err)
		}
	}
	return tx.Commit()
}

func (r *pgAdminRepo) ArchiveMainService(ctx context.Context, id uuid.UUID) error {
	res, err := r.q().ExecContext(ctx, `
		UPDATE public.service_categories
		SET archived_at = NOW(), updated_at = NOW()
		WHERE id = $1 AND parent_id IS NULL AND deleted_at IS NULL
	`, id)
	if err != nil {
		return fmt.Errorf("failed to archive main service: %w", err)
	}
	if rows, _ := res.RowsAffected(); rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (r *pgAdminRepo) RestoreMainService(ctx context.Context, id uuid.UUID) error {
	res, err := r.q().ExecContext(ctx, `
		UPDATE public.service_categories
		SET archived_at = NULL, updated_at = NOW()
		WHERE id = $1 AND parent_id IS NULL AND deleted_at IS NULL
	`, id)
	if err != nil {
		return fmt.Errorf("failed to restore main service: %w", err)
	}
	if rows, _ := res.RowsAffected(); rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (r *pgAdminRepo) computeDeleteImpactTx(ctx context.Context, q interface {
	QueryRowContext(context.Context, string, ...interface{}) *sql.Row
}, id uuid.UUID, requireRoot bool) (*models.CategoryDeleteImpact, error) {
	var catName string
	var parentID *uuid.UUID
	var deletedAt *time.Time
	err := q.QueryRowContext(ctx, `
		SELECT name, parent_id, deleted_at
		FROM public.service_categories
		WHERE id = $1
	`, id).Scan(&catName, &parentID, &deletedAt)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, fmt.Errorf("failed to load category for delete impact: %w", err)
	}
	if deletedAt != nil {
		return nil, ErrNotFound
	}
	if requireRoot && parentID != nil {
		return nil, fmt.Errorf("only root Main Services can be permanently deleted here")
	}

	impact := &models.CategoryDeleteImpact{
		CategoryID:   id,
		CategoryName: catName,
	}

	// Every table/column below was verified against the live schema (information_schema).
	// Business references (force irreversible soft delete):
	//   product_listings, vendor_applications, vendor_category_suggestions, quotation_requests,
	//   incident_support_services.target_category_id, and orders scoped to this hierarchy
	//   (via listing OR order_details.category_id snapshot) plus their service_bookings,
	//   payment_records, platform_complaints and platform_reviews.
	// Catalogue configuration (safe to remove on physical delete):
	//   service_component_mappings, form_definitions, commission_rules, main_service_incident_mappings.
	var commissionCount, incidentTargetCount, incidentMappingCount, complaintsCount, reviewsCount int
	err = q.QueryRowContext(ctx, `
		WITH RECURSIVE cat_tree AS (
			SELECT id, parent_id, category_type, allow_listings
			FROM public.service_categories WHERE id = $1 AND deleted_at IS NULL
			UNION ALL
			SELECT c.id, c.parent_id, c.category_type, c.allow_listings
			FROM public.service_categories c
			JOIN cat_tree ct ON c.parent_id = ct.id
			WHERE c.deleted_at IS NULL
		),
		scoped_orders AS (
			SELECT o.id
			FROM public.orders o
			LEFT JOIN public.product_listings pl ON o.listing_id = pl.id
			WHERE pl.category_id IN (SELECT id FROM cat_tree)
			   OR (o.order_details->>'category_id') IN (SELECT id::text FROM cat_tree)
		)
		SELECT
			(SELECT COUNT(*) FROM cat_tree WHERE id <> $1 AND category_type IN ('container', 'category_only') AND allow_listings = FALSE),
			(SELECT COUNT(*) FROM cat_tree WHERE id <> $1 AND (category_type NOT IN ('container', 'category_only') OR allow_listings = TRUE)),
			(SELECT COUNT(*) FROM public.service_component_mappings WHERE main_service_id IN (SELECT id FROM cat_tree)),
			(SELECT COUNT(*) FROM public.form_definitions WHERE category_id IN (SELECT id FROM cat_tree)),
			(SELECT COUNT(*) FROM public.commission_rules WHERE category_id IN (SELECT id FROM cat_tree)),
			(SELECT COUNT(*) FROM public.product_listings WHERE category_id IN (SELECT id FROM cat_tree)),
			(SELECT COUNT(*) FROM public.vendor_applications WHERE category_id IN (SELECT id FROM cat_tree)),
			(SELECT COUNT(*) FROM public.vendor_category_suggestions WHERE main_service_id IN (SELECT id FROM cat_tree) OR parent_category_id IN (SELECT id FROM cat_tree) OR promoted_category_id IN (SELECT id FROM cat_tree)),
			(SELECT COUNT(*) FROM public.quotation_requests WHERE category_id IN (SELECT id FROM cat_tree)),
			(SELECT COUNT(*) FROM scoped_orders),
			(SELECT COUNT(*) FROM public.service_bookings WHERE order_id IN (SELECT id FROM scoped_orders)),
			(SELECT COUNT(*) FROM public.payment_records WHERE order_id IN (SELECT id FROM scoped_orders)),
			(SELECT COUNT(*) FROM public.platform_complaints WHERE order_id IN (SELECT id FROM scoped_orders)),
			(SELECT COUNT(*) FROM public.platform_reviews WHERE order_id IN (SELECT id FROM scoped_orders)),
			(SELECT COUNT(*) FROM public.incident_support_services WHERE target_category_id IN (SELECT id FROM cat_tree)),
			(SELECT COUNT(*) FROM public.main_service_incident_mappings WHERE main_service_id IN (SELECT id FROM cat_tree))
	`, id).Scan(
		&impact.SubcategoriesCount,
		&impact.PredefinedCount,
		&impact.ComponentMappings,
		&impact.FormDefinitions,
		&commissionCount,
		&impact.VendorListingsCount,
		&impact.VendorAppsCount,
		&impact.SuggestionsCount,
		&impact.QuotationReqCount,
		&impact.OrdersCount,
		&impact.BookingsCount,
		&impact.PaymentRecordsCount,
		&complaintsCount,
		&reviewsCount,
		&incidentTargetCount,
		&incidentMappingCount,
	)
	if err != nil {
		return nil, fmt.Errorf("failed inspecting category delete dependencies: %w", err)
	}
	impact.PricingCommission = commissionCount
	// Customer complaints & reviews tied to this hierarchy's orders (reported under the disputes field).
	impact.DisputeTicketsCount = complaintsCount + reviewsCount
	impact.ComponentMappings += incidentMappingCount
	impact.HasBusinessRecords = impact.VendorListingsCount > 0 ||
		impact.VendorAppsCount > 0 ||
		impact.SuggestionsCount > 0 ||
		impact.QuotationReqCount > 0 ||
		impact.DisputeTicketsCount > 0 ||
		impact.OrdersCount > 0 ||
		impact.BookingsCount > 0 ||
		impact.PaymentRecordsCount > 0 ||
		incidentTargetCount > 0
	if impact.HasBusinessRecords {
		impact.DeletionMode = "soft_delete"
	} else {
		impact.DeletionMode = "physical"
	}
	return impact, nil
}

func (r *pgAdminRepo) GetCategoryDeleteImpact(ctx context.Context, id uuid.UUID) (*models.CategoryDeleteImpact, error) {
	return r.computeDeleteImpactTx(ctx, r.q(), id, false)
}

func (r *pgAdminRepo) PermanentDeleteMainService(ctx context.Context, id uuid.UUID, adminID *uuid.UUID, reason string) (*models.PermanentDeleteResult, error) {
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, fmt.Errorf("failed to start permanent delete transaction: %w", err)
	}
	defer tx.Rollback()

	impact, err := r.computeDeleteImpactTx(ctx, tx, id, true)
	if err != nil {
		return nil, err
	}

	result := &models.PermanentDeleteResult{
		CategoryID:   id,
		CategoryName: impact.CategoryName,
		Mode:         impact.DeletionMode,
		Impact:       impact,
	}

	if impact.HasBusinessRecords {
		if _, err := tx.ExecContext(ctx, `
			WITH RECURSIVE cat_tree AS (
				SELECT id FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id
			)
			UPDATE public.service_categories
			SET deleted_at = NOW(),
			    is_active = FALSE,
			    archived_at = NULL,
			    deleted_by = $2,
			    deletion_reason = $3,
			    updated_at = NOW()
			WHERE id IN (SELECT id FROM cat_tree) AND deleted_at IS NULL
		`, id, adminID, reason); err != nil {
			return nil, fmt.Errorf("failed soft-deleting main service hierarchy: %w", err)
		}
		if _, err := tx.ExecContext(ctx, `
			WITH RECURSIVE cat_tree AS (
				SELECT id FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id
			)
			UPDATE public.product_listings
			SET is_active = FALSE, updated_at = NOW()
			WHERE category_id IN (SELECT id FROM cat_tree) AND is_active = TRUE
		`, id); err != nil {
			return nil, fmt.Errorf("failed deactivating dependent listings: %w", err)
		}
	} else {
		// Collect exclusive category image URLs (not shared by any other category or listing) before deleting rows
		rows, imgErr := tx.QueryContext(ctx, `
			WITH RECURSIVE cat_tree AS (
				SELECT id, icon_url, booking_rules FROM public.service_categories WHERE id = $1
				UNION ALL
				SELECT c.id, c.icon_url, c.booking_rules FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id
			),
			candidate_urls AS (
				SELECT DISTINCT NULLIF(TRIM(icon_url), '') AS url FROM cat_tree
				UNION
				SELECT DISTINCT NULLIF(TRIM(booking_rules->>'image_url'), '') AS url FROM cat_tree
			)
			SELECT u.url
			FROM candidate_urls u
			WHERE u.url IS NOT NULL
			  AND NOT EXISTS (
				SELECT 1 FROM public.service_categories sc
				WHERE sc.id NOT IN (SELECT id FROM cat_tree)
				  AND (TRIM(COALESCE(sc.icon_url, '')) = u.url OR TRIM(COALESCE(sc.booking_rules->>'image_url', '')) = u.url)
			  )
			  AND NOT EXISTS (
				SELECT 1 FROM public.product_listings pl
				WHERE u.url = ANY(COALESCE(pl.images, ARRAY[]::text[]))
			  )
		`, id)
		if imgErr != nil {
			// A failed statement aborts the Postgres transaction; surface it instead of continuing.
			return nil, fmt.Errorf("failed collecting exclusive category images: %w", imgErr)
		}
		{
			for rows.Next() {
				var u string
				if scanErr := rows.Scan(&u); scanErr == nil && u != "" {
					result.ExclusiveImageURLs = append(result.ExclusiveImageURLs, u)
				}
			}
			rows.Close()
		}

		cleanupQueries := []string{
			`DELETE FROM public.service_component_mappings WHERE main_service_id IN (
				WITH RECURSIVE cat_tree AS (SELECT id FROM public.service_categories WHERE id = $1 UNION ALL SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id) SELECT id FROM cat_tree
			)`,
			`DELETE FROM public.form_definitions WHERE category_id IN (
				WITH RECURSIVE cat_tree AS (SELECT id FROM public.service_categories WHERE id = $1 UNION ALL SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id) SELECT id FROM cat_tree
			)`,
			`DELETE FROM public.commission_rules WHERE category_id IN (
				WITH RECURSIVE cat_tree AS (SELECT id FROM public.service_categories WHERE id = $1 UNION ALL SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id) SELECT id FROM cat_tree
			)`,
			`DELETE FROM public.main_service_incident_mappings WHERE main_service_id IN (
				WITH RECURSIVE cat_tree AS (SELECT id FROM public.service_categories WHERE id = $1 UNION ALL SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id) SELECT id FROM cat_tree
			)`,
			`DELETE FROM public.service_categories WHERE id IN (
				WITH RECURSIVE cat_tree AS (SELECT id FROM public.service_categories WHERE id = $1 UNION ALL SELECT c.id FROM public.service_categories c JOIN cat_tree ct ON c.parent_id = ct.id) SELECT id FROM cat_tree
			)`,
		}
		for _, qStr := range cleanupQueries {
			if _, qErr := tx.ExecContext(ctx, qStr, id); qErr != nil {
				return nil, fmt.Errorf("failed physical deletion step: %w", qErr)
			}
		}
	}

	auditDetails, _ := json.Marshal(map[string]interface{}{
		"main_service_id":   id.String(),
		"main_service_name": impact.CategoryName,
		"deletion_mode":     result.Mode,
		"reason":            reason,
		"impact":            impact,
		"deleted_at_utc":    time.Now().UTC().Format(time.RFC3339),
	})
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO public.audit_logs (id, admin_id, admin_name, admin_role, action, entity_type, entity_id, new_values, created_at)
		VALUES ($1, $2, 'Admin', 'super_admin', 'permanent_delete_main_service', 'service_category', $3, $4, NOW())
	`, uuid.New(), adminID, id.String(), auditDetails); err != nil {
		return nil, fmt.Errorf("failed writing permanent audit log: %w", err)
	}

	if err := tx.Commit(); err != nil {
		return nil, fmt.Errorf("failed committing permanent delete: %w", err)
	}
	return result, nil
}

// -----------------------------------------------------------------------------
// 6. Dynamic Form Definitions
// -----------------------------------------------------------------------------

// -----------------------------------------------------------------------------
// 6. Dynamic Form Definitions (Global Registration + Main Service Verification Only)
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) ListFormDefinitions(ctx context.Context) ([]*models.FormDefinition, error) {
	query := `
		SELECT DISTINCT ON (COALESCE(fd.category_id, fd.component_id, '00000000-0000-0000-0000-000000000000'::uuid))
		       fd.id, fd.category_id, COALESCE(sc.name, ''), fd.component_id, COALESCE(c.display_name, ''),
		       fd.form_type, fd.title, COALESCE(fd.description, ''), fd.status, fd.version, fd.schema,
		       fd.created_by, fd.created_at, fd.updated_at
		FROM public.form_definitions fd
		LEFT JOIN public.service_categories sc ON sc.id = fd.category_id
		LEFT JOIN public.service_components c ON c.id = fd.component_id
		ORDER BY COALESCE(fd.category_id, fd.component_id, '00000000-0000-0000-0000-000000000000'::uuid), fd.version DESC
	`
	rows, err := r.q().QueryContext(ctx, query)
	if err != nil {
		return nil, fmt.Errorf("failed to list form definitions: %w", err)
	}
	defer rows.Close()

	var list []*models.FormDefinition
	for rows.Next() {
		f := &models.FormDefinition{}
		var catID, compID, cBy *uuid.UUID
		var sch []byte
		if err := rows.Scan(
			&f.ID, &catID, &f.CategoryName, &compID, &f.ComponentName, &f.FormType, &f.Title,
			&f.Description, &f.Status, &f.Version, &sch,
			&cBy, &f.CreatedAt, &f.UpdatedAt,
		); err != nil {
			return nil, err
		}
		f.CategoryID = catID
		f.ComponentID = compID
		f.CreatedBy = cBy
		f.Schema = sch
		list = append(list, f)
	}
	return list, nil
}

func (r *pgAdminRepo) GetComponentFormDefinition(ctx context.Context, componentID uuid.UUID) (*models.FormDefinition, error) {
	query := `
		SELECT fd.id, fd.component_id, COALESCE(c.display_name, ''), fd.form_type, fd.title,
		       COALESCE(fd.description, ''), fd.status, fd.version, fd.schema, fd.created_by, fd.created_at, fd.updated_at
		FROM public.form_definitions fd
		LEFT JOIN public.service_components c ON c.id = fd.component_id
		WHERE fd.component_id = $1
		ORDER BY fd.version DESC
		LIMIT 1
	`
	f := &models.FormDefinition{}
	var compID, cBy *uuid.UUID
	var sch []byte
	err := r.q().QueryRowContext(ctx, query, componentID).Scan(
		&f.ID, &compID, &f.ComponentName, &f.FormType, &f.Title,
		&f.Description, &f.Status, &f.Version, &sch,
		&cBy, &f.CreatedAt, &f.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, fmt.Errorf("failed to get component form definition: %w", err)
	}
	f.ComponentID = compID
	f.CreatedBy = cBy
	f.Schema = sch
	return f, nil
}

func (r *pgAdminRepo) GetFormDefinition(ctx context.Context, categoryID *uuid.UUID) (*models.FormDefinition, error) {
	var targetCategoryID *uuid.UUID
	var categoryName string

	if categoryID != nil {
		// Resolve category to its root Main Service (parent_id IS NULL)
		rootQuery := `
			WITH RECURSIVE cat_anc AS (
				SELECT id, parent_id, name, 1 as depth
				FROM public.service_categories
				WHERE id = $1
				UNION ALL
				SELECT sc.id, sc.parent_id, sc.name, ca.depth + 1
				FROM public.service_categories sc
				JOIN cat_anc ca ON sc.id = ca.parent_id
			)
			SELECT id, name FROM cat_anc WHERE parent_id IS NULL LIMIT 1
		`
		var rootID uuid.UUID
		var rName string
		err := r.q().QueryRowContext(ctx, rootQuery, *categoryID).Scan(&rootID, &rName)
		if err == nil {
			targetCategoryID = &rootID
			categoryName = rName
		} else {
			targetCategoryID = categoryID
		}

		query := `
			SELECT fd.id, fd.category_id, COALESCE(sc.name, ''), fd.form_type, fd.title, COALESCE(fd.description, ''), fd.status, fd.version, fd.schema, fd.created_by, fd.created_at, fd.updated_at
			FROM public.form_definitions fd
			LEFT JOIN public.service_categories sc ON sc.id = fd.category_id
			WHERE fd.category_id = $1
			ORDER BY fd.version DESC
			LIMIT 1
		`
		row := r.q().QueryRowContext(ctx, query, *targetCategoryID)
		f := &models.FormDefinition{}
		var catID, cBy *uuid.UUID
		var sch []byte
		err = row.Scan(
			&f.ID, &catID, &f.CategoryName, &f.FormType, &f.Title, &f.Description, &f.Status, &f.Version,
			&sch, &cBy, &f.CreatedAt, &f.UpdatedAt,
		)
		if err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				return nil, ErrNotFound
			}
			return nil, err
		}
		f.CategoryID = catID
		f.CreatedBy = cBy
		f.Schema = sch
		return f, nil
	}

	// Global Vendor Registration Form
	query := `
		SELECT id, category_id, '', form_type, title, COALESCE(description, ''), status, version, schema, created_by, created_at, updated_at
		FROM public.form_definitions
		WHERE category_id IS NULL AND form_type = 'global_vendor_registration'
		ORDER BY version DESC
		LIMIT 1
	`
	f := &models.FormDefinition{}
	var catID, cBy *uuid.UUID
	var sch []byte
	err := r.q().QueryRowContext(ctx, query).Scan(
		&f.ID, &catID, &f.CategoryName, &f.FormType, &f.Title, &f.Description, &f.Status, &f.Version,
		&sch, &cBy, &f.CreatedAt, &f.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	f.CategoryID = catID
	f.CreatedBy = cBy
	f.Schema = sch
	_ = categoryName
	return f, nil
}

func (r *pgAdminRepo) SaveFormDefinition(ctx context.Context, form *models.FormDefinition) error {
	if form.ID == uuid.Nil {
		form.ID = uuid.New()
	}
	now := time.Now().UTC()
	form.CreatedAt = now
	form.UpdatedAt = now
	if form.Version <= 0 {
		form.Version = 1
	}

	if form.ComponentID != nil {
		form.FormType = "component_requirement"
		query := `
			INSERT INTO public.form_definitions (
				id, category_id, component_id, form_type, title, description, status, version, schema, created_by, created_at, updated_at
			) VALUES ($1, NULL, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
			ON CONFLICT (component_id, version) WHERE component_id IS NOT NULL DO UPDATE SET
				title = EXCLUDED.title,
				description = EXCLUDED.description,
				status = EXCLUDED.status,
				schema = EXCLUDED.schema,
				updated_at = EXCLUDED.updated_at
		`
		_, err := r.q().ExecContext(ctx, query,
			form.ID, form.ComponentID, form.FormType, form.Title, form.Description, form.Status,
			form.Version, form.Schema, form.CreatedBy, form.CreatedAt, form.UpdatedAt,
		)
		return err
	}

	if form.CategoryID == nil {
		form.FormType = "global_vendor_registration"
		query := `
			INSERT INTO public.form_definitions (
				id, category_id, form_type, title, description, status, version, schema, created_by, created_at, updated_at
			) VALUES ($1, NULL, $2, $3, $4, $5, $6, $7, $8, $9, $10)
			ON CONFLICT (form_type, version) WHERE category_id IS NULL DO UPDATE SET
				title = EXCLUDED.title,
				description = EXCLUDED.description,
				status = EXCLUDED.status,
				schema = EXCLUDED.schema,
				updated_at = EXCLUDED.updated_at
		`
		_, err := r.q().ExecContext(ctx, query,
			form.ID, form.FormType, form.Title, form.Description, form.Status,
			form.Version, form.Schema, form.CreatedBy, form.CreatedAt, form.UpdatedAt,
		)
		return err
	}

	// For Main Service Verification, resolve to root Main Service so form is strictly Main Service level
	rootQuery := `
		WITH RECURSIVE cat_anc AS (
			SELECT id, parent_id, 1 as depth
			FROM public.service_categories
			WHERE id = $1
			UNION ALL
			SELECT sc.id, sc.parent_id, ca.depth + 1
			FROM public.service_categories sc
			JOIN cat_anc ca ON sc.id = ca.parent_id
		)
		SELECT id FROM cat_anc WHERE parent_id IS NULL LIMIT 1
	`
	var rootMainServiceID uuid.UUID
	if err := r.q().QueryRowContext(ctx, rootQuery, *form.CategoryID).Scan(&rootMainServiceID); err == nil {
		form.CategoryID = &rootMainServiceID
	}

	form.FormType = "service_qualification"
	query := `
		INSERT INTO public.form_definitions (
			id, category_id, form_type, title, description, status, version, schema, created_by, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
		ON CONFLICT (category_id, version) WHERE category_id IS NOT NULL DO UPDATE SET
			title = EXCLUDED.title,
			description = EXCLUDED.description,
			status = EXCLUDED.status,
			schema = EXCLUDED.schema,
			updated_at = EXCLUDED.updated_at
	`
	_, err := r.q().ExecContext(ctx, query,
		form.ID, form.CategoryID, form.FormType, form.Title, form.Description, form.Status,
		form.Version, form.Schema, form.CreatedBy, form.CreatedAt, form.UpdatedAt,
	)
	return err
}

func (r *pgAdminRepo) UpdateFormStatus(ctx context.Context, formID uuid.UUID, status string) error {
	query := `UPDATE public.form_definitions SET status = $2, updated_at = NOW() WHERE id = $1`
	_, err := r.q().ExecContext(ctx, query, formID, status)
	return err
}

// -----------------------------------------------------------------------------
// 7. Products & Listings
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) ListListings(ctx context.Context, status string, limit, offset int) ([]*models.ProductListing, int64, error) {
	if limit <= 0 {
		limit = 20
	}
	var whereParts []string
	joinClause := ""
	var args []interface{}
	argIdx := 1

	whereParts = append(whereParts, "pl.deleted_at IS NULL")

	if status == "approved" {
		joinClause = "JOIN public.global_vendor_registrations gvr ON gvr.user_id = pl.vendor_id"
		whereParts = append(whereParts, fmt.Sprintf("pl.approval_status = $%d", argIdx), "pl.is_active = TRUE", "gvr.status = 'approved'")
		args = append(args, status)
		argIdx++
	} else if status != "" {
		whereParts = append(whereParts, fmt.Sprintf("pl.approval_status = $%d", argIdx))
		args = append(args, status)
		argIdx++
	}

	filterClause := ""
	if joinClause != "" {
		filterClause = joinClause + " WHERE " + strings.Join(whereParts, " AND ")
	} else if len(whereParts) > 0 {
		filterClause = "WHERE " + strings.Join(whereParts, " AND ")
	}

	countQuery := fmt.Sprintf("SELECT COUNT(*) FROM public.product_listings pl %s", filterClause)
	var total int64
	if err := r.q().QueryRowContext(ctx, countQuery, args...).Scan(&total); err != nil {
		return nil, 0, err
	}

	query := fmt.Sprintf(`
		SELECT pl.id, pl.vendor_id, COALESCE(u.full_name, 'Vendor'), pl.category_id, COALESCE(sc.name, 'General'),
		       pl.vendor_category_id, COALESCE(vc.name, ''),
		       pl.title, COALESCE(pl.description, ''), pl.listing_type, pl.unit_price, pl.pricing_unit,
		       pl.min_order_quantity, pl.has_transportation, COALESCE(pl.transportation_fee, 0.00),
		       pl.is_active, pl.approval_status, COALESCE(pl.review_notes, ''), COALESCE(pl.regular_price, pl.unit_price),
		       COALESCE(pl.discount_type, 'none'), COALESCE(pl.discount_value, 0.00),
		       COALESCE(pl.final_price, pl.unit_price), pl.max_order_quantity, pl.min_order_value, pl.available_stock,
		       COALESCE(pl.stock_tracking_mode, ''), COALESCE(pl.reserved_stock, 0), pl.low_stock_threshold,
		       COALESCE(pl.quantity_step, 1.00), COALESCE(pl.stock_version, 1),
		       COALESCE(pl.service_rules, '{}'::jsonb),
		       COALESCE(pl.images, '{}'::text[]), pl.deleted_at,
		       pl.created_at, pl.updated_at
		FROM public.product_listings pl
		LEFT JOIN public.app_users u ON u.id = pl.vendor_id
		LEFT JOIN public.service_categories sc ON sc.id = pl.category_id
		LEFT JOIN public.vendor_categories vc ON vc.id = pl.vendor_category_id
		%s
		ORDER BY pl.created_at DESC
		LIMIT $%d OFFSET $%d
	`, filterClause, argIdx, argIdx+1)

	args = append(args, limit, offset)
	rows, err := r.q().QueryContext(ctx, query, args...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()

	var list []*models.ProductListing
	for rows.Next() {
		pl := &models.ProductListing{}
		var maxOrd, minVal, availStock, lowThresh sql.NullFloat64
		var sRules []byte
		if err := rows.Scan(
			&pl.ID, &pl.VendorID, &pl.VendorName, &pl.CategoryID, &pl.CategoryName,
			&pl.VendorCategoryID, &pl.VendorCategoryName,
			&pl.Title, &pl.Description, &pl.ListingType, &pl.UnitPrice, &pl.PricingUnit,
			&pl.MinOrderQuantity, &pl.HasTransportation, &pl.TransportationFee,
			&pl.IsActive, &pl.ApprovalStatus, &pl.ReviewNotes, &pl.RegularPrice, &pl.DiscountType,
			&pl.DiscountValue, &pl.FinalPrice, &maxOrd, &minVal, &availStock,
			&pl.StockTrackingMode, &pl.ReservedStock, &lowThresh, &pl.QuantityStep, &pl.StockVersion,
			&sRules,
			pq.Array(&pl.Images), &pl.DeletedAt,
			&pl.CreatedAt, &pl.UpdatedAt,
		); err != nil {
			return nil, 0, err
		}
		if lowThresh.Valid {
			v := lowThresh.Float64
			pl.LowStockThreshold = &v
		}
		pl.ServiceRules = sRules
		if maxOrd.Valid {
			v := maxOrd.Float64
			pl.MaxOrderQuantity = &v
		}
		if minVal.Valid {
			v := minVal.Float64
			pl.MinOrderValue = &v
		}
		if availStock.Valid {
			v := availStock.Float64
			pl.AvailableStock = &v
		}
		list = append(list, pl)
	}

	return list, total, nil
}

func (r *pgAdminRepo) UpdateListingApproval(ctx context.Context, id uuid.UUID, status string) error {
	return r.UpdateListingApprovalWithNotes(ctx, id, status, "")
}

func (r *pgAdminRepo) UpdateListingApprovalWithNotes(ctx context.Context, id uuid.UUID, status, notes string) error {
	isActive := status == "approved"
	_, err := r.q().ExecContext(
		ctx,
		"UPDATE public.product_listings SET approval_status = $2, is_active = $3, review_notes = CASE WHEN $4 <> '' THEN $4 ELSE review_notes END, updated_at = NOW() WHERE id = $1",
		id, status, isActive, notes,
	)
	return err
}

func (r *pgAdminRepo) UpdateListingActiveStatus(ctx context.Context, id uuid.UUID, isActive bool) error {
	_, err := r.q().ExecContext(ctx, "UPDATE public.product_listings SET is_active = $2, updated_at = NOW() WHERE id = $1", id, isActive)
	return err
}

func (r *pgAdminRepo) GetListing(ctx context.Context, id uuid.UUID) (*models.ProductListing, error) {
	query := `
		SELECT pl.id, pl.vendor_id, COALESCE(u.full_name, 'Vendor'), pl.category_id, COALESCE(sc.name, 'General'),
		       pl.vendor_category_id, COALESCE(vc.name, ''),
		       pl.title, COALESCE(pl.description, ''), pl.listing_type, pl.unit_price, pl.pricing_unit,
		       pl.min_order_quantity, pl.has_transportation, COALESCE(pl.transportation_fee, 0.00),
		       pl.is_active, pl.approval_status, COALESCE(pl.review_notes, ''), COALESCE(pl.regular_price, pl.unit_price),
		       COALESCE(pl.discount_type, 'none'), COALESCE(pl.discount_value, 0.00),
		       COALESCE(pl.final_price, pl.unit_price), pl.max_order_quantity, pl.min_order_value, pl.available_stock,
		       COALESCE(pl.stock_tracking_mode, ''), COALESCE(pl.reserved_stock, 0), pl.low_stock_threshold,
		       COALESCE(pl.quantity_step, 1.00), COALESCE(pl.stock_version, 1),
		       COALESCE(pl.service_rules, '{}'::jsonb),
		       COALESCE(pl.images, '{}'::text[]), pl.deleted_at,
		       pl.created_at, pl.updated_at
		FROM public.product_listings pl
		LEFT JOIN public.app_users u ON u.id = pl.vendor_id
		LEFT JOIN public.service_categories sc ON sc.id = pl.category_id
		LEFT JOIN public.vendor_categories vc ON vc.id = pl.vendor_category_id
		WHERE pl.id = $1 AND pl.deleted_at IS NULL
	`
	pl := &models.ProductListing{}
	var maxOrd, minVal, availStock, lowThresh sql.NullFloat64
	var sRules []byte
	err := r.q().QueryRowContext(ctx, query, id).Scan(
		&pl.ID, &pl.VendorID, &pl.VendorName, &pl.CategoryID, &pl.CategoryName,
		&pl.VendorCategoryID, &pl.VendorCategoryName,
		&pl.Title, &pl.Description, &pl.ListingType, &pl.UnitPrice, &pl.PricingUnit,
		&pl.MinOrderQuantity, &pl.HasTransportation, &pl.TransportationFee,
		&pl.IsActive, &pl.ApprovalStatus, &pl.ReviewNotes, &pl.RegularPrice, &pl.DiscountType,
		&pl.DiscountValue, &pl.FinalPrice, &maxOrd, &minVal, &availStock,
		&pl.StockTrackingMode, &pl.ReservedStock, &lowThresh, &pl.QuantityStep, &pl.StockVersion,
		&sRules,
		pq.Array(&pl.Images), &pl.DeletedAt,
		&pl.CreatedAt, &pl.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	pl.ServiceRules = sRules
	if lowThresh.Valid {
		v := lowThresh.Float64
		pl.LowStockThreshold = &v
	}
	if maxOrd.Valid {
		v := maxOrd.Float64
		pl.MaxOrderQuantity = &v
	}
	if minVal.Valid {
		v := minVal.Float64
		pl.MinOrderValue = &v
	}
	if availStock.Valid {
		v := availStock.Float64
		pl.AvailableStock = &v
	}
	return pl, nil
}

func (r *pgAdminRepo) CreateListing(ctx context.Context, pl *models.ProductListing) error {
	now := time.Now().UTC()
	if pl.ID == uuid.Nil {
		pl.ID = uuid.New()
	}
	if pl.ApprovalStatus == "" {
		pl.ApprovalStatus = "approved"
	}
	if pl.Images == nil {
		pl.Images = []string{}
	}
	mode := pl.StockTrackingMode
	if !models.IsValidStockTrackingMode(mode) {
		if derived, mErr := models.DefaultStockTrackingModeForListingType(pl.ListingType); mErr == nil {
			mode = derived
		}
	}
	qStep := pl.QuantityStep
	if qStep <= 0 {
		qStep = 1.0
	}
	sRules := pl.ServiceRules
	if len(sRules) == 0 {
		sRules = []byte("{}")
	}

	query := `
		INSERT INTO public.product_listings (
			id, vendor_id, category_id, title, description, listing_type,
			unit_price, pricing_unit, min_order_quantity, has_transportation,
			transportation_fee, is_active, approval_status, service_rules,
			regular_price, discount_type, discount_value, final_price,
			max_order_quantity, min_order_value, available_stock,
			stock_tracking_mode, reserved_stock, low_stock_threshold, quantity_step, stock_version,
			images, created_at, updated_at
		) VALUES (
			$1, $2, $3, $4, $5, $6,
			$7, $8, $9, $10,
			$11, $12, $13, $14,
			$15, $16, $17, $18,
			$19, $20, $21,
			NULLIF($22, ''), 0.00, $23, $24, 1,
			$25, $26, $26
		)
	`
	_, err := r.q().ExecContext(ctx, query,
		pl.ID, pl.VendorID, pl.CategoryID, pl.Title, pl.Description, pl.ListingType,
		pl.UnitPrice, pl.PricingUnit, pl.MinOrderQuantity, pl.HasTransportation,
		pl.TransportationFee, pl.IsActive, pl.ApprovalStatus, sRules,
		pl.RegularPrice, pl.DiscountType, pl.DiscountValue, pl.FinalPrice,
		pl.MaxOrderQuantity, pl.MinOrderValue, pl.AvailableStock,
		mode, pl.LowStockThreshold, qStep,
		pq.Array(pl.Images), now,
	)
	return err
}

func (r *pgAdminRepo) UpdateListing(ctx context.Context, id uuid.UUID, pl *models.ProductListing) error {
	now := time.Now().UTC()
	sRules := pl.ServiceRules
	if len(sRules) == 0 {
		sRules = []byte("{}")
	}
	if pl.Images == nil {
		pl.Images = []string{}
	}

	mode := pl.StockTrackingMode
	if !models.IsValidStockTrackingMode(mode) {
		if derived, mErr := models.DefaultStockTrackingModeForListingType(pl.ListingType); mErr == nil {
			mode = derived
		}
	}
	qStep := pl.QuantityStep
	if qStep <= 0 {
		qStep = 1.0
	}

	query := `
		UPDATE public.product_listings
		SET title = $2, description = $3, category_id = $4, listing_type = $5,
		    unit_price = $6, pricing_unit = $7, min_order_quantity = $8,
		    has_transportation = $9, transportation_fee = $10, is_active = $11,
		    regular_price = $12, discount_type = $13, discount_value = $14, final_price = $15,
		    max_order_quantity = $16, min_order_value = $17, available_stock = $18,
		    service_rules = $19, images = $20, vendor_category_id = $21,
		    stock_tracking_mode = COALESCE(NULLIF($22, ''), stock_tracking_mode),
		    low_stock_threshold = $23,
		    quantity_step = $24,
		    stock_version = stock_version + 1,
		    updated_at = $25
		WHERE id = $1 AND deleted_at IS NULL
	`
	res, err := r.q().ExecContext(ctx, query,
		id, pl.Title, pl.Description, pl.CategoryID, pl.ListingType,
		pl.UnitPrice, pl.PricingUnit, pl.MinOrderQuantity,
		pl.HasTransportation, pl.TransportationFee, pl.IsActive,
		pl.RegularPrice, pl.DiscountType, pl.DiscountValue, pl.FinalPrice,
		pl.MaxOrderQuantity, pl.MinOrderValue, pl.AvailableStock,
		sRules, pq.Array(pl.Images), pl.VendorCategoryID,
		mode, pl.LowStockThreshold, qStep, now,
	)
	if err != nil {
		return err
	}
	rows, _ := res.RowsAffected()
	if rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (r *pgAdminRepo) DeleteListing(ctx context.Context, id uuid.UUID) error {
	now := time.Now().UTC()
	query := `
		UPDATE public.product_listings
		SET is_active = FALSE, approval_status = 'archived', deleted_at = $2, updated_at = $2
		WHERE id = $1 AND deleted_at IS NULL
	`
	res, err := r.q().ExecContext(ctx, query, id, now)
	if err != nil {
		return err
	}
	rows, _ := res.RowsAffected()
	if rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (r *pgAdminRepo) AddListingImage(ctx context.Context, id uuid.UUID, imageURL string) error {
	now := time.Now().UTC()
	query := `
		UPDATE public.product_listings
		SET images = array_append(images, $2), updated_at = $3
		WHERE id = $1 AND deleted_at IS NULL
	`
	res, err := r.q().ExecContext(ctx, query, id, imageURL, now)
	if err != nil {
		return err
	}
	rows, _ := res.RowsAffected()
	if rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (r *pgAdminRepo) RemoveListingImage(ctx context.Context, id uuid.UUID, imageURL string) error {
	now := time.Now().UTC()
	query := `
		UPDATE public.product_listings
		SET images = array_remove(images, $2), updated_at = $3
		WHERE id = $1 AND deleted_at IS NULL
	`
	res, err := r.q().ExecContext(ctx, query, id, imageURL, now)
	if err != nil {
		return err
	}
	rows, _ := res.RowsAffected()
	if rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (r *pgAdminRepo) ReorderListingImages(ctx context.Context, id uuid.UUID, images []string) error {
	now := time.Now().UTC()
	query := `
		UPDATE public.product_listings
		SET images = $2, updated_at = $3
		WHERE id = $1 AND deleted_at IS NULL
	`
	res, err := r.q().ExecContext(ctx, query, id, pq.Array(images), now)
	if err != nil {
		return err
	}
	rows, _ := res.RowsAffected()
	if rows == 0 {
		return ErrNotFound
	}
	return nil
}

// -----------------------------------------------------------------------------
// 8. Bookings & Orders
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) ListOrders(ctx context.Context, status string, search string, limit, offset int) ([]*models.AdminOrder, int64, error) {
	if limit <= 0 {
		limit = 20
	}
	var conditions []string
	var args []interface{}
	argIdx := 1

	if status != "" {
		if status == "service_booking" || status == "product_order" {
			conditions = append(conditions, fmt.Sprintf("COALESCE(o.order_type, 'product_order') = $%d", argIdx))
		} else {
			conditions = append(conditions, fmt.Sprintf("o.status = $%d", argIdx))
		}
		args = append(args, status)
		argIdx++
	}

	if search != "" {
		conditions = append(conditions, fmt.Sprintf("(cu.full_name ILIKE $%d OR vu.full_name ILIKE $%d OR cu.phone LIKE $%d)", argIdx, argIdx, argIdx))
		args = append(args, "%"+search+"%")
		argIdx++
	}

	whereClause := ""
	if len(conditions) > 0 {
		whereClause = "WHERE " + strings.Join(conditions, " AND ")
	}

	countQuery := fmt.Sprintf(`
		SELECT COUNT(*) 
		FROM public.orders o
		LEFT JOIN public.app_users cu ON cu.id = o.customer_id
		LEFT JOIN public.app_users vu ON vu.id = o.vendor_id
		%s
	`, whereClause)

	var total int64
	if err := r.q().QueryRowContext(ctx, countQuery, args...).Scan(&total); err != nil {
		return nil, 0, err
	}

	query := fmt.Sprintf(`
		SELECT o.id, COALESCE(o.order_type, 'product_order'), o.customer_id, COALESCE(cu.full_name, 'Customer'), COALESCE(cu.phone, ''),
		       o.vendor_id, COALESCE(vu.full_name, 'Vendor'), COALESCE(vu.phone, ''),
		       o.listing_id, COALESCE(pl.title, ''), o.status, o.total_amount, o.commission_amount,
		       o.order_details, COALESCE(o.dispute_reason, ''), COALESCE(o.dispute_resolution, ''), o.resolved_by, o.resolved_at,
		       sb.id, sb.service_date, COALESCE(sb.timezone, 'UTC'), sb.start_at, sb.end_at,
		       COALESCE(sb.duration_minutes, 0), COALESCE(sb.service_address, '{}'::jsonb), COALESCE(sb.booking_status, ''),
		       COALESCE(sb.reschedule_count, 0), COALESCE(sb.special_instructions, ''),
		       o.created_at, o.updated_at
		FROM public.orders o
		LEFT JOIN public.app_users cu ON cu.id = o.customer_id
		LEFT JOIN public.app_users vu ON vu.id = o.vendor_id
		LEFT JOIN public.product_listings pl ON pl.id = o.listing_id
		LEFT JOIN public.service_bookings sb ON sb.order_id = o.id
		%s
		ORDER BY o.created_at DESC
		LIMIT $%d OFFSET $%d
	`, whereClause, argIdx, argIdx+1)

	args = append(args, limit, offset)
	rows, err := r.q().QueryContext(ctx, query, args...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()

	var list []*models.AdminOrder
	for rows.Next() {
		ao := &models.AdminOrder{}
		var details []byte
		var resBy *uuid.UUID
		var sbID *uuid.UUID
		var sbDate *time.Time
		var sbStart, sbEnd *time.Time
		var sbTz, sbStatus, sbInstructions string
		var sbDuration, sbResched int
		var sbAddr []byte

		if err := rows.Scan(
			&ao.ID, &ao.OrderType, &ao.CustomerID, &ao.CustomerName, &ao.CustomerPhone,
			&ao.VendorID, &ao.VendorName, &ao.VendorPhone,
			&ao.ListingID, &ao.ListingTitle, &ao.Status, &ao.TotalAmount, &ao.CommissionAmount,
			&details, &ao.DisputeReason, &ao.DisputeResolution, &resBy, &ao.ResolvedAt,
			&sbID, &sbDate, &sbTz, &sbStart, &sbEnd,
			&sbDuration, &sbAddr, &sbStatus,
			&sbResched, &sbInstructions,
			&ao.CreatedAt, &ao.UpdatedAt,
		); err != nil {
			return nil, 0, err
		}
		ao.OrderDetails = details
		ao.ResolvedBy = resBy

		if sbID != nil {
			dateStr := ""
			if sbDate != nil {
				dateStr = sbDate.Format("2006-01-02")
			}
			var startVal, endVal time.Time
			if sbStart != nil {
				startVal = *sbStart
			}
			if sbEnd != nil {
				endVal = *sbEnd
			}
			ao.Booking = &models.ServiceBooking{
				ID:                  *sbID,
				OrderID:             ao.ID,
				CustomerID:          ao.CustomerID,
				VendorID:            ao.VendorID,
				ServiceDate:         dateStr,
				Timezone:            sbTz,
				StartAt:             startVal,
				EndAt:               endVal,
				DurationMinutes:     sbDuration,
				ServiceAddress:      sbAddr,
				BookingStatus:       sbStatus,
				RescheduleCount:     sbResched,
				SpecialInstructions: sbInstructions,
			}
		}

		list = append(list, ao)
	}

	return list, total, nil
}

func (r *pgAdminRepo) GetOrder(ctx context.Context, id uuid.UUID) (*models.AdminOrder, error) {
	query := `
		SELECT o.id, COALESCE(o.order_type, 'product_order'), o.customer_id, COALESCE(cu.full_name, 'Customer'), COALESCE(cu.phone, ''),
		       o.vendor_id, COALESCE(vu.full_name, 'Vendor'), COALESCE(vu.phone, ''),
		       o.listing_id, COALESCE(pl.title, ''), o.status, o.total_amount, o.commission_amount,
		       o.order_details, COALESCE(o.dispute_reason, ''), COALESCE(o.dispute_resolution, ''), o.resolved_by, o.resolved_at,
		       o.created_at, o.updated_at
		FROM public.orders o
		LEFT JOIN public.app_users cu ON cu.id = o.customer_id
		LEFT JOIN public.app_users vu ON vu.id = o.vendor_id
		LEFT JOIN public.product_listings pl ON pl.id = o.listing_id
		WHERE o.id = $1
	`
	ao := &models.AdminOrder{}
	var details []byte
	var resBy *uuid.UUID
	err := r.q().QueryRowContext(ctx, query, id).Scan(
		&ao.ID, &ao.OrderType, &ao.CustomerID, &ao.CustomerName, &ao.CustomerPhone,
		&ao.VendorID, &ao.VendorName, &ao.VendorPhone,
		&ao.ListingID, &ao.ListingTitle, &ao.Status, &ao.TotalAmount, &ao.CommissionAmount,
		&details, &ao.DisputeReason, &ao.DisputeResolution, &resBy, &ao.ResolvedAt,
		&ao.CreatedAt, &ao.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	ao.OrderDetails = details
	ao.ResolvedBy = resBy

	// Populate appointment details if this order has a service booking
	var booking models.ServiceBooking
	var bDate time.Time
	bErr := r.q().QueryRowContext(ctx, `
		SELECT id, order_id, customer_id, vendor_id, service_date, timezone, start_at, end_at, duration_minutes, service_address, booking_status, reschedule_count, COALESCE(special_instructions, ''), created_at, updated_at
		FROM public.service_bookings
		WHERE order_id = $1
	`, id).Scan(
		&booking.ID, &booking.OrderID, &booking.CustomerID, &booking.VendorID,
		&bDate, &booking.Timezone, &booking.StartAt, &booking.EndAt,
		&booking.DurationMinutes, &booking.ServiceAddress, &booking.BookingStatus,
		&booking.RescheduleCount, &booking.SpecialInstructions, &booking.CreatedAt, &booking.UpdatedAt,
	)
	if bErr == nil {
		booking.ServiceDate = bDate.Format("2006-01-02")
		ao.Booking = &booking
	}

	return ao, nil
}

func (r *pgAdminRepo) UpdateOrderDispute(ctx context.Context, id uuid.UUID, resolution string, adminID uuid.UUID) error {
	now := time.Now().UTC()
	query := `
		UPDATE public.orders
		SET dispute_resolution = $2, resolved_by = $3, resolved_at = $4, status = 'completed', updated_at = NOW()
		WHERE id = $1
	`
	_, err := r.q().ExecContext(ctx, query, id, resolution, adminID, now)
	return err
}

// -----------------------------------------------------------------------------
// 9. Requests & Quotations
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) ListQuotationRequests(ctx context.Context, status string, limit, offset int) ([]*models.QuotationRequest, int64, error) {
	if limit <= 0 {
		limit = 20
	}
	statusClause := ""
	var args []interface{}
	argIdx := 1

	if status != "" {
		statusClause = fmt.Sprintf("WHERE qr.status = $%d", argIdx)
		args = append(args, status)
		argIdx++
	}

	countQuery := fmt.Sprintf("SELECT COUNT(*) FROM public.quotation_requests qr %s", statusClause)
	var total int64
	if err := r.q().QueryRowContext(ctx, countQuery, args...).Scan(&total); err != nil {
		return nil, 0, err
	}

	query := fmt.Sprintf(`
		SELECT qr.id, qr.customer_id, COALESCE(u.full_name, ''), qr.category_id, COALESCE(sc.name, ''),
		       qr.title, qr.details, qr.status, qr.created_at, qr.updated_at
		FROM public.quotation_requests qr
		JOIN public.app_users u ON u.id = qr.customer_id
		LEFT JOIN public.service_categories sc ON sc.id = qr.category_id
		%s
		ORDER BY qr.created_at DESC
		LIMIT $%d OFFSET $%d
	`, statusClause, argIdx, argIdx+1)

	args = append(args, limit, offset)
	rows, err := r.q().QueryContext(ctx, query, args...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()

	var list []*models.QuotationRequest
	for rows.Next() {
		qr := &models.QuotationRequest{}
		var details []byte
		var catID *uuid.UUID
		if err := rows.Scan(
			&qr.ID, &qr.CustomerID, &qr.CustomerName, &catID, &qr.CategoryName,
			&qr.Title, &details, &qr.Status, &qr.CreatedAt, &qr.UpdatedAt,
		); err != nil {
			return nil, 0, err
		}
		qr.CategoryID = catID
		qr.Details = details
		list = append(list, qr)
	}

	return list, total, nil
}

func (r *pgAdminRepo) GetQuotationRequest(ctx context.Context, id uuid.UUID) (*models.QuotationRequest, error) {
	query := `
		SELECT qr.id, qr.customer_id, COALESCE(u.full_name, ''), qr.category_id, COALESCE(sc.name, ''),
		       qr.title, qr.details, qr.status, qr.created_at, qr.updated_at
		FROM public.quotation_requests qr
		JOIN public.app_users u ON u.id = qr.customer_id
		LEFT JOIN public.service_categories sc ON sc.id = qr.category_id
		WHERE qr.id = $1
	`
	qr := &models.QuotationRequest{}
	var details []byte
	var catID *uuid.UUID
	err := r.q().QueryRowContext(ctx, query, id).Scan(
		&qr.ID, &qr.CustomerID, &qr.CustomerName, &catID, &qr.CategoryName,
		&qr.Title, &details, &qr.Status, &qr.CreatedAt, &qr.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	qr.CategoryID = catID
	qr.Details = details

	// Fetch bids
	bidQuery := `
		SELECT q.id, q.request_id, q.vendor_id, COALESCE(u.full_name, ''), q.offered_price, q.notes, q.status, q.created_at, q.updated_at
		FROM public.quotations q
		JOIN public.app_users u ON u.id = q.vendor_id
		WHERE q.request_id = $1
		ORDER BY q.created_at ASC
	`
	bRows, err := r.q().QueryContext(ctx, bidQuery, id)
	if err == nil {
		defer bRows.Close()
		for bRows.Next() {
			b := &models.Quotation{}
			_ = bRows.Scan(
				&b.ID, &b.RequestID, &b.VendorID, &b.VendorName, &b.OfferedPrice,
				&b.Notes, &b.Status, &b.CreatedAt, &b.UpdatedAt,
			)
			qr.Quotations = append(qr.Quotations, b)
		}
	}

	return qr, nil
}

// -----------------------------------------------------------------------------
// 10. Payments & Commission
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) ListPayments(ctx context.Context, paymentType, status string, limit, offset int) ([]*models.PaymentRecord, int64, error) {
	if limit <= 0 {
		limit = 20
	}
	var conditions []string
	var args []interface{}
	argIdx := 1

	if paymentType != "" {
		conditions = append(conditions, fmt.Sprintf("p.payment_type = $%d", argIdx))
		args = append(args, paymentType)
		argIdx++
	}
	if status != "" {
		conditions = append(conditions, fmt.Sprintf("p.status = $%d", argIdx))
		args = append(args, status)
		argIdx++
	}

	whereClause := ""
	if len(conditions) > 0 {
		whereClause = "WHERE " + strings.Join(conditions, " AND ")
	}

	countQuery := fmt.Sprintf("SELECT COUNT(*) FROM public.payment_records p %s", whereClause)
	var total int64
	if err := r.q().QueryRowContext(ctx, countQuery, args...).Scan(&total); err != nil {
		return nil, 0, err
	}

	query := fmt.Sprintf(`
		SELECT p.id, p.order_id, p.payer_id, COALESCE(u.full_name, ''), p.amount, 
		       p.payment_type, p.status, p.reference_number, p.notes, p.created_at
		FROM public.payment_records p
		LEFT JOIN public.app_users u ON u.id = p.payer_id
		%s
		ORDER BY p.created_at DESC
		LIMIT $%d OFFSET $%d
	`, whereClause, argIdx, argIdx+1)

	args = append(args, limit, offset)
	rows, err := r.q().QueryContext(ctx, query, args...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()

	var list []*models.PaymentRecord
	for rows.Next() {
		pr := &models.PaymentRecord{}
		if err := rows.Scan(
			&pr.ID, &pr.OrderID, &pr.PayerID, &pr.PayerName, &pr.Amount,
			&pr.PaymentType, &pr.Status, &pr.ReferenceNumber, &pr.Notes, &pr.CreatedAt,
		); err != nil {
			return nil, 0, err
		}
		list = append(list, pr)
	}

	return list, total, nil
}

func (r *pgAdminRepo) ListCommissionRules(ctx context.Context) ([]*models.CommissionRule, error) {
	query := `
		SELECT cr.id, cr.category_id, COALESCE(sc.name, 'Global Default'), cr.commission_percent, cr.fixed_fee, cr.is_active, cr.created_at, cr.updated_at
		FROM public.commission_rules cr
		LEFT JOIN public.service_categories sc ON sc.id = cr.category_id
		ORDER BY cr.created_at ASC
	`
	rows, err := r.q().QueryContext(ctx, query)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var list []*models.CommissionRule
	for rows.Next() {
		cr := &models.CommissionRule{}
		if err := rows.Scan(
			&cr.ID, &cr.CategoryID, &cr.CategoryName, &cr.CommissionPercent, &cr.FixedFee, &cr.IsActive, &cr.CreatedAt, &cr.UpdatedAt,
		); err != nil {
			return nil, err
		}
		list = append(list, cr)
	}
	return list, nil
}

func (r *pgAdminRepo) SetCommissionRule(ctx context.Context, rule *models.CommissionRule) error {
	if rule.ID == uuid.Nil {
		rule.ID = uuid.New()
	}
	now := time.Now().UTC()
	rule.CreatedAt = now
	rule.UpdatedAt = now

	query := `
		INSERT INTO public.commission_rules (id, category_id, commission_percent, fixed_fee, is_active, created_at, updated_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7)
		ON CONFLICT (id) DO UPDATE SET
			commission_percent = EXCLUDED.commission_percent,
			fixed_fee = EXCLUDED.fixed_fee,
			is_active = EXCLUDED.is_active,
			updated_at = EXCLUDED.updated_at
	`
	_, err := r.q().ExecContext(ctx, query, rule.ID, rule.CategoryID, rule.CommissionPercent, rule.FixedFee, rule.IsActive, rule.CreatedAt, rule.UpdatedAt)
	return err
}

// -----------------------------------------------------------------------------
// 11. Audit Logs
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) CreateAuditLog(ctx context.Context, l *models.AuditLog) error {
	if l.ID == uuid.Nil {
		l.ID = uuid.New()
	}
	l.CreatedAt = time.Now().UTC()

	query := `
		INSERT INTO public.audit_logs (
			id, admin_id, admin_name, admin_role, action, entity_type, entity_id, old_values, new_values, ip_address, created_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
	`
	_, err := r.q().ExecContext(ctx, query,
		l.ID, l.AdminID, l.AdminName, l.AdminRole, l.Action, l.EntityType, l.EntityID,
		l.OldValues, l.NewValues, l.IPAddress, l.CreatedAt,
	)
	return err
}

func (r *pgAdminRepo) ListAuditLogs(ctx context.Context, entityType, action string, limit, offset int) ([]*models.AuditLog, int64, error) {
	if limit <= 0 {
		limit = 20
	}
	var conditions []string
	var args []interface{}
	argIdx := 1

	if entityType != "" {
		conditions = append(conditions, fmt.Sprintf("entity_type = $%d", argIdx))
		args = append(args, entityType)
		argIdx++
	}
	if action != "" {
		conditions = append(conditions, fmt.Sprintf("action = $%d", argIdx))
		args = append(args, action)
		argIdx++
	}

	whereClause := ""
	if len(conditions) > 0 {
		whereClause = "WHERE " + strings.Join(conditions, " AND ")
	}

	countQuery := fmt.Sprintf("SELECT COUNT(*) FROM public.audit_logs %s", whereClause)
	var total int64
	if err := r.q().QueryRowContext(ctx, countQuery, args...).Scan(&total); err != nil {
		return nil, 0, err
	}

	query := fmt.Sprintf(`
		SELECT id, admin_id, admin_name, admin_role, action, entity_type, entity_id, old_values, new_values, ip_address, created_at
		FROM public.audit_logs
		%s
		ORDER BY created_at DESC
		LIMIT $%d OFFSET $%d
	`, whereClause, argIdx, argIdx+1)

	args = append(args, limit, offset)
	rows, err := r.q().QueryContext(ctx, query, args...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()

	var list []*models.AuditLog
	for rows.Next() {
		l := &models.AuditLog{}
		var oldV, newV []byte
		var aID *uuid.UUID
		if err := rows.Scan(
			&l.ID, &aID, &l.AdminName, &l.AdminRole, &l.Action, &l.EntityType, &l.EntityID,
			&oldV, &newV, &l.IPAddress, &l.CreatedAt,
		); err != nil {
			return nil, 0, err
		}
		l.AdminID = aID
		l.OldValues = oldV
		l.NewValues = newV
		list = append(list, l)
	}

	return list, total, nil
}

// -----------------------------------------------------------------------------
// 12. Settings
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) GetSettings(ctx context.Context) (map[string]interface{}, error) {
	query := `SELECT key, value FROM public.system_settings`
	rows, err := r.q().QueryContext(ctx, query)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	settings := make(map[string]interface{})
	for rows.Next() {
		var key string
		var valBytes []byte
		if err := rows.Scan(&key, &valBytes); err != nil {
			return nil, err
		}
		var parsed interface{}
		_ = json.Unmarshal(valBytes, &parsed)
		settings[key] = parsed
	}
	return settings, nil
}

func (r *pgAdminRepo) UpdateSetting(ctx context.Context, key string, val interface{}, adminID uuid.UUID) error {
	valBytes, err := json.Marshal(val)
	if err != nil {
		return err
	}

	query := `
		INSERT INTO public.system_settings (key, value, updated_by, updated_at)
		VALUES ($1, $2, $3, NOW())
		ON CONFLICT (key) DO UPDATE SET
			value = EXCLUDED.value,
			updated_by = EXCLUDED.updated_by,
			updated_at = NOW()
	`
	_, err = r.q().ExecContext(ctx, query, key, valBytes, adminID)
	return err
}

// -----------------------------------------------------------------------------
// 13. Notifications & Real-Time Alerts
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) ListNotifications(ctx context.Context, limit, offset int) ([]*models.AdminNotification, int64, error) {
	if limit <= 0 {
		limit = 50
	}
	var total int64
	if err := r.q().QueryRowContext(ctx, `SELECT COUNT(*) FROM public.admin_notifications`).Scan(&total); err != nil {
		return nil, 0, err
	}

	query := `
		SELECT id, title, message, target_role, is_broadcast, COALESCE(reference_type, ''),
		       reference_id, is_read, created_by, created_at
		FROM public.admin_notifications
		ORDER BY created_at DESC
		LIMIT $1 OFFSET $2
	`
	rows, err := r.q().QueryContext(ctx, query, limit, offset)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()

	var list []*models.AdminNotification
	for rows.Next() {
		n := &models.AdminNotification{}
		var refID, createdBy *uuid.UUID
		if err := rows.Scan(
			&n.ID, &n.Title, &n.Message, &n.TargetRole, &n.IsBroadcast,
			&n.ReferenceType, &refID, &n.IsRead, &createdBy, &n.CreatedAt,
		); err != nil {
			return nil, 0, err
		}
		n.ReferenceID = refID
		n.CreatedBy = createdBy
		list = append(list, n)
	}
	return list, total, nil
}

func (r *pgAdminRepo) CreateNotification(ctx context.Context, notif *models.AdminNotification) error {
	if notif.ID == uuid.Nil {
		notif.ID = uuid.New()
	}
	now := time.Now().UTC()
	notif.CreatedAt = now

	query := `
		INSERT INTO public.admin_notifications (
			id, title, message, target_role, is_broadcast, reference_type, reference_id, is_read, created_by, created_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
	`
	_, err := r.q().ExecContext(ctx, query,
		notif.ID, notif.Title, notif.Message, notif.TargetRole, notif.IsBroadcast,
		notif.ReferenceType, notif.ReferenceID, notif.IsRead, notif.CreatedBy, notif.CreatedAt,
	)
	return err
}

func (r *pgAdminRepo) MarkNotificationRead(ctx context.Context, id uuid.UUID) error {
	_, err := r.q().ExecContext(ctx, "UPDATE public.admin_notifications SET is_read = TRUE WHERE id = $1", id)
	return err
}

// -----------------------------------------------------------------------------
// 14. Listing & Price Change Requests
// -----------------------------------------------------------------------------

func (r *pgAdminRepo) ListListingUpdateRequests(ctx context.Context, status string, limit, offset int) ([]*models.ListingUpdateRequest, int64, error) {
	if limit <= 0 {
		limit = 50
	}
	statusClause := ""
	var args []interface{}
	argIdx := 1

	if status != "" {
		statusClause = fmt.Sprintf("WHERE lur.status = $%d", argIdx)
		args = append(args, status)
		argIdx++
	}

	countQuery := fmt.Sprintf("SELECT COUNT(*) FROM public.listing_update_requests lur %s", statusClause)
	var total int64
	if err := r.q().QueryRowContext(ctx, countQuery, args...).Scan(&total); err != nil {
		return nil, 0, err
	}

	query := fmt.Sprintf(`
		SELECT lur.id, lur.listing_id, COALESCE(pl.title, ''), lur.vendor_id, COALESCE(u.full_name, ''),
		       lur.request_type, lur.old_values, lur.proposed_values, lur.status,
		       COALESCE(lur.admin_notes, ''), lur.reviewed_by, lur.reviewed_at,
		       lur.created_at, lur.updated_at
		FROM public.listing_update_requests lur
		JOIN public.product_listings pl ON pl.id = lur.listing_id
		JOIN public.app_users u ON u.id = lur.vendor_id
		%s
		ORDER BY lur.created_at DESC
		LIMIT $%d OFFSET $%d
	`, statusClause, argIdx, argIdx+1)

	args = append(args, limit, offset)
	rows, err := r.q().QueryContext(ctx, query, args...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()

	var list []*models.ListingUpdateRequest
	for rows.Next() {
		req := &models.ListingUpdateRequest{}
		var oldBytes, propBytes []byte
		var revBy *uuid.UUID
		if err := rows.Scan(
			&req.ID, &req.ListingID, &req.ListingTitle, &req.VendorID, &req.VendorName,
			&req.RequestType, &oldBytes, &propBytes, &req.Status,
			&req.AdminNotes, &revBy, &req.ReviewedAt,
			&req.CreatedAt, &req.UpdatedAt,
		); err != nil {
			return nil, 0, err
		}
		req.OldValues = oldBytes
		req.ProposedValues = propBytes
		req.ReviewedBy = revBy
		list = append(list, req)
	}
	return list, total, nil
}

func (r *pgAdminRepo) GetListingUpdateRequest(ctx context.Context, id uuid.UUID) (*models.ListingUpdateRequest, error) {
	query := `
		SELECT lur.id, lur.listing_id, COALESCE(pl.title, ''), lur.vendor_id, COALESCE(u.full_name, ''),
		       lur.request_type, lur.old_values, lur.proposed_values, lur.status,
		       COALESCE(lur.admin_notes, ''), lur.reviewed_by, lur.reviewed_at,
		       lur.created_at, lur.updated_at
		FROM public.listing_update_requests lur
		JOIN public.product_listings pl ON pl.id = lur.listing_id
		JOIN public.app_users u ON u.id = lur.vendor_id
		WHERE lur.id = $1
	`
	req := &models.ListingUpdateRequest{}
	var oldBytes, propBytes []byte
	var revBy *uuid.UUID
	err := r.q().QueryRowContext(ctx, query, id).Scan(
		&req.ID, &req.ListingID, &req.ListingTitle, &req.VendorID, &req.VendorName,
		&req.RequestType, &oldBytes, &propBytes, &req.Status,
		&req.AdminNotes, &revBy, &req.ReviewedAt,
		&req.CreatedAt, &req.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	req.OldValues = oldBytes
	req.ProposedValues = propBytes
	req.ReviewedBy = revBy
	return req, nil
}

func (r *pgAdminRepo) ReviewListingUpdateRequest(ctx context.Context, id uuid.UUID, status, adminNotes string, adminID uuid.UUID) error {
	req, err := r.GetListingUpdateRequest(ctx, id)
	if err != nil {
		return err
	}
	now := time.Now().UTC()

	// If approved, update the actual product_listing
	if status == "approved" {
		var prop map[string]interface{}
		if err := json.Unmarshal(req.ProposedValues, &prop); err == nil {
			var regPrice, discVal, finPrice, unitPrice, minOrd, maxOrd, availStock, transFee float64
			var discType, pUnit, title, desc string
			var hasTrans bool

			if v, ok := prop["regular_price"].(float64); ok {
				regPrice = v
			}
			if v, ok := prop["discount_type"].(string); ok {
				discType = v
			}
			if v, ok := prop["discount_value"].(float64); ok {
				discVal = v
			}
			if v, ok := prop["final_price"].(float64); ok {
				finPrice = v
			}
			if v, ok := prop["unit_price"].(float64); ok {
				unitPrice = v
			}
			if v, ok := prop["min_order_quantity"].(float64); ok {
				minOrd = v
			}
			if v, ok := prop["max_order_quantity"].(float64); ok {
				maxOrd = v
			}
			if v, ok := prop["available_stock"].(float64); ok {
				availStock = v
			}
			if v, ok := prop["pricing_unit"].(string); ok {
				pUnit = v
			}
			if v, ok := prop["title"].(string); ok {
				title = v
			}
			if v, ok := prop["description"].(string); ok {
				desc = v
			}
			if v, ok := prop["has_transportation"].(bool); ok {
				hasTrans = v
			}
			if v, ok := prop["transportation_fee"].(float64); ok {
				transFee = v
			}

			if finPrice <= 0 && regPrice > 0 {
				if discType == "percentage" && discVal > 0 {
					finPrice = regPrice * (1.0 - (discVal / 100.0))
				} else if discType == "fixed" && discVal > 0 {
					finPrice = regPrice - discVal
				} else {
					finPrice = regPrice
				}
			}
			if unitPrice <= 0 {
				unitPrice = finPrice
			}

			var maxOrdPtr, availStockPtr *float64
			if v, ok := prop["max_order_quantity"].(float64); ok && v > 0 {
				maxOrdPtr = &v
			}
			if v, ok := prop["available_stock"].(float64); ok && v >= 0 {
				availStockPtr = &v
			}

			updateListingQuery := `
				UPDATE public.product_listings
				SET regular_price = CASE WHEN $2 > 0 THEN $2 ELSE regular_price END,
				    discount_type = CASE WHEN $3 <> '' THEN $3 ELSE discount_type END,
				    discount_value = CASE WHEN $4 >= 0 THEN $4 ELSE discount_value END,
				    final_price = CASE WHEN $5 > 0 THEN $5 ELSE final_price END,
				    unit_price = CASE WHEN $6 > 0 THEN $6 ELSE unit_price END,
				    pricing_unit = CASE WHEN $7 <> '' THEN $7 ELSE pricing_unit END,
				    min_order_quantity = CASE WHEN $8 > 0 THEN $8 ELSE min_order_quantity END,
				    title = CASE WHEN $9 <> '' THEN $9 ELSE title END,
				    description = CASE WHEN $10 <> '' THEN $10 ELSE description END,
				    has_transportation = $11,
				    transportation_fee = $12,
				    max_order_quantity = COALESCE($13, max_order_quantity),
				    available_stock = COALESCE($14, available_stock),
				    stock_version = stock_version + CASE WHEN $14 IS NOT NULL THEN 1 ELSE 0 END,
				    updated_at = NOW()
				WHERE id = $1
			`
			if _, err := r.q().ExecContext(ctx, updateListingQuery,
				req.ListingID, regPrice, discType, discVal, finPrice, unitPrice,
				pUnit, minOrd, title, desc, hasTrans, transFee, maxOrdPtr, availStockPtr,
			); err != nil {
				return fmt.Errorf("failed to apply approved listing update to product_listings: %w", err)
			}
			_ = maxOrd
			_ = availStock
		}
	}

	updateReqQuery := `
		UPDATE public.listing_update_requests
		SET status = $2, admin_notes = $3, reviewed_by = $4, reviewed_at = $5, updated_at = $5
		WHERE id = $1
	`
	_, err = r.q().ExecContext(ctx, updateReqQuery, id, status, adminNotes, adminID, now)
	return err
}

// -----------------------------------------------------------------------------
// 15. Promotional Banners
// -----------------------------------------------------------------------------

func scanPromotionalBannerRow(scanner interface{ Scan(dest ...any) error }) (*models.PromotionalBanner, error) {
	b := &models.PromotionalBanner{}
	var title, subtitle, buttonText, catName sql.NullString
	var destCatID, createdBy, updatedBy uuid.NullUUID
	var startsAt, endsAt, deletedAt sql.NullTime

	err := scanner.Scan(
		&b.ID, &b.Name, &b.ImageURL, &title, &subtitle, &buttonText,
		&b.DestinationType, &destCatID, &catName, &b.DisplayOrder,
		&startsAt, &endsAt, &b.IsActive, &b.IsPublished,
		&createdBy, &updatedBy, &b.CreatedAt, &b.UpdatedAt, &deletedAt,
	)
	if err != nil {
		return nil, err
	}
	b.Title = title.String
	b.Subtitle = subtitle.String
	b.ButtonText = buttonText.String
	b.DestinationCategoryName = catName.String
	if destCatID.Valid {
		id := destCatID.UUID
		b.DestinationCategoryID = &id
	}
	if createdBy.Valid {
		id := createdBy.UUID
		b.CreatedBy = &id
	}
	if updatedBy.Valid {
		id := updatedBy.UUID
		b.UpdatedBy = &id
	}
	if startsAt.Valid {
		t := startsAt.Time
		b.StartsAt = &t
	}
	if endsAt.Valid {
		t := endsAt.Time
		b.EndsAt = &t
	}
	if deletedAt.Valid {
		t := deletedAt.Time
		b.DeletedAt = &t
	}
	return b, nil
}

func (r *pgAdminRepo) ListPromotionalBanners(ctx context.Context, includeInactive bool) ([]*models.PromotionalBanner, error) {
	query := `
		SELECT
			b.id, b.name, b.image_url, b.title, b.subtitle, b.button_text,
			b.destination_type, b.destination_category_id, sc.name, b.display_order,
			b.starts_at, b.ends_at, b.is_active, b.is_published,
			b.created_by, b.updated_by, b.created_at, b.updated_at, b.deleted_at
		FROM public.promotional_banners b
		LEFT JOIN public.service_categories sc ON sc.id = b.destination_category_id AND sc.deleted_at IS NULL
		WHERE b.deleted_at IS NULL
	`
	if !includeInactive {
		query += ` AND b.is_active = TRUE AND b.is_published = TRUE`
	}
	query += ` ORDER BY b.display_order ASC, b.created_at DESC`

	rows, err := r.q().QueryContext(ctx, query)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var list []*models.PromotionalBanner
	for rows.Next() {
		b, err := scanPromotionalBannerRow(rows)
		if err != nil {
			return nil, err
		}
		list = append(list, b)
	}
	return list, rows.Err()
}

func (r *pgAdminRepo) GetPromotionalBanner(ctx context.Context, id uuid.UUID) (*models.PromotionalBanner, error) {
	query := `
		SELECT
			b.id, b.name, b.image_url, b.title, b.subtitle, b.button_text,
			b.destination_type, b.destination_category_id, sc.name, b.display_order,
			b.starts_at, b.ends_at, b.is_active, b.is_published,
			b.created_by, b.updated_by, b.created_at, b.updated_at, b.deleted_at
		FROM public.promotional_banners b
		LEFT JOIN public.service_categories sc ON sc.id = b.destination_category_id AND sc.deleted_at IS NULL
		WHERE b.id = $1 AND b.deleted_at IS NULL
	`
	b, err := scanPromotionalBannerRow(r.q().QueryRowContext(ctx, query, id))
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	return b, nil
}

func (r *pgAdminRepo) CreatePromotionalBanner(ctx context.Context, banner *models.PromotionalBanner) error {
	if banner.ID == uuid.Nil {
		banner.ID = uuid.New()
	}
	now := time.Now().UTC()
	banner.CreatedAt = now
	banner.UpdatedAt = now

	query := `
		INSERT INTO public.promotional_banners (
			id, name, image_url, title, subtitle, button_text,
			destination_type, destination_category_id, display_order,
			starts_at, ends_at, is_active, is_published,
			created_by, updated_by, created_at, updated_at
		) VALUES (
			$1, $2, $3, NULLIF($4, ''), NULLIF($5, ''), NULLIF($6, ''),
			$7, $8, $9,
			$10, $11, $12, $13,
			$14, $15, $16, $16
		)
	`
	_, err := r.q().ExecContext(ctx, query,
		banner.ID, banner.Name, banner.ImageURL, banner.Title, banner.Subtitle, banner.ButtonText,
		banner.DestinationType, banner.DestinationCategoryID, banner.DisplayOrder,
		banner.StartsAt, banner.EndsAt, banner.IsActive, banner.IsPublished,
		banner.CreatedBy, banner.UpdatedBy, now,
	)
	return err
}

func (r *pgAdminRepo) UpdatePromotionalBanner(ctx context.Context, banner *models.PromotionalBanner) error {
	now := time.Now().UTC()
	banner.UpdatedAt = now

	query := `
		UPDATE public.promotional_banners
		SET name = $2,
			image_url = $3,
			title = NULLIF($4, ''),
			subtitle = NULLIF($5, ''),
			button_text = NULLIF($6, ''),
			destination_type = $7,
			destination_category_id = $8,
			display_order = $9,
			starts_at = $10,
			ends_at = $11,
			is_active = $12,
			is_published = $13,
			updated_by = $14,
			updated_at = $15
		WHERE id = $1 AND deleted_at IS NULL
	`
	res, err := r.q().ExecContext(ctx, query,
		banner.ID, banner.Name, banner.ImageURL, banner.Title, banner.Subtitle, banner.ButtonText,
		banner.DestinationType, banner.DestinationCategoryID, banner.DisplayOrder,
		banner.StartsAt, banner.EndsAt, banner.IsActive, banner.IsPublished,
		banner.UpdatedBy, now,
	)
	if err != nil {
		return err
	}
	affected, err := res.RowsAffected()
	if err == nil && affected == 0 {
		return ErrNotFound
	}
	return err
}

func (r *pgAdminRepo) SoftDeletePromotionalBanner(ctx context.Context, id uuid.UUID, adminID *uuid.UUID) error {
	now := time.Now().UTC()
	query := `
		UPDATE public.promotional_banners
		SET is_active = FALSE,
			is_published = FALSE,
			deleted_at = $2,
			updated_by = COALESCE($3, updated_by),
			updated_at = $2
		WHERE id = $1 AND deleted_at IS NULL
	`
	res, err := r.q().ExecContext(ctx, query, id, now, adminID)
	if err != nil {
		return err
	}
	affected, err := res.RowsAffected()
	if err == nil && affected == 0 {
		return ErrNotFound
	}
	return err
}

func (r *pgAdminRepo) CountActiveImageURLReferences(ctx context.Context, imageURL string, excludeBannerID *uuid.UUID) (int64, error) {
	trimmed := strings.TrimSpace(imageURL)
	if trimmed == "" {
		return 0, nil
	}
	var count int64
	err := r.q().QueryRowContext(ctx, `
		SELECT
			(SELECT COUNT(*) FROM public.promotional_banners WHERE deleted_at IS NULL AND image_url = $1 AND ($2::uuid IS NULL OR id <> $2)) +
			(SELECT COUNT(*) FROM public.service_categories WHERE deleted_at IS NULL AND icon_url = $1) +
			(SELECT COUNT(*) FROM public.product_listings WHERE deleted_at IS NULL AND $1 = ANY(images))
	`, trimmed, excludeBannerID).Scan(&count)
	return count, err
}

func (r *pgAdminRepo) ListHomeServiceSections(ctx context.Context, sectionType string) ([]*models.HomeServiceSectionItem, error) {
	query := `
		SELECT
			h.id, h.section_type, h.category_id, h.display_order, h.is_active,
			sc.name, sc.slug, COALESCE(sc.icon_url, ''), COALESCE(sc.booking_rules, '{}'::jsonb),
			(sc.is_active AND sc.archived_at IS NULL AND sc.deleted_at IS NULL) AS category_active,
			h.created_at, h.updated_at
		FROM public.home_service_sections h
		JOIN public.service_categories sc ON sc.id = h.category_id
		WHERE sc.deleted_at IS NULL
		  AND ($1 = '' OR h.section_type = $1)
		ORDER BY h.section_type ASC, h.display_order ASC, h.created_at ASC
	`
	rows, err := r.q().QueryContext(ctx, query, strings.TrimSpace(sectionType))
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	items := make([]*models.HomeServiceSectionItem, 0)
	for rows.Next() {
		it := &models.HomeServiceSectionItem{}
		var bRules []byte
		if err := rows.Scan(
			&it.ID, &it.SectionType, &it.CategoryID, &it.DisplayOrder, &it.IsActive,
			&it.Name, &it.Slug, &it.IconURL, &bRules, &it.CategoryActive,
			&it.CreatedAt, &it.UpdatedAt,
		); err != nil {
			return nil, err
		}
		it.BookingRules = bRules
		items = append(items, it)
	}
	return items, nil
}

func (r *pgAdminRepo) ReplaceHomeServiceSection(ctx context.Context, sectionType string, items []*models.HomeServiceSectionItem) error {
	run := func(exec queryExec) error {
		if _, err := exec.ExecContext(ctx, `DELETE FROM public.home_service_sections WHERE section_type = $1`, sectionType); err != nil {
			return err
		}
		now := time.Now().UTC()
		insertQ := `
			INSERT INTO public.home_service_sections (id, section_type, category_id, display_order, is_active, created_at, updated_at)
			VALUES ($1, $2, $3, $4, $5, $6, $6)
		`
		for i, it := range items {
			id := it.ID
			if id == uuid.Nil {
				id = uuid.New()
			}
			if _, err := exec.ExecContext(ctx, insertQ, id, sectionType, it.CategoryID, i, it.IsActive, now); err != nil {
				return err
			}
		}
		return nil
	}

	if r.tx != nil {
		return run(r.tx)
	}
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	if err := run(tx); err != nil {
		_ = tx.Rollback()
		return err
	}
	return tx.Commit()
}

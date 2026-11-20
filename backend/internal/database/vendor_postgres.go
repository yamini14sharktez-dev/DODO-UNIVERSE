package database

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
	"github.com/lib/pq"
)

type pgVendorRepo struct {
	db *sql.DB
	tx *sql.Tx
}

func (p *PostgresStore) Vendor() VendorRepository {
	return &pgVendorRepo{db: p.db, tx: p.tx}
}

func (r *pgVendorRepo) q() queryExec {
	return getExec(r.db, r.tx)
}

func (r *pgVendorRepo) GetGlobalVendorRegistration(ctx context.Context, userID uuid.UUID) (*models.GlobalVendorRegistration, error) {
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
		JOIN public.app_users u ON gvr.user_id = u.id
		WHERE gvr.user_id = $1
	`
	reg := &models.GlobalVendorRegistration{}
	var bAddr, docs, fData []byte
	var opLocs []string
	var revBy *uuid.UUID

	err := r.q().QueryRowContext(ctx, query, userID).Scan(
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

func (r *pgVendorRepo) SaveGlobalVendorDraft(ctx context.Context, reg *models.GlobalVendorRegistration) error {
	now := time.Now().UTC()
	bAddr := reg.BusinessAddress
	if len(bAddr) == 0 {
		bAddr = []byte("{}")
	}
	docs := reg.Documents
	if len(docs) == 0 {
		docs = []byte("[]")
	}
	fData := reg.FormData
	if len(fData) == 0 {
		fData = []byte("{}")
	}
	fVer := reg.FormVersion
	if fVer <= 0 {
		fVer = 1
	}

	query := `
		INSERT INTO public.global_vendor_registrations (
			id, user_id, legal_name, business_name, business_type, business_address,
			operating_locations, contact_phone, contact_email, pan_number, gst_number,
			aadhaar_last4, documents, form_data, form_version, status, created_at, updated_at
		) VALUES (
			$1, $2, NULLIF($3, ''), $4, NULLIF($5, ''), $6,
			$7, NULLIF($8, ''), NULLIF($9, ''), NULLIF($10, ''), NULLIF($11, ''),
			NULLIF($12, ''), $13, $14, $15, 'draft', $16, $16
		)
		ON CONFLICT (user_id) DO UPDATE SET
			legal_name = EXCLUDED.legal_name,
			business_name = EXCLUDED.business_name,
			business_type = EXCLUDED.business_type,
			business_address = EXCLUDED.business_address,
			operating_locations = EXCLUDED.operating_locations,
			contact_phone = EXCLUDED.contact_phone,
			contact_email = EXCLUDED.contact_email,
			pan_number = EXCLUDED.pan_number,
			gst_number = EXCLUDED.gst_number,
			aadhaar_last4 = EXCLUDED.aadhaar_last4,
			documents = EXCLUDED.documents,
			form_data = EXCLUDED.form_data,
			form_version = EXCLUDED.form_version,
			status = CASE 
				WHEN public.global_vendor_registrations.status IN ('draft', 'additional_info_required', 'legacy_pending_review') 
				THEN public.global_vendor_registrations.status 
				ELSE public.global_vendor_registrations.status 
			END,
			updated_at = $16
		WHERE public.global_vendor_registrations.status IN ('draft', 'additional_info_required', 'legacy_pending_review')
	`
	if reg.ID == uuid.Nil {
		reg.ID = uuid.New()
	}

	_, err := r.q().ExecContext(ctx, query,
		reg.ID, reg.UserID, reg.LegalName, reg.BusinessName, reg.BusinessType, bAddr,
		pq.Array(reg.OperatingLocations), reg.ContactPhone, reg.ContactEmail,
		reg.PANNumber, reg.GSTNumber, reg.AadhaarLast4, docs, fData, fVer, now,
	)
	if err != nil {
		return fmt.Errorf("failed to save global vendor draft: %w", err)
	}
	return nil
}

func (r *pgVendorRepo) SubmitGlobalVendorRegistration(ctx context.Context, reg *models.GlobalVendorRegistration) error {
	now := time.Now().UTC()
	bAddr := reg.BusinessAddress
	if len(bAddr) == 0 {
		bAddr = []byte("{}")
	}
	docs := reg.Documents
	if len(docs) == 0 {
		docs = []byte("[]")
	}
	fData := reg.FormData
	if len(fData) == 0 {
		fData = []byte("{}")
	}
	fVer := reg.FormVersion
	if fVer <= 0 {
		fVer = 1
	}

	query := `
		INSERT INTO public.global_vendor_registrations (
			id, user_id, legal_name, business_name, business_type, business_address,
			operating_locations, contact_phone, contact_email, pan_number, gst_number,
			aadhaar_last4, documents, form_data, form_version, status, submitted_at, created_at, updated_at
		) VALUES (
			$1, $2, $3, $4, $5, $6,
			$7, $8, NULLIF($9, ''), NULLIF($10, ''), NULLIF($11, ''),
			NULLIF($12, ''), $13, $14, $15, 'submitted', $16, $16, $16
		)
		ON CONFLICT (user_id) DO UPDATE SET
			legal_name = EXCLUDED.legal_name,
			business_name = EXCLUDED.business_name,
			business_type = EXCLUDED.business_type,
			business_address = EXCLUDED.business_address,
			operating_locations = EXCLUDED.operating_locations,
			contact_phone = EXCLUDED.contact_phone,
			contact_email = EXCLUDED.contact_email,
			pan_number = EXCLUDED.pan_number,
			gst_number = EXCLUDED.gst_number,
			aadhaar_last4 = EXCLUDED.aadhaar_last4,
			documents = EXCLUDED.documents,
			form_data = EXCLUDED.form_data,
			form_version = EXCLUDED.form_version,
			status = 'submitted',
			submitted_at = $16,
			updated_at = $16
		WHERE public.global_vendor_registrations.status IN ('draft', 'additional_info_required', 'legacy_pending_review', 'rejected')
	`
	if reg.ID == uuid.Nil {
		reg.ID = uuid.New()
	}

	res, err := r.q().ExecContext(ctx, query,
		reg.ID, reg.UserID, reg.LegalName, reg.BusinessName, reg.BusinessType, bAddr,
		pq.Array(reg.OperatingLocations), reg.ContactPhone, reg.ContactEmail,
		reg.PANNumber, reg.GSTNumber, reg.AadhaarLast4, docs, fData, fVer, now,
	)
	if err != nil {
		return fmt.Errorf("failed to submit global vendor registration: %w", err)
	}
	rows, _ := res.RowsAffected()
	if rows == 0 {
		return errors.New("cannot submit registration in its current state")
	}
	return nil
}

func (r *pgVendorRepo) ListAvailableMainServices(ctx context.Context) ([]*models.ServiceCategory, error) {
	query := `
		SELECT id, parent_id, name, slug, COALESCE(description, ''), COALESCE(icon_url, ''),
		       is_active, sort_order, category_type, allow_listings, COALESCE(booking_rules, '{}'::jsonb),
		       created_at, updated_at
		FROM public.service_categories
		WHERE parent_id IS NULL AND is_active = TRUE
		ORDER BY sort_order ASC, name ASC
	`
	rows, err := r.q().QueryContext(ctx, query)
	if err != nil {
		return nil, fmt.Errorf("failed to list main services: %w", err)
	}
	defer rows.Close()

	var list []*models.ServiceCategory
	for rows.Next() {
		cat := &models.ServiceCategory{}
		var pID *uuid.UUID
		var bRules []byte
		if err := rows.Scan(
			&cat.ID, &pID, &cat.Name, &cat.Slug, &cat.Description, &cat.IconURL,
			&cat.IsActive, &cat.SortOrder, &cat.CategoryType, &cat.AllowListings, &bRules,
			&cat.CreatedAt, &cat.UpdatedAt,
		); err != nil {
			return nil, err
		}
		cat.ParentID = pID
		cat.BookingRules = bRules
		list = append(list, cat)
	}
	return list, nil
}

func (r *pgVendorRepo) GetServiceForm(ctx context.Context, serviceID uuid.UUID) (*models.FormDefinition, error) {
	query := `
		SELECT id, category_id, title, COALESCE(description, ''), status, version, schema, created_by, created_at, updated_at
		FROM public.form_definitions
		WHERE category_id = $1 AND status = 'published'
		ORDER BY version DESC
		LIMIT 1
	`
	f := &models.FormDefinition{}
	var sch []byte
	var cBy *uuid.UUID
	err := r.q().QueryRowContext(ctx, query, serviceID).Scan(
		&f.ID, &f.CategoryID, &f.Title, &f.Description, &f.Status, &f.Version,
		&sch, &cBy, &f.CreatedAt, &f.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			// Return default empty form definition
			return &models.FormDefinition{
				ID:         uuid.New(),
				CategoryID: &serviceID,
				FormType:   "service_qualification",
				Title:      "Service Verification Form",
				Status:     "published",
				Version:    1,
				Schema:     json.RawMessage(`{"fields":[]}`),
			}, nil
		}
		return nil, fmt.Errorf("failed to get service form: %w", err)
	}
	f.Schema = sch
	f.CreatedBy = cBy
	return f, nil
}

func (r *pgVendorRepo) GetGlobalVendorForm(ctx context.Context) (*models.FormDefinition, error) {
	query := `
		SELECT id, category_id, form_type, title, COALESCE(description, ''), status, version, schema, created_by, created_at, updated_at
		FROM public.form_definitions
		WHERE category_id IS NULL AND form_type = 'global_vendor_registration' AND status = 'published'
		ORDER BY version DESC
		LIMIT 1
	`
	f := &models.FormDefinition{}
	var sch []byte
	var cBy *uuid.UUID
	err := r.q().QueryRowContext(ctx, query).Scan(
		&f.ID, &f.CategoryID, &f.FormType, &f.Title, &f.Description, &f.Status, &f.Version,
		&sch, &cBy, &f.CreatedAt, &f.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return &models.FormDefinition{
				ID:       uuid.Nil,
				FormType: "global_vendor_registration",
				Title:    "Global Vendor Registration Form",
				Status:   "published",
				Version:  1,
				Schema:   json.RawMessage(`{"fields":[]}`),
			}, nil
		}
		return nil, fmt.Errorf("failed to get global vendor form: %w", err)
	}
	f.Schema = sch
	f.CreatedBy = cBy
	return f, nil
}

func (r *pgVendorRepo) CreateServiceApplication(ctx context.Context, app *models.VendorApplication) error {
	now := time.Now().UTC()
	subData := app.SubmittedData
	if len(subData) == 0 {
		subData = []byte("{}")
	}
	docs := app.Documents
	if len(docs) == 0 {
		docs = []byte("[]")
	}

	if app.ID == uuid.Nil {
		app.ID = uuid.New()
	}
	if app.FormVersion == 0 {
		app.FormVersion = 1
	}

	query := `
		INSERT INTO public.vendor_applications (
			id, user_id, global_registration_id, category_id, business_name, business_type,
			form_version, status, submitted_data, documents, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, 'pending', $8, $9, $10, $10)
		ON CONFLICT (user_id, category_id) WHERE category_id IS NOT NULL DO UPDATE SET
			submitted_data = EXCLUDED.submitted_data,
			documents = EXCLUDED.documents,
			form_version = EXCLUDED.form_version,
			status = 'pending',
			rejection_reason = NULL,
			info_request_notes = NULL,
			updated_at = $10
	`
	_, err := r.q().ExecContext(ctx, query,
		app.ID, app.UserID, app.GlobalRegistrationID, app.CategoryID, app.BusinessName, app.BusinessType,
		app.FormVersion, subData, docs, now,
	)
	if err != nil {
		return fmt.Errorf("failed to create service application: %w", err)
	}
	return nil
}

func (r *pgVendorRepo) ListVendorServiceApplications(ctx context.Context, userID uuid.UUID) ([]*models.VendorApplication, error) {
	query := `
		SELECT va.id, va.user_id, u.full_name, u.phone, u.email,
		       va.global_registration_id, va.category_id, COALESCE(sc.name, 'General'),
		       va.business_name, COALESCE(va.business_type, ''), va.form_version, va.status,
		       va.submitted_data, va.documents, COALESCE(va.rejection_reason, ''),
		       COALESCE(va.info_request_notes, ''), va.reviewed_by, va.reviewed_at,
		       va.created_at, va.updated_at
		FROM public.vendor_applications va
		JOIN public.app_users u ON va.user_id = u.id
		LEFT JOIN public.service_categories sc ON va.category_id = sc.id
		WHERE va.user_id = $1
		ORDER BY va.created_at DESC
	`
	rows, err := r.q().QueryContext(ctx, query, userID)
	if err != nil {
		return nil, fmt.Errorf("failed to list vendor service applications: %w", err)
	}
	defer rows.Close()

	var list []*models.VendorApplication
	for rows.Next() {
		app := &models.VendorApplication{}
		var gRegID, catID, revBy *uuid.UUID
		var subData, docs []byte
		if err := rows.Scan(
			&app.ID, &app.UserID, &app.UserFullName, &app.UserPhone, &app.UserEmail,
			&gRegID, &catID, &app.CategoryName,
			&app.BusinessName, &app.BusinessType, &app.FormVersion, &app.Status,
			&subData, &docs, &app.RejectionReason,
			&app.InfoRequestNotes, &revBy, &app.ReviewedAt,
			&app.CreatedAt, &app.UpdatedAt,
		); err != nil {
			return nil, err
		}
		app.GlobalRegistrationID = gRegID
		app.CategoryID = catID
		app.ReviewedBy = revBy
		app.SubmittedData = subData
		app.Documents = docs
		list = append(list, app)
	}
	return list, nil
}

func (r *pgVendorRepo) GetVendorServiceApplication(ctx context.Context, userID uuid.UUID, serviceID uuid.UUID) (*models.VendorApplication, error) {
	query := `
		SELECT va.id, va.user_id, u.full_name, u.phone, u.email,
		       va.global_registration_id, va.category_id, COALESCE(sc.name, 'General'),
		       va.business_name, COALESCE(va.business_type, ''), va.form_version, va.status,
		       va.submitted_data, va.documents, COALESCE(va.rejection_reason, ''),
		       COALESCE(va.info_request_notes, ''), va.reviewed_by, va.reviewed_at,
		       va.created_at, va.updated_at
		FROM public.vendor_applications va
		JOIN public.app_users u ON va.user_id = u.id
		LEFT JOIN public.service_categories sc ON va.category_id = sc.id
		WHERE va.user_id = $1 AND va.category_id = $2
	`
	app := &models.VendorApplication{}
	var gRegID, catID, revBy *uuid.UUID
	var subData, docs []byte
	err := r.q().QueryRowContext(ctx, query, userID, serviceID).Scan(
		&app.ID, &app.UserID, &app.UserFullName, &app.UserPhone, &app.UserEmail,
		&gRegID, &catID, &app.CategoryName,
		&app.BusinessName, &app.BusinessType, &app.FormVersion, &app.Status,
		&subData, &docs, &app.RejectionReason,
		&app.InfoRequestNotes, &revBy, &app.ReviewedAt,
		&app.CreatedAt, &app.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, fmt.Errorf("failed to get vendor service application: %w", err)
	}
	app.GlobalRegistrationID = gRegID
	app.CategoryID = catID
	app.ReviewedBy = revBy
	app.SubmittedData = subData
	app.Documents = docs
	return app, nil
}

func (r *pgVendorRepo) CreateCategorySuggestion(ctx context.Context, sugg *models.VendorCategorySuggestion) error {
	now := time.Now().UTC()
	if sugg.ID == uuid.Nil {
		sugg.ID = uuid.New()
	}
	if sugg.OfferingType == "" {
		sugg.OfferingType = "container"
	}

	query := `
		INSERT INTO public.vendor_category_suggestions (
			id, application_id, main_service_id, parent_category_id, name, slug,
			description, offering_type, status, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, 'pending', $9, $9)
	`
	_, err := r.q().ExecContext(ctx, query,
		sugg.ID, sugg.ApplicationID, sugg.MainServiceID, sugg.ParentCategoryID,
		sugg.Name, sugg.Slug, sugg.Description, sugg.OfferingType, now,
	)
	if err != nil {
		return fmt.Errorf("failed to create category suggestion: %w", err)
	}
	return nil
}

func (r *pgVendorRepo) ListVendorCategorySuggestions(ctx context.Context, applicationID uuid.UUID) ([]*models.VendorCategorySuggestion, error) {
	query := `
		SELECT s.id, s.application_id, s.main_service_id, ms.name, s.parent_category_id,
		       COALESCE(pc.name, 'None'), s.name, s.slug, COALESCE(s.description, ''),
		       s.offering_type, s.status, COALESCE(s.admin_notes, ''), s.promoted_category_id,
		       s.reviewed_by, s.reviewed_at, s.created_at, s.updated_at
		FROM public.vendor_category_suggestions s
		JOIN public.service_categories ms ON s.main_service_id = ms.id
		LEFT JOIN public.service_categories pc ON s.parent_category_id = pc.id
		WHERE s.application_id = $1
		ORDER BY s.created_at DESC
	`
	rows, err := r.q().QueryContext(ctx, query, applicationID)
	if err != nil {
		return nil, fmt.Errorf("failed to list category suggestions: %w", err)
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
			return nil, err
		}
		s.ParentCategoryID = pID
		s.PromotedCategoryID = promID
		s.ReviewedBy = revBy
		list = append(list, s)
	}
	return list, nil
}

func (r *pgVendorRepo) GetRootServiceAncestor(ctx context.Context, categoryID uuid.UUID) (uuid.UUID, error) {
	query := `
		WITH RECURSIVE category_path AS (
			SELECT id, parent_id FROM public.service_categories WHERE id = $1
			UNION ALL
			SELECT c.id, c.parent_id FROM public.service_categories c
			JOIN category_path cp ON c.id = cp.parent_id
		)
		SELECT id FROM category_path WHERE parent_id IS NULL LIMIT 1;
	`
	var rootID uuid.UUID
	err := r.q().QueryRowContext(ctx, query, categoryID).Scan(&rootID)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return uuid.Nil, ErrNotFound
		}
		return uuid.Nil, fmt.Errorf("failed to resolve root service: %w", err)
	}
	return rootID, nil
}

func (r *pgVendorRepo) CreateListing(ctx context.Context, listing *models.ProductListing) error {
	now := time.Now().UTC()
	if listing.ID == uuid.Nil {
		listing.ID = uuid.New()
	}
	sRules := listing.ServiceRules
	if len(sRules) == 0 {
		sRules = []byte(`{"duration_minutes": 60, "service_radius_km": 0.0, "available_days": ["monday","tuesday","wednesday","thursday","friday","saturday"]}`)
	}

	query := `
		INSERT INTO public.product_listings (
			id, vendor_id, category_id, title, description, listing_type,
			unit_price, pricing_unit, min_order_quantity, has_transportation,
			transportation_fee, is_active, approval_status, service_rules, created_at, updated_at
		) VALUES (
			$1, $2, $3, $4, $5, $6,
			$7, $8, $9, $10,
			$11, $12, 'pending', $13, $14, $14
		)
	`
	_, err := r.q().ExecContext(ctx, query,
		listing.ID, listing.VendorID, listing.CategoryID, listing.Title, listing.Description, listing.ListingType,
		listing.UnitPrice, listing.PricingUnit, listing.MinOrderQuantity, listing.HasTransportation,
		listing.TransportationFee, listing.IsActive, sRules, now,
	)
	if err != nil {
		return fmt.Errorf("failed to create listing: %w", err)
	}
	return nil
}

func (r *pgVendorRepo) ListVendorListings(ctx context.Context, vendorID uuid.UUID) ([]*models.ProductListing, error) {
	query := `
		SELECT pl.id, pl.vendor_id, u.full_name, pl.category_id, sc.name,
		       pl.title, COALESCE(pl.description, ''), pl.listing_type,
		       pl.unit_price, pl.pricing_unit, pl.min_order_quantity,
		       pl.has_transportation, COALESCE(pl.transportation_fee, 0.00),
		       pl.is_active, pl.approval_status, COALESCE(pl.service_rules, '{}'::jsonb),
		       pl.created_at, pl.updated_at
		FROM public.product_listings pl
		JOIN public.app_users u ON pl.vendor_id = u.id
		JOIN public.service_categories sc ON pl.category_id = sc.id
		WHERE pl.vendor_id = $1
		ORDER BY pl.created_at DESC
	`
	rows, err := r.q().QueryContext(ctx, query, vendorID)
	if err != nil {
		return nil, fmt.Errorf("failed to list vendor listings: %w", err)
	}
	defer rows.Close()

	var list []*models.ProductListing
	for rows.Next() {
		pl := &models.ProductListing{}
		var sRules []byte
		if err := rows.Scan(
			&pl.ID, &pl.VendorID, &pl.VendorName, &pl.CategoryID, &pl.CategoryName,
			&pl.Title, &pl.Description, &pl.ListingType,
			&pl.UnitPrice, &pl.PricingUnit, &pl.MinOrderQuantity,
			&pl.HasTransportation, &pl.TransportationFee,
			&pl.IsActive, &pl.ApprovalStatus, &sRules,
			&pl.CreatedAt, &pl.UpdatedAt,
		); err != nil {
			return nil, err
		}
		pl.ServiceRules = sRules
		list = append(list, pl)
	}
	return list, nil
}

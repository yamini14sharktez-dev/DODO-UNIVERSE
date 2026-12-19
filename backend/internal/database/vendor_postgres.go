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
		       COALESCE(gvr.legal_name, ''), COALESCE(gvr.business_name, ''), COALESCE(gvr.business_type, ''),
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

	opLocs := reg.OperatingLocations
	if opLocs == nil {
		opLocs = []string{}
	}

	_, err := r.q().ExecContext(ctx, query,
		reg.ID, reg.UserID, reg.LegalName, reg.BusinessName, reg.BusinessType, bAddr,
		pq.Array(opLocs), reg.ContactPhone, reg.ContactEmail,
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
		WHERE public.global_vendor_registrations.status IN ('draft', 'additional_info_required', 'legacy_pending_review', 'rejected', 'reverification_required', 'correction_requested')
		RETURNING id
	`
	if reg.ID == uuid.Nil {
		reg.ID = uuid.New()
	}

	opLocs := reg.OperatingLocations
	if opLocs == nil {
		opLocs = []string{}
	}

	err := r.q().QueryRowContext(ctx, query,
		reg.ID, reg.UserID, reg.LegalName, reg.BusinessName, reg.BusinessType, bAddr,
		pq.Array(opLocs), reg.ContactPhone, reg.ContactEmail,
		reg.PANNumber, reg.GSTNumber, reg.AadhaarLast4, docs, fData, fVer, now,
	).Scan(&reg.ID)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return errors.New("cannot submit registration in its current state")
		}
		return fmt.Errorf("failed to submit global vendor registration: %w", err)
	}

	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.global_vendor_registration_history (
			registration_id, user_id, action, previous_status, new_status,
			form_version, form_data_snapshot, actor_type, actor_id, created_at
		) VALUES ($1, $2, 'submitted', 'pending', 'submitted', $3, $4, 'vendor', $2, $5)
	`, reg.ID, reg.UserID, fVer, fData, now)

	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.admin_notifications (
			title, message, target_role, is_broadcast, created_at
		) VALUES ($1, $2, 'admins', FALSE, $3)
	`, "New Vendor Registration Submitted",
		fmt.Sprintf("Vendor %s has submitted registration for review.", reg.BusinessName), now)

	return nil
}

func (r *pgVendorRepo) ListAvailableMainServices(ctx context.Context) ([]*models.ServiceCategory, error) {
	query := `
		WITH RECURSIVE active_tree AS (
			-- Root categories that are active
			SELECT id, parent_id, name, slug, description, icon_url,
			       is_active, sort_order, category_type, permitted_listing_types, allow_listings, booking_rules,
			       created_at, updated_at
			FROM public.service_categories
			WHERE parent_id IS NULL AND is_active = TRUE AND archived_at IS NULL AND deleted_at IS NULL

			UNION ALL

			-- Descendants whose parent is in active_tree and are themselves active
			SELECT c.id, c.parent_id, c.name, c.slug, c.description, c.icon_url,
			       c.is_active, c.sort_order, c.category_type, c.permitted_listing_types, c.allow_listings, c.booking_rules,
			       c.created_at, c.updated_at
			FROM public.service_categories c
			INNER JOIN active_tree at ON c.parent_id = at.id
			WHERE c.is_active = TRUE AND c.archived_at IS NULL AND c.deleted_at IS NULL
		)
		SELECT id, parent_id, name, slug, COALESCE(description, ''), COALESCE(icon_url, ''),
		       is_active, sort_order, category_type, COALESCE(permitted_listing_types, '[]'::jsonb), allow_listings, COALESCE(booking_rules, '{}'::jsonb),
		       created_at, updated_at
		FROM active_tree
		ORDER BY sort_order ASC, name ASC
	`
	rows, err := r.q().QueryContext(ctx, query)
	if err != nil {
		return nil, fmt.Errorf("failed to list main services: %w", err)
	}
	defer rows.Close()

	flat := make([]*models.ServiceCategory, 0)
	catMap := make(map[uuid.UUID]*models.ServiceCategory)
	for rows.Next() {
		cat := &models.ServiceCategory{Children: []*models.ServiceCategory{}}
		var pID *uuid.UUID
		var pTypes, bRules []byte
		if err := rows.Scan(
			&cat.ID, &pID, &cat.Name, &cat.Slug, &cat.Description, &cat.IconURL,
			&cat.IsActive, &cat.SortOrder, &cat.CategoryType, &pTypes, &cat.AllowListings, &bRules,
			&cat.CreatedAt, &cat.UpdatedAt,
		); err != nil {
			return nil, err
		}
		cat.ParentID = pID
		cat.BookingRules = bRules
		if len(pTypes) > 0 {
			_ = json.Unmarshal(pTypes, &cat.PermittedListingTypes)
		}
		if len(cat.PermittedListingTypes) == 0 {
			cat.PermittedListingTypes = models.ExplicitBackwardCompatibleListingTypes(cat.CategoryType)
		}
		flat = append(flat, cat)
		catMap[cat.ID] = cat
	}

	roots := make([]*models.ServiceCategory, 0)
	for _, c := range flat {
		if c.ParentID == nil {
			roots = append(roots, c)
		} else if parent, exists := catMap[*c.ParentID]; exists {
			parent.Children = append(parent.Children, c)
		}
		// Inactive parent branches are excluded
	}
	return roots, nil
}

func (r *pgVendorRepo) GetServiceCategoryByID(ctx context.Context, id uuid.UUID) (*models.ServiceCategory, error) {
	query := `
		SELECT id, parent_id, name, slug, COALESCE(description, ''), COALESCE(icon_url, ''),
		       is_active, sort_order, category_type, COALESCE(permitted_listing_types, '[]'::jsonb), allow_listings, COALESCE(booking_rules, '{}'::jsonb),
		       created_at, updated_at
		FROM public.service_categories
		WHERE id = $1
	`
	cat := &models.ServiceCategory{}
	var pID *uuid.UUID
	var pTypes, bRules []byte
	if err := r.q().QueryRowContext(ctx, query, id).Scan(
		&cat.ID, &pID, &cat.Name, &cat.Slug, &cat.Description, &cat.IconURL,
		&cat.IsActive, &cat.SortOrder, &cat.CategoryType, &pTypes, &cat.AllowListings, &bRules,
		&cat.CreatedAt, &cat.UpdatedAt,
	); err != nil {
		return nil, err
	}
	cat.ParentID = pID
	cat.BookingRules = bRules
	if len(pTypes) > 0 {
		_ = json.Unmarshal(pTypes, &cat.PermittedListingTypes)
	}
	if len(cat.PermittedListingTypes) == 0 {
		cat.PermittedListingTypes = models.ExplicitBackwardCompatibleListingTypes(cat.CategoryType)
	}
	return cat, nil
}

func (r *pgVendorRepo) GetServiceForm(ctx context.Context, serviceID uuid.UUID) (*models.FormDefinition, error) {
	// Resolve serviceID to root Main Service (parent_id IS NULL)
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
	var rootName string
	targetID := serviceID
	if err := r.q().QueryRowContext(ctx, rootQuery, serviceID).Scan(&rootID, &rootName); err == nil {
		targetID = rootID
	}

	query := `
		SELECT fd.id, fd.category_id, COALESCE(sc.name, ''), fd.title, COALESCE(fd.description, ''), fd.status, fd.version, fd.schema, fd.created_by, fd.created_at, fd.updated_at
		FROM public.form_definitions fd
		LEFT JOIN public.service_categories sc ON sc.id = fd.category_id
		WHERE fd.category_id = $1 AND fd.status = 'published'
		ORDER BY fd.version DESC
		LIMIT 1
	`
	f := &models.FormDefinition{}
	var sch []byte
	var cBy *uuid.UUID
	err := r.q().QueryRowContext(ctx, query, targetID).Scan(
		&f.ID, &f.CategoryID, &f.CategoryName, &f.Title, &f.Description, &f.Status, &f.Version,
		&sch, &cBy, &f.CreatedAt, &f.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			defaultTitle := "Service Verification Form"
			if rootName != "" {
				defaultTitle = rootName + " Verification Form"
			}
			return &models.FormDefinition{
				ID:           uuid.New(),
				CategoryID:   &targetID,
				CategoryName: rootName,
				FormType:     "service_qualification",
				Title:        defaultTitle,
				Status:       "published",
				Version:      1,
				Schema:       json.RawMessage(`{"fields":[]}`),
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

	appStatus := strings.ToLower(strings.TrimSpace(app.Status))
	if appStatus == "" {
		appStatus = "pending"
	}

	query := `
		INSERT INTO public.vendor_applications (
			id, user_id, global_registration_id, category_id, business_name, business_type,
			form_version, status, submitted_data, documents, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $11)
		ON CONFLICT (user_id, category_id) WHERE category_id IS NOT NULL DO UPDATE SET
			submitted_data = EXCLUDED.submitted_data,
			documents = EXCLUDED.documents,
			form_version = EXCLUDED.form_version,
			status = EXCLUDED.status,
			rejection_reason = NULL,
			info_request_notes = NULL,
			updated_at = $11
	`
	_, err := r.q().ExecContext(ctx, query,
		app.ID, app.UserID, app.GlobalRegistrationID, app.CategoryID, app.BusinessName, app.BusinessType,
		app.FormVersion, appStatus, subData, docs, now,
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

func (r *pgVendorRepo) IsCategoryChainActive(ctx context.Context, categoryID uuid.UUID) (bool, error) {
	query := `
		WITH RECURSIVE category_path AS (
			SELECT id, parent_id, is_active, archived_at, deleted_at FROM public.service_categories WHERE id = $1
			UNION ALL
			SELECT c.id, c.parent_id, c.is_active, c.archived_at, c.deleted_at FROM public.service_categories c
			JOIN category_path cp ON c.id = cp.parent_id
		)
		SELECT COALESCE(COUNT(*) > 0 AND BOOL_AND(is_active AND archived_at IS NULL AND deleted_at IS NULL), FALSE) FROM category_path;
	`
	var active bool
	if err := r.q().QueryRowContext(ctx, query, categoryID).Scan(&active); err != nil {
		return false, fmt.Errorf("failed to check category chain active status: %w", err)
	}
	return active, nil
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

	if listing.RegularPrice <= 0 && listing.UnitPrice > 0 {
		listing.RegularPrice = listing.UnitPrice
	}
	if listing.FinalPrice <= 0 {
		if listing.DiscountType == "percentage" && listing.DiscountValue > 0 {
			listing.FinalPrice = listing.RegularPrice * (1.0 - (listing.DiscountValue / 100.0))
		} else if listing.DiscountType == "fixed" && listing.DiscountValue > 0 {
			listing.FinalPrice = listing.RegularPrice - listing.DiscountValue
		} else {
			listing.FinalPrice = listing.RegularPrice
		}
	}
	if listing.UnitPrice <= 0 {
		listing.UnitPrice = listing.FinalPrice
	}
	if listing.DiscountType == "" {
		listing.DiscountType = "none"
	}

	appStatus := listing.ApprovalStatus
	if appStatus == "" {
		appStatus = "pending"
	}

	if listing.Images == nil {
		listing.Images = []string{}
	}
	mode := listing.StockTrackingMode
	if !models.IsValidStockTrackingMode(mode) {
		if derived, mErr := models.DefaultStockTrackingModeForListingType(listing.ListingType); mErr == nil {
			mode = derived
		}
	}
	qStep := listing.QuantityStep
	if qStep <= 0 {
		qStep = 1.0
	}

	query := `
		INSERT INTO public.product_listings (
			id, vendor_id, category_id, vendor_category_id, title, description, listing_type,
			unit_price, pricing_unit, min_order_quantity, has_transportation,
			transportation_fee, is_active, approval_status, review_notes, service_rules,
			regular_price, discount_type, discount_value, final_price,
			max_order_quantity, min_order_value, available_stock,
			stock_tracking_mode, reserved_stock, low_stock_threshold, quantity_step, stock_version,
			images, created_at, updated_at
		) VALUES (
			$1, $2, $3, $4, $5, $6, $7,
			$8, $9, $10, $11,
			$12, $13, $14, $15, $16,
			$17, $18, $19, $20,
			$21, $22, $23,
			NULLIF($24, ''), 0.00, $25, $26, 1,
			$27, $28, $28
		)
	`
	_, err := r.q().ExecContext(ctx, query,
		listing.ID, listing.VendorID, listing.CategoryID, listing.VendorCategoryID, listing.Title, listing.Description, listing.ListingType,
		listing.UnitPrice, listing.PricingUnit, listing.MinOrderQuantity, listing.HasTransportation,
		listing.TransportationFee, listing.IsActive, appStatus, listing.ReviewNotes, sRules,
		listing.RegularPrice, listing.DiscountType, listing.DiscountValue, listing.FinalPrice,
		listing.MaxOrderQuantity, listing.MinOrderValue, listing.AvailableStock,
		mode, listing.LowStockThreshold, qStep,
		pq.Array(listing.Images), now,
	)
	if err != nil {
		return fmt.Errorf("failed to create listing: %w", err)
	}
	return nil
}

func (r *pgVendorRepo) ListVendorListings(ctx context.Context, vendorID uuid.UUID) ([]*models.ProductListing, error) {
	query := `
		SELECT pl.id, pl.vendor_id, COALESCE(u.full_name, 'Vendor'), pl.category_id, COALESCE(sc.name, 'General'),
		       pl.vendor_category_id, COALESCE(vc.name, ''),
		       pl.title, COALESCE(pl.description, ''), pl.listing_type,
		       pl.unit_price, pl.pricing_unit, pl.min_order_quantity,
		       pl.has_transportation, COALESCE(pl.transportation_fee, 0.00),
		       pl.is_active, pl.approval_status, COALESCE(pl.review_notes, ''), COALESCE(pl.service_rules, '{}'::jsonb),
		       COALESCE(pl.regular_price, pl.unit_price), COALESCE(pl.discount_type, 'none'),
		       COALESCE(pl.discount_value, 0.00), COALESCE(pl.final_price, pl.unit_price),
		       pl.max_order_quantity, pl.min_order_value, pl.available_stock,
		       COALESCE(pl.stock_tracking_mode, ''), COALESCE(pl.reserved_stock, 0), pl.low_stock_threshold,
		       COALESCE(pl.quantity_step, 1.00), COALESCE(pl.stock_version, 1),
		       COALESCE(pl.images, '{}'::text[]), pl.deleted_at,
		       pl.created_at, pl.updated_at
		FROM public.product_listings pl
		LEFT JOIN public.app_users u ON pl.vendor_id = u.id
		LEFT JOIN public.service_categories sc ON pl.category_id = sc.id
		LEFT JOIN public.vendor_categories vc ON pl.vendor_category_id = vc.id
		WHERE pl.vendor_id = $1 AND pl.deleted_at IS NULL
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
		var maxOrd, minVal, availStock, lowThresh sql.NullFloat64
		if err := rows.Scan(
			&pl.ID, &pl.VendorID, &pl.VendorName, &pl.CategoryID, &pl.CategoryName,
			&pl.VendorCategoryID, &pl.VendorCategoryName,
			&pl.Title, &pl.Description, &pl.ListingType,
			&pl.UnitPrice, &pl.PricingUnit, &pl.MinOrderQuantity,
			&pl.HasTransportation, &pl.TransportationFee,
			&pl.IsActive, &pl.ApprovalStatus, &pl.ReviewNotes, &sRules,
			&pl.RegularPrice, &pl.DiscountType, &pl.DiscountValue, &pl.FinalPrice,
			&maxOrd, &minVal, &availStock,
			&pl.StockTrackingMode, &pl.ReservedStock, &lowThresh, &pl.QuantityStep, &pl.StockVersion,
			pq.Array(&pl.Images), &pl.DeletedAt,
			&pl.CreatedAt, &pl.UpdatedAt,
		); err != nil {
			return nil, err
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
	return list, nil
}

func (r *pgVendorRepo) GetListing(ctx context.Context, listingID uuid.UUID) (*models.ProductListing, error) {
	query := `
		SELECT pl.id, pl.vendor_id, COALESCE(u.full_name, 'Vendor'), pl.category_id, COALESCE(sc.name, 'General'),
		       pl.vendor_category_id, COALESCE(vc.name, ''),
		       pl.title, COALESCE(pl.description, ''), pl.listing_type,
		       pl.unit_price, pl.pricing_unit, pl.min_order_quantity,
		       pl.has_transportation, COALESCE(pl.transportation_fee, 0.00),
		       pl.is_active, pl.approval_status, COALESCE(pl.review_notes, ''), COALESCE(pl.service_rules, '{}'::jsonb),
		       COALESCE(pl.regular_price, pl.unit_price), COALESCE(pl.discount_type, 'none'),
		       COALESCE(pl.discount_value, 0.00), COALESCE(pl.final_price, pl.unit_price),
		       pl.max_order_quantity, pl.min_order_value, pl.available_stock,
		       COALESCE(pl.stock_tracking_mode, ''), COALESCE(pl.reserved_stock, 0), pl.low_stock_threshold,
		       COALESCE(pl.quantity_step, 1.00), COALESCE(pl.stock_version, 1),
		       COALESCE(pl.images, '{}'::text[]), pl.deleted_at,
		       pl.created_at, pl.updated_at
		FROM public.product_listings pl
		LEFT JOIN public.app_users u ON pl.vendor_id = u.id
		LEFT JOIN public.service_categories sc ON pl.category_id = sc.id
		LEFT JOIN public.vendor_categories vc ON pl.vendor_category_id = vc.id
		WHERE pl.id = $1 AND pl.deleted_at IS NULL
	`
	pl := &models.ProductListing{}
	var sRules []byte
	var maxOrd, minVal, availStock, lowThresh sql.NullFloat64
	err := r.q().QueryRowContext(ctx, query, listingID).Scan(
		&pl.ID, &pl.VendorID, &pl.VendorName, &pl.CategoryID, &pl.CategoryName,
		&pl.VendorCategoryID, &pl.VendorCategoryName,
		&pl.Title, &pl.Description, &pl.ListingType,
		&pl.UnitPrice, &pl.PricingUnit, &pl.MinOrderQuantity,
		&pl.HasTransportation, &pl.TransportationFee,
		&pl.IsActive, &pl.ApprovalStatus, &pl.ReviewNotes, &sRules,
		&pl.RegularPrice, &pl.DiscountType, &pl.DiscountValue, &pl.FinalPrice,
		&maxOrd, &minVal, &availStock,
		&pl.StockTrackingMode, &pl.ReservedStock, &lowThresh, &pl.QuantityStep, &pl.StockVersion,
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

func (r *pgVendorRepo) CreateListingUpdateRequest(ctx context.Context, req *models.ListingUpdateRequest) error {
	now := time.Now().UTC()
	if req.ID == uuid.Nil {
		req.ID = uuid.New()
	}
	req.CreatedAt = now
	req.UpdatedAt = now
	if req.Status == "" {
		req.Status = "pending"
	}
	if req.RequestType == "" {
		req.RequestType = "price_change"
	}

	query := `
		INSERT INTO public.listing_update_requests (
			id, listing_id, vendor_id, request_type, old_values, proposed_values, status, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $8)
	`
	_, err := r.q().ExecContext(ctx, query,
		req.ID, req.ListingID, req.VendorID, req.RequestType, req.OldValues, req.ProposedValues, req.Status, now,
	)
	if err != nil {
		return fmt.Errorf("failed to create listing update request: %w", err)
	}
	return nil
}

func (r *pgVendorRepo) ListVendorListingUpdateRequests(ctx context.Context, vendorID uuid.UUID) ([]*models.ListingUpdateRequest, error) {
	query := `
		SELECT lur.id, lur.listing_id, COALESCE(pl.title, ''), lur.vendor_id, COALESCE(u.full_name, ''),
		       lur.request_type, lur.old_values, lur.proposed_values, lur.status,
		       COALESCE(lur.admin_notes, ''), lur.reviewed_by, lur.reviewed_at,
		       lur.created_at, lur.updated_at
		FROM public.listing_update_requests lur
		JOIN public.product_listings pl ON pl.id = lur.listing_id
		JOIN public.app_users u ON u.id = lur.vendor_id
		WHERE lur.vendor_id = $1
		ORDER BY lur.created_at DESC
	`
	rows, err := r.q().QueryContext(ctx, query, vendorID)
	if err != nil {
		return nil, fmt.Errorf("failed to list vendor listing update requests: %w", err)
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
			return nil, err
		}
		req.OldValues = oldBytes
		req.ProposedValues = propBytes
		req.ReviewedBy = revBy
		list = append(list, req)
	}
	return list, nil
}

func (r *pgVendorRepo) ListVendorNotifications(ctx context.Context, userID uuid.UUID) ([]*models.VendorNotification, error) {
	rows, err := r.q().QueryContext(ctx, `
		SELECT id, user_id, notification_type, title, message,
		       COALESCE(metadata, '{}'::jsonb), is_read, COALESCE(action_type, ''),
		       created_at, read_at
		FROM public.vendor_notifications
		WHERE user_id = $1
		ORDER BY created_at DESC
		LIMIT 100
	`, userID)
	if err != nil {
		return nil, fmt.Errorf("failed to list vendor notifications: %w", err)
	}
	defer rows.Close()

	var list []*models.VendorNotification
	for rows.Next() {
		n := &models.VendorNotification{}
		var meta []byte
		if err := rows.Scan(
			&n.ID, &n.UserID, &n.NotificationType, &n.Title, &n.Message,
			&meta, &n.IsRead, &n.ActionType, &n.CreatedAt, &n.ReadAt,
		); err != nil {
			return nil, err
		}
		n.Metadata = meta
		list = append(list, n)
	}
	return list, nil
}

func (r *pgVendorRepo) CreateNotification(ctx context.Context, n *models.VendorNotification) error {
	if n.ID == uuid.Nil {
		n.ID = uuid.New()
	}
	if n.CreatedAt.IsZero() {
		n.CreatedAt = time.Now().UTC()
	}
	meta := n.Metadata
	if len(meta) == 0 {
		meta = []byte("{}")
	}
	_, err := r.q().ExecContext(ctx, `
		INSERT INTO public.vendor_notifications (
			id, user_id, notification_type, title, message, metadata, is_read, action_type, created_at
		) VALUES ($1, $2, $3, $4, $5, $6, false, $7, $8)
	`, n.ID, n.UserID, n.NotificationType, n.Title, n.Message, meta, n.ActionType, n.CreatedAt)
	return err
}

func (r *pgVendorRepo) MarkVendorNotificationRead(ctx context.Context, userID, notificationID uuid.UUID) error {
	now := time.Now().UTC()
	_, err := r.q().ExecContext(ctx, `
		UPDATE public.vendor_notifications
		SET is_read = TRUE, read_at = $3
		WHERE id = $1 AND user_id = $2
	`, notificationID, userID, now)
	return err
}

func (r *pgVendorRepo) MarkAllVendorNotificationsRead(ctx context.Context, userID uuid.UUID) error {
	now := time.Now().UTC()
	_, err := r.q().ExecContext(ctx, `
		UPDATE public.vendor_notifications
		SET is_read = TRUE, read_at = $2
		WHERE user_id = $1 AND is_read = FALSE
	`, userID, now)
	return err
}

func (r *pgVendorRepo) ListPendingCorrectionsForVendor(ctx context.Context, userID uuid.UUID) ([]*models.GlobalVendorCorrectionRequest, error) {
	rows, err := r.q().QueryContext(ctx, `
		SELECT id, registration_id, user_id, admin_id, field_id, field_label, reason,
		       status, COALESCE(previous_value, 'null'::jsonb), COALESCE(proposed_value, 'null'::jsonb),
		       reviewed_at, created_at, updated_at
		FROM public.global_vendor_correction_requests
		WHERE user_id = $1 AND status IN ('pending', 'submitted')
		ORDER BY created_at DESC
	`, userID)
	if err != nil {
		return nil, fmt.Errorf("failed to query pending corrections: %w", err)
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

func (r *pgVendorRepo) SubmitVendorCorrections(ctx context.Context, userID uuid.UUID, corrections map[string]interface{}) error {
	now := time.Now().UTC()
	reg, err := r.GetGlobalVendorRegistration(ctx, userID)
	if err != nil {
		return err
	}

	var currentData map[string]interface{}
	if len(reg.FormData) > 0 {
		_ = json.Unmarshal(reg.FormData, &currentData)
	}
	if currentData == nil {
		currentData = make(map[string]interface{})
	}

	for k, v := range corrections {
		currentData[k] = v
		propJSON, _ := json.Marshal(v)
		_, _ = r.q().ExecContext(ctx, `
			UPDATE public.global_vendor_correction_requests
			SET status = 'submitted', proposed_value = $2, updated_at = $3
			WHERE registration_id = $1 AND field_id = $4 AND status = 'pending'
		`, reg.ID, propJSON, now, k)
	}

	mergedJSON, _ := json.Marshal(currentData)
	_, err = r.q().ExecContext(ctx, `
		UPDATE public.global_vendor_registrations
		SET form_data = $2, status = 'correction_submitted', updated_at = $3
		WHERE id = $1
	`, reg.ID, mergedJSON, now)
	if err != nil {
		return fmt.Errorf("failed to submit corrections: %w", err)
	}

	corrJSON, _ := json.Marshal(corrections)
	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.global_vendor_registration_history (
			registration_id, user_id, action, previous_status, new_status,
			form_version, form_data_snapshot, changed_fields, actor_type, actor_id, created_at
		) VALUES ($1, $2, 'correction_submitted', $3, 'correction_submitted', $4, $5, $6, 'vendor', $2, $7)
	`, reg.ID, userID, reg.Status, reg.FormVersion, mergedJSON, corrJSON, now)

	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.admin_notifications (
			title, message, target_role, is_broadcast, created_at
		) VALUES ($1, $2, 'admins', FALSE, $3)
	`, "Vendor Submitted Field Corrections",
		fmt.Sprintf("Vendor %s has submitted corrections for review.", reg.BusinessName), now)

	return nil
}

func (r *pgVendorRepo) ResubmitGlobalRegistration(ctx context.Context, userID uuid.UUID, reg *models.GlobalVendorRegistration) error {
	reg.UserID = userID
	err := r.SubmitGlobalVendorRegistration(ctx, reg)
	if err != nil {
		return err
	}

	now := time.Now().UTC()
	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.global_vendor_registration_history (
			registration_id, user_id, action, previous_status, new_status,
			form_version, form_data_snapshot, actor_type, actor_id, created_at
		) VALUES ($1, $2, 'resubmitted', 'rejected', 'submitted', $3, $4, 'vendor', $2, $5)
	`, reg.ID, userID, reg.FormVersion, reg.FormData, now)

	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.admin_notifications (
			title, message, target_role, is_broadcast, created_at
		) VALUES ($1, $2, 'admins', FALSE, $3)
	`, "Vendor Resubmitted Registration",
		fmt.Sprintf("Vendor %s has resubmitted their registration after corrections.", reg.BusinessName), now)

	return nil
}

func (r *pgVendorRepo) UpdateVendorBusinessLocation(ctx context.Context, userID uuid.UUID, businessAddress json.RawMessage, operatingLocations []string) (*models.GlobalVendorRegistration, error) {
	reg, err := r.GetGlobalVendorRegistration(ctx, userID)
	if err != nil {
		return nil, err
	}
	if len(businessAddress) == 0 {
		businessAddress = []byte("{}")
	}
	opLocs := operatingLocations
	if len(opLocs) == 0 {
		opLocs = reg.OperatingLocations
	}
	if opLocs == nil {
		opLocs = []string{}
	}
	mergedFormData := mergeVendorLocationFormData(reg.FormData, businessAddress, opLocs)
	now := time.Now().UTC()

	_, err = r.q().ExecContext(ctx, `
		UPDATE public.global_vendor_registrations
		SET business_address = $2, operating_locations = $3, form_data = $4, updated_at = $5
		WHERE user_id = $1
	`, userID, businessAddress, pq.Array(opLocs), mergedFormData, now)
	if err != nil {
		return nil, fmt.Errorf("failed to update vendor business location: %w", err)
	}

	changedFields, _ := json.Marshal(map[string]interface{}{
		"business_address":    json.RawMessage(businessAddress),
		"operating_locations": opLocs,
	})
	_, _ = r.q().ExecContext(ctx, `
		INSERT INTO public.global_vendor_registration_history (
			registration_id, user_id, action, previous_status, new_status,
			form_version, form_data_snapshot, changed_fields, actor_type, actor_id, created_at
		) VALUES ($1, $2, 'location_updated', $3, $3, $4, $5, $6, 'vendor', $2, $7)
	`, reg.ID, userID, reg.Status, reg.FormVersion, mergedFormData, changedFields, now)

	return r.GetGlobalVendorRegistration(ctx, userID)
}

func (r *pgVendorRepo) ListVendorCategories(ctx context.Context, vendorID uuid.UUID, mainServiceID *uuid.UUID) ([]*models.VendorCategory, error) {
	query := `
		SELECT id, vendor_id, main_service_id, parent_id, name, COALESCE(description, ''),
		       sort_order, is_active, created_at, updated_at
		FROM public.vendor_categories
		WHERE vendor_id = $1
	`
	args := []interface{}{vendorID}
	if mainServiceID != nil {
		query += ` AND main_service_id = $2`
		args = append(args, *mainServiceID)
	}
	query += ` ORDER BY sort_order ASC, name ASC`

	rows, err := r.q().QueryContext(ctx, query, args...)
	if err != nil {
		return nil, fmt.Errorf("failed to list vendor categories: %w", err)
	}
	defer rows.Close()

	list := make([]*models.VendorCategory, 0)
	for rows.Next() {
		vc := &models.VendorCategory{}
		if err := rows.Scan(
			&vc.ID, &vc.VendorID, &vc.MainServiceID, &vc.ParentID, &vc.Name,
			&vc.Description, &vc.SortOrder, &vc.IsActive, &vc.CreatedAt, &vc.UpdatedAt,
		); err != nil {
			return nil, err
		}
		list = append(list, vc)
	}
	return list, nil
}

func (r *pgVendorRepo) ListPublicVendorCategories(ctx context.Context, vendorID uuid.UUID) ([]*models.VendorCategory, error) {
	rows, err := r.q().QueryContext(ctx, `
		SELECT id, vendor_id, main_service_id, parent_id, name, COALESCE(description, ''),
		       sort_order, is_active, created_at, updated_at
		FROM public.vendor_categories
		WHERE vendor_id = $1 AND is_active = TRUE
		ORDER BY sort_order ASC, name ASC
	`, vendorID)
	if err != nil {
		return nil, fmt.Errorf("failed to list public vendor categories: %w", err)
	}
	defer rows.Close()

	list := make([]*models.VendorCategory, 0)
	for rows.Next() {
		vc := &models.VendorCategory{}
		if err := rows.Scan(
			&vc.ID, &vc.VendorID, &vc.MainServiceID, &vc.ParentID, &vc.Name,
			&vc.Description, &vc.SortOrder, &vc.IsActive, &vc.CreatedAt, &vc.UpdatedAt,
		); err != nil {
			return nil, err
		}
		list = append(list, vc)
	}
	return list, nil
}

func (r *pgVendorRepo) GetVendorCategoryByID(ctx context.Context, id uuid.UUID) (*models.VendorCategory, error) {
	vc := &models.VendorCategory{}
	err := r.q().QueryRowContext(ctx, `
		SELECT id, vendor_id, main_service_id, parent_id, name, COALESCE(description, ''),
		       sort_order, is_active, created_at, updated_at
		FROM public.vendor_categories
		WHERE id = $1
	`, id).Scan(
		&vc.ID, &vc.VendorID, &vc.MainServiceID, &vc.ParentID, &vc.Name,
		&vc.Description, &vc.SortOrder, &vc.IsActive, &vc.CreatedAt, &vc.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	return vc, nil
}

func (r *pgVendorRepo) CreateVendorCategory(ctx context.Context, cat *models.VendorCategory) error {
	now := time.Now().UTC()
	if cat.ID == uuid.Nil {
		cat.ID = uuid.New()
	}
	cat.CreatedAt = now
	cat.UpdatedAt = now
	_, err := r.q().ExecContext(ctx, `
		INSERT INTO public.vendor_categories (
			id, vendor_id, main_service_id, parent_id, name, description,
			sort_order, is_active, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $9)
	`, cat.ID, cat.VendorID, cat.MainServiceID, cat.ParentID, cat.Name, cat.Description,
		cat.SortOrder, cat.IsActive, now)
	return err
}

func (r *pgVendorRepo) UpdateVendorCategory(ctx context.Context, cat *models.VendorCategory) error {
	now := time.Now().UTC()
	cat.UpdatedAt = now
	res, err := r.q().ExecContext(ctx, `
		UPDATE public.vendor_categories
		SET parent_id = $3, name = $4, description = $5, sort_order = $6,
		    is_active = $7, updated_at = $8
		WHERE id = $1 AND vendor_id = $2
	`, cat.ID, cat.VendorID, cat.ParentID, cat.Name, cat.Description, cat.SortOrder, cat.IsActive, now)
	if err != nil {
		return err
	}
	if rows, _ := res.RowsAffected(); rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (r *pgVendorRepo) ReorderVendorCategories(ctx context.Context, vendorID uuid.UUID, items []VendorCategoryReorderItem) error {
	now := time.Now().UTC()
	for _, it := range items {
		if _, err := r.q().ExecContext(ctx, `
			UPDATE public.vendor_categories
			SET sort_order = $3, updated_at = $4
			WHERE id = $1 AND vendor_id = $2
		`, it.ID, vendorID, it.SortOrder, now); err != nil {
			return err
		}
	}
	return nil
}

func (r *pgVendorRepo) CountVendorCategoryChildren(ctx context.Context, categoryID uuid.UUID) (int, error) {
	var count int
	if err := r.q().QueryRowContext(ctx, `
		SELECT COUNT(*) FROM public.vendor_categories WHERE parent_id = $1
	`, categoryID).Scan(&count); err != nil {
		return 0, err
	}
	return count, nil
}

func (r *pgVendorRepo) DeleteVendorCategory(ctx context.Context, vendorID, categoryID uuid.UUID) error {
	now := time.Now().UTC()
	if _, err := r.q().ExecContext(ctx, `
		UPDATE public.product_listings
		SET vendor_category_id = NULL, updated_at = $3
		WHERE vendor_id = $1 AND vendor_category_id = $2 AND deleted_at IS NULL
	`, vendorID, categoryID, now); err != nil {
		return err
	}
	res, err := r.q().ExecContext(ctx, `
		DELETE FROM public.vendor_categories
		WHERE id = $1 AND vendor_id = $2
	`, categoryID, vendorID)
	if err != nil {
		return err
	}
	if rows, _ := res.RowsAffected(); rows == 0 {
		return ErrNotFound
	}
	return nil
}

func (r *pgVendorRepo) AssignListingVendorCategory(ctx context.Context, vendorID, listingID uuid.UUID, vendorCategoryID *uuid.UUID) error {
	now := time.Now().UTC()
	res, err := r.q().ExecContext(ctx, `
		UPDATE public.product_listings
		SET vendor_category_id = $3, updated_at = $4
		WHERE id = $1 AND vendor_id = $2 AND deleted_at IS NULL
	`, listingID, vendorID, vendorCategoryID, now)
	if err != nil {
		return err
	}
	if rows, _ := res.RowsAffected(); rows == 0 {
		return ErrNotFound
	}
	return nil
}

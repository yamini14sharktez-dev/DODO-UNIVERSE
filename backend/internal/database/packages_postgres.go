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

type pgPackageRepo struct {
	db *sql.DB
	tx *sql.Tx
}

func (p *PostgresStore) Packages() PackageRepository {
	return &pgPackageRepo{db: p.db, tx: p.tx}
}

func (r *pgPackageRepo) q() queryExec {
	return getExec(r.db, r.tx)
}

// 1. Service Components
func (r *pgPackageRepo) CreateServiceComponent(ctx context.Context, comp *models.ServiceComponent) error {
	if comp.ID == uuid.Nil {
		comp.ID = uuid.New()
	}
	now := time.Now().UTC()
	comp.CreatedAt = now
	comp.UpdatedAt = now

	if comp.CustomerArrangementMode == "" {
		comp.CustomerArrangementMode = "REQUIRED"
	}

	query := `
		INSERT INTO public.service_components (
			id, component_key, display_name, description, icon_name,
			pricing_type, linked_service_id, is_active, requires_approval, sort_order,
			can_vendor_provide, can_customer_arrange, allow_exclusion, customer_arrangement_mode,
			created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16)
		ON CONFLICT (component_key) DO UPDATE SET
			display_name = EXCLUDED.display_name,
			description = COALESCE(NULLIF(EXCLUDED.description, ''), public.service_components.description),
			icon_name = COALESCE(NULLIF(EXCLUDED.icon_name, ''), public.service_components.icon_name),
			linked_service_id = COALESCE(EXCLUDED.linked_service_id, public.service_components.linked_service_id),
			is_active = TRUE,
			deleted_at = NULL,
			updated_at = EXCLUDED.updated_at
		RETURNING id
	`
	err := r.q().QueryRowContext(ctx, query,
		comp.ID, comp.ComponentKey, comp.DisplayName, comp.Description, comp.IconName,
		comp.PricingType, comp.LinkedServiceID, comp.IsActive, comp.RequiresApproval, comp.SortOrder,
		comp.CanVendorProvide, comp.CanCustomerArrange, comp.AllowExclusion, comp.CustomerArrangementMode,
		comp.CreatedAt, comp.UpdatedAt,
	).Scan(&comp.ID)
	return err
}

func (r *pgPackageRepo) GetServiceComponent(ctx context.Context, id uuid.UUID) (*models.ServiceComponent, error) {
	query := `
		SELECT id, component_key, display_name, COALESCE(description, ''), COALESCE(icon_name, ''),
		       pricing_type, linked_service_id, is_active, requires_approval, sort_order,
		       COALESCE(can_vendor_provide, TRUE), COALESCE(can_customer_arrange, TRUE),
		       COALESCE(allow_exclusion, TRUE), COALESCE(customer_arrangement_mode, 'REQUIRED'),
		       created_at, updated_at
		FROM public.service_components
		WHERE id = $1
	`
	comp := &models.ServiceComponent{}
	err := r.q().QueryRowContext(ctx, query, id).Scan(
		&comp.ID, &comp.ComponentKey, &comp.DisplayName, &comp.Description, &comp.IconName,
		&comp.PricingType, &comp.LinkedServiceID, &comp.IsActive, &comp.RequiresApproval, &comp.SortOrder,
		&comp.CanVendorProvide, &comp.CanCustomerArrange, &comp.AllowExclusion, &comp.CustomerArrangementMode,
		&comp.CreatedAt, &comp.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	return comp, err
}

func (r *pgPackageRepo) GetServiceComponentByKey(ctx context.Context, key string) (*models.ServiceComponent, error) {
	query := `
		SELECT id, component_key, display_name, COALESCE(description, ''), COALESCE(icon_name, ''),
		       pricing_type, linked_service_id, is_active, requires_approval, sort_order,
		       COALESCE(can_vendor_provide, TRUE), COALESCE(can_customer_arrange, TRUE),
		       COALESCE(allow_exclusion, TRUE), COALESCE(customer_arrangement_mode, 'REQUIRED'),
		       created_at, updated_at
		FROM public.service_components
		WHERE component_key = $1
	`
	comp := &models.ServiceComponent{}
	err := r.q().QueryRowContext(ctx, query, key).Scan(
		&comp.ID, &comp.ComponentKey, &comp.DisplayName, &comp.Description, &comp.IconName,
		&comp.PricingType, &comp.LinkedServiceID, &comp.IsActive, &comp.RequiresApproval, &comp.SortOrder,
		&comp.CanVendorProvide, &comp.CanCustomerArrange, &comp.AllowExclusion, &comp.CustomerArrangementMode,
		&comp.CreatedAt, &comp.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	return comp, err
}

func (r *pgPackageRepo) ListServiceComponents(ctx context.Context, onlyActive bool) ([]*models.ServiceComponent, error) {
	query := `
		SELECT id, component_key, display_name, COALESCE(description, ''), COALESCE(icon_name, ''),
		       pricing_type, linked_service_id, is_active, requires_approval, sort_order,
		       COALESCE(can_vendor_provide, TRUE), COALESCE(can_customer_arrange, TRUE),
		       COALESCE(allow_exclusion, TRUE), COALESCE(customer_arrangement_mode, 'REQUIRED'),
		       created_at, updated_at
		FROM public.service_components
		WHERE ($1 = FALSE OR is_active = TRUE) AND deleted_at IS NULL
		ORDER BY sort_order ASC, display_name ASC
	`
	rows, err := r.q().QueryContext(ctx, query, onlyActive)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var res []*models.ServiceComponent
	for rows.Next() {
		comp := &models.ServiceComponent{}
		if err := rows.Scan(
			&comp.ID, &comp.ComponentKey, &comp.DisplayName, &comp.Description, &comp.IconName,
			&comp.PricingType, &comp.LinkedServiceID, &comp.IsActive, &comp.RequiresApproval, &comp.SortOrder,
			&comp.CanVendorProvide, &comp.CanCustomerArrange, &comp.AllowExclusion, &comp.CustomerArrangementMode,
			&comp.CreatedAt, &comp.UpdatedAt,
		); err != nil {
			return nil, err
		}
		res = append(res, comp)
	}
	return res, rows.Err()
}

func (r *pgPackageRepo) UpdateServiceComponent(ctx context.Context, comp *models.ServiceComponent) error {
	comp.UpdatedAt = time.Now().UTC()
	if comp.CustomerArrangementMode == "" {
		comp.CustomerArrangementMode = "REQUIRED"
	}
	query := `
		UPDATE public.service_components
		SET display_name = $2, description = $3, icon_name = $4,
		    pricing_type = $5, linked_service_id = $6, is_active = $7, requires_approval = $8,
		    sort_order = $9, can_vendor_provide = $10, can_customer_arrange = $11,
		    allow_exclusion = $12, customer_arrangement_mode = $13, updated_at = $14
		WHERE id = $1
	`
	res, err := r.q().ExecContext(ctx, query,
		comp.ID, comp.DisplayName, comp.Description, comp.IconName,
		comp.PricingType, comp.LinkedServiceID, comp.IsActive, comp.RequiresApproval,
		comp.SortOrder, comp.CanVendorProvide, comp.CanCustomerArrange,
		comp.AllowExclusion, comp.CustomerArrangementMode, comp.UpdatedAt,
	)
	if err != nil {
		return err
	}
	affected, _ := res.RowsAffected()
	if affected == 0 {
		return ErrNotFound
	}
	return nil
}

func (r *pgPackageRepo) DeleteServiceComponent(ctx context.Context, id uuid.UUID) (bool, error) {
	// Check if this component has ever been ordered or is in use in vendor listings
	var orderCount, listingCount int
	if err := r.q().QueryRowContext(ctx, "SELECT count(*) FROM public.order_selected_components WHERE component_id = $1", id).Scan(&orderCount); err != nil {
		return false, fmt.Errorf("failed to check order usage for service component: %w", err)
	}
	if err := r.q().QueryRowContext(ctx, "SELECT count(*) FROM public.vendor_listing_components WHERE component_id = $1", id).Scan(&listingCount); err != nil {
		return false, fmt.Errorf("failed to check listing usage for service component: %w", err)
	}

	if orderCount > 0 || listingCount > 0 {
		// Two-tier safety: Soft-archive to preserve historical orders and vendor configurations
		now := time.Now().UTC()
		query := `UPDATE public.service_components SET is_active = FALSE, deleted_at = $2, updated_at = $2 WHERE id = $1`
		if _, err := r.q().ExecContext(ctx, query, id, now); err != nil {
			return false, fmt.Errorf("failed to soft-archive service component: %w", err)
		}
		// Also mark unmandatory in mappings so it doesn't block future orders
		if _, err := r.q().ExecContext(ctx, "UPDATE public.service_component_mappings SET is_mandatory = FALSE WHERE component_id = $1", id); err != nil {
			return false, fmt.Errorf("failed to relax service component mappings: %w", err)
		}
		return false, nil // false = archived, not hard deleted
	}

	// Unused draft: safe to hard delete
	if _, err := r.q().ExecContext(ctx, "DELETE FROM public.component_requirement_fields WHERE component_id = $1", id); err != nil {
		return false, fmt.Errorf("failed to delete component requirement fields: %w", err)
	}
	if _, err := r.q().ExecContext(ctx, "DELETE FROM public.service_component_mappings WHERE component_id = $1", id); err != nil {
		return false, fmt.Errorf("failed to delete service component mappings: %w", err)
	}
	res, err := r.q().ExecContext(ctx, "DELETE FROM public.service_components WHERE id = $1", id)
	if err != nil {
		return false, fmt.Errorf("failed to hard delete service component: %w", err)
	}
	rows, _ := res.RowsAffected()
	if rows == 0 {
		return false, ErrNotFound
	}
	return true, nil // true = hard deleted
}

// 2. Component Mappings
func (r *pgPackageRepo) MapComponentToService(ctx context.Context, mapping *models.ServiceComponentMapping) error {
	if mapping.ID == uuid.Nil {
		mapping.ID = uuid.New()
	}
	mapping.CreatedAt = time.Now().UTC()
	rules := mapping.DependencyRules
	if len(rules) == 0 {
		rules = []byte("{}")
	}
	priceControl := mapping.PriceControl
	if priceControl == "" {
		priceControl = models.PriceControlVendorConfigured
	}
	permittedTypes := mapping.PermittedPricingTypes
	if len(permittedTypes) == 0 {
		permittedTypes = []byte(`["fixed_flat", "unit_multiplier", "distance_matrix"]`)
	}

	query := `
		INSERT INTO public.service_component_mappings (
			id, main_service_id, component_id, is_mandatory,
			is_default_selected, is_chargeable, price_control, admin_fixed_price,
			permitted_pricing_types, allow_vendor_inclusion, allow_vendor_optional,
			allow_customer_arranged, allow_exclusion, allow_partner_vendor, dependency_rules, min_quantity,
			max_quantity, created_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17, $18)
		ON CONFLICT (main_service_id, component_id) DO UPDATE
		SET is_mandatory = EXCLUDED.is_mandatory,
		    is_default_selected = EXCLUDED.is_default_selected,
		    is_chargeable = EXCLUDED.is_chargeable,
		    price_control = EXCLUDED.price_control,
		    admin_fixed_price = EXCLUDED.admin_fixed_price,
		    permitted_pricing_types = EXCLUDED.permitted_pricing_types,
		    allow_vendor_inclusion = EXCLUDED.allow_vendor_inclusion,
		    allow_vendor_optional = EXCLUDED.allow_vendor_optional,
		    allow_customer_arranged = EXCLUDED.allow_customer_arranged,
		    allow_exclusion = EXCLUDED.allow_exclusion,
		    allow_partner_vendor = EXCLUDED.allow_partner_vendor,
		    dependency_rules = EXCLUDED.dependency_rules,
		    min_quantity = EXCLUDED.min_quantity,
		    max_quantity = EXCLUDED.max_quantity
	`
	_, err := r.q().ExecContext(ctx, query,
		mapping.ID, mapping.MainServiceID, mapping.ComponentID, mapping.IsMandatory,
		mapping.IsDefaultSelected, mapping.IsChargeable, priceControl, mapping.AdminFixedPrice,
		permittedTypes, mapping.AllowVendorInclusion, mapping.AllowVendorOptional,
		mapping.AllowCustomerArranged, mapping.AllowExclusion, mapping.AllowPartnerVendor, rules, mapping.MinQuantity,
		mapping.MaxQuantity, mapping.CreatedAt,
	)
	return err
}

func (r *pgPackageRepo) ListComponentsForService(ctx context.Context, serviceID uuid.UUID) ([]*models.ServiceComponentMapping, error) {
	query := `
		WITH RECURSIVE cat_anc AS (
			SELECT id, parent_id, 1 as depth
			FROM public.service_categories
			WHERE id = $1
			UNION ALL
			SELECT sc.id, sc.parent_id, ca.depth + 1
			FROM public.service_categories sc
			JOIN cat_anc ca ON sc.id = ca.parent_id
		),
		root_service AS (
			SELECT id FROM cat_anc WHERE parent_id IS NULL LIMIT 1
		)
		SELECT DISTINCT ON (c.id)
		       m.id, m.main_service_id, m.component_id, m.is_mandatory,
		       m.is_default_selected, COALESCE(m.is_chargeable, TRUE),
		       COALESCE(m.price_control, 'VENDOR_CONFIGURED'), COALESCE(m.admin_fixed_price, 0.0),
		       COALESCE(m.permitted_pricing_types, '["fixed_flat", "unit_multiplier", "distance_matrix"]'::jsonb),
		       COALESCE(m.allow_vendor_inclusion, TRUE), COALESCE(m.allow_vendor_optional, TRUE),
		       COALESCE(m.allow_customer_arranged, TRUE), COALESCE(m.allow_exclusion, TRUE),
		       COALESCE(m.allow_partner_vendor, TRUE),
		       m.dependency_rules, m.min_quantity, m.max_quantity, m.created_at,
		       c.id, c.component_key, c.display_name, COALESCE(c.description, ''), COALESCE(c.icon_name, ''),
		       c.pricing_type, c.linked_service_id, c.is_active, c.requires_approval, c.sort_order, c.created_at, c.updated_at
		FROM public.service_component_mappings m
		JOIN public.service_components c ON m.component_id = c.id
		WHERE (m.main_service_id = $1 OR m.main_service_id = (SELECT id FROM root_service))
		  AND c.is_active = TRUE
		ORDER BY c.id, (CASE WHEN m.main_service_id = $1 THEN 0 ELSE 1 END) ASC, c.sort_order ASC, c.display_name ASC
	`
	rows, err := r.q().QueryContext(ctx, query, serviceID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var res []*models.ServiceComponentMapping
	for rows.Next() {
		m := &models.ServiceComponentMapping{Component: &models.ServiceComponent{}}
		if err := rows.Scan(
			&m.ID, &m.MainServiceID, &m.ComponentID, &m.IsMandatory,
			&m.IsDefaultSelected, &m.IsChargeable, &m.PriceControl, &m.AdminFixedPrice,
			&m.PermittedPricingTypes, &m.AllowVendorInclusion, &m.AllowVendorOptional,
			&m.AllowCustomerArranged, &m.AllowExclusion, &m.AllowPartnerVendor,
			&m.DependencyRules, &m.MinQuantity, &m.MaxQuantity, &m.CreatedAt,
			&m.Component.ID, &m.Component.ComponentKey, &m.Component.DisplayName, &m.Component.Description,
			&m.Component.IconName, &m.Component.PricingType, &m.Component.LinkedServiceID, &m.Component.IsActive, &m.Component.RequiresApproval,
			&m.Component.SortOrder, &m.Component.CreatedAt, &m.Component.UpdatedAt,
		); err != nil {
			return nil, err
		}
		res = append(res, m)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	for _, m := range res {
		if m.Component != nil {
			reqFields, err := r.ListRequirementFields(ctx, m.Component.ID)
			if err == nil {
				m.Component.RequirementFields = reqFields
			}
		}
	}
	return res, nil
}

func (r *pgPackageRepo) RemoveComponentFromService(ctx context.Context, serviceID, componentID uuid.UUID) error {
	query := `DELETE FROM public.service_component_mappings WHERE main_service_id = $1 AND component_id = $2`
	_, err := r.q().ExecContext(ctx, query, serviceID, componentID)
	return err
}

func (r *pgPackageRepo) ListServicesForComponent(ctx context.Context, componentID uuid.UUID) ([]map[string]interface{}, error) {
	query := `
		SELECT m.id, m.main_service_id, m.component_id, m.is_mandatory,
		       COALESCE(m.price_control, 'VENDOR_CONFIGURED'), COALESCE(m.admin_fixed_price, 0.0),
		       s.name as main_service_name, s.slug as main_service_slug
		FROM public.service_component_mappings m
		JOIN public.service_categories s ON m.main_service_id = s.id
		WHERE m.component_id = $1
		ORDER BY s.name ASC
	`
	rows, err := r.q().QueryContext(ctx, query, componentID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var list []map[string]interface{}
	for rows.Next() {
		var id, mainServiceID, compID uuid.UUID
		var isMandatory bool
		var priceControl string
		var adminFixedPrice float64
		var sName, sSlug string
		if err := rows.Scan(&id, &mainServiceID, &compID, &isMandatory, &priceControl, &adminFixedPrice, &sName, &sSlug); err != nil {
			return nil, err
		}
		list = append(list, map[string]interface{}{
			"id":                id.String(),
			"main_service_id":   mainServiceID.String(),
			"component_id":      compID.String(),
			"is_mandatory":      isMandatory,
			"price_control":     priceControl,
			"admin_fixed_price": adminFixedPrice,
			"main_service_name": sName,
			"main_service_slug": sSlug,
		})
	}
	return list, rows.Err()
}

// 3. Requirement Fields
func (r *pgPackageRepo) CreateRequirementField(ctx context.Context, field *models.ComponentRequirementField) error {
	if field.ID == uuid.Nil {
		field.ID = uuid.New()
	}
	field.CreatedAt = time.Now().UTC()
	options := field.Options
	if len(options) == 0 {
		options = []byte("[]")
	}
	valRules := field.ValidationRules
	if len(valRules) == 0 {
		valRules = []byte("{}")
	}

	if field.AppliesTo == "" {
		field.AppliesTo = "ALWAYS"
	}

	query := `
		INSERT INTO public.component_requirement_fields (
			id, component_id, field_key, field_label, field_type,
			is_required, applies_to, placeholder, help_text, options, validation_rules, sort_order, created_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
		ON CONFLICT (component_id, field_key) DO UPDATE
		SET field_label = EXCLUDED.field_label,
		    field_type = EXCLUDED.field_type,
		    is_required = EXCLUDED.is_required,
		    applies_to = EXCLUDED.applies_to,
		    placeholder = EXCLUDED.placeholder,
		    help_text = EXCLUDED.help_text,
		    options = EXCLUDED.options,
		    validation_rules = EXCLUDED.validation_rules,
		    sort_order = EXCLUDED.sort_order
	`
	_, err := r.q().ExecContext(ctx, query,
		field.ID, field.ComponentID, field.FieldKey, field.FieldLabel, field.FieldType,
		field.IsRequired, field.AppliesTo, field.Placeholder, field.HelpText, options, valRules, field.SortOrder, field.CreatedAt,
	)
	return err
}

func (r *pgPackageRepo) ListRequirementFields(ctx context.Context, componentID uuid.UUID) ([]*models.ComponentRequirementField, error) {
	query := `
		SELECT id, component_id, field_key, field_label, field_type,
		       is_required, COALESCE(applies_to, 'ALWAYS'), COALESCE(placeholder, ''), COALESCE(help_text, ''),
		       options, validation_rules, sort_order, created_at
		FROM public.component_requirement_fields
		WHERE component_id = $1
		ORDER BY sort_order ASC, field_label ASC
	`
	rows, err := r.q().QueryContext(ctx, query, componentID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var res []*models.ComponentRequirementField
	for rows.Next() {
		f := &models.ComponentRequirementField{}
		if err := rows.Scan(
			&f.ID, &f.ComponentID, &f.FieldKey, &f.FieldLabel, &f.FieldType,
			&f.IsRequired, &f.AppliesTo, &f.Placeholder, &f.HelpText, &f.Options, &f.ValidationRules, &f.SortOrder, &f.CreatedAt,
		); err != nil {
			return nil, err
		}
		res = append(res, f)
	}
	return res, rows.Err()
}

func (r *pgPackageRepo) UpdateRequirementField(ctx context.Context, field *models.ComponentRequirementField) error {
	options := field.Options
	if len(options) == 0 {
		options = []byte("[]")
	}
	valRules := field.ValidationRules
	if len(valRules) == 0 {
		valRules = []byte("{}")
	}
	if field.AppliesTo == "" {
		field.AppliesTo = "ALWAYS"
	}
	query := `
		UPDATE public.component_requirement_fields
		SET field_key = $2,
		    field_label = $3,
		    field_type = $4,
		    is_required = $5,
		    applies_to = $6,
		    placeholder = $7,
		    help_text = $8,
		    options = $9,
		    validation_rules = $10,
		    sort_order = $11
		WHERE id = $1
	`
	_, err := r.q().ExecContext(ctx, query,
		field.ID, field.FieldKey, field.FieldLabel, field.FieldType,
		field.IsRequired, field.AppliesTo, field.Placeholder, field.HelpText,
		options, valRules, field.SortOrder,
	)
	return err
}

func (r *pgPackageRepo) ReorderRequirementFields(ctx context.Context, componentID uuid.UUID, fieldIDs []uuid.UUID) error {
	tx, err := r.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()

	for idx, fid := range fieldIDs {
		if _, err := tx.ExecContext(ctx, `
			UPDATE public.component_requirement_fields
			SET sort_order = $1
			WHERE id = $2 AND component_id = $3
		`, idx, fid, componentID); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (r *pgPackageRepo) DeleteRequirementField(ctx context.Context, id uuid.UUID) error {
	query := `DELETE FROM public.component_requirement_fields WHERE id = $1`
	_, err := r.q().ExecContext(ctx, query, id)
	return err
}

// 4. Vendor Listing Components
func (r *pgPackageRepo) SaveVendorListingComponent(ctx context.Context, vlc *models.VendorListingComponent) error {
	if vlc.ID == uuid.Nil {
		vlc.ID = uuid.New()
	}
	now := time.Now().UTC()
	if vlc.CreatedAt.IsZero() {
		vlc.CreatedAt = now
	}
	vlc.UpdatedAt = now
	pricing := vlc.PricingConfig
	if len(pricing) == 0 {
		pricing = []byte("{}")
	}
	if vlc.OfferingMode == "" {
		if vlc.ProvisionMode == "CUSTOMER_ARRANGED" {
			vlc.OfferingMode = models.OfferingModeCustomerArranged
		} else if vlc.IsEnabled {
			vlc.OfferingMode = models.OfferingModeOptionalAddon
		} else {
			vlc.OfferingMode = models.OfferingModeNotOffered
		}
	}
	if vlc.ProvisionMode == "" {
		if vlc.OfferingMode == models.OfferingModeCustomerArranged {
			vlc.ProvisionMode = "CUSTOMER_ARRANGED"
		} else if vlc.OfferingMode == models.OfferingModeNotOffered {
			vlc.ProvisionMode = "NOT_APPLICABLE"
		} else {
			vlc.ProvisionMode = "VENDOR_PROVIDED"
		}
	}

	query := `
		INSERT INTO public.vendor_listing_components (
			id, listing_id, component_id, is_enabled, offering_mode, provision_mode,
			pricing_config, service_radius_km, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
		ON CONFLICT (listing_id, component_id) DO UPDATE
		SET is_enabled = EXCLUDED.is_enabled,
		    offering_mode = EXCLUDED.offering_mode,
		    provision_mode = EXCLUDED.provision_mode,
		    pricing_config = EXCLUDED.pricing_config,
		    service_radius_km = EXCLUDED.service_radius_km,
		    updated_at = EXCLUDED.updated_at
	`
	_, err := r.q().ExecContext(ctx, query,
		vlc.ID, vlc.ListingID, vlc.ComponentID, vlc.IsEnabled, vlc.OfferingMode, vlc.ProvisionMode,
		pricing, vlc.ServiceRadiusKM, vlc.CreatedAt, vlc.UpdatedAt,
	)
	return err
}

func (r *pgPackageRepo) ListComponentsForListing(ctx context.Context, listingID uuid.UUID) ([]*models.VendorListingComponent, error) {
	query := `
		SELECT v.id, v.listing_id, v.component_id, v.is_enabled,
		       COALESCE(v.offering_mode, 'OPTIONAL_ADDON'),
		       COALESCE(v.provision_mode, 'VENDOR_PROVIDED'),
		       v.pricing_config, v.service_radius_km, v.created_at, v.updated_at,
		       c.id, c.component_key, c.display_name, COALESCE(c.description, ''), COALESCE(c.icon_name, ''),
		       c.pricing_type, c.is_active, c.requires_approval, c.sort_order,
		       COALESCE(c.can_vendor_provide, TRUE), COALESCE(c.can_customer_arrange, TRUE),
		       COALESCE(c.allow_exclusion, TRUE), COALESCE(c.customer_arrangement_mode, 'REQUIRED'),
		       c.created_at, c.updated_at
		FROM public.vendor_listing_components v
		JOIN public.service_components c ON v.component_id = c.id
		WHERE v.listing_id = $1
		ORDER BY c.sort_order ASC, c.display_name ASC
	`
	rows, err := r.q().QueryContext(ctx, query, listingID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var res []*models.VendorListingComponent
	for rows.Next() {
		v := &models.VendorListingComponent{Component: &models.ServiceComponent{}}
		if err := rows.Scan(
			&v.ID, &v.ListingID, &v.ComponentID, &v.IsEnabled, &v.OfferingMode, &v.ProvisionMode,
			&v.PricingConfig, &v.ServiceRadiusKM, &v.CreatedAt, &v.UpdatedAt,
			&v.Component.ID, &v.Component.ComponentKey, &v.Component.DisplayName, &v.Component.Description,
			&v.Component.IconName, &v.Component.PricingType, &v.Component.IsActive, &v.Component.RequiresApproval,
			&v.Component.SortOrder, &v.Component.CanVendorProvide, &v.Component.CanCustomerArrange,
			&v.Component.AllowExclusion, &v.Component.CustomerArrangementMode,
			&v.Component.CreatedAt, &v.Component.UpdatedAt,
		); err != nil {
			return nil, err
		}
		res = append(res, v)
	}
	return res, rows.Err()
}

// 5. Master Orders
func (r *pgPackageRepo) CreateMasterOrder(ctx context.Context, mo *models.MasterOrder) error {
	if mo.ID == uuid.Nil {
		mo.ID = uuid.New()
	}
	now := time.Now().UTC()
	mo.CreatedAt = now
	mo.UpdatedAt = now
	if mo.PaymentStatus == "" {
		mo.PaymentStatus = "pending"
	}

	var idemKey sql.NullString
	if k := strings.TrimSpace(mo.IdempotencyKey); k != "" {
		idemKey = sql.NullString{String: k, Valid: true}
	}

	query := `
		INSERT INTO public.master_orders (
			id, customer_id, payment_reference, payment_status, grand_total,
			idempotency_key, payment_expires_at, created_at, updated_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
	`
	_, err := r.q().ExecContext(ctx, query,
		mo.ID, mo.CustomerID, mo.PaymentReference, mo.PaymentStatus, mo.GrandTotal,
		idemKey, mo.PaymentExpiresAt, mo.CreatedAt, mo.UpdatedAt,
	)
	return err
}

func (r *pgPackageRepo) GetMasterOrder(ctx context.Context, id uuid.UUID) (*models.MasterOrder, error) {
	query := `
		SELECT m.id, m.customer_id, COALESCE(u.full_name, ''), COALESCE(u.phone, ''),
		       COALESCE(m.payment_reference, ''), m.payment_status, m.grand_total,
		       COALESCE(m.idempotency_key, ''), m.payment_expires_at, m.created_at, m.updated_at
		FROM public.master_orders m
		JOIN public.app_users u ON m.customer_id = u.id
		WHERE m.id = $1
	`
	mo := &models.MasterOrder{}
	err := r.q().QueryRowContext(ctx, query, id).Scan(
		&mo.ID, &mo.CustomerID, &mo.CustomerName, &mo.CustomerPhone,
		&mo.PaymentReference, &mo.PaymentStatus, &mo.GrandTotal,
		&mo.IdempotencyKey, &mo.PaymentExpiresAt, &mo.CreatedAt, &mo.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	return mo, err
}

func (r *pgPackageRepo) FindMasterOrderByIdempotencyKey(ctx context.Context, customerID uuid.UUID, idempotencyKey string) (*models.MasterOrder, error) {
	key := strings.TrimSpace(idempotencyKey)
	if key == "" {
		return nil, ErrNotFound
	}
	query := `
		SELECT m.id, m.customer_id, COALESCE(u.full_name, ''), COALESCE(u.phone, ''),
		       COALESCE(m.payment_reference, ''), m.payment_status, m.grand_total,
		       COALESCE(m.idempotency_key, ''), m.payment_expires_at, m.created_at, m.updated_at
		FROM public.master_orders m
		JOIN public.app_users u ON m.customer_id = u.id
		WHERE m.customer_id = $1 AND m.idempotency_key = $2
	`
	mo := &models.MasterOrder{}
	err := r.q().QueryRowContext(ctx, query, customerID, key).Scan(
		&mo.ID, &mo.CustomerID, &mo.CustomerName, &mo.CustomerPhone,
		&mo.PaymentReference, &mo.PaymentStatus, &mo.GrandTotal,
		&mo.IdempotencyKey, &mo.PaymentExpiresAt, &mo.CreatedAt, &mo.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	return mo, err
}

func (r *pgPackageRepo) UpdateMasterOrderPaymentStatus(ctx context.Context, masterOrderID uuid.UUID, status, paymentReference string) error {
	query := `
		UPDATE public.master_orders
		SET payment_status = $2,
		    payment_reference = CASE WHEN $3 <> '' THEN $3 ELSE payment_reference END,
		    updated_at = NOW()
		WHERE id = $1
	`
	_, err := r.q().ExecContext(ctx, query, masterOrderID, status, strings.TrimSpace(paymentReference))
	return err
}

func (r *pgPackageRepo) ListCustomerMasterOrders(ctx context.Context, customerID uuid.UUID) ([]*models.MasterOrder, error) {
	query := `
		SELECT m.id, m.customer_id, COALESCE(u.full_name, ''), COALESCE(u.phone, ''),
		       COALESCE(m.payment_reference, ''), m.payment_status, m.grand_total,
		       COALESCE(m.idempotency_key, ''), m.payment_expires_at, m.created_at, m.updated_at
		FROM public.master_orders m
		JOIN public.app_users u ON m.customer_id = u.id
		WHERE m.customer_id = $1
		ORDER BY m.created_at DESC
	`
	rows, err := r.q().QueryContext(ctx, query, customerID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var res []*models.MasterOrder
	for rows.Next() {
		mo := &models.MasterOrder{}
		if err := rows.Scan(
			&mo.ID, &mo.CustomerID, &mo.CustomerName, &mo.CustomerPhone,
			&mo.PaymentReference, &mo.PaymentStatus, &mo.GrandTotal,
			&mo.IdempotencyKey, &mo.PaymentExpiresAt, &mo.CreatedAt, &mo.UpdatedAt,
		); err != nil {
			return nil, err
		}
		res = append(res, mo)
	}
	return res, rows.Err()
}

// 6. Order Selected Components
func (r *pgPackageRepo) SaveOrderSelectedComponents(ctx context.Context, orderID uuid.UUID, components []*models.OrderSelectedComponent) error {
	now := time.Now().UTC()
	query := `
		INSERT INTO public.order_selected_components (
			id, order_id, component_id, component_key, provision_mode, unit_price, total_price,
			customer_inputs, vendor_fulfillment_details, created_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
	`
	for _, c := range components {
		if c.ID == uuid.Nil {
			c.ID = uuid.New()
		}
		c.OrderID = orderID
		c.CreatedAt = now
		inputs := c.CustomerInputs
		if len(inputs) == 0 {
			inputs = []byte("{}")
		}
		vDetails := c.VendorFulfillmentDetails
		if len(vDetails) == 0 {
			vDetails = []byte("{}")
		}
		pm := c.ProvisionMode
		if pm == "" {
			pm = "VENDOR_PROVIDED"
		}
		if _, err := r.q().ExecContext(ctx, query,
			c.ID, orderID, c.ComponentID, c.ComponentKey, pm, c.UnitPrice, c.TotalPrice, inputs, vDetails, c.CreatedAt,
		); err != nil {
			return err
		}
	}
	return nil
}

func (r *pgPackageRepo) ListOrderSelectedComponents(ctx context.Context, orderID uuid.UUID) ([]*models.OrderSelectedComponent, error) {
	query := `
		SELECT id, order_id, component_id, component_key, COALESCE(provision_mode, 'VENDOR_PROVIDED'),
		       unit_price, total_price, COALESCE(customer_inputs, '{}'::jsonb),
		       COALESCE(vendor_fulfillment_details, '{}'::jsonb), vendor_fulfillment_submitted_at,
		       vendor_fulfillment_submitted_by, created_at
		FROM public.order_selected_components
		WHERE order_id = $1
		ORDER BY created_at ASC
	`
	rows, err := r.q().QueryContext(ctx, query, orderID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var res []*models.OrderSelectedComponent
	for rows.Next() {
		c := &models.OrderSelectedComponent{}
		if err := rows.Scan(
			&c.ID, &c.OrderID, &c.ComponentID, &c.ComponentKey, &c.ProvisionMode,
			&c.UnitPrice, &c.TotalPrice, &c.CustomerInputs,
			&c.VendorFulfillmentDetails, &c.VendorFulfillmentSubmittedAt,
			&c.VendorFulfillmentSubmittedBy, &c.CreatedAt,
		); err != nil {
			return nil, err
		}
		res = append(res, c)
	}
	return res, rows.Err()
}

func (r *pgPackageRepo) UpdateOrderComponentFulfillment(ctx context.Context, orderID, componentID uuid.UUID, details json.RawMessage, submittedBy uuid.UUID) (*models.OrderSelectedComponent, error) {
	if len(details) == 0 {
		details = []byte("{}")
	}
	now := time.Now().UTC()
	query := `
		UPDATE public.order_selected_components
		SET vendor_fulfillment_details = $1,
		    vendor_fulfillment_submitted_at = $2,
		    vendor_fulfillment_submitted_by = $3
		WHERE order_id = $4 AND component_id = $5
		RETURNING id, order_id, component_id, component_key, COALESCE(provision_mode, 'VENDOR_PROVIDED'),
		          unit_price, total_price, COALESCE(customer_inputs, '{}'::jsonb),
		          COALESCE(vendor_fulfillment_details, '{}'::jsonb), vendor_fulfillment_submitted_at,
		          vendor_fulfillment_submitted_by, created_at
	`
	c := &models.OrderSelectedComponent{}
	err := r.q().QueryRowContext(ctx, query, details, now, submittedBy, orderID, componentID).Scan(
		&c.ID, &c.OrderID, &c.ComponentID, &c.ComponentKey, &c.ProvisionMode,
		&c.UnitPrice, &c.TotalPrice, &c.CustomerInputs,
		&c.VendorFulfillmentDetails, &c.VendorFulfillmentSubmittedAt,
		&c.VendorFulfillmentSubmittedBy, &c.CreatedAt,
	)
	if err != nil {
		if err == sql.ErrNoRows {
			return nil, ErrNotFound
		}
		return nil, err
	}
	return c, nil
}

// 7. Order Dynamic Stages
func (r *pgPackageRepo) CreateOrderStageInstances(ctx context.Context, stages []*models.OrderStageInstance) error {
	now := time.Now().UTC()
	query := `
		INSERT INTO public.order_stage_instances (
			id, order_id, stage_key, stage_name, sequence_order,
			status, assigned_role, completed_at, completed_by, metadata, created_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
	`
	for _, s := range stages {
		if s.ID == uuid.Nil {
			s.ID = uuid.New()
		}
		s.CreatedAt = now
		meta := s.Metadata
		if len(meta) == 0 {
			meta = []byte("{}")
		}
		if _, err := r.q().ExecContext(ctx, query,
			s.ID, s.OrderID, s.StageKey, s.StageName, s.SequenceOrder,
			s.Status, s.AssignedRole, s.CompletedAt, s.CompletedBy, meta, s.CreatedAt,
		); err != nil {
			return err
		}
	}
	return nil
}

func (r *pgPackageRepo) ListOrderStageInstances(ctx context.Context, orderID uuid.UUID) ([]*models.OrderStageInstance, error) {
	query := `
		SELECT id, order_id, stage_key, stage_name, sequence_order,
		       status, assigned_role, completed_at, completed_by, metadata, created_at
		FROM public.order_stage_instances
		WHERE order_id = $1
		ORDER BY sequence_order ASC
	`
	rows, err := r.q().QueryContext(ctx, query, orderID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var res []*models.OrderStageInstance
	for rows.Next() {
		s := &models.OrderStageInstance{}
		if err := rows.Scan(
			&s.ID, &s.OrderID, &s.StageKey, &s.StageName, &s.SequenceOrder,
			&s.Status, &s.AssignedRole, &s.CompletedAt, &s.CompletedBy, &s.Metadata, &s.CreatedAt,
		); err != nil {
			return nil, err
		}
		res = append(res, s)
	}
	return res, rows.Err()
}

func (r *pgPackageRepo) UpdateOrderStageStatus(ctx context.Context, stageID uuid.UUID, status string, completedBy *uuid.UUID, metadata json.RawMessage) error {
	var completedAt *time.Time
	if status == models.StageStatusCompleted {
		now := time.Now().UTC()
		completedAt = &now
	}
	meta := metadata
	if len(meta) == 0 {
		meta = []byte("{}")
	}

	query := `
		UPDATE public.order_stage_instances
		SET status = $2,
		    completed_at = COALESCE($3, completed_at),
		    completed_by = COALESCE($4, completed_by),
		    metadata = CASE WHEN $5::text = '{}' THEN metadata ELSE $5::jsonb END
		WHERE id = $1
	`
	res, err := r.q().ExecContext(ctx, query, stageID, status, completedAt, completedBy, string(meta))
	if err != nil {
		return err
	}
	affected, _ := res.RowsAffected()
	if affected == 0 {
		return ErrNotFound
	}
	return nil
}

// 8. Fulfillment Trips
func (r *pgPackageRepo) CreateFulfillmentTrip(ctx context.Context, trip *models.OrderFulfillmentTrip) error {
	if trip.ID == uuid.Nil {
		trip.ID = uuid.New()
	}
	trip.CreatedAt = time.Now().UTC()
	photos := trip.ProofPhotos
	if len(photos) == 0 {
		photos = []byte("[]")
	}

	query := `
		INSERT INTO public.order_fulfillment_trips (
			id, order_id, trip_number, dispatched_quantity,
			driver_id, driver_name, driver_phone, vehicle_registration,
			trip_status, verification_pin_hash, proof_photos, departed_at, delivered_at, created_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
	`
	_, err := r.q().ExecContext(ctx, query,
		trip.ID, trip.OrderID, trip.TripNumber, trip.DispatchedQuantity,
		trip.DriverID, trip.DriverName, trip.DriverPhone, trip.VehicleRegistration,
		trip.TripStatus, trip.VerificationPinHash, photos, trip.DepartedAt, trip.DeliveredAt, trip.CreatedAt,
	)
	return err
}

func (r *pgPackageRepo) GetFulfillmentTrip(ctx context.Context, tripID uuid.UUID) (*models.OrderFulfillmentTrip, error) {
	query := `
		SELECT id, order_id, trip_number, dispatched_quantity,
		       driver_id, COALESCE(driver_name, ''), COALESCE(driver_phone, ''), COALESCE(vehicle_registration, ''),
		       trip_status, verification_pin_hash, proof_photos, departed_at, delivered_at, created_at
		FROM public.order_fulfillment_trips
		WHERE id = $1
	`
	t := &models.OrderFulfillmentTrip{}
	err := r.q().QueryRowContext(ctx, query, tripID).Scan(
		&t.ID, &t.OrderID, &t.TripNumber, &t.DispatchedQuantity,
		&t.DriverID, &t.DriverName, &t.DriverPhone, &t.VehicleRegistration,
		&t.TripStatus, &t.VerificationPinHash, &t.ProofPhotos, &t.DepartedAt, &t.DeliveredAt, &t.CreatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	return t, err
}

func (r *pgPackageRepo) ListFulfillmentTrips(ctx context.Context, orderID uuid.UUID) ([]*models.OrderFulfillmentTrip, error) {
	query := `
		SELECT id, order_id, trip_number, dispatched_quantity,
		       driver_id, COALESCE(driver_name, ''), COALESCE(driver_phone, ''), COALESCE(vehicle_registration, ''),
		       trip_status, verification_pin_hash, proof_photos, departed_at, delivered_at, created_at
		FROM public.order_fulfillment_trips
		WHERE order_id = $1
		ORDER BY trip_number ASC
	`
	rows, err := r.q().QueryContext(ctx, query, orderID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var res []*models.OrderFulfillmentTrip
	for rows.Next() {
		t := &models.OrderFulfillmentTrip{}
		if err := rows.Scan(
			&t.ID, &t.OrderID, &t.TripNumber, &t.DispatchedQuantity,
			&t.DriverID, &t.DriverName, &t.DriverPhone, &t.VehicleRegistration,
			&t.TripStatus, &t.VerificationPinHash, &t.ProofPhotos, &t.DepartedAt, &t.DeliveredAt, &t.CreatedAt,
		); err != nil {
			return nil, err
		}
		res = append(res, t)
	}
	return res, rows.Err()
}

func (r *pgPackageRepo) UpdateFulfillmentTripStatus(ctx context.Context, tripID uuid.UUID, status string, proofPhotos json.RawMessage) error {
	now := time.Now().UTC()
	var departedAt, deliveredAt *time.Time
	if status == models.TripStatusInTransit {
		departedAt = &now
	} else if status == models.TripStatusDelivered {
		deliveredAt = &now
	}
	photos := proofPhotos
	if len(photos) == 0 {
		photos = []byte("[]")
	}

	query := `
		UPDATE public.order_fulfillment_trips
		SET trip_status = $2,
		    departed_at = COALESCE($3, departed_at),
		    delivered_at = COALESCE($4, delivered_at),
		    proof_photos = CASE WHEN $5::text = '[]' THEN proof_photos ELSE $5::jsonb END
		WHERE id = $1
	`
	res, err := r.q().ExecContext(ctx, query, tripID, status, departedAt, deliveredAt, string(photos))
	if err != nil {
		return err
	}
	affected, _ := res.RowsAffected()
	if affected == 0 {
		return ErrNotFound
	}
	return nil
}

// 9. Additional Requests (Foundations for Phase 6)
func (r *pgPackageRepo) CreateAdditionalRequest(ctx context.Context, req *models.OrderAdditionalRequest) error {
	if req.ID == uuid.Nil {
		req.ID = uuid.New()
	}
	req.CreatedAt = time.Now().UTC()
	if req.Status == "" {
		req.Status = models.RequestStatusRequested
	}

	query := `
		INSERT INTO public.order_additional_requests (
			id, order_id, trip_id, requested_by, request_type,
			description, status, resolution_mode, additional_fee,
			auxiliary_vendor_id, latitude, longitude, created_at, resolved_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
	`
	_, err := r.q().ExecContext(ctx, query,
		req.ID, req.OrderID, req.TripID, req.RequestedBy, req.RequestType,
		req.Description, req.Status, req.ResolutionMode, req.AdditionalFee,
		req.AuxiliaryVendorID, req.Latitude, req.Longitude, req.CreatedAt, req.ResolvedAt,
	)
	return err
}

func (r *pgPackageRepo) GetAdditionalRequest(ctx context.Context, reqID uuid.UUID) (*models.OrderAdditionalRequest, error) {
	query := `
		SELECT id, order_id, trip_id, requested_by, request_type,
		       description, status, COALESCE(resolution_mode, ''), additional_fee,
		       auxiliary_vendor_id, latitude, longitude, created_at, resolved_at
		FROM public.order_additional_requests
		WHERE id = $1
	`
	req := &models.OrderAdditionalRequest{}
	err := r.q().QueryRowContext(ctx, query, reqID).Scan(
		&req.ID, &req.OrderID, &req.TripID, &req.RequestedBy, &req.RequestType,
		&req.Description, &req.Status, &req.ResolutionMode, &req.AdditionalFee,
		&req.AuxiliaryVendorID, &req.Latitude, &req.Longitude, &req.CreatedAt, &req.ResolvedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	return req, err
}

func (r *pgPackageRepo) ListAdditionalRequests(ctx context.Context, orderID uuid.UUID) ([]*models.OrderAdditionalRequest, error) {
	query := `
		SELECT id, order_id, trip_id, requested_by, request_type,
		       description, status, COALESCE(resolution_mode, ''), additional_fee,
		       auxiliary_vendor_id, latitude, longitude, created_at, resolved_at
		FROM public.order_additional_requests
		WHERE order_id = $1
		ORDER BY created_at DESC
	`
	rows, err := r.q().QueryContext(ctx, query, orderID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var res []*models.OrderAdditionalRequest
	for rows.Next() {
		req := &models.OrderAdditionalRequest{}
		if err := rows.Scan(
			&req.ID, &req.OrderID, &req.TripID, &req.RequestedBy, &req.RequestType,
			&req.Description, &req.Status, &req.ResolutionMode, &req.AdditionalFee,
			&req.AuxiliaryVendorID, &req.Latitude, &req.Longitude, &req.CreatedAt, &req.ResolvedAt,
		); err != nil {
			return nil, err
		}
		res = append(res, req)
	}
	return res, rows.Err()
}

func (r *pgPackageRepo) UpdateAdditionalRequestStatus(ctx context.Context, reqID uuid.UUID, status string, resolutionMode string, fee float64, auxiliaryVendorID *uuid.UUID) error {
	var resolvedAt *time.Time
	if status == models.RequestStatusResolved {
		now := time.Now().UTC()
		resolvedAt = &now
	}

	query := `
		UPDATE public.order_additional_requests
		SET status = $2,
		    resolution_mode = CASE WHEN $3 = '' THEN resolution_mode ELSE $3 END,
		    additional_fee = CASE WHEN $4 > 0 THEN $4 ELSE additional_fee END,
		    auxiliary_vendor_id = COALESCE($5, auxiliary_vendor_id),
		    resolved_at = COALESCE($6, resolved_at)
		WHERE id = $1
	`
	res, err := r.q().ExecContext(ctx, query, reqID, status, resolutionMode, fee, auxiliaryVendorID, resolvedAt)
	if err != nil {
		return err
	}
	affected, _ := res.RowsAffected()
	if affected == 0 {
		return ErrNotFound
	}
	return nil
}

// 8. Incident Support Services
func (r *pgPackageRepo) ListIncidentSupportServices(ctx context.Context, onlyActive bool) ([]*models.IncidentSupportService, error) {
	query := `
		SELECT id, service_code, display_name, COALESCE(description, ''), COALESCE(icon_name, 'build'),
		       target_category_id, is_active, sort_order, created_at, updated_at
		FROM public.incident_support_services
		WHERE ($1 = FALSE OR is_active = TRUE)
		ORDER BY sort_order ASC, display_name ASC
	`
	rows, err := r.q().QueryContext(ctx, query, onlyActive)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var list []*models.IncidentSupportService
	for rows.Next() {
		s := &models.IncidentSupportService{}
		var targetCat *uuid.UUID
		if err := rows.Scan(
			&s.ID, &s.ServiceCode, &s.DisplayName, &s.Description, &s.IconName,
			&targetCat, &s.IsActive, &s.SortOrder, &s.CreatedAt, &s.UpdatedAt,
		); err != nil {
			return nil, err
		}
		s.TargetCategoryID = targetCat
		list = append(list, s)
	}
	return list, rows.Err()
}

func (r *pgPackageRepo) GetIncidentSupportServicesForService(ctx context.Context, serviceID uuid.UUID) ([]*models.MainServiceIncidentMapping, error) {
	query := `
		WITH RECURSIVE cat_anc AS (
			SELECT id, parent_id, 1 as depth
			FROM public.service_categories
			WHERE id = $1
			UNION ALL
			SELECT sc.id, sc.parent_id, ca.depth + 1
			FROM public.service_categories sc
			JOIN cat_anc ca ON sc.id = ca.parent_id
		),
		root_service AS (
			SELECT id FROM cat_anc WHERE parent_id IS NULL LIMIT 1
		)
		SELECT DISTINCT ON (iss.id)
		       m.id, m.main_service_id, m.incident_service_id, m.suggestion_trigger,
		       m.prompt_headline, m.prompt_message, m.is_active, m.created_at,
		       iss.id, iss.service_code, iss.display_name, COALESCE(iss.description, ''),
		       COALESCE(iss.icon_name, 'build'), iss.target_category_id, iss.is_active,
		       iss.sort_order, iss.created_at, iss.updated_at
		FROM public.main_service_incident_mappings m
		JOIN public.incident_support_services iss ON m.incident_service_id = iss.id
		WHERE (m.main_service_id = $1 OR m.main_service_id = (SELECT id FROM root_service))
		  AND m.is_active = TRUE
		  AND iss.is_active = TRUE
		ORDER BY iss.id, iss.sort_order ASC, iss.display_name ASC
	`
	rows, err := r.q().QueryContext(ctx, query, serviceID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var list []*models.MainServiceIncidentMapping
	for rows.Next() {
		m := &models.MainServiceIncidentMapping{IncidentService: &models.IncidentSupportService{}}
		var targetCat *uuid.UUID
		if err := rows.Scan(
			&m.ID, &m.MainServiceID, &m.IncidentServiceID, &m.SuggestionTrigger,
			&m.PromptHeadline, &m.PromptMessage, &m.IsActive, &m.CreatedAt,
			&m.IncidentService.ID, &m.IncidentService.ServiceCode, &m.IncidentService.DisplayName,
			&m.IncidentService.Description, &m.IncidentService.IconName, &targetCat,
			&m.IncidentService.IsActive, &m.IncidentService.SortOrder,
			&m.IncidentService.CreatedAt, &m.IncidentService.UpdatedAt,
		); err != nil {
			return nil, err
		}
		m.IncidentService.TargetCategoryID = targetCat
		list = append(list, m)
	}
	return list, rows.Err()
}

func (r *pgPackageRepo) MapIncidentServiceToMainService(ctx context.Context, mapping *models.MainServiceIncidentMapping) error {
	if mapping.ID == uuid.Nil {
		mapping.ID = uuid.New()
	}
	mapping.CreatedAt = time.Now().UTC()
	query := `
		INSERT INTO public.main_service_incident_mappings (
			id, main_service_id, incident_service_id, suggestion_trigger, prompt_headline, prompt_message, is_active, created_at
		) VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
		ON CONFLICT (main_service_id, incident_service_id) DO UPDATE SET
			suggestion_trigger = EXCLUDED.suggestion_trigger,
			prompt_headline = EXCLUDED.prompt_headline,
			prompt_message = EXCLUDED.prompt_message,
			is_active = EXCLUDED.is_active
	`
	_, err := r.q().ExecContext(ctx, query,
		mapping.ID, mapping.MainServiceID, mapping.IncidentServiceID,
		mapping.SuggestionTrigger, mapping.PromptHeadline, mapping.PromptMessage,
		mapping.IsActive, mapping.CreatedAt,
	)
	return err
}

func (r *pgPackageRepo) RemoveIncidentServiceFromMainService(ctx context.Context, mainServiceID, incidentServiceID uuid.UUID) error {
	query := `DELETE FROM public.main_service_incident_mappings WHERE main_service_id = $1 AND incident_service_id = $2`
	_, err := r.q().ExecContext(ctx, query, mainServiceID, incidentServiceID)
	return err
}

// 9. Listing Variations (Amazon-style)
func (r *pgPackageRepo) SaveListingVariations(ctx context.Context, listingID uuid.UUID, variations []*models.ListingVariation) ([]*models.ListingVariation, error) {
	now := time.Now().UTC()
	keepIDs := make([]string, 0, len(variations))

	for idx, v := range variations {
		if v == nil {
			continue
		}
		if v.ID == uuid.Nil {
			v.ID = uuid.New()
		}
		v.ListingID = listingID
		if v.MinOrderQuantity <= 0 {
			v.MinOrderQuantity = 1
		}
		if strings.TrimSpace(v.StockTrackingMode) == "" {
			v.StockTrackingMode = "tracked"
		}
		attrs := v.Attributes
		if len(attrs) == 0 {
			attrs = json.RawMessage(`{}`)
		}
		v.SortOrder = idx
		v.UpdatedAt = now
		keepIDs = append(keepIDs, v.ID.String())

		query := `
			INSERT INTO public.listing_variations (
				id, listing_id, variation_name, attributes, sku,
				unit_price, regular_price, min_order_quantity,
				available_stock, reserved_stock, stock_tracking_mode,
				image_url, sort_order, is_active, created_at, updated_at, deleted_at
			) VALUES (
				$1, $2, $3, $4, NULLIF($5, ''),
				$6, $7, $8,
				$9, $10, $11,
				NULLIF($12, ''), $13, $14, $15, $16, NULL
			)
			ON CONFLICT (id) DO UPDATE SET
				variation_name = EXCLUDED.variation_name,
				attributes = EXCLUDED.attributes,
				sku = EXCLUDED.sku,
				unit_price = EXCLUDED.unit_price,
				regular_price = EXCLUDED.regular_price,
				min_order_quantity = EXCLUDED.min_order_quantity,
				available_stock = EXCLUDED.available_stock,
				stock_tracking_mode = EXCLUDED.stock_tracking_mode,
				image_url = EXCLUDED.image_url,
				sort_order = EXCLUDED.sort_order,
				is_active = EXCLUDED.is_active,
				updated_at = EXCLUDED.updated_at,
				deleted_at = NULL
		`
		if _, err := r.q().ExecContext(ctx, query,
			v.ID, listingID, strings.TrimSpace(v.VariationName), attrs, strings.TrimSpace(v.SKU),
			v.UnitPrice, v.RegularPrice, v.MinOrderQuantity,
			v.AvailableStock, v.ReservedStock, v.StockTrackingMode,
			strings.TrimSpace(v.ImageURL), v.SortOrder, v.IsActive, now, now,
		); err != nil {
			return nil, fmt.Errorf("failed to upsert variation %q: %w", v.VariationName, err)
		}
	}

	// Soft-delete any previously existing variations removed by the vendor
	if len(keepIDs) == 0 {
		_, err := r.q().ExecContext(ctx,
			`UPDATE public.listing_variations SET deleted_at = $2, is_active = FALSE, updated_at = $2 WHERE listing_id = $1 AND deleted_at IS NULL`,
			listingID, now,
		)
		if err != nil {
			return nil, err
		}
	} else {
		_, err := r.q().ExecContext(ctx,
			`UPDATE public.listing_variations SET deleted_at = $2, is_active = FALSE, updated_at = $2 WHERE listing_id = $1 AND deleted_at IS NULL AND NOT (id::text = ANY($3))`,
			listingID, now, pq.Array(keepIDs),
		)
		if err != nil {
			return nil, err
		}
	}

	return r.ListVariationsForListing(ctx, listingID)
}

func (r *pgPackageRepo) ListVariationsForListing(ctx context.Context, listingID uuid.UUID) ([]*models.ListingVariation, error) {
	query := `
		SELECT id, listing_id, variation_name, COALESCE(attributes, '{}'::jsonb), COALESCE(sku, ''),
		       unit_price, regular_price, min_order_quantity,
		       available_stock, reserved_stock, COALESCE(stock_tracking_mode, 'tracked'),
		       COALESCE(image_url, ''), sort_order, is_active, created_at, updated_at
		FROM public.listing_variations
		WHERE listing_id = $1 AND deleted_at IS NULL
		ORDER BY sort_order ASC, created_at ASC
	`
	rows, err := r.q().QueryContext(ctx, query, listingID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var list []*models.ListingVariation
	for rows.Next() {
		v := &models.ListingVariation{}
		if err := rows.Scan(
			&v.ID, &v.ListingID, &v.VariationName, &v.Attributes, &v.SKU,
			&v.UnitPrice, &v.RegularPrice, &v.MinOrderQuantity,
			&v.AvailableStock, &v.ReservedStock, &v.StockTrackingMode,
			&v.ImageURL, &v.SortOrder, &v.IsActive, &v.CreatedAt, &v.UpdatedAt,
		); err != nil {
			return nil, err
		}
		list = append(list, v)
	}
	return list, rows.Err()
}

func (r *pgPackageRepo) ListVariationsForListings(ctx context.Context, listingIDs []uuid.UUID) (map[uuid.UUID][]*models.ListingVariation, error) {
	res := make(map[uuid.UUID][]*models.ListingVariation)
	if len(listingIDs) == 0 {
		return res, nil
	}
	idStrs := make([]string, 0, len(listingIDs))
	for _, id := range listingIDs {
		idStrs = append(idStrs, id.String())
	}
	query := `
		SELECT id, listing_id, variation_name, COALESCE(attributes, '{}'::jsonb), COALESCE(sku, ''),
		       unit_price, regular_price, min_order_quantity,
		       available_stock, reserved_stock, COALESCE(stock_tracking_mode, 'tracked'),
		       COALESCE(image_url, ''), sort_order, is_active, created_at, updated_at
		FROM public.listing_variations
		WHERE listing_id::text = ANY($1) AND deleted_at IS NULL AND is_active = TRUE
		ORDER BY sort_order ASC, created_at ASC
	`
	rows, err := r.q().QueryContext(ctx, query, pq.Array(idStrs))
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	for rows.Next() {
		v := &models.ListingVariation{}
		if err := rows.Scan(
			&v.ID, &v.ListingID, &v.VariationName, &v.Attributes, &v.SKU,
			&v.UnitPrice, &v.RegularPrice, &v.MinOrderQuantity,
			&v.AvailableStock, &v.ReservedStock, &v.StockTrackingMode,
			&v.ImageURL, &v.SortOrder, &v.IsActive, &v.CreatedAt, &v.UpdatedAt,
		); err != nil {
			return nil, err
		}
		res[v.ListingID] = append(res[v.ListingID], v)
	}
	return res, rows.Err()
}

func (r *pgPackageRepo) GetListingVariation(ctx context.Context, variationID uuid.UUID) (*models.ListingVariation, error) {
	query := `
		SELECT id, listing_id, variation_name, COALESCE(attributes, '{}'::jsonb), COALESCE(sku, ''),
		       unit_price, regular_price, min_order_quantity,
		       available_stock, reserved_stock, COALESCE(stock_tracking_mode, 'tracked'),
		       COALESCE(image_url, ''), sort_order, is_active, created_at, updated_at
		FROM public.listing_variations
		WHERE id = $1 AND deleted_at IS NULL
	`
	v := &models.ListingVariation{}
	err := r.q().QueryRowContext(ctx, query, variationID).Scan(
		&v.ID, &v.ListingID, &v.VariationName, &v.Attributes, &v.SKU,
		&v.UnitPrice, &v.RegularPrice, &v.MinOrderQuantity,
		&v.AvailableStock, &v.ReservedStock, &v.StockTrackingMode,
		&v.ImageURL, &v.SortOrder, &v.IsActive, &v.CreatedAt, &v.UpdatedAt,
	)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	return v, nil
}

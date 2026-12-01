-- Migration: 20261124140000_dynamic_provision_modes_and_customer_responsibilities.sql
-- Description: Add provision modes (Vendor Provided vs Customer Arranged) and applies_to condition for dynamic requirement fields.

DO $$
BEGIN
    -- 1. Service Components configuration columns
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.columns 
        WHERE table_schema = 'public' AND table_name = 'service_components' AND column_name = 'can_vendor_provide'
    ) THEN
        ALTER TABLE public.service_components
            ADD COLUMN can_vendor_provide BOOLEAN NOT NULL DEFAULT TRUE,
            ADD COLUMN can_customer_arrange BOOLEAN NOT NULL DEFAULT TRUE,
            ADD COLUMN allow_exclusion BOOLEAN NOT NULL DEFAULT TRUE,
            ADD COLUMN customer_arrangement_mode VARCHAR(32) NOT NULL DEFAULT 'REQUIRED';
    END IF;

    -- 2. Component Requirement Fields: applies_to column
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.columns 
        WHERE table_schema = 'public' AND table_name = 'component_requirement_fields' AND column_name = 'applies_to'
    ) THEN
        ALTER TABLE public.component_requirement_fields
            ADD COLUMN applies_to VARCHAR(32) NOT NULL DEFAULT 'ALWAYS';
    END IF;

    -- 3. Vendor Listing Components: provision_mode column
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.columns 
        WHERE table_schema = 'public' AND table_name = 'vendor_listing_components' AND column_name = 'provision_mode'
    ) THEN
        ALTER TABLE public.vendor_listing_components
            ADD COLUMN provision_mode VARCHAR(32) NOT NULL DEFAULT 'VENDOR_PROVIDED';
    END IF;

    -- 4. Order Selected Components: provision_mode column
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.columns 
        WHERE table_schema = 'public' AND table_name = 'order_selected_components' AND column_name = 'provision_mode'
    ) THEN
        ALTER TABLE public.order_selected_components
            ADD COLUMN provision_mode VARCHAR(32) NOT NULL DEFAULT 'VENDOR_PROVIDED';
    END IF;

    -- 5. Update existing Transportation & Unloading requirement fields to WHEN_VENDOR_PROVIDES
    UPDATE public.component_requirement_fields
    SET applies_to = 'WHEN_VENDOR_PROVIDES'
    WHERE field_key IN ('delivery_address', 'site_access_notes', 'floor_level', 'unloading_labor_help');

    -- 6. Seed Transportation Customer-Arrangement Fields (Driver Name, Phone, Vehicle No)
    -- Transportation ID: '11111111-1111-1111-1111-111111111102'
    INSERT INTO public.component_requirement_fields (
        component_id, field_key, field_label, field_type, is_required, options, sort_order, applies_to
    ) VALUES
        ('11111111-1111-1111-1111-111111111102', 'driver_name', 'Driver Full Name', 'text', true, '[]'::jsonb, 10, 'WHEN_CUSTOMER_ARRANGES'),
        ('11111111-1111-1111-1111-111111111102', 'driver_phone', 'Driver Mobile Number', 'text', true, '[]'::jsonb, 11, 'WHEN_CUSTOMER_ARRANGES'),
        ('11111111-1111-1111-1111-111111111102', 'vehicle_number', 'Vehicle / Truck Registration No.', 'text', true, '[]'::jsonb, 12, 'WHEN_CUSTOMER_ARRANGES'),
        ('11111111-1111-1111-1111-111111111102', 'pickup_time', 'Estimated Pickup Time at Yard', 'text', false, '[]'::jsonb, 13, 'WHEN_CUSTOMER_ARRANGES')
    ON CONFLICT (component_id, field_key) DO UPDATE SET
        field_label = EXCLUDED.field_label,
        field_type = EXCLUDED.field_type,
        is_required = EXCLUDED.is_required,
        applies_to = EXCLUDED.applies_to,
        sort_order = EXCLUDED.sort_order;

    -- 7. Seed Unloading Customer-Arrangement Fields (Customer Labor Lead)
    -- Unloading ID: '11111111-1111-1111-1111-111111111104'
    INSERT INTO public.component_requirement_fields (
        component_id, field_key, field_label, field_type, is_required, options, sort_order, applies_to
    ) VALUES
        ('11111111-1111-1111-1111-111111111104', 'customer_labor_lead', 'Your On-site Labor Lead / Contact', 'text', false, '[]'::jsonb, 10, 'WHEN_CUSTOMER_ARRANGES'),
        ('11111111-1111-1111-1111-111111111104', 'equipment_available', 'Unloading Equipment (e.g. Crane / Forklift / Handcart)', 'text', false, '[]'::jsonb, 11, 'WHEN_CUSTOMER_ARRANGES')
    ON CONFLICT (component_id, field_key) DO UPDATE SET
        field_label = EXCLUDED.field_label,
        field_type = EXCLUDED.field_type,
        is_required = EXCLUDED.is_required,
        applies_to = EXCLUDED.applies_to,
        sort_order = EXCLUDED.sort_order;

END $$;

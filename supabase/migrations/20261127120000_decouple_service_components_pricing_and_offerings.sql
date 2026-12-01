-- =============================================================================
-- Migration: 20261127120000_decouple_service_components_pricing_and_offerings.sql
-- Description: Additive schema for independent Admin Pricing Policy & Vendor Offerings,
--              with deterministic backfill for existing listings.
-- =============================================================================

-- 1. Extend service_component_mappings with Admin Pricing Policy
ALTER TABLE public.service_component_mappings
    ADD COLUMN IF NOT EXISTS is_chargeable BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS price_control VARCHAR(32) NOT NULL DEFAULT 'VENDOR_CONFIGURED'
        CHECK (price_control IN ('ADMIN_FIXED', 'VENDOR_CONFIGURED', 'FREE')),
    ADD COLUMN IF NOT EXISTS admin_fixed_price NUMERIC(10, 2) DEFAULT 0.00,
    ADD COLUMN IF NOT EXISTS permitted_pricing_types JSONB NOT NULL DEFAULT '["fixed_flat", "unit_multiplier", "distance_matrix"]'::jsonb,
    ADD COLUMN IF NOT EXISTS allow_vendor_inclusion BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS allow_vendor_optional BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS allow_customer_arranged BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS allow_exclusion BOOLEAN NOT NULL DEFAULT TRUE;

-- 2. Extend vendor_listing_components with explicit offering_mode
ALTER TABLE public.vendor_listing_components
    ADD COLUMN IF NOT EXISTS offering_mode VARCHAR(32) NOT NULL DEFAULT 'OPTIONAL_ADDON'
        CHECK (offering_mode IN ('INCLUDED_IN_BASE', 'OPTIONAL_ADDON', 'CUSTOMER_ARRANGED', 'NOT_OFFERED'));

-- 3. Deterministic Backfill for the 4 Active Existing Listings (guarded by FK existence)
DO $$
DECLARE
    v_material_id UUID := '11111111-1111-1111-1111-111111111101';
    v_transport_id UUID := '11111111-1111-1111-1111-111111111102';
    v_loading_id UUID   := '11111111-1111-1111-1111-111111111103';
    v_unloading_id UUID := '11111111-1111-1111-1111-111111111104';
BEGIN
    INSERT INTO public.vendor_listing_components (
        listing_id, component_id, offering_mode, is_enabled, provision_mode, pricing_config, service_radius_km
    )
    SELECT v.listing_id, v.component_id, v.offering_mode, v.is_enabled, v.provision_mode, v.pricing_config, v.service_radius_km
    FROM (
        VALUES
            -- Listing 1: "material+loading+transporting"
            ('040e7f07-0d93-4d31-9992-ddbc6f46e47b'::uuid, v_material_id,  'INCLUDED_IN_BASE',  TRUE,  'VENDOR_PROVIDED',   '{"base_fee": 0}'::jsonb,                    0.0::numeric),
            ('040e7f07-0d93-4d31-9992-ddbc6f46e47b'::uuid, v_transport_id, 'INCLUDED_IN_BASE',  TRUE,  'VENDOR_PROVIDED',   '{"base_fee": 0, "per_km_rate": 0}'::jsonb, 25.0::numeric),
            ('040e7f07-0d93-4d31-9992-ddbc6f46e47b'::uuid, v_loading_id,   'INCLUDED_IN_BASE',  TRUE,  'VENDOR_PROVIDED',   '{"base_fee": 0}'::jsonb,                    0.0::numeric),
            ('040e7f07-0d93-4d31-9992-ddbc6f46e47b'::uuid, v_unloading_id, 'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),

            -- Listing 2: "black clay bricks"
            ('ac5790d7-ba0e-42b8-85fc-63a1871b4c54'::uuid, v_material_id,  'INCLUDED_IN_BASE',  TRUE,  'VENDOR_PROVIDED',   '{"base_fee": 0}'::jsonb,                    0.0::numeric),
            ('ac5790d7-ba0e-42b8-85fc-63a1871b4c54'::uuid, v_transport_id, 'INCLUDED_IN_BASE',  TRUE,  'VENDOR_PROVIDED',   '{"base_fee": 0, "per_km_rate": 0}'::jsonb, 25.0::numeric),
            ('ac5790d7-ba0e-42b8-85fc-63a1871b4c54'::uuid, v_loading_id,   'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),
            ('ac5790d7-ba0e-42b8-85fc-63a1871b4c54'::uuid, v_unloading_id, 'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),

            -- Listing 3: "material"
            ('42d63fa4-a7e7-450b-822d-3ec5f9ad3b65'::uuid, v_material_id,  'INCLUDED_IN_BASE',  TRUE,  'VENDOR_PROVIDED',   '{"base_fee": 0}'::jsonb,                    0.0::numeric),
            ('42d63fa4-a7e7-450b-822d-3ec5f9ad3b65'::uuid, v_transport_id, 'CUSTOMER_ARRANGED', FALSE, 'CUSTOMER_ARRANGED', '{}'::jsonb,                                 0.0::numeric),
            ('42d63fa4-a7e7-450b-822d-3ec5f9ad3b65'::uuid, v_loading_id,   'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),
            ('42d63fa4-a7e7-450b-822d-3ec5f9ad3b65'::uuid, v_unloading_id, 'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),

            -- Listing 4: "materiral"
            ('e4978a9f-b4e0-421d-8c1e-d64b6b9bf802'::uuid, v_material_id,  'INCLUDED_IN_BASE',  TRUE,  'VENDOR_PROVIDED',   '{"base_fee": 0}'::jsonb,                    0.0::numeric),
            ('e4978a9f-b4e0-421d-8c1e-d64b6b9bf802'::uuid, v_transport_id, 'CUSTOMER_ARRANGED', FALSE, 'CUSTOMER_ARRANGED', '{}'::jsonb,                                 0.0::numeric),
            ('e4978a9f-b4e0-421d-8c1e-d64b6b9bf802'::uuid, v_loading_id,   'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),
            ('e4978a9f-b4e0-421d-8c1e-d64b6b9bf802'::uuid, v_unloading_id, 'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),

            -- Listing 5: "red clay bricks"
            ('d7c2ab2a-7e68-42eb-8607-cfd0202bbde3'::uuid, v_material_id,  'INCLUDED_IN_BASE',  TRUE,  'VENDOR_PROVIDED',   '{"base_fee": 0}'::jsonb,                    0.0::numeric),
            ('d7c2ab2a-7e68-42eb-8607-cfd0202bbde3'::uuid, v_transport_id, 'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),
            ('d7c2ab2a-7e68-42eb-8607-cfd0202bbde3'::uuid, v_loading_id,   'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),
            ('d7c2ab2a-7e68-42eb-8607-cfd0202bbde3'::uuid, v_unloading_id, 'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),

            -- Listing 6: "Meterial+tranport"
            ('720087a6-e3ee-4bf5-b774-4b03316de151'::uuid, v_material_id,  'INCLUDED_IN_BASE',  TRUE,  'VENDOR_PROVIDED',   '{"base_fee": 0}'::jsonb,                    0.0::numeric),
            ('720087a6-e3ee-4bf5-b774-4b03316de151'::uuid, v_transport_id, 'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),
            ('720087a6-e3ee-4bf5-b774-4b03316de151'::uuid, v_loading_id,   'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric),
            ('720087a6-e3ee-4bf5-b774-4b03316de151'::uuid, v_unloading_id, 'NOT_OFFERED',       FALSE, 'NOT_APPLICABLE',    '{}'::jsonb,                                 0.0::numeric)
    ) AS v(listing_id, component_id, offering_mode, is_enabled, provision_mode, pricing_config, service_radius_km)
    INNER JOIN public.product_listings pl ON pl.id = v.listing_id
    INNER JOIN public.service_components sc ON sc.id = v.component_id
    ON CONFLICT (listing_id, component_id) DO UPDATE SET
        offering_mode = EXCLUDED.offering_mode,
        is_enabled = EXCLUDED.is_enabled,
        provision_mode = EXCLUDED.provision_mode,
        service_radius_km = EXCLUDED.service_radius_km;
END $$;

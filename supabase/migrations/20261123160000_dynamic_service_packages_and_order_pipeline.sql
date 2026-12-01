-- =============================================================================
-- Migration: 20261123160000_dynamic_service_packages_and_order_pipeline.sql
-- Description: Phase 1 Database Foundations for Dynamic Service Packages,
--              Reusable Service Components, Customer Requirements, Multi-Vendor
--              Orders, Dynamic Stage Pipelines, Multi-Trip Consignments, and
--              Additional Support Request Foundations.
-- =============================================================================

-- 1. Master Orders (Multi-Vendor Checkout Grouping)
CREATE TABLE IF NOT EXISTS public.master_orders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    customer_id UUID NOT NULL REFERENCES public.app_users(id),
    payment_reference TEXT,
    payment_status TEXT NOT NULL DEFAULT 'paid'
        CHECK (payment_status IN ('pending', 'paid', 'failed', 'refunded', 'partially_refunded')),
    grand_total NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

-- 2. Modify public.orders to support Multi-Vendor, Snapshots and Fulfillment Type
ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS master_order_id UUID REFERENCES public.master_orders(id),
    ADD COLUMN IF NOT EXISTS configuration_snapshot JSONB NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS fulfillment_type TEXT NOT NULL DEFAULT 'standard';

CREATE INDEX IF NOT EXISTS idx_orders_master_order_id ON public.orders(master_order_id);

-- 3. Master Reusable Service Components (Admin Managed)
CREATE TABLE IF NOT EXISTS public.service_components (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    component_key VARCHAR(64) UNIQUE NOT NULL,
    display_name VARCHAR(128) NOT NULL,
    description TEXT,
    icon_name VARCHAR(64),
    pricing_type VARCHAR(32) NOT NULL DEFAULT 'unit_multiplier'
        CHECK (pricing_type IN ('unit_multiplier', 'fixed_flat', 'distance_matrix', 'tiered_slab', 'custom_quote')),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    requires_approval BOOLEAN NOT NULL DEFAULT FALSE,
    sort_order INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_service_components_key ON public.service_components(component_key);
CREATE INDEX IF NOT EXISTS idx_service_components_active ON public.service_components(is_active);

-- 4. Scoping Components to Main Services (service_categories)
CREATE TABLE IF NOT EXISTS public.service_component_mappings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    main_service_id UUID NOT NULL REFERENCES public.service_categories(id) ON DELETE CASCADE,
    component_id UUID NOT NULL REFERENCES public.service_components(id) ON DELETE CASCADE,
    is_mandatory BOOLEAN NOT NULL DEFAULT FALSE,
    is_default_selected BOOLEAN NOT NULL DEFAULT FALSE,
    dependency_rules JSONB NOT NULL DEFAULT '{}'::jsonb,
    min_quantity NUMERIC(10, 2),
    max_quantity NUMERIC(10, 2),
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    UNIQUE(main_service_id, component_id)
);

CREATE INDEX IF NOT EXISTS idx_component_mappings_service ON public.service_component_mappings(main_service_id);
CREATE INDEX IF NOT EXISTS idx_component_mappings_component ON public.service_component_mappings(component_id);

-- 5. Dynamic Customer Requirement Questions per Component
CREATE TABLE IF NOT EXISTS public.component_requirement_fields (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    component_id UUID NOT NULL REFERENCES public.service_components(id) ON DELETE CASCADE,
    field_key VARCHAR(64) NOT NULL,
    field_label VARCHAR(128) NOT NULL,
    field_type VARCHAR(32) NOT NULL
        CHECK (field_type IN ('text', 'number', 'select', 'location', 'image', 'boolean')),
    is_required BOOLEAN NOT NULL DEFAULT FALSE,
    options JSONB NOT NULL DEFAULT '[]'::jsonb,
    validation_rules JSONB NOT NULL DEFAULT '{}'::jsonb,
    sort_order INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    UNIQUE(component_id, field_key)
);

CREATE INDEX IF NOT EXISTS idx_requirement_fields_component ON public.component_requirement_fields(component_id);

-- 6. Vendor Listing Component Offerings
CREATE TABLE IF NOT EXISTS public.vendor_listing_components (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    listing_id UUID NOT NULL REFERENCES public.product_listings(id) ON DELETE CASCADE,
    component_id UUID NOT NULL REFERENCES public.service_components(id) ON DELETE CASCADE,
    is_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    pricing_config JSONB NOT NULL DEFAULT '{}'::jsonb,
    service_radius_km NUMERIC(10, 2),
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    UNIQUE(listing_id, component_id)
);

CREATE INDEX IF NOT EXISTS idx_vendor_listing_components_listing ON public.vendor_listing_components(listing_id);
CREATE INDEX IF NOT EXISTS idx_vendor_listing_components_component ON public.vendor_listing_components(component_id);

-- 7. Customer Order Selected Components & Filled Inputs
CREATE TABLE IF NOT EXISTS public.order_selected_components (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
    component_id UUID NOT NULL REFERENCES public.service_components(id),
    component_key VARCHAR(64) NOT NULL,
    unit_price NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    total_price NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    customer_inputs JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_order_selected_components_order ON public.order_selected_components(order_id);

-- 8. Dynamically Instantiated Order Stages
CREATE TABLE IF NOT EXISTS public.order_stage_instances (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
    stage_key VARCHAR(64) NOT NULL,
    stage_name VARCHAR(128) NOT NULL,
    sequence_order INT NOT NULL,
    status VARCHAR(32) NOT NULL DEFAULT 'PENDING'
        CHECK (status IN ('PENDING', 'ACTIVE', 'COMPLETED', 'SKIPPED')),
    assigned_role VARCHAR(32) NOT NULL
        CHECK (assigned_role IN ('VENDOR', 'DRIVER', 'CUSTOMER', 'ADMIN')),
    completed_at TIMESTAMPTZ,
    completed_by UUID REFERENCES public.app_users(id),
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    UNIQUE(order_id, sequence_order)
);

CREATE INDEX IF NOT EXISTS idx_order_stage_instances_order ON public.order_stage_instances(order_id);
CREATE INDEX IF NOT EXISTS idx_order_stage_instances_status ON public.order_stage_instances(status);

-- 9. Multiple Delivery Trips / Consignments
CREATE TABLE IF NOT EXISTS public.order_fulfillment_trips (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
    trip_number INT NOT NULL,
    dispatched_quantity NUMERIC(10, 2) NOT NULL DEFAULT 0.00,
    driver_id UUID REFERENCES public.app_users(id),
    driver_name VARCHAR(128),
    driver_phone VARCHAR(32),
    vehicle_registration VARCHAR(64),
    trip_status VARCHAR(32) NOT NULL DEFAULT 'ASSIGNED'
        CHECK (trip_status IN ('ASSIGNED', 'LOADING', 'IN_TRANSIT', 'ARRIVED', 'DELIVERED', 'FAILED')),
    verification_pin_hash VARCHAR(128) NOT NULL,
    proof_photos JSONB NOT NULL DEFAULT '[]'::jsonb,
    departed_at TIMESTAMPTZ,
    delivered_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    UNIQUE(order_id, trip_number)
);

CREATE INDEX IF NOT EXISTS idx_fulfillment_trips_order ON public.order_fulfillment_trips(order_id);
CREATE INDEX IF NOT EXISTS idx_fulfillment_trips_driver ON public.order_fulfillment_trips(driver_id);

-- 10. Additional Support & Emergency Incident Requests (Foundation)
CREATE TABLE IF NOT EXISTS public.order_additional_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
    trip_id UUID REFERENCES public.order_fulfillment_trips(id),
    requested_by UUID NOT NULL REFERENCES public.app_users(id),
    request_type VARCHAR(64) NOT NULL
        CHECK (request_type IN ('BREAKDOWN_ASSISTANCE', 'EXTRA_LABOUR', 'EQUIPMENT_SUPPORT', 'EXTRA_MATERIAL')),
    description TEXT NOT NULL,
    status VARCHAR(32) NOT NULL DEFAULT 'REQUESTED'
        CHECK (status IN ('REQUESTED', 'APPROVED', 'DISPATCHED', 'RESOLVED', 'REJECTED')),
    resolution_mode VARCHAR(32)
        CHECK (resolution_mode IS NULL OR resolution_mode IN ('SELF_RESOLVE', 'PLATFORM_DISPATCH')),
    additional_fee NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    auxiliary_vendor_id UUID REFERENCES public.app_users(id),
    latitude NUMERIC(10, 7),
    longitude NUMERIC(10, 7),
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    resolved_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_additional_requests_order ON public.order_additional_requests(order_id);
CREATE INDEX IF NOT EXISTS idx_additional_requests_trip ON public.order_additional_requests(trip_id);

-- 11. Row Level Security Policies
ALTER TABLE public.master_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.service_components ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.service_component_mappings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.component_requirement_fields ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_listing_components ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_selected_components ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_stage_instances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_fulfillment_trips ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_additional_requests ENABLE ROW LEVEL SECURITY;

-- Allow public read of active service components & mappings
DROP POLICY IF EXISTS "Public read active service components" ON public.service_components;
CREATE POLICY "Public read active service components"
    ON public.service_components FOR SELECT
    USING (is_active = TRUE);

DROP POLICY IF EXISTS "Public read service component mappings" ON public.service_component_mappings;
CREATE POLICY "Public read service component mappings"
    ON public.service_component_mappings FOR SELECT
    USING (TRUE);

DROP POLICY IF EXISTS "Public read requirement fields" ON public.component_requirement_fields;
CREATE POLICY "Public read requirement fields"
    ON public.component_requirement_fields FOR SELECT
    USING (TRUE);

DROP POLICY IF EXISTS "Public read vendor listing components" ON public.vendor_listing_components;
CREATE POLICY "Public read vendor listing components"
    ON public.vendor_listing_components FOR SELECT
    USING (is_enabled = TRUE);

-- Customer access to their master orders
DROP POLICY IF EXISTS "Customers read own master orders" ON public.master_orders;
CREATE POLICY "Customers read own master orders"
    ON public.master_orders FOR SELECT
    USING (auth.uid() = customer_id);

-- Order stakeholders read selected components, stages, trips, additional requests
DROP POLICY IF EXISTS "Order stakeholders read selected components" ON public.order_selected_components;
CREATE POLICY "Order stakeholders read selected components"
    ON public.order_selected_components FOR SELECT
    USING (
        EXISTS (
            SELECT 1 FROM public.orders o
            WHERE o.id = order_selected_components.order_id
            AND (o.customer_id = auth.uid() OR o.vendor_id = auth.uid())
        )
    );

DROP POLICY IF EXISTS "Order stakeholders read stage instances" ON public.order_stage_instances;
CREATE POLICY "Order stakeholders read stage instances"
    ON public.order_stage_instances FOR SELECT
    USING (
        EXISTS (
            SELECT 1 FROM public.orders o
            WHERE o.id = order_stage_instances.order_id
            AND (o.customer_id = auth.uid() OR o.vendor_id = auth.uid())
        )
    );

DROP POLICY IF EXISTS "Order stakeholders read fulfillment trips" ON public.order_fulfillment_trips;
CREATE POLICY "Order stakeholders read fulfillment trips"
    ON public.order_fulfillment_trips FOR SELECT
    USING (
        driver_id = auth.uid() OR
        EXISTS (
            SELECT 1 FROM public.orders o
            WHERE o.id = order_fulfillment_trips.order_id
            AND (o.customer_id = auth.uid() OR o.vendor_id = auth.uid())
        )
    );

DROP POLICY IF EXISTS "Order stakeholders read additional requests" ON public.order_additional_requests;
CREATE POLICY "Order stakeholders read additional requests"
    ON public.order_additional_requests FOR SELECT
    USING (
        requested_by = auth.uid() OR
        auxiliary_vendor_id = auth.uid() OR
        EXISTS (
            SELECT 1 FROM public.orders o
            WHERE o.id = order_additional_requests.order_id
            AND (o.customer_id = auth.uid() OR o.vendor_id = auth.uid())
        )
    );

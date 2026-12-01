-- =============================================================================
-- Migration: 20261119000000_vendor_onboarding_and_bookings.sql
-- Description: Two-Stage Vendor Onboarding, Booking Availability Exclusion
--              Constraints, Append-Only Status History, and Taxonomy Upgrades.
-- =============================================================================

-- Enable btree_gist extension for temporal exclusion constraints
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 1. Pre-Check for Duplicate Vendor Applications
-- (Halts safely with diagnostic error if duplicates exist; modifies zero data)
-- -----------------------------------------------------------------------------
DO $$
DECLARE
    duplicate_service_count INT;
    duplicate_general_count INT;
BEGIN
    SELECT COUNT(*) INTO duplicate_service_count
    FROM (
        SELECT user_id, category_id, COUNT(*)
        FROM public.vendor_applications
        WHERE category_id IS NOT NULL
        GROUP BY user_id, category_id
        HAVING COUNT(*) > 1
    ) duplicates;

    SELECT COUNT(*) INTO duplicate_general_count
    FROM (
        SELECT user_id, COUNT(*)
        FROM public.vendor_applications
        WHERE category_id IS NULL
        GROUP BY user_id
        HAVING COUNT(*) > 1
    ) duplicates;

    IF duplicate_service_count > 0 OR duplicate_general_count > 0 THEN
        RAISE EXCEPTION 'MIGRATION HALTED: Found % duplicate service applications and % duplicate general applications in public.vendor_applications. Preserving all records without automatic modification. Manual reconciliation required before applying unique indexes.', 
            duplicate_service_count, duplicate_general_count;
    END IF;
END $$;

-- 2. Stage 1: Global Vendor Registrations (Draft-Safe Master Profile)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.global_vendor_registrations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL UNIQUE REFERENCES public.app_users(id) ON DELETE RESTRICT,
    legal_name TEXT,
    business_name TEXT,
    business_type TEXT CHECK (business_type IS NULL OR business_type IN ('individual', 'proprietorship', 'partnership', 'pvt_ltd', 'llp', 'other')),
    business_address JSONB NOT NULL DEFAULT '{}'::jsonb,
    operating_locations TEXT[] NOT NULL DEFAULT '{}',
    contact_phone TEXT,
    contact_email TEXT,
    pan_number TEXT,
    gst_number TEXT,
    aadhaar_last4 TEXT,
    documents JSONB NOT NULL DEFAULT '[]'::jsonb,
    status TEXT NOT NULL DEFAULT 'draft'
        CHECK (status IN ('draft', 'legacy_pending_review', 'submitted', 'under_review', 'additional_info_required', 'approved', 'rejected', 'suspended')),
    rejection_reason TEXT,
    review_notes TEXT,
    reviewed_by UUID REFERENCES public.admin_users(id) ON DELETE RESTRICT,
    reviewed_at TIMESTAMPTZ,
    submitted_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    CONSTRAINT chk_global_vendor_submission_completeness CHECK (
        status IN ('draft', 'legacy_pending_review') OR (
            legal_name IS NOT NULL AND BTRIM(legal_name) <> '' AND
            business_name IS NOT NULL AND BTRIM(business_name) <> '' AND
            business_type IS NOT NULL AND
            contact_phone IS NOT NULL AND BTRIM(contact_phone) <> '' AND
            business_address <> '{}'::jsonb AND
            cardinality(operating_locations) > 0 AND
            documents <> '[]'::jsonb
        )
    )
);

CREATE INDEX IF NOT EXISTS idx_global_vendor_reg_status 
    ON public.global_vendor_registrations (status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_global_vendor_reg_user 
    ON public.global_vendor_registrations (user_id);

-- 3. Stage 2: Upgrade Vendor Applications (Service Qualifications)
-- -----------------------------------------------------------------------------
ALTER TABLE public.vendor_applications
    ADD COLUMN IF NOT EXISTS global_registration_id UUID REFERENCES public.global_vendor_registrations(id) ON DELETE RESTRICT,
    ADD COLUMN IF NOT EXISTS form_version INT NOT NULL DEFAULT 1;

-- Partial unique indexes on vendor applications (category_id NOT NULL vs NULL)
CREATE UNIQUE INDEX IF NOT EXISTS uq_vendor_service_application 
    ON public.vendor_applications (user_id, category_id) 
    WHERE category_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_vendor_general_application 
    ON public.vendor_applications (user_id) 
    WHERE category_id IS NULL;

-- 4. Safe Backfill for Legacy General Vendor Applications
-- (Preserves genuine data, assigns legacy_pending_review, never auto-approved)
-- -----------------------------------------------------------------------------
DO $$
BEGIN
    INSERT INTO public.global_vendor_registrations (
        user_id,
        legal_name,
        business_name,
        business_type,
        business_address,
        operating_locations,
        contact_phone,
        contact_email,
        documents,
        status,
        review_notes,
        created_at,
        updated_at
    )
    SELECT 
        va.user_id,
        NULLIF(TRIM(u.full_name), ''),
        va.business_name,
        va.business_type,
        CASE 
            WHEN va.submitted_data IS NOT NULL AND va.submitted_data ? 'address' 
            THEN va.submitted_data->'address' 
            ELSE '{}'::jsonb 
        END,
        '{}'::text[],
        u.phone,
        u.email,
        va.documents,
        'legacy_pending_review', -- Incomplete legacy state; NEVER auto-approved
        'Backfilled from legacy vendor_applications. Requires completion of verified details by vendor before approval.',
        va.created_at,
        NOW()
    FROM public.vendor_applications va
    JOIN public.app_users u ON va.user_id = u.id
    WHERE va.category_id IS NULL
    ON CONFLICT (user_id) DO NOTHING;

    -- Link backfilled global registration IDs to vendor_applications
    UPDATE public.vendor_applications va
    SET global_registration_id = gvr.id
    FROM public.global_vendor_registrations gvr
    WHERE va.user_id = gvr.user_id AND va.global_registration_id IS NULL;
END $$;

-- 5. Vendor Category Suggestions (Pre-approval Staging)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_category_suggestions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    application_id UUID NOT NULL REFERENCES public.vendor_applications(id) ON DELETE RESTRICT,
    main_service_id UUID NOT NULL REFERENCES public.service_categories(id) ON DELETE RESTRICT,
    parent_category_id UUID REFERENCES public.service_categories(id) ON DELETE RESTRICT,
    name TEXT NOT NULL,
    slug TEXT NOT NULL,
    description TEXT,
    offering_type TEXT NOT NULL DEFAULT 'container'
        CHECK (offering_type IN ('container', 'product_category', 'bookable_service', 'hybrid')),
    status TEXT NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'approved', 'rejected')),
    admin_notes TEXT,
    promoted_category_id UUID REFERENCES public.service_categories(id) ON DELETE SET NULL,
    reviewed_by UUID REFERENCES public.admin_users(id) ON DELETE RESTRICT,
    reviewed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_cat_suggestions_status 
    ON public.vendor_category_suggestions (status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_cat_suggestions_service 
    ON public.vendor_category_suggestions (main_service_id);

-- 6. Upgrade Service Categories with Booking Rules
-- -----------------------------------------------------------------------------
ALTER TABLE public.service_categories
    ADD COLUMN IF NOT EXISTS booking_rules JSONB NOT NULL 
    DEFAULT '{"requires_date": false, "requires_time_slot": false, "duration_minutes": 0, "location_type": "none"}'::jsonb;

-- 7. Upgrade Product Listings with Service Rules
-- -----------------------------------------------------------------------------
ALTER TABLE public.product_listings
    ADD COLUMN IF NOT EXISTS service_rules JSONB NOT NULL
    DEFAULT '{"duration_minutes": 60, "service_radius_km": 0.0, "available_days": ["monday","tuesday","wednesday","thursday","friday","saturday"]}'::jsonb;

-- 8. Upgrade Master Orders with Type Discriminator
-- -----------------------------------------------------------------------------
ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS order_type TEXT NOT NULL DEFAULT 'product_order'
    CHECK (order_type IN ('product_order', 'service_booking', 'hybrid'));

-- 9. Dedicated Service Bookings Table with PostgreSQL Exclusion Constraint
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.service_bookings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
    customer_id UUID NOT NULL REFERENCES public.app_users(id) ON DELETE RESTRICT,
    vendor_id UUID NOT NULL REFERENCES public.app_users(id) ON DELETE RESTRICT,
    service_date DATE NOT NULL,
    timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
    start_at TIMESTAMPTZ NOT NULL,
    end_at TIMESTAMPTZ NOT NULL,
    duration_minutes INT NOT NULL DEFAULT 60,
    service_address JSONB NOT NULL DEFAULT '{}'::jsonb,
    booking_status TEXT NOT NULL DEFAULT 'requested'
        CHECK (booking_status IN ('requested', 'confirmed', 'rescheduled', 'in_service', 'completed', 'cancelled', 'no_show')),
    reschedule_count INT NOT NULL DEFAULT 0,
    special_instructions TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    CONSTRAINT chk_booking_positive_time CHECK (end_at > start_at),
    CONSTRAINT chk_booking_duration CHECK (
        duration_minutes > 0 AND 
        duration_minutes <= 1440 AND 
        duration_minutes = (EXTRACT(EPOCH FROM (end_at - start_at)) / 60)::INT
    )
);

-- PostgreSQL Exclusion Constraint: Zero Overlapping Bookings for Confirmed / In-Service
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'no_overlapping_vendor_bookings'
    ) THEN
        ALTER TABLE public.service_bookings
        ADD CONSTRAINT no_overlapping_vendor_bookings
        EXCLUDE USING gist (
            vendor_id WITH =,
            tstzrange(start_at, end_at, '[)') WITH &&
        )
        WHERE (booking_status IN ('confirmed', 'in_service'));
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_service_bookings_schedule 
    ON public.service_bookings (vendor_id, service_date, start_at);
CREATE INDEX IF NOT EXISTS idx_service_bookings_customer 
    ON public.service_bookings (customer_id);

-- 10. Append-Only Order & Booking Status Transition History
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.order_status_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
    booking_id UUID REFERENCES public.service_bookings(id) ON DELETE RESTRICT,
    entity_type TEXT NOT NULL CHECK (entity_type IN ('order', 'booking')),
    previous_status TEXT NOT NULL,
    new_status TEXT NOT NULL,
    changed_by_user_id UUID REFERENCES public.app_users(id) ON DELETE RESTRICT,
    changed_by_admin_id UUID REFERENCES public.admin_users(id) ON DELETE RESTRICT,
    actor_type TEXT NOT NULL CHECK (actor_type IN ('customer', 'vendor', 'admin', 'system')),
    reason TEXT,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_order_status_history_order 
    ON public.order_status_history (order_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_order_status_history_booking 
    ON public.order_status_history (booking_id, created_at DESC);

-- Trigger to guarantee append-only immutability for UPDATE and DELETE
CREATE OR REPLACE FUNCTION public.prevent_status_history_tampering()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION 'order_status_history is strictly append-only. UPDATE and DELETE operations are prohibited.';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_protect_order_status_history ON public.order_status_history;
CREATE TRIGGER trg_protect_order_status_history
BEFORE UPDATE OR DELETE ON public.order_status_history
FOR EACH ROW
EXECUTE FUNCTION public.prevent_status_history_tampering();

-- Trigger to guarantee TRUNCATE protection
CREATE OR REPLACE FUNCTION public.prevent_status_history_truncate()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION 'order_status_history is strictly append-only. TRUNCATE operations are prohibited.';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_prevent_truncate_status_history ON public.order_status_history;
CREATE TRIGGER trg_prevent_truncate_status_history
BEFORE TRUNCATE ON public.order_status_history
FOR EACH STATEMENT
EXECUTE FUNCTION public.prevent_status_history_truncate();

-- Database Permission Revocation for defense-in-depth:
-- Disallow client-facing roles from writing directly to order_status_history
REVOKE ALL ON public.order_status_history FROM PUBLIC;
REVOKE ALL ON public.order_status_history FROM anon;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.order_status_history FROM authenticated;
GRANT SELECT ON public.order_status_history TO authenticated;

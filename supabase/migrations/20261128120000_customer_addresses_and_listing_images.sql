-- =============================================================================
-- Migration: 20261128120000_customer_addresses_and_listing_images.sql
-- Description: Creates customer_addresses table, adds images array and deleted_at
--              to product_listings, and adds deleted_at to service_components.
-- =============================================================================

-- 1. Customer Saved Delivery Addresses Table
CREATE TABLE IF NOT EXISTS public.customer_addresses (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.app_users(id) ON DELETE CASCADE,
    label VARCHAR(32) NOT NULL DEFAULT 'Home',
    full_address TEXT NOT NULL,
    landmark TEXT,
    city VARCHAR(64) NOT NULL DEFAULT 'Hyderabad',
    postal_code VARCHAR(16) NOT NULL,
    latitude NUMERIC(10, 7),
    longitude NUMERIC(10, 7),
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_customer_addresses_user ON public.customer_addresses(user_id);
CREATE INDEX IF NOT EXISTS idx_customer_addresses_default ON public.customer_addresses(user_id, is_default) WHERE is_default = TRUE;

ALTER TABLE public.customer_addresses ENABLE ROW LEVEL SECURITY;

-- 2. Add Images Array and Soft-Delete to Product Listings
ALTER TABLE public.product_listings
    ADD COLUMN IF NOT EXISTS images TEXT[] NOT NULL DEFAULT '{}',
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_product_listings_deleted ON public.product_listings(deleted_at) WHERE deleted_at IS NULL;

-- 3. Add Soft-Delete Archival Support to Service Components
ALTER TABLE public.service_components
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_service_components_deleted ON public.service_components(deleted_at) WHERE deleted_at IS NULL;

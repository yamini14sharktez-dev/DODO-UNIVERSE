-- =============================================================================
-- Migration: Simplified Offering Types, Comprehensive Pricing & Vendor Price Change Requests
-- Date: 2026-11-21
-- Description:
--   1. Updates category_type on service_categories to support 5 simple offering types:
--      'category_only', 'direct_order', 'direct_enquiry', 'appointment_booking', 'product_installation'
--      along with backwards compatibility for legacy codes ('container', 'product_category', 'bookable_service', 'hybrid').
--   2. Adds comprehensive pricing fields to product_listings:
--      regular_price, discount_type, discount_value, final_price, max_order_quantity, min_order_value, available_stock.
--   3. Creates listing_update_requests table for vendor price changes and listing updates
--      preserving old values, proposed values, and approval history.
--   4. Upgrades admin_notifications with reference_type, reference_id, and is_read flags.
-- =============================================================================

-- 1. Upgrade service_categories classification type check
ALTER TABLE public.service_categories
    DROP CONSTRAINT IF EXISTS service_categories_category_type_check;

ALTER TABLE public.service_categories
    ADD CONSTRAINT service_categories_category_type_check
    CHECK (category_type IN (
        'category_only',
        'direct_order',
        'direct_enquiry',
        'appointment_booking',
        'product_installation',
        'container',
        'product_category',
        'bookable_service',
        'hybrid'
    ));

-- 2. Upgrade product_listings table
ALTER TABLE public.product_listings
    ADD COLUMN IF NOT EXISTS regular_price NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    ADD COLUMN IF NOT EXISTS discount_type TEXT NOT NULL DEFAULT 'none',
    ADD COLUMN IF NOT EXISTS discount_value NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    ADD COLUMN IF NOT EXISTS final_price NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    ADD COLUMN IF NOT EXISTS max_order_quantity NUMERIC(10, 2),
    ADD COLUMN IF NOT EXISTS min_order_value NUMERIC(12, 2),
    ADD COLUMN IF NOT EXISTS available_stock NUMERIC(10, 2);

-- Update listing_type check constraint
ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS product_listings_listing_type_check;

ALTER TABLE public.product_listings
    ADD CONSTRAINT product_listings_listing_type_check
    CHECK (listing_type IN (
        'direct_order',
        'direct_enquiry',
        'appointment_booking',
        'product_installation',
        'product_only',
        'bookable_service',
        'product_transportation',
        'custom_quote'
    ));

-- Update discount_type check constraint
ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS product_listings_discount_type_check;

ALTER TABLE public.product_listings
    ADD CONSTRAINT product_listings_discount_type_check
    CHECK (discount_type IN ('none', 'percentage', 'fixed'));

-- Backfill existing listings so regular_price and final_price match unit_price
UPDATE public.product_listings
SET regular_price = unit_price,
    final_price = unit_price
WHERE regular_price = 0.00 AND unit_price > 0.00;

-- 3. Dedicated Listing / Price Change Requests Table
CREATE TABLE IF NOT EXISTS public.listing_update_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    listing_id UUID NOT NULL REFERENCES public.product_listings(id) ON DELETE CASCADE,
    vendor_id UUID NOT NULL REFERENCES public.app_users(id) ON DELETE CASCADE,
    request_type TEXT NOT NULL DEFAULT 'price_change'
        CHECK (request_type IN ('price_change', 'details_update', 'full_update')),
    old_values JSONB NOT NULL DEFAULT '{}'::jsonb,
    proposed_values JSONB NOT NULL DEFAULT '{}'::jsonb,
    status TEXT NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'approved', 'rejected')),
    admin_notes TEXT,
    reviewed_by UUID REFERENCES public.admin_users(id) ON DELETE SET NULL,
    reviewed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_listing_update_req_status 
    ON public.listing_update_requests (status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_listing_update_req_listing 
    ON public.listing_update_requests (listing_id);
CREATE INDEX IF NOT EXISTS idx_listing_update_req_vendor 
    ON public.listing_update_requests (vendor_id);

-- 4. Upgrade admin_notifications with reference fields and read status
ALTER TABLE public.admin_notifications
    ADD COLUMN IF NOT EXISTS reference_type TEXT,
    ADD COLUMN IF NOT EXISTS reference_id UUID,
    ADD COLUMN IF NOT EXISTS is_read BOOLEAN NOT NULL DEFAULT FALSE;

CREATE INDEX IF NOT EXISTS idx_admin_notifications_read 
    ON public.admin_notifications (is_read, created_at DESC);

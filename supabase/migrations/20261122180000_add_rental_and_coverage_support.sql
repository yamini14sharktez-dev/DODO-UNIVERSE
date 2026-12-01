-- =============================================================================
-- Migration: 20261122180000_add_rental_and_coverage_support.sql
-- Description:
--   1. Adds 'rental' offering type to service_categories.
--   2. Adds 'rental' listing_type to product_listings.
--   3. Upgrades listing_update_requests to allow nullable listing_id for
--      address and coverage radius change requests.
-- =============================================================================

-- 1. Upgrade service_categories category_type check constraint
ALTER TABLE public.service_categories
    DROP CONSTRAINT IF EXISTS service_categories_category_type_check;

ALTER TABLE public.service_categories
    ADD CONSTRAINT service_categories_category_type_check
    CHECK (category_type IN (
        'category_only',
        'direct_order',
        'direct_enquiry',
        'appointment_booking',
        'rental',
        'product_installation',
        'container',
        'product_category',
        'bookable_service',
        'hybrid'
    ));

-- 2. Upgrade product_listings listing_type check constraint
ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS product_listings_listing_type_check;

ALTER TABLE public.product_listings
    ADD CONSTRAINT product_listings_listing_type_check
    CHECK (listing_type IN (
        'direct_order',
        'direct_enquiry',
        'appointment_booking',
        'rental',
        'product_installation',
        'product_only',
        'bookable_service',
        'product_transportation',
        'custom_quote'
    ));

-- 3. Upgrade listing_update_requests to support address & coverage changes
ALTER TABLE public.listing_update_requests
    ALTER COLUMN listing_id DROP NOT NULL;

ALTER TABLE public.listing_update_requests
    DROP CONSTRAINT IF EXISTS listing_update_requests_request_type_check;

ALTER TABLE public.listing_update_requests
    ADD CONSTRAINT listing_update_requests_request_type_check
    CHECK (request_type IN (
        'price_change',
        'details_update',
        'full_update',
        'coverage_radius_change',
        'address_change'
    ));

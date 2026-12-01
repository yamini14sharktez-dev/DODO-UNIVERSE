-- =============================================================================
-- Migration: 20261130235900_listing_approval_and_permitted_types.sql
-- Description:
--   1. Adds permitted_listing_types (JSONB array) to public.service_categories
--      with an explicit backward-compatible mapping from category_type.
--      category_type remains the catalogue node's role/type; permitted_listing_types
--      defines which listing types vendors may create under that node.
--   2. Expands product_listings_approval_status_check to support 'draft' and
--      'changes_requested', and adds review_notes for Admin moderation feedback.
-- =============================================================================

-- 1. Add permitted_listing_types to service_categories
ALTER TABLE public.service_categories
    ADD COLUMN IF NOT EXISTS permitted_listing_types JSONB NOT NULL DEFAULT '[]'::jsonb;

-- Explicit backward-compatible backfill for existing records where permitted_listing_types is empty
UPDATE public.service_categories
SET permitted_listing_types = CASE category_type
    WHEN 'container'            THEN '[]'::jsonb
    WHEN 'category_only'        THEN '[]'::jsonb
    WHEN 'bookable_service'     THEN '["appointment_booking"]'::jsonb
    WHEN 'appointment_booking'  THEN '["appointment_booking"]'::jsonb
    WHEN 'direct_enquiry'       THEN '["direct_enquiry"]'::jsonb
    WHEN 'rental'               THEN '["rental"]'::jsonb
    WHEN 'product_installation' THEN '["product_installation"]'::jsonb
    WHEN 'hybrid'               THEN '["product_installation", "direct_order", "appointment_booking"]'::jsonb
    WHEN 'direct_order'         THEN '["direct_order"]'::jsonb
    WHEN 'product_category'     THEN '["direct_order"]'::jsonb
    ELSE '[]'::jsonb
END
WHERE permitted_listing_types = '[]'::jsonb;

-- 2. Expand product_listings approval_status check constraint & add review_notes
ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS product_listings_approval_status_check;

ALTER TABLE public.product_listings
    ADD CONSTRAINT product_listings_approval_status_check
    CHECK (approval_status IN (
        'draft',
        'pending',
        'approved',
        'rejected',
        'changes_requested',
        'archived',
        'deleted'
    ));

ALTER TABLE public.product_listings
    ADD COLUMN IF NOT EXISTS review_notes TEXT;

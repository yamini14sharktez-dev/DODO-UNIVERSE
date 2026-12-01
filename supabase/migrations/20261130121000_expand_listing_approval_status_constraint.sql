-- =============================================================================
-- Migration: 20261130121000_expand_listing_approval_status_constraint.sql
-- Description: Expands product_listings_approval_status_check constraint to include
--              'archived' and 'deleted' status values so deleting/archiving listings
--              never fails check constraint.
-- =============================================================================

ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS product_listings_approval_status_check;

ALTER TABLE public.product_listings
    ADD CONSTRAINT product_listings_approval_status_check
    CHECK (approval_status IN ('pending', 'approved', 'rejected', 'archived', 'deleted'));

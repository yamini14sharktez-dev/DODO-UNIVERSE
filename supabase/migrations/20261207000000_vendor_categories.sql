-- =============================================================================
-- Migration: 20261207000000_vendor_categories.sql
-- Description:
--   1. Creates vendor-owned category hierarchy table (public.vendor_categories)
--      scoped per vendor and approved root Admin Main Service with unlimited nesting.
--   2. Enforces same-vendor + same-Main-Service nesting via composite FK with
--      ON DELETE RESTRICT so deleting a parent category never silently deletes
--      child categories.
--   3. Adds nullable product_listings.vendor_category_id with ON DELETE SET NULL
--      and a DB trigger verifying listing ownership & Main Service consistency,
--      leaving all existing listings and historical orders intact.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.vendor_categories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vendor_id UUID NOT NULL REFERENCES public.app_users(id) ON DELETE CASCADE,
    main_service_id UUID NOT NULL REFERENCES public.service_categories(id) ON DELETE CASCADE,
    parent_id UUID,
    name TEXT NOT NULL CHECK (char_length(btrim(name)) > 0),
    description TEXT,
    sort_order INT NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    CONSTRAINT chk_vendor_categories_not_self_parent
        CHECK (parent_id IS NULL OR parent_id <> id),
    CONSTRAINT uq_vendor_categories_id_vendor_service
        UNIQUE (id, vendor_id, main_service_id),
    CONSTRAINT fk_vendor_categories_parent_same_owner
        FOREIGN KEY (parent_id, vendor_id, main_service_id)
        REFERENCES public.vendor_categories(id, vendor_id, main_service_id)
        ON DELETE RESTRICT
);

-- Prevent duplicate sibling group names under the same vendor, Main Service, and parent group
CREATE UNIQUE INDEX IF NOT EXISTS uq_vendor_categories_sibling_name
    ON public.vendor_categories (
        vendor_id,
        main_service_id,
        COALESCE(parent_id, '00000000-0000-0000-0000-000000000000'::uuid),
        LOWER(btrim(name))
    );

CREATE INDEX IF NOT EXISTS idx_vendor_categories_vendor_service
    ON public.vendor_categories (vendor_id, main_service_id, parent_id, sort_order ASC, name ASC);

CREATE INDEX IF NOT EXISTS idx_vendor_categories_parent
    ON public.vendor_categories (parent_id);

CREATE INDEX IF NOT EXISTS idx_vendor_categories_main_service
    ON public.vendor_categories (main_service_id);

DROP TRIGGER IF EXISTS set_vendor_categories_updated_at ON public.vendor_categories;
CREATE TRIGGER set_vendor_categories_updated_at
    BEFORE UPDATE ON public.vendor_categories
    FOR EACH ROW
    EXECUTE FUNCTION public.update_updated_at_column();

ALTER TABLE public.vendor_categories ENABLE ROW LEVEL SECURITY;

-- Nullable organizational link on product_listings (keeps Admin category_id intact)
ALTER TABLE public.product_listings
    ADD COLUMN IF NOT EXISTS vendor_category_id UUID
    REFERENCES public.vendor_categories(id)
    ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_product_listings_vendor_category
    ON public.product_listings (vendor_id, vendor_category_id)
    WHERE deleted_at IS NULL;

-- Enforce that a listing can only reference a vendor_category owned by the same
-- vendor AND anchored to the same root Admin Main Service as listing.category_id.
CREATE OR REPLACE FUNCTION public.validate_listing_vendor_category()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    vc_vendor_id UUID;
    vc_main_service_id UUID;
    listing_root_service_id UUID;
BEGIN
    IF NEW.vendor_category_id IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT vendor_id, main_service_id
      INTO vc_vendor_id, vc_main_service_id
      FROM public.vendor_categories
     WHERE id = NEW.vendor_category_id;

    IF vc_vendor_id IS NULL THEN
        RAISE EXCEPTION 'referenced vendor category (%) does not exist', NEW.vendor_category_id;
    END IF;

    IF vc_vendor_id <> NEW.vendor_id THEN
        RAISE EXCEPTION 'cannot attach another vendor category (%) to listing owned by %',
            NEW.vendor_category_id, NEW.vendor_id;
    END IF;

    WITH RECURSIVE cat_anc AS (
        SELECT id, parent_id
          FROM public.service_categories
         WHERE id = NEW.category_id
        UNION ALL
        SELECT sc.id, sc.parent_id
          FROM public.service_categories sc
          JOIN cat_anc ca ON sc.id = ca.parent_id
    )
    SELECT id
      INTO listing_root_service_id
      FROM cat_anc
     WHERE parent_id IS NULL
     LIMIT 1;

    IF listing_root_service_id IS NULL OR listing_root_service_id <> vc_main_service_id THEN
        RAISE EXCEPTION 'vendor category main_service_id (%) does not match listing root service (%)',
            vc_main_service_id, listing_root_service_id;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_listing_vendor_category ON public.product_listings;
CREATE TRIGGER trg_validate_listing_vendor_category
    BEFORE INSERT OR UPDATE OF vendor_category_id, vendor_id, category_id
    ON public.product_listings
    FOR EACH ROW
    EXECUTE FUNCTION public.validate_listing_vendor_category();

COMMIT;

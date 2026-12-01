-- =============================================================================
-- Migration: 20261130120000_cascade_category_hierarchy_inactivity.sql
-- Description: Enforces strict parent-child hierarchical inactivity across
--              service_categories and product_listings.
--              1. When a parent category is deactivated, all descendant subcategories
--                 and product listings are automatically deactivated.
--              2. A child category cannot be activated if any ancestor is inactive.
--              3. Performs a one-time retroactive sync on existing categories.
-- =============================================================================

-- 1. Trigger Function to Enforce Cascading Inactivity & Prevent Activating Children of Inactive Parents
CREATE OR REPLACE FUNCTION public.fn_cascade_category_inactivity()
RETURNS TRIGGER AS $$
DECLARE
    inactive_ancestor_count INT;
BEGIN
    -- Case A: Category is being activated (is_active = TRUE)
    IF NEW.is_active = TRUE AND NEW.parent_id IS NOT NULL THEN
        -- Check if any ancestor category is inactive
        WITH RECURSIVE cat_ancestors AS (
            SELECT id, parent_id, is_active FROM public.service_categories WHERE id = NEW.parent_id
            UNION ALL
            SELECT sc.id, sc.parent_id, sc.is_active FROM public.service_categories sc
            JOIN cat_ancestors ca ON sc.id = ca.parent_id
        )
        SELECT COUNT(*) INTO inactive_ancestor_count FROM cat_ancestors WHERE is_active = FALSE;

        IF inactive_ancestor_count > 0 THEN
            RAISE EXCEPTION 'Cannot activate category "%" (id: %): Parent or ancestor category is inactive.', NEW.name, NEW.id;
        END IF;
    END IF;

    -- Case B: Category is being deactivated (is_active = FALSE)
    IF NEW.is_active = FALSE AND (OLD.is_active IS NULL OR OLD.is_active = TRUE) THEN
        -- Recursively deactivate all child/grandchild subcategories
        WITH RECURSIVE cat_descendants AS (
            SELECT id FROM public.service_categories WHERE parent_id = NEW.id
            UNION ALL
            SELECT c.id FROM public.service_categories c
            JOIN cat_descendants cd ON c.parent_id = cd.id
        )
        UPDATE public.service_categories
        SET is_active = FALSE, updated_at = pg_catalog.now()
        WHERE id IN (SELECT id FROM cat_descendants);

        -- Also deactivate all product/service listings under this category and all its descendants
        WITH RECURSIVE all_affected_cats AS (
            SELECT id FROM public.service_categories WHERE id = NEW.id
            UNION ALL
            SELECT c.id FROM public.service_categories c
            JOIN all_affected_cats aac ON c.parent_id = aac.id
        )
        UPDATE public.product_listings
        SET is_active = FALSE, updated_at = pg_catalog.now()
        WHERE category_id IN (SELECT id FROM all_affected_cats);
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- 2. Attach Trigger to service_categories
DROP TRIGGER IF EXISTS trg_cascade_category_inactivity ON public.service_categories;
CREATE TRIGGER trg_cascade_category_inactivity
    BEFORE INSERT OR UPDATE OF is_active, parent_id ON public.service_categories
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_cascade_category_inactivity();

-- 3. Retroactive One-Time Cleanup: Sync all subcategories whose ancestor is inactive
WITH RECURSIVE inactive_hierarchy AS (
    SELECT id FROM public.service_categories WHERE is_active = FALSE
    UNION ALL
    SELECT c.id FROM public.service_categories c
    JOIN inactive_hierarchy ih ON c.parent_id = ih.id
)
UPDATE public.service_categories
SET is_active = FALSE, updated_at = pg_catalog.now()
WHERE id IN (SELECT id FROM inactive_hierarchy);

WITH RECURSIVE inactive_hierarchy AS (
    SELECT id FROM public.service_categories WHERE is_active = FALSE
    UNION ALL
    SELECT c.id FROM public.service_categories c
    JOIN inactive_hierarchy ih ON c.parent_id = ih.id
)
UPDATE public.product_listings
SET is_active = FALSE, updated_at = pg_catalog.now()
WHERE category_id IN (SELECT id FROM inactive_hierarchy);

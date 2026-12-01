-- =============================================================================
-- Migration: 20261130135000_fix_cascade_category_trigger_depth.sql
-- Description: Fixes error 27000 (tuple to be updated was already modified)
--              by separating BEFORE validation trigger from AFTER cascade trigger,
--              and adding pg_trigger_depth() guard to prevent concurrent tuple modification.
-- =============================================================================

-- 1. Validation Function: BEFORE INSERT OR UPDATE
CREATE OR REPLACE FUNCTION public.fn_validate_category_activation()
RETURNS TRIGGER AS $$
DECLARE
    inactive_ancestor_count INT;
BEGIN
    -- Only check when activating a category that has a parent
    IF NEW.is_active = TRUE AND NEW.parent_id IS NOT NULL THEN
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

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- 2. Cascade Function: AFTER UPDATE OF is_active
CREATE OR REPLACE FUNCTION public.fn_cascade_category_deactivation()
RETURNS TRIGGER AS $$
BEGIN
    -- Prevent recursive trigger storms and duplicate row updates
    IF pg_trigger_depth() <= 1 AND NEW.is_active = FALSE AND (OLD.is_active IS NULL OR OLD.is_active = TRUE) THEN
        -- Recursively find all descendant subcategories that are currently active
        WITH RECURSIVE cat_descendants AS (
            SELECT id FROM public.service_categories WHERE parent_id = NEW.id AND is_active = TRUE
            UNION ALL
            SELECT c.id FROM public.service_categories c
            JOIN cat_descendants cd ON c.parent_id = cd.id
            WHERE c.is_active = TRUE
        )
        UPDATE public.service_categories
        SET is_active = FALSE, updated_at = pg_catalog.now()
        WHERE id IN (SELECT id FROM cat_descendants)
          AND id <> NEW.id;

        -- Also deactivate all active product/service listings under this category and descendants
        WITH RECURSIVE all_affected_cats AS (
            SELECT id FROM public.service_categories WHERE id = NEW.id
            UNION ALL
            SELECT c.id FROM public.service_categories c
            JOIN all_affected_cats aac ON c.parent_id = aac.id
        )
        UPDATE public.product_listings
        SET is_active = FALSE, updated_at = pg_catalog.now()
        WHERE category_id IN (SELECT id FROM all_affected_cats)
          AND is_active = TRUE;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- 3. Replace single problematic trigger with clean dual triggers
DROP TRIGGER IF EXISTS trg_cascade_category_inactivity ON public.service_categories;
DROP TRIGGER IF EXISTS trg_validate_category_activation ON public.service_categories;
DROP TRIGGER IF EXISTS trg_cascade_category_deactivation ON public.service_categories;

CREATE TRIGGER trg_validate_category_activation
    BEFORE INSERT OR UPDATE OF is_active, parent_id ON public.service_categories
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_validate_category_activation();

CREATE TRIGGER trg_cascade_category_deactivation
    AFTER UPDATE OF is_active ON public.service_categories
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_cascade_category_deactivation();

-- Additive lifecycle columns for Main Service Archive/Restore and Safe Permanent Delete.
-- Preserves all existing rows, foreign keys, vendor listings, and historical orders.

ALTER TABLE public.service_categories
    ADD COLUMN IF NOT EXISTS archived_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS deleted_by UUID REFERENCES public.admin_users(id),
    ADD COLUMN IF NOT EXISTS deletion_reason TEXT;

CREATE INDEX IF NOT EXISTS idx_service_categories_active_state
    ON public.service_categories (parent_id, is_active)
    WHERE archived_at IS NULL AND deleted_at IS NULL;

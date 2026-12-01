-- =============================================================================
-- Migration: 20261123120000_global_vendor_lifecycle_and_corrections.sql
-- Description: Complete Global Vendor Registration Management, Rejection, Suspension,
--              Reverification, Correction and Notifications schema.
-- =============================================================================

-- 1. Upgrade status check constraint on global_vendor_registrations
ALTER TABLE public.global_vendor_registrations
    DROP CONSTRAINT IF EXISTS global_vendor_registrations_status_check;

ALTER TABLE public.global_vendor_registrations
    ADD CONSTRAINT global_vendor_registrations_status_check
    CHECK (status IN (
        'draft',
        'legacy_pending_review',
        'submitted',
        'under_review',
        'additional_info_required',
        'approved',
        'rejected',
        'suspended',
        'correction_requested',
        'correction_submitted',
        'reverification_required'
    ));

-- Add auxiliary tracking columns if not already present
ALTER TABLE public.global_vendor_registrations
    ADD COLUMN IF NOT EXISTS suspended_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS unsuspended_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS reverified_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS correction_notes TEXT,
    ADD COLUMN IF NOT EXISTS last_approved_form_version INT DEFAULT 1;

-- 2. Global Vendor Registration History (Audit Trail)
CREATE TABLE IF NOT EXISTS public.global_vendor_registration_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    registration_id UUID NOT NULL REFERENCES public.global_vendor_registrations(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES public.app_users(id) ON DELETE CASCADE,
    action TEXT NOT NULL,
    previous_status TEXT,
    new_status TEXT NOT NULL,
    reason TEXT,
    notes TEXT,
    form_version INT NOT NULL DEFAULT 1,
    form_data_snapshot JSONB NOT NULL DEFAULT '{}'::jsonb,
    changed_fields JSONB DEFAULT '[]'::jsonb,
    actor_type TEXT NOT NULL CHECK (actor_type IN ('admin', 'vendor', 'system')),
    actor_id UUID,
    actor_name TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_gvr_history_reg_id ON public.global_vendor_registration_history(registration_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_gvr_history_user_id ON public.global_vendor_registration_history(user_id, created_at DESC);

-- 3. Post-Approval Field-Level Correction Requests
CREATE TABLE IF NOT EXISTS public.global_vendor_correction_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    registration_id UUID NOT NULL REFERENCES public.global_vendor_registrations(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES public.app_users(id) ON DELETE CASCADE,
    admin_id UUID NOT NULL REFERENCES public.admin_users(id) ON DELETE RESTRICT,
    field_id TEXT NOT NULL,
    field_label TEXT NOT NULL,
    reason TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'submitted', 'confirmed', 'rejected')),
    previous_value JSONB,
    proposed_value JSONB,
    reviewed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_gvr_corrections_reg_id ON public.global_vendor_correction_requests(registration_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_gvr_corrections_user_id ON public.global_vendor_correction_requests(user_id, status);

-- 4. Direct Admin Edits Audit Log
CREATE TABLE IF NOT EXISTS public.global_vendor_admin_edits (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    registration_id UUID NOT NULL REFERENCES public.global_vendor_registrations(id) ON DELETE CASCADE,
    admin_id UUID NOT NULL REFERENCES public.admin_users(id) ON DELETE RESTRICT,
    admin_name TEXT,
    reason TEXT NOT NULL,
    changes JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_gvr_admin_edits_reg_id ON public.global_vendor_admin_edits(registration_id, created_at DESC);

-- 5. Vendor Persistent In-App Notifications
CREATE TABLE IF NOT EXISTS public.vendor_notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.app_users(id) ON DELETE CASCADE,
    notification_type TEXT NOT NULL,
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    is_read BOOLEAN NOT NULL DEFAULT false,
    action_type TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    read_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_vendor_notifications_user ON public.vendor_notifications(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_vendor_notifications_unread ON public.vendor_notifications(user_id, is_read) WHERE is_read = false;

-- 6. Enable Row Level Security (RLS)
ALTER TABLE public.global_vendor_registration_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.global_vendor_correction_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.global_vendor_admin_edits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_notifications ENABLE ROW LEVEL SECURITY;

-- 7. RLS Policies
DROP POLICY IF EXISTS vendor_history_read_policy ON public.global_vendor_registration_history;
CREATE POLICY vendor_history_read_policy ON public.global_vendor_registration_history
    FOR SELECT TO authenticated
    USING (user_id = auth.uid() OR auth.jwt() ->> 'role' = 'service_role');

DROP POLICY IF EXISTS vendor_corrections_read_policy ON public.global_vendor_correction_requests;
CREATE POLICY vendor_corrections_read_policy ON public.global_vendor_correction_requests
    FOR SELECT TO authenticated
    USING (user_id = auth.uid() OR auth.jwt() ->> 'role' = 'service_role');

DROP POLICY IF EXISTS vendor_notifications_user_policy ON public.vendor_notifications;
CREATE POLICY vendor_notifications_user_policy ON public.vendor_notifications
    FOR ALL TO authenticated
    USING (user_id = auth.uid() OR auth.jwt() ->> 'role' = 'service_role');

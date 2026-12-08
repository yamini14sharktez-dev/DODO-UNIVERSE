BEGIN;

CREATE TABLE IF NOT EXISTS public.promotional_banners (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL CHECK (char_length(btrim(name)) > 0),
    image_url TEXT NOT NULL CHECK (char_length(btrim(image_url)) > 0),
    title TEXT,
    subtitle TEXT,
    button_text TEXT,
    destination_type TEXT NOT NULL DEFAULT 'none'
        CHECK (destination_type IN ('none', 'main_service', 'category', 'predefined_service')),
    destination_category_id UUID REFERENCES public.service_categories(id) ON DELETE SET NULL,
    display_order INT NOT NULL DEFAULT 0,
    starts_at TIMESTAMPTZ,
    ends_at TIMESTAMPTZ,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    is_published BOOLEAN NOT NULL DEFAULT FALSE,
    created_by UUID REFERENCES public.admin_users(id),
    updated_by UUID REFERENCES public.admin_users(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    deleted_at TIMESTAMPTZ,
    CONSTRAINT chk_promotional_banners_schedule
        CHECK (ends_at IS NULL OR starts_at IS NULL OR ends_at > starts_at)
);

-- Fast ordered lookup for Customer Home active & published banners
CREATE INDEX IF NOT EXISTS idx_promotional_banners_public_lookup
    ON public.promotional_banners (display_order ASC, created_at DESC)
    WHERE deleted_at IS NULL AND is_active = TRUE AND is_published = TRUE;

-- Fast lookup when filtering or checking destination category references
CREATE INDEX IF NOT EXISTS idx_promotional_banners_destination
    ON public.promotional_banners (destination_category_id)
    WHERE deleted_at IS NULL AND destination_category_id IS NOT NULL;

-- Fast ownership check before safely removing replaced/deleted Storage images
CREATE INDEX IF NOT EXISTS idx_promotional_banners_image_url
    ON public.promotional_banners (image_url)
    WHERE deleted_at IS NULL;

-- Maintain updated_at automatically on updates (reuses public.update_updated_at_column from 20261108000000_create_profiles.sql)
DROP TRIGGER IF EXISTS set_promotional_banners_updated_at ON public.promotional_banners;
CREATE TRIGGER set_promotional_banners_updated_at
    BEFORE UPDATE ON public.promotional_banners
    FOR EACH ROW
    EXECUTE FUNCTION public.update_updated_at_column();

-- Protect draft, inactive, scheduled, and admin-audit metadata from direct PostgREST access.
-- All Customer and Admin traffic goes through the Go backend.
ALTER TABLE public.promotional_banners ENABLE ROW LEVEL SECURITY;

-- Default global carousel configuration in existing system_settings table
INSERT INTO public.system_settings (key, value, description)
VALUES (
    'banner_carousel_config',
    '{"auto_rotate_enabled": true, "rotation_interval_seconds": 5, "manual_navigation_enabled": true}'::jsonb,
    'Customer home promotional banner carousel settings'
)
ON CONFLICT (key) DO NOTHING;

COMMIT;

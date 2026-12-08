BEGIN;

CREATE TABLE IF NOT EXISTS public.home_service_sections (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    section_type TEXT NOT NULL CHECK (section_type IN ('our_services', 'popular_services')),
    category_id UUID NOT NULL REFERENCES public.service_categories(id) ON DELETE CASCADE,
    display_order INT NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    CONSTRAINT uq_home_service_sections_type_cat UNIQUE (section_type, category_id)
);

CREATE INDEX IF NOT EXISTS idx_home_service_sections_lookup
    ON public.home_service_sections (section_type, display_order ASC, created_at ASC)
    WHERE is_active = TRUE;

DROP TRIGGER IF EXISTS set_home_service_sections_updated_at ON public.home_service_sections;
CREATE TRIGGER set_home_service_sections_updated_at
    BEFORE UPDATE ON public.home_service_sections
    FOR EACH ROW
    EXECUTE FUNCTION public.update_updated_at_column();

ALTER TABLE public.home_service_sections ENABLE ROW LEVEL SECURITY;

COMMIT;

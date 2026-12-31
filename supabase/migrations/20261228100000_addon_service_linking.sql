-- Phase 1: Dynamic Add-on Services Linking
-- Connects reusable Add-on Services (service_components) directly to their backing
-- Main Service / Category (service_categories) and adds allow_partner_vendor flag
-- on service_component_mappings for coordinated Order Stack booking.

ALTER TABLE public.service_components
    ADD COLUMN IF NOT EXISTS linked_service_id UUID REFERENCES public.service_categories(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_service_components_linked_service_id
    ON public.service_components(linked_service_id);

ALTER TABLE public.service_component_mappings
    ADD COLUMN IF NOT EXISTS allow_partner_vendor BOOLEAN NOT NULL DEFAULT TRUE;

-- Migration: 20261126170000_component_form_definitions_and_incident_services.sql
-- Enables Service Component Dynamic Form schemas & Incident Support Services Architecture

-- 1. Component Forms in form_definitions
ALTER TABLE public.form_definitions ALTER COLUMN category_id DROP NOT NULL;

DO $$ 
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.columns 
        WHERE table_schema = 'public' 
          AND table_name = 'form_definitions' 
          AND column_name = 'component_id'
    ) THEN
        ALTER TABLE public.form_definitions 
        ADD COLUMN component_id UUID REFERENCES public.service_components(id) ON DELETE CASCADE;
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_form_definitions_component_id ON public.form_definitions(component_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_form_definitions_component_version ON public.form_definitions(component_id, version) WHERE component_id IS NOT NULL;

-- 2. Incident Support Services Master Catalog
CREATE TABLE IF NOT EXISTS public.incident_support_services (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    service_code VARCHAR(64) UNIQUE NOT NULL,
    display_name VARCHAR(128) NOT NULL,
    description TEXT,
    icon_name VARCHAR(64) DEFAULT 'build',
    target_category_id UUID REFERENCES public.service_categories(id) ON DELETE SET NULL,
    is_active BOOLEAN DEFAULT TRUE,
    sort_order INT DEFAULT 0,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 3. Main Service to Incident Service Mapping
CREATE TABLE IF NOT EXISTS public.main_service_incident_mappings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    main_service_id UUID NOT NULL REFERENCES public.service_categories(id) ON DELETE CASCADE,
    incident_service_id UUID NOT NULL REFERENCES public.incident_support_services(id) ON DELETE CASCADE,
    suggestion_trigger VARCHAR(32) DEFAULT 'CHECKOUT', -- CHECKOUT, ACTIVE_ORDER, IN_TRANSIT, ALWAYS
    prompt_headline VARCHAR(256) DEFAULT 'Need Emergency Assistance?',
    prompt_message TEXT DEFAULT 'Would you like to book on-site or breakdown incident assistance?',
    is_active BOOLEAN DEFAULT TRUE,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    UNIQUE (main_service_id, incident_service_id)
);

CREATE INDEX IF NOT EXISTS idx_main_service_incident_mappings_main ON public.main_service_incident_mappings(main_service_id);
CREATE INDEX IF NOT EXISTS idx_main_service_incident_mappings_inc ON public.main_service_incident_mappings(incident_service_id);

-- 4. Seed Standard Incident Support Services
INSERT INTO public.incident_support_services (service_code, display_name, description, icon_name, is_active, sort_order)
VALUES 
    ('mechanic_assistance', 'Mechanic Assistance', 'Immediate on-road & on-site mechanical diagnosis and repair for transit vehicles.', 'car_repair', TRUE, 1),
    ('towing_service', 'Emergency Towing Service', 'Heavy-duty and flatbed towing support for vehicle breakdown during transit.', 'local_shipping', TRUE, 2),
    ('emergency_repair', 'Emergency On-Site Repair', 'Quick-dispatch repair technicians for handling machinery or hydraulic issues.', 'handyman', TRUE, 3),
    ('spare_parts_assistance', 'Spare Parts Assistance', 'Express delivery and procurement of replacement parts and fittings.', 'settings', TRUE, 4)
ON CONFLICT (service_code) DO UPDATE 
SET display_name = EXCLUDED.display_name,
    description = EXCLUDED.description,
    icon_name = EXCLUDED.icon_name;

-- 5. Auto-map to root Main Services where parent_id IS NULL
INSERT INTO public.main_service_incident_mappings (main_service_id, incident_service_id, suggestion_trigger, prompt_headline, prompt_message)
SELECT 
    sc.id AS main_service_id,
    iss.id AS incident_service_id,
    'CHECKOUT' AS suggestion_trigger,
    'Vehicle Breakdown or Repair Support?' AS prompt_headline,
    'Book emergency mechanic, towing or replacement parts assistance anytime during transit.' AS prompt_message
FROM public.service_categories sc
CROSS JOIN public.incident_support_services iss
WHERE sc.parent_id IS NULL
ON CONFLICT (main_service_id, incident_service_id) DO NOTHING;

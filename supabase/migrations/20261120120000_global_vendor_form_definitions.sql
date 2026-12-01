-- ==============================================================================
-- Migration: 20261120120000_global_vendor_form_definitions.sql
-- Description: Enable Global Vendor Registration Forms (category_id NULL)
-- Scope: DODO Universe Dynamic Form Builder & Vendor Onboarding
-- ==============================================================================

ALTER TABLE public.form_definitions 
    ALTER COLUMN category_id DROP NOT NULL;

ALTER TABLE public.form_definitions 
    ADD COLUMN IF NOT EXISTS form_type TEXT NOT NULL DEFAULT 'service_qualification' 
    CHECK (form_type IN ('global_vendor_registration', 'service_qualification'));

-- Drop legacy strict category constraint if it exists
ALTER TABLE public.form_definitions 
    DROP CONSTRAINT IF EXISTS uq_category_form_version;

-- Unique version per category for service qualifications
CREATE UNIQUE INDEX IF NOT EXISTS uq_service_form_version 
    ON public.form_definitions (category_id, version) 
    WHERE category_id IS NOT NULL;

-- Unique version for global vendor registration form
CREATE UNIQUE INDEX IF NOT EXISTS uq_global_form_version 
    ON public.form_definitions (form_type, version) 
    WHERE category_id IS NULL;

-- =============================================================================
-- Migration: 20261120140000_add_form_data_to_global_vendor_registrations.sql
-- Description: Adds form_data JSONB and form_version columns to global_vendor_registrations
--              to store dynamic form answers submitted by vendors.
-- =============================================================================

ALTER TABLE public.global_vendor_registrations
    ADD COLUMN IF NOT EXISTS form_data JSONB NOT NULL DEFAULT '{}'::jsonb,
    ADD COLUMN IF NOT EXISTS form_version INT NOT NULL DEFAULT 1;

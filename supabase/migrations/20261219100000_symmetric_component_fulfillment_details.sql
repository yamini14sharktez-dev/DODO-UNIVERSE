-- Migration: 20261219100000_symmetric_component_fulfillment_details.sql
-- Description: Store vendor-supplied fulfillment/dispatch details symmetrically on order_selected_components.

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'order_selected_components' AND column_name = 'vendor_fulfillment_details'
    ) THEN
        ALTER TABLE public.order_selected_components
            ADD COLUMN vendor_fulfillment_details JSONB NOT NULL DEFAULT '{}'::jsonb,
            ADD COLUMN vendor_fulfillment_submitted_at TIMESTAMPTZ,
            ADD COLUMN vendor_fulfillment_submitted_by UUID;
    END IF;
END $$;

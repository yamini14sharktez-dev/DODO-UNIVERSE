-- =============================================================================
-- Migration: 20261218120000_inventory_audit_and_ledger_foundation.sql
-- Phase 1: Safe Database Schema, Data Preservation Safeguards & Inventory Ledger
-- Rules:
--   - Preserve all existing product_listings stock, MOQ, max qty, price values.
--   - Explicitly map existing listing types to tracked / unlimited / untracked
--     with NO blanket default.
--   - Preserve all historical orders with stock_state = 'none' (no retroactive
--     stock deductions).
--   - Use NOT VALID CHECK constraints for safe validation rollout.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Upgrade public.product_listings (additive only; zero overwrites)
-- -----------------------------------------------------------------------------
ALTER TABLE public.product_listings
    ADD COLUMN IF NOT EXISTS stock_tracking_mode TEXT,
    ADD COLUMN IF NOT EXISTS reserved_stock NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    ADD COLUMN IF NOT EXISTS low_stock_threshold NUMERIC(12, 2),
    ADD COLUMN IF NOT EXISTS quantity_step NUMERIC(10, 2) NOT NULL DEFAULT 1.00,
    ADD COLUMN IF NOT EXISTS stock_version INTEGER NOT NULL DEFAULT 1;

-- Explicit listing_type -> stock_tracking_mode mapping for existing rows (NULL only)
UPDATE public.product_listings
SET stock_tracking_mode = CASE LOWER(TRIM(listing_type))
    WHEN 'direct_order'           THEN 'tracked'
    WHEN 'product_installation'   THEN 'tracked'
    WHEN 'rental'                 THEN 'tracked'
    WHEN 'product_only'           THEN 'tracked'
    WHEN 'product_transportation' THEN 'tracked'
    WHEN 'appointment_booking'    THEN 'untracked'
    WHEN 'bookable_service'       THEN 'untracked'
    WHEN 'direct_enquiry'         THEN 'untracked'
    WHEN 'custom_quote'           THEN 'untracked'
    ELSE NULL
END
WHERE stock_tracking_mode IS NULL;

-- Guard: stop migration rather than guessing if any row has an unmapped listing_type
DO $$
DECLARE
    unmapped_count INT;
BEGIN
    SELECT COUNT(*) INTO unmapped_count
    FROM public.product_listings
    WHERE stock_tracking_mode IS NULL;

    IF unmapped_count > 0 THEN
        RAISE EXCEPTION 'Aborting migration: % product_listings row(s) have unmapped listing_type for stock_tracking_mode', unmapped_count;
    END IF;
END $$;

ALTER TABLE public.product_listings
    ALTER COLUMN stock_tracking_mode SET NOT NULL;

ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS chk_product_listings_stock_tracking_mode;

ALTER TABLE public.product_listings
    ADD CONSTRAINT chk_product_listings_stock_tracking_mode
    CHECK (stock_tracking_mode IN ('tracked', 'unlimited', 'untracked'));

-- Explicit BEFORE INSERT derivation when a caller omits stock_tracking_mode
-- (avoids a blanket DEFAULT 'tracked' that would misclassify booking/enquiry listings)
CREATE OR REPLACE FUNCTION public.derive_listing_stock_tracking_mode()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.stock_tracking_mode IS NULL OR TRIM(NEW.stock_tracking_mode) = '' THEN
        NEW.stock_tracking_mode := CASE LOWER(TRIM(COALESCE(NEW.listing_type, '')))
            WHEN 'direct_order'           THEN 'tracked'
            WHEN 'product_installation'   THEN 'tracked'
            WHEN 'rental'                 THEN 'tracked'
            WHEN 'product_only'           THEN 'tracked'
            WHEN 'product_transportation' THEN 'tracked'
            WHEN 'appointment_booking'    THEN 'untracked'
            WHEN 'bookable_service'       THEN 'untracked'
            WHEN 'direct_enquiry'         THEN 'untracked'
            WHEN 'custom_quote'           THEN 'untracked'
            ELSE NULL
        END;
    END IF;

    IF NEW.stock_tracking_mode IS NULL THEN
        RAISE EXCEPTION 'Cannot derive stock_tracking_mode for unknown listing_type: %', NEW.listing_type;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_derive_listing_stock_tracking_mode ON public.product_listings;
CREATE TRIGGER trg_derive_listing_stock_tracking_mode
    BEFORE INSERT ON public.product_listings
    FOR EACH ROW
    EXECUTE FUNCTION public.derive_listing_stock_tracking_mode();

-- Safe NOT VALID constraints (enforced on future writes; existing data preserved untouched)
ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS chk_product_listings_available_stock_non_negative;
ALTER TABLE public.product_listings
    ADD CONSTRAINT chk_product_listings_available_stock_non_negative
    CHECK (available_stock IS NULL OR available_stock >= 0) NOT VALID;

ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS chk_product_listings_reserved_stock_non_negative;
ALTER TABLE public.product_listings
    ADD CONSTRAINT chk_product_listings_reserved_stock_non_negative
    CHECK (reserved_stock >= 0) NOT VALID;

ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS chk_product_listings_low_stock_threshold_non_negative;
ALTER TABLE public.product_listings
    ADD CONSTRAINT chk_product_listings_low_stock_threshold_non_negative
    CHECK (low_stock_threshold IS NULL OR low_stock_threshold >= 0) NOT VALID;

ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS chk_product_listings_quantity_step_positive;
ALTER TABLE public.product_listings
    ADD CONSTRAINT chk_product_listings_quantity_step_positive
    CHECK (quantity_step > 0) NOT VALID;

ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS chk_product_listings_moq_positive;
ALTER TABLE public.product_listings
    ADD CONSTRAINT chk_product_listings_moq_positive
    CHECK (min_order_quantity > 0) NOT VALID;

ALTER TABLE public.product_listings
    DROP CONSTRAINT IF EXISTS chk_product_listings_max_gte_moq;
ALTER TABLE public.product_listings
    ADD CONSTRAINT chk_product_listings_max_gte_moq
    CHECK (max_order_quantity IS NULL OR max_order_quantity >= min_order_quantity) NOT VALID;

CREATE INDEX IF NOT EXISTS idx_product_listings_inventory_mode
    ON public.product_listings (stock_tracking_mode, is_active, approval_status)
    WHERE deleted_at IS NULL;

-- -----------------------------------------------------------------------------
-- 2. Extend public.orders & public.master_orders (all historical rows -> 'none')
-- -----------------------------------------------------------------------------
ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS stock_state TEXT NOT NULL DEFAULT 'none',
    ADD COLUMN IF NOT EXISTS payment_expires_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS vendor_response_due_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS idempotency_key TEXT;

ALTER TABLE public.orders
    DROP CONSTRAINT IF EXISTS chk_orders_stock_state;
ALTER TABLE public.orders
    ADD CONSTRAINT chk_orders_stock_state
    CHECK (stock_state IN ('none', 'reserved', 'committed', 'restored')) NOT VALID;

CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_customer_idempotency
    ON public.orders (customer_id, idempotency_key)
    WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_orders_expiry_candidates
    ON public.orders (stock_state, payment_expires_at, vendor_response_due_at)
    WHERE stock_state = 'reserved';

ALTER TABLE public.master_orders
    ADD COLUMN IF NOT EXISTS idempotency_key TEXT,
    ADD COLUMN IF NOT EXISTS payment_expires_at TIMESTAMPTZ;

CREATE UNIQUE INDEX IF NOT EXISTS idx_master_orders_customer_idempotency
    ON public.master_orders (customer_id, idempotency_key)
    WHERE idempotency_key IS NOT NULL;

-- -----------------------------------------------------------------------------
-- 3. Rental Reservations Foundation (interval tracking + future overlap locks)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.rental_reservations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    listing_id UUID NOT NULL REFERENCES public.product_listings(id) ON DELETE CASCADE,
    order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
    vendor_id UUID NOT NULL REFERENCES public.app_users(id),
    customer_id UUID NOT NULL REFERENCES public.app_users(id),
    units_reserved NUMERIC(10, 2) NOT NULL CHECK (units_reserved > 0),
    start_at TIMESTAMPTZ NOT NULL,
    end_at TIMESTAMPTZ NOT NULL,
    status TEXT NOT NULL DEFAULT 'reserved'
        CHECK (status IN ('reserved', 'confirmed', 'active', 'completed', 'cancelled', 'expired')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    CONSTRAINT chk_rental_reservations_valid_window CHECK (end_at > start_at)
);

CREATE INDEX IF NOT EXISTS idx_rental_reservations_listing_active
    ON public.rental_reservations (listing_id, start_at, end_at)
    WHERE status IN ('reserved', 'confirmed', 'active');

CREATE INDEX IF NOT EXISTS idx_rental_reservations_order
    ON public.rental_reservations (order_id);

DROP TRIGGER IF EXISTS set_rental_reservations_updated_at ON public.rental_reservations;
CREATE TRIGGER set_rental_reservations_updated_at
    BEFORE UPDATE ON public.rental_reservations
    FOR EACH ROW
    EXECUTE FUNCTION public.update_updated_at_column();

ALTER TABLE public.rental_reservations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Stakeholders read own rental reservations" ON public.rental_reservations;
CREATE POLICY "Stakeholders read own rental reservations"
    ON public.rental_reservations FOR SELECT
    USING (customer_id = auth.uid() OR vendor_id = auth.uid());

-- -----------------------------------------------------------------------------
-- 4. Immutable Inventory Ledger Foundation
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.inventory_ledger (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    listing_id UUID NOT NULL REFERENCES public.product_listings(id) ON DELETE CASCADE,
    vendor_id UUID NOT NULL REFERENCES public.app_users(id),
    order_id UUID REFERENCES public.orders(id) ON DELETE SET NULL,
    master_order_id UUID REFERENCES public.master_orders(id) ON DELETE SET NULL,
    rental_reservation_id UUID REFERENCES public.rental_reservations(id) ON DELETE SET NULL,
    actor_type TEXT NOT NULL
        CHECK (actor_type IN ('customer', 'vendor', 'admin', 'system', 'webhook')),
    actor_id UUID,
    change_type TEXT NOT NULL CHECK (change_type IN (
        'initial_set',
        'vendor_adjust',
        'admin_adjust',
        'order_reserve',
        'order_commit',
        'order_restore',
        'order_expire',
        'rental_reserve',
        'rental_commit',
        'rental_restore'
    )),
    stock_tracking_mode TEXT NOT NULL
        CHECK (stock_tracking_mode IN ('tracked', 'unlimited', 'untracked')),
    unit TEXT NOT NULL,
    delta_available NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    delta_reserved NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    available_before NUMERIC(12, 2),
    available_after NUMERIC(12, 2),
    reserved_before NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    reserved_after NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    reason TEXT NOT NULL DEFAULT '',
    idempotency_key TEXT,
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_inventory_ledger_idempotency
    ON public.inventory_ledger (listing_id, change_type, idempotency_key)
    WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_inventory_ledger_listing_time
    ON public.inventory_ledger (listing_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_inventory_ledger_vendor_time
    ON public.inventory_ledger (vendor_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_inventory_ledger_order
    ON public.inventory_ledger (order_id)
    WHERE order_id IS NOT NULL;

-- Make inventory_ledger strictly append-only (block direct UPDATE/DELETE)
CREATE OR REPLACE FUNCTION public.prevent_inventory_ledger_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'public.inventory_ledger is append-only; updates and deletes are not permitted';
END;
$$;

DROP TRIGGER IF EXISTS trg_inventory_ledger_immutable ON public.inventory_ledger;
CREATE TRIGGER trg_inventory_ledger_immutable
    BEFORE UPDATE OR DELETE ON public.inventory_ledger
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_inventory_ledger_mutation();

ALTER TABLE public.inventory_ledger ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Vendors read own inventory ledger" ON public.inventory_ledger;
CREATE POLICY "Vendors read own inventory ledger"
    ON public.inventory_ledger FOR SELECT
    USING (vendor_id = auth.uid());

-- -----------------------------------------------------------------------------
-- 5. Payment Webhook Idempotency Foundation (for Phase 3 verification safety)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.payment_webhook_events (
    event_id TEXT PRIMARY KEY,
    gateway TEXT NOT NULL DEFAULT 'razorpay',
    event_type TEXT NOT NULL,
    gateway_order_id TEXT,
    gateway_payment_id TEXT,
    processing_status TEXT NOT NULL DEFAULT 'received'
        CHECK (processing_status IN ('received', 'processed', 'ignored', 'failed')),
    payload JSONB NOT NULL DEFAULT '{}'::jsonb,
    received_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    processed_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_payment_webhook_events_gateway_order
    ON public.payment_webhook_events (gateway_order_id)
    WHERE gateway_order_id IS NOT NULL;

ALTER TABLE public.payment_webhook_events ENABLE ROW LEVEL SECURITY;

-- -----------------------------------------------------------------------------
-- 6. Seed Default Configurable Inventory Settings in public.system_settings
-- -----------------------------------------------------------------------------
INSERT INTO public.system_settings (key, value, description)
VALUES
    (
        'online_payment_expiry_minutes',
        '{"minutes": 20}'::jsonb,
        'Expiry window in minutes before unpaid Razorpay orders release reserved stock'
    ),
    (
        'vendor_response_deadline_hours',
        '{"hours": 24}'::jsonb,
        'Configurable hours before unconfirmed COD or confirm-first orders auto-expire and release stock'
    ),
    (
        'low_stock_defaults_by_unit',
        '{
            "piece": {"min_floor": 500, "moq_multiplier": 2},
            "bag": {"min_floor": 20, "moq_multiplier": 2},
            "lot": {"min_floor": 2, "moq_multiplier": 2},
            "load": {"min_floor": 2, "moq_multiplier": 2},
            "truck": {"min_floor": 2, "moq_multiplier": 2},
            "default": {"min_floor": 5, "moq_multiplier": 2},
            "rental_ratio": 0.2
        }'::jsonb,
        'Unit-aware smart defaults for low_stock_threshold when vendor leaves listing threshold automatic (NULL)'
    )
ON CONFLICT (key) DO NOTHING;

COMMIT;

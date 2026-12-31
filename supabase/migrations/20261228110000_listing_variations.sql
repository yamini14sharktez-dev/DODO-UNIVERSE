-- Phase 2: Amazon-Style Product Variations + Order Item Variation Tracking (Additive Only)

CREATE TABLE IF NOT EXISTS public.listing_variations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    listing_id UUID NOT NULL REFERENCES public.product_listings(id) ON DELETE CASCADE,
    variation_name TEXT NOT NULL,
    attributes JSONB NOT NULL DEFAULT '{}'::jsonb,
    sku TEXT,
    unit_price NUMERIC(12,2) NOT NULL DEFAULT 0,
    regular_price NUMERIC(12,2),
    min_order_quantity NUMERIC(12,2) NOT NULL DEFAULT 1,
    available_stock NUMERIC(12,2),
    reserved_stock NUMERIC(12,2) NOT NULL DEFAULT 0,
    stock_tracking_mode TEXT NOT NULL DEFAULT 'tracked',
    image_url TEXT,
    sort_order INT NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_listing_variations_listing_id
    ON public.listing_variations (listing_id)
    WHERE deleted_at IS NULL;

-- Row Level Security (mandatory per project rules)
ALTER TABLE public.listing_variations ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename = 'listing_variations'
          AND policyname = 'Public read active listing variations'
    ) THEN
        CREATE POLICY "Public read active listing variations"
            ON public.listing_variations
            FOR SELECT
            USING (is_active = TRUE AND deleted_at IS NULL);
    END IF;
END $$;

-- Track selected variation on orders
ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS variation_id UUID REFERENCES public.listing_variations(id) ON DELETE SET NULL;

ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS variation_label TEXT;

CREATE INDEX IF NOT EXISTS idx_orders_variation_id
    ON public.orders (variation_id)
    WHERE variation_id IS NOT NULL;

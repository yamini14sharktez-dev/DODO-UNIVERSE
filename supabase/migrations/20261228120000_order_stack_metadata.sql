-- Phase 3: Coordinated Cross-Vendor Order Stack Metadata (Additive Only)

ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS stack_role TEXT NOT NULL DEFAULT 'primary';

ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS parent_order_id UUID REFERENCES public.orders(id) ON DELETE SET NULL;

ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS linked_component_id UUID REFERENCES public.service_components(id) ON DELETE SET NULL;

ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS pickup_address JSONB;

ALTER TABLE public.orders
    ADD COLUMN IF NOT EXISTS load_summary JSONB;

CREATE INDEX IF NOT EXISTS idx_orders_parent_order_id
    ON public.orders (parent_order_id)
    WHERE parent_order_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_orders_master_order_id
    ON public.orders (master_order_id)
    WHERE master_order_id IS NOT NULL;

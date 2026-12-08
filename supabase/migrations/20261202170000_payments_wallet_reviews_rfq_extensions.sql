-- Additive schema extensions for Razorpay payment verification, webhook idempotency,
-- and vendor financial ledger / payout requests.
-- Reuses existing public.payment_records, public.master_orders, public.commission_rules,
-- public.platform_reviews, public.platform_complaints, public.quotation_requests, and public.quotations.

ALTER TABLE public.master_orders
    ADD COLUMN IF NOT EXISTS payment_status TEXT NOT NULL DEFAULT 'pending';

ALTER TABLE public.payment_records
    ADD COLUMN IF NOT EXISTS master_order_id UUID REFERENCES public.master_orders(id),
    ADD COLUMN IF NOT EXISTS gateway TEXT NOT NULL DEFAULT 'razorpay',
    ADD COLUMN IF NOT EXISTS gateway_order_id TEXT,
    ADD COLUMN IF NOT EXISTS gateway_payment_id TEXT,
    ADD COLUMN IF NOT EXISTS gateway_signature TEXT,
    ADD COLUMN IF NOT EXISTS webhook_event_id TEXT,
    ADD COLUMN IF NOT EXISTS metadata JSONB NOT NULL DEFAULT '{}'::jsonb;

CREATE UNIQUE INDEX IF NOT EXISTS idx_payment_records_gateway_order
    ON public.payment_records (gateway_order_id)
    WHERE gateway_order_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_payment_records_webhook_event
    ON public.payment_records (webhook_event_id)
    WHERE webhook_event_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.vendor_payout_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vendor_id UUID NOT NULL REFERENCES public.app_users(id),
    amount NUMERIC(12, 2) NOT NULL CHECK (amount > 0),
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'settled')),
    bank_reference TEXT NOT NULL DEFAULT '',
    admin_notes TEXT NOT NULL DEFAULT '',
    reviewed_by UUID REFERENCES public.admin_users(id),
    reviewed_at TIMESTAMPTZ,
    settled_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE INDEX IF NOT EXISTS idx_vendor_payout_requests_vendor
    ON public.vendor_payout_requests (vendor_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.vendor_ledger_entries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vendor_id UUID NOT NULL REFERENCES public.app_users(id),
    order_id UUID REFERENCES public.orders(id),
    payout_request_id UUID REFERENCES public.vendor_payout_requests(id),
    entry_type TEXT NOT NULL CHECK (entry_type IN ('order_credit', 'commission_debit', 'refund_debit', 'payout_debit')),
    amount NUMERIC(12, 2) NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_vendor_ledger_unique_order_entry
    ON public.vendor_ledger_entries (vendor_id, order_id, entry_type)
    WHERE order_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_vendor_ledger_unique_payout_entry
    ON public.vendor_ledger_entries (vendor_id, payout_request_id, entry_type)
    WHERE payout_request_id IS NOT NULL;

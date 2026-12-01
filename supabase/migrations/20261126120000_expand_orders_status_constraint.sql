-- Expand orders_status_check to support complete fulfillment lifecycle statuses
ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS orders_status_check;

ALTER TABLE public.orders 
ADD CONSTRAINT orders_status_check 
CHECK (status IN (
    'pending',
    'confirmed',
    'vendor_accepted',
    'processing',
    'in_service',
    'ready_for_delivery',
    'out_for_delivery',
    'in_progress',
    'shipped',
    'completed',
    'rejected',
    'cancelled',
    'disputed'
));

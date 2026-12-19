-- =============================================================================
-- Migration: 20261219120000_expand_order_pipeline_check_constraints.sql
-- Description: Additive expansion of CHECK constraints for order fulfillment
--              stages, trips, additional requests, and order status history.
-- Data Safety: 100% additive; preserves all existing tables and rows.
-- =============================================================================

BEGIN;

-- 1. order_status_history.actor_type: allow 'driver' in addition to existing roles
ALTER TABLE public.order_status_history
    DROP CONSTRAINT IF EXISTS order_status_history_actor_type_check;
ALTER TABLE public.order_status_history
    ADD CONSTRAINT order_status_history_actor_type_check
    CHECK (actor_type IN ('customer', 'vendor', 'admin', 'system', 'driver'));

-- 2. order_stage_instances.status: allow 'CANCELLED' for cancelled/rejected orders
ALTER TABLE public.order_stage_instances
    DROP CONSTRAINT IF EXISTS order_stage_instances_status_check;
ALTER TABLE public.order_stage_instances
    ADD CONSTRAINT order_stage_instances_status_check
    CHECK (status IN ('PENDING', 'ACTIVE', 'COMPLETED', 'SKIPPED', 'CANCELLED'));

-- 3. order_fulfillment_trips.trip_status: allow breakdown hold & lifecycle states
ALTER TABLE public.order_fulfillment_trips
    DROP CONSTRAINT IF EXISTS order_fulfillment_trips_trip_status_check;
ALTER TABLE public.order_fulfillment_trips
    ADD CONSTRAINT order_fulfillment_trips_trip_status_check
    CHECK (trip_status IN (
        'CREATED', 'ASSIGNED', 'DISPATCHED', 'LOADING', 'IN_TRANSIT',
        'ARRIVED', 'DELIVERED', 'ON_HOLD_BREAKDOWN', 'FAILED', 'CANCELLED'
    ));

-- 4. order_additional_requests.status: allow customer approval workflow states
ALTER TABLE public.order_additional_requests
    DROP CONSTRAINT IF EXISTS order_additional_requests_status_check;
ALTER TABLE public.order_additional_requests
    ADD CONSTRAINT order_additional_requests_status_check
    CHECK (status IN (
        'REQUESTED', 'APPROVED', 'DISPATCHED', 'RESOLVED', 'REJECTED',
        'PENDING_CUSTOMER_APPROVAL', 'CUSTOMER_APPROVED', 'CUSTOMER_DECLINED'
    ));

COMMIT;

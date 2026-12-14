-- Non-destructive migration: allow 'changes_requested' status on vendor_category_suggestions
DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM information_schema.table_constraints
        WHERE table_schema = 'public'
          AND table_name = 'vendor_category_suggestions'
          AND constraint_name = 'vendor_category_suggestions_status_check'
    ) THEN
        ALTER TABLE public.vendor_category_suggestions
            DROP CONSTRAINT vendor_category_suggestions_status_check;
    END IF;
END $$;

ALTER TABLE public.vendor_category_suggestions
    ADD CONSTRAINT vendor_category_suggestions_status_check
    CHECK (status IN ('pending', 'approved', 'rejected', 'changes_requested'));

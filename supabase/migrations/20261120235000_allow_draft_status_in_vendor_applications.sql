-- Allow 'draft' status in vendor_applications for saving incomplete service qualification drafts
ALTER TABLE public.vendor_applications 
    DROP CONSTRAINT IF EXISTS vendor_applications_status_check;

ALTER TABLE public.vendor_applications 
    ADD CONSTRAINT vendor_applications_status_check 
    CHECK (status IN ('draft', 'pending', 'under_review', 'approved', 'rejected', 'info_requested'));

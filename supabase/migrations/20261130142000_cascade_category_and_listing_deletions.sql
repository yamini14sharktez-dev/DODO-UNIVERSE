-- Fix cascading foreign keys for category and listing deletion

-- 1. Orders -> Product Listings: Allow setting listing_id to NULL when listing is deleted
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM information_schema.table_constraints 
        WHERE constraint_name = 'orders_listing_id_fkey' AND table_name = 'orders'
    ) THEN
        ALTER TABLE public.orders DROP CONSTRAINT orders_listing_id_fkey;
    END IF;
END $$;

ALTER TABLE public.orders
    ADD CONSTRAINT orders_listing_id_fkey
    FOREIGN KEY (listing_id)
    REFERENCES public.product_listings(id)
    ON DELETE SET NULL;

-- 2. Product Listings -> Service Categories: Cascade delete listings when category is deleted
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM information_schema.table_constraints 
        WHERE constraint_name = 'product_listings_category_id_fkey' AND table_name = 'product_listings'
    ) THEN
        ALTER TABLE public.product_listings DROP CONSTRAINT product_listings_category_id_fkey;
    END IF;
END $$;

ALTER TABLE public.product_listings
    ADD CONSTRAINT product_listings_category_id_fkey
    FOREIGN KEY (category_id)
    REFERENCES public.service_categories(id)
    ON DELETE CASCADE;

-- 3. Vendor Applications -> Service Categories: Set category_id to NULL when category is deleted
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM information_schema.table_constraints 
        WHERE constraint_name = 'vendor_applications_category_id_fkey' AND table_name = 'vendor_applications'
    ) THEN
        ALTER TABLE public.vendor_applications DROP CONSTRAINT vendor_applications_category_id_fkey;
    END IF;
END $$;

ALTER TABLE public.vendor_applications
    ADD CONSTRAINT vendor_applications_category_id_fkey
    FOREIGN KEY (category_id)
    REFERENCES public.service_categories(id)
    ON DELETE SET NULL;

-- 4. Quotation Requests -> Service Categories: Set category_id to NULL when category is deleted
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM information_schema.table_constraints 
        WHERE constraint_name = 'quotation_requests_category_id_fkey' AND table_name = 'quotation_requests'
    ) THEN
        ALTER TABLE public.quotation_requests DROP CONSTRAINT quotation_requests_category_id_fkey;
    END IF;
END $$;

ALTER TABLE public.quotation_requests
    ADD CONSTRAINT quotation_requests_category_id_fkey
    FOREIGN KEY (category_id)
    REFERENCES public.service_categories(id)
    ON DELETE SET NULL;

-- 5. Vendor Category Suggestions -> Service Categories: Cascade delete suggestions when category is deleted
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM information_schema.table_constraints 
        WHERE constraint_name = 'vendor_category_suggestions_main_service_id_fkey' AND table_name = 'vendor_category_suggestions'
    ) THEN
        ALTER TABLE public.vendor_category_suggestions DROP CONSTRAINT vendor_category_suggestions_main_service_id_fkey;
    END IF;
    IF EXISTS (
        SELECT 1 FROM information_schema.table_constraints 
        WHERE constraint_name = 'vendor_category_suggestions_parent_category_id_fkey' AND table_name = 'vendor_category_suggestions'
    ) THEN
        ALTER TABLE public.vendor_category_suggestions DROP CONSTRAINT vendor_category_suggestions_parent_category_id_fkey;
    END IF;
END $$;

ALTER TABLE public.vendor_category_suggestions
    ADD CONSTRAINT vendor_category_suggestions_main_service_id_fkey
    FOREIGN KEY (main_service_id)
    REFERENCES public.service_categories(id)
    ON DELETE CASCADE;

ALTER TABLE public.vendor_category_suggestions
    ADD CONSTRAINT vendor_category_suggestions_parent_category_id_fkey
    FOREIGN KEY (parent_category_id)
    REFERENCES public.service_categories(id)
    ON DELETE CASCADE;

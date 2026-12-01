-- Phase 2.1: Create private Supabase Storage bucket for vendor KYC and qualification documents.
-- All uploads, downloads, and signed-URL generation are routed exclusively through the Go backend
-- using server-side credentials. No public or anonymous access policies are granted.

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
    'vendor-documents',
    'vendor-documents',
    false,
    10485760, -- 10 MiB max per document
    ARRAY['application/pdf', 'image/jpeg', 'image/png']
)
ON CONFLICT (id) DO UPDATE
SET public = EXCLUDED.public,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Expand component_requirement_fields to support phone, date, time, placeholder, and help_text

ALTER TABLE public.component_requirement_fields
    DROP CONSTRAINT IF EXISTS component_requirement_fields_field_type_check;

ALTER TABLE public.component_requirement_fields
    ADD CONSTRAINT component_requirement_fields_field_type_check
    CHECK (field_type IN ('text', 'phone', 'number', 'date', 'time', 'select', 'location', 'image', 'boolean'));

ALTER TABLE public.component_requirement_fields
    ADD COLUMN IF NOT EXISTS placeholder TEXT NOT NULL DEFAULT '';

ALTER TABLE public.component_requirement_fields
    ADD COLUMN IF NOT EXISTS help_text TEXT NOT NULL DEFAULT '';

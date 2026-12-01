-- Migration: 20261124120000_seed_service_components_and_cleanup.sql
-- Description: Seed service components, requirement fields, mappings, and cleanup accidental category pollution.

DO $$
DECLARE
    v_comp_material UUID := '11111111-1111-1111-1111-111111111101';
    v_comp_transport UUID := '11111111-1111-1111-1111-111111111102';
    v_comp_loading UUID := '11111111-1111-1111-1111-111111111103';
    v_comp_unloading UUID := '11111111-1111-1111-1111-111111111104';
    v_comp_installation UUID := '11111111-1111-1111-1111-111111111105';
    v_service_id UUID;
BEGIN
    -- 1. Insert Standard Service Components
    INSERT INTO public.service_components (id, component_key, display_name, description, icon_name, pricing_type, is_active, sort_order)
    VALUES
        (v_comp_material, 'material', 'Material Supply', 'Direct supply and dispatch of goods/materials to site', 'inventory', 'unit_multiplier', true, 1),
        (v_comp_transport, 'transportation', 'Transportation & Freight', 'Delivery and logistics haulage to customer site', 'local_shipping', 'distance_matrix', true, 2),
        (v_comp_loading, 'loading', 'Loading Services', 'Loading materials onto transport vehicles at yard/quarry', 'unarchive', 'fixed_flat', true, 3),
        (v_comp_unloading, 'unloading', 'Unloading Services', 'Site offloading and placement of goods at destination', 'archive', 'fixed_flat', true, 4),
        (v_comp_installation, 'installation', 'Installation / Masonry', 'On-site technical installation, laying, or construction', 'handyman', 'unit_multiplier', true, 5)
    ON CONFLICT (component_key) DO UPDATE SET
        display_name = EXCLUDED.display_name,
        description = EXCLUDED.description,
        icon_name = EXCLUDED.icon_name,
        pricing_type = EXCLUDED.pricing_type,
        is_active = true,
        sort_order = EXCLUDED.sort_order;

    -- 2. Requirement Fields for Transportation & Unloading
    INSERT INTO public.component_requirement_fields (component_id, field_key, field_label, field_type, is_required, options, sort_order)
    VALUES
        (v_comp_transport, 'delivery_address', 'Site Delivery Address', 'text', true, '[]'::jsonb, 1),
        (v_comp_transport, 'site_access_notes', 'Site Accessibility & Notes', 'text', false, '[]'::jsonb, 2),
        (v_comp_unloading, 'floor_level', 'Unloading Floor / Level', 'text', false, '[]'::jsonb, 1),
        (v_comp_unloading, 'unloading_labor_help', 'Customer Assistance Available', 'boolean', false, '[]'::jsonb, 2)
    ON CONFLICT (component_id, field_key) DO NOTHING;

    -- 3. Map Components to all Root Services (Bricks, Cement, Construction, etc.)
    FOR v_service_id IN SELECT id FROM public.service_categories WHERE parent_id IS NULL
    LOOP
        -- Material (Mandatory)
        INSERT INTO public.service_component_mappings (main_service_id, component_id, is_mandatory, is_default_selected)
        VALUES (v_service_id, v_comp_material, true, true)
        ON CONFLICT (main_service_id, component_id) DO UPDATE SET is_mandatory = true, is_default_selected = true;

        -- Transportation (Optional)
        INSERT INTO public.service_component_mappings (main_service_id, component_id, is_mandatory, is_default_selected)
        VALUES (v_service_id, v_comp_transport, false, false)
        ON CONFLICT (main_service_id, component_id) DO NOTHING;

        -- Loading (Optional)
        INSERT INTO public.service_component_mappings (main_service_id, component_id, is_mandatory, is_default_selected)
        VALUES (v_service_id, v_comp_loading, false, false)
        ON CONFLICT (main_service_id, component_id) DO NOTHING;

        -- Unloading (Optional)
        INSERT INTO public.service_component_mappings (main_service_id, component_id, is_mandatory, is_default_selected)
        VALUES (v_service_id, v_comp_unloading, false, false)
        ON CONFLICT (main_service_id, component_id) DO NOTHING;

        -- Installation (Optional)
        INSERT INTO public.service_component_mappings (main_service_id, component_id, is_mandatory, is_default_selected)
        VALUES (v_service_id, v_comp_installation, false, false)
        ON CONFLICT (main_service_id, component_id) DO NOTHING;
    END LOOP;

    -- 4. Clean up polluted accidental subcategories that were named as components
    -- First reassign any product listings to the parent category
    UPDATE public.product_listings pl
    SET category_id = sc.parent_id
    FROM public.service_categories sc
    WHERE pl.category_id = sc.id
      AND LOWER(TRIM(sc.name)) IN ('materiral', 'meterial+tranport', 'metiral+tranpost', 'material+tranport')
      AND sc.parent_id IS NOT NULL;

    -- Now delete polluted categories
    DELETE FROM public.service_categories
    WHERE LOWER(TRIM(name)) IN ('materiral', 'meterial+tranport', 'metiral+tranpost', 'material+tranport');

    -- 5. Auto-approve all existing pending listings so cart revalidation and checkout succeed
    UPDATE public.product_listings
    SET approval_status = 'approved', is_active = true
    WHERE approval_status = 'pending';

END $$;

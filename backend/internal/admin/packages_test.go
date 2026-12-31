package admin

import (
	"context"
	"encoding/json"
	"testing"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/models"

	"github.com/google/uuid"
)

func TestAdminService_ServiceComponents(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()
	svc := NewService(store, "test-secret-key-32-bytes-long!", 60, 30)

	adminID := uuid.New()
	actor := &models.AdminClaims{
		AdminID:  adminID.String(),
		FullName: "Super Admin",
		Role:     models.AdminRoleSuper,
	}

	// 1. Create Service Component
	req := &models.CreateServiceComponentRequest{
		ComponentKey:     "transportation",
		DisplayName:      "Vendor Transportation",
		Description:      "Safe on-road freight and delivery",
		PricingType:      models.PricingTypeDistanceMatrix,
		RequiresApproval: false,
		SortOrder:        2,
	}

	comp, err := svc.CreateServiceComponent(ctx, req, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("failed to create service component: %v", err)
	}
	if comp.ID == uuid.Nil || comp.DisplayName != "Vendor Transportation" {
		t.Errorf("unexpected component: %+v", comp)
	}

	// 2. Update Service Component
	updateReq := &models.UpdateServiceComponentRequest{
		DisplayName: "Vendor Freight Logistics",
		PricingType: models.PricingTypeDistanceMatrix,
		IsActive:    true,
		SortOrder:   1,
	}
	updated, err := svc.UpdateServiceComponent(ctx, comp.ID, updateReq, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("failed to update service component: %v", err)
	}
	if updated.DisplayName != "Vendor Freight Logistics" {
		t.Errorf("expected updated display name, got %s", updated.DisplayName)
	}

	// 3. Map Component to Main Service
	mainServiceID := uuid.New()
	rules := json.RawMessage(`{"requires_any":["transportation"]}`)
	mapReq := &models.MapComponentRequest{
		ComponentID:           comp.ID,
		IsMandatory:           false,
		IsDefaultSelected:     true,
		IsChargeable:          true,
		PriceControl:          models.PriceControlAdminFixed,
		AdminFixedPrice:       450.00,
		PermittedPricingTypes: json.RawMessage(`["fixed_flat"]`),
		AllowVendorInclusion:  true,
		AllowVendorOptional:   true,
		AllowCustomerArranged: true,
		AllowExclusion:        false,
		DependencyRules:       rules,
	}
	if err := svc.MapComponentToService(ctx, mainServiceID, mapReq, actor, "127.0.0.1"); err != nil {
		t.Fatalf("failed to map component to service: %v", err)
	}

	mappings, err := svc.ListComponentsForService(ctx, mainServiceID)
	if err != nil {
		t.Fatalf("failed to list components for service: %v", err)
	}
	if len(mappings) != 1 || mappings[0].ComponentID != comp.ID {
		t.Errorf("expected 1 mapping with component ID %s", comp.ID)
	}
	if mappings[0].PriceControl != models.PriceControlAdminFixed || mappings[0].AdminFixedPrice != 450.00 {
		t.Errorf("expected price control %s and price 450.0, got %s and %f",
			models.PriceControlAdminFixed, mappings[0].PriceControl, mappings[0].AdminFixedPrice)
	}

	// 4. Create Requirement Field
	opts := json.RawMessage(`["Ground", "Floor 1-3", "Floor 4+"]`)
	valRules := json.RawMessage(`{"min":0, "max":20}`)
	fieldReq := &models.CreateRequirementFieldRequest{
		FieldKey:        "delivery_floor",
		FieldLabel:      "Floor Number",
		FieldType:       "phone",
		IsRequired:      true,
		AppliesTo:       models.AppliesToWhenCustomerArranges,
		Placeholder:     "Enter 10-digit number",
		HelpText:        "Used for gate pass",
		Options:         opts,
		ValidationRules: valRules,
		SortOrder:       1,
	}
	field, err := svc.CreateRequirementField(ctx, comp.ID, fieldReq, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("failed to create requirement field: %v", err)
	}
	if field.FieldKey != "delivery_floor" || field.AppliesTo != models.AppliesToWhenCustomerArranges || field.Placeholder != "Enter 10-digit number" {
		t.Errorf("unexpected field attributes: %+v", field)
	}

	// 4b. Update & Reorder Requirement Fields
	updatedField, err := svc.UpdateRequirementField(ctx, field.ID, &models.CreateRequirementFieldRequest{
		FieldKey:    "contact_phone",
		FieldLabel:  "Contact Phone",
		FieldType:   "phone",
		IsRequired:  true,
		AppliesTo:   models.AppliesToWhenVendorProvides,
		Placeholder: "10-digit phone",
		HelpText:    "Updated help",
		SortOrder:   0,
	}, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("failed to update requirement field: %v", err)
	}
	if updatedField.FieldKey != "contact_phone" || updatedField.AppliesTo != models.AppliesToWhenVendorProvides {
		t.Errorf("unexpected updated field: %+v", updatedField)
	}
	if err := svc.ReorderRequirementFields(ctx, comp.ID, []uuid.UUID{field.ID}, actor, "127.0.0.1"); err != nil {
		t.Fatalf("failed to reorder requirement fields: %v", err)
	}

	fields, err := svc.ListRequirementFields(ctx, comp.ID)
	if err != nil || len(fields) != 1 {
		t.Fatalf("expected 1 requirement field, got %v", fields)
	}

	// 5. Delete Requirement Field
	if err := svc.DeleteRequirementField(ctx, field.ID, actor, "127.0.0.1"); err != nil {
		t.Fatalf("failed to delete requirement field: %v", err)
	}
	afterDelete, _ := svc.ListRequirementFields(ctx, comp.ID)
	if len(afterDelete) != 0 {
		t.Errorf("expected 0 requirement fields after deletion")
	}

	// 6. Remove Component from Service
	if err := svc.RemoveComponentFromService(ctx, mainServiceID, comp.ID, actor, "127.0.0.1"); err != nil {
		t.Fatalf("failed to remove component from service: %v", err)
	}
	afterRemove, _ := svc.ListComponentsForService(ctx, mainServiceID)
	if len(afterRemove) != 0 {
		t.Errorf("expected 0 mappings after removal")
	}
}

func TestAdminService_ConfigureServiceAddons(t *testing.T) {
	ctx := context.Background()
	store := database.NewMemoryStore()
	svc := NewService(store, "test-secret-key-32-bytes-long!", 60, 30)

	actor := &models.AdminClaims{
		AdminID:  uuid.New().String(),
		FullName: "Super Admin",
		Role:     models.AdminRoleSuper,
	}

	bricks, err := svc.CreateCategory(ctx, &models.ServiceCategory{
		Name:     "Addon Test Bricks",
		Slug:     "bricks-addon-test",
		IsActive: true,
	}, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("failed to create bricks category: %v", err)
	}
	transport, err := svc.CreateCategory(ctx, &models.ServiceCategory{
		Name:     "Addon Test Transportation",
		Slug:     "transportation-addon-test",
		IsActive: true,
	}, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("failed to create transportation category: %v", err)
	}
	labour, err := svc.CreateCategory(ctx, &models.ServiceCategory{
		Name:     "Addon Test Loading",
		Slug:     "loading-unloading-addon-test",
		IsActive: true,
	}, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("failed to create labour category: %v", err)
	}

	// 1. Reject self-linking
	_, err = svc.ConfigureServiceAddons(ctx, bricks.ID, &models.ConfigureServiceAddonsRequest{
		Addons: []models.ServiceAddonConfigItem{
			{AddonServiceID: bricks.ID},
		},
	}, actor, "127.0.0.1")
	if err == nil {
		t.Fatalf("expected error when linking a service to itself")
	}

	// 2. Link Transportation & Loading as Add-on Services for Bricks
	mappings, err := svc.ConfigureServiceAddons(ctx, bricks.ID, &models.ConfigureServiceAddonsRequest{
		Addons: []models.ServiceAddonConfigItem{
			{
				AddonServiceID:        transport.ID,
				IsMandatory:           false,
				AllowVendorInclusion:  true,
				AllowVendorOptional:   true,
				AllowPartnerVendor:    true,
				AllowCustomerArranged: true,
			},
			{
				AddonServiceID:        labour.ID,
				IsMandatory:           true,
				AllowVendorInclusion:  true,
				AllowVendorOptional:   false,
				AllowPartnerVendor:    true,
				AllowCustomerArranged: false,
			},
		},
	}, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("ConfigureServiceAddons failed: %v", err)
	}
	if len(mappings) != 2 {
		t.Fatalf("expected 2 add-on mappings, got %d", len(mappings))
	}

	foundTransport := false
	foundLabour := false
	for _, m := range mappings {
		if m.Component == nil || m.Component.LinkedServiceID == nil {
			t.Fatalf("expected mapping component with LinkedServiceID, got %+v", m)
		}
		switch *m.Component.LinkedServiceID {
		case transport.ID:
			foundTransport = true
			if !m.AllowPartnerVendor || !m.AllowCustomerArranged || m.IsMandatory {
				t.Errorf("unexpected transport flags: %+v", m)
			}
		case labour.ID:
			foundLabour = true
			if !m.IsMandatory || !m.AllowPartnerVendor || m.AllowCustomerArranged || m.AllowExclusion {
				t.Errorf("unexpected labour flags: %+v", m)
			}
		}
	}
	if !foundTransport || !foundLabour {
		t.Fatalf("expected both transport and labour add-ons to be mapped")
	}

	// 3. Update configuration to unlink Labour and disable partner vendor on Transport
	updated, err := svc.ConfigureServiceAddons(ctx, bricks.ID, &models.ConfigureServiceAddonsRequest{
		Addons: []models.ServiceAddonConfigItem{
			{
				AddonServiceID:        transport.ID,
				IsMandatory:           false,
				AllowVendorInclusion:  true,
				AllowVendorOptional:   true,
				AllowPartnerVendor:    false,
				AllowCustomerArranged: true,
			},
		},
	}, actor, "127.0.0.1")
	if err != nil {
		t.Fatalf("second ConfigureServiceAddons failed: %v", err)
	}
	if len(updated) != 1 {
		t.Fatalf("expected 1 mapping after unlinking labour, got %d", len(updated))
	}
	if updated[0].AllowPartnerVendor {
		t.Errorf("expected AllowPartnerVendor=false after update")
	}
}

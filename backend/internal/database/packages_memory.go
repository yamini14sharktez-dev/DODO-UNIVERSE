package database

import (
	"context"
	"encoding/json"
	"errors"
	"sync"
	"time"

	"dodo-universe-backend/internal/models"
	"github.com/google/uuid"
)

type memoryPackageRepo struct {
	mu                 sync.RWMutex
	components         map[uuid.UUID]*models.ServiceComponent
	componentKeyMap    map[string]uuid.UUID
	mappings           map[string]*models.ServiceComponentMapping // key: mainServiceID_componentID
	requirementFields  map[uuid.UUID]*models.ComponentRequirementField
	listingComponents  map[string]*models.VendorListingComponent // key: listingID_componentID
	listingVariations  map[uuid.UUID][]*models.ListingVariation  // key: listingID
	masterOrders       map[uuid.UUID]*models.MasterOrder
	selectedComponents map[uuid.UUID][]*models.OrderSelectedComponent // key: orderID
	stageInstances     map[uuid.UUID][]*models.OrderStageInstance     // key: orderID
	fulfillmentTrips   map[uuid.UUID]*models.OrderFulfillmentTrip     // key: tripID
	additionalRequests map[uuid.UUID]*models.OrderAdditionalRequest   // key: reqID
}

func newMemoryPackageRepo() *memoryPackageRepo {
	return &memoryPackageRepo{
		components:         make(map[uuid.UUID]*models.ServiceComponent),
		componentKeyMap:    make(map[string]uuid.UUID),
		mappings:           make(map[string]*models.ServiceComponentMapping),
		requirementFields:  make(map[uuid.UUID]*models.ComponentRequirementField),
		listingComponents:  make(map[string]*models.VendorListingComponent),
		listingVariations:  make(map[uuid.UUID][]*models.ListingVariation),
		masterOrders:       make(map[uuid.UUID]*models.MasterOrder),
		selectedComponents: make(map[uuid.UUID][]*models.OrderSelectedComponent),
		stageInstances:     make(map[uuid.UUID][]*models.OrderStageInstance),
		fulfillmentTrips:   make(map[uuid.UUID]*models.OrderFulfillmentTrip),
		additionalRequests: make(map[uuid.UUID]*models.OrderAdditionalRequest),
	}
}

// MemoryStore PackageRepository integration
var globalMemoryPackageRepo = newMemoryPackageRepo()

func (m *MemoryStore) Packages() PackageRepository {
	return globalMemoryPackageRepo
}

func (t *memoryTxStore) Packages() PackageRepository {
	return globalMemoryPackageRepo
}

// Service Components
func (r *memoryPackageRepo) CreateServiceComponent(ctx context.Context, comp *models.ServiceComponent) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	if comp.ID == uuid.Nil {
		comp.ID = uuid.New()
	}
	if _, exists := r.componentKeyMap[comp.ComponentKey]; exists {
		return ErrAlreadyExists
	}
	now := time.Now().UTC()
	comp.CreatedAt = now
	comp.UpdatedAt = now

	cp := *comp
	r.components[comp.ID] = &cp
	r.componentKeyMap[comp.ComponentKey] = comp.ID
	return nil
}

func (r *memoryPackageRepo) GetServiceComponent(ctx context.Context, id uuid.UUID) (*models.ServiceComponent, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	comp, ok := r.components[id]
	if !ok {
		return nil, ErrNotFound
	}
	cp := *comp
	return &cp, nil
}

func (r *memoryPackageRepo) GetServiceComponentByKey(ctx context.Context, key string) (*models.ServiceComponent, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	id, ok := r.componentKeyMap[key]
	if !ok {
		return nil, ErrNotFound
	}
	comp := r.components[id]
	cp := *comp
	return &cp, nil
}

func (r *memoryPackageRepo) ListServiceComponents(ctx context.Context, onlyActive bool) ([]*models.ServiceComponent, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	res := make([]*models.ServiceComponent, 0, len(r.components))
	for _, c := range r.components {
		if !onlyActive || c.IsActive {
			cp := *c
			res = append(res, &cp)
		}
	}
	return res, nil
}

func (r *memoryPackageRepo) UpdateServiceComponent(ctx context.Context, comp *models.ServiceComponent) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	existing, ok := r.components[comp.ID]
	if !ok {
		return ErrNotFound
	}
	comp.UpdatedAt = time.Now().UTC()
	comp.CreatedAt = existing.CreatedAt

	cp := *comp
	r.components[comp.ID] = &cp
	return nil
}

func (r *memoryPackageRepo) DeleteServiceComponent(ctx context.Context, id uuid.UUID) (bool, error) {
	r.mu.Lock()
	defer r.mu.Unlock()

	existing, ok := r.components[id]
	if !ok {
		return false, ErrNotFound
	}

	// Check if used in listing offerings or selected components
	used := false
	for _, lc := range r.listingComponents {
		if lc.ComponentID == id {
			used = true
			break
		}
	}
	if !used {
		for _, ocomps := range r.selectedComponents {
			for _, oc := range ocomps {
				if oc.ComponentID == id {
					used = true
					break
				}
			}
			if used {
				break
			}
		}
	}

	if used {
		now := time.Now().UTC()
		existing.IsActive = false
		existing.DeletedAt = &now
		existing.UpdatedAt = now
		return false, nil // soft-archived
	}

	delete(r.components, id)
	delete(r.componentKeyMap, existing.ComponentKey)
	return true, nil // hard-deleted
}

// Component Mappings
func (r *memoryPackageRepo) MapComponentToService(ctx context.Context, mapping *models.ServiceComponentMapping) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	if mapping.ID == uuid.Nil {
		mapping.ID = uuid.New()
	}
	mapping.CreatedAt = time.Now().UTC()
	if !mapping.AllowVendorInclusion && !mapping.AllowVendorOptional && !mapping.AllowCustomerArranged && !mapping.AllowExclusion {
		mapping.AllowVendorInclusion = true
		mapping.AllowVendorOptional = true
		mapping.AllowCustomerArranged = true
		mapping.AllowExclusion = true
	}
	key := mapping.MainServiceID.String() + "_" + mapping.ComponentID.String()

	cp := *mapping
	r.mappings[key] = &cp
	return nil
}

func (r *memoryPackageRepo) ListComponentsForService(ctx context.Context, serviceID uuid.UUID) ([]*models.ServiceComponentMapping, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	var res []*models.ServiceComponentMapping
	prefix := serviceID.String() + "_"
	for k, m := range r.mappings {
		if len(k) >= len(prefix) && k[:len(prefix)] == prefix {
			cp := *m
			if comp, exists := r.components[m.ComponentID]; exists {
				compCopy := *comp
				cp.Component = &compCopy
			}
			res = append(res, &cp)
		}
	}
	return res, nil
}

func (r *memoryPackageRepo) RemoveComponentFromService(ctx context.Context, serviceID, componentID uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	key := serviceID.String() + "_" + componentID.String()
	delete(r.mappings, key)
	return nil
}

func (r *memoryPackageRepo) ListServicesForComponent(ctx context.Context, componentID uuid.UUID) ([]map[string]interface{}, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var list []map[string]interface{}
	for _, m := range r.mappings {
		if m.ComponentID == componentID {
			list = append(list, map[string]interface{}{
				"id":              m.ID.String(),
				"main_service_id": m.MainServiceID.String(),
				"component_id":    m.ComponentID.String(),
				"is_mandatory":    m.IsMandatory,
				"price_control":   m.PriceControl,
			})
		}
	}
	return list, nil
}

// Requirement Fields
func (r *memoryPackageRepo) CreateRequirementField(ctx context.Context, field *models.ComponentRequirementField) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	if field.ID == uuid.Nil {
		field.ID = uuid.New()
	}
	field.CreatedAt = time.Now().UTC()
	cp := *field
	r.requirementFields[field.ID] = &cp
	return nil
}

func (r *memoryPackageRepo) ListRequirementFields(ctx context.Context, componentID uuid.UUID) ([]*models.ComponentRequirementField, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	var res []*models.ComponentRequirementField
	for _, f := range r.requirementFields {
		if f.ComponentID == componentID {
			cp := *f
			res = append(res, &cp)
		}
	}
	return res, nil
}

func (r *memoryPackageRepo) DeleteRequirementField(ctx context.Context, id uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	delete(r.requirementFields, id)
	return nil
}

func (r *memoryPackageRepo) UpdateRequirementField(ctx context.Context, field *models.ComponentRequirementField) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	existing, ok := r.requirementFields[field.ID]
	if !ok {
		return errors.New("requirement field not found")
	}
	field.ComponentID = existing.ComponentID
	field.CreatedAt = existing.CreatedAt
	cp := *field
	r.requirementFields[field.ID] = &cp
	return nil
}

func (r *memoryPackageRepo) ReorderRequirementFields(ctx context.Context, componentID uuid.UUID, fieldIDs []uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	for idx, fid := range fieldIDs {
		if f, ok := r.requirementFields[fid]; ok && f.ComponentID == componentID {
			f.SortOrder = idx
		}
	}
	return nil
}

// Vendor Listing Components
func (r *memoryPackageRepo) SaveVendorListingComponent(ctx context.Context, vlc *models.VendorListingComponent) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	if vlc.ID == uuid.Nil {
		vlc.ID = uuid.New()
	}
	now := time.Now().UTC()
	if vlc.CreatedAt.IsZero() {
		vlc.CreatedAt = now
	}
	vlc.UpdatedAt = now

	key := vlc.ListingID.String() + "_" + vlc.ComponentID.String()
	cp := *vlc
	r.listingComponents[key] = &cp
	return nil
}

func (r *memoryPackageRepo) ListComponentsForListing(ctx context.Context, listingID uuid.UUID) ([]*models.VendorListingComponent, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	var res []*models.VendorListingComponent
	prefix := listingID.String() + "_"
	for k, v := range r.listingComponents {
		if len(k) >= len(prefix) && k[:len(prefix)] == prefix {
			cp := *v
			if comp, exists := r.components[v.ComponentID]; exists {
				compCopy := *comp
				cp.Component = &compCopy
			}
			res = append(res, &cp)
		}
	}
	return res, nil
}

// Master Orders
func (r *memoryPackageRepo) CreateMasterOrder(ctx context.Context, mo *models.MasterOrder) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	if mo.ID == uuid.Nil {
		mo.ID = uuid.New()
	}
	now := time.Now().UTC()
	mo.CreatedAt = now
	mo.UpdatedAt = now

	cp := *mo
	r.masterOrders[mo.ID] = &cp
	return nil
}

func (r *memoryPackageRepo) GetMasterOrder(ctx context.Context, id uuid.UUID) (*models.MasterOrder, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	mo, ok := r.masterOrders[id]
	if !ok {
		return nil, ErrNotFound
	}
	cp := *mo
	return &cp, nil
}

func (r *memoryPackageRepo) FindMasterOrderByIdempotencyKey(_ context.Context, customerID uuid.UUID, idempotencyKey string) (*models.MasterOrder, error) {
	if idempotencyKey == "" {
		return nil, ErrNotFound
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	for _, mo := range r.masterOrders {
		if mo.CustomerID == customerID && mo.IdempotencyKey == idempotencyKey {
			cp := *mo
			return &cp, nil
		}
	}
	return nil, ErrNotFound
}

func (r *memoryPackageRepo) UpdateMasterOrderPaymentStatus(_ context.Context, masterOrderID uuid.UUID, status, paymentReference string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	mo, ok := r.masterOrders[masterOrderID]
	if !ok {
		return ErrNotFound
	}
	mo.PaymentStatus = status
	if paymentReference != "" {
		mo.PaymentReference = paymentReference
	}
	mo.UpdatedAt = time.Now().UTC()
	return nil
}

func (r *memoryPackageRepo) ListCustomerMasterOrders(ctx context.Context, customerID uuid.UUID) ([]*models.MasterOrder, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	var res []*models.MasterOrder
	for _, mo := range r.masterOrders {
		if mo.CustomerID == customerID {
			cp := *mo
			res = append(res, &cp)
		}
	}
	return res, nil
}

// Order Selected Components
func (r *memoryPackageRepo) SaveOrderSelectedComponents(ctx context.Context, orderID uuid.UUID, components []*models.OrderSelectedComponent) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	now := time.Now().UTC()
	copied := make([]*models.OrderSelectedComponent, len(components))
	for i, c := range components {
		if c.ID == uuid.Nil {
			c.ID = uuid.New()
		}
		c.OrderID = orderID
		c.CreatedAt = now
		if len(c.CustomerInputs) == 0 {
			c.CustomerInputs = json.RawMessage("{}")
		}
		if len(c.VendorFulfillmentDetails) == 0 {
			c.VendorFulfillmentDetails = json.RawMessage("{}")
		}
		cp := *c
		copied[i] = &cp
	}
	r.selectedComponents[orderID] = copied
	return nil
}

func (r *memoryPackageRepo) ListOrderSelectedComponents(ctx context.Context, orderID uuid.UUID) ([]*models.OrderSelectedComponent, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	comps, ok := r.selectedComponents[orderID]
	if !ok {
		return []*models.OrderSelectedComponent{}, nil
	}
	res := make([]*models.OrderSelectedComponent, len(comps))
	for i, c := range comps {
		cp := *c
		res[i] = &cp
	}
	return res, nil
}

func (r *memoryPackageRepo) UpdateOrderComponentFulfillment(ctx context.Context, orderID, componentID uuid.UUID, details json.RawMessage, submittedBy uuid.UUID) (*models.OrderSelectedComponent, error) {
	r.mu.Lock()
	defer r.mu.Unlock()

	comps, ok := r.selectedComponents[orderID]
	if !ok {
		return nil, ErrNotFound
	}
	now := time.Now().UTC()
	for i, c := range comps {
		if c.ComponentID == componentID {
			if len(details) == 0 {
				details = json.RawMessage("{}")
			}
			comps[i].VendorFulfillmentDetails = append([]byte(nil), details...)
			comps[i].VendorFulfillmentSubmittedAt = &now
			sid := submittedBy
			comps[i].VendorFulfillmentSubmittedBy = &sid
			cp := *comps[i]
			return &cp, nil
		}
	}
	return nil, ErrNotFound
}

// Dynamic Stages
func (r *memoryPackageRepo) CreateOrderStageInstances(ctx context.Context, stages []*models.OrderStageInstance) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	if len(stages) == 0 {
		return nil
	}
	orderID := stages[0].OrderID
	now := time.Now().UTC()

	copied := make([]*models.OrderStageInstance, len(stages))
	for i, s := range stages {
		if s.ID == uuid.Nil {
			s.ID = uuid.New()
		}
		s.CreatedAt = now
		cp := *s
		copied[i] = &cp
	}
	r.stageInstances[orderID] = copied
	return nil
}

func (r *memoryPackageRepo) ListOrderStageInstances(ctx context.Context, orderID uuid.UUID) ([]*models.OrderStageInstance, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	stages, ok := r.stageInstances[orderID]
	if !ok {
		return []*models.OrderStageInstance{}, nil
	}
	res := make([]*models.OrderStageInstance, len(stages))
	for i, s := range stages {
		cp := *s
		res[i] = &cp
	}
	return res, nil
}

func (r *memoryPackageRepo) UpdateOrderStageStatus(ctx context.Context, stageID uuid.UUID, status string, completedBy *uuid.UUID, metadata json.RawMessage) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	for _, stages := range r.stageInstances {
		for _, s := range stages {
			if s.ID == stageID {
				s.Status = status
				if status == models.StageStatusCompleted {
					now := time.Now().UTC()
					s.CompletedAt = &now
					s.CompletedBy = completedBy
				}
				if len(metadata) > 0 {
					s.Metadata = metadata
				}
				return nil
			}
		}
	}
	return ErrNotFound
}

// Fulfillment Trips
func (r *memoryPackageRepo) CreateFulfillmentTrip(ctx context.Context, trip *models.OrderFulfillmentTrip) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	if trip.ID == uuid.Nil {
		trip.ID = uuid.New()
	}
	trip.CreatedAt = time.Now().UTC()
	cp := *trip
	r.fulfillmentTrips[trip.ID] = &cp
	return nil
}

func (r *memoryPackageRepo) GetFulfillmentTrip(ctx context.Context, tripID uuid.UUID) (*models.OrderFulfillmentTrip, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	t, ok := r.fulfillmentTrips[tripID]
	if !ok {
		return nil, ErrNotFound
	}
	cp := *t
	return &cp, nil
}

func (r *memoryPackageRepo) ListFulfillmentTrips(ctx context.Context, orderID uuid.UUID) ([]*models.OrderFulfillmentTrip, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	var res []*models.OrderFulfillmentTrip
	for _, t := range r.fulfillmentTrips {
		if t.OrderID == orderID {
			cp := *t
			res = append(res, &cp)
		}
	}
	return res, nil
}

func (r *memoryPackageRepo) UpdateFulfillmentTripStatus(ctx context.Context, tripID uuid.UUID, status string, proofPhotos json.RawMessage) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	t, ok := r.fulfillmentTrips[tripID]
	if !ok {
		return ErrNotFound
	}
	t.TripStatus = status
	now := time.Now().UTC()
	if status == models.TripStatusInTransit && t.DepartedAt == nil {
		t.DepartedAt = &now
	}
	if status == models.TripStatusDelivered && t.DeliveredAt == nil {
		t.DeliveredAt = &now
	}
	if len(proofPhotos) > 0 {
		t.ProofPhotos = proofPhotos
	}
	return nil
}

// Additional Requests (Foundations for Phase 6)
func (r *memoryPackageRepo) CreateAdditionalRequest(ctx context.Context, req *models.OrderAdditionalRequest) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	if req.ID == uuid.Nil {
		req.ID = uuid.New()
	}
	req.CreatedAt = time.Now().UTC()
	cp := *req
	r.additionalRequests[req.ID] = &cp
	return nil
}

func (r *memoryPackageRepo) GetAdditionalRequest(ctx context.Context, reqID uuid.UUID) (*models.OrderAdditionalRequest, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	req, ok := r.additionalRequests[reqID]
	if !ok {
		return nil, ErrNotFound
	}
	cp := *req
	return &cp, nil
}

func (r *memoryPackageRepo) ListAdditionalRequests(ctx context.Context, orderID uuid.UUID) ([]*models.OrderAdditionalRequest, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	var res []*models.OrderAdditionalRequest
	for _, req := range r.additionalRequests {
		if req.OrderID == orderID {
			cp := *req
			res = append(res, &cp)
		}
	}
	return res, nil
}

func (r *memoryPackageRepo) UpdateAdditionalRequestStatus(ctx context.Context, reqID uuid.UUID, status string, resolutionMode string, fee float64, auxiliaryVendorID *uuid.UUID) error {
	r.mu.Lock()
	defer r.mu.Unlock()

	req, ok := r.additionalRequests[reqID]
	if !ok {
		return ErrNotFound
	}
	req.Status = status
	if resolutionMode != "" {
		req.ResolutionMode = resolutionMode
	}
	if fee > 0 {
		req.AdditionalFee = fee
	}
	if auxiliaryVendorID != nil {
		req.AuxiliaryVendorID = auxiliaryVendorID
	}
	if status == models.RequestStatusResolved {
		now := time.Now().UTC()
		req.ResolvedAt = &now
	}
	return nil
}

func (r *memoryPackageRepo) ListIncidentSupportServices(ctx context.Context, onlyActive bool) ([]*models.IncidentSupportService, error) {
	return []*models.IncidentSupportService{
		{
			ID:          uuid.New(),
			ServiceCode: "mechanic_assistance",
			DisplayName: "Mechanic Assistance",
			Description: "Immediate roadside mechanic diagnosis and repair",
			IconName:    "car_repair",
			IsActive:    true,
			SortOrder:   1,
		},
		{
			ID:          uuid.New(),
			ServiceCode: "towing_service",
			DisplayName: "Emergency Towing Service",
			Description: "Heavy-duty transit breakdown towing",
			IconName:    "local_shipping",
			IsActive:    true,
			SortOrder:   2,
		},
	}, nil
}

func (r *memoryPackageRepo) GetIncidentSupportServicesForService(ctx context.Context, serviceID uuid.UUID) ([]*models.MainServiceIncidentMapping, error) {
	incidents, _ := r.ListIncidentSupportServices(ctx, true)
	var list []*models.MainServiceIncidentMapping
	for _, inc := range incidents {
		list = append(list, &models.MainServiceIncidentMapping{
			ID:                uuid.New(),
			MainServiceID:     serviceID,
			IncidentServiceID: inc.ID,
			IncidentService:   inc,
			SuggestionTrigger: "CHECKOUT",
			PromptHeadline:    "Need Emergency Assistance?",
			PromptMessage:     "Would you like to book breakdown or repair assistance?",
			IsActive:          true,
			CreatedAt:         time.Now().UTC(),
		})
	}
	return list, nil
}

func (r *memoryPackageRepo) MapIncidentServiceToMainService(ctx context.Context, mapping *models.MainServiceIncidentMapping) error {
	return nil
}

func (r *memoryPackageRepo) RemoveIncidentServiceFromMainService(ctx context.Context, mainServiceID, incidentServiceID uuid.UUID) error {
	return nil
}

// Listing Variations
func (r *memoryPackageRepo) SaveListingVariations(ctx context.Context, listingID uuid.UUID, variations []*models.ListingVariation) ([]*models.ListingVariation, error) {
	r.mu.Lock()
	defer r.mu.Unlock()

	now := time.Now().UTC()
	out := make([]*models.ListingVariation, 0, len(variations))
	for idx, v := range variations {
		if v == nil {
			continue
		}
		cp := *v
		if cp.ID == uuid.Nil {
			cp.ID = uuid.New()
		}
		cp.ListingID = listingID
		if cp.MinOrderQuantity <= 0 {
			cp.MinOrderQuantity = 1
		}
		if cp.StockTrackingMode == "" {
			cp.StockTrackingMode = "tracked"
		}
		if len(cp.Attributes) == 0 {
			cp.Attributes = json.RawMessage(`{}`)
		}
		cp.SortOrder = idx
		if cp.CreatedAt.IsZero() {
			cp.CreatedAt = now
		}
		cp.UpdatedAt = now
		cp.DeletedAt = nil
		out = append(out, &cp)
	}
	r.listingVariations[listingID] = out
	return out, nil
}

func (r *memoryPackageRepo) ListVariationsForListing(ctx context.Context, listingID uuid.UUID) ([]*models.ListingVariation, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	src := r.listingVariations[listingID]
	out := make([]*models.ListingVariation, 0, len(src))
	for _, v := range src {
		if v.DeletedAt == nil {
			cp := *v
			out = append(out, &cp)
		}
	}
	return out, nil
}

func (r *memoryPackageRepo) ListVariationsForListings(ctx context.Context, listingIDs []uuid.UUID) (map[uuid.UUID][]*models.ListingVariation, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	res := make(map[uuid.UUID][]*models.ListingVariation, len(listingIDs))
	for _, lid := range listingIDs {
		for _, v := range r.listingVariations[lid] {
			if v.DeletedAt == nil && v.IsActive {
				cp := *v
				res[lid] = append(res[lid], &cp)
			}
		}
	}
	return res, nil
}

func (r *memoryPackageRepo) GetListingVariation(ctx context.Context, variationID uuid.UUID) (*models.ListingVariation, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()

	for _, list := range r.listingVariations {
		for _, v := range list {
			if v.ID == variationID && v.DeletedAt == nil {
				cp := *v
				return &cp, nil
			}
		}
	}
	return nil, ErrNotFound
}

import 'package:flutter/foundation.dart';

class PartnerAddonSelection {
  final String componentId;
  final String componentName;
  final String addonServiceId;
  final String partnerVendorId;
  final String partnerVendorName;
  final String partnerListingId;
  final String partnerListingTitle;
  final double unitPrice;
  final String pricingUnit;
  final double? distanceKm;
  final String? imageUrl;

  const PartnerAddonSelection({
    required this.componentId,
    required this.componentName,
    required this.addonServiceId,
    required this.partnerVendorId,
    required this.partnerVendorName,
    required this.partnerListingId,
    required this.partnerListingTitle,
    required this.unitPrice,
    this.pricingUnit = 'trip',
    this.distanceKm,
    this.imageUrl,
  });

  Map<String, dynamic> toCheckoutItemJson(int parentItemIndex) {
    return {
      'listing_id': partnerListingId,
      'quantity': 1.0,
      'selected_component_ids': const <String>[],
      'customer_inputs': <String, dynamic>{},
      'delivery_distance_km': distanceKm ?? 5.0,
      'stack_role': 'addon_partner',
      'parent_item_index': parentItemIndex,
      'linked_component_id': componentId,
    };
  }
}

class CartItem {
  final String id;
  final String listingId;
  final String listingTitle;
  final String vendorId;
  final String vendorName;
  double quantity;
  final double unitPrice;
  final double moq;
  final double? maxOrderQuantity;
  double? availableStock;
  final String stockTrackingMode;
  final double quantityStep;
  final String? categoryId;
  final String listingType;
  final String? rentalStartAt;
  final String? rentalEndAt;
  final String pricingUnit;
  final Set<String> selectedComponentIds;
  final Set<String> customerArrangedComponentIds;
  final List<Map<String, dynamic>> selectedComponents;
  final List<Map<String, dynamic>> excludedComponents;
  final Map<String, dynamic> customerInputs;
  final List<PartnerAddonSelection> attachedPartnerAddons;
  final String? variationId;
  final String? variationLabel;
  double deliveryDistanceKm;
  Map<String, dynamic>? latestQuote;

  CartItem({
    required this.id,
    required this.listingId,
    required this.listingTitle,
    required this.vendorId,
    required this.vendorName,
    required this.quantity,
    required this.unitPrice,
    this.moq = 1.0,
    this.maxOrderQuantity,
    this.availableStock,
    this.stockTrackingMode = 'tracked',
    this.quantityStep = 1.0,
    this.categoryId,
    this.listingType = 'direct_order',
    this.rentalStartAt,
    this.rentalEndAt,
    required this.pricingUnit,
    required this.selectedComponentIds,
    this.customerArrangedComponentIds = const {},
    required this.selectedComponents,
    this.excludedComponents = const [],
    required this.customerInputs,
    this.attachedPartnerAddons = const [],
    this.variationId,
    this.variationLabel,
    this.deliveryDistanceKm = 10.0,
    this.latestQuote,
  });

  double? get effectiveMaxQuantity {
    double? cap = maxOrderQuantity;
    if (stockTrackingMode == 'tracked' && availableStock != null) {
      if (cap == null || availableStock! < cap) {
        cap = availableStock;
      }
    }
    return cap;
  }

  Map<String, dynamic> toCheckoutJson() {
    return {
      'listing_id': listingId,
      'quantity': quantity,
      'selected_component_ids': selectedComponentIds.toList(),
      if (customerArrangedComponentIds.isNotEmpty)
        'customer_arranged_component_ids':
            customerArrangedComponentIds.toList(),
      'customer_inputs': customerInputs,
      'delivery_distance_km': deliveryDistanceKm,
      if (rentalStartAt != null) 'rental_start_at': rentalStartAt,
      if (rentalEndAt != null) 'rental_end_at': rentalEndAt,
      'stack_role': 'primary',
      if (variationId != null && variationId!.isNotEmpty)
        'variation_id': variationId,
      if (variationLabel != null && variationLabel!.isNotEmpty)
        'variation_label': variationLabel,
    };
  }

  double get partnerAddonsTotal =>
      attachedPartnerAddons.fold(0.0, (sum, a) => sum + a.unitPrice);
}

class CartService extends ChangeNotifier {
  static final CartService instance = CartService._internal();
  CartService._internal();

  final List<CartItem> _items = [];

  List<CartItem> get items => List.unmodifiable(_items);

  int get itemCount => _items.length;

  bool get isEmpty => _items.isEmpty;

  bool get isNotEmpty => _items.isNotEmpty;

  // Group items by Vendor ID
  Map<String, List<CartItem>> get itemsByVendor {
    final Map<String, List<CartItem>> map = {};
    for (var it in _items) {
      map.putIfAbsent(it.vendorId, () => []).add(it);
    }
    return map;
  }

  void addItem(CartItem item) {
    // Check if identical item already exists (same listing & same selected components)
    final existingIdx = _items.indexWhere((it) =>
        it.listingId == item.listingId &&
        setEquals(it.selectedComponentIds, item.selectedComponentIds) &&
        setEquals(it.customerArrangedComponentIds,
            item.customerArrangedComponentIds) &&
        it.rentalStartAt == item.rentalStartAt &&
        it.rentalEndAt == item.rentalEndAt);

    if (existingIdx >= 0) {
      final existing = _items[existingIdx];
      var mergedQty = existing.quantity + item.quantity;
      if (item.availableStock != null) {
        existing.availableStock = item.availableStock;
      }
      final cap = existing.effectiveMaxQuantity ?? item.effectiveMaxQuantity;
      if (cap != null && cap > 0 && mergedQty > cap) {
        mergedQty = cap;
      }
      existing.quantity = mergedQty;
      existing.latestQuote = item.latestQuote;
    } else {
      _items.add(item);
    }
    notifyListeners();
  }

  void updateQuantity(String itemId, double newQuantity) {
    final idx = _items.indexWhere((it) => it.id == itemId);
    if (idx >= 0) {
      if (newQuantity <= 0) {
        _items.removeAt(idx);
      } else {
        final item = _items[idx];
        var clamped = newQuantity < item.moq ? item.moq : newQuantity;
        final cap = item.effectiveMaxQuantity;
        if (cap != null && cap > 0 && clamped > cap) {
          clamped = cap;
        }
        item.quantity = clamped;
      }
      notifyListeners();
    }
  }

  void updateItemQuantityAndQuote(
      String itemId, double newQuantity, Map<String, dynamic>? newQuote) {
    final idx = _items.indexWhere((it) => it.id == itemId);
    if (idx >= 0) {
      if (newQuantity <= 0) {
        _items.removeAt(idx);
      } else {
        final item = _items[idx];
        var clamped = newQuantity < item.moq ? item.moq : newQuantity;
        final cap = item.effectiveMaxQuantity;
        if (cap != null && cap > 0 && clamped > cap) {
          clamped = cap;
        }
        item.quantity = clamped;
        if (newQuote != null) {
          item.latestQuote = newQuote;
        }
      }
      notifyListeners();
    }
  }

  void replaceItem(String oldItemId, CartItem replacement) {
    final idx = _items.indexWhere((it) => it.id == oldItemId);
    if (idx >= 0) {
      _items[idx] = replacement;
    } else {
      _items.add(replacement);
    }
    notifyListeners();
  }

  void removeItem(String itemId) {
    _items.removeWhere((it) => it.id == itemId);
    notifyListeners();
  }

  void updateQuote(String itemId, Map<String, dynamic> quote) {
    final idx = _items.indexWhere((it) => it.id == itemId);
    if (idx >= 0) {
      _items[idx].latestQuote = quote;
      notifyListeners();
    }
  }

  void clearCart() {
    _items.clear();
    notifyListeners();
  }

  double get estimatedTotal {
    double total = 0.0;
    for (var it in _items) {
      final gTotal = (it.latestQuote?['grand_total'] ??
          it.latestQuote?['total_amount']) as num?;
      if (gTotal != null) {
        total += gTotal.toDouble();
      } else {
        total += it.quantity * it.unitPrice;
      }
      total += it.partnerAddonsTotal;
    }
    return total;
  }

  /// Builds the flattened checkout items list for POST /api/v1/orders/checkout,
  /// linking any attached partner add-on orders to their primary item index.
  List<Map<String, dynamic>> buildStackCheckoutItems() {
    final result = <Map<String, dynamic>>[];
    for (final it in _items) {
      final primaryIndex = result.length;
      result.add(it.toCheckoutJson());
      for (final partner in it.attachedPartnerAddons) {
        result.add(partner.toCheckoutItemJson(primaryIndex));
      }
    }
    return result;
  }
}

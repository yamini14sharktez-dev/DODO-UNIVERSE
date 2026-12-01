import 'dart:convert';
import 'package:flutter/foundation.dart';

class CartItem {
  final String id;
  final String listingId;
  final String listingTitle;
  final String vendorId;
  final String vendorName;
  double quantity;
  final double unitPrice;
  final double moq;
  final String pricingUnit;
  final Set<String> selectedComponentIds;
  final List<Map<String, dynamic>> selectedComponents;
  final Map<String, dynamic> customerInputs;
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
    required this.pricingUnit,
    required this.selectedComponentIds,
    required this.selectedComponents,
    required this.customerInputs,
    this.deliveryDistanceKm = 10.0,
    this.latestQuote,
  });

  Map<String, dynamic> toCheckoutJson() {
    return {
      'listing_id': listingId,
      'quantity': quantity,
      'selected_component_ids': selectedComponentIds.toList(),
      'customer_inputs': customerInputs,
      'delivery_distance_km': deliveryDistanceKm,
    };
  }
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
        setEquals(it.selectedComponentIds, item.selectedComponentIds));

    if (existingIdx >= 0) {
      _items[existingIdx].quantity += item.quantity;
      _items[existingIdx].latestQuote = item.latestQuote;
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
        _items[idx].quantity = newQuantity;
      }
      notifyListeners();
    }
  }

  void updateItemQuantityAndQuote(String itemId, double newQuantity, Map<String, dynamic>? newQuote) {
    final idx = _items.indexWhere((it) => it.id == itemId);
    if (idx >= 0) {
      if (newQuantity <= 0) {
        _items.removeAt(idx);
      } else {
        _items[idx].quantity = newQuantity;
        if (newQuote != null) {
          _items[idx].latestQuote = newQuote;
        }
      }
      notifyListeners();
    }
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
      final gTotal = (it.latestQuote?['grand_total'] ?? it.latestQuote?['total_amount']) as num?;
      if (gTotal != null) {
        total += gTotal.toDouble();
      } else {
        total += it.quantity * it.unitPrice;
      }
    }
    return total;
  }
}

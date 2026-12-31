import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/cart/cart_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/listing_image_gallery.dart';
import '../cart/multi_vendor_cart_screen.dart';
import 'alternative_vendors_sheet.dart';
import 'partner_addon_vendor_sheet.dart';

class ProductOrderSheet extends StatefulWidget {
  final Map<String, dynamic> listing;
  final VoidCallback onOrderPlaced;
  final ApiClient? apiClient;

  const ProductOrderSheet({
    super.key,
    required this.listing,
    required this.onOrderPlaced,
    this.apiClient,
  });

  @override
  State<ProductOrderSheet> createState() => _ProductOrderSheetState();
}

class _ProductOrderSheetState extends State<ProductOrderSheet> {
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  late Map<String, dynamic> _activeListing;
  late double _quantity;
  late double _moq;
  double? _maxQty;
  double? _availableStock;
  double? _explicitMaxOrderQty;
  String _stockTrackingMode = 'tracked';
  double _quantityStep = 1.0;
  String? _qtyValidationError;
  String? _stockBlockedReason;
  late double _unitPrice;
  List<Map<String, dynamic>> _variations = [];
  Map<String, dynamic>? _selectedVariation;
  double _distanceKm = 10.0;
  int _currentStep = 0;
  bool _isCustomQuantity = false;
  double? _selectedLotBase;
  late final TextEditingController _qtyCtrl;
  late List<double> _quantityPresets;

  bool _loadingComponents = true;
  List<Map<String, dynamic>> _availableComponents = [];
  final Set<String> _selectedComponentIds = {};
  final Set<String> _customerArrangedComponentIds = {};
  final Map<String, PartnerAddonSelection> _partnerAddons = {};
  final Map<String, PartnerAddonSelection> _suggestedPartners = {};
  final Set<String> _selfArrangedPartnerIds = {};
  final Map<String, dynamic> _customerInputs = {};

  Map<String, dynamic>? _liveQuote;
  String? _quoteError;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    _activeListing = Map<String, dynamic>.from(widget.listing);
    _qtyCtrl = TextEditingController();
    _initFromListing(_activeListing, resetQty: true);
    _loadComponents();
  }

  String _fmtQty(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);

  void _initFromListing(Map<String, dynamic> listing, {bool resetQty = false}) {
    final unit = (listing['pricing_unit']?.toString() ?? 'unit').trim();
    final lType =
        (listing['listing_type']?.toString() ?? 'direct_order').toLowerCase();
    final rawMode = listing['stock_tracking_mode']?.toString().trim() ?? '';
    _stockTrackingMode = rawMode.isNotEmpty
        ? rawMode
        : ((lType == 'appointment_booking' ||
                lType == 'direct_enquiry' ||
                lType == 'bookable_service')
            ? 'untracked'
            : 'tracked');

    final rawVars = listing['variations'] as List?;
    _variations = rawVars == null
        ? []
        : rawVars
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((e) => e['is_active'] != false)
            .toList();
    if (_variations.isNotEmpty) {
      final prevId = _selectedVariation?['id']?.toString();
      _selectedVariation = _variations.firstWhere(
        (v) => prevId != null && v['id']?.toString() == prevId,
        orElse: () => _variations.first,
      );
    } else {
      _selectedVariation = null;
    }

    final finP = (listing['final_price'] as num?)?.toDouble();
    final regP = (listing['regular_price'] as num?)?.toDouble();
    final uPrice = (listing['unit_price'] as num?)?.toDouble() ?? 0.0;
    final varPrice = (_selectedVariation?['unit_price'] as num?)?.toDouble();
    _unitPrice = (varPrice != null && varPrice > 0)
        ? varPrice
        : (finP ?? (regP ?? uPrice));
    final rawDist =
        (listing['distance_km'] ?? listing['delivery_distance_km']) as num?;
    if (rawDist != null && rawDist > 0) {
      _distanceKm = rawDist.toDouble();
    }

    final varMoq =
        (_selectedVariation?['min_order_quantity'] as num?)?.toDouble();
    _moq = (varMoq != null && varMoq > 0)
        ? varMoq
        : ((listing['min_order_quantity'] as num?)?.toDouble() ?? 1.0);
    if (_moq <= 0) _moq = 1.0;

    _explicitMaxOrderQty = (listing['max_order_quantity'] as num?)?.toDouble();
    if (_explicitMaxOrderQty != null && _explicitMaxOrderQty! <= 0) {
      _explicitMaxOrderQty = null;
    }

    final varStock =
        (_selectedVariation?['available_stock'] as num?)?.toDouble();
    _availableStock =
        varStock ?? (listing['available_stock'] as num?)?.toDouble();
    final rawStep = (listing['quantity_step'] as num?)?.toDouble() ?? 1.0;
    _quantityStep = rawStep > 0 ? rawStep : 1.0;
    if (unit.toLowerCase().startsWith('lot') && _quantityStep < 1.0) {
      _quantityStep = 1.0;
    }

    double? cap = _explicitMaxOrderQty;
    if (_stockTrackingMode == 'tracked' &&
        _availableStock != null &&
        _availableStock! > 0) {
      if (cap == null || _availableStock! < cap) {
        cap = _availableStock!;
      }
    }
    _maxQty = cap;

    _stockBlockedReason = null;
    if (_stockTrackingMode == 'tracked') {
      if (_availableStock == null) {
        _stockBlockedReason =
            'Stock is not configured by the vendor yet. This item cannot be ordered right now.';
      } else if (_availableStock! <= 0) {
        _stockBlockedReason =
            'Out of stock. Select another eligible vendor below.';
      } else if (_availableStock! < _moq) {
        _stockBlockedReason =
            'Only ${_fmtQty(_availableStock!)} $unit available (minimum order is ${_fmtQty(_moq)} $unit).';
      }
    }

    if (resetQty) {
      _quantity = _moq;
    } else if (_quantity < _moq) {
      _quantity = _moq;
    }
    _qtyCtrl.text = _fmtQty(_quantity);
    _quantityPresets = _resolveQuantityPresets();
    if (resetQty && _quantityPresets.isNotEmpty) {
      _selectedLotBase = _quantityPresets.first;
      _quantity = _initialQtyForLot(_selectedLotBase!);
      _qtyCtrl.text = _fmtQty(_quantity);
    } else if (_quantityPresets.isNotEmpty &&
        !_isCustomQuantity &&
        _selectedLotBase == null) {
      _selectedLotBase = _quantityPresets.first;
    }
    _isCustomQuantity = _quantityPresets.isEmpty;
    _validateQuantityValue(_quantity);
  }

  double _initialQtyForLot(double lotSize) {
    if (lotSize <= 0) return _moq;
    if (lotSize >= _moq) return lotSize;
    final mult = (_moq / lotSize).ceil();
    return mult * lotSize;
  }

  List<double> _resolveQuantityPresets() {
    dynamic raw = _activeListing['service_rules'] is Map
        ? (_activeListing['service_rules'] as Map)['quantity_presets']
        : null;
    raw ??= _activeListing['quantity_presets'];
    if (raw == null &&
        _activeListing['category'] is Map &&
        (_activeListing['category'] as Map)['booking_rules'] is Map) {
      raw = ((_activeListing['category'] as Map)['booking_rules']
          as Map)['quantity_presets'];
    }
    final parsed = <double>[];
    if (raw is List) {
      for (final v in raw) {
        final n = (v is num) ? v.toDouble() : double.tryParse(v.toString());
        if (n != null && n > 0) {
          final startQty = _initialQtyForLot(n);
          if (_maxQty == null || startQty <= _maxQty!) {
            if (!parsed.contains(n)) parsed.add(n);
          }
        }
      }
    }
    return parsed;
  }

  String? _validateQuantityValue(double val) {
    final unit = (_activeListing['pricing_unit']?.toString() ?? 'unit').trim();
    if (val <= 0) {
      _qtyValidationError = 'Please enter a valid positive quantity.';
      return _qtyValidationError;
    }
    if (unit.toLowerCase().startsWith('lot') &&
        (val - val.round()).abs() > 0.001) {
      _qtyValidationError =
          'Lot-based listings require whole lots (decimals are not allowed).';
      return _qtyValidationError;
    }
    if (val < _moq - 0.001) {
      _qtyValidationError = 'Minimum order is ${_fmtQty(_moq)} $unit.';
      return _qtyValidationError;
    }
    if (_stockTrackingMode == 'tracked' &&
        _availableStock != null &&
        val > _availableStock! + 0.001) {
      _qtyValidationError =
          'Only ${_fmtQty(_availableStock!)} $unit are available. Please reduce your quantity.';
      return _qtyValidationError;
    }
    if (_explicitMaxOrderQty != null && val > _explicitMaxOrderQty! + 0.001) {
      _qtyValidationError =
          'Maximum order quantity is ${_fmtQty(_explicitMaxOrderQty!)} $unit.';
      return _qtyValidationError;
    }
    if (_quantityStep > 1.0) {
      final rem = (val - _moq) / _quantityStep;
      if ((rem - rem.round()).abs() > 0.001) {
        _qtyValidationError =
            'Please order in increments of ${_fmtQty(_quantityStep)} $unit above ${_fmtQty(_moq)}.';
        return _qtyValidationError;
      }
    }
    _qtyValidationError = null;
    return null;
  }

  void _setQuantity(double nextQty,
      {bool updateText = true, bool clampToMax = true}) {
    var adjusted = nextQty;
    if (clampToMax) {
      adjusted = adjusted < _moq ? _moq : adjusted;
      if (_maxQty != null && adjusted > _maxQty!) {
        adjusted = _maxQty!;
      }
    }
    setState(() {
      _quantity = adjusted;
      _validateQuantityValue(adjusted);
      if (updateText) {
        final str = _fmtQty(adjusted);
        _qtyCtrl.value = TextEditingValue(
          text: str,
          selection: TextSelection.collapsed(offset: str.length),
        );
      }
    });
    if (_qtyValidationError == null && _stockBlockedReason == null) {
      _applyInstantLocalQuote();
      _scheduleQuoteCalculation();
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _qtyCtrl.dispose();
    super.dispose();
  }

  String _componentId(Map<String, dynamic> c) =>
      c['component_id']?.toString() ?? (c['id']?.toString() ?? '');

  String _componentKey(Map<String, dynamic> c) {
    final innerComp = c['component'] is Map ? c['component'] as Map : const {};
    return (c['code'] ?? c['component_key'] ?? innerComp['component_key'] ?? '')
        .toString();
  }

  String _componentDisplayName(Map<String, dynamic> c) {
    final innerComp = c['component'] is Map ? c['component'] as Map : const {};
    final raw = (c['name'] ??
            c['display_name'] ??
            innerComp['display_name'] ??
            _componentKey(c))
        .toString()
        .trim();
    return raw.isNotEmpty ? raw : 'Service';
  }

  String _linkedServiceId(Map<String, dynamic> c) {
    final innerComp = c['component'] is Map
        ? Map<String, dynamic>.from(c['component'] as Map)
        : const <String, dynamic>{};
    return (c['linked_service_id'] ?? innerComp['linked_service_id'] ?? '')
        .toString()
        .trim();
  }

  /// True when Vendor 1 does NOT provide this Add-on Service (either NOT_OFFERED
  /// or synthesized CUSTOMER_ARRANGED) and Admin allows booking a Partner Vendor.
  bool _isPartnerEligibleUnbundled(Map<String, dynamic> c) {
    final mode = _offeringMode(c);
    final notOfferedByVendor = mode == 'NOT_OFFERED' ||
        mode == 'CUSTOMER_ARRANGED' ||
        c['provision_mode'] == 'CUSTOMER_ARRANGED' ||
        c['is_offered'] == false ||
        c['is_enabled'] == false;
    if (!notOfferedByVendor) return false;
    return c['allow_partner_vendor'] == true &&
        _linkedServiceId(c).isNotEmpty;
  }

  bool _isFixedCustomerArranged(Map<String, dynamic> c) {
    if (_isPartnerEligibleUnbundled(c)) return false;
    final mode = _offeringMode(c);
    return mode == 'CUSTOMER_ARRANGED' ||
        c['provision_mode'] == 'CUSTOMER_ARRANGED';
  }

  bool _isCustomerArrangedSelected(Map<String, dynamic> c) {
    if (_isPartnerEligibleUnbundled(c)) {
      return _selfArrangedPartnerIds.contains(_componentId(c));
    }
    return _isFixedCustomerArranged(c) ||
        _customerArrangedComponentIds.contains(_componentId(c));
  }

  bool _isVendorSelected(Map<String, dynamic> c) {
    if (_isPartnerEligibleUnbundled(c)) return false;
    if (_isCustomerArrangedSelected(c)) return false;
    final mode = _offeringMode(c);
    return mode == 'INCLUDED_IN_BASE' ||
        c['is_mandatory'] == true ||
        _selectedComponentIds.contains(_componentId(c));
  }

  String _offeringMode(Map<String, dynamic> c) {
    final isMandatory = c['is_mandatory'] == true;
    return c['offering_mode']?.toString() ??
        (c['provision_mode'] == 'CUSTOMER_ARRANGED'
            ? 'CUSTOMER_ARRANGED'
            : (isMandatory ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON'));
  }

  bool _hasCustomerArrangedFields(Map<String, dynamic> c) {
    final rawFields = (c['requirement_fields'] as List? ?? []).whereType<Map>();
    for (final f in rawFields) {
      final appliesTo = f['applies_to']?.toString() ?? 'ALWAYS';
      if (appliesTo == 'WHEN_CUSTOMER_ARRANGES' ||
          appliesTo == 'RESPONSIBLE_PARTY') {
        return true;
      }
    }
    return false;
  }

  Future<void> _loadComponents() async {
    final listingId = _activeListing['id']?.toString() ?? '';
    if (listingId.isEmpty) {
      setState(() => _loadingComponents = false);
      return;
    }

    try {
      final res = await _api.getListingComponents(listingId);
      final rawList =
          res['components'] as List? ?? (res['items'] as List? ?? []);
      final comps = rawList
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final selected = <String>{};
      final custArranged = <String>{};
      final available = <Map<String, dynamic>>[];

      for (final c in comps) {
        final id = _componentId(c);
        final mode = _offeringMode(c);
        final linkedSvcId = _linkedServiceId(c);
        final isPartnerEligible = _isPartnerEligibleUnbundled(c);
        if (isPartnerEligible) {
          available.add(c);
          _prefetchNearestPartner(
            compId: id,
            compName: _componentDisplayName(c),
            addonServiceId: linkedSvcId,
          );
          continue;
        }
        final isNotOffered = mode == 'NOT_OFFERED' ||
            c['is_offered'] == false ||
            c['is_enabled'] == false;
        if (isNotOffered) {
          continue;
        }

        available.add(c);

        final isIncluded = mode == 'INCLUDED_IN_BASE';
        final isCustomerArranged = mode == 'CUSTOMER_ARRANGED' ||
            c['provision_mode'] == 'CUSTOMER_ARRANGED';

        final isInitiallyVendorSelected = isIncluded ||
            c['is_mandatory'] == true ||
            c['is_default_selected'] == true ||
            (mode == 'OPTIONAL_ADDON' && c['is_default_selected'] != false);

        if (isCustomerArranged && id.isNotEmpty) {
          custArranged.add(id);
          selected.add(id);
        } else if (isInitiallyVendorSelected && id.isNotEmpty) {
          selected.add(id);
        } else if (mode == 'OPTIONAL_ADDON' &&
            _hasCustomerArrangedFields(c) &&
            id.isNotEmpty) {
          custArranged.add(id);
        }
      }

      if (mounted) {
        setState(() {
          _availableComponents = available;
          _selectedComponentIds.addAll(selected);
          _customerArrangedComponentIds.addAll(custArranged);
          _loadingComponents = false;
        });
        _scheduleQuoteCalculation();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingComponents = false);
        _scheduleQuoteCalculation();
      }
    }
  }

  void _scheduleQuoteCalculation() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 350), _calculateQuote);
  }

  Map<String, dynamic> get _activeCustomerInputs {
    final activeIds = <String>{..._selfArrangedPartnerIds};
    for (final comp in _availableComponents) {
      final compId = _componentId(comp);
      if (_isPartnerEligibleUnbundled(comp)) {
        if (_selfArrangedPartnerIds.contains(compId)) {
          activeIds.add(compId);
        }
        continue;
      }
      final mode = _offeringMode(comp);
      if (mode == 'NOT_OFFERED' || comp['is_offered'] == false) continue;
      if (_isVendorSelected(comp) || _isCustomerArrangedSelected(comp)) {
        activeIds.add(compId);
      }
    }
    final filtered = <String, dynamic>{};
    _customerInputs.forEach((k, v) {
      for (final id in activeIds) {
        if (k.startsWith('${id}_')) {
          filtered[k] = v;
          break;
        }
      }
    });
    return filtered;
  }

  double _estimateComponentCost(Map<String, dynamic> comp) {
    final innerComp = comp['component'] is Map
        ? Map<String, dynamic>.from(comp['component'] as Map)
        : const <String, dynamic>{};
    final pType =
        (comp['pricing_type'] ?? innerComp['pricing_type'] ?? 'fixed_flat')
            .toString();
    final pricingConfig = comp['pricing_config'] is Map
        ? Map<String, dynamic>.from(comp['pricing_config'] as Map)
        : const <String, dynamic>{};
    final baseFee = (pricingConfig['base_fee'] as num?)?.toDouble() ??
        ((comp['base_fee'] ?? comp['minimum_fee']) as num?)?.toDouble() ??
        0.0;
    final unitRate = (pricingConfig['unit_rate'] as num?)?.toDouble() ?? 0.0;
    final perKmRate = (pricingConfig['per_km_rate'] as num?)?.toDouble() ?? 0.0;
    final fallbackRate = (comp['rate'] as num?)?.toDouble() ?? 0.0;

    if (pType == 'distance_matrix' || pType == 'per_km') {
      final r = perKmRate > 0 ? perKmRate : fallbackRate;
      return double.parse((baseFee + r * _distanceKm).toStringAsFixed(2));
    }
    if (pType == 'unit_multiplier' || pType == 'per_unit') {
      final r = unitRate > 0 ? unitRate : fallbackRate;
      return double.parse((baseFee + r * _quantity).toStringAsFixed(2));
    }
    if (baseFee > 0) return double.parse(baseFee.toStringAsFixed(2));
    if (fallbackRate > 0) return double.parse(fallbackRate.toStringAsFixed(2));
    return 0.0;
  }

  void _applyInstantLocalQuote() {
    final pricingUnit =
        (_activeListing['pricing_unit']?.toString() ?? 'unit').trim();
    final basePrice = double.parse((_quantity * _unitPrice).toStringAsFixed(2));
    final compCosts = <String, dynamic>{};
    final lineItems = <Map<String, dynamic>>[
      {
        'title': 'Base Material (${_fmtQty(_quantity)} $pricingUnit)',
        'subtotal': basePrice,
      },
    ];
    double compTotal = 0.0;

    for (final comp in _availableComponents) {
      final compId = _componentId(comp);
      final offeringMode = _offeringMode(comp);
      if (offeringMode == 'NOT_OFFERED' ||
          offeringMode == 'INCLUDED_IN_BASE' ||
          offeringMode == 'CUSTOMER_ARRANGED') {
        continue;
      }
      if (!_selectedComponentIds.contains(compId) ||
          _customerArrangedComponentIds.contains(compId)) {
        continue;
      }
      final innerComp = comp['component'] is Map
          ? Map<String, dynamic>.from(comp['component'] as Map)
          : const <String, dynamic>{};
      final code = (comp['code'] ??
              comp['component_key'] ??
              innerComp['component_key'] ??
              compId)
          .toString();
      final name = (comp['name'] ??
              comp['display_name'] ??
              innerComp['display_name'] ??
              code)
          .toString();
      final cost = _estimateComponentCost(comp);
      if (cost > 0) {
        compCosts[code] = cost;
        compTotal += cost;
        lineItems.add({'title': 'Service: $name', 'subtotal': cost});
      }
    }

    for (final partner in _partnerAddons.values) {
      if (partner.unitPrice > 0) {
        compTotal += partner.unitPrice;
        lineItems.add({
          'title': '${partner.componentName} (${partner.partnerVendorName})',
          'subtotal': partner.unitPrice,
        });
      }
    }

    final prevHadFees = (_liveQuote?['platform_fee'] as num? ?? 0) > 0 ||
        (_liveQuote?['tax_amount'] as num? ?? 0) > 0;
    final subtotal = basePrice + compTotal;
    final platformFee =
        prevHadFees ? double.parse((subtotal * 0.05).toStringAsFixed(2)) : 0.0;
    final taxAmount =
        prevHadFees ? double.parse((subtotal * 0.05).toStringAsFixed(2)) : 0.0;
    if (platformFee > 0) {
      lineItems.add({'title': 'Platform Fee (5%)', 'subtotal': platformFee});
    }
    if (taxAmount > 0) {
      lineItems.add({
        'title': 'Estimated Taxes & GST (5%)',
        'subtotal': taxAmount,
      });
    }
    final grandTotal = double.parse(
      (subtotal + platformFee + taxAmount).toStringAsFixed(2),
    );

    if (!mounted) return;
    setState(() {
      _liveQuote = {
        'base_material_price': basePrice,
        'component_costs': compCosts,
        'surcharges': _liveQuote?['surcharges'] ?? const <String, dynamic>{},
        'platform_fee': platformFee,
        'tax_amount': taxAmount,
        'grand_total': grandTotal,
        'line_items': lineItems,
      };
      _quoteError = null;
    });
  }

  Future<void> _calculateQuote() async {
    final listingId = _activeListing['id']?.toString() ?? '';
    if (listingId.isEmpty) return;

    try {
      final res = await _api.calculateQuote(
        listingId: listingId,
        variationId: _selectedVariation?['id']?.toString(),
        quantity: _quantity,
        selectedComponentIds: _selectedComponentIds.toList(),
        customerArrangedComponentIds: _customerArrangedComponentIds.toList(),
        customerInputs: _activeCustomerInputs,
        deliveryDistanceKm: _distanceKm,
      );

      if (mounted) {
        setState(() {
          _liveQuote = res;
          _quoteError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _quoteError = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  void _onComponentToggled(Map<String, dynamic> comp, String compId, bool? val,
      bool isMandatory, String offeringMode) {
    if (isMandatory ||
        offeringMode == 'INCLUDED_IN_BASE' ||
        offeringMode == 'CUSTOMER_ARRANGED') {
      return;
    }
    setState(() {
      if (val == true) {
        _customerArrangedComponentIds.remove(compId);
        _selectedComponentIds.add(compId);
      } else {
        _selectedComponentIds.remove(compId);
        if (_hasCustomerArrangedFields(comp)) {
          _customerArrangedComponentIds.add(compId);
        } else {
          _customerArrangedComponentIds.remove(compId);
        }
      }
    });
    _applyInstantLocalQuote();
    _scheduleQuoteCalculation();
  }

  void _updateCustomerInput(String compId, String fieldKey, dynamic value) {
    setState(() {
      _customerInputs['${compId}_$fieldKey'] = value;
    });
  }

  bool _validateCustomerInputs() {
    for (final comp in _availableComponents) {
      final compId = _componentId(comp);
      if (_isPartnerEligibleUnbundled(comp) &&
          !_selfArrangedPartnerIds.contains(compId)) {
        continue;
      }
      final offeringMode = _offeringMode(comp);
      if (offeringMode == 'NOT_OFFERED' &&
          !_selfArrangedPartnerIds.contains(compId)) {
        continue;
      }

      final isCustomerArranged = _isCustomerArrangedSelected(comp);
      final isIncluded = offeringMode == 'INCLUDED_IN_BASE';
      final isSelected = _selectedComponentIds.contains(compId);
      if (isIncluded || (!isCustomerArranged && !isSelected)) continue;

      final allFields = (comp['requirement_fields'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e));
      final fields = allFields.where((f) {
        final appliesTo = f['applies_to']?.toString() ?? 'ALWAYS';
        if (isCustomerArranged) {
          return appliesTo == 'WHEN_CUSTOMER_ARRANGES' ||
              appliesTo == 'ALWAYS' ||
              appliesTo == 'RESPONSIBLE_PARTY';
        }
        return appliesTo == 'WHEN_VENDOR_PROVIDES' || appliesTo == 'ALWAYS';
      });

      for (final f in fields) {
        final key = f['field_key']?.toString() ?? '';
        final label = (f['field_label'] ?? f['label'] ?? key).toString();
        final fType = f['field_type']?.toString() ?? 'text';
        final inputKey = '${compId}_$key';
        final val = _customerInputs[inputKey];
        final strVal = val?.toString().trim() ?? '';
        final isBool = fType == 'boolean';

        if (f['is_required'] == true) {
          if (val == null || strVal.isEmpty || (isBool && val != true)) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(isBool
                    ? 'Please confirm: $label'
                    : 'Please fill required field: $label'),
                backgroundColor: AppTheme.errorRed,
              ),
            );
            return false;
          }
        }

        if (strVal.isNotEmpty && !isBool) {
          final rules = f['validation_rules'] is Map
              ? (f['validation_rules'] as Map)
              : const {};
          final minLen = int.tryParse(rules['min_length']?.toString() ?? '');
          final maxLen = int.tryParse(rules['max_length']?.toString() ?? '');
          final pattern = rules['pattern']?.toString() ?? '';

          if (minLen != null && strVal.length < minLen) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('$label must be at least $minLen characters'),
                backgroundColor: AppTheme.errorRed,
              ),
            );
            return false;
          }
          if (maxLen != null && strVal.length > maxLen) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('$label must be at most $maxLen characters'),
                backgroundColor: AppTheme.errorRed,
              ),
            );
            return false;
          }
          if (pattern.isNotEmpty) {
            try {
              if (!RegExp(pattern).hasMatch(strVal)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Please enter a valid $label'),
                    backgroundColor: AppTheme.errorRed,
                  ),
                );
                return false;
              }
            } catch (_) {}
          }
        }
      }
    }
    return true;
  }

  CartItem _buildCartItem() {
    final listingId = _activeListing['id']?.toString() ?? '';
    final title = _activeListing['title']?.toString() ?? 'Product';
    final vendorId =
        _activeListing['vendor_id']?.toString() ?? 'vendor-unknown';
    final vendorName = _activeListing['vendor_name']?.toString() ?? 'Vendor';
    final pricingUnit = _activeListing['pricing_unit']?.toString() ?? 'unit';

    final selComps = <Map<String, dynamic>>[];
    final exclComps = <Map<String, dynamic>>[];
    for (final c in _availableComponents) {
      final isCustArr = _isCustomerArrangedSelected(c);
      final isVendorSel = _isVendorSelected(c);
      final display = _componentDisplayName(c);
      final key = _componentKey(c);
      final id = _componentId(c);

      if (isCustArr || isVendorSel) {
        final copy = Map<String, dynamic>.from(c);
        copy['display_name'] = display;
        copy['provision_mode'] =
            isCustArr ? 'CUSTOMER_ARRANGED' : 'VENDOR_PROVIDED';
        selComps.add(copy);
      } else {
        exclComps.add({
          'component_id': id,
          'component_key': key,
          'display_name': display,
        });
      }
    }

    final variationName =
        _selectedVariation?['variation_name']?.toString().trim() ?? '';
    final effectiveTitle =
        variationName.isNotEmpty ? '$title ($variationName)' : title;

    return CartItem(
      id: '${listingId}_${DateTime.now().millisecondsSinceEpoch}',
      listingId: listingId,
      listingTitle: effectiveTitle,
      vendorId: vendorId,
      vendorName: vendorName,
      quantity: _quantity,
      unitPrice: _unitPrice,
      moq: _moq,
      maxOrderQuantity: _explicitMaxOrderQty,
      availableStock: _availableStock,
      stockTrackingMode: _stockTrackingMode,
      quantityStep: _quantityStep,
      categoryId: _activeListing['category_id']?.toString(),
      listingType: _activeListing['listing_type']?.toString() ?? 'direct_order',
      pricingUnit: pricingUnit,
      selectedComponentIds: Set.from(_selectedComponentIds),
      customerArrangedComponentIds: {
        ..._customerArrangedComponentIds,
        ..._selfArrangedPartnerIds,
      },
      selectedComponents: selComps,
      excludedComponents: exclComps,
      customerInputs: _activeCustomerInputs,
      attachedPartnerAddons: _partnerAddons.values.toList(),
      variationId: _selectedVariation?['id']?.toString(),
      variationLabel: _selectedVariation?['variation_name']?.toString(),
      deliveryDistanceKm: _distanceKm,
      latestQuote: _liveQuote,
    );
  }

  bool get _canProceed =>
      _stockBlockedReason == null &&
      _qtyValidationError == null &&
      _quantity > 0;

  void _openAlternativeVendors() {
    final listingId = _activeListing['id']?.toString() ?? '';
    if (listingId.isEmpty) return;
    final title = _activeListing['title']?.toString() ?? 'Product';
    final pricingUnit = _activeListing['pricing_unit']?.toString() ?? 'unit';
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: AlternativeVendorsSheet(
          sourceListingId: listingId,
          listingTitle: title,
          requestedQty: _quantity > 0 ? _quantity : _moq,
          pricingUnit: pricingUnit,
          selectedComponentIds: _selectedComponentIds.toList(),
          deliveryDistanceKm: _distanceKm,
          apiClient: _api,
          onSelectVendor: _applyAlternativeVendor,
        ),
      ),
    );
  }

  void _applyAlternativeVendor(Map<String, dynamic> alt) {
    final rawListing = alt['listing'];
    if (rawListing is! Map) return;
    final nextListing = Map<String, dynamic>.from(rawListing);
    final vName = alt['vendor_business_name']?.toString();
    if (vName != null && vName.isNotEmpty) {
      nextListing['vendor_name'] = vName;
    }
    setState(() {
      _activeListing = nextListing;
      _currentStep = 0;
      _liveQuote = null;
      _selectedComponentIds.clear();
      _customerArrangedComponentIds.clear();
      _availableComponents = [];
      _loadingComponents = true;
      _initFromListing(_activeListing, resetQty: false);
    });
    _loadComponents();
  }

  Future<void> _openPartnerPickerFor({
    required String compId,
    required String name,
    required String linkedServiceId,
  }) async {
    final vendorName =
        _activeListing['vendor_name']?.toString() ?? 'this vendor';
    final title = _activeListing['title']?.toString() ?? 'Product';
    final pricingUnit = _activeListing['pricing_unit']?.toString() ?? 'unit';
    final vLabel = _selectedVariation?['variation_name']?.toString() ?? '';
    final loadText =
        '${_fmtQty(_quantity)} $pricingUnit $title${vLabel.isNotEmpty ? ' ($vLabel)' : ''}';

    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: PartnerAddonVendorSheet(
          componentId: compId,
          componentName: name,
          addonServiceId: linkedServiceId,
          primaryVendorId: _activeListing['vendor_id']?.toString() ?? '',
          primaryVendorName: vendorName,
          loadSummaryText: loadText,
          deliveryDistanceKm: _distanceKm,
          apiClient: _api,
          onVendorSelected: (selection) {
            setState(() {
              _partnerAddons[compId] = selection;
              _selfArrangedPartnerIds.remove(compId);
            });
            _applyInstantLocalQuote();
          },
        ),
      ),
    );
  }

  /// Prompts the customer with a friendly Yes/No dialog for any unbundled Add-on Service
  /// they haven't answered yet ("<Vendor> is not providing <Service>. Do you want <Service> from another vendor?").
  /// Returns true if ready to proceed to Cart/Checkout, false if customer cancelled or opened picker.
  Future<bool> _confirmUnansweredPartnerAddons() async {
    final vendorName =
        _activeListing['vendor_name']?.toString() ?? 'This vendor';
    for (final comp in _availableComponents) {
      if (!_isPartnerEligibleUnbundled(comp)) {
        continue;
      }
      final linkedServiceId = _linkedServiceId(comp);
      if (linkedServiceId.isEmpty) {
        continue;
      }
      final compId = _componentId(comp);
      if (_partnerAddons.containsKey(compId) ||
          _selfArrangedPartnerIds.contains(compId)) {
        continue;
      }
      final name = _componentDisplayName(comp);
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            '$name Not Included',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Text(
              'Do you need $name?',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop('no'),
              child: const Text('No (Self-Arrange)'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop('yes'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.textPrimary,
                foregroundColor: Colors.white,
              ),
              child: const Text('Yes'),
            ),
          ],
        ),
      );

      if (!mounted) return false;
      if (choice == 'yes') {
        await _openPartnerPickerFor(
          compId: compId,
          name: name,
          linkedServiceId: linkedServiceId,
        );
        return false;
      } else if (choice == 'no') {
        setState(() => _selfArrangedPartnerIds.add(compId));
      } else {
        return false;
      }
    }
    return true;
  }

  Future<void> _addToCart() async {
    if (_loadingComponents || !_canProceed) return;
    if (!_validateCustomerInputs()) return;
    if (!await _confirmUnansweredPartnerAddons()) return;
    if (!mounted) return;
    final item = _buildCartItem();
    CartService.instance.addItem(item);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    navigator.pop();

    messenger.showSnackBar(
      SnackBar(
        content: Text('${item.listingTitle} added to cart'),
        backgroundColor: AppTheme.primaryGreen,
        action: SnackBarAction(
          label: 'View Cart',
          textColor: Colors.white,
          onPressed: () {
            if (!navigator.mounted) return;
            navigator.push(
              MaterialPageRoute(builder: (_) => const MultiVendorCartScreen()),
            );
          },
        ),
      ),
    );
  }

  Future<void> _buyNow() async {
    if (_loadingComponents || !_canProceed) return;
    if (!_validateCustomerInputs()) return;
    if (!await _confirmUnansweredPartnerAddons()) return;
    if (!mounted) return;
    final item = _buildCartItem();
    CartService.instance.addItem(item);
    final navigator = Navigator.of(context);
    navigator.pop();

    navigator.push(
      MaterialPageRoute(builder: (_) => const MultiVendorCartScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _activeListing['title']?.toString() ?? 'Product';
    final pricingUnit = _activeListing['pricing_unit']?.toString() ?? 'unit';
    final vendorLabel = _activeListing['vendor_name']?.toString() ?? '';
    final isDesktop = MediaQuery.sizeOf(context).width >= 700;

    final quoteTotal =
        (_liveQuote?['grand_total'] ?? _liveQuote?['total_amount']) as num?;
    final fallbackTotal = _quantity * _unitPrice;
    final displayTotal =
        quoteTotal != null ? quoteTotal.toDouble() : fallbackTotal;
    final hasComponents = _availableComponents.isNotEmpty;
    final isStepOne = hasComponents && _currentStep == 0;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.9,
      ),
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppTheme.borderSubtle)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (hasComponents && _currentStep == 1)
                      IconButton(
                        icon: const Icon(Icons.arrow_back_rounded, size: 20),
                        tooltip: 'Back to Quantity',
                        onPressed: () => setState(() => _currentStep = 0),
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 17,
                              color: AppTheme.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                _unitPrice > 0
                                    ? '₹${_unitPrice.toStringAsFixed(0)} / $pricingUnit'
                                    : 'Price on request',
                                style: const TextStyle(
                                  color: AppTheme.primaryGreenDark,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              if (vendorLabel.isNotEmpty)
                                Text(
                                  '• $vendorLabel',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                if (hasComponents) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _stepBadge(
                        stepNumber: 1,
                        label: 'Quantity / Lot',
                        active: _currentStep == 0,
                        completed: _currentStep > 0,
                        onTap: () => setState(() => _currentStep = 0),
                      ),
                      const Icon(Icons.chevron_right,
                          size: 16, color: AppTheme.textSecondary),
                      _stepBadge(
                        stepNumber: 2,
                        label: 'Delivery & Extras',
                        active: _currentStep == 1,
                        completed: false,
                        onTap: _canProceed
                            ? () => setState(() => _currentStep = 1)
                            : null,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          // Scrollable Content
          Expanded(
            child: _loadingComponents
                ? const Center(
                    child: CircularProgressIndicator(
                      color: AppTheme.primaryGreen,
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!hasComponents || isStepOne) ...[
                          ListingImageGallery(
                            item: _activeListing,
                            fallbackTitle: title,
                            height: isDesktop ? 180 : 145,
                          ),
                          const SizedBox(height: 14),
                          _buildQuantityAndLotCard(pricingUnit),
                          const SizedBox(height: 12),
                          if (hasComponents && _canProceed)
                            _buildStepOneSubtotalCard(pricingUnit)
                          else if (!hasComponents && _canProceed)
                            _buildQuotationCard(displayTotal, pricingUnit),
                        ] else ...[
                          _buildStepTwoQuantitySummaryBar(pricingUnit),
                          const SizedBox(height: 12),
                          _buildDistanceOnlyCard(),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              const Icon(
                                Icons.tune_rounded,
                                size: 18,
                                color: AppTheme.primaryGreen,
                              ),
                              const SizedBox(width: 6),
                              const Expanded(
                                child: Text(
                                  'Options & Add-ons',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  _buildComponentCountSummary(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ..._availableComponents.map(_buildComponentTile),
                          const SizedBox(height: 12),
                          _buildQuotationCard(displayTotal, pricingUnit),
                        ],
                      ],
                    ),
                  ),
          ),

          // Sticky Footer (never rendered while components are still loading)
          if (!_loadingComponents)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: const BoxDecoration(
                color: AppTheme.white,
                border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
              ),
              child: SafeArea(
                top: false,
                child: isStepOne
                    ? (!_canProceed
                        ? _buildBlockedFooterBanner(pricingUnit)
                        : SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.black,
                                foregroundColor: AppTheme.white,
                                elevation: 0,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () => setState(() => _currentStep = 1),
                              icon: const Icon(Icons.arrow_forward_rounded,
                                  size: 18),
                              label: Text(
                                'Continue to Delivery & Extras • ₹${fallbackTotal.toStringAsFixed(0)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                          ))
                    : Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppTheme.primaryGreenDark,
                                side: const BorderSide(
                                  color: AppTheme.primaryGreen,
                                  width: 1.5,
                                ),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 13),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: _canProceed ? _addToCart : null,
                              child: const Text(
                                'Add to Cart',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryGreen,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 13),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: _canProceed ? _buyNow : null,
                              child: Text(
                                displayTotal > 0
                                    ? 'Buy Now • ₹${displayTotal.toStringAsFixed(0)}'
                                    : 'Buy Now',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBlockedFooterBanner(String pricingUnit) {
    final message = _stockBlockedReason ??
        _qtyValidationError ??
        'Please enter a valid quantity to continue.';

    double? quickFixQty;
    if (_stockBlockedReason == null) {
      if (_quantity < _moq &&
          (_availableStock == null || _availableStock! >= _moq)) {
        quickFixQty = _moq;
      } else if (_maxQty != null && _quantity > _maxQty! && _maxQty! >= _moq) {
        quickFixQty = _maxQty;
      }
    }

    return Container(
      key: const Key('blocked_footer_error_banner'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: AppTheme.errorBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.errorBorder),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: AppTheme.errorRed,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.errorRed,
              ),
            ),
          ),
          if (quickFixQty != null) ...[
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(
                backgroundColor: AppTheme.white,
                foregroundColor: AppTheme.black,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: const BorderSide(color: AppTheme.borderSubtle),
                ),
              ),
              onPressed: () {
                setState(() => _isCustomQuantity = true);
                _setQuantity(quickFixQty!);
              },
              child: Text(
                'Set ${_fmtQty(quickFixQty)}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _stepBadge({
    required int stepNumber,
    required String label,
    required bool active,
    required bool completed,
    VoidCallback? onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? AppTheme.black
              : (completed ? AppTheme.successBg : AppTheme.surfaceMuted),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active
                ? AppTheme.black
                : (completed ? AppTheme.successBorder : AppTheme.borderSubtle),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              completed
                  ? Icons.check_circle
                  : (stepNumber == 1
                      ? Icons.looks_one_outlined
                      : Icons.looks_two_outlined),
              size: 14,
              color: active
                  ? AppTheme.white
                  : (completed
                      ? AppTheme.successGreen
                      : AppTheme.textSecondary),
            ),
            const SizedBox(width: 5),
            Text(
              '$stepNumber. $label',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: active
                    ? AppTheme.white
                    : (completed
                        ? AppTheme.successGreen
                        : AppTheme.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepOneSubtotalCard(String pricingUnit) {
    final baseTotal = _quantity * _unitPrice;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Selected: ${_quantity.toInt()} $pricingUnit',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13.5,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          Text(
            '₹${baseTotal.toStringAsFixed(0)}',
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 17,
              color: AppTheme.primaryGreenDark,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepTwoQuantitySummaryBar(String pricingUnit) {
    final baseTotal = _quantity * _unitPrice;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.backgroundLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Row(
        children: [
          const Icon(Icons.inventory_2_outlined,
              size: 18, color: AppTheme.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Quantity: ${_quantity.toInt()} $pricingUnit • ₹${baseTotal.toStringAsFixed(0)}',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () => setState(() => _currentStep = 0),
            child: const Text('Change'),
          ),
        ],
      ),
    );
  }

  String _buildComponentCountSummary() {
    var included = 0;
    var partner = 0;
    var notProvided = 0;
    for (final c in _availableComponents) {
      final compId = _componentId(c);
      if (_isPartnerEligibleUnbundled(c)) {
        if (_partnerAddons.containsKey(compId)) {
          partner++;
        } else {
          notProvided++;
        }
      } else if (_isVendorSelected(c)) {
        included++;
      } else {
        notProvided++;
      }
    }
    final parts = <String>[
      if (included > 0) '$included included',
      if (partner > 0) '$partner partner',
      if (notProvided > 0) '$notProvided not included',
    ];
    return parts.isEmpty ? '0 included' : parts.join(' • ');
  }

  Widget _buildDistanceOnlyCard() {
    final hasVendorTransport = _availableComponents.any((c) {
      final innerComp = c['component'] is Map ? c['component'] as Map : null;
      final code =
          (c['code'] ?? c['component_key'] ?? innerComp?['component_key'] ?? '')
              .toString()
              .toLowerCase();
      final pType =
          (c['pricing_type'] ?? innerComp?['pricing_type'] ?? '').toString();
      final isDistanceBased = code.contains('transport') ||
          code.contains('deliver') ||
          pType == 'distance_matrix';
      return isDistanceBased &&
          _isVendorSelected(c) &&
          !_isCustomerArrangedSelected(c);
    });
    if (!hasVendorTransport) return const SizedBox.shrink();

    final distStr = (_distanceKm - _distanceKm.roundToDouble()).abs() < 0.05
        ? _distanceKm.toStringAsFixed(0)
        : _distanceKm.toStringAsFixed(1);

    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.backgroundLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.location_on_outlined,
            size: 16,
            color: AppTheme.primaryGreenDark,
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Delivery Distance',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          Text(
            '$distStr km (auto)',
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
              color: AppTheme.primaryGreenDark,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLotRadioOption({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    String? trailingText,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppTheme.primaryGreenDark : AppTheme.borderSubtle,
            width: selected ? 1.6 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? AppTheme.primaryGreenDark
                      : AppTheme.textSecondary,
                  width: 2,
                ),
              ),
              child: selected
                  ? Center(
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.primaryGreenDark,
                        ),
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            if (trailingText != null && trailingText.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(
                trailingText,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? AppTheme.primaryGreenDark
                      : AppTheme.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLotOptionRow({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    String? trailingText,
    String? quantityText,
    VoidCallback? onDecrement,
    VoidCallback? onIncrement,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppTheme.primaryGreenDark : AppTheme.borderSubtle,
            width: selected ? 1.6 : 1.0,
          ),
        ),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? AppTheme.primaryGreenDark
                          : AppTheme.textSecondary,
                      width: 2,
                    ),
                  ),
                  child: selected
                      ? Center(
                          child: Container(
                            width: 10,
                            height: 10,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppTheme.primaryGreenDark,
                            ),
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 10),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected && quantityText != null) ...[
                  Container(
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceMuted,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.borderSubtle),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          onTap: onDecrement,
                          borderRadius: const BorderRadius.horizontal(
                            left: Radius.circular(8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            child: Icon(
                              Icons.remove_rounded,
                              size: 16,
                              color: onDecrement != null
                                  ? AppTheme.textPrimary
                                  : AppTheme.textMuted,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(
                            quantityText,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: onIncrement,
                          borderRadius: const BorderRadius.horizontal(
                            right: Radius.circular(8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            child: Icon(
                              Icons.add_rounded,
                              size: 16,
                              color: onIncrement != null
                                  ? AppTheme.primaryGreenDark
                                  : AppTheme.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                if (trailingText != null && trailingText.isNotEmpty)
                  Text(
                    trailingText,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected
                          ? AppTheme.primaryGreenDark
                          : AppTheme.textSecondary,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAvailabilityBanner(String pricingUnit) {
    final status =
        _activeListing['availability_status']?.toString().toLowerCase() ?? '';
    final labelFromBackend =
        _activeListing['availability_label']?.toString().trim() ?? '';

    late final String text;
    late final Color bg;
    late final Color border;
    late final Color fg;

    if (_stockTrackingMode == 'unlimited') {
      text = labelFromBackend.isNotEmpty
          ? labelFromBackend
          : 'Available (Made to Order)';
      bg = AppTheme.successBg;
      border = AppTheme.successBorder;
      fg = AppTheme.primaryGreenDark;
    } else if (_stockTrackingMode == 'untracked') {
      text = labelFromBackend.isNotEmpty ? labelFromBackend : 'Available';
      bg = AppTheme.surfaceMuted;
      border = AppTheme.borderSubtle;
      fg = AppTheme.textPrimary;
    } else if (_availableStock == null) {
      text = 'Stock Not Updated';
      bg = AppTheme.errorBg;
      border = AppTheme.errorBorder;
      fg = AppTheme.errorRed;
    } else if (_availableStock! <= 0) {
      text = 'Out of Stock';
      bg = AppTheme.errorBg;
      border = AppTheme.errorBorder;
      fg = AppTheme.errorRed;
    } else if (status == 'low_stock' ||
        (_activeListing['effective_low_stock_threshold'] is num &&
            _availableStock! <=
                (_activeListing['effective_low_stock_threshold'] as num)
                    .toDouble())) {
      text = 'Only ${_fmtQty(_availableStock!)} $pricingUnit left';
      bg = Colors.orange.shade50;
      border = Colors.orange.shade300;
      fg = Colors.orange.shade900;
    } else {
      text = 'In Stock – ${_fmtQty(_availableStock!)} $pricingUnit available';
      bg = AppTheme.successBg;
      border = AppTheme.successBorder;
      fg = AppTheme.primaryGreenDark;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Icon(Icons.inventory_2_outlined, size: 15, color: fg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _selectVariation(Map<String, dynamic> variation) {
    setState(() {
      _selectedVariation = variation;
      final varPrice = (variation['unit_price'] as num?)?.toDouble();
      if (varPrice != null && varPrice > 0) {
        _unitPrice = varPrice;
      }
      final varMoq = (variation['min_order_quantity'] as num?)?.toDouble();
      if (varMoq != null && varMoq > 0) {
        _moq = varMoq;
      }
      final varStock = (variation['available_stock'] as num?)?.toDouble();
      if (varStock != null) {
        _availableStock = varStock;
        double? cap = _explicitMaxOrderQty;
        if (_stockTrackingMode == 'tracked' && varStock > 0) {
          if (cap == null || varStock < cap) cap = varStock;
        }
        _maxQty = cap;
        _stockBlockedReason = varStock <= 0 ? 'Out of stock' : null;
      }
      if (_quantity < _moq) {
        _quantity = _moq;
        _qtyCtrl.text = _fmtQty(_quantity);
      }
      if (_maxQty != null && _quantity > _maxQty!) {
        _quantity = _maxQty!;
        _qtyCtrl.text = _fmtQty(_quantity);
      }
    });
    _applyInstantLocalQuote();
    _scheduleQuoteCalculation();
  }

  Widget _buildVariationSelector(String pricingUnit) {
    if (_variations.isEmpty) return const SizedBox.shrink();
    final activeId = _selectedVariation?['id']?.toString();
    final activeName = _selectedVariation?['variation_name']?.toString() ?? '';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Select Option:',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  activeName,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _variations.map((v) {
              final vid = v['id']?.toString();
              final vName = v['variation_name']?.toString() ?? 'Option';
              final vPrice = (v['unit_price'] as num?)?.toDouble() ?? 0.0;
              final vStock = (v['available_stock'] as num?)?.toDouble();
              final outOfStock = _stockTrackingMode == 'tracked' &&
                  vStock != null &&
                  vStock <= 0;
              final isSelected = (activeId != null && vid == activeId) ||
                  (activeId == null && vName == activeName);

              return InkWell(
                onTap: outOfStock ? null : () => _selectVariation(v),
                borderRadius: BorderRadius.circular(10),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? AppTheme.textPrimary
                        : (outOfStock ? AppTheme.surfaceMuted : AppTheme.white),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isSelected
                          ? AppTheme.textPrimary
                          : AppTheme.borderSubtle,
                      width: isSelected ? 1.5 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        vName,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: isSelected
                              ? Colors.white
                              : (outOfStock
                                  ? AppTheme.textSecondary
                                  : AppTheme.textPrimary),
                          decoration:
                              outOfStock ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        outOfStock
                            ? 'Out of stock'
                            : '₹${vPrice % 1 == 0 ? vPrice.toInt() : vPrice.toStringAsFixed(2)} / $pricingUnit',
                        style: TextStyle(
                          fontSize: 11,
                          color: isSelected
                              ? Colors.white70
                              : AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildQuantityAndLotCard(String pricingUnit) {
    final hasPresets = _quantityPresets.isNotEmpty;
    final showCustomStepper = !hasPresets || _isCustomQuantity;
    final step = _quantityStep > 1 ? _quantityStep : 1.0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.backgroundLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildVariationSelector(pricingUnit),
          _buildAvailabilityBanner(pricingUnit),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Select Quantity / Lot ($pricingUnit)',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    if (_moq > 1 || _maxQty != null || _quantityStep > 1)
                      Text(
                        [
                          if (_moq > 1) 'Min ${_fmtQty(_moq)}',
                          if (_maxQty != null) 'Max ${_fmtQty(_maxQty!)}',
                          if (_quantityStep > 1)
                            'Step ${_fmtQty(_quantityStep)}',
                        ].join(' • '),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.white,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Text(
                  '${_fmtQty(_quantity)} $pricingUnit',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                    color: AppTheme.primaryGreenDark,
                  ),
                ),
              ),
            ],
          ),
          if (hasPresets) ...[
            const SizedBox(height: 12),
            ..._quantityPresets.map((preset) {
              final selected = !_isCustomQuantity &&
                  _selectedLotBase != null &&
                  (_selectedLotBase! - preset).abs() < 0.01;
              final displayQty =
                  selected ? _quantity : _initialQtyForLot(preset);
              final presetPrice = _unitPrice > 0
                  ? '₹${(displayQty * _unitPrice).toStringAsFixed(0)}'
                  : null;
              final canDecrement =
                  selected && (_quantity - preset) >= _moq - 0.001;
              final canIncrement = selected &&
                  (_maxQty == null || (_quantity + preset) <= _maxQty! + 0.001);
              return _buildLotOptionRow(
                label: '${_fmtQty(preset)} $pricingUnit',
                selected: selected,
                trailingText: presetPrice,
                quantityText: selected ? _fmtQty(_quantity) : null,
                onDecrement: canDecrement
                    ? () => _setQuantity(_quantity - preset)
                    : null,
                onIncrement: canIncrement
                    ? () => _setQuantity(_quantity + preset)
                    : null,
                onTap: () {
                  setState(() {
                    _isCustomQuantity = false;
                    _selectedLotBase = preset;
                  });
                  _setQuantity(_initialQtyForLot(preset));
                },
              );
            }),
            _buildLotRadioOption(
              label: 'Custom',
              selected: _isCustomQuantity,
              trailingText: 'Enter qty',
              onTap: () {
                setState(() {
                  _isCustomQuantity = true;
                  _selectedLotBase = null;
                });
              },
            ),
          ],
          if (showCustomStepper) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Custom Quantity',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.remove, size: 18),
                    onPressed: _quantity > _moq
                        ? () => _setQuantity(_quantity - step)
                        : null,
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 82,
                    child: TextField(
                      controller: _qtyCtrl,
                      autofocus: hasPresets && _isCustomQuantity,
                      textAlign: TextAlign.center,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: _fmtQty(_moq),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 6),
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (v) {
                        final parsed = double.tryParse(v.trim());
                        if (parsed != null) {
                          _setQuantity(parsed,
                              updateText: false, clampToMax: false);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add, size: 18),
                    onPressed: (_maxQty == null || _quantity < _maxQty!)
                        ? () => _setQuantity(_quantity + step)
                        : null,
                  ),
                ],
              ),
            ),
          ],
          if (_stockBlockedReason != null || _qtyValidationError != null) ...[
            if (!(_availableComponents.isNotEmpty && _currentStep == 0)) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.errorBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.errorBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.warning_amber_rounded,
                            size: 16, color: AppTheme.errorRed),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _stockBlockedReason ?? _qtyValidationError!,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.errorRed,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_stockTrackingMode == 'tracked' &&
                        (_stockBlockedReason != null ||
                            (_availableStock != null &&
                                _quantity > _availableStock!))) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.primaryGreenDark,
                          side: const BorderSide(color: AppTheme.primaryGreen),
                          backgroundColor: AppTheme.white,
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: _openAlternativeVendors,
                        icon: const Icon(Icons.storefront_outlined, size: 16),
                        label: const Text(
                          'Find Alternative Vendors with Stock',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ] else if (_stockTrackingMode == 'tracked' &&
                (_stockBlockedReason != null ||
                    (_availableStock != null &&
                        _quantity > _availableStock!))) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryGreenDark,
                  side: const BorderSide(color: AppTheme.primaryGreen),
                  backgroundColor: AppTheme.white,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _openAlternativeVendors,
                icon: const Icon(Icons.storefront_outlined, size: 16),
                label: const Text(
                  'Find Alternative Vendors with Stock',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Future<void> _prefetchNearestPartner({
    required String compId,
    required String compName,
    required String addonServiceId,
  }) async {
    try {
      final res = await _api.getAddonPartnerVendors(
        addonServiceId,
        excludeVendorId: _activeListing['vendor_id']?.toString(),
      );
      final rawList =
          (res is Map ? res['vendors'] : res) as List<dynamic>? ?? const [];
      if (rawList.isEmpty || rawList.first is! Map) return;
      final v = Map<String, dynamic>.from(rawList.first as Map);
      final suggested = PartnerAddonSelection(
        componentId: compId,
        componentName: compName,
        addonServiceId: addonServiceId,
        partnerVendorId: v['vendor_id']?.toString() ?? '',
        partnerVendorName: v['vendor_name']?.toString() ?? 'Partner Vendor',
        partnerListingId: v['listing_id']?.toString() ?? '',
        partnerListingTitle: v['listing_title']?.toString() ?? compName,
        unitPrice: (v['unit_price'] as num?)?.toDouble() ?? 0.0,
        pricingUnit: v['pricing_unit']?.toString() ?? 'trip',
        distanceKm: (v['distance_km'] as num?)?.toDouble(),
        imageUrl: v['image_url']?.toString(),
      );
      if (mounted) {
        setState(() => _suggestedPartners[compId] = suggested);
      }
    } catch (_) {}
  }

  Widget _buildPartnerAddonTile({
    required String compId,
    required String name,
    required String linkedServiceId,
    required bool allowSelfArrange,
    List<Map<String, dynamic>> selfArrangeFields = const [],
  }) {
    final vendorName =
        _activeListing['vendor_name']?.toString() ?? 'this vendor';
    final selectedPartner = _partnerAddons[compId];
    final isSelfArranged = _selfArrangedPartnerIds.contains(compId);
    final title = _activeListing['title']?.toString() ?? 'Product';
    final pricingUnit = _activeListing['pricing_unit']?.toString() ?? 'unit';
    final vLabel = _selectedVariation?['variation_name']?.toString() ?? '';
    final loadText =
        '${_fmtQty(_quantity)} $pricingUnit $title${vLabel.isNotEmpty ? ' ($vLabel)' : ''}';

    Future<void> openPicker() async {
      await showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(16),
          child: PartnerAddonVendorSheet(
            componentId: compId,
            componentName: name,
            addonServiceId: linkedServiceId,
            primaryVendorId: _activeListing['vendor_id']?.toString() ?? '',
            primaryVendorName: vendorName,
            loadSummaryText: loadText,
            deliveryDistanceKm: _distanceKm,
            apiClient: _api,
            onVendorSelected: (selection) {
              setState(() {
                _partnerAddons[compId] = selection;
                _selfArrangedPartnerIds.remove(compId);
              });
              _applyInstantLocalQuote();
            },
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selectedPartner != null
              ? AppTheme.successBorder
              : (isSelfArranged
                  ? AppTheme.textPrimary
                  : AppTheme.borderSubtle),
          width: (selectedPartner != null || isSelfArranged) ? 1.4 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                name.toLowerCase().contains('transport')
                    ? Icons.local_shipping_outlined
                    : Icons.engineering_outlined,
                size: 20,
                color: selectedPartner != null
                    ? AppTheme.successGreen
                    : AppTheme.textPrimary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Do you need $name?',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: openPicker,
                  icon: Icon(
                    selectedPartner != null
                        ? Icons.check_circle
                        : Icons.storefront_outlined,
                    size: 16,
                  ),
                  label: Text(
                    selectedPartner != null ? 'Yes • Selected' : 'Yes',
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: selectedPartner != null
                        ? Colors.white
                        : AppTheme.textPrimary,
                    backgroundColor: selectedPartner != null
                        ? AppTheme.successGreen
                        : AppTheme.white,
                    side: BorderSide(
                      color: selectedPartner != null
                          ? AppTheme.successGreen
                          : AppTheme.borderSubtle,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              if (allowSelfArrange) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      setState(() {
                        _partnerAddons.remove(compId);
                        if (isSelfArranged) {
                          _selfArrangedPartnerIds.remove(compId);
                        } else {
                          _selfArrangedPartnerIds.add(compId);
                        }
                      });
                      _applyInstantLocalQuote();
                    },
                    icon: Icon(
                      isSelfArranged
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 16,
                    ),
                    label: const Text(
                      'No (Self-Arrange)',
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor:
                          isSelfArranged ? Colors.white : AppTheme.textPrimary,
                      backgroundColor: isSelfArranged
                          ? AppTheme.textPrimary
                          : AppTheme.white,
                      side: BorderSide(
                        color: isSelfArranged
                            ? AppTheme.textPrimary
                            : AppTheme.borderSubtle,
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (selectedPartner != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.successBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.successBorder),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle,
                      size: 18, color: AppTheme.successGreen),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          selectedPartner.partnerVendorName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          '${selectedPartner.partnerListingTitle} • +₹${selectedPartner.unitPrice % 1 == 0 ? selectedPartner.unitPrice.toInt() : selectedPartner.unitPrice.toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: openPicker,
                    child: const Text('Change'),
                  ),
                  IconButton(
                    tooltip: 'Remove partner vendor',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      setState(() => _partnerAddons.remove(compId));
                      _applyInstantLocalQuote();
                    },
                  ),
                ],
              ),
            ),
          ],
          if (isSelfArranged && selfArrangeFields.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.backgroundLight,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Self-Arrange Details ($name)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...selfArrangeFields
                      .map((f) => _buildRequirementField(compId, f)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildComponentTile(Map<String, dynamic> comp) {
    final compId = _componentId(comp);
    final innerComp = comp['component'] is Map
        ? Map<String, dynamic>.from(comp['component'] as Map)
        : const <String, dynamic>{};
    final code = (comp['code'] ??
            comp['component_key'] ??
            innerComp['component_key'] ??
            '')
        .toString();
    final name = (comp['name'] ??
            comp['display_name'] ??
            innerComp['display_name'] ??
            code)
        .toString();
    final desc =
        (comp['description'] ?? innerComp['description'] ?? '').toString();
    final isMandatory = comp['is_mandatory'] == true;
    final offeringMode = _offeringMode(comp);
    if (_isPartnerEligibleUnbundled(comp)) {
      final selfFields = (comp['requirement_fields'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((f) {
        final appliesTo = f['applies_to']?.toString() ?? 'ALWAYS';
        return appliesTo == 'WHEN_CUSTOMER_ARRANGES' ||
            appliesTo == 'RESPONSIBLE_PARTY' ||
            appliesTo == 'ALWAYS';
      }).toList();
      return _buildPartnerAddonTile(
        compId: compId,
        name: name,
        linkedServiceId: _linkedServiceId(comp),
        allowSelfArrange: comp['allow_customer_arranged'] != false,
        selfArrangeFields: selfFields,
      );
    }
    if (offeringMode == 'NOT_OFFERED' || comp['is_offered'] == false) {
      return const SizedBox.shrink();
    }

    final isIncluded = offeringMode == 'INCLUDED_IN_BASE';
    final isFixedCustArr = _isFixedCustomerArranged(comp);
    final isCustomerArranged = _isCustomerArrangedSelected(comp);
    final isSelected = isIncluded ||
        isCustomerArranged ||
        _selectedComponentIds.contains(compId);

    final pType = comp['pricing_type']?.toString() ??
        innerComp['pricing_type']?.toString() ??
        'fixed_flat';
    final pricingConfig = comp['pricing_config'] is Map
        ? Map<String, dynamic>.from(comp['pricing_config'] as Map)
        : const <String, dynamic>{};
    final baseFee = (pricingConfig['base_fee'] as num?)?.toDouble() ??
        ((comp['base_fee'] ?? comp['minimum_fee']) as num?)?.toDouble() ??
        0.0;
    final unitRate = (pricingConfig['unit_rate'] as num?) ?? 0;
    final perKmRate = (pricingConfig['per_km_rate'] as num?) ?? 0;
    final num rate = (pType == 'distance_matrix' || pType == 'per_km')
        ? (perKmRate > 0 ? perKmRate : ((comp['rate'] as num?) ?? 0))
        : (unitRate > 0
            ? unitRate
            : (perKmRate > 0 ? perKmRate : ((comp['rate'] as num?) ?? 0)));

    final allFields = (comp['requirement_fields'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e));
    final fields = allFields.where((f) {
      final appliesTo = f['applies_to']?.toString() ?? 'ALWAYS';
      if (isCustomerArranged) {
        return appliesTo == 'WHEN_CUSTOMER_ARRANGES' ||
            appliesTo == 'ALWAYS' ||
            appliesTo == 'RESPONSIBLE_PARTY';
      }
      return appliesTo == 'WHEN_VENDOR_PROVIDES' || appliesTo == 'ALWAYS';
    }).toList();

    // 1. INCLUDED IN BASE
    if (isIncluded) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: AppTheme.successBorder,
            width: 1.2,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    code.contains('transport')
                        ? Icons.local_shipping_outlined
                        : Icons.check_circle_outline_rounded,
                    size: 20,
                    color: AppTheme.successGreen,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        _statusPill(
                          'Included',
                          AppTheme.successBg,
                          AppTheme.successGreen,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    '₹0',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryGreenDark,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // 2. CUSTOMER ARRANGED (fixed by vendor, not per-order switched)
    if (isFixedCustArr) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.black),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    code.contains('transport')
                        ? Icons.local_shipping_outlined
                        : Icons.person_outline_rounded,
                    size: 20,
                    color: AppTheme.black,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: AppTheme.black,
                          ),
                        ),
                        _statusPill(
                          'Self-arranged',
                          AppTheme.white,
                          AppTheme.black,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    '₹0',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.black,
                    ),
                  ),
                ],
              ),
            ),
            if (fields.isNotEmpty) ...[
              const Divider(height: 1, color: AppTheme.borderSubtle),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: fields
                      .map((f) => _buildRequirementField(compId, f))
                      .toList(),
                ),
              ),
            ],
          ],
        ),
      );
    }

    // 3. OPTIONAL ADD-ON (Never compulsory)
    String priceTag = 'Optional';
    final compCosts =
        (_liveQuote?['component_costs'] as Map<String, dynamic>?) ?? {};
    final quotedCost = (compCosts[code] as num?)?.toDouble();

    if (isCustomerArranged) {
      priceTag = '₹0 • Self-Arranged';
    } else if (quotedCost != null && quotedCost > 0) {
      priceTag = '+₹${quotedCost.toStringAsFixed(0)}';
    } else if (rate.toDouble() > 0) {
      if (pType == 'distance_matrix' || pType == 'per_km') {
        priceTag = '+₹$rate/km';
      } else if (pType == 'unit_multiplier' || pType == 'per_unit') {
        priceTag = '+₹$rate/unit';
      } else {
        priceTag = '+₹$rate';
      }
    } else if (baseFee > 0) {
      priceTag = '+₹${baseFee.toStringAsFixed(0)}';
    } else if (!isSelected && !isMandatory) {
      priceTag = 'Skipped';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isCustomerArranged
              ? AppTheme.black
              : (isSelected ? AppTheme.borderFocused : AppTheme.borderSubtle),
          width: isSelected ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isMandatory)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Icon(
                    Icons.lock_outline_rounded,
                    size: 18,
                    color: AppTheme.infoBlue,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            _statusPill(
                              'Mandatory',
                              AppTheme.infoBg,
                              AppTheme.infoBlue,
                            ),
                            _statusPill(
                              priceTag,
                              AppTheme.surfaceMuted,
                              AppTheme.textPrimary,
                            ),
                          ],
                        ),
                        if (desc.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            desc,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            )
          else
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                value: isSelected && !isCustomerArranged,
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _statusPill(
                      isSelected || isCustomerArranged ? priceTag : 'Optional',
                      isCustomerArranged
                          ? AppTheme.surfaceMuted
                          : (isSelected
                              ? AppTheme.successBg
                              : AppTheme.surfaceMuted),
                      isCustomerArranged
                          ? AppTheme.textPrimary
                          : (isSelected
                              ? AppTheme.successGreen
                              : AppTheme.textSecondary),
                    ),
                  ],
                ),
                subtitle: desc.isNotEmpty
                    ? Text(
                        desc,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.textSecondary,
                        ),
                      )
                    : null,
                onChanged: (val) => _onComponentToggled(
                    comp, compId, val, isMandatory, offeringMode),
              ),
            ),
          if ((isSelected || isCustomerArranged) && fields.isNotEmpty) ...[
            const Divider(height: 1, color: AppTheme.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: fields
                    .map((f) => _buildRequirementField(compId, f))
                    .toList(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _statusPill(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  Widget _buildRequirementField(String compId, Map<String, dynamic> field) {
    final key = field['field_key']?.toString() ?? '';
    final label = (field['field_label'] ?? field['label'] ?? key).toString();
    final fType = field['field_type']?.toString() ?? 'text';
    final isReq = field['is_required'] == true;
    final placeholder = field['placeholder']?.toString() ?? '';
    final helpText = field['help_text']?.toString() ?? '';
    final options = (field['options'] is List)
        ? (field['options'] as List)
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList()
        : <String>[];
    final inputKey = '${compId}_$key';

    final decoration = InputDecoration(
      labelText: '$label${isReq ? ' *' : ''}',
      hintText: placeholder.isNotEmpty ? placeholder : null,
      helperText: helpText.isNotEmpty ? helpText : null,
      border: const OutlineInputBorder(),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    );

    if (fType == 'boolean') {
      final currentVal = _customerInputs[inputKey] == true;
      return Material(
        type: MaterialType.transparency,
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('$label${isReq ? ' *' : ''}',
              style: const TextStyle(fontSize: 13)),
          subtitle: helpText.isNotEmpty
              ? Text(helpText, style: const TextStyle(fontSize: 11))
              : null,
          value: currentVal,
          dense: true,
          onChanged: (val) => _updateCustomerInput(compId, key, val),
        ),
      );
    }

    if (fType == 'select' && options.isNotEmpty) {
      final cur = _customerInputs[inputKey]?.toString();
      final val = (cur != null && options.contains(cur)) ? cur : null;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: DropdownButtonFormField<String>(
          initialValue: val,
          isExpanded: true,
          decoration: decoration,
          items: options
              .map((opt) => DropdownMenuItem(
                  value: opt,
                  child: Text(opt,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13))))
              .toList(),
          onChanged: (v) {
            if (v != null) _updateCustomerInput(compId, key, v);
          },
        ),
      );
    }

    if (fType == 'date') {
      final curStr = _customerInputs[inputKey]?.toString() ?? '';
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: InkWell(
          onTap: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: DateTime.now(),
              firstDate: DateTime.now().subtract(const Duration(days: 1)),
              lastDate: DateTime.now().add(const Duration(days: 365)),
            );
            if (picked != null) {
              final formatted =
                  '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
              _updateCustomerInput(compId, key, formatted);
            }
          },
          child: InputDecorator(
            decoration: decoration.copyWith(
              suffixIcon: const Icon(Icons.calendar_today, size: 16),
            ),
            child: Text(
              curStr.isNotEmpty
                  ? curStr
                  : (placeholder.isNotEmpty ? placeholder : 'Select date'),
              style: TextStyle(
                fontSize: 13,
                color: curStr.isNotEmpty
                    ? AppTheme.textPrimary
                    : AppTheme.textSecondary,
              ),
            ),
          ),
        ),
      );
    }

    if (fType == 'time') {
      final curStr = _customerInputs[inputKey]?.toString() ?? '';
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: InkWell(
          onTap: () async {
            final picked = await showTimePicker(
              context: context,
              initialTime: TimeOfDay.now(),
            );
            if (picked != null && mounted) {
              _updateCustomerInput(compId, key, picked.format(context));
            }
          },
          child: InputDecorator(
            decoration: decoration.copyWith(
              suffixIcon: const Icon(Icons.access_time, size: 16),
            ),
            child: Text(
              curStr.isNotEmpty
                  ? curStr
                  : (placeholder.isNotEmpty ? placeholder : 'Select time'),
              style: TextStyle(
                fontSize: 13,
                color: curStr.isNotEmpty
                    ? AppTheme.textPrimary
                    : AppTheme.textSecondary,
              ),
            ),
          ),
        ),
      );
    }

    if (fType == 'number') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextFormField(
          initialValue: _customerInputs[inputKey]?.toString(),
          keyboardType: TextInputType.number,
          decoration: decoration,
          onChanged: (val) {
            final numVal = num.tryParse(val) ?? val;
            _updateCustomerInput(compId, key, numVal);
          },
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextFormField(
        initialValue: _customerInputs[inputKey]?.toString(),
        keyboardType:
            fType == 'phone' ? TextInputType.phone : TextInputType.text,
        decoration: decoration,
        onChanged: (val) => _updateCustomerInput(compId, key, val),
      ),
    );
  }

  Widget _buildQuotationCard(double displayTotal, String pricingUnit) {
    final lineItems =
        (_liveQuote?['line_items'] as List?)?.whereType<Map>().toList() ?? [];
    final compCosts =
        _liveQuote?['component_costs'] as Map<String, dynamic>? ?? {};
    final surcharges = _liveQuote?['surcharges'] as Map<String, dynamic>? ?? {};
    final platformFee =
        (_liveQuote?['platform_fee'] as num?)?.toDouble() ?? 0.0;
    final taxAmount = (_liveQuote?['tax_amount'] as num?)?.toDouble() ?? 0.0;
    final basePrice =
        (_liveQuote?['base_material_price'] as num?)?.toDouble() ??
            (_quantity * _unitPrice);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.backgroundLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Price Summary',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 13.5,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          if (lineItems.isNotEmpty) ...[
            ...lineItems.map((item) {
              final title = item['title']?.toString() ?? '';
              final sub = (item['subtotal'] as num?)?.toDouble() ?? 0.0;
              return _summaryRow(title, '₹${sub.toStringAsFixed(2)}');
            }),
          ] else ...[
            _summaryRow(
              'Item (${_quantity.toInt()} $pricingUnit)',
              '₹${basePrice.toStringAsFixed(2)}',
            ),
            ...compCosts.entries
                .where((e) => (e.value as num? ?? 0) > 0)
                .map((e) => _summaryRow(
                      e.key.replaceAll('_', ' '),
                      '+₹${(e.value as num).toStringAsFixed(2)}',
                    )),
            ...surcharges.entries
                .where((e) => (e.value as num? ?? 0) > 0)
                .map((e) => _summaryRow(
                      e.key.replaceAll('_', ' '),
                      '+₹${(e.value as num).toStringAsFixed(2)}',
                    )),
            if (platformFee > 0)
              _summaryRow('Platform Fee', '₹${platformFee.toStringAsFixed(2)}'),
            if (taxAmount > 0)
              _summaryRow('Taxes & GST', '₹${taxAmount.toStringAsFixed(2)}'),
          ],
          if (_quoteError != null) ...[
            const SizedBox(height: 6),
            Text(
              _quoteError!,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.black,
              ),
            ),
          ],
          const Divider(height: 18, color: AppTheme.borderSubtle),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Estimated Total',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14.5,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              Text(
                displayTotal > 0
                    ? '₹${displayTotal.toStringAsFixed(2)}'
                    : 'Price on request',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16.5,
                  color: AppTheme.primaryGreenDark,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

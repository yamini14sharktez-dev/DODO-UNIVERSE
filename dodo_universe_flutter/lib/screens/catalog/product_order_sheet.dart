import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/cart/cart_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/listing_image_gallery.dart';
import '../cart/multi_vendor_cart_screen.dart';

class ProductOrderSheet extends StatefulWidget {
  final Map<String, dynamic> listing;
  final VoidCallback onOrderPlaced;

  const ProductOrderSheet({
    super.key,
    required this.listing,
    required this.onOrderPlaced,
  });

  @override
  State<ProductOrderSheet> createState() => _ProductOrderSheetState();
}

class _ProductOrderSheetState extends State<ProductOrderSheet> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  late double _quantity;
  late double _moq;
  late double _unitPrice;
  double _distanceKm = 10.0;

  bool _loadingComponents = true;
  List<Map<String, dynamic>> _availableComponents = [];
  final Set<String> _selectedComponentIds = {};
  final Map<String, dynamic> _customerInputs = {};

  bool _quoting = false;
  Map<String, dynamic>? _liveQuote;
  String? _quoteError;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    final finP = (widget.listing['final_price'] as num?)?.toDouble();
    final regP = (widget.listing['regular_price'] as num?)?.toDouble();
    final uPrice = (widget.listing['unit_price'] as num?)?.toDouble() ?? 0.0;
    _unitPrice = finP ?? (regP ?? uPrice);
    _moq = (widget.listing['min_order_quantity'] as num?)?.toDouble() ?? 1.0;
    _quantity = _moq > 0 ? _moq : 1.0;

    _loadComponents();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  String _componentId(Map<String, dynamic> c) =>
      c['component_id']?.toString() ?? (c['id']?.toString() ?? '');

  String _offeringMode(Map<String, dynamic> c) {
    final isMandatory = c['is_mandatory'] == true;
    return c['offering_mode']?.toString() ??
        (c['provision_mode'] == 'CUSTOMER_ARRANGED'
            ? 'CUSTOMER_ARRANGED'
            : (isMandatory ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON'));
  }

  Future<void> _loadComponents() async {
    final listingId = widget.listing['id']?.toString() ?? '';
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
      final available = <Map<String, dynamic>>[];

      for (final c in comps) {
        final id = _componentId(c);
        final mode = _offeringMode(c);
        final isNotOffered = mode == 'NOT_OFFERED' ||
            c['is_offered'] == false ||
            c['is_enabled'] == false;
        if (isNotOffered) continue;

        available.add(c);

        final isIncluded = mode == 'INCLUDED_IN_BASE';
        final isCustomerArranged = mode == 'CUSTOMER_ARRANGED' ||
            c['provision_mode'] == 'CUSTOMER_ARRANGED';

        if (isIncluded ||
            isCustomerArranged ||
            c['is_mandatory'] == true ||
            c['is_default_selected'] == true) {
          if (id.isNotEmpty) selected.add(id);
        }
      }

      if (mounted) {
        setState(() {
          _availableComponents = available;
          _selectedComponentIds.addAll(selected);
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
    final activeIds = <String>{};
    for (final comp in _availableComponents) {
      final compId = _componentId(comp);
      final mode = _offeringMode(comp);
      if (mode == 'NOT_OFFERED' || comp['is_offered'] == false) continue;
      final isAlwaysOn = mode == 'INCLUDED_IN_BASE' ||
          mode == 'CUSTOMER_ARRANGED' ||
          comp['provision_mode'] == 'CUSTOMER_ARRANGED' ||
          comp['is_mandatory'] == true;
      if (isAlwaysOn || _selectedComponentIds.contains(compId)) {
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

  Future<void> _calculateQuote() async {
    final listingId = widget.listing['id']?.toString() ?? '';
    if (listingId.isEmpty) return;

    setState(() {
      _quoting = true;
      _quoteError = null;
    });

    try {
      final res = await _api.calculateQuote(
        listingId: listingId,
        quantity: _quantity,
        selectedComponentIds: _selectedComponentIds.toList(),
        customerInputs: _activeCustomerInputs,
        deliveryDistanceKm: _distanceKm,
      );

      if (mounted) {
        setState(() {
          _liveQuote = res;
          _quoting = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _quoteError = e.toString().replaceAll('Exception: ', '');
          _quoting = false;
        });
      }
    }
  }

  void _onComponentToggled(
      String compId, bool? val, bool isMandatory, String offeringMode) {
    if (isMandatory ||
        offeringMode == 'INCLUDED_IN_BASE' ||
        offeringMode == 'CUSTOMER_ARRANGED') {
      return;
    }
    setState(() {
      if (val == true) {
        _selectedComponentIds.add(compId);
      } else {
        _selectedComponentIds.remove(compId);
      }
    });
    _scheduleQuoteCalculation();
  }

  void _updateCustomerInput(String compId, String fieldKey, dynamic value) {
    setState(() {
      _customerInputs['${compId}_$fieldKey'] = value;
    });
    _scheduleQuoteCalculation();
  }

  bool _validateCustomerInputs() {
    for (final comp in _availableComponents) {
      final compId = _componentId(comp);
      final offeringMode = _offeringMode(comp);
      if (offeringMode == 'NOT_OFFERED') continue;

      final isCustomerArranged = offeringMode == 'CUSTOMER_ARRANGED' ||
          comp['provision_mode'] == 'CUSTOMER_ARRANGED';
      final isIncluded = offeringMode == 'INCLUDED_IN_BASE';
      final isSelected = _selectedComponentIds.contains(compId);
      if (!isIncluded && !isCustomerArranged && !isSelected) continue;

      final allFields = (comp['requirement_fields'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e));
      final fields = allFields.where((f) {
        final appliesTo = f['applies_to']?.toString() ?? 'ALWAYS';
        if (isCustomerArranged) {
          return appliesTo == 'WHEN_CUSTOMER_ARRANGES' || appliesTo == 'ALWAYS';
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
    final listingId = widget.listing['id']?.toString() ?? '';
    final title = widget.listing['title']?.toString() ?? 'Product';
    final vendorId =
        widget.listing['vendor_id']?.toString() ?? 'vendor-unknown';
    final vendorName = widget.listing['vendor_name']?.toString() ?? 'Vendor';
    final pricingUnit = widget.listing['pricing_unit']?.toString() ?? 'unit';

    final selComps = _availableComponents
        .where((c) => _selectedComponentIds.contains(_componentId(c)))
        .toList();

    return CartItem(
      id: '${listingId}_${DateTime.now().millisecondsSinceEpoch}',
      listingId: listingId,
      listingTitle: title,
      vendorId: vendorId,
      vendorName: vendorName,
      quantity: _quantity,
      unitPrice: _unitPrice,
      moq: _moq,
      pricingUnit: pricingUnit,
      selectedComponentIds: Set.from(_selectedComponentIds),
      selectedComponents: selComps,
      customerInputs: _activeCustomerInputs,
      deliveryDistanceKm: _distanceKm,
      latestQuote: _liveQuote,
    );
  }

  void _addToCart() {
    if (!_validateCustomerInputs()) return;
    final item = _buildCartItem();
    CartService.instance.addItem(item);
    Navigator.of(context).pop();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${item.listingTitle} added to cart'),
        backgroundColor: AppTheme.primaryGreen,
        action: SnackBarAction(
          label: 'View Cart',
          textColor: Colors.white,
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const MultiVendorCartScreen()),
            );
          },
        ),
      ),
    );
  }

  void _buyNow() {
    if (!_validateCustomerInputs()) return;
    final item = _buildCartItem();
    CartService.instance.addItem(item);
    Navigator.of(context).pop();

    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const MultiVendorCartScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.listing['title']?.toString() ?? 'Product';
    final pricingUnit = widget.listing['pricing_unit']?.toString() ?? 'unit';
    final isDesktop = MediaQuery.sizeOf(context).width >= 700;

    final quoteTotal =
        (_liveQuote?['grand_total'] ?? _liveQuote?['total_amount']) as num?;
    final fallbackTotal = _quantity * _unitPrice;
    final displayTotal =
        quoteTotal != null ? quoteTotal.toDouble() : fallbackTotal;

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
            child: Row(
              children: [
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
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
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
                        ListingImageGallery(
                          item: widget.listing,
                          fallbackTitle: title,
                          height: isDesktop ? 180 : 145,
                        ),
                        const SizedBox(height: 14),
                        _buildQuantityAndDistanceCard(pricingUnit),
                        if (_availableComponents.isNotEmpty) ...[
                          const SizedBox(height: 16),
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
                              Text(
                                '${_selectedComponentIds.length} selected',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ..._availableComponents.map(_buildComponentTile),
                        ],
                        const SizedBox(height: 12),
                        _buildQuotationCard(displayTotal, pricingUnit),
                      ],
                    ),
                  ),
          ),

          // Sticky Footer
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: const BoxDecoration(
              color: AppTheme.white,
              border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.primaryGreenDark,
                        side: const BorderSide(
                          color: AppTheme.primaryGreen,
                          width: 1.5,
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: _addToCart,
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
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: _buyNow,
                      child: Text(
                        displayTotal > 0
                            ? 'Buy Now • ₹${displayTotal.toStringAsFixed(0)}'
                            : 'Buy Now',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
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

  Widget _buildQuantityAndDistanceCard(String pricingUnit) {
    final hasVendorTransport = _availableComponents.any((c) {
      final id = _componentId(c);
      final code =
          (c['code'] ?? c['component_key'] ?? '').toString().toLowerCase();
      final mode = _offeringMode(c);
      final provMode = c['provision_mode']?.toString() ?? 'VENDOR_PROVIDED';
      final isSelected =
          mode == 'INCLUDED_IN_BASE' || _selectedComponentIds.contains(id);
      return code.contains('transport') &&
          provMode != 'CUSTOMER_ARRANGED' &&
          mode != 'CUSTOMER_ARRANGED' &&
          isSelected;
    });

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
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Quantity ($pricingUnit)',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    if (_moq > 1)
                      Text(
                        'Min ${_moq.toInt()} $pricingUnit',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.remove, size: 18),
                    onPressed: _quantity > _moq
                        ? () {
                            setState(() => _quantity -= 1.0);
                            _scheduleQuoteCalculation();
                          }
                        : null,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      '${_quantity.toInt()}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add, size: 18),
                    onPressed: () {
                      setState(() => _quantity += 1.0);
                      _scheduleQuoteCalculation();
                    },
                  ),
                ],
              ),
            ],
          ),
          if (hasVendorTransport) ...[
            const Divider(height: 20, color: AppTheme.borderSubtle),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Delivery Distance',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                Text(
                  '${_distanceKm.toInt()} km',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                    color: AppTheme.primaryGreenDark,
                  ),
                ),
              ],
            ),
            Slider(
              value: _distanceKm,
              min: 1.0,
              max: 100.0,
              divisions: 99,
              activeColor: AppTheme.primaryGreen,
              label: '${_distanceKm.toInt()} km',
              onChanged: (val) {
                setState(() => _distanceKm = val);
                _scheduleQuoteCalculation();
              },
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
    if (offeringMode == 'NOT_OFFERED' || comp['is_offered'] == false) {
      return const SizedBox.shrink();
    }

    final isIncluded = offeringMode == 'INCLUDED_IN_BASE';
    final isCustomerArranged = offeringMode == 'CUSTOMER_ARRANGED' ||
        comp['provision_mode'] == 'CUSTOMER_ARRANGED';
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
    final rate = (pricingConfig['unit_rate'] ??
            pricingConfig['per_km_rate'] ??
            comp['rate']) as num? ??
        0.0;
    final serviceRadius =
        (comp['service_radius_km'] as num?)?.toDouble() ?? 25.0;

    final allFields = (comp['requirement_fields'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e));
    final fields = allFields.where((f) {
      final appliesTo = f['applies_to']?.toString() ?? 'ALWAYS';
      if (isCustomerArranged) {
        return appliesTo == 'WHEN_CUSTOMER_ARRANGES' || appliesTo == 'ALWAYS';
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
                              'Included in Price',
                              AppTheme.successBg,
                              AppTheme.successGreen,
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          code.contains('transport')
                              ? 'Included up to ${serviceRadius.toInt()} km (₹0 extra).'
                              : 'Included in base price (₹0 extra).',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textSecondary,
                          ),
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

    // 2. CUSTOMER ARRANGED
    if (isCustomerArranged) {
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
                        const SizedBox(height: 3),
                        Text(
                          'You arrange $name directly (₹0 vendor fee).',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.black,
                          ),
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

    if (quotedCost != null && quotedCost > 0) {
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
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isSelected ? AppTheme.borderFocused : AppTheme.borderSubtle,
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
                value: isSelected,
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
                      priceTag,
                      isSelected ? AppTheme.successBg : AppTheme.surfaceMuted,
                      isSelected ? AppTheme.successGreen : AppTheme.textPrimary,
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
                onChanged: (val) =>
                    _onComponentToggled(compId, val, isMandatory, offeringMode),
              ),
            ),
          if (isSelected && fields.isNotEmpty) ...[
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
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Price Summary',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              if (_quoting)
                const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppTheme.primaryGreen,
                  ),
                ),
            ],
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

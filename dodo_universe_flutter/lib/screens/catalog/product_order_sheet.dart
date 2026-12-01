import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/cart/cart_service.dart';
import '../../core/theme/app_theme.dart';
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
    final uPrice = (widget.listing['unit_price'] as num?)?.toDouble() ?? 100.0;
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
      final comps = rawList.cast<Map<String, dynamic>>();

      final selected = <String>{};
      final available = <Map<String, dynamic>>[];

      for (final c in comps) {
        final id = c['component_id']?.toString() ?? (c['id']?.toString() ?? '');
        final isMandatory = c['is_mandatory'] == true;
        final offeringMode = c['offering_mode']?.toString() ??
            (c['provision_mode'] == 'CUSTOMER_ARRANGED'
                ? 'CUSTOMER_ARRANGED'
                : (isMandatory ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON'));
        final isNotOffered = offeringMode == 'NOT_OFFERED' ||
            c['is_offered'] == false ||
            c['is_enabled'] == false;
        if (isNotOffered) continue;

        available.add(c);

        final isIncluded = offeringMode == 'INCLUDED_IN_BASE';
        final isCustomerArranged = offeringMode == 'CUSTOMER_ARRANGED' ||
            c['provision_mode'] == 'CUSTOMER_ARRANGED';

        // Auto-select if INCLUDED_IN_BASE, CUSTOMER_ARRANGED, isMandatory or is_default_selected
        if (isIncluded ||
            isCustomerArranged ||
            isMandatory ||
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
        customerInputs: _customerInputs,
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
      return; // Cannot toggle included or customer-arranged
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
      final compId =
          comp['component_id']?.toString() ?? (comp['id']?.toString() ?? '');
      final isMandatory = comp['is_mandatory'] == true;
      final offeringMode = comp['offering_mode']?.toString() ??
          (comp['provision_mode'] == 'CUSTOMER_ARRANGED'
              ? 'CUSTOMER_ARRANGED'
              : (isMandatory ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON'));
      if (offeringMode == 'NOT_OFFERED') continue;

      final isCustomerArranged = offeringMode == 'CUSTOMER_ARRANGED' ||
          comp['provision_mode'] == 'CUSTOMER_ARRANGED';
      final isIncluded = offeringMode == 'INCLUDED_IN_BASE';
      final isSelected = _selectedComponentIds.contains(compId);
      if (!isIncluded && !isCustomerArranged && !isSelected) continue;

      final allFields = (comp['requirement_fields'] as List? ?? [])
          .cast<Map<String, dynamic>>();
      final fields = allFields.where((f) {
        final appliesTo = f['applies_to']?.toString() ?? 'ALWAYS';
        if (isCustomerArranged) {
          return appliesTo == 'WHEN_CUSTOMER_ARRANGES' || appliesTo == 'ALWAYS';
        } else {
          return appliesTo == 'WHEN_VENDOR_PROVIDES' || appliesTo == 'ALWAYS';
        }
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
                    : 'Please fill required field: $label (${comp['name'] ?? ''})'),
                backgroundColor: Colors.red.shade700,
              ),
            );
            return false;
          }
        }

        if (strVal.isNotEmpty && !isBool) {
          final rules = f['validation_rules'] is Map
              ? (f['validation_rules'] as Map)
              : {};
          final minLen = int.tryParse(rules['min_length']?.toString() ?? '');
          final maxLen = int.tryParse(rules['max_length']?.toString() ?? '');
          final pattern = rules['pattern']?.toString() ?? '';

          if (minLen != null && strVal.length < minLen) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('$label must be at least $minLen characters'),
                backgroundColor: Colors.red.shade700,
              ),
            );
            return false;
          }
          if (maxLen != null && strVal.length > maxLen) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('$label must be at most $maxLen characters'),
                backgroundColor: Colors.red.shade700,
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
                    backgroundColor: Colors.red.shade700,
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
    final title = widget.listing['title']?.toString() ?? 'Material/Service';
    final vendorId =
        widget.listing['vendor_id']?.toString() ?? 'vendor-unknown';
    final vendorName = widget.listing['vendor_name']?.toString() ?? 'Vendor';
    final pricingUnit = widget.listing['pricing_unit']?.toString() ?? 'unit';

    final selComps = _availableComponents
        .where((c) =>
            _selectedComponentIds.contains(c['component_id']?.toString()))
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
      customerInputs: Map.from(_customerInputs),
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
        content: Text('${item.listingTitle} added to cart!'),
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
    final title = widget.listing['title']?.toString() ?? 'Product / Material';
    final pricingUnit = widget.listing['pricing_unit']?.toString() ?? 'unit';
    final isDesktop = MediaQuery.sizeOf(context).width >= 800;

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
        maxHeight: MediaQuery.of(context).size.height * 0.9,
      ),
      child: Column(
        children: [
          // Header Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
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
                            fontWeight: FontWeight.bold, fontSize: 18),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Base Price: ₹${_unitPrice.toStringAsFixed(2)} / $pricingUnit',
                        style: TextStyle(
                            color: Colors.grey.shade600, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),

          // Scrollable Body
          Expanded(
            child: _loadingComponents
                ? const Center(
                    child:
                        CircularProgressIndicator(color: AppTheme.primaryGreen))
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Quantity & Distance Selector
                        _buildQuantityAndDistanceRow(pricingUnit, isDesktop),
                        const SizedBox(height: 20),

                        // Dynamic Components Section
                        if (_availableComponents.isNotEmpty) ...[
                          Row(
                            children: [
                              const Icon(Icons.tune,
                                  size: 20, color: AppTheme.primaryGreen),
                              const SizedBox(width: 8),
                              const Text(
                                'Customize Service Package',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 16),
                              ),
                              const Spacer(),
                              Text(
                                '${_selectedComponentIds.length} selected',
                                style: TextStyle(
                                    fontSize: 12, color: Colors.grey.shade600),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Select only the components you need from this vendor (e.g. transport, loading, unloading).',
                            style: TextStyle(
                                fontSize: 12, color: Colors.grey.shade600),
                          ),
                          const SizedBox(height: 12),
                          ..._availableComponents.map(_buildComponentTile),
                          const SizedBox(height: 16),
                        ],

                        // Live Quotation Breakdown
                        _buildQuotationCard(displayTotal, pricingUnit),
                      ],
                    ),
                  ),
          ),

          // Action Buttons Footer
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
                  blurRadius: 10,
                  offset: const Offset(0, -3),
                ),
              ],
            ),
            child: SafeArea(
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.primaryGreen,
                        side: const BorderSide(
                            color: AppTheme.primaryGreen, width: 1.5),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.add_shopping_cart, size: 20),
                      label: const Text('Add to Cart',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      onPressed: _addToCart,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.flash_on, size: 20),
                      label: const Text('Buy Now',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      onPressed: _buyNow,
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

  Widget _buildQuantityAndDistanceRow(String pricingUnit, bool isDesktop) {
    final hasVendorTransport = _availableComponents.any((c) {
      final code =
          (c['code'] ?? c['component_key'] ?? '').toString().toLowerCase();
      final provMode = c['provision_mode']?.toString() ?? 'VENDOR_PROVIDED';
      return code.contains('transport') && provMode == 'VENDOR_PROVIDED';
    });

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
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
                    Text('Order Quantity ($pricingUnit)',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 13)),
                    if (_moq > 1)
                      Text('Minimum: ${_moq.toInt()} $pricingUnit',
                          style: TextStyle(
                              fontSize: 11, color: Colors.orange.shade800)),
                  ],
                ),
              ),
              Row(
                children: [
                  IconButton.filledTonal(
                    icon: const Icon(Icons.remove, size: 18),
                    onPressed: _quantity > _moq
                        ? () {
                            setState(() => _quantity -= 1.0);
                            _scheduleQuoteCalculation();
                          }
                        : null,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      '${_quantity.toInt()}',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                  ),
                  IconButton.filledTonal(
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
          const Divider(height: 24),
          if (hasVendorTransport)
            LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 360;
                if (isNarrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Delivery Distance (km)',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13)),
                      const Text('Used for accurate transport quote',
                          style: TextStyle(fontSize: 11, color: Colors.grey)),
                      Row(
                        children: [
                          Expanded(
                            child: Slider(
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
                          ),
                          Text(
                            '${_distanceKm.toInt()} km',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ],
                      ),
                    ],
                  );
                }
                return Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Delivery Distance (km)',
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 13)),
                          Text('Used for accurate transport quote',
                              style:
                                  TextStyle(fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 140,
                      child: Slider(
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
                    ),
                    Text(
                      '${_distanceKm.toInt()} km',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                  ],
                );
              },
            )
          else
            Row(
              children: [
                const Icon(Icons.storefront_outlined,
                    size: 18, color: AppTheme.primaryGreen),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Vendor Logistics: Materials only or Customer-Arranged Pickup (₹0 transport fee)',
                    style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade700,
                        fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildComponentTile(Map<String, dynamic> comp) {
    final compId =
        comp['component_id']?.toString() ?? (comp['id']?.toString() ?? '');
    final innerComp = comp['component'] as Map<String, dynamic>? ?? {};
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
    final offeringMode = comp['offering_mode']?.toString() ??
        (comp['provision_mode'] == 'CUSTOMER_ARRANGED'
            ? 'CUSTOMER_ARRANGED'
            : (isMandatory ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON'));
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
    final pricingConfig = comp['pricing_config'] as Map<String, dynamic>? ?? {};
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
        .cast<Map<String, dynamic>>();
    final fields = allFields.where((f) {
      final appliesTo = f['applies_to']?.toString() ?? 'ALWAYS';
      if (isCustomerArranged) {
        return appliesTo == 'WHEN_CUSTOMER_ARRANGES' || appliesTo == 'ALWAYS';
      } else {
        return appliesTo == 'WHEN_VENDOR_PROVIDES' || appliesTo == 'ALWAYS';
      }
    }).toList();

    // 1. INCLUDED IN BASE Component Card
    if (isIncluded) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: Colors.green.shade50.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              color: AppTheme.primaryGreen.withValues(alpha: 0.5), width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.green.shade100,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      code.contains('transport')
                          ? Icons.local_shipping_outlined
                          : code.contains('load')
                              ? Icons.unarchive_outlined
                              : Icons.check_circle_outline,
                      size: 20,
                      color: AppTheme.primaryGreenDark,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 14)),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.green.shade100,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text('INCLUDED IN BASE PRICE',
                                  style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryGreenDark)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          code.contains('transport')
                              ? 'Delivery up to ${serviceRadius.toInt()} km is fully included in the listing price. Customer pays ₹0 extra at checkout.'
                              : 'Included in your base product price. ₹0 extra charge.',
                          style: const TextStyle(
                              fontSize: 11, color: AppTheme.primaryGreenDark),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                        color: Colors.green.shade100,
                        borderRadius: BorderRadius.circular(6)),
                    child: const Text('₹0 Extra',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.primaryGreenDark)),
                  ),
                ],
              ),
            ),
            if (fields.isNotEmpty) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Delivery / Details for $name:',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.primaryGreenDark)),
                    const SizedBox(height: 8),
                    ...fields.map((f) => _buildRequirementField(compId, f)),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    }

    // 2. CUSTOMER ARRANGED Component Card
    if (isCustomerArranged) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: Colors.blue.shade50.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.blue.shade300, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade100,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      code.contains('transport')
                          ? Icons.local_shipping_outlined
                          : code.contains('load')
                              ? Icons.group_outlined
                              : Icons.person_pin_circle_outlined,
                      size: 20,
                      color: Colors.blue.shade800,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: Colors.black87)),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.blue.shade100,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'CUSTOMER RESPONSIBILITY / SELF-ARRANGED',
                                style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.amber.shade900),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Service without vendor $name: The vendor does not provide $name for this service. You are responsible for sending your own transport to pick up materials from the vendor premises.',
                          style: TextStyle(
                              fontSize: 11, color: Colors.blue.shade900),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade100,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text('₹0 Vendor Fee',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.blue)),
                  ),
                ],
              ),
            ),
            if (fields.isNotEmpty) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$name Details:',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.blue.shade900),
                    ),
                    const SizedBox(height: 8),
                    ...fields.map((f) => _buildRequirementField(compId, f)),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    }

    // 3. OPTIONAL ADD-ON Component Card
    String priceTag = 'Free';
    final compCosts =
        (_liveQuote?['component_costs'] as Map<String, dynamic>?) ?? {};
    final quotedCost = (compCosts[code] as num?)?.toDouble();

    if (quotedCost != null && quotedCost > 0) {
      priceTag = '+₹${quotedCost.toStringAsFixed(2)}';
    } else if (rate.toDouble() > 0) {
      if (pType == 'distance_matrix' || pType == 'per_km') {
        priceTag = '+₹$rate/km';
      } else if (pType == 'unit_multiplier' || pType == 'per_unit') {
        priceTag = '+₹$rate/unit';
      } else {
        priceTag = '+₹$rate';
      }
    } else if (baseFee > 0) {
      priceTag = '+₹$baseFee';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: isSelected
            ? AppTheme.primaryGreen.withValues(alpha: 0.04)
            : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isSelected ? AppTheme.primaryGreen : Colors.grey.shade300,
          width: isSelected ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            value: isSelected,
            activeColor: AppTheme.primaryGreen,
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color:
                          isSelected ? AppTheme.primaryGreen : Colors.black87,
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? AppTheme.primaryGreen.withValues(alpha: 0.1)
                        : Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    priceTag,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isSelected
                          ? AppTheme.primaryGreenDark
                          : Colors.black87,
                    ),
                  ),
                ),
              ],
            ),
            subtitle: desc.isNotEmpty
                ? Text(desc,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600))
                : null,
            onChanged: (val) =>
                _onComponentToggled(compId, val, isMandatory, offeringMode),
          ),

          // Dynamic requirements inputs if component selected
          if (isSelected && fields.isNotEmpty) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Details for $name:',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 8),
                  ...fields.map((f) => _buildRequirementField(compId, f)),
                ],
              ),
            ),
          ],
        ],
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
      return SwitchListTile(
        title: Text('$label${isReq ? ' *' : ''}',
            style: const TextStyle(fontSize: 13)),
        subtitle: helpText.isNotEmpty
            ? Text(helpText, style: const TextStyle(fontSize: 11))
            : null,
        value: currentVal,
        dense: true,
        activeThumbColor: AppTheme.primaryGreen,
        onChanged: (val) => _updateCustomerInput(compId, key, val),
      );
    }

    if (fType == 'select' && options.isNotEmpty) {
      final cur = _customerInputs[inputKey]?.toString();
      final val = (cur != null && options.contains(cur)) ? cur : null;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: DropdownButtonFormField<String>(
          initialValue: val,
          decoration: decoration,
          items: options
              .map((opt) => DropdownMenuItem(
                  value: opt,
                  child: Text(opt, style: const TextStyle(fontSize: 13))))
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
                suffixIcon: const Icon(Icons.calendar_today, size: 16)),
            child: Text(
              curStr.isNotEmpty
                  ? curStr
                  : (placeholder.isNotEmpty ? placeholder : 'Select date'),
              style: TextStyle(
                  fontSize: 13,
                  color: curStr.isNotEmpty
                      ? Colors.black87
                      : Colors.grey.shade600),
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
                suffixIcon: const Icon(Icons.access_time, size: 16)),
            child: Text(
              curStr.isNotEmpty
                  ? curStr
                  : (placeholder.isNotEmpty ? placeholder : 'Select time'),
              style: TextStyle(
                  fontSize: 13,
                  color: curStr.isNotEmpty
                      ? Colors.black87
                      : Colors.grey.shade600),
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
        (_liveQuote?['line_items'] as List?)?.cast<Map<String, dynamic>>() ??
            [];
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
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.backgroundLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Verified Price Breakdown',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              if (_quoting)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppTheme.primaryGreen),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (lineItems.isNotEmpty) ...[
            ...lineItems.map((item) {
              final title = item['title']?.toString() ?? '';
              final sub = (item['subtotal'] as num?)?.toDouble() ?? 0.0;
              final desc = item['description']?.toString() ?? '';
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: const TextStyle(fontSize: 13)),
                          if (desc.isNotEmpty)
                            Text(desc,
                                style: TextStyle(
                                    fontSize: 11, color: Colors.grey.shade600)),
                        ],
                      ),
                    ),
                    Text('₹${sub.toStringAsFixed(2)}',
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w500)),
                  ],
                ),
              );
            }),
          ] else ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Base Material (${_quantity.toInt()} $pricingUnit):',
                      style: const TextStyle(fontSize: 13)),
                  Text('₹${basePrice.toStringAsFixed(2)}',
                      style: const TextStyle(fontSize: 13)),
                ],
              ),
            ),
            ...compCosts.entries.where((e) => (e.value as num) > 0).map((e) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Service: ${e.key.replaceAll('_', ' ').toUpperCase()}',
                        style: const TextStyle(fontSize: 13)),
                    Text('+ ₹${(e.value as num).toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 13)),
                  ],
                ),
              );
            }),
            ...surcharges.entries.where((e) => (e.value as num) > 0).map((e) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Surcharge: ${e.key.replaceAll('_', ' ')}',
                        style: const TextStyle(fontSize: 13)),
                    Text('+ ₹${(e.value as num).toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 13)),
                  ],
                ),
              );
            }),
            if (platformFee > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Platform Fee (5%):',
                        style: TextStyle(fontSize: 13)),
                    Text('₹${platformFee.toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 13)),
                  ],
                ),
              ),
            if (taxAmount > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Estimated Taxes & GST (5%):',
                        style: TextStyle(fontSize: 13)),
                    Text('₹${taxAmount.toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 13)),
                  ],
                ),
              ),
          ],
          if (_quoteError != null) ...[
            const SizedBox(height: 8),
            Text(
              'Quote note: $_quoteError',
              style: TextStyle(fontSize: 12, color: Colors.orange.shade900),
            ),
          ],
          const Divider(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Estimated Total:',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              Text(
                '₹${displayTotal.toStringAsFixed(2)}',
                style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    color: AppTheme.primaryGreen),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

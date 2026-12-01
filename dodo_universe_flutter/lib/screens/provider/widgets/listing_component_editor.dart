import 'package:flutter/material.dart';
import '../../../core/api/api_client.dart';
import '../../../core/auth/go_auth_service.dart';
import '../../../core/responsive/responsive_layout.dart';
import '../../../core/theme/app_theme.dart';

class ListingComponentEditorDialog extends StatefulWidget {
  final Map<String, dynamic> listing;
  final String serviceId;

  const ListingComponentEditorDialog({
    super.key,
    required this.listing,
    required this.serviceId,
  });

  @override
  State<ListingComponentEditorDialog> createState() =>
      _ListingComponentEditorDialogState();
}

class _ListingComponentEditorDialogState
    extends State<ListingComponentEditorDialog> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;

  List<Map<String, dynamic>> _permittedMappings = [];
  // ignore: unused_field
  Map<String, Map<String, dynamic>> _configuredComponents =
      {}; // key: component_id

  // Form controllers per component
  final Map<String, TextEditingController> _baseFeeControllers = {};
  final Map<String, TextEditingController> _rateControllers = {};
  final Map<String, TextEditingController> _radiusControllers = {};
  final Map<String, bool> _enabledStates = {};
  final Map<String, String> _provisionModes = {};
  final Map<String, String> _offeringModes = {};

  @override
  void initState() {
    super.initState();
    _loadComponents();
  }

  @override
  void dispose() {
    for (var c in _baseFeeControllers.values) {
      c.dispose();
    }
    for (var c in _rateControllers.values) {
      c.dispose();
    }
    for (var c in _radiusControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadComponents() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final listingId = widget.listing['id']?.toString() ?? '';
    try {
      final results = await Future.wait([
        _api.listPermittedComponentsForService(widget.serviceId),
        _api.listComponentsForListing(listingId),
      ]);

      final permitted = (results[0] is Map && results[0]['items'] is List)
          ? List<Map<String, dynamic>>.from(results[0]['items'])
          : <Map<String, dynamic>>[];

      final configured = (results[1] is Map && results[1]['items'] is List)
          ? List<Map<String, dynamic>>.from(results[1]['items'])
          : <Map<String, dynamic>>[];

      final Map<String, Map<String, dynamic>> configuredMap = {};
      for (var c in configured) {
        final compId = c['component_id']?.toString() ?? '';
        configuredMap[compId] = c;
      }

      // Initialize form controllers for each permitted component
      for (var m in permitted) {
        final comp = m['component'] as Map<String, dynamic>? ?? {};
        final compId =
            comp['id']?.toString() ?? (m['component_id']?.toString() ?? '');
        final existing = configuredMap[compId];

        final rawMode = existing?['provision_mode']?.toString();
        final rawOffering = existing?['offering_mode']?.toString();
        final isEnabled = existing != null
            ? (existing['is_enabled'] == true)
            : (m['is_mandatory'] == true);
        final defaultMode = m['is_mandatory'] == true
            ? 'VENDOR_PROVIDED'
            : (isEnabled ? 'VENDOR_PROVIDED' : 'NOT_APPLICABLE');
        final mode =
            (rawMode != null && rawMode.isNotEmpty) ? rawMode : defaultMode;
        _provisionModes[compId] = mode;
        _enabledStates[compId] = mode == 'VENDOR_PROVIDED';

        final allowInclusion = m['allow_vendor_inclusion'] ?? true;
        final defaultOffering = m['is_mandatory'] == true
            ? (allowInclusion ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON')
            : (allowInclusion ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON');
        _offeringModes[compId] = (rawOffering != null && rawOffering.isNotEmpty)
            ? rawOffering
            : defaultOffering;

        final pricing =
            existing?['pricing_config'] as Map<String, dynamic>? ?? {};
        final priceControl =
            m['price_control']?.toString() ?? 'VENDOR_CONFIGURED';
        final adminPrice = (m['admin_fixed_price'] as num?)?.toDouble() ?? 0.0;

        if (priceControl == 'ADMIN_FIXED') {
          _baseFeeControllers[compId] =
              TextEditingController(text: adminPrice.toStringAsFixed(2));
          _rateControllers[compId] =
              TextEditingController(text: adminPrice.toStringAsFixed(2));
        } else {
          _baseFeeControllers[compId] = TextEditingController(
              text: (pricing['base_fee'] ?? 0.0).toString());
          _rateControllers[compId] = TextEditingController(
              text: (pricing['unit_rate'] ?? pricing['per_km_rate'] ?? 0.0)
                  .toString());
        }
        _radiusControllers[compId] = TextEditingController(
            text: (existing?['service_radius_km'] ?? 25.0).toString());
      }

      if (mounted) {
        setState(() {
          _permittedMappings = permitted;
          _configuredComponents = configuredMap;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _saveComponents() async {
    setState(() {
      _isSaving = true;
      _error = null;
    });

    final listingId = widget.listing['id']?.toString() ?? '';
    final List<Map<String, dynamic>> payload = [];

    for (var m in _permittedMappings) {
      final comp = m['component'] as Map<String, dynamic>? ?? {};
      final compId =
          comp['id']?.toString() ?? (m['component_id']?.toString() ?? '');
      final isMandatory = m['is_mandatory'] == true;
      final allowInclusion = m['allow_vendor_inclusion'] ?? true;
      final offeringMode = _offeringModes[compId] ??
          (isMandatory
              ? (allowInclusion ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON')
              : 'INCLUDED_IN_BASE');
      final isEnabled = offeringMode != 'NOT_OFFERED';

      final baseFee =
          double.tryParse(_baseFeeControllers[compId]?.text.trim() ?? '0') ??
              0.0;
      final rate =
          double.tryParse(_rateControllers[compId]?.text.trim() ?? '0') ?? 0.0;
      final radius =
          double.tryParse(_radiusControllers[compId]?.text.trim() ?? '25') ??
              25.0;

      final pricingType = comp['pricing_type'] ?? 'unit_multiplier';
      final isZeroRate = offeringMode == 'INCLUDED_IN_BASE' ||
          offeringMode == 'CUSTOMER_ARRANGED';
      final Map<String, dynamic> pricingConfig = {
        'pricing_type': pricingType,
        'base_fee': isZeroRate ? 0.0 : baseFee,
      };

      if (pricingType == 'distance_matrix') {
        pricingConfig['per_km_rate'] = isZeroRate ? 0.0 : rate;
      } else {
        pricingConfig['unit_rate'] = isZeroRate ? 0.0 : rate;
      }

      final mode = offeringMode == 'CUSTOMER_ARRANGED'
          ? 'CUSTOMER_ARRANGED'
          : offeringMode == 'NOT_OFFERED'
              ? 'NOT_APPLICABLE'
              : 'VENDOR_PROVIDED';
      payload.add({
        'component_id': compId,
        'offering_mode': offeringMode,
        'provision_mode': mode,
        'is_enabled': isEnabled,
        'pricing_config': pricingConfig,
        'service_radius_km': radius,
      });
    }

    try {
      await _api.saveListingComponents(listingId, payload);
      if (mounted) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content:
                  Text('Package components & pricing updated successfully!')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.listing['title'] ?? 'Listing Package Components';

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700, maxHeight: 650),
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Configure Dynamic Service Package',
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          title,
                          style: TextStyle(
                              color: Colors.grey.shade600, fontSize: 13),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 24),
              if (_error != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.red.shade200),
                  ),
                  child: Text(_error!,
                      style: const TextStyle(color: Colors.red, fontSize: 13)),
                ),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _permittedMappings.isEmpty
                        ? const Center(
                            child: Text(
                              'No service components configured by Admin for this Main Service yet.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.grey),
                            ),
                          )
                        : ListView.separated(
                            itemCount: _permittedMappings.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 16),
                            itemBuilder: (ctx, idx) =>
                                _buildComponentCard(_permittedMappings[idx]),
                          ),
              ),
              const Divider(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryColor,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 12),
                    ),
                    onPressed: _isSaving ? null : _saveComponents,
                    child: _isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Text('Save Package Configuration',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildComponentCard(Map<String, dynamic> mapping) {
    final comp = mapping['component'] as Map<String, dynamic>? ?? {};
    final compId =
        comp['id']?.toString() ?? (mapping['component_id']?.toString() ?? '');
    final name = comp['display_name'] ?? 'Component';
    final desc = comp['description'] ?? '';
    final pricingType = comp['pricing_type'] ?? 'unit_multiplier';
    final isMandatory = mapping['is_mandatory'] == true;
    final allowInclusion = mapping['allow_vendor_inclusion'] ?? true;
    final allowOptional = mapping['allow_vendor_optional'] ?? true;
    final allowCustomerArranged = mapping['allow_customer_arranged'] ?? true;
    final allowExclusion = (mapping['allow_exclusion'] ?? true) && !isMandatory;
    final priceControl =
        mapping['price_control']?.toString() ?? 'VENDOR_CONFIGURED';
    final adminFixedPrice =
        (mapping['admin_fixed_price'] as num?)?.toDouble() ?? 0.0;

    final offering = _offeringModes[compId] ??
        (isMandatory
            ? (allowInclusion ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON')
            : (allowInclusion ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON'));
    final isIncluded = offering == 'INCLUDED_IN_BASE';
    final isOptional = offering == 'OPTIONAL_ADDON';
    final isCustomerArranged = offering == 'CUSTOMER_ARRANGED';
    final isNotOffered = offering == 'NOT_OFFERED';

    final baseCtrl = _baseFeeControllers[compId]!;
    final rateCtrl = _rateControllers[compId]!;
    final radiusCtrl = _radiusControllers[compId]!;

    return Container(
      decoration: BoxDecoration(
        color: isIncluded
            ? Colors.green.shade50.withValues(alpha: 0.3)
            : isOptional
                ? Colors.teal.shade50.withValues(alpha: 0.3)
                : isCustomerArranged
                    ? Colors.blue.shade50.withValues(alpha: 0.3)
                    : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isIncluded
              ? AppTheme.primaryColor
              : isOptional
                  ? Colors.teal.shade400
                  : isCustomerArranged
                      ? Colors.blue.shade300
                      : Colors.grey.shade300,
          width: isIncluded || isOptional || isCustomerArranged ? 1.5 : 1,
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(name,
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 16)),
                        if (isMandatory) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                                color: Colors.amber.shade100,
                                borderRadius: BorderRadius.circular(4)),
                            child: const Text('Mandatory for Service',
                                style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.brown)),
                          ),
                        ],
                        if (priceControl == 'ADMIN_FIXED') ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                                color: Colors.purple.shade50,
                                borderRadius: BorderRadius.circular(4),
                                border:
                                    Border.all(color: Colors.purple.shade200)),
                            child: Text(
                                'Admin Fixed: ₹${adminFixedPrice.toStringAsFixed(2)}',
                                style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.purple.shade700)),
                          ),
                        ],
                      ],
                    ),
                    if (desc.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(desc,
                          style: TextStyle(
                              fontSize: 12, color: Colors.grey.shade600)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Offering Mode Selector (4 Decoupled Choices)
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (allowInclusion)
                ChoiceChip(
                  label: const Text('Included in Base',
                      style: TextStyle(fontSize: 12)),
                  selected: isIncluded,
                  avatar: Icon(Icons.all_inclusive,
                      size: 14,
                      color: isIncluded ? Colors.white : Colors.grey.shade700),
                  selectedColor: AppTheme.primaryColor,
                  labelStyle: TextStyle(
                      color: isIncluded ? Colors.white : Colors.black87,
                      fontWeight:
                          isIncluded ? FontWeight.bold : FontWeight.normal),
                  onSelected: (val) {
                    if (val) {
                      setState(() {
                        _offeringModes[compId] = 'INCLUDED_IN_BASE';
                        _provisionModes[compId] = 'VENDOR_PROVIDED';
                        _enabledStates[compId] = true;
                      });
                    }
                  },
                ),
              if (allowOptional)
                ChoiceChip(
                  label: const Text('Optional Add-on',
                      style: TextStyle(fontSize: 12)),
                  selected: isOptional,
                  avatar: Icon(Icons.add_shopping_cart,
                      size: 14,
                      color: isOptional ? Colors.white : Colors.grey.shade700),
                  selectedColor: Colors.teal.shade700,
                  labelStyle: TextStyle(
                      color: isOptional ? Colors.white : Colors.black87,
                      fontWeight:
                          isOptional ? FontWeight.bold : FontWeight.normal),
                  onSelected: (val) {
                    if (val) {
                      setState(() {
                        _offeringModes[compId] = 'OPTIONAL_ADDON';
                        _provisionModes[compId] = 'VENDOR_PROVIDED';
                        _enabledStates[compId] = true;
                      });
                    }
                  },
                ),
              if (allowCustomerArranged)
                ChoiceChip(
                  label: const Text('Customer Arranged',
                      style: TextStyle(fontSize: 12)),
                  selected: isCustomerArranged,
                  avatar: Icon(Icons.person_pin_circle_outlined,
                      size: 14,
                      color: isCustomerArranged
                          ? Colors.white
                          : Colors.grey.shade700),
                  selectedColor: Colors.blue.shade700,
                  labelStyle: TextStyle(
                      color: isCustomerArranged ? Colors.white : Colors.black87,
                      fontWeight: isCustomerArranged
                          ? FontWeight.bold
                          : FontWeight.normal),
                  onSelected: (val) {
                    if (val) {
                      setState(() {
                        _offeringModes[compId] = 'CUSTOMER_ARRANGED';
                        _provisionModes[compId] = 'CUSTOMER_ARRANGED';
                        _enabledStates[compId] = false;
                      });
                    }
                  },
                ),
              if (allowExclusion)
                ChoiceChip(
                  label:
                      const Text('Not Offered', style: TextStyle(fontSize: 12)),
                  selected: isNotOffered,
                  avatar: Icon(Icons.block_outlined,
                      size: 14,
                      color:
                          isNotOffered ? Colors.white : Colors.grey.shade700),
                  selectedColor: Colors.grey.shade700,
                  labelStyle: TextStyle(
                      color: isNotOffered ? Colors.white : Colors.black87,
                      fontWeight:
                          isNotOffered ? FontWeight.bold : FontWeight.normal),
                  onSelected: (val) {
                    if (val) {
                      setState(() {
                        _offeringModes[compId] = 'NOT_OFFERED';
                        _provisionModes[compId] = 'NOT_APPLICABLE';
                        _enabledStates[compId] = false;
                      });
                    }
                  },
                ),
            ],
          ),

          // 1. INCLUDED IN BASE Details
          if (isIncluded) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.green.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.check_circle_outline,
                          size: 18, color: AppTheme.primaryColor),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Included in your base listing price. Customer pays ₹0 extra at checkout.',
                          style: TextStyle(
                              fontSize: 12,
                              color: Colors.green.shade900,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  if (pricingType == 'distance_matrix') ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: radiusCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Included Delivery Radius (KM)',
                        hintText: 'e.g. 25',
                        helperText:
                            'Deliveries within this distance are covered in base price',
                        isDense: true,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],

          // 2. OPTIONAL ADD-ON Pricing inputs
          if (isOptional) ...[
            const SizedBox(height: 12),
            if (priceControl == 'ADMIN_FIXED') ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.purple.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.purple.shade200),
                ),
                child: Row(
                  children: [
                    Icon(Icons.lock_outline,
                        size: 18, color: Colors.purple.shade700),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Admin Fixed Price: ₹${adminFixedPrice.toStringAsFixed(2)} added at checkout if selected. Price is locked platform-wide.',
                        style: TextStyle(
                            fontSize: 12,
                            color: Colors.purple.shade900,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (priceControl == 'FREE') ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.green.shade200),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.card_giftcard,
                        size: 18, color: AppTheme.primaryColor),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Complimentary Add-on: Provided to customer at ₹0 additional charge.',
                        style: TextStyle(
                            fontSize: 12,
                            color: Colors.green.shade900,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              const Divider(height: 24),
              Text(
                'Pricing Formula (${_formatPricingType(pricingType)})',
                style:
                    const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 10),
              ResponsiveRowColumn(
                isColumn: MediaQuery.of(context).size.width < 500,
                spacing: 12,
                children: [
                  TextField(
                    controller: baseCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Base Flat Fee (₹)',
                      hintText: 'e.g. 500.00',
                      isDense: true,
                    ),
                  ),
                  TextField(
                    controller: rateCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: pricingType == 'distance_matrix'
                          ? 'Rate per KM (₹)'
                          : 'Rate per Unit (₹)',
                      hintText: 'e.g. 15.00',
                      isDense: true,
                    ),
                  ),
                  if (pricingType == 'distance_matrix')
                    TextField(
                      controller: radiusCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Max Delivery Radius (KM)',
                        hintText: 'e.g. 25',
                        isDense: true,
                      ),
                    ),
                ],
              ),
            ],
          ],

          // 3. CUSTOMER ARRANGED Banner
          if (isCustomerArranged) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.blue.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.blue.shade200),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline,
                      size: 18, color: Colors.blue.shade700),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Customer will arrange and pay their own $name provider directly outside this order. ₹0 added to vendor total.',
                      style:
                          TextStyle(fontSize: 12, color: Colors.blue.shade900),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // 4. NOT OFFERED Banner
          if (isNotOffered && !isMandatory) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(8)),
              child: Text(
                'Not provided. This service is excluded from your listing.',
                style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade600,
                    fontStyle: FontStyle.italic),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _formatPricingType(String type) {
    switch (type) {
      case 'distance_matrix':
        return 'Base Fee + Distance/KM';
      case 'tiered_slab':
        return 'Volume Slabs';
      case 'fixed_flat':
        return 'Fixed Flat Rate';
      default:
        return 'Quantity Multiplier';
    }
  }
}

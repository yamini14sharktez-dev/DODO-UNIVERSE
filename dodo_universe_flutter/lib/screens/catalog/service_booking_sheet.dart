import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/auth/guest_auth_guard.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/header_location_and_search.dart';
import '../../core/widgets/listing_image_gallery.dart';

class ServiceBookingSheet extends StatefulWidget {
  final Map<String, dynamic> listing;
  final VoidCallback onBooked;

  const ServiceBookingSheet({
    super.key,
    required this.listing,
    required this.onBooked,
  });

  @override
  State<ServiceBookingSheet> createState() => _ServiceBookingSheetState();
}

class _ServiceBookingSheetState extends State<ServiceBookingSheet> {
  final _addressCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  ApiClient get _api => GoAuthService.instance.apiClient;

  late DateTime _selectedDate;
  int _selectedHour = 9; // First valid slot in _availableHours (09:00 IST)
  final int _durationHours = 2;
  bool _isSubmitting = false;
  String? _error;
  bool _isSlotConflict = false;

  List<Map<String, dynamic>> _savedAddresses = [];
  Map<String, dynamic>? _selectedSavedAddress;

  bool _loadingComponents = true;
  List<Map<String, dynamic>> _availableComponents = [];
  final Set<String> _selectedComponentIds = {};
  final Map<String, dynamic> _customerInputs = {};
  double _distanceKm = 5.0;

  static const List<int> _availableHours = [9, 11, 14, 16, 18];

  @override
  void initState() {
    super.initState();
    _selectedDate = DateTime.now().add(const Duration(days: 1));
    _loadDefaultAddress();
    _loadComponents();
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  double get _basePrice {
    final finP = (widget.listing['final_price'] as num?)?.toDouble();
    final regP = (widget.listing['regular_price'] as num?)?.toDouble();
    final uPrice = (widget.listing['unit_price'] as num?)?.toDouble() ?? 0.0;
    return finP ?? (regP ?? uPrice);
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

  Future<void> _loadDefaultAddress() async {
    try {
      final parsed = await DataSyncService.instance.fetchAddresses(_api);
      if (!mounted || parsed.isEmpty) return;
      final defaultAddr = parsed.firstWhere(
        (a) => a['is_default'] == true,
        orElse: () => parsed.first,
      );
      final full = defaultAddr['full_address']?.toString().trim() ?? '';
      setState(() {
        _savedAddresses = parsed;
        _selectedSavedAddress = defaultAddr;
        if (full.isNotEmpty && _addressCtrl.text.trim().isEmpty) {
          _addressCtrl.text = full;
        }
      });
    } catch (_) {
      // Allow manual address entry if saved addresses cannot be loaded.
    }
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
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingComponents = false);
      }
    }
  }

  Future<void> _openSavedAddressPicker() async {
    final isWide = MediaQuery.sizeOf(context).width >= 700;
    final sheet = SavedAddressSelectorSheet(
      apiClient: _api,
      initialAddresses: _savedAddresses,
      selectedAddressId: _selectedSavedAddress?['id']?.toString(),
      onAddressesUpdated: (updated) {
        final def = updated.cast<Map<String, dynamic>?>().firstWhere(
              (a) => a?['is_default'] == true,
              orElse: () => updated.isNotEmpty ? updated.first : null,
            );
        if (!mounted) return;
        setState(() {
          _savedAddresses = updated;
          _selectedSavedAddress = def;
          final full = def?['full_address']?.toString().trim() ?? '';
          if (full.isNotEmpty) _addressCtrl.text = full;
          _error = null;
        });
      },
    );
    if (isWide) {
      await showDialog(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          child: sheet,
        ),
      );
    } else {
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: sheet,
        ),
      );
    }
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

  double _componentEstimatedCost(Map<String, dynamic> comp) {
    final mode = _offeringMode(comp);
    if (mode == 'INCLUDED_IN_BASE' ||
        mode == 'CUSTOMER_ARRANGED' ||
        comp['provision_mode'] == 'CUSTOMER_ARRANGED') {
      return 0.0;
    }
    final innerComp = comp['component'] is Map
        ? Map<String, dynamic>.from(comp['component'] as Map)
        : const <String, dynamic>{};
    final pType = comp['pricing_type']?.toString() ??
        innerComp['pricing_type']?.toString() ??
        'fixed_flat';
    final pricingConfig = comp['pricing_config'] is Map
        ? Map<String, dynamic>.from(comp['pricing_config'] as Map)
        : const <String, dynamic>{};
    final baseFee = (pricingConfig['base_fee'] as num?)?.toDouble() ??
        ((comp['base_fee'] ?? comp['minimum_fee']) as num?)?.toDouble() ??
        0.0;
    final perKmRate = (pricingConfig['per_km_rate'] as num?)?.toDouble() ?? 0.0;
    final unitRate = (pricingConfig['unit_rate'] as num?)?.toDouble() ??
        (comp['rate'] as num?)?.toDouble() ??
        0.0;

    if (pType == 'distance_matrix' || pType == 'per_km') {
      final kmRate = perKmRate > 0 ? perKmRate : unitRate;
      return baseFee + (kmRate * _distanceKm);
    }
    if (pType == 'unit_multiplier' || pType == 'per_unit') {
      return baseFee + unitRate;
    }
    return baseFee > 0 ? baseFee : unitRate;
  }

  double get _estimatedComponentsTotal {
    double total = 0.0;
    for (final comp in _availableComponents) {
      final id = _componentId(comp);
      final mode = _offeringMode(comp);
      if (mode == 'INCLUDED_IN_BASE' ||
          mode == 'CUSTOMER_ARRANGED' ||
          comp['provision_mode'] == 'CUSTOMER_ARRANGED') {
        continue;
      }
      if (_selectedComponentIds.contains(id)) {
        total += _componentEstimatedCost(comp);
      }
    }
    return total;
  }

  bool get _needsDistanceSlider => _availableComponents.any((comp) {
        final id = _componentId(comp);
        final mode = _offeringMode(comp);
        if (mode == 'CUSTOMER_ARRANGED' ||
            comp['provision_mode'] == 'CUSTOMER_ARRANGED') {
          return false;
        }
        if (mode != 'INCLUDED_IN_BASE' && !_selectedComponentIds.contains(id)) {
          return false;
        }
        final innerComp = comp['component'] is Map
            ? Map<String, dynamic>.from(comp['component'] as Map)
            : const <String, dynamic>{};
        final pType = comp['pricing_type']?.toString() ??
            innerComp['pricing_type']?.toString() ??
            '';
        return pType == 'distance_matrix' || pType == 'per_km';
      });

  bool _validateComponentInputs() {
    for (final comp in _availableComponents) {
      final compId = _componentId(comp);
      final mode = _offeringMode(comp);
      if (mode == 'NOT_OFFERED') continue;

      final isCustomerArranged = mode == 'CUSTOMER_ARRANGED' ||
          comp['provision_mode'] == 'CUSTOMER_ARRANGED';
      final isIncluded = mode == 'INCLUDED_IN_BASE';
      final isSelected = _selectedComponentIds.contains(compId);
      if (!isIncluded && !isCustomerArranged && !isSelected) continue;

      final allFields = (comp['requirement_fields'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e));
      final fields = allFields.where((f) {
        final key = f['field_key']?.toString() ?? '';
        if (key == 'service_address') return false;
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
            setState(() {
              _error = isBool
                  ? 'Please confirm: $label'
                  : 'Please fill required field: $label';
            });
            return false;
          }
        }
      }
    }
    return true;
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 90)),
    );
    if (picked != null) {
      setState(() {
        _selectedDate = picked;
        _isSlotConflict = false;
        _error = null;
      });
    }
  }

  Future<void> _submitBooking() async {
    if (!GuestAuthGuard.isAuthenticated()) {
      final ok = await GuestAuthGuard.requireAuth(
        context,
        actionDescription: 'book this service',
      );
      if (!ok || !mounted) return;
    }
    final addressText = _addressCtrl.text.trim();
    if (addressText.isEmpty) {
      setState(() => _error = 'Service address is required');
      return;
    }
    if (!_validateComponentInputs()) return;

    setState(() {
      _isSubmitting = true;
      _error = null;
      _isSlotConflict = false;
    });

    try {
      final vendorId = widget.listing['vendor_id']?.toString() ?? '';
      final listingId = widget.listing['id']?.toString() ?? '';

      // Convert selected IST (UTC+05:30) slot accurately to UTC RFC3339
      final startAtUtc = DateTime.utc(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day,
        _selectedHour,
        0,
      ).subtract(const Duration(hours: 5, minutes: 30));
      final endAtUtc = startAtUtc.add(Duration(hours: _durationHours));
      final dateStr =
          '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';

      final serviceAddress = <String, dynamic>{
        'full_address': addressText,
        if (_selectedSavedAddress?['id'] != null)
          'address_id': _selectedSavedAddress!['id'].toString(),
        if (_selectedSavedAddress?['label'] != null)
          'label': _selectedSavedAddress!['label'].toString(),
        if (_selectedSavedAddress?['city'] != null)
          'city': _selectedSavedAddress!['city'].toString(),
        if (_selectedSavedAddress?['latitude'] != null)
          'latitude': _selectedSavedAddress!['latitude'],
        if (_selectedSavedAddress?['longitude'] != null)
          'longitude': _selectedSavedAddress!['longitude'],
      };

      final activeInputs = _activeCustomerInputs;
      final payload = <String, dynamic>{
        'vendor_id': vendorId,
        'listing_id': listingId,
        'service_date': dateStr,
        'timezone': 'Asia/Kolkata',
        'start_at': startAtUtc.toIso8601String(),
        'end_at': endAtUtc.toIso8601String(),
        'service_address': serviceAddress,
        'special_instructions': _notesCtrl.text.trim(),
        if (_selectedComponentIds.isNotEmpty)
          'selected_component_ids': _selectedComponentIds.toList(),
        if (activeInputs.isNotEmpty) 'customer_inputs': activeInputs,
        if (_needsDistanceSlider) 'delivery_distance_km': _distanceKm,
      };

      final res = await _api.bookServiceAppointment(payload);

      DataSyncService.instance.invalidate(const [
        SyncTopic.orders,
        SyncTopic.notifications,
        SyncTopic.vendorOrders,
      ]);

      if (mounted) {
        String status = '';
        if (res is Map) {
          final orderMap = res['order'] is Map ? res['order'] as Map : null;
          final bookingMap =
              res['booking'] is Map ? res['booking'] as Map : null;
          status = (orderMap?['status'] ??
                  bookingMap?['booking_status'] ??
                  res['status'] ??
                  '')
              .toString()
              .toLowerCase();
        }
        final confirmMsg = status == 'confirmed'
            ? 'Booking confirmed! Track in My Orders.'
            : 'Booking request submitted! Track status in My Orders.';

        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(confirmMsg),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
        widget.onBooked();
      }
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceAll('Exception: ', '');
        final isConflict = msg.contains('SLOT_UNAVAILABLE') ||
            msg.contains('already booked') ||
            msg.contains('409');
        setState(() {
          _error = isConflict
              ? 'This slot is already taken. Please select another time or date.'
              : msg;
          _isSlotConflict = isConflict;
          _isSubmitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.listing['title']?.toString() ?? 'Service';
    final pricingUnit = widget.listing['pricing_unit']?.toString() ?? 'visit';
    final isDesktop = MediaQuery.sizeOf(context).width >= 700;

    final basePrice = _basePrice;
    final addonsTotal = _estimatedComponentsTotal;
    final estimatedTotal = basePrice + addonsTotal;

    final dateDisplay =
        '${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}';
    final timeDisplay =
        '${_selectedHour.toString().padLeft(2, '0')}:00 – ${(_selectedHour + _durationHours).toString().padLeft(2, '0')}:00 IST';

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
                        basePrice > 0
                            ? '₹${basePrice.toStringAsFixed(0)} / $pricingUnit • $_durationHours hr slot'
                            : 'Price on request • $_durationHours hr slot',
                        style: const TextStyle(
                          color: AppTheme.primaryGreenDark,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),

          // Scrollable Body
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                16,
                14,
                16,
                MediaQuery.of(context).viewInsets.bottom + 16,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ListingImageGallery(
                    item: widget.listing,
                    fallbackTitle: title,
                    height: isDesktop ? 170 : 135,
                  ),
                  const SizedBox(height: 12),

                  if (_error != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppTheme.black,
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _isSlotConflict
                                ? Icons.event_busy_rounded
                                : Icons.error_outline_rounded,
                            color: AppTheme.black,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                color: AppTheme.black,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                  // Date Picker
                  InkWell(
                    onTap: _pickDate,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 11),
                      decoration: BoxDecoration(
                        color: AppTheme.backgroundLight,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.calendar_today_rounded,
                            size: 18,
                            color: AppTheme.primaryGreen,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Service Date',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                Text(
                                  dateDisplay,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Text(
                            'Change',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryGreen,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Time Slot Selector
                  const Text(
                    'Time Slot (IST)',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _availableHours.map((hour) {
                      final isSelected = _selectedHour == hour;
                      final label =
                          '${hour.toString().padLeft(2, '0')}:00 – ${(hour + _durationHours).toString().padLeft(2, '0')}:00';
                      return ChoiceChip(
                        label: Text(label),
                        selected: isSelected,
                        onSelected: (_) {
                          setState(() {
                            _selectedHour = hour;
                            _isSlotConflict = false;
                            _error = null;
                          });
                        },
                        selectedColor: AppTheme.primaryGreen,
                        backgroundColor: AppTheme.surfaceWhite,
                        side: BorderSide(
                          color: isSelected
                              ? AppTheme.primaryGreen
                              : AppTheme.borderSubtle,
                        ),
                        labelStyle: TextStyle(
                          color:
                              isSelected ? Colors.white : AppTheme.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),

                  // Saved Address Row + Editable Address
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Service Address',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _openSavedAddressPicker,
                        icon: const Icon(Icons.location_on_outlined, size: 16),
                        label: Text(
                          _selectedSavedAddress?['label']
                                      ?.toString()
                                      .isNotEmpty ==
                                  true
                              ? _selectedSavedAddress!['label'].toString()
                              : 'Saved Addresses',
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.primaryGreenDark,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _addressCtrl,
                    minLines: 1,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      hintText: 'Enter full service address *',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _notesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Notes / Gate Code (optional)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),

                  // Dynamic Admin Components (Option A)
                  if (_loadingComponents) ...[
                    const SizedBox(height: 14),
                    const Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.primaryGreen,
                        ),
                      ),
                    ),
                  ] else if (_availableComponents.isNotEmpty) ...[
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
                            'Service Options & Add-ons',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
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
                    const SizedBox(height: 8),
                    ..._availableComponents.map(_buildComponentTile),
                    if (_needsDistanceSlider) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Estimated Distance',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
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
                        min: 1,
                        max: 50,
                        divisions: 49,
                        activeColor: AppTheme.primaryGreen,
                        onChanged: (v) => setState(() => _distanceKm = v),
                      ),
                    ],
                  ],

                  const SizedBox(height: 14),

                  // Compact Summary Box
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.black,
                        width: 1.5,
                      ),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            const Text(
                              'Slot',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '$dateDisplay, $timeDisplay',
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (addonsTotal > 0) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  'Selected Add-ons',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ),
                              Text(
                                '+₹${addonsTotal.toStringAsFixed(0)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ],
                        const Divider(height: 14, color: AppTheme.borderSubtle),
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Estimated Total',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13.5,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ),
                            Text(
                              estimatedTotal > 0
                                  ? '₹${estimatedTotal.toStringAsFixed(2)}'
                                  : 'Price on request',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15.5,
                                color: AppTheme.primaryGreenDark,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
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
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: _isSubmitting ? null : _submitBooking,
                  child: _isSubmitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : Text(
                          estimatedTotal > 0
                              ? 'Confirm Booking • ₹${estimatedTotal.toStringAsFixed(0)}'
                              : 'Confirm Booking',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ),
          ),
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
    final mode = _offeringMode(comp);
    if (mode == 'NOT_OFFERED' || comp['is_offered'] == false) {
      return const SizedBox.shrink();
    }

    final isMandatory = comp['is_mandatory'] == true;
    final isIncluded = mode == 'INCLUDED_IN_BASE';
    final isCustomerArranged = mode == 'CUSTOMER_ARRANGED' ||
        comp['provision_mode'] == 'CUSTOMER_ARRANGED';
    final isSelected = isIncluded ||
        isCustomerArranged ||
        isMandatory ||
        _selectedComponentIds.contains(compId);

    final allFields = (comp['requirement_fields'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e));
    final fields = allFields.where((f) {
      final key = f['field_key']?.toString() ?? '';
      if (key == 'service_address') return false;
      final appliesTo = f['applies_to']?.toString() ?? 'ALWAYS';
      if (isCustomerArranged) {
        return appliesTo == 'WHEN_CUSTOMER_ARRANGES' ||
            appliesTo == 'ALWAYS' ||
            appliesTo == 'RESPONSIBLE_PARTY';
      }
      return appliesTo == 'WHEN_VENDOR_PROVIDES' || appliesTo == 'ALWAYS';
    }).toList();

    if (isIncluded || isCustomerArranged) {
      final pillBg = isIncluded ? AppTheme.successBg : AppTheme.surfaceMuted;
      final pillFg =
          isIncluded ? AppTheme.successGreen : AppTheme.textSecondary;
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isIncluded ? AppTheme.successBorder : AppTheme.borderSubtle,
            width: 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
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
                          fontSize: 13,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: pillBg,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: AppTheme.black),
                        ),
                        child: Text(
                          isIncluded ? 'Included' : 'Self-arranged',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: pillFg,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Text(
                  '₹0',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                    color: AppTheme.black,
                  ),
                ),
              ],
            ),
            if (fields.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...fields.map((f) => _buildRequirementField(compId, f)),
            ],
          ],
        ),
      );
    }

    final estCost = _componentEstimatedCost(comp);
    final priceTag =
        estCost > 0 ? '+₹${estCost.toStringAsFixed(0)}' : 'Optional';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(10),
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
                                fontSize: 13,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.infoBg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'Mandatory',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.infoBlue,
                                ),
                              ),
                            ),
                            Text(
                              priceTag,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary,
                              ),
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
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      priceTag,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isSelected
                            ? AppTheme.successGreen
                            : AppTheme.textSecondary,
                      ),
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
                onChanged: (val) {
                  setState(() {
                    if (val) {
                      _selectedComponentIds.add(compId);
                    } else {
                      _selectedComponentIds.remove(compId);
                    }
                    _error = null;
                  });
                },
              ),
            ),
          if (isSelected && fields.isNotEmpty) ...[
            const Divider(height: 1, color: AppTheme.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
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

  Widget _buildRequirementField(String compId, Map<String, dynamic> field) {
    final key = field['field_key']?.toString() ?? '';
    final label = (field['field_label'] ?? field['label'] ?? key).toString();
    final fType = field['field_type']?.toString() ?? 'text';
    final isReq = field['is_required'] == true;
    final placeholder = field['placeholder']?.toString() ?? '';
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
      border: const OutlineInputBorder(),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    );

    if (fType == 'boolean') {
      return Material(
        type: MaterialType.transparency,
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text('$label${isReq ? ' *' : ''}',
              style: const TextStyle(fontSize: 12.5)),
          value: _customerInputs[inputKey] == true,
          onChanged: (val) => setState(() => _customerInputs[inputKey] = val),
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
            if (v != null) setState(() => _customerInputs[inputKey] = v);
          },
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextFormField(
        initialValue: _customerInputs[inputKey]?.toString(),
        keyboardType: fType == 'number'
            ? TextInputType.number
            : (fType == 'phone' ? TextInputType.phone : TextInputType.text),
        decoration: decoration,
        onChanged: (val) => setState(() => _customerInputs[inputKey] = val),
      ),
    );
  }
}

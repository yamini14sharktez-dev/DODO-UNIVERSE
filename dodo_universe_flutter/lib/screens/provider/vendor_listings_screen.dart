import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import 'create_listing_screen.dart';
import 'dynamic_form_screen.dart';
import 'vendor_orders_screen.dart';
import 'widgets/listing_component_editor.dart';
import 'widgets/listing_image_uploader.dart';
import 'widgets/suggest_category_dialog.dart';
import 'widgets/vendor_category_manager_dialog.dart';

class VendorListingsScreen extends StatefulWidget {
  final Map<String, dynamic>? service;
  final Map<String, dynamic>? application;
  final bool isEmbedded;
  final ApiClient? apiClient;

  const VendorListingsScreen({
    super.key,
    this.service,
    this.application,
    this.isEmbedded = false,
    this.apiClient,
  });

  @override
  State<VendorListingsScreen> createState() => _VendorListingsScreenState();
}

class _VendorListingsScreenState extends State<VendorListingsScreen>
    with AutoRefreshMixin<VendorListingsScreen> {
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  List<dynamic> _listings = [];
  List<dynamic> _updateRequests = [];
  List<Map<String, dynamic>> _availableServices = [];
  List<Map<String, dynamic>> _vendorCategories = [];
  String _statusFilter = 'all'; // all, approved, pending, needs_action, draft
  String? _vendorCategoryFilter; // null = all, '__ungrouped__', or group ID
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  bool _isFetching = false;
  String? _error;

  @override
  Set<SyncTopic> get syncTopics =>
      const {SyncTopic.vendorListings, SyncTopic.vendorCategories};

  @override
  Future<void> onAutoRefresh({required bool silent}) => _loadData(silent: true);

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData({bool silent = false}) async {
    if (_isFetching) return;
    _isFetching = true;
    final shouldSilent = silent || _hasLoadedOnce;
    if (!shouldSilent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final results = await Future.wait([
        _api.listVendorListings(),
        _api.listListingUpdateRequests(),
        _api.getAvailableMainServices(),
        _api.listServiceApplications(),
        _api
            .listVendorCategories(
                mainServiceId: widget.service?['id']?.toString())
            .catchError((_) => <dynamic>[]),
      ]);

      if (mounted) {
        final allListings = results[0] is List
            ? List<Map<String, dynamic>>.from(results[0] as List)
            : <Map<String, dynamic>>[];
        final allUpdates = results[1] is List ? results[1] as List : [];
        final rawServices = results[2] is List
            ? List<Map<String, dynamic>>.from(results[2] as List)
            : <Map<String, dynamic>>[];
        final apps = results[3] is List ? results[3] as List : [];

        // Filter to only Main Services where the vendor has an approved application
        final approvedMainIds = <String>{};
        for (final a in apps) {
          if (a is Map &&
              a['status']?.toString() == 'approved' &&
              a['category_id'] != null) {
            approvedMainIds.add(a['category_id'].toString());
          }
        }
        if (widget.service != null && widget.service!['id'] != null) {
          _availableServices = [widget.service!];
        } else {
          _availableServices = rawServices
              .where((s) => approvedMainIds.contains(s['id']?.toString() ?? ''))
              .toList();
        }

        // Filter listings under this service or show all vendor listings
        final serviceId = widget.service?['id']?.toString() ?? '';
        List<Map<String, dynamic>> filteredListings = serviceId.isNotEmpty
            ? allListings.where((item) {
                final catId = item['category_id']?.toString() ?? '';
                return catId == serviceId ||
                    (widget.service != null &&
                        _isChildCategory(catId, widget.service!));
              }).toList()
            : allListings;

        // SAFETY FALLBACK: If database product_listings table has no rows yet (e.g. pending review),
        // synthesize from submitted_data['customized_listings'] so the vendor NEVER sees an empty screen!
        if (filteredListings.isEmpty && widget.application != null) {
          final sData = widget.application!['submitted_data'] is Map
              ? (widget.application!['submitted_data'] as Map)
              : {};
          if (sData['customized_listings'] is Map) {
            final cMap = sData['customized_listings'] as Map;
            final synthesized = <Map<String, dynamic>>[];
            cMap.forEach((k, v) {
              if (v is Map) {
                final m = Map<String, dynamic>.from(v);
                synthesized.add({
                  'id': m['item_id'] ?? m['category_id'] ?? k,
                  'category_id': m['category_id'] ?? m['item_id'] ?? k,
                  'category_name': widget.service?['name'] ?? 'Service',
                  'title': m['product_name'] ?? m['item_name'] ?? 'Product',
                  'description':
                      m['vendor_description'] ?? m['description'] ?? '',
                  'listing_type': m['listing_type'] ??
                      (m['is_bookable'] == true
                          ? 'bookable_service'
                          : 'direct_order'),
                  'is_bookable': m['is_bookable'] == true ||
                      m['listing_type'] == 'bookable_service',
                  'regular_price': m['regular_price'] ?? 0.0,
                  'discount_type': m['discount_type'] ?? 'none',
                  'discount_value': m['discount_value'] ?? 0.0,
                  'final_price': m['final_price'] ?? m['regular_price'] ?? 0.0,
                  'pricing_unit': m['pricing_unit'] ?? 'piece',
                  'min_order_quantity': m['min_order_quantity'] ?? 1.0,
                  'available_stock': m['available_stock'],
                  'approval_status': widget.application!['status'] ?? 'pending',
                  'delivery_info': m['delivery_info'],
                });
              }
            });
            filteredListings = synthesized;
          }
        }

        setState(() {
          _listings = serviceId.isNotEmpty ? filteredListings : allListings;
          _updateRequests = allUpdates;
          _vendorCategories = results[4] is List
              ? (results[4] as List)
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList()
              : <Map<String, dynamic>>[];
          _hasLoadedOnce = true;
          _isLoading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && !shouldSilent) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    } finally {
      _isFetching = false;
    }
  }

  bool _isChildCategory(String catId, Map<String, dynamic> node) {
    if (node['children'] is List) {
      for (final child in (node['children'] as List)) {
        if (child is Map) {
          if (child['id']?.toString() == catId) return true;
          if (_isChildCategory(catId, Map<String, dynamic>.from(child))) {
            return true;
          }
        }
      }
    }
    return false;
  }

  List<Map<String, String>> _extractAllSubcategories() {
    final list = <Map<String, String>>[];
    final sources = widget.service != null
        ? [widget.service!]
        : (_availableServices.isNotEmpty
            ? _availableServices
            : <Map<String, dynamic>>[]);

    for (final src in sources) {
      if (src['is_active'] == false) continue;
      void walk(Map<String, dynamic> node, String prefix) {
        if (node['is_active'] == false) return;
        final name = node['name']?.toString() ?? '';
        final path = prefix.isEmpty ? name : '$prefix → $name';
        list.add({
          'id': node['id']?.toString() ?? '',
          'name': path,
          'raw_name': name,
          'main_service_id': src['id']?.toString() ?? '',
          'category_type': node['category_type']?.toString() ?? '',
        });
        if (node['children'] is List) {
          for (final c in (node['children'] as List)) {
            if (c is Map) {
              walk(Map<String, dynamic>.from(c), path);
            }
          }
        }
      }

      walk(src, '');
    }
    return list;
  }

  Future<void> _showMyProposalsDialog() async {
    await showCategoryProposalsDialog(
      context: context,
      apiClient: _api,
      approvedMainServices: _availableServices,
      initialMainServiceId: widget.service?['id']?.toString(),
    );
  }

  Future<void> _showSuggestCategoryModal(
      BuildContext parentCtx, String mainServiceId) async {
    await showSuggestCategoryDialog(
      context: parentCtx,
      apiClient: _api,
      approvedMainServices: _availableServices,
      initialMainServiceId: mainServiceId.isNotEmpty
          ? mainServiceId
          : widget.service?['id']?.toString(),
    );
  }

  // ignore: unused_element
  Future<void> _showCreateListingDialog() async {
    final subcategories = _extractAllSubcategories();
    String selectedCatId = subcategories.isNotEmpty
        ? subcategories.first['id']!
        : (widget.service?['id']?.toString() ?? '');
    String currentMainServiceId = subcategories.isNotEmpty
        ? subcategories.first['main_service_id']!
        : (widget.service?['id']?.toString() ?? '');

    // Pre-fetch permitted service components for this category
    List<Map<String, dynamic>> permittedMappings = [];
    try {
      final compRes =
          await _api.listPermittedComponentsForService(currentMainServiceId);
      if (compRes is Map && compRes['items'] is List) {
        permittedMappings = List<Map<String, dynamic>>.from(compRes['items']);
      }
    } catch (_) {}

    // Use only Admin-mapped components from the backend (no hardcoded fallback)

    // Component modes & controllers
    final Map<String, String> offeringModes =
        {}; // 'INCLUDED_IN_BASE', 'OPTIONAL_ADDON', 'CUSTOMER_ARRANGED', 'NOT_OFFERED'
    final Map<String, String> provisionModes =
        {}; // 'VENDOR_PROVIDED', 'CUSTOMER_ARRANGED', 'NOT_APPLICABLE'
    final Map<String, bool> enabledComponents = {};
    final Map<String, TextEditingController> compBaseFeeCtrls = {};
    final Map<String, TextEditingController> compRateCtrls = {};
    final Map<String, TextEditingController> compRadiusCtrls = {};

    void initControllersForMappings(List<Map<String, dynamic>> mappings) {
      for (final m in mappings) {
        final comp = m['component'] as Map<String, dynamic>? ?? {};
        final key = comp['component_key']?.toString() ?? 'unknown';
        final isMandatory = m['is_mandatory'] == true;
        final allowInclusion = m['allow_vendor_inclusion'] ?? true;
        final priceControl =
            m['price_control']?.toString() ?? 'VENDOR_CONFIGURED';
        final adminPrice = (m['admin_fixed_price'] as num?)?.toDouble() ?? 0.0;

        if (!offeringModes.containsKey(key)) {
          if (isMandatory) {
            offeringModes[key] =
                allowInclusion ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON';
          } else if (key == 'material') {
            offeringModes[key] = 'INCLUDED_IN_BASE';
          } else {
            offeringModes[key] =
                allowInclusion ? 'INCLUDED_IN_BASE' : 'OPTIONAL_ADDON';
          }
        }

        if (priceControl == 'ADMIN_FIXED') {
          compBaseFeeCtrls[key] =
              TextEditingController(text: adminPrice.toStringAsFixed(2));
        } else if (!compBaseFeeCtrls.containsKey(key)) {
          compBaseFeeCtrls[key] = TextEditingController(
              text: key == 'loading' || key == 'unloading' ? '500' : '0');
        }
        if (!compRateCtrls.containsKey(key)) {
          compRateCtrls[key] =
              TextEditingController(text: key == 'transportation' ? '15' : '0');
        }
        if (!compRadiusCtrls.containsKey(key)) {
          compRadiusCtrls[key] = TextEditingController(text: '25');
        }
      }
    }

    initControllersForMappings(permittedMappings);

    // ignore: unused_local_variable
    bool isLoadingComponents = false;
    Future<void> reloadComponentsForCategory(
        String serviceOrCatId, StateSetter setModalState) async {
      setModalState(() => isLoadingComponents = true);
      try {
        final compRes =
            await _api.listPermittedComponentsForService(serviceOrCatId);
        if (compRes is Map && compRes['items'] is List) {
          final items = List<Map<String, dynamic>>.from(compRes['items']);
          if (items.isNotEmpty) {
            permittedMappings = items;
            initControllersForMappings(permittedMappings);
          }
        }
      } catch (_) {}
      setModalState(() => isLoadingComponents = false);
    }

    // 1. Listing Type: direct_order, direct_enquiry, appointment_booking
    String listingType = 'direct_order';

    // Form Controllers
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();

    // Product Controllers (Direct Order)
    String pricingUnit = 'piece';
    final regPriceCtrl = TextEditingController();
    String discountType = 'percentage';
    final discountValCtrl = TextEditingController();
    final finalPriceCtrl = TextEditingController();
    final moqCtrl = TextEditingController(text: '1');
    final stockCtrl = TextEditingController();
    final deliveryAreaCtrl = TextEditingController();

    // Service Enquiry Controllers (Direct Enquiry)
    String pricingMethod = 'quotation_required';
    final serviceAreaCtrl = TextEditingController();
    final additionalNotesCtrl = TextEditingController();

    // Appointment Booking Controllers (Bookable)
    int durationMinutes = 60;
    final serviceRadiusKmCtrl = TextEditingController(text: '15');
    final availableDays = <String>{
      'monday',
      'tuesday',
      'wednesday',
      'thursday',
      'friday',
      'saturday'
    };
    final selectedSlots = <String>{
      '09:00 - 12:00 (Morning)',
      '14:00 - 17:00 (Afternoon)'
    };

    void updateFinal(void Function(void Function()) setModalState) {
      final reg = double.tryParse(regPriceCtrl.text.trim()) ?? 0.0;
      final disc = double.tryParse(discountValCtrl.text.trim()) ?? 0.0;
      if (reg <= 0) {
        finalPriceCtrl.text = '';
        return;
      }
      double fin = reg;
      if (discountType == 'percentage') {
        fin = reg - (reg * disc / 100.0);
      } else {
        fin = reg - disc;
      }
      if (fin < 0) fin = 0;
      setModalState(() {
        finalPriceCtrl.text = fin.toStringAsFixed(2);
      });
    }

    if (!mounted) return;
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Add Product or Service Listing',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 1. SELECT LISTING TYPE (3 Clean Choices)
                  const Text('1. What are you listing?',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: AppTheme.textPrimary)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      // Card A: Product
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setModalState(() {
                              listingType = 'direct_order';
                              pricingUnit = 'piece';
                              moqCtrl.text = '1';
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                vertical: 12, horizontal: 8),
                            decoration: BoxDecoration(
                              color: listingType == 'direct_order'
                                  ? AppTheme.white
                                  : AppTheme.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: listingType == 'direct_order'
                                    ? AppTheme.black
                                    : AppTheme.black,
                                width: listingType == 'direct_order' ? 2 : 1,
                              ),
                            ),
                            child: Column(
                              children: [
                                Icon(Icons.inventory_2_outlined,
                                    color: listingType == 'direct_order'
                                        ? AppTheme.black
                                        : AppTheme.black,
                                    size: 24),
                                const SizedBox(height: 6),
                                Text(
                                  'Product',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: listingType == 'direct_order'
                                        ? AppTheme.black
                                        : AppTheme.black,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'Physical goods (Bricks, Cement, Sand)',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      fontSize: 10, color: AppTheme.black),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Card B: Service - Enquiry
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setModalState(() {
                              listingType = 'direct_enquiry';
                              pricingUnit = 'project';
                              moqCtrl.text = '1';
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                vertical: 12, horizontal: 8),
                            decoration: BoxDecoration(
                              color: listingType == 'direct_enquiry'
                                  ? AppTheme.white
                                  : AppTheme.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: listingType == 'direct_enquiry'
                                    ? AppTheme.black
                                    : AppTheme.black,
                                width: listingType == 'direct_enquiry' ? 2 : 1,
                              ),
                            ),
                            child: Column(
                              children: [
                                Icon(Icons.chat_outlined,
                                    color: listingType == 'direct_enquiry'
                                        ? AppTheme.black
                                        : AppTheme.black,
                                    size: 24),
                                const SizedBox(height: 6),
                                Text(
                                  'Service – Enquiry',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: listingType == 'direct_enquiry'
                                        ? AppTheme.black
                                        : AppTheme.black,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'On request (Painting, Construction)',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      fontSize: 10, color: AppTheme.black),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Card C: Appointment Booking
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setModalState(() {
                              listingType = 'appointment_booking';
                              pricingUnit = 'session';
                              moqCtrl.text = '1';
                            });
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                vertical: 12, horizontal: 8),
                            decoration: BoxDecoration(
                              color: listingType == 'appointment_booking'
                                  ? AppTheme.white
                                  : AppTheme.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: listingType == 'appointment_booking'
                                    ? AppTheme.black
                                    : AppTheme.black,
                                width: listingType == 'appointment_booking'
                                    ? 2
                                    : 1,
                              ),
                            ),
                            child: Column(
                              children: [
                                Icon(Icons.calendar_today_outlined,
                                    color: listingType == 'appointment_booking'
                                        ? AppTheme.black
                                        : AppTheme.black,
                                    size: 24),
                                const SizedBox(height: 6),
                                Text(
                                  'Appointment',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: listingType == 'appointment_booking'
                                        ? AppTheme.black
                                        : AppTheme.black,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'Bookable date & slots (Salon, Repair)',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      fontSize: 10, color: AppTheme.black),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 2. CATEGORY & TAXONOMY HIERARCHY
                  const Text('2. Choose Category & Taxonomy',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: AppTheme.textPrimary)),
                  const SizedBox(height: 6),
                  if (subcategories.isNotEmpty) ...[
                    DropdownButtonFormField<String>(
                      initialValue: selectedCatId.isNotEmpty
                          ? selectedCatId
                          : subcategories.first['id'],
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Category Hierarchy *',
                        helperText:
                            'Select where this item belongs in the catalogue',
                      ),
                      items: subcategories
                          .map((s) => DropdownMenuItem(
                                value: s['id'],
                                child: Text(s['name']!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13)),
                              ))
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          selectedCatId = val;
                          final match = subcategories.firstWhere(
                              (element) => element['id'] == val,
                              orElse: () => {});
                          if (match['main_service_id'] != null) {
                            currentMainServiceId = match['main_service_id']!;
                          }
                          reloadComponentsForCategory(
                              currentMainServiceId, setModalState);
                        }
                      },
                    ),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                          color: AppTheme.white,
                          borderRadius: BorderRadius.circular(6)),
                      child: Text(
                          'Service: ${widget.service?['name'] ?? 'General'}',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ],
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.add_circle_outline, size: 14),
                        label: const Text(
                            'Can\'t find your trade? Suggest new category to Admin',
                            style: TextStyle(fontSize: 11)),
                        onPressed: () => _showSuggestCategoryModal(
                            context, currentMainServiceId),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 3. ADAPTIVE FIELDS BASED ON LISTING TYPE
                  // A. PHYSICAL PRODUCT (Direct Order)
                  if (listingType == 'direct_order') ...[
                    const Divider(height: 20),
                    const Text('3. Product Details & Inventory',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: AppTheme.textPrimary)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Product Name *',
                          hintText:
                              'e.g. Red Clay Bricks, Ultratech Cement, River Sand'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                          labelText: 'Description & Specs',
                          hintText:
                              'Quality grade, compressive strength, brand, package details...'),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: DropdownButtonFormField<String>(
                            initialValue: pricingUnit,
                            decoration: const InputDecoration(
                                labelText: 'Selling Unit *'),
                            items: const [
                              DropdownMenuItem(
                                  value: 'piece',
                                  child: Text('piece (Per Item)')),
                              DropdownMenuItem(
                                  value: 'bag', child: Text('bag (50kg Bag)')),
                              DropdownMenuItem(
                                  value: 'ton',
                                  child: Text('ton (Metric Ton)')),
                              DropdownMenuItem(
                                  value: 'truck_load',
                                  child: Text('truck_load (Full Truck Load)')),
                              DropdownMenuItem(
                                  value: 'kg', child: Text('kg (Kilograms)')),
                              DropdownMenuItem(
                                  value: 'sq_ft',
                                  child: Text('sq_ft (Square Feet)')),
                              DropdownMenuItem(
                                  value: 'meter',
                                  child: Text('meter (Running Meter)')),
                              DropdownMenuItem(
                                  value: 'box', child: Text('box (Box Pack)')),
                            ],
                            onChanged: (val) {
                              if (val != null) {
                                setModalState(() => pricingUnit = val);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: moqCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                                labelText: 'MOQ *',
                                helperText: 'Min. order quantity'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: regPriceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                                labelText: 'Regular Price (₹) *'),
                            onChanged: (_) => updateFinal(setModalState),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: discountType,
                            decoration:
                                const InputDecoration(labelText: 'Discount'),
                            items: const [
                              DropdownMenuItem(
                                  value: 'percentage',
                                  child: Text('% Percent')),
                              DropdownMenuItem(
                                  value: 'fixed', child: Text('₹ Fixed')),
                            ],
                            onChanged: (val) {
                              if (val != null) {
                                discountType = val;
                                updateFinal(setModalState);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: discountValCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                                labelText: 'Discount Val'),
                            onChanged: (_) => updateFinal(setModalState),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: finalPriceCtrl,
                            readOnly: true,
                            decoration: const InputDecoration(
                                labelText: 'Final Selling Price (₹) *',
                                helperText: 'Calculated customer price'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: stockCtrl,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly
                            ],
                            decoration: const InputDecoration(
                                labelText: 'Available Stock',
                                helperText:
                                    'Leave empty if unlimited/custom made'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const SizedBox(height: 14),
                    const Divider(height: 1),
                    const SizedBox(height: 12),
                    // 4. DYNAMIC OFFERINGS & FULFILLMENT COMPONENTS
                    const Row(
                      children: [
                        Icon(Icons.tune,
                            size: 16, color: AppTheme.primaryGreen),
                        SizedBox(width: 6),
                        Text('4. Service Components & Offerings',
                            style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: AppTheme.textPrimary)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Select the combinations you provide (e.g. Material Only, Material + Transport, Material + Loading). The customer will choose from your enabled options without needing duplicate listings.',
                      style: TextStyle(
                          fontSize: 11, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 10),
                    ...permittedMappings.map((m) {
                      final comp =
                          m['component'] as Map<String, dynamic>? ?? {};
                      final key = comp['component_key']?.toString() ?? '';
                      final displayName =
                          comp['display_name']?.toString() ?? key;
                      final isMandatory = m['is_mandatory'] == true;
                      final allowInclusion =
                          m['allow_vendor_inclusion'] ?? true;
                      final allowOptional = m['allow_vendor_optional'] ?? true;
                      final allowCustomerArranged =
                          m['allow_customer_arranged'] ?? true;
                      final allowExclusion =
                          (m['allow_exclusion'] ?? true) && !isMandatory;
                      final priceControl = m['price_control']?.toString() ??
                          'VENDOR_CONFIGURED'; // VENDOR_CONFIGURED, ADMIN_FIXED, FREE
                      final adminFixedPrice =
                          (m['admin_fixed_price'] as num?)?.toDouble() ?? 0.0;
                      final pricingType =
                          comp['pricing_type']?.toString() ?? 'fixed_flat';

                      final offering = offeringModes[key] ??
                          (isMandatory
                              ? (allowInclusion
                                  ? 'INCLUDED_IN_BASE'
                                  : 'OPTIONAL_ADDON')
                              : (allowInclusion
                                  ? 'INCLUDED_IN_BASE'
                                  : 'OPTIONAL_ADDON'));
                      final isIncluded = offering == 'INCLUDED_IN_BASE';
                      final isOptional = offering == 'OPTIONAL_ADDON';
                      final isCustomerArranged =
                          offering == 'CUSTOMER_ARRANGED';
                      final isNotOffered = offering == 'NOT_OFFERED';

                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isIncluded
                              ? AppTheme.white
                              : isOptional
                                  ? AppTheme.white
                                  : isCustomerArranged
                                      ? AppTheme.white
                                      : AppTheme.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isIncluded
                                ? AppTheme.primaryGreen
                                : isOptional
                                    ? AppTheme.black
                                    : isCustomerArranged
                                        ? AppTheme.black
                                        : AppTheme.black,
                            width:
                                isIncluded || isOptional || isCustomerArranged
                                    ? 1.5
                                    : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  key == 'material'
                                      ? Icons.inventory_2_outlined
                                      : key == 'transportation'
                                          ? Icons.local_shipping_outlined
                                          : key == 'loading'
                                              ? Icons.unarchive_outlined
                                              : key == 'unloading'
                                                  ? Icons.archive_outlined
                                                  : Icons.handyman_outlined,
                                  size: 20,
                                  color: isIncluded
                                      ? AppTheme.primaryGreenDark
                                      : isOptional
                                          ? AppTheme.black
                                          : isCustomerArranged
                                              ? AppTheme.black
                                              : AppTheme.black,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(displayName,
                                              style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 13)),
                                          if (isMandatory) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 5,
                                                      vertical: 1),
                                              decoration: BoxDecoration(
                                                  color: AppTheme.white,
                                                  borderRadius:
                                                      BorderRadius.circular(4)),
                                              child: const Text('MANDATORY',
                                                  style: TextStyle(
                                                      fontSize: 9,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: AppTheme.black)),
                                            ),
                                          ],
                                          if (priceControl ==
                                              'ADMIN_FIXED') ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 5,
                                                      vertical: 1),
                                              decoration: BoxDecoration(
                                                  color: AppTheme.white,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                  border: Border.all(
                                                      color: Colors
                                                          .purple.shade200)),
                                              child: Text(
                                                  'Fixed: ₹${adminFixedPrice.toStringAsFixed(2)}',
                                                  style: TextStyle(
                                                      fontSize: 9,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: Colors
                                                          .purple.shade700)),
                                            ),
                                          ],
                                        ],
                                      ),
                                      Text(
                                        key == 'material'
                                            ? 'Supplied directly from inventory at item selling price'
                                            : key == 'transportation'
                                                ? 'Freight shipping and haulage directly to customer site'
                                                : key == 'loading'
                                                    ? 'Labor/crew to load materials onto transport vehicle'
                                                    : key == 'unloading'
                                                        ? 'Labor/crew to unload goods at destination site'
                                                        : 'On-site technical installation or laying',
                                        style: const TextStyle(
                                            fontSize: 10,
                                            color: AppTheme.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),

                            // Offering Mode Selection (Decoupled 4 choices)
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                if (allowInclusion)
                                  ChoiceChip(
                                    label: const Text('Included in Base',
                                        style: TextStyle(fontSize: 11)),
                                    selected: isIncluded,
                                    avatar: Icon(Icons.all_inclusive,
                                        size: 14,
                                        color: isIncluded
                                            ? Colors.white
                                            : AppTheme.black),
                                    selectedColor: AppTheme.primaryGreen,
                                    labelStyle: TextStyle(
                                        color: isIncluded
                                            ? Colors.white
                                            : AppTheme.black,
                                        fontWeight: isIncluded
                                            ? FontWeight.bold
                                            : FontWeight.normal),
                                    onSelected: (val) {
                                      if (val) {
                                        setModalState(() {
                                          offeringModes[key] =
                                              'INCLUDED_IN_BASE';
                                          provisionModes[key] =
                                              'VENDOR_PROVIDED';
                                          enabledComponents[key] = true;
                                        });
                                      }
                                    },
                                  ),
                                if (allowOptional)
                                  ChoiceChip(
                                    label: const Text('Optional Add-on',
                                        style: TextStyle(fontSize: 11)),
                                    selected: isOptional,
                                    avatar: Icon(
                                        Icons.add_shopping_cart_outlined,
                                        size: 14,
                                        color: isOptional
                                            ? Colors.white
                                            : AppTheme.black),
                                    selectedColor: AppTheme.black,
                                    labelStyle: TextStyle(
                                        color: isOptional
                                            ? Colors.white
                                            : AppTheme.black,
                                        fontWeight: isOptional
                                            ? FontWeight.bold
                                            : FontWeight.normal),
                                    onSelected: (val) {
                                      if (val) {
                                        setModalState(() {
                                          offeringModes[key] = 'OPTIONAL_ADDON';
                                          provisionModes[key] =
                                              'VENDOR_PROVIDED';
                                          enabledComponents[key] = true;
                                        });
                                      }
                                    },
                                  ),
                                if (allowCustomerArranged)
                                  ChoiceChip(
                                    label: const Text('Customer Arranged',
                                        style: TextStyle(fontSize: 11)),
                                    selected: isCustomerArranged,
                                    avatar: Icon(
                                        Icons.person_pin_circle_outlined,
                                        size: 14,
                                        color: isCustomerArranged
                                            ? Colors.white
                                            : AppTheme.black),
                                    selectedColor: AppTheme.black,
                                    labelStyle: TextStyle(
                                        color: isCustomerArranged
                                            ? Colors.white
                                            : AppTheme.black,
                                        fontWeight: isCustomerArranged
                                            ? FontWeight.bold
                                            : FontWeight.normal),
                                    onSelected: (val) {
                                      if (val) {
                                        setModalState(() {
                                          offeringModes[key] =
                                              'CUSTOMER_ARRANGED';
                                          provisionModes[key] =
                                              'CUSTOMER_ARRANGED';
                                          enabledComponents[key] = false;
                                        });
                                      }
                                    },
                                  ),
                                if (allowExclusion)
                                  ChoiceChip(
                                    label: const Text('Not Offered',
                                        style: TextStyle(fontSize: 11)),
                                    selected: isNotOffered,
                                    avatar: Icon(Icons.block_outlined,
                                        size: 14,
                                        color: isNotOffered
                                            ? Colors.white
                                            : AppTheme.black),
                                    selectedColor: AppTheme.black,
                                    labelStyle: TextStyle(
                                        color: isNotOffered
                                            ? Colors.white
                                            : AppTheme.black,
                                        fontWeight: isNotOffered
                                            ? FontWeight.bold
                                            : FontWeight.normal),
                                    onSelected: (val) {
                                      if (val) {
                                        setModalState(() {
                                          offeringModes[key] = 'NOT_OFFERED';
                                          provisionModes[key] =
                                              'NOT_APPLICABLE';
                                          enabledComponents[key] = false;
                                        });
                                      }
                                    },
                                  ),
                              ],
                            ),

                            // 1. INCLUDED IN BASE Details
                            if (isIncluded) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: AppTheme.white,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: AppTheme.black),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Row(
                                      children: [
                                        Icon(Icons.check_circle_outline,
                                            size: 16,
                                            color: AppTheme.primaryGreenDark),
                                        SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Included in your base listing price. Customer pays ₹0 extra at checkout.',
                                            style: TextStyle(
                                                fontSize: 11,
                                                color:
                                                    AppTheme.primaryGreenDark,
                                                fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (key == 'transportation') ...[
                                      const SizedBox(height: 8),
                                      TextField(
                                        controller: compRadiusCtrls[key],
                                        keyboardType: const TextInputType
                                            .numberWithOptions(decimal: true),
                                        decoration: const InputDecoration(
                                          labelText:
                                              'Included Delivery Radius (km) *',
                                          helperText:
                                              'Deliveries up to this distance are covered in your base price',
                                          isDense: true,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],

                            // 2. OPTIONAL ADD-ON Pricing Details
                            if (isOptional && key != 'material') ...[
                              const SizedBox(height: 10),
                              if (priceControl == 'ADMIN_FIXED') ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: AppTheme.white,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: AppTheme.black),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.lock_outline,
                                          size: 16, color: AppTheme.black),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Admin Fixed Price: ₹${adminFixedPrice.toStringAsFixed(2)} added at checkout if selected. Price is locked platform-wide.',
                                          style: const TextStyle(
                                              fontSize: 11,
                                              color: AppTheme.black,
                                              fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ] else if (priceControl == 'FREE') ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: AppTheme.white,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: AppTheme.black),
                                  ),
                                  child: const Row(
                                    children: [
                                      Icon(Icons.card_giftcard,
                                          size: 16,
                                          color: AppTheme.primaryGreenDark),
                                      SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Complimentary Add-on: Provided to customer at ₹0 additional charge.',
                                          style: TextStyle(
                                              fontSize: 11,
                                              color: AppTheme.primaryGreenDark,
                                              fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ] else ...[
                                const Divider(height: 1),
                                const SizedBox(height: 8),
                                if (key == 'transportation') ...[
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: compRateCtrls[key],
                                          keyboardType: const TextInputType
                                              .numberWithOptions(decimal: true),
                                          decoration: const InputDecoration(
                                              labelText: 'Per-km Rate (₹) *',
                                              helperText: 'e.g. ₹15 / km'),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: TextField(
                                          controller: compBaseFeeCtrls[key],
                                          keyboardType: const TextInputType
                                              .numberWithOptions(decimal: true),
                                          decoration: const InputDecoration(
                                              labelText:
                                                  'Base / Min Freight (₹)',
                                              helperText: 'Starting fee'),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: TextField(
                                          controller: compRadiusCtrls[key],
                                          keyboardType: const TextInputType
                                              .numberWithOptions(decimal: true),
                                          decoration: const InputDecoration(
                                              labelText: 'Max Radius (km) *',
                                              helperText: 'e.g. 30 km'),
                                        ),
                                      ),
                                    ],
                                  ),
                                ] else if (pricingType == 'fixed_flat') ...[
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: compBaseFeeCtrls[key],
                                          keyboardType: const TextInputType
                                              .numberWithOptions(decimal: true),
                                          decoration: InputDecoration(
                                            labelText:
                                                '$displayName Flat Fee (₹) *',
                                            helperText:
                                                'Fixed price added when selected by customer',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ] else ...[
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: compRateCtrls[key],
                                          keyboardType: const TextInputType
                                              .numberWithOptions(decimal: true),
                                          decoration: InputDecoration(
                                            labelText:
                                                '$displayName Rate (₹ / $pricingUnit) *',
                                            helperText:
                                                'Rate multiplied by product quantity',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ],

                            // 3. CUSTOMER ARRANGED Banner
                            if (isCustomerArranged) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: AppTheme.white,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: AppTheme.black),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.info_outline,
                                        size: 16, color: AppTheme.black),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Customer arranges and pays their own third-party $displayName provider directly outside this order. ₹0 vendor charge at checkout.',
                                        style: const TextStyle(
                                            fontSize: 11,
                                            color: AppTheme.black),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],

                            // 4. NOT OFFERED Banner
                            if (isNotOffered && !isMandatory) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                    color: AppTheme.white,
                                    borderRadius: BorderRadius.circular(6)),
                                child: const Row(
                                  children: [
                                    Icon(Icons.remove_circle_outline,
                                        size: 14, color: AppTheme.black),
                                    SizedBox(width: 6),
                                    Text(
                                      'Not offered. This component is excluded from your listing.',
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.black,
                                          fontStyle: FontStyle.italic),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                  ] else if (listingType == 'direct_enquiry') ...[
                    // B. SERVICE – DIRECT ENQUIRY
                    const Divider(height: 20),
                    const Text('3. Service Specifications & Quotation Scope',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: AppTheme.textPrimary)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Service Name *',
                          hintText:
                              'e.g. House Construction & Civil Works, Interior Wall Painting'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                          labelText: 'Scope of Work & Experience',
                          hintText:
                              'Inclusions, materials handled, warranties, team size...'),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: pricingMethod,
                      decoration:
                          const InputDecoration(labelText: 'Pricing Method *'),
                      items: const [
                        DropdownMenuItem(
                            value: 'quotation_required',
                            child: Text(
                                'Quotation Required (Customer requests custom quote)')),
                        DropdownMenuItem(
                            value: 'starting_price',
                            child: Text(
                                'Starting Price (e.g. ₹1,600 / sq.ft onwards)')),
                        DropdownMenuItem(
                            value: 'fixed_price',
                            child: Text('Fixed Standard Package Price')),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setModalState(() => pricingMethod = val);
                        }
                      },
                    ),
                    if (pricingMethod != 'quotation_required') ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextField(
                              controller: regPriceCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: InputDecoration(
                                labelText: pricingMethod == 'starting_price'
                                    ? 'Starting Price (₹) *'
                                    : 'Package Price (₹) *',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: DropdownButtonFormField<String>(
                              initialValue: [
                                'sq_ft',
                                'project',
                                'room',
                                'hour',
                                'visit'
                              ].contains(pricingUnit)
                                  ? pricingUnit
                                  : 'sq_ft',
                              decoration:
                                  const InputDecoration(labelText: 'Unit *'),
                              items: const [
                                DropdownMenuItem(
                                    value: 'sq_ft', child: Text('per sq_ft')),
                                DropdownMenuItem(
                                    value: 'project',
                                    child: Text('per project')),
                                DropdownMenuItem(
                                    value: 'room', child: Text('per room')),
                                DropdownMenuItem(
                                    value: 'hour', child: Text('per hour')),
                                DropdownMenuItem(
                                    value: 'visit', child: Text('per visit')),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setModalState(() => pricingUnit = val);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: serviceAreaCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Service Coverage Area *',
                          hintText:
                              'e.g. Greater Chennai, Chengalpattu & suburbs'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: additionalNotesCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Additional Notes / Terms',
                          hintText:
                              'e.g. Free site inspection and architectural plan included'),
                    ),
                  ] else ...[
                    // C. APPOINTMENT BOOKING (Bookable)
                    const Divider(height: 20),
                    const Text('3. Booking Availability & Appointment Rules',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: AppTheme.textPrimary)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Appointment / Service Name *',
                          hintText:
                              'e.g. Color Consultation, Electrician Inspection Visit'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                          labelText: 'Service Description & Instructions',
                          hintText:
                              'What is covered during this appointment session...'),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: regPriceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                                labelText: 'Session Booking Fee (₹) *',
                                hintText: 'e.g. 500'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<int>(
                            initialValue: durationMinutes,
                            decoration:
                                const InputDecoration(labelText: 'Duration *'),
                            items: const [
                              DropdownMenuItem(
                                  value: 30, child: Text('30 mins')),
                              DropdownMenuItem(
                                  value: 45, child: Text('45 mins')),
                              DropdownMenuItem(
                                  value: 60, child: Text('60 mins (1 hr)')),
                              DropdownMenuItem(
                                  value: 90, child: Text('90 mins')),
                              DropdownMenuItem(
                                  value: 120, child: Text('120 mins (2 hr)')),
                              DropdownMenuItem(
                                  value: 180, child: Text('180 mins (3 hr)')),
                            ],
                            onChanged: (val) {
                              if (val != null) {
                                setModalState(() => durationMinutes = val);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text('Available Days of Week *:',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: [
                        'monday',
                        'tuesday',
                        'wednesday',
                        'thursday',
                        'friday',
                        'saturday',
                        'sunday'
                      ].map((day) {
                        final isSel = availableDays.contains(day);
                        return FilterChip(
                          label: Text(day.substring(0, 3).toUpperCase(),
                              style: TextStyle(
                                  fontSize: 11,
                                  color:
                                      isSel ? Colors.white : AppTheme.black)),
                          selected: isSel,
                          selectedColor: AppTheme.primaryGreen,
                          onSelected: (selected) {
                            setModalState(() {
                              if (selected) {
                                availableDays.add(day);
                              } else {
                                if (availableDays.length > 1) {
                                  availableDays.remove(day);
                                }
                              }
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    const Text('Available Time Slots *:',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: [
                        '09:00 - 12:00 (Morning)',
                        '12:00 - 15:00 (Afternoon)',
                        '15:00 - 18:00 (Evening)',
                        '18:00 - 21:00 (Night)',
                      ].map((slot) {
                        final isSel = selectedSlots.contains(slot);
                        return FilterChip(
                          label: Text(slot,
                              style: TextStyle(
                                  fontSize: 11,
                                  color:
                                      isSel ? Colors.white : AppTheme.black)),
                          selected: isSel,
                          selectedColor: AppTheme.black,
                          onSelected: (selected) {
                            setModalState(() {
                              if (selected) {
                                selectedSlots.add(slot);
                              } else {
                                if (selectedSlots.length > 1) {
                                  selectedSlots.remove(slot);
                                }
                              }
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: serviceRadiusKmCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                          labelText: 'Service Radius (km)',
                          helperText:
                              'Maximum travel distance from your location'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen),
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty) {
                  ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                      content: Text('Please enter a listing title / name.')));
                  return;
                }

                try {
                  double regP =
                      double.tryParse(regPriceCtrl.text.trim()) ?? 0.0;
                  double discV =
                      double.tryParse(discountValCtrl.text.trim()) ?? 0.0;
                  double finP =
                      double.tryParse(finalPriceCtrl.text.trim()) ?? regP;

                  if (listingType == 'direct_enquiry' &&
                      pricingMethod == 'quotation_required') {
                    regP = 0.0;
                    finP = 0.0;
                  }

                  final cleanStock =
                      stockCtrl.text.trim().replaceAll(RegExp(r'[^0-9.]'), '');
                  final transFee = double.tryParse(
                          compBaseFeeCtrls['transportation']?.text.trim() ??
                              '0') ??
                      0.0;

                  final payload = <String, dynamic>{
                    'category_id': selectedCatId,
                    'title': titleCtrl.text.trim(),
                    'description': descCtrl.text.trim(),
                    'listing_type': listingType,
                    'pricing_unit': listingType == 'direct_enquiry' &&
                            pricingMethod == 'quotation_required'
                        ? 'quote'
                        : listingType == 'appointment_booking'
                            ? 'session'
                            : pricingUnit,
                    'unit_price': finP,
                    'regular_price': regP,
                    'discount_type': discountType,
                    'discount_value': discV,
                    'final_price': finP,
                    'min_order_quantity': listingType == 'direct_order'
                        ? (double.tryParse(moqCtrl.text.trim()) ?? 1.0)
                        : 1.0,
                    if (listingType == 'direct_order' && cleanStock.isNotEmpty)
                      'available_stock': double.tryParse(cleanStock),
                    'has_transportation': listingType == 'direct_order' &&
                        provisionModes['transportation'] == 'VENDOR_PROVIDED',
                    'transportation_fee': listingType == 'direct_order' &&
                            provisionModes['transportation'] ==
                                'VENDOR_PROVIDED'
                        ? transFee
                        : 0.0,
                    'service_rules': {
                      if (listingType == 'direct_order') ...{
                        'delivery_area': deliveryAreaCtrl.text.trim(),
                      },
                      if (listingType == 'direct_enquiry') ...{
                        'pricing_method': pricingMethod,
                        'service_area': serviceAreaCtrl.text.trim(),
                        'additional_details': additionalNotesCtrl.text.trim(),
                      },
                      if (listingType == 'appointment_booking') ...{
                        'duration_minutes': durationMinutes,
                        'available_days': availableDays.toList(),
                        'time_slots': selectedSlots.toList(),
                        'service_radius_km':
                            double.tryParse(serviceRadiusKmCtrl.text.trim()) ??
                                15.0,
                      },
                    },
                  };

                  final createdListing = await _api.createListing(payload);
                  final listingId = createdListing?['id']?.toString() ??
                      createdListing?['listing']?['id']?.toString() ??
                      '';

                  if (listingType == 'direct_order' && listingId.isNotEmpty) {
                    final compPayload = <Map<String, dynamic>>[];
                    for (final m in permittedMappings) {
                      final comp =
                          m['component'] as Map<String, dynamic>? ?? {};
                      final compId = comp['id']?.toString() ??
                          (m['component_id']?.toString() ?? '');
                      final key = comp['component_key']?.toString() ?? '';
                      final isMandatory = m['is_mandatory'] == true;
                      final allowInclusion =
                          m['allow_vendor_inclusion'] ?? true;
                      final offeringMode = offeringModes[key] ??
                          (isMandatory
                              ? (allowInclusion
                                  ? 'INCLUDED_IN_BASE'
                                  : 'OPTIONAL_ADDON')
                              : 'INCLUDED_IN_BASE');
                      final isEnabled = offeringMode != 'NOT_OFFERED';
                      final baseFee = double.tryParse(
                              compBaseFeeCtrls[key]?.text.trim() ?? '0') ??
                          0.0;
                      final rate = double.tryParse(
                              compRateCtrls[key]?.text.trim() ?? '0') ??
                          0.0;
                      final radius = double.tryParse(
                              compRadiusCtrls[key]?.text.trim() ?? '25') ??
                          25.0;

                      final pType =
                          comp['pricing_type']?.toString() ?? 'fixed_flat';
                      final isZeroCheckoutRate =
                          offeringMode == 'INCLUDED_IN_BASE' ||
                              offeringMode == 'CUSTOMER_ARRANGED';
                      final pricingConfig = <String, dynamic>{
                        'pricing_type': pType,
                        'base_fee': isZeroCheckoutRate ? 0.0 : baseFee,
                      };
                      if (pType == 'distance_matrix') {
                        pricingConfig['per_km_rate'] =
                            isZeroCheckoutRate ? 0.0 : rate;
                      } else {
                        pricingConfig['unit_rate'] =
                            isZeroCheckoutRate ? 0.0 : rate;
                      }

                      final provMode = offeringMode == 'CUSTOMER_ARRANGED'
                          ? 'CUSTOMER_ARRANGED'
                          : offeringMode == 'NOT_OFFERED'
                              ? 'NOT_APPLICABLE'
                              : 'VENDOR_PROVIDED';

                      compPayload.add({
                        'component_id': compId,
                        'offering_mode': offeringMode,
                        'provision_mode': provMode,
                        'is_enabled': isEnabled,
                        'pricing_config': pricingConfig,
                        'service_radius_km': radius,
                      });
                    }
                    if (compPayload.isNotEmpty) {
                      await _api.saveListingComponents(listingId, compPayload);
                    }
                  }

                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx)
                        .showSnackBar(SnackBar(content: Text('Failed: $e')));
                  }
                }
              },
              child: const Text('Create Listing',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );

    if (created == true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text('Listing and service offerings created successfully!'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
      _loadData();
    }
  }

  Future<void> _showManageListingImagesDialog(
      Map<String, dynamic> listing) async {
    final listingId = listing['id']?.toString() ?? '';
    final rawImages = listing['images'];
    List<String> currentImages =
        rawImages is List ? rawImages.map((e) => e.toString()).toList() : [];

    List<String> extractImages(dynamic res, List<String> fallback) {
      if (res is Map && res['images'] is List) {
        return (res['images'] as List).map((e) => e.toString()).toList();
      }
      return fallback;
    }

    var imagesChanged = false;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Manage Service Images: ${listing['title']}'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              child: ListingImageUploader(
                apiClient: _api,
                images: currentImages,
                onImagesChanged: (updated) {
                  setDialogState(() => currentImages = updated);
                },
                onPersistAdd: (uploadedUrl) async {
                  final res =
                      await _api.addVendorListingImage(listingId, uploadedUrl);
                  final next =
                      extractImages(res, [...currentImages, uploadedUrl]);
                  imagesChanged = true;
                  return next;
                },
                onPersistReplace: (index, uploadedUrl) async {
                  final oldUrl = currentImages[index];
                  final nextOrder = List<String>.from(currentImages)
                    ..[index] = uploadedUrl;
                  await _api.addVendorListingImage(listingId, uploadedUrl);
                  await _api.reorderVendorListingImages(listingId, nextOrder);
                  final res =
                      await _api.removeVendorListingImage(listingId, oldUrl);
                  final next = extractImages(res, nextOrder);
                  imagesChanged = true;
                  return next;
                },
                onPersistRemove: (index, removedUrl) async {
                  final res = await _api.removeVendorListingImage(
                      listingId, removedUrl);
                  final fallback = List<String>.from(currentImages)
                    ..removeAt(index);
                  final next = extractImages(res, fallback);
                  imagesChanged = true;
                  return next;
                },
                onPersistReorder: (reordered) async {
                  final res = await _api.reorderVendorListingImages(
                      listingId, reordered);
                  final next = extractImages(res, reordered);
                  imagesChanged = true;
                  return next;
                },
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close')),
          ],
        ),
      ),
    );
    if (imagesChanged && mounted) {
      await _loadData(silent: true);
      DataSyncService.instance.invalidate(const [
        SyncTopic.vendorListings,
        SyncTopic.vendorOverview,
        SyncTopic.catalog,
      ]);
    }
  }

  Future<void> _showDirectEditListingDialog(
      Map<String, dynamic> listing) async {
    final messenger = ScaffoldMessenger.of(context);
    final listingId = listing['id']?.toString() ?? '';
    final titleCtrl =
        TextEditingController(text: listing['title']?.toString() ?? '');
    final descCtrl =
        TextEditingController(text: listing['description']?.toString() ?? '');
    final priceCtrl = TextEditingController(
        text: (listing['unit_price'] ?? listing['final_price'] ?? 0.0)
            .toString());
    final unitCtrl = TextEditingController(
        text: listing['pricing_unit']?.toString() ?? 'piece');
    final moqCtrl = TextEditingController(
        text: (listing['min_order_quantity'] ?? 1.0).toString());
    final maxOrderCtrl = TextEditingController(
        text: listing['max_order_quantity'] != null
            ? listing['max_order_quantity'].toString()
            : '');
    final stockCtrl = TextEditingController(
        text: listing['available_stock'] != null
            ? listing['available_stock'].toString()
            : '');
    bool isSaving = false;
    String? dialogError;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final dialogWidth =
              (MediaQuery.sizeOf(context).width - 64).clamp(260.0, 480.0);
          return AlertDialog(
            title: Text('Edit: ${listing['title']}'),
            content: SizedBox(
              width: dialogWidth,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (dialogError != null)
                      Container(
                        padding: const EdgeInsets.all(8),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                            color: AppTheme.errorBg,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppTheme.errorBorder)),
                        child: Text(dialogError!,
                            style: const TextStyle(
                                color: AppTheme.errorRed, fontSize: 12)),
                      ),
                    TextField(
                        controller: titleCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Service / Item Title')),
                    const SizedBox(height: 12),
                    TextField(
                        controller: descCtrl,
                        maxLines: 2,
                        decoration:
                            const InputDecoration(labelText: 'Description')),
                    const SizedBox(height: 12),
                    ResponsiveRowColumn(
                      breakpoint: 340,
                      spacing: 12,
                      children: [
                        Expanded(
                            child: TextField(
                                controller: priceCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: const InputDecoration(
                                    labelText: 'Unit Price (₹)'))),
                        Expanded(
                            child: TextField(
                                controller: unitCtrl,
                                decoration:
                                    const InputDecoration(labelText: 'Unit'))),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ResponsiveRowColumn(
                      breakpoint: 340,
                      spacing: 12,
                      children: [
                        Expanded(
                            child: TextField(
                                controller: moqCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: const InputDecoration(
                                    labelText: 'Minimum Order (MOQ)'))),
                        Expanded(
                            child: TextField(
                                controller: maxOrderCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                decoration: const InputDecoration(
                                    labelText: 'Max Order (Optional)'))),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: stockCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Available Stock',
                        hintText: 'e.g. 5000 (updates immediately)',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen,
                    foregroundColor: Colors.white),
                onPressed: isSaving
                    ? null
                    : () async {
                        if (titleCtrl.text.trim().isEmpty ||
                            priceCtrl.text.trim().isEmpty) {
                          setDialogState(() =>
                              dialogError = 'Title and Price are required.');
                          return;
                        }
                        final parsedStock = stockCtrl.text.trim().isEmpty
                            ? null
                            : double.tryParse(stockCtrl.text.trim());
                        if (stockCtrl.text.trim().isNotEmpty &&
                            (parsedStock == null || parsedStock < 0)) {
                          setDialogState(() => dialogError =
                              'Available Stock must be 0 or greater.');
                          return;
                        }
                        final parsedMax = maxOrderCtrl.text.trim().isEmpty
                            ? null
                            : double.tryParse(maxOrderCtrl.text.trim());
                        if (maxOrderCtrl.text.trim().isNotEmpty &&
                            (parsedMax == null || parsedMax <= 0)) {
                          setDialogState(() => dialogError =
                              'Max Order must be greater than 0.');
                          return;
                        }
                        setDialogState(() {
                          isSaving = true;
                          dialogError = null;
                        });
                        try {
                          final body = <String, dynamic>{
                            'title': titleCtrl.text.trim(),
                            'description': descCtrl.text.trim(),
                            'unit_price':
                                double.tryParse(priceCtrl.text.trim()) ?? 0.0,
                            'pricing_unit': unitCtrl.text.trim().isEmpty
                                ? 'piece'
                                : unitCtrl.text.trim(),
                            'min_order_quantity':
                                double.tryParse(moqCtrl.text.trim()) ?? 1.0,
                            if (parsedMax != null)
                              'max_order_quantity': parsedMax,
                            if (parsedStock != null)
                              'available_stock': parsedStock,
                            'has_transportation':
                                listing['has_transportation'] == true,
                            'transportation_fee':
                                (listing['transportation_fee'] as num?)
                                        ?.toDouble() ??
                                    0.0,
                          };
                          await _api.updateVendorListing(listingId, body);
                          DataSyncService.instance.invalidate(const [
                            SyncTopic.vendorListings,
                            SyncTopic.vendorOverview,
                            SyncTopic.catalog,
                          ]);
                          if (ctx.mounted) Navigator.pop(ctx);
                          messenger.showSnackBar(
                            const SnackBar(
                                content: Text('Item updated successfully!'),
                                backgroundColor: AppTheme.successGreen),
                          );
                          _loadData();
                        } catch (e) {
                          setDialogState(() {
                            isSaving = false;
                            dialogError =
                                e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Save Changes'),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Opens an atomic Stock Management popup (Adjust +/- delta or Set Exact,
  /// tracking mode, low-stock threshold, and audit ledger viewer) with
  /// optimistic stock_version protection so live order deductions are never overwritten.
  Future<void> _showQuickStockDialog(Map<String, dynamic> listing) async {
    final messenger = ScaffoldMessenger.of(context);
    final listingId = listing['id']?.toString() ?? '';
    final unit = listing['pricing_unit']?.toString().trim().isNotEmpty == true
        ? listing['pricing_unit'].toString().trim()
        : 'piece';
    final currentStock = (listing['available_stock'] as num?)?.toDouble();
    final reservedStock =
        (listing['reserved_stock'] as num?)?.toDouble() ?? 0.0;
    final stockVersion = (listing['stock_version'] as num?)?.toInt();
    final effLowThresh =
        (listing['effective_low_stock_threshold'] as num?)?.toDouble();
    String trackingMode =
        listing['stock_tracking_mode']?.toString().trim().isNotEmpty == true
            ? listing['stock_tracking_mode'].toString()
            : 'tracked';
    String adjustMode = 'delta'; // 'delta' (+/-) or 'set_available'

    final stockCtrl = TextEditingController(
      text: adjustMode == 'delta'
          ? ''
          : (currentStock != null ? currentStock.toStringAsFixed(0) : ''),
    );
    final threshCtrl = TextEditingController(
      text: listing['low_stock_threshold'] != null
          ? listing['low_stock_threshold'].toString()
          : '',
    );
    final reasonCtrl = TextEditingController();
    bool isSaving = false;
    String? dialogError;

    String fmtNum(double v) =>
        v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Row(
            children: [
              Expanded(
                child: Text(
                  'Manage Stock: ${listing['title']}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton.icon(
                onPressed: () => _showStockLedgerSheet(listing),
                icon: const Icon(Icons.history_rounded, size: 16),
                label: const Text('History'),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (dialogError != null)
                    Container(
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                          color: AppTheme.errorBg,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppTheme.errorBorder)),
                      child: Text(dialogError!,
                          style: const TextStyle(
                              color: AppTheme.errorRed, fontSize: 12)),
                    ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          currentStock != null
                              ? 'Available: ${fmtNum(currentStock)} $unit'
                              : 'Stock: Not Set',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          'Reserved in Orders: ${fmtNum(reservedStock)} $unit',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      if (effLowThresh != null && effLowThresh > 0)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            'Low Alert: ≤ ${fmtNum(effLowThresh)} $unit',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: trackingMode,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Tracking Mode',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: 'tracked',
                          child: Text('Tracked Stock',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'unlimited',
                          child: Text('Unlimited (Made to Order)',
                              overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) =>
                        setDialogState(() => trackingMode = v ?? 'tracked'),
                  ),
                  if (trackingMode == 'tracked') ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(
                            value: 'delta',
                            label: Text('Adjust (+/-)',
                                overflow: TextOverflow.ellipsis),
                          ),
                          ButtonSegment(
                            value: 'set_available',
                            label: Text('Set Exact',
                                overflow: TextOverflow.ellipsis),
                          ),
                        ],
                        selected: {adjustMode},
                        onSelectionChanged: (s) {
                          final next = s.first;
                          setDialogState(() {
                            adjustMode = next;
                            dialogError = null;
                            stockCtrl.text = next == 'delta'
                                ? ''
                                : (currentStock != null
                                    ? fmtNum(currentStock)
                                    : '');
                          });
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: stockCtrl,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true, signed: true),
                      decoration: InputDecoration(
                        labelText: adjustMode == 'delta'
                            ? 'Add (+) or Deduct (-) ($unit)'
                            : 'New Available Stock ($unit)',
                        hintText: adjustMode == 'delta'
                            ? 'e.g. +500 or -100'
                            : 'e.g. 5000',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (adjustMode == 'delta') ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        children: [-100, -10, 10, 100, 500].map((d) {
                          return ActionChip(
                            visualDensity: VisualDensity.compact,
                            label: Text(d > 0 ? '+$d' : '$d'),
                            onPressed: () {
                              final cur =
                                  double.tryParse(stockCtrl.text.trim()) ?? 0;
                              stockCtrl.text = fmtNum(cur + d);
                            },
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: threshCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Low-Stock Threshold (Optional)',
                      hintText: 'Leave blank for smart default, 0 to mute',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: reasonCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Reason (Optional)',
                      hintText: 'e.g. New kiln batch arrived',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Delta (+/-) updates apply atomically so concurrent customer orders are never overwritten.',
                    style:
                        TextStyle(fontSize: 11.5, color: AppTheme.successGreen),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSaving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
              ),
              onPressed: isSaving
                  ? null
                  : () async {
                      final rawStock = stockCtrl.text.trim();
                      final threshStr = threshCtrl.text.trim();
                      double? parsedThresh;
                      if (threshStr.isNotEmpty) {
                        parsedThresh = double.tryParse(threshStr);
                        if (parsedThresh == null || parsedThresh < 0) {
                          setDialogState(() => dialogError =
                              'Low-stock threshold must be 0 or greater.');
                          return;
                        }
                      }

                      final payload = <String, dynamic>{
                        'stock_tracking_mode': trackingMode,
                        if (stockVersion != null &&
                            adjustMode == 'set_available')
                          'expected_version': stockVersion,
                        if (reasonCtrl.text.trim().isNotEmpty)
                          'reason': reasonCtrl.text.trim(),
                        if (parsedThresh != null)
                          'low_stock_threshold': parsedThresh
                        else if (listing['low_stock_threshold'] != null)
                          'clear_low_stock_threshold': true,
                      };

                      if (trackingMode != 'tracked') {
                        payload['mode'] = 'config_only';
                      } else if (rawStock.isEmpty) {
                        if (parsedThresh != null ||
                            listing['low_stock_threshold'] != null ||
                            trackingMode != listing['stock_tracking_mode']) {
                          payload['mode'] = 'config_only';
                        } else {
                          setDialogState(() => dialogError =
                              'Enter a stock quantity or threshold change.');
                          return;
                        }
                      } else {
                        final parsed = double.tryParse(rawStock);
                        if (parsed == null) {
                          setDialogState(() =>
                              dialogError = 'Enter a valid numeric quantity.');
                          return;
                        }
                        if (adjustMode == 'set_available' && parsed < 0) {
                          setDialogState(() => dialogError =
                              'Available stock cannot be negative.');
                          return;
                        }
                        payload['mode'] = adjustMode;
                        if (adjustMode == 'delta') {
                          payload['delta'] = parsed;
                        } else {
                          payload['available_stock'] = parsed;
                        }
                      }

                      setDialogState(() {
                        isSaving = true;
                        dialogError = null;
                      });
                      try {
                        await _api.adjustVendorListingStock(listingId, payload);
                        DataSyncService.instance.invalidate(const [
                          SyncTopic.vendorListings,
                          SyncTopic.vendorOverview,
                          SyncTopic.catalog,
                        ]);
                        if (ctx.mounted) Navigator.pop(ctx);
                        messenger.showSnackBar(
                          const SnackBar(
                            content: Text('Inventory updated cleanly!'),
                            backgroundColor: AppTheme.successGreen,
                          ),
                        );
                        _loadData();
                      } catch (e) {
                        setDialogState(() {
                          isSaving = false;
                          dialogError =
                              e.toString().replaceAll('Exception: ', '');
                        });
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Save Inventory'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showStockLedgerSheet(Map<String, dynamic> listing) async {
    final listingId = listing['id']?.toString() ?? '';
    final unit = listing['pricing_unit']?.toString() ?? 'unit';
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: AppTheme.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600, maxHeight: 560),
          child: FutureBuilder<dynamic>(
            future: _api.getVendorListingStockLedger(listingId),
            builder: (context, snap) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Stock History: ${listing['title']}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15.5,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: snap.connectionState == ConnectionState.waiting
                        ? const Center(child: CircularProgressIndicator())
                        : snap.hasError
                            ? Center(
                                child: Text(
                                  'Failed to load stock history: ${snap.error}',
                                  style: const TextStyle(
                                      color: AppTheme.errorRed, fontSize: 13),
                                ),
                              )
                            : () {
                                final raw = snap.data;
                                final entries = (raw is Map &&
                                        raw['entries'] is List)
                                    ? (raw['entries'] as List)
                                        .whereType<Map>()
                                        .map(
                                            (e) => Map<String, dynamic>.from(e))
                                        .toList()
                                    : <Map<String, dynamic>>[];
                                if (entries.isEmpty) {
                                  return const Center(
                                    child: Text(
                                      'No stock movements recorded yet.',
                                      style: TextStyle(
                                          color: AppTheme.textSecondary),
                                    ),
                                  );
                                }
                                return ListView.separated(
                                  padding: const EdgeInsets.all(14),
                                  itemCount: entries.length,
                                  separatorBuilder: (_, __) =>
                                      const Divider(height: 16),
                                  itemBuilder: (_, i) {
                                    final e = entries[i];
                                    final eventType =
                                        (e['event_type'] ?? '').toString();
                                    final delta = (e['available_delta'] as num?)
                                            ?.toDouble() ??
                                        0.0;
                                    final afterAvail =
                                        (e['available_after'] as num?)
                                            ?.toDouble();
                                    final reason =
                                        (e['reason'] ?? '').toString();
                                    final createdAt =
                                        (e['created_at'] ?? '').toString();
                                    final sign = delta > 0 ? '+' : '';
                                    return Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                eventType
                                                    .replaceAll('_', ' ')
                                                    .toUpperCase(),
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 12,
                                                ),
                                              ),
                                              if (reason.isNotEmpty)
                                                Text(
                                                  reason,
                                                  style: const TextStyle(
                                                      fontSize: 12,
                                                      color: AppTheme
                                                          .textSecondary),
                                                ),
                                              if (createdAt.isNotEmpty)
                                                Text(
                                                  createdAt,
                                                  style: const TextStyle(
                                                      fontSize: 10.5,
                                                      color:
                                                          AppTheme.textMuted),
                                                ),
                                            ],
                                          ),
                                        ),
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.end,
                                          children: [
                                            Text(
                                              '$sign${delta.toStringAsFixed(0)} $unit',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w800,
                                                color: delta >= 0
                                                    ? AppTheme.successGreen
                                                    : AppTheme.errorRed,
                                              ),
                                            ),
                                            if (afterAvail != null)
                                              Text(
                                                'Bal: ${afterAvail.toStringAsFixed(0)}',
                                                style: const TextStyle(
                                                    fontSize: 11,
                                                    color:
                                                        AppTheme.textSecondary),
                                              ),
                                          ],
                                        ),
                                      ],
                                    );
                                  },
                                );
                              }(),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDeleteListing(Map<String, dynamic> listing) async {
    final listingId = listing['id']?.toString() ?? '';
    final title = listing['title']?.toString() ?? 'Listing';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete / Archive "$title"'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Are you sure you want to delete service listing "$title"?'),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.white,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.black),
                ),
                child: const Text(
                  'This safely archives the listing. Historical customer orders and past configuration snapshots referencing this service will remain preserved.',
                  style: TextStyle(fontSize: 12, color: AppTheme.black),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.errorRed,
                foregroundColor: Colors.white,
                side: const BorderSide(color: AppTheme.errorRed)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Deletion'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await _api.deleteVendorListing(listingId);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Listing archived successfully.'),
                backgroundColor: AppTheme.warningAmber),
          );
        }
        _loadData();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Failed to delete listing: $e'),
                backgroundColor: AppTheme.errorRed),
          );
        }
      }
    }
  }

  Map<String, dynamic> _serviceTypeMeta(Map<String, dynamic> svc) {
    final type = svc['category_type']?.toString().trim() ?? '';
    switch (type) {
      case 'bookable_service':
      case 'appointment_booking':
        return {
          'label': 'Bookable',
          'listing_type': 'appointment_booking',
          'fg': AppTheme.black,
          'bg': AppTheme.white,
          'icon': Icons.handyman_outlined,
        };
      case 'direct_enquiry':
      case 'custom_quote':
        return {
          'label': 'Enquiry',
          'listing_type': 'direct_enquiry',
          'fg': AppTheme.black,
          'bg': AppTheme.white,
          'icon': Icons.request_quote_outlined,
        };
      case 'rental':
        return {
          'label': 'Rental',
          'listing_type': 'rental',
          'fg': AppTheme.black,
          'bg': AppTheme.white,
          'icon': Icons.vpn_key_outlined,
        };
      case 'product_installation':
      case 'hybrid':
        return {
          'label': 'Product + Setup',
          'listing_type': 'product_installation',
          'fg': AppTheme.black,
          'bg': AppTheme.white,
          'icon': Icons.build_circle_outlined,
        };
      default:
        return {
          'label': 'Product',
          'listing_type': 'direct_order',
          'fg': AppTheme.black,
          'bg': AppTheme.white,
          'icon': Icons.inventory_2_outlined,
        };
    }
  }

  List<Map<String, dynamic>> _extractActualServices(
      List<Map<String, dynamic>> items,
      {String? parentPath}) {
    final List<Map<String, dynamic>> result = [];
    for (final item in items) {
      if (item['is_active'] == false) continue;

      final name = item['name']?.toString() ?? 'Service';
      final path = parentPath != null ? '$parentPath > $name' : name;
      final type = item['category_type']?.toString().trim() ?? '';
      final isContainer = type == 'container' || type == 'category_only';
      final allowListings = item['allow_listings'] == true;

      // Only actual services/products can be listed (never container/category nodes)
      const actualTypes = {
        'product_category',
        'direct_order',
        'bookable_service',
        'appointment_booking',
        'direct_enquiry',
        'custom_quote',
        'rental',
        'product_installation',
        'hybrid',
      };
      final isActualService =
          !isContainer && (allowListings || actualTypes.contains(type));

      if (isActualService) {
        final copy = Map<String, dynamic>.from(item);
        copy['display_path'] = path;
        result.add(copy);
      }

      if (item['children'] is List && (item['children'] as List).isNotEmpty) {
        final children = List<Map<String, dynamic>>.from(
          (item['children'] as List)
              .map((e) => Map<String, dynamic>.from(e as Map)),
        );
        result.addAll(_extractActualServices(children, parentPath: path));
      }
    }
    return result;
  }

  Future<void> _openCreateListingScreen({
    Map<String, dynamic>? existingListing,
    String? initialVendorCategoryId,
  }) async {
    final approvedList =
        widget.service != null ? [widget.service!] : _availableServices;
    if (approvedList.isEmpty && existingListing == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'No approved Main Services found. Please get at least one Main Service approved first.'),
          backgroundColor: AppTheme.warningAmber,
        ),
      );
      return;
    }
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CreateListingScreen(
          approvedMainServices: approvedList,
          lockedMainService: widget.service,
          existingListing: existingListing,
          initialVendorCategoryId: initialVendorCategoryId,
          apiClient: widget.apiClient,
        ),
      ),
    );
    if (changed == true) {
      _loadData();
    }
  }

  Future<void> _showCreateVendorListingDialog() async {
    final activeFilterCatId = (_vendorCategoryFilter != null &&
            _vendorCategoryFilter != '__ungrouped__')
        ? _vendorCategoryFilter
        : null;
    await _openCreateListingScreen(initialVendorCategoryId: activeFilterCatId);
  }

  // ignore: unused_element
  Future<void> _unusedLegacyShowCreateVendorListingDialog() async {
    final rootList =
        widget.service != null ? [widget.service!] : _availableServices;
    final actualServices = _extractActualServices(rootList);

    if (actualServices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'No actual services or products available. Please ask Admin to configure services in the Catalog.'),
          backgroundColor: AppTheme.warningAmber,
        ),
      );
      return;
    }

    Map<String, dynamic> selectedService = actualServices.first;
    String selectedCatId = selectedService['id']?.toString() ?? '';

    final titleCtrl =
        TextEditingController(text: selectedService['name']?.toString() ?? '');
    final variantCtrl = TextEditingController();
    final descCtrl = TextEditingController(
        text: selectedService['description']?.toString() ?? '');

    final adminRules = (selectedService['booking_rules'] is Map)
        ? selectedService['booking_rules'] as Map
        : {};
    final adminUnit = adminRules['pricing_unit']?.toString() ?? 'piece';
    final adminPrice =
        (adminRules['final_price'] ?? adminRules['regular_price'] ?? '')
            .toString();
    final adminMoq = (adminRules['min_order_quantity'] ?? 1).toString();

    final priceCtrl = TextEditingController(text: adminPrice);
    final unitCtrl = TextEditingController(text: adminUnit);
    final moqCtrl = TextEditingController(text: adminMoq);

    String listingType =
        _serviceTypeMeta(selectedService)['listing_type'] as String;

    bool isSaving = false;
    String? dialogError;
    bool isLoadingComponents = true;
    List<Map<String, dynamic>> permittedComponents = [];
    final Map<String, Map<String, dynamic>> componentForms = {};

    void initComponentForms(List<Map<String, dynamic>> comps) {
      componentForms.clear();
      for (final m in comps) {
        final comp = (m['component'] is Map) ? m['component'] as Map : {};
        final compId =
            comp['id']?.toString() ?? m['component_id']?.toString() ?? '';
        if (compId.isEmpty) continue;

        final isMandatory = m['is_mandatory'] == true;
        final allowInclusion = m['allow_vendor_inclusion'] != false;
        final allowOptional = m['allow_vendor_optional'] != false;
        final allowCustomer = m['allow_customer_arranged'] != false;
        final allowExclusion = m['allow_exclusion'] != false && !isMandatory;
        final adminFixedPrice =
            (m['admin_fixed_price'] as num?)?.toDouble() ?? 0.0;
        final priceStr =
            adminFixedPrice > 0 ? adminFixedPrice.toStringAsFixed(2) : '0.00';

        String defaultMode = 'OPTIONAL_ADDON';
        if (isMandatory && allowInclusion) {
          defaultMode = 'INCLUDED_IN_BASE';
        } else if (allowOptional) {
          defaultMode = 'OPTIONAL_ADDON';
        } else if (allowInclusion) {
          defaultMode = 'INCLUDED_IN_BASE';
        } else if (allowCustomer) {
          defaultMode = 'CUSTOMER_ARRANGED';
        } else if (allowExclusion) {
          defaultMode = 'NOT_OFFERED';
        }

        componentForms[compId] = {
          'mapping': m,
          'enabled': defaultMode != 'NOT_OFFERED',
          'offering_mode': defaultMode,
          'rate_ctrl': TextEditingController(text: priceStr),
          'radius_ctrl': TextEditingController(text: '25.0'),
        };
      }
    }

    bool isSelectedBookable(Map<String, dynamic> svc) {
      final t = svc['category_type']?.toString() ?? '';
      final r =
          svc['booking_rules'] is Map ? (svc['booking_rules'] as Map) : {};
      return t == 'bookable_service' ||
          t == 'appointment_booking' ||
          t == 'hybrid' ||
          t == 'product_installation' ||
          r['slot_duration_minutes'] != null;
    }

    bool hasFetchedInitial = false;
    final Set<String> expandedTreeNodes = {};
    void expandAllTreeNodes(List<Map<String, dynamic>> nodes) {
      for (final n in nodes) {
        if (n['is_active'] == false) continue;
        final nid = n['id']?.toString() ?? '';
        if (nid.isNotEmpty) expandedTreeNodes.add(nid);
        if (n['children'] is List) {
          expandAllTreeNodes(List<Map<String, dynamic>>.from(
            (n['children'] as List)
                .map((e) => Map<String, dynamic>.from(e as Map)),
          ));
        }
      }
    }

    expandAllTreeNodes(rootList);

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> fetchComponentsForService(String sId) async {
            if (!isSelectedBookable(selectedService)) {
              setDialogState(() {
                permittedComponents = [];
                componentForms.clear();
                isLoadingComponents = false;
              });
              return;
            }
            setDialogState(() => isLoadingComponents = true);
            try {
              final res = await _api.listPermittedComponentsForService(sId);
              final items = (res is Map && res['items'] is List)
                  ? List<Map<String, dynamic>>.from(res['items'])
                  : <Map<String, dynamic>>[];
              initComponentForms(items);
              setDialogState(() {
                permittedComponents = items;
                isLoadingComponents = false;
              });
            } catch (_) {
              setDialogState(() => isLoadingComponents = false);
            }
          }

          if (!hasFetchedInitial) {
            hasFetchedInitial = true;
            fetchComponentsForService(selectedCatId);
          }

          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.add_business_outlined, color: AppTheme.primaryGreen),
                SizedBox(width: 8),
                Expanded(
                  child: Text('Add Listing for Admin-Listed Service',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                ),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560, maxHeight: 600),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (dialogError != null)
                      Container(
                        padding: const EdgeInsets.all(8),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                            color: AppTheme.white,
                            borderRadius: BorderRadius.circular(6)),
                        child: Text(dialogError!,
                            style: const TextStyle(
                                color: AppTheme.black, fontSize: 12)),
                      ),

                    // 1. Select Admin-Listed Actual Service via Parent-Child Hierarchy Tree
                    const Text(
                      'Select Admin-Listed Product / Service *',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: AppTheme.textPrimary),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Browse the Admin parent-child catalogue. Categories/Subcategories are folders; tap an Actual Service to list it.',
                      style: TextStyle(
                          fontSize: 11, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 220),
                      decoration: BoxDecoration(
                        color: AppTheme.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.black),
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                            vertical: 6, horizontal: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ...() {
                              const actualTypes = {
                                'product_category',
                                'direct_order',
                                'bookable_service',
                                'appointment_booking',
                                'direct_enquiry',
                                'custom_quote',
                                'rental',
                                'product_installation',
                                'hybrid',
                              };

                              List<Widget> buildHierarchyRows(
                                List<Map<String, dynamic>> nodes,
                                int depth,
                                String? parentPath,
                              ) {
                                final List<Widget> rows = [];
                                for (final node in nodes) {
                                  if (node['is_active'] == false) continue;
                                  final nid = node['id']?.toString() ?? '';
                                  final nname =
                                      node['name']?.toString() ?? 'Service';
                                  final npath = parentPath != null
                                      ? '$parentPath > $nname'
                                      : nname;
                                  final ntype = node['category_type']
                                          ?.toString()
                                          .trim() ??
                                      '';
                                  final isContainer = ntype == 'container' ||
                                      ntype == 'category_only';
                                  final allowListings =
                                      node['allow_listings'] == true;
                                  final isActual = !isContainer &&
                                      (allowListings ||
                                          actualTypes.contains(ntype));
                                  final children = (node['children'] is List)
                                      ? List<Map<String, dynamic>>.from(
                                          (node['children'] as List)
                                              .map((e) =>
                                                  Map<String, dynamic>.from(
                                                      e as Map))
                                              .where((c) =>
                                                  c['is_active'] != false),
                                        )
                                      : <Map<String, dynamic>>[];
                                  final hasChildren = children.isNotEmpty;
                                  final isExpanded =
                                      expandedTreeNodes.contains(nid);
                                  final isSelected =
                                      isActual && nid == selectedCatId;
                                  final meta = _serviceTypeMeta(node);

                                  rows.add(
                                    InkWell(
                                      borderRadius: BorderRadius.circular(6),
                                      onTap: () {
                                        if (isActual) {
                                          if (nid != selectedCatId) {
                                            final copy =
                                                Map<String, dynamic>.from(node);
                                            copy['display_path'] = npath;
                                            selectedCatId = nid;
                                            selectedService = copy;
                                            titleCtrl.text = nname;
                                            descCtrl.text = node['description']
                                                    ?.toString() ??
                                                '';
                                            final rules = (node['booking_rules']
                                                    is Map)
                                                ? node['booking_rules'] as Map
                                                : {};
                                            unitCtrl.text =
                                                rules['pricing_unit']
                                                        ?.toString() ??
                                                    'piece';
                                            priceCtrl
                                                .text = (rules['final_price'] ??
                                                    rules['regular_price'] ??
                                                    '')
                                                .toString();
                                            moqCtrl.text =
                                                (rules['min_order_quantity'] ??
                                                        1)
                                                    .toString();
                                            listingType =
                                                meta['listing_type'] as String;
                                            fetchComponentsForService(nid);
                                          }
                                        } else if (hasChildren) {
                                          setDialogState(() {
                                            if (isExpanded) {
                                              expandedTreeNodes.remove(nid);
                                            } else {
                                              expandedTreeNodes.add(nid);
                                            }
                                          });
                                        }
                                      },
                                      child: Container(
                                        margin: EdgeInsets.only(
                                            left: depth * 14.0, bottom: 3),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? AppTheme.primaryGreenLight
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          border: isSelected
                                              ? Border.all(
                                                  color: AppTheme.primaryGreen)
                                              : null,
                                        ),
                                        child: Row(
                                          children: [
                                            if (hasChildren)
                                              InkWell(
                                                onTap: () => setDialogState(() {
                                                  if (isExpanded) {
                                                    expandedTreeNodes
                                                        .remove(nid);
                                                  } else {
                                                    expandedTreeNodes.add(nid);
                                                  }
                                                }),
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          right: 4),
                                                  child: Icon(
                                                    isExpanded
                                                        ? Icons
                                                            .keyboard_arrow_down
                                                        : Icons
                                                            .keyboard_arrow_right,
                                                    size: 16,
                                                    color: AppTheme.black,
                                                  ),
                                                ),
                                              )
                                            else
                                              const SizedBox(width: 20),
                                            Icon(
                                              isActual
                                                  ? (isSelected
                                                      ? Icons
                                                          .radio_button_checked
                                                      : Icons
                                                          .radio_button_unchecked)
                                                  : (isExpanded
                                                      ? Icons.folder_open
                                                      : Icons.folder_outlined),
                                              size: 16,
                                              color: isActual
                                                  ? (isSelected
                                                      ? AppTheme.primaryGreen
                                                      : AppTheme.black)
                                                  : AppTheme.black,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                nname,
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: isActual
                                                      ? (isSelected
                                                          ? FontWeight.bold
                                                          : FontWeight.w600)
                                                      : FontWeight.w600,
                                                  color: isActual
                                                      ? AppTheme.textPrimary
                                                      : AppTheme.black,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                color: isActual
                                                    ? (meta['bg'] as Color)
                                                    : AppTheme.white,
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              child: Text(
                                                isActual
                                                    ? '• ${meta['label']}'
                                                    : (depth == 0
                                                        ? 'Main Service'
                                                        : 'Category'),
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                  color: isActual
                                                      ? (meta['fg'] as Color)
                                                      : AppTheme.black,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );

                                  if (hasChildren && isExpanded) {
                                    rows.addAll(buildHierarchyRows(
                                        children, depth + 1, npath));
                                  }
                                }
                                return rows;
                              }

                              return buildHierarchyRows(rootList, 0, null);
                            }(),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Read-only Admin Service Type Banner
                    Builder(builder: (_) {
                      final meta = _serviceTypeMeta(selectedService);
                      return Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: meta['bg'] as Color,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: (meta['fg'] as Color)),
                        ),
                        child: Row(
                          children: [
                            Icon(meta['icon'] as IconData,
                                size: 15, color: meta['fg'] as Color),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Admin-Defined Type: ${meta['label']} (Read-only — cannot be changed by vendor)',
                                style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: meta['fg'] as Color),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 14),

                    // 2. Listing Title & Optional Variant
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: titleCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Service Name *',
                              helperText: 'Inherited from Admin catalog',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: variantCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Variant / Brand (Opt)',
                              hintText: 'e.g. Grade A',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // 3. Pricing & Minimum Order Quantity
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: priceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: InputDecoration(
                              labelText: 'Your Selling Price (₹) *',
                              hintText: adminPrice.isNotEmpty
                                  ? 'Admin Rec: ₹$adminPrice'
                                  : '0.00',
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: unitCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Unit *',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: moqCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'MOQ',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // 4. Mapped Service Components (Bookable services ONLY)
                    if (isSelectedBookable(selectedService))
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.black),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.hub_outlined,
                                    size: 16, color: AppTheme.primaryGreen),
                                const SizedBox(width: 8),
                                Text(
                                  'Service Components (Mapped by Admin: ${permittedComponents.length})',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: AppTheme.textPrimary),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Admin mapped these components for this service. Select your fulfillment capabilities:',
                              style: TextStyle(
                                  fontSize: 11, color: AppTheme.textSecondary),
                            ),
                            const SizedBox(height: 10),
                            if (isLoadingComponents)
                              const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(16),
                                  child: CircularProgressIndicator(
                                      color: AppTheme.primaryGreen),
                                ),
                              )
                            else if (permittedComponents.isEmpty)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 8),
                                child: Text(
                                  'No extra modular components mapped by Admin for this service.',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.black,
                                      fontStyle: FontStyle.italic),
                                ),
                              )
                            else
                              ...permittedComponents.map((m) {
                                final comp = (m['component'] is Map)
                                    ? m['component'] as Map
                                    : {};
                                final compId = comp['id']?.toString() ??
                                    m['component_id']?.toString() ??
                                    '';
                                final compName = comp['display_name'] ??
                                    comp['component_key'] ??
                                    'Component';
                                final isMandatory = m['is_mandatory'] == true;
                                final isAdminFixed =
                                    m['price_control']?.toString() ==
                                        'ADMIN_FIXED';
                                final pricingType =
                                    comp['pricing_type']?.toString() ??
                                        'unit_multiplier';
                                final allowInclusion =
                                    m['allow_vendor_inclusion'] != false;
                                final allowOptional =
                                    m['allow_vendor_optional'] != false;
                                final allowCustomer =
                                    m['allow_customer_arranged'] != false;
                                final allowExclusion =
                                    m['allow_exclusion'] != false &&
                                        !isMandatory;

                                final allowedItems =
                                    <DropdownMenuItem<String>>[];
                                if (allowInclusion) {
                                  allowedItems.add(const DropdownMenuItem(
                                      value: 'INCLUDED_IN_BASE',
                                      child: Text('Included in Base Price',
                                          style: TextStyle(fontSize: 11))));
                                }
                                if (allowOptional) {
                                  allowedItems.add(const DropdownMenuItem(
                                      value: 'OPTIONAL_ADDON',
                                      child: Text('Optional Add-on Fee',
                                          style: TextStyle(fontSize: 11))));
                                }
                                if (allowCustomer) {
                                  allowedItems.add(const DropdownMenuItem(
                                      value: 'CUSTOMER_ARRANGED',
                                      child: Text('Customer Arranged',
                                          style: TextStyle(fontSize: 11))));
                                }
                                if (allowExclusion) {
                                  allowedItems.add(const DropdownMenuItem(
                                      value: 'NOT_OFFERED',
                                      child: Text('Not Offered',
                                          style: TextStyle(fontSize: 11))));
                                }
                                if (allowedItems.isEmpty) {
                                  allowedItems.add(const DropdownMenuItem(
                                      value: 'INCLUDED_IN_BASE',
                                      child: Text('Mandatory / Included',
                                          style: TextStyle(fontSize: 11))));
                                }

                                final cfg = componentForms[compId] ??
                                    {
                                      'enabled': true,
                                      'offering_mode':
                                          allowedItems.first.value!,
                                      'rate_ctrl':
                                          TextEditingController(text: '0.00'),
                                      'radius_ctrl':
                                          TextEditingController(text: '25.0'),
                                    };
                                final rawMode =
                                    cfg['offering_mode']?.toString() ??
                                        allowedItems.first.value!;
                                final offeringMode = allowedItems
                                        .any((it) => it.value == rawMode)
                                    ? rawMode
                                    : allowedItems.first.value!;
                                final isEnabled = offeringMode != 'NOT_OFFERED';
                                final rateCtrl =
                                    cfg['rate_ctrl'] as TextEditingController;
                                final radiusCtrl =
                                    cfg['radius_ctrl'] as TextEditingController;

                                final isTransport = compName
                                        .toString()
                                        .toLowerCase()
                                        .contains('transport') ||
                                    compName
                                        .toString()
                                        .toLowerCase()
                                        .contains('freight') ||
                                    pricingType == 'distance_matrix';

                                return Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: isEnabled
                                        ? Colors.white
                                        : AppTheme.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isEnabled
                                          ? AppTheme.primaryGreen
                                          : AppTheme.black,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              compName.toString(),
                                              style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 12.5,
                                                color: isEnabled
                                                    ? AppTheme.textPrimary
                                                    : AppTheme.black,
                                              ),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: isAdminFixed
                                                  ? AppTheme.white
                                                  : AppTheme.white,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              isAdminFixed
                                                  ? 'Admin Fixed'
                                                  : 'Vendor Priced',
                                              style: TextStyle(
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.bold,
                                                color: isAdminFixed
                                                    ? AppTheme.black
                                                    : AppTheme.black,
                                              ),
                                            ),
                                          ),
                                          if (isMandatory) ...[
                                            const SizedBox(width: 4),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                  color: AppTheme.white,
                                                  borderRadius:
                                                      BorderRadius.circular(4)),
                                              child: const Text('Mandatory',
                                                  style: TextStyle(
                                                      fontSize: 9.5,
                                                      color: AppTheme.black,
                                                      fontWeight:
                                                          FontWeight.bold)),
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          Expanded(
                                            flex: 3,
                                            child:
                                                DropdownButtonFormField<String>(
                                              initialValue: offeringMode,
                                              isDense: true,
                                              decoration: const InputDecoration(
                                                labelText: 'Offering Mode',
                                                border: OutlineInputBorder(),
                                                contentPadding:
                                                    EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 6),
                                              ),
                                              items: allowedItems,
                                              onChanged: (newMode) {
                                                if (newMode != null) {
                                                  setDialogState(() {
                                                    cfg['offering_mode'] =
                                                        newMode;
                                                    cfg['enabled'] = newMode !=
                                                        'NOT_OFFERED';
                                                  });
                                                }
                                              },
                                            ),
                                          ),
                                          if (offeringMode ==
                                              'OPTIONAL_ADDON') ...[
                                            const SizedBox(width: 8),
                                            Expanded(
                                              flex: 2,
                                              child: TextField(
                                                controller: rateCtrl,
                                                readOnly: isAdminFixed,
                                                keyboardType:
                                                    const TextInputType
                                                        .numberWithOptions(
                                                        decimal: true),
                                                decoration: InputDecoration(
                                                  labelText: isAdminFixed
                                                      ? 'Fixed (₹)'
                                                      : 'Fee (₹)',
                                                  border:
                                                      const OutlineInputBorder(),
                                                  isDense: true,
                                                  contentPadding:
                                                      const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 8,
                                                          vertical: 6),
                                                ),
                                                style: const TextStyle(
                                                    fontSize: 11.5),
                                              ),
                                            ),
                                          ],
                                          if (isEnabled &&
                                              offeringMode !=
                                                  'CUSTOMER_ARRANGED' &&
                                              isTransport) ...[
                                            const SizedBox(width: 8),
                                            Expanded(
                                              flex: 2,
                                              child: TextField(
                                                controller: radiusCtrl,
                                                keyboardType:
                                                    const TextInputType
                                                        .numberWithOptions(
                                                        decimal: true),
                                                decoration:
                                                    const InputDecoration(
                                                  labelText: 'Radius (km)',
                                                  border: OutlineInputBorder(),
                                                  isDense: true,
                                                  contentPadding:
                                                      EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                          vertical: 6),
                                                ),
                                                style: const TextStyle(
                                                    fontSize: 11.5),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              }),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen,
                    foregroundColor: Colors.white),
                onPressed: isSaving
                    ? null
                    : () async {
                        if (titleCtrl.text.trim().isEmpty ||
                            priceCtrl.text.trim().isEmpty ||
                            selectedCatId.isEmpty) {
                          setDialogState(() =>
                              dialogError = 'Service and Price are required.');
                          return;
                        }
                        setDialogState(() {
                          isSaving = true;
                          dialogError = null;
                        });
                        try {
                          final fullTitle = variantCtrl.text.trim().isNotEmpty
                              ? '${titleCtrl.text.trim()} - ${variantCtrl.text.trim()}'
                              : titleCtrl.text.trim();

                          final body = {
                            'category_id': selectedCatId,
                            'title': fullTitle,
                            'description': descCtrl.text.trim(),
                            'listing_type': listingType,
                            'unit_price':
                                double.tryParse(priceCtrl.text.trim()) ?? 0.0,
                            'pricing_unit': unitCtrl.text.trim().isEmpty
                                ? 'piece'
                                : unitCtrl.text.trim(),
                            'min_order_quantity':
                                double.tryParse(moqCtrl.text.trim()) ?? 1.0,
                          };

                          final createRes = await _api.createListing(body);
                          final newListingId = (createRes is Map)
                              ? (createRes['id']?.toString() ??
                                  createRes['data']?['id']?.toString() ??
                                  '')
                              : '';

                          // Save configured components for Bookable listings only
                          if (newListingId.isNotEmpty &&
                              isSelectedBookable(selectedService) &&
                              componentForms.isNotEmpty) {
                            final List<Map<String, dynamic>> compsToSave = [];
                            for (final entry in componentForms.entries) {
                              final compId = entry.key;
                              final cfg = entry.value;
                              final offeringMode =
                                  cfg['offering_mode']?.toString() ??
                                      'INCLUDED_IN_BASE';
                              final isAddon = offeringMode == 'OPTIONAL_ADDON';
                              final rateVal = double.tryParse((cfg['rate_ctrl']
                                          as TextEditingController)
                                      .text
                                      .trim()) ??
                                  0.0;
                              final radVal = double.tryParse((cfg['radius_ctrl']
                                          as TextEditingController)
                                      .text
                                      .trim()) ??
                                  25.0;
                              final provMode =
                                  offeringMode == 'CUSTOMER_ARRANGED'
                                      ? 'CUSTOMER_ARRANGED'
                                      : (offeringMode == 'NOT_OFFERED'
                                          ? 'NOT_APPLICABLE'
                                          : 'VENDOR_PROVIDED');

                              compsToSave.add({
                                'component_id': compId,
                                'provision_mode': provMode,
                                'offering_mode': offeringMode,
                                'is_enabled': offeringMode != 'NOT_OFFERED',
                                'service_radius_km': radVal,
                                'pricing_config': {
                                  'base_fee': isAddon ? rateVal : 0.0,
                                  'unit_rate': isAddon ? rateVal : 0.0,
                                },
                              });
                            }
                            if (compsToSave.isNotEmpty) {
                              try {
                                await _api.saveListingComponents(
                                    newListingId, compsToSave);
                              } catch (_) {}
                            }
                          }

                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text(
                                      'Listing "$fullTitle" published successfully!'),
                                  backgroundColor: AppTheme.successGreen),
                            );
                          }
                          _loadData();
                        } catch (e) {
                          setDialogState(() {
                            isSaving = false;
                            dialogError =
                                e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Publish Listing'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showPriceUpdateDialog(Map<String, dynamic> listing) async {
    final listingId = listing['id']?.toString() ?? '';
    final curReg = (listing['regular_price'] as num?)?.toDouble() ??
        (listing['unit_price'] as num?)?.toDouble() ??
        0.0;
    final curDiscType = listing['discount_type']?.toString() ?? 'none';
    final curDiscVal = (listing['discount_value'] as num?)?.toDouble() ?? 0.0;
    final curFin = (listing['final_price'] as num?)?.toDouble() ??
        (listing['unit_price'] as num?)?.toDouble() ??
        0.0;
    final curMoq = (listing['min_order_quantity'] as num?)?.toDouble() ?? 1.0;
    final curUnit =
        listing['pricing_unit']?.toString().trim().isNotEmpty == true
            ? listing['pricing_unit'].toString().trim()
            : 'piece';

    const allowedDiscountTypes = {'none', 'percentage', 'fixed'};
    final regPriceCtrl = TextEditingController(text: curReg.toStringAsFixed(2));
    String discountType =
        allowedDiscountTypes.contains(curDiscType) ? curDiscType : 'none';
    final discountValCtrl = TextEditingController(
        text: curDiscVal > 0 ? curDiscVal.toString() : '');
    final finalPriceCtrl =
        TextEditingController(text: curFin.toStringAsFixed(2));
    final moqCtrl = TextEditingController(text: curMoq.toString());
    String pricingUnit = curUnit;
    final notesCtrl = TextEditingController();

    void updateFinal(void Function(void Function()) setModalState) {
      final reg = double.tryParse(regPriceCtrl.text.trim()) ?? 0.0;
      final disc = double.tryParse(discountValCtrl.text.trim()) ?? 0.0;
      if (reg <= 0) {
        finalPriceCtrl.text = '';
        return;
      }
      double fin = reg;
      if (discountType == 'percentage') {
        fin = reg - (reg * disc / 100.0);
      } else if (discountType == 'fixed') {
        fin = reg - disc;
      }
      if (fin < 0) fin = 0;
      setModalState(() {
        finalPriceCtrl.text = fin.toStringAsFixed(2);
      });
    }

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: Text('Edit Price & Details: ${listing['title']}',
              style:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.black),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline,
                            color: AppTheme.black, size: 20),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Notice: Price changes require Admin approval. Your current live customer price (₹) remains active until reviewed and approved.',
                            style:
                                TextStyle(fontSize: 12, color: AppTheme.black),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: regPriceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                              labelText: 'Proposed Regular Price (₹) *'),
                          onChanged: (_) => updateFinal(setModalState),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: discountType,
                          decoration:
                              const InputDecoration(labelText: 'Discount'),
                          items: const [
                            DropdownMenuItem(
                                value: 'none', child: Text('None')),
                            DropdownMenuItem(
                                value: 'percentage', child: Text('% Percent')),
                            DropdownMenuItem(
                                value: 'fixed', child: Text('₹ Fixed')),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              discountType = val;
                              updateFinal(setModalState);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: discountValCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration:
                              const InputDecoration(labelText: 'Discount Val'),
                          onChanged: (_) => updateFinal(setModalState),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: finalPriceCtrl,
                          readOnly: true,
                          decoration: const InputDecoration(
                              labelText: 'Proposed Final Price (₹) *',
                              helperText: 'Calculated selling price'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: moqCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                              labelText: 'Proposed MOQ *'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: pricingUnit,
                    decoration:
                        const InputDecoration(labelText: 'Unit of Measure *'),
                    items: [
                      const DropdownMenuItem(
                          value: 'piece', child: Text('piece (Per item)')),
                      const DropdownMenuItem(
                          value: 'ton', child: Text('ton (Metric ton)')),
                      const DropdownMenuItem(
                          value: 'bag', child: Text('bag (50kg bag)')),
                      const DropdownMenuItem(
                          value: 'kg', child: Text('kg (Kilograms)')),
                      const DropdownMenuItem(
                          value: 'box', child: Text('box (Box)')),
                      const DropdownMenuItem(
                          value: 'truck_load',
                          child: Text('load (Full truck)')),
                      const DropdownMenuItem(
                          value: 'sq_ft', child: Text('sq_ft (Square feet)')),
                      const DropdownMenuItem(
                          value: 'hour', child: Text('hour (Per hour)')),
                      if (!const {
                        'piece',
                        'ton',
                        'bag',
                        'kg',
                        'box',
                        'truck_load',
                        'sq_ft',
                        'hour'
                      }.contains(pricingUnit))
                        DropdownMenuItem(
                            value: pricingUnit, child: Text(pricingUnit)),
                    ],
                    onChanged: (val) {
                      if (val != null) setModalState(() => pricingUnit = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Reason for Price Update (Optional)',
                      hintText:
                          'e.g. Raw material cost fluctuations, seasonal price decrease',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen),
              onPressed: () async {
                final finP = double.tryParse(finalPriceCtrl.text.trim());
                if (finP == null || finP <= 0) return;
                try {
                  await _api.submitListingUpdateRequest(listingId, {
                    'regular_price':
                        double.tryParse(regPriceCtrl.text.trim()) ?? finP,
                    'discount_type': discountType,
                    'discount_value':
                        double.tryParse(discountValCtrl.text.trim()) ?? 0.0,
                    'final_price': finP,
                    'pricing_unit': pricingUnit,
                    'min_order_quantity':
                        double.tryParse(moqCtrl.text.trim()) ?? 1.0,
                    'notes': notesCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx)
                        .showSnackBar(SnackBar(content: Text('Failed: $e')));
                  }
                }
              },
              child: const Text('Submit Update Request',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );

    if (updated == true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text('Price update request submitted to Admin for review!'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      }
      _loadData();
    }
  }

  Future<void> _openVendorCategoryManager() async {
    final approvedList =
        widget.service != null ? [widget.service!] : _availableServices;
    if (approvedList.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'You need an approved Main Service before creating custom category groups.'),
          backgroundColor: AppTheme.warningAmber,
        ),
      );
      return;
    }
    String? createInCategoryId;
    await showDialog(
      context: context,
      builder: (_) => VendorCategoryManagerDialog(
        apiClient: _api,
        approvedMainServices: approvedList,
        lockedMainService: widget.service,
        listings: _listings,
        onAddListingInCategory: (cat) => createInCategoryId = cat.id,
      ),
    );
    await _loadData();
    if (createInCategoryId != null && mounted) {
      await _openCreateListingScreen(
        initialVendorCategoryId: createInCategoryId,
      );
    }
  }

  String? _rootServiceIdForListing(Map<String, dynamic> listing) {
    final lCatId = listing['category_id']?.toString() ?? '';
    if (widget.service != null && widget.service!['id'] != null) {
      return widget.service!['id'].toString();
    }
    for (final ms in _availableServices) {
      final msId = ms['id']?.toString() ?? '';
      if (msId == lCatId || _isChildCategory(lCatId, ms)) {
        return msId;
      }
    }
    return null;
  }

  Future<void> _showAssignVendorCategoryDialog(
      Map<String, dynamic> listing) async {
    final listingId = listing['id']?.toString() ?? '';
    final rootServiceId = _rootServiceIdForListing(listing);
    String? selectedId = listing['vendor_category_id']?.toString();
    final options = buildVendorCategoryOptions(
      _vendorCategories,
      mainServiceId: rootServiceId,
    ).where((o) => o.isActive || o.id == selectedId).toList();
    if (selectedId != null && options.every((o) => o.id != selectedId)) {
      selectedId = null;
    }
    bool saving = false;
    String? dialogError;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: Text('Assign Group: ${listing['title']}'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (dialogError != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: AppTheme.white,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(dialogError!,
                        style: const TextStyle(
                            color: AppTheme.black, fontSize: 12)),
                  ),
                ],
                DropdownButtonFormField<String?>(
                  initialValue: selectedId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Vendor Category Group',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Ungrouped (Show directly)'),
                    ),
                    ...options.map((opt) => DropdownMenuItem<String?>(
                          value: opt.id,
                          child:
                              Text(opt.path, overflow: TextOverflow.ellipsis),
                        )),
                  ],
                  onChanged: saving
                      ? null
                      : (v) => setModalState(() => selectedId = v),
                ),
                if (options.isEmpty) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'No custom groups created for this Main Service yet. Open "My Categories" to create groups first.',
                    style:
                        TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
              ),
              onPressed: saving
                  ? null
                  : () async {
                      setModalState(() {
                        saving = true;
                        dialogError = null;
                      });
                      try {
                        await _api.assignListingVendorCategory(
                            listingId, selectedId);
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (e) {
                        setModalState(() {
                          saving = false;
                          dialogError =
                              e.toString().replaceAll('Exception: ', '');
                        });
                      }
                    },
              child: Text(saving ? 'Saving...' : 'Save Group'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      await _loadData();
    }
  }

  List<dynamic> get _filteredListings {
    Set<String>? allowedGroupIds;
    if (_vendorCategoryFilter != null &&
        _vendorCategoryFilter != '__ungrouped__') {
      allowedGroupIds = collectVendorCategorySubtreeIds(
          _vendorCategories, _vendorCategoryFilter!);
    }

    return _listings.where((item) {
      if (item is! Map) return false;
      if (_statusFilter != 'all') {
        final st = item['approval_status']?.toString() ?? 'pending';
        if (_statusFilter == 'needs_action') {
          if (st != 'changes_requested' && st != 'rejected') return false;
        } else if (st != _statusFilter) {
          return false;
        }
      }
      if (_vendorCategoryFilter == '__ungrouped__') {
        final vcid = item['vendor_category_id']?.toString() ?? '';
        if (vcid.isNotEmpty) return false;
      } else if (allowedGroupIds != null) {
        final vcid = item['vendor_category_id']?.toString() ?? '';
        if (!allowedGroupIds.contains(vcid)) return false;
      }
      return true;
    }).toList();
  }

  int _countForStatus(String filter) {
    if (filter == 'all') return _listings.length;
    return _listings.where((item) {
      if (item is! Map) return false;
      final st = item['approval_status']?.toString() ?? 'pending';
      if (filter == 'needs_action') {
        return st == 'changes_requested' || st == 'rejected';
      }
      return st == filter;
    }).length;
  }

  @override
  Widget build(BuildContext context) {
    final serviceName = widget.service != null
        ? (widget.service!['name']?.toString() ?? 'Category')
        : 'All Categories';
    final isServiceInactive =
        widget.service != null && widget.service!['is_active'] == false;
    final visibleListings = _filteredListings;

    final bodyContent = RefreshIndicator(
      color: AppTheme.primaryGreen,
      onRefresh: () => _loadData(silent: true),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ResponsiveContainer(
          maxWidth: 1200,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Compact Responsive Header Card
              LayoutBuilder(
                builder: (context, constraints) {
                  final isCompactHeader = constraints.maxWidth < 600;
                  final titleBlock = Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryGreenLight,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.inventory_2_outlined,
                            color: AppTheme.primaryGreen, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'My Products & Services',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              isServiceInactive
                                  ? 'Category Inactive (Disabled by Admin)'
                                  : serviceName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: isServiceInactive
                                    ? AppTheme.black
                                    : AppTheme.textSecondary,
                                fontWeight: isServiceInactive
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );

                  final actionButtons = Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.infoBlue,
                          side: const BorderSide(color: AppTheme.infoBorder),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 7),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.lightbulb_outline_rounded,
                            size: 15),
                        label: const Text('My Proposals',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600)),
                        onPressed: _showMyProposalsDialog,
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.primaryGreenDark,
                          side: const BorderSide(color: AppTheme.primaryGreen),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 7),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.folder_outlined, size: 15),
                        label: const Text('My Folders',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600)),
                        onPressed: _openVendorCategoryManager,
                      ),
                      if (_listings.isNotEmpty)
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: isServiceInactive
                                ? AppTheme.black
                                : AppTheme.primaryGreen,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 7),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.add, size: 15),
                          label: const Text('Add Item',
                              style: TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w700)),
                          onPressed: isServiceInactive
                              ? () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Cannot add items: This category is currently inactive on the platform.'),
                                      backgroundColor: AppTheme.warningAmber,
                                    ),
                                  );
                                }
                              : _showCreateVendorListingDialog,
                        ),
                    ],
                  );

                  return Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceWhite,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.borderSubtle),
                    ),
                    child: isCompactHeader
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              titleBlock,
                              const SizedBox(height: 10),
                              actionButtons,
                            ],
                          )
                        : Row(
                            children: [
                              Expanded(child: titleBlock),
                              const SizedBox(width: 12),
                              actionButtons,
                            ],
                          ),
                  );
                },
              ),
              const SizedBox(height: 10),

              // Compact Status Filter Pills (hidden when vendor has 0 items)
              if (_listings.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tab in const [
                      {'key': 'all', 'label': 'All'},
                      {'key': 'approved', 'label': 'Live'},
                      {'key': 'pending', 'label': 'Waiting Approval'},
                      {'key': 'needs_action', 'label': 'Needs Changes'},
                      {'key': 'draft', 'label': 'Drafts'},
                    ])
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                        label: Text(
                          '${tab['label']} (${_countForStatus(tab['key']!)})',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: _statusFilter == tab['key']
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: _statusFilter == tab['key']
                                ? AppTheme.white
                                : AppTheme.black,
                          ),
                        ),
                        selected: _statusFilter == tab['key'],
                        selectedColor: AppTheme.black,
                        checkmarkColor: AppTheme.white,
                        backgroundColor: AppTheme.white,
                        side: const BorderSide(color: AppTheme.black),
                        onSelected: (_) =>
                            setState(() => _statusFilter = tab['key']!),
                      ),
                  ],
                ),
              // Vendor Store Folder Filter Bar
              if (_listings.isNotEmpty && _vendorCategories.isNotEmpty) ...[
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                        label: Text('All Folders',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: _vendorCategoryFilter == null
                                  ? AppTheme.white
                                  : AppTheme.black,
                            )),
                        selected: _vendorCategoryFilter == null,
                        selectedColor: AppTheme.black,
                        checkmarkColor: AppTheme.white,
                        backgroundColor: AppTheme.white,
                        side: const BorderSide(color: AppTheme.black),
                        onSelected: (_) =>
                            setState(() => _vendorCategoryFilter = null),
                      ),
                      const SizedBox(width: 6),
                      ...buildVendorCategoryOptions(_vendorCategories).map(
                        (opt) => Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            labelPadding:
                                const EdgeInsets.symmetric(horizontal: 4),
                            label: Text(
                                opt.isActive
                                    ? opt.path
                                    : '${opt.path} (Archived)',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: _vendorCategoryFilter == opt.id
                                      ? AppTheme.white
                                      : AppTheme.black,
                                )),
                            selected: _vendorCategoryFilter == opt.id,
                            selectedColor: AppTheme.black,
                            checkmarkColor: AppTheme.white,
                            backgroundColor: AppTheme.white,
                            side: const BorderSide(color: AppTheme.black),
                            onSelected: (_) => setState(() =>
                                _vendorCategoryFilter =
                                    _vendorCategoryFilter == opt.id
                                        ? null
                                        : opt.id),
                          ),
                        ),
                      ),
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                        label: Text('No Folder',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: _vendorCategoryFilter == '__ungrouped__'
                                  ? AppTheme.white
                                  : AppTheme.black,
                            )),
                        selected: _vendorCategoryFilter == '__ungrouped__',
                        selectedColor: AppTheme.black,
                        checkmarkColor: AppTheme.white,
                        backgroundColor: AppTheme.white,
                        side: const BorderSide(color: AppTheme.black),
                        onSelected: (_) => setState(() =>
                            _vendorCategoryFilter =
                                _vendorCategoryFilter == '__ungrouped__'
                                    ? null
                                    : '__ungrouped__'),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),

              if (_isLoading)
                const Center(
                    child: Padding(
                        padding: EdgeInsets.all(32),
                        child: CircularProgressIndicator(
                            color: AppTheme.primaryGreen)))
              else if (_error != null)
                Center(
                    child: Text('Error: $_error',
                        style: const TextStyle(color: AppTheme.black)))
              else if (visibleListings.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(40),
                  decoration: BoxDecoration(
                    color: AppTheme.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.black),
                  ),
                  child: Column(
                    children: [
                      const Icon(Icons.inventory_2_outlined,
                          size: 48, color: AppTheme.black),
                      const SizedBox(height: 12),
                      Text(
                        _listings.isEmpty
                            ? 'No products or services yet'
                            : 'No items match this filter',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _listings.isEmpty
                            ? 'Add your first product or service to start receiving customer orders.'
                            : 'Switch filter tabs above or add a new item.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: AppTheme.black, fontSize: 13),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isServiceInactive
                              ? AppTheme.white
                              : AppTheme.black,
                          foregroundColor: isServiceInactive
                              ? AppTheme.black
                              : AppTheme.white,
                          side: const BorderSide(color: AppTheme.black),
                        ),
                        icon: Icon(Icons.add,
                            color: isServiceInactive
                                ? AppTheme.black
                                : AppTheme.white),
                        label: Text(
                            _listings.isEmpty ? 'Add First Item' : 'Add Item',
                            style: TextStyle(
                                color: isServiceInactive
                                    ? AppTheme.black
                                    : AppTheme.white)),
                        onPressed: isServiceInactive
                            ? () {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                        'Cannot add items: This category is currently inactive on the platform.'),
                                    backgroundColor: AppTheme.warningAmber,
                                  ),
                                );
                              }
                            : _showCreateVendorListingDialog,
                      ),
                    ],
                  ),
                )
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    final cols = constraints.maxWidth >= 720 ? 2 : 1;
                    if (cols == 1) {
                      return ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: visibleListings.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (ctx, i) => _buildCompactListingCard(
                          visibleListings[i] as Map<String, dynamic>,
                        ),
                      );
                    }

                    final rows = <Widget>[];
                    for (var i = 0; i < visibleListings.length; i += cols) {
                      final rowItems = visibleListings
                          .skip(i)
                          .take(cols)
                          .cast<Map<String, dynamic>>()
                          .toList();
                      rows.add(
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var j = 0; j < cols; j++) ...[
                              if (j > 0) const SizedBox(width: 10),
                              Expanded(
                                child: j < rowItems.length
                                    ? _buildCompactListingCard(rowItems[j])
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ],
                        ),
                      );
                      if (i + cols < visibleListings.length) {
                        rows.add(const SizedBox(height: 10));
                      }
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: rows,
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );

    if (widget.isEmbedded) {
      return bodyContent;
    }

    final isWideAppBar = MediaQuery.sizeOf(context).width >= 600;
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppTheme.surfaceWhite,
        foregroundColor: AppTheme.textPrimary,
        elevation: 0,
        title: Text(
          widget.service != null
              ? 'Catalog & Pricing: $serviceName'
              : 'My Products & Services',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
        ),
        actions: [
          if (isWideAppBar) ...[
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.primaryGreenDark,
                side: const BorderSide(color: AppTheme.primaryGreen),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              ),
              icon: const Icon(Icons.receipt_long, size: 15),
              label: const Text('Orders Received',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const VendorOrdersScreen(),
                  ),
                );
              },
            ),
            const SizedBox(width: 8),
          ] else ...[
            IconButton(
              tooltip: 'Orders Received',
              icon: const Icon(Icons.receipt_long_outlined,
                  color: AppTheme.primaryGreenDark),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const VendorOrdersScreen(),
                  ),
                );
              },
            ),
          ],
        ],
      ),
      body: bodyContent,
    );
  }

  Widget _buildCompactListingCard(Map<String, dynamic> item) {
    final itemId = item['id']?.toString() ?? '';
    final pendingUpdate = _updateRequests.firstWhere(
      (u) =>
          u is Map &&
          u['listing_id']?.toString() == itemId &&
          u['status'] == 'pending',
      orElse: () => null,
    );

    final title = item['title']?.toString() ?? 'Listing';
    final unit = item['pricing_unit']?.toString() ?? 'piece';
    final finP = (item['final_price'] as num?)?.toDouble() ??
        (item['unit_price'] as num?)?.toDouble() ??
        0.0;
    final regP = (item['regular_price'] as num?)?.toDouble();
    final moq = item['min_order_quantity'] ?? 1;
    final approval = item['approval_status']?.toString() ?? 'pending';
    final lType = item['listing_type']?.toString() ?? 'direct_order';
    final isProduct = lType == 'direct_order' ||
        lType == 'product_only' ||
        lType == 'product_installation';
    final isRental = lType == 'rental';
    final isEnquiry = lType == 'direct_enquiry' || lType == 'custom_quote';
    final isBookableOrHybrid = lType == 'appointment_booking' ||
        lType == 'bookable_service' ||
        lType == 'hybrid';
    final rules =
        item['service_rules'] is Map ? (item['service_rules'] as Map) : {};
    final catName = item['category_name']?.toString() ?? '';
    final vendorGroupPath =
        (item['vendor_category_path'] ?? item['vendor_category_name'])
                ?.toString()
                .trim() ??
            '';
    final desc = item['description']?.toString().trim() ?? '';
    final stock = item['available_stock'];
    final hasTrans = item['has_transportation'] == true;
    final transFee = item['transportation_fee'];
    final images = item['images'] is List ? (item['images'] as List) : const [];

    Color statusBg = AppTheme.warningBg;
    Color statusFg = AppTheme.warningAmber;
    Color statusBorder = AppTheme.warningBorder;
    if (approval == 'approved') {
      statusBg = AppTheme.successBg;
      statusFg = AppTheme.successGreen;
      statusBorder = AppTheme.successBorder;
    } else if (approval == 'rejected' || approval == 'changes_requested') {
      statusBg = AppTheme.errorBg;
      statusFg = AppTheme.errorRed;
      statusBorder = AppTheme.errorBorder;
    } else if (approval == 'draft') {
      statusBg = AppTheme.purpleBg;
      statusFg = AppTheme.purpleAccent;
      statusBorder = AppTheme.borderSubtle;
    }

    final typeLabel =
        isProduct ? 'Product' : (isEnquiry ? 'Enquiry' : 'Bookable');
    final typeIcon = isProduct
        ? Icons.inventory_2_outlined
        : (isEnquiry ? Icons.chat_outlined : Icons.calendar_today_outlined);

    // Compact 48x48 thumbnail (or crisp icon placeholder when no photos)
    final Widget thumbnail;
    if (images.isNotEmpty) {
      thumbnail = Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.network(
              images.first.toString(),
              width: 48,
              height: 48,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppTheme.backgroundLight,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Icon(typeIcon, size: 20, color: AppTheme.textMuted),
              ),
            ),
          ),
          if (images.length > 1)
            Positioned(
              right: 2,
              bottom: 2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: AppTheme.black,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '+${images.length - 1}',
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      );
    } else {
      thumbnail = Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: AppTheme.surfaceMuted,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.borderSubtle),
        ),
        child: Icon(typeIcon, size: 20, color: AppTheme.textSecondary),
      );
    }

    final metaParts = <String>[];
    if (isProduct || isRental) {
      final tMode = item['stock_tracking_mode']?.toString() ?? 'tracked';
      final reserved = (item['reserved_stock'] as num?)?.toDouble() ?? 0;
      metaParts.add('MOQ: $moq');
      if (tMode == 'unlimited') {
        metaParts.add('Stock: Unlimited');
      } else if (stock == null) {
        metaParts.add('Stock: Not Set');
      } else {
        metaParts.add(reserved > 0
            ? 'Stock: $stock (Res: ${reserved.toStringAsFixed(0)})'
            : 'Stock: $stock');
      }
      if (hasTrans) metaParts.add('Delivery: ₹${transFee ?? 0}');
    } else if (isEnquiry) {
      if (rules['service_area']?.toString().trim().isNotEmpty == true) {
        metaParts.add('Area: ${rules['service_area']}');
      }
    } else {
      metaParts.add('${rules['duration_minutes'] ?? 60} mins');
      if (rules['service_radius_km'] != null) {
        metaParts.add('${rules['service_radius_km']} km');
      }
      if (rules['available_days'] is List &&
          (rules['available_days'] as List).isNotEmpty) {
        metaParts.add(
          (rules['available_days'] as List)
              .take(6)
              .map((d) => d
                  .toString()
                  .substring(
                      0, d.toString().length >= 3 ? 3 : d.toString().length)
                  .toUpperCase())
              .join(','),
        );
      }
    }

    Widget compactAction({
      required IconData icon,
      required String label,
      required VoidCallback onPressed,
      Color color = AppTheme.textPrimary,
      bool bold = false,
    }) {
      return TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: color,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        icon: Icon(icon, size: 14, color: color),
        label: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
            color: color,
          ),
        ),
        onPressed: onPressed,
      );
    }

    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Main Compact Row: Thumbnail + Info + Status
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              thumbnail,
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: statusBorder),
                          ),
                          child: Text(
                            approval.toUpperCase(),
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: statusFg,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),

                    // Price + Key Meta inline
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (isEnquiry &&
                            rules['pricing_method'] == 'quotation_required')
                          const Text(
                            'Quote on Request',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                              color: AppTheme.primaryGreenDark,
                            ),
                          )
                        else
                          Text(
                            '₹${finP.toStringAsFixed(finP.truncateToDouble() == finP ? 0 : 2)} / $unit',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                              color: AppTheme.primaryGreenDark,
                            ),
                          ),
                        if (isProduct && regP != null && regP > finP)
                          Text(
                            '₹${regP.toStringAsFixed(0)}',
                            style: const TextStyle(
                              decoration: TextDecoration.lineThrough,
                              color: AppTheme.textMuted,
                              fontSize: 11,
                            ),
                          ),
                        if (metaParts.isNotEmpty)
                          Text(
                            '• ${metaParts.join(' • ')}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                      ],
                    ),
                    if (vendorGroupPath.isNotEmpty ||
                        (catName.isNotEmpty &&
                            catName.toLowerCase() !=
                                (item['title']?.toString().trim() ?? '')
                                    .toLowerCase())) ...[
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 5,
                        runSpacing: 4,
                        children: [
                          if (catName.isNotEmpty &&
                              catName.toLowerCase() !=
                                  (item['title']?.toString().trim() ?? '')
                                      .toLowerCase())
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.backgroundLight,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                catName,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ),
                          if (vendorGroupPath.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryGreenLight,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: AppTheme.black,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.account_tree_outlined,
                                    size: 10,
                                    color: AppTheme.primaryGreenDark,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    vendorGroupPath,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: AppTheme.primaryGreenDark,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),

          // Admin Review Notes (compact alert when changes_requested / rejected)
          if ((approval == 'changes_requested' || approval == 'rejected') &&
              (item['review_notes']?.toString().trim().isNotEmpty == true)) ...[
            const SizedBox(height: 7),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.errorBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppTheme.errorBorder),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    approval == 'rejected'
                        ? Icons.error_outline
                        : Icons.edit_note,
                    size: 14,
                    color: AppTheme.black,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Admin Review Notes: ${item['review_notes']}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.black,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Pending Price Update Banner (compact)
          if (pendingUpdate != null) ...[
            const SizedBox(height: 7),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: AppTheme.errorBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppTheme.errorBorder),
              ),
              child: Row(
                children: [
                  const Icon(Icons.update, color: AppTheme.black, size: 14),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Price Update Pending: ₹${pendingUpdate['proposed_values']?['final_price'] ?? pendingUpdate['proposed_values']?['unit_price']} / ${pendingUpdate['proposed_values']?['pricing_unit'] ?? unit}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.black,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Compact Action Bar (primary actions visible, secondary actions in More menu)
          const Divider(height: 14, color: AppTheme.borderSubtle),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (approval == 'draft' ||
                        approval == 'rejected' ||
                        approval == 'changes_requested')
                      compactAction(
                        icon: Icons.edit_outlined,
                        label: approval == 'draft'
                            ? 'Continue Draft'
                            : 'Edit & Resubmit',
                        color: AppTheme.warningAmber,
                        bold: true,
                        onPressed: () =>
                            _openCreateListingScreen(existingListing: item),
                      ),
                    compactAction(
                      icon: Icons.edit_note_rounded,
                      label: 'Edit',
                      color: AppTheme.infoBlue,
                      onPressed: () => _showDirectEditListingDialog(item),
                    ),
                    if (!isEnquiry)
                      compactAction(
                        icon: Icons.inventory_2_outlined,
                        label: 'Stock',
                        color: AppTheme.primaryGreenDark,
                        onPressed: () => _showQuickStockDialog(item),
                      ),
                    compactAction(
                      icon: Icons.currency_rupee_rounded,
                      label: 'Price',
                      color: AppTheme.successGreen,
                      onPressed: () => _showPriceUpdateDialog(item),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'More actions',
                padding: EdgeInsets.zero,
                icon: const Icon(
                  Icons.more_vert_rounded,
                  size: 18,
                  color: AppTheme.textSecondary,
                ),
                onSelected: (action) async {
                  switch (action) {
                    case 'ledger':
                      _showStockLedgerSheet(item);
                      break;
                    case 'images':
                      _showManageListingImagesDialog(item);
                      break;
                    case 'assign_group':
                      _showAssignVendorCategoryDialog(item);
                      break;
                    case 'components':
                      final catId = item['category_id']?.toString() ??
                          (widget.service?['id']?.toString() ?? '');
                      final saved = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => ListingComponentEditorDialog(
                          listing: item,
                          serviceId: catId,
                        ),
                      );
                      if (saved == true && mounted) {
                        await _loadData(silent: true);
                        DataSyncService.instance.invalidate(const [
                          SyncTopic.vendorListings,
                          SyncTopic.vendorOverview,
                          SyncTopic.catalog,
                        ]);
                      }
                      break;
                    case 'form':
                      if (widget.service != null) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DynamicFormScreen(
                              service: widget.service!,
                              existingApplication: widget.application,
                              onSubmitted: _loadData,
                            ),
                          ),
                        );
                      }
                      break;
                    case 'delete':
                      _confirmDeleteListing(item);
                      break;
                  }
                },
                itemBuilder: (_) => [
                  if (!isEnquiry)
                    const PopupMenuItem(
                      value: 'ledger',
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.history_rounded,
                              size: 16, color: AppTheme.textSecondary),
                          SizedBox(width: 8),
                          Flexible(
                            child: Text('Stock History',
                                overflow: TextOverflow.ellipsis),
                          ),
                        ],
                      ),
                    ),
                  const PopupMenuItem(
                    value: 'images',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.photo_library_outlined,
                            size: 16, color: AppTheme.tealAccent),
                        SizedBox(width: 8),
                        Flexible(
                          child: Text('Manage Images',
                              overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'assign_group',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.account_tree_outlined,
                            size: 16, color: AppTheme.purpleAccent),
                        SizedBox(width: 8),
                        Flexible(
                          child: Text('Assign Group',
                              overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                  ),
                  if (isBookableOrHybrid)
                    const PopupMenuItem(
                      value: 'components',
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.extension_outlined,
                              size: 16, color: AppTheme.infoBlue),
                          SizedBox(width: 8),
                          Flexible(
                            child: Text('Service Components',
                                overflow: TextOverflow.ellipsis),
                          ),
                        ],
                      ),
                    ),
                  if (widget.service != null)
                    const PopupMenuItem(
                      value: 'form',
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.description_outlined,
                              size: 16, color: AppTheme.textSecondary),
                          SizedBox(width: 8),
                          Flexible(
                            child: Text('Verification Form',
                                overflow: TextOverflow.ellipsis),
                          ),
                        ],
                      ),
                    ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.delete_outline_rounded,
                            size: 16, color: AppTheme.errorRed),
                        SizedBox(width: 8),
                        Flexible(
                          child: Text('Delete',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: AppTheme.errorRed)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import '../../../core/api/api_client.dart';
import '../../../core/auth/go_auth_service.dart';
import '../../../core/responsive/responsive_layout.dart';
import '../../../core/sync/data_sync_service.dart';
import '../../../core/theme/app_theme.dart';
import 'widgets/listing_image_uploader.dart';
import 'widgets/listing_live_preview.dart';
import 'widgets/vendor_category_manager_dialog.dart';

class CreateListingScreen extends StatefulWidget {
  final List<Map<String, dynamic>> approvedMainServices;
  final Map<String, dynamic>? lockedMainService;
  final Map<String, dynamic>? existingListing;
  final String? initialVendorCategoryId;
  final ApiClient? apiClient;

  const CreateListingScreen({
    super.key,
    required this.approvedMainServices,
    this.lockedMainService,
    this.existingListing,
    this.initialVendorCategoryId,
    this.apiClient,
  });

  @override
  State<CreateListingScreen> createState() => _CreateListingScreenState();
}

class _CreateListingScreenState extends State<CreateListingScreen> {
  static const Color _navy = AppTheme.textPrimary;
  static const Color _purple = AppTheme.primaryGreen;
  static const Color _purpleLight = AppTheme.primaryGreenLight;

  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  int _currentStep =
      0; // 0: Basic & Type, 1: Type Fields, 2: Components, 3: Review
  bool _isSaving = false;
  bool _isLoadingComponents = false;
  bool _showMobilePreview = false;
  String? _error;

  // Step 1: Basic Info & Catalogue Selection
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final List<String> _images = [];

  Map<String, dynamic>? _selectedMainService;
  Map<String, dynamic>? _selectedSubcategoryNode;
  String? _selectedVendorCategoryId;
  List<Map<String, dynamic>> _vendorCategories = [];
  String _selectedListingType = 'direct_order';

  // Step 2: Type-specific Fields
  final _regularPriceCtrl = TextEditingController();
  String _discountType = 'none';
  final _discountValCtrl = TextEditingController();
  final _unitCtrl = TextEditingController(text: 'piece');
  final _moqCtrl = TextEditingController(text: '1');
  final _maxOrderQtyCtrl = TextEditingController();
  final _stockCtrl = TextEditingController();
  bool _isAvailable = true;

  // Bookable
  final _slotDurationCtrl = TextEditingController(text: '60');
  final _bookingCapacityCtrl = TextEditingController(text: '1');
  final _advanceDaysCtrl = TextEditingController(text: '30');
  final _cancellationHoursCtrl = TextEditingController(text: '12');
  final Set<String> _availableDays = {'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'};
  final Set<String> _availableSlots = {'09:00 - 12:00', '14:00 - 17:00'};

  // Enquiry
  String _enquiryPricingMethod = 'quotation_required';
  final _serviceAreaCtrl = TextEditingController();
  final _customerInfoReqCtrl = TextEditingController();

  // Rental
  String _rentalDuration = 'day';
  final _securityDepositCtrl = TextEditingController(text: '0');
  final _rentalRulesCtrl = TextEditingController();

  // Step 3: Admin-mapped Service Components
  List<Map<String, dynamic>> _permittedComponents = [];
  final Map<String, Map<String, dynamic>> _componentState = {};

  @override
  void initState() {
    super.initState();
    _initSelections();
    _loadVendorCategories();
  }

  Future<void> _loadVendorCategories() async {
    try {
      final raw = await _api.listVendorCategories();
      if (!mounted) return;
      if (raw is List) {
        final loaded = raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();

        String? nextSelectedVc = _selectedVendorCategoryId;
        Map<String, dynamic>? nextMainService = _selectedMainService;
        Map<String, dynamic>? nextSubNode = _selectedSubcategoryNode;
        String nextListingType = _selectedListingType;
        String? reloadComponentsForCatId;

        if (nextSelectedVc != null && nextSelectedVc.isNotEmpty) {
          final matched = loaded
              .where((c) => c['id']?.toString() == nextSelectedVc)
              .firstOrNull;
          if (matched == null) {
            // Category does not belong to the logged-in vendor or no longer exists.
            nextSelectedVc = null;
          } else {
            final vcMainId = matched['main_service_id']?.toString() ?? '';
            if (widget.lockedMainService != null) {
              if (vcMainId != widget.lockedMainService!['id']?.toString()) {
                nextSelectedVc = null;
              }
            } else if (widget.existingListing == null && vcMainId.isNotEmpty) {
              final approvedMatch = widget.approvedMainServices
                  .where((m) => m['id']?.toString() == vcMainId)
                  .firstOrNull;
              if (approvedMatch == null) {
                nextSelectedVc = null;
              } else if (approvedMatch['id']?.toString() !=
                  _selectedMainService?['id']?.toString()) {
                nextMainService = approvedMatch;
                final leaves = _collectEligibleNodes(approvedMatch);
                nextSubNode = leaves.isNotEmpty ? leaves.first : null;
                if (nextSubNode != null) {
                  final allowed = _permittedTypesForNode(nextSubNode);
                  if (allowed.isNotEmpty) {
                    nextListingType = allowed.first;
                  }
                  reloadComponentsForCatId = nextSubNode['id']?.toString();
                }
              }
            }
          }
        }

        setState(() {
          _vendorCategories = loaded;
          _selectedVendorCategoryId = nextSelectedVc;
          _selectedMainService = nextMainService;
          _selectedSubcategoryNode = nextSubNode;
          _selectedListingType = nextListingType;
        });

        if (reloadComponentsForCatId != null &&
            reloadComponentsForCatId.isNotEmpty) {
          _loadPermittedComponents(reloadComponentsForCatId,
              showSpinner: false);
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _regularPriceCtrl.dispose();
    _discountValCtrl.dispose();
    _unitCtrl.dispose();
    _moqCtrl.dispose();
    _maxOrderQtyCtrl.dispose();
    _stockCtrl.dispose();
    _slotDurationCtrl.dispose();
    _bookingCapacityCtrl.dispose();
    _advanceDaysCtrl.dispose();
    _cancellationHoursCtrl.dispose();
    _serviceAreaCtrl.dispose();
    _customerInfoReqCtrl.dispose();
    _securityDepositCtrl.dispose();
    _rentalRulesCtrl.dispose();
    for (final st in _componentState.values) {
      (st['base_fee_ctrl'] as TextEditingController?)?.dispose();
      (st['rate_ctrl'] as TextEditingController?)?.dispose();
      (st['radius_ctrl'] as TextEditingController?)?.dispose();
    }
    super.dispose();
  }

  void _initSelections() {
    final existing = widget.existingListing;
    if (existing != null) {
      _titleCtrl.text = existing['title']?.toString() ?? '';
      _descCtrl.text = existing['description']?.toString() ?? '';
      if (existing['images'] is List) {
        _images.addAll((existing['images'] as List).map((e) => e.toString()));
      }
      final reg = (existing['regular_price'] as num?)?.toDouble() ??
          (existing['unit_price'] as num?)?.toDouble() ??
          0.0;
      if (reg > 0) _regularPriceCtrl.text = reg.toStringAsFixed(2);
      _discountType = existing['discount_type']?.toString() ?? 'none';
      final dv = (existing['discount_value'] as num?)?.toDouble() ?? 0.0;
      if (dv > 0) _discountValCtrl.text = dv.toString();
      _unitCtrl.text = existing['pricing_unit']?.toString() ?? 'piece';
      _moqCtrl.text = (existing['min_order_quantity'] ?? 1).toString();
      if (existing['max_order_quantity'] != null) {
        _maxOrderQtyCtrl.text = existing['max_order_quantity'].toString();
      }
      if (existing['available_stock'] != null) {
        _stockCtrl.text = existing['available_stock'].toString();
      }
      _selectedListingType =
          existing['listing_type']?.toString() ?? 'direct_order';
      final rawVcId = existing['vendor_category_id']?.toString().trim();
      _selectedVendorCategoryId =
          (rawVcId != null && rawVcId.isNotEmpty) ? rawVcId : null;
    } else if (widget.initialVendorCategoryId != null &&
        widget.initialVendorCategoryId!.trim().isNotEmpty) {
      _selectedVendorCategoryId = widget.initialVendorCategoryId!.trim();
    }

    if (widget.lockedMainService != null) {
      _selectedMainService = widget.lockedMainService;
    } else if (widget.approvedMainServices.isNotEmpty) {
      _selectedMainService = widget.approvedMainServices.first;
    }

    if (existing != null && existing['category_id'] != null) {
      final targetId = existing['category_id'].toString();
      for (final ms in widget.approvedMainServices) {
        final found = _findNodeById(ms, targetId);
        if (found != null) {
          _selectedMainService = ms;
          _selectedSubcategoryNode = found;
          break;
        }
      }
    }

    if (_selectedSubcategoryNode == null && _selectedMainService != null) {
      final leaves = _collectEligibleNodes(_selectedMainService!);
      if (leaves.isNotEmpty) {
        _selectedSubcategoryNode = leaves.first;
      }
    }

    if (_selectedSubcategoryNode != null) {
      final allowed = _permittedTypesForNode(_selectedSubcategoryNode!);
      if (allowed.isNotEmpty && !allowed.contains(_selectedListingType)) {
        _selectedListingType = allowed.first;
      }
      final initialCatId = _selectedSubcategoryNode!['id']?.toString() ?? '';
      _loadPermittedComponents(initialCatId, showSpinner: false);
    }
  }

  Map<String, dynamic>? _findNodeById(Map<String, dynamic> root, String id) {
    if (root['id']?.toString() == id) return root;
    if (root['children'] is List) {
      for (final c in root['children'] as List) {
        if (c is Map) {
          final found = _findNodeById(Map<String, dynamic>.from(c), id);
          if (found != null) return found;
        }
      }
    }
    return null;
  }

  List<String> _permittedTypesForNode(Map<String, dynamic> node) {
    final rawList = node['permitted_listing_types'];
    if (rawList is List && rawList.isNotEmpty) {
      return rawList
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    final catType = node['category_type']?.toString().trim() ?? '';
    switch (catType) {
      case 'container':
      case 'category_only':
        return const [];
      case 'bookable_service':
      case 'appointment_booking':
        return const ['appointment_booking'];
      case 'direct_enquiry':
      case 'custom_quote':
        return const ['direct_enquiry'];
      case 'rental':
        return const ['rental'];
      case 'product_installation':
        return const ['product_installation'];
      case 'hybrid':
        return const [
          'product_installation',
          'direct_order',
          'appointment_booking'
        ];
      case 'direct_order':
      case 'product_category':
        return const ['direct_order'];
      default:
        return const [];
    }
  }

  List<Map<String, dynamic>> _collectEligibleNodes(Map<String, dynamic> root,
      {String? prefix}) {
    final List<Map<String, dynamic>> out = [];
    void walk(Map<String, dynamic> node, String? parentPath) {
      if (node['is_active'] == false) return;
      final name = node['name']?.toString() ?? 'Service';
      final path = parentPath != null ? '$parentPath › $name' : name;
      final catType = node['category_type']?.toString().trim() ?? '';
      final isContainer = catType == 'container' || catType == 'category_only';
      final permitted = _permittedTypesForNode(node);
      if (!isContainer &&
          (node['allow_listings'] == true || permitted.isNotEmpty)) {
        final copy = Map<String, dynamic>.from(node);
        copy['display_path'] = path;
        out.add(copy);
      }
      if (node['children'] is List) {
        for (final c in node['children'] as List) {
          if (c is Map) walk(Map<String, dynamic>.from(c), path);
        }
      }
    }

    walk(root, prefix);
    return out;
  }

  Future<void> _loadPermittedComponents(String categoryId,
      {bool showSpinner = true}) async {
    if (categoryId.isEmpty) return;
    if (showSpinner && mounted) {
      setState(() => _isLoadingComponents = true);
    }
    try {
      final res = await _api.listPermittedComponentsForService(categoryId);
      var items = (res is Map && res['items'] is List)
          ? List<Map<String, dynamic>>.from(
              (res['items'] as List)
                  .map((e) => Map<String, dynamic>.from(e as Map)),
            )
          : <Map<String, dynamic>>[];

      // Respect subcategory-level Admin component selection in booking_rules['service_components'] if configured
      final rules = _selectedSubcategoryNode?['booking_rules'];
      if (rules is Map &&
          rules['service_components'] is List &&
          (rules['service_components'] as List).isNotEmpty) {
        final enabledIds = <String>{};
        for (final sc in (rules['service_components'] as List)) {
          if (sc is Map &&
              sc['is_enabled'] != false &&
              sc['component_id'] != null) {
            enabledIds.add(sc['component_id'].toString());
          }
        }
        items = items.where((m) {
          final comp = m['component'] is Map ? m['component'] as Map : {};
          final cid =
              comp['id']?.toString() ?? m['component_id']?.toString() ?? '';
          return enabledIds.contains(cid);
        }).toList();
      }

      if (!mounted) return;
      _componentState.clear();
      for (final m in items) {
        final comp = (m['component'] is Map)
            ? Map<String, dynamic>.from(m['component'] as Map)
            : <String, dynamic>{};
        final compId =
            comp['id']?.toString() ?? m['component_id']?.toString() ?? '';
        if (compId.isEmpty) continue;

        final isMandatory = m['is_mandatory'] == true;
        final allowInc = m['allow_vendor_inclusion'] != false;
        final allowOpt = m['allow_vendor_optional'] != false;
        final allowCust = m['allow_customer_arranged'] != false;
        final allowExcl = m['allow_exclusion'] != false && !isMandatory;

        // Default: mandatory -> INCLUDED_IN_BASE; otherwise if vendor doesn't add it,
        // default to CUSTOMER_ARRANGED (customer fills Admin form during booking) or NOT_OFFERED.
        String defaultMode = 'NOT_OFFERED';
        if (isMandatory && allowInc) {
          defaultMode = 'INCLUDED_IN_BASE';
        } else if (allowCust) {
          defaultMode = 'CUSTOMER_ARRANGED';
        } else if (allowExcl) {
          defaultMode = 'NOT_OFFERED';
        } else if (allowOpt) {
          defaultMode = 'OPTIONAL_ADDON';
        } else if (allowInc) {
          defaultMode = 'INCLUDED_IN_BASE';
        }

        final fixedPrice = (m['admin_fixed_price'] as num?)?.toDouble() ?? 0.0;
        _componentState[compId] = {
          'mapping': m,
          'component': comp,
          'offering_mode': defaultMode,
          'base_fee_ctrl': TextEditingController(
              text: fixedPrice > 0 ? fixedPrice.toStringAsFixed(2) : '0'),
          'rate_ctrl': TextEditingController(text: '0'),
          'radius_ctrl': TextEditingController(text: '25'),
        };
      }

      setState(() {
        _permittedComponents = items;
        _isLoadingComponents = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _permittedComponents = [];
          _isLoadingComponents = false;
        });
      }
    }
  }

  Map<String, dynamic> _typeMeta(String listingType) {
    switch (listingType) {
      case 'appointment_booking':
        return {
          'label': 'Bookable Service',
          'desc': 'Date, time slots & capacity',
          'icon': Icons.calendar_month_outlined,
          'color': AppTheme.primaryGreenDark
        };
      case 'direct_enquiry':
        return {
          'label': 'Enquiry',
          'desc': 'Custom quote & consultation',
          'icon': Icons.request_quote_outlined,
          'color': AppTheme.primaryGreenDark
        };
      case 'rental':
        return {
          'label': 'Rental',
          'desc': 'Hourly, daily or weekly rental',
          'icon': Icons.vpn_key_outlined,
          'color': AppTheme.primaryGreenDark
        };
      case 'product_installation':
        return {
          'label': 'Product + Setup',
          'desc': 'Product with installation',
          'icon': Icons.build_circle_outlined,
          'color': AppTheme.primaryGreenDark
        };
      default:
        return {
          'label': 'Product',
          'desc': 'Direct order with MOQ & stock',
          'icon': Icons.inventory_2_outlined,
          'color': AppTheme.primaryGreenDark
        };
    }
  }

  double get _computedFinalPrice {
    final reg = double.tryParse(_regularPriceCtrl.text.trim()) ?? 0.0;
    final disc = double.tryParse(_discountValCtrl.text.trim()) ?? 0.0;
    if (reg <= 0) return 0.0;
    double fin = reg;
    if (_discountType == 'percentage') {
      fin = reg - (reg * disc / 100.0);
    } else if (_discountType == 'fixed') {
      fin = reg - disc;
    }
    return fin < 0 ? 0.0 : fin;
  }

  List<Map<String, dynamic>> get _previewComponents {
    if (_permittedComponents.isEmpty) return const [];
    final list = <Map<String, dynamic>>[];
    for (final st in _componentState.values) {
      final comp = st['component'] as Map<String, dynamic>;
      final mode = st['offering_mode']?.toString() ?? 'NOT_OFFERED';
      final fee = double.tryParse(
              (st['base_fee_ctrl'] as TextEditingController).text.trim()) ??
          0.0;
      list.add({
        'name': comp['display_name']?.toString() ??
            comp['component_key']?.toString() ??
            'Component',
        'offering_mode': mode,
        'fee': fee,
      });
    }
    return list;
  }

  bool get _hasComponentsStep => _permittedComponents.isNotEmpty;

  Future<void> _submit({required bool asDraft}) async {
    if (_titleCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Please enter a Listing Name.');
      return;
    }
    if (_selectedSubcategoryNode == null) {
      setState(() =>
          _error = 'Please select an Admin-approved Category / Subcategory.');
      return;
    }
    final catId = _selectedSubcategoryNode!['id']?.toString() ?? '';
    final regPrice = double.tryParse(_regularPriceCtrl.text.trim()) ?? 0.0;
    if (!asDraft && _selectedListingType != 'direct_enquiry' && regPrice <= 0) {
      setState(() => _error = 'Please enter a valid price greater than 0.');
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      final serviceRules = <String, dynamic>{
        'is_available': _isAvailable,
      };
      if (_selectedListingType == 'appointment_booking' ||
          _selectedListingType == 'product_installation') {
        serviceRules.addAll({
          'slot_duration_minutes':
              int.tryParse(_slotDurationCtrl.text.trim()) ?? 60,
          'booking_capacity':
              int.tryParse(_bookingCapacityCtrl.text.trim()) ?? 1,
          'max_advance_booking_days':
              int.tryParse(_advanceDaysCtrl.text.trim()) ?? 30,
          'cancellation_lead_hours':
              int.tryParse(_cancellationHoursCtrl.text.trim()) ?? 12,
          'available_days': _availableDays.toList(),
          'available_slots': _availableSlots.toList(),
        });
      } else if (_selectedListingType == 'direct_enquiry') {
        serviceRules.addAll({
          'pricing_method': _enquiryPricingMethod,
          'service_area': _serviceAreaCtrl.text.trim(),
          'customer_requirements': _customerInfoReqCtrl.text.trim(),
        });
      } else if (_selectedListingType == 'rental') {
        serviceRules.addAll({
          'rental_duration': _rentalDuration,
          'security_deposit':
              double.tryParse(_securityDepositCtrl.text.trim()) ?? 0.0,
          'rental_rules': _rentalRulesCtrl.text.trim(),
        });
      }

      final discVal = double.tryParse(_discountValCtrl.text.trim()) ?? 0.0;
      final finalP = _computedFinalPrice;

      final payload = <String, dynamic>{
        'category_id': catId,
        if (_selectedVendorCategoryId != null &&
            _selectedVendorCategoryId!.isNotEmpty)
          'vendor_category_id': _selectedVendorCategoryId
        else if (widget.existingListing != null)
          'clear_vendor_category': true,
        'title': _titleCtrl.text.trim(),
        'description': _descCtrl.text.trim(),
        'listing_type': _selectedListingType,
        'action': asDraft ? 'save_draft' : 'submit',
        'regular_price': regPrice,
        'discount_type': _discountType,
        'discount_value': discVal,
        'final_price': finalP,
        'unit_price': finalP,
        'pricing_unit': _unitCtrl.text.trim().isEmpty
            ? (_selectedListingType == 'rental' ? _rentalDuration : 'piece')
            : _unitCtrl.text.trim(),
        'min_order_quantity': double.tryParse(_moqCtrl.text.trim()) ?? 1.0,
        if (_maxOrderQtyCtrl.text.trim().isNotEmpty)
          'max_order_quantity': double.tryParse(_maxOrderQtyCtrl.text.trim()),
        if (_stockCtrl.text.trim().isNotEmpty)
          'available_stock': double.tryParse(_stockCtrl.text.trim()),
        'images': _images,
        'service_rules': serviceRules,
      };

      String listingId;
      if (widget.existingListing != null) {
        listingId = widget.existingListing!['id']?.toString() ?? '';
        await _api.updateVendorListing(listingId, payload);
      } else {
        final created = await _api.createListing(payload);
        listingId = (created is Map ? created['id']?.toString() : null) ?? '';
      }

      if (listingId.isNotEmpty && _componentState.isNotEmpty) {
        final compPayloads = _componentState.entries.map((e) {
          final st = e.value;
          final mode = st['offering_mode']?.toString() ?? 'NOT_OFFERED';
          final baseFee = double.tryParse(
                  (st['base_fee_ctrl'] as TextEditingController).text.trim()) ??
              0.0;
          final rate = double.tryParse(
                  (st['rate_ctrl'] as TextEditingController).text.trim()) ??
              0.0;
          final radius = double.tryParse(
                  (st['radius_ctrl'] as TextEditingController).text.trim()) ??
              25.0;
          String provMode = 'NOT_APPLICABLE';
          if (mode == 'INCLUDED_IN_BASE' || mode == 'OPTIONAL_ADDON') {
            provMode = 'VENDOR_PROVIDED';
          } else if (mode == 'CUSTOMER_ARRANGED') {
            provMode = 'CUSTOMER_ARRANGED';
          }
          return {
            'component_id': e.key,
            'offering_mode': mode,
            'is_enabled': mode != 'NOT_OFFERED',
            'provision_mode': provMode,
            'pricing_config': {
              'base_fee': mode == 'OPTIONAL_ADDON' ? baseFee : 0.0,
              'per_km_rate': mode == 'OPTIONAL_ADDON' ? rate : 0.0,
            },
            'service_radius_km': radius,
          };
        }).toList();
        await _api.saveListingComponents(listingId, compPayloads);
      }

      if (!mounted) return;
      DataSyncService.instance.invalidate(const [
        SyncTopic.vendorListings,
        SyncTopic.vendorOverview,
        SyncTopic.catalog,
      ]);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            asDraft
                ? 'Listing saved as draft.'
                : 'Listing submitted for Admin approval (Pending Review).',
          ),
          backgroundColor: _purple,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final steps = [
      'Basic Info & Type',
      'Service Details',
      if (_hasComponentsStep) 'Service Components',
      'Review & Submit',
    ];
    if (_currentStep >= steps.length) {
      _currentStep = steps.length - 1;
    }

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppTheme.primaryGreen,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          widget.existingListing != null
              ? 'Edit Listing'
              : 'Create Service Listing',
          style: const TextStyle(
              fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
        ),
        actions: [
          if (MediaQuery.of(context).size.width < 1024)
            TextButton.icon(
              icon: Icon(
                _showMobilePreview
                    ? Icons.edit_outlined
                    : Icons.visibility_outlined,
                color: Colors.white,
                size: 18,
              ),
              label: Text(
                _showMobilePreview ? 'Back to Form' : 'Preview',
                style: const TextStyle(color: Colors.white),
              ),
              onPressed: () =>
                  setState(() => _showMobilePreview = !_showMobilePreview),
            ),
        ],
      ),
      body: ResponsiveBuilder(
        mobile: (ctx, _) => _buildCompactLayout(steps),
        tablet: (ctx, _) => _buildCompactLayout(steps),
        desktop: (ctx, _) => _buildDesktopLayout(steps),
      ),
    );
  }

  Widget _buildDesktopLayout(List<String> steps) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // White & Green Sidebar Stepper
        Container(
          width: 240,
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(right: BorderSide(color: Colors.grey.shade200)),
          ),
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'LISTING SETUP',
                style: TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.1),
              ),
              const SizedBox(height: 16),
              ...List.generate(steps.length, (i) {
                final active = i == _currentStep;
                final done = i < _currentStep;
                return InkWell(
                  onTap: () => setState(() => _currentStep = i),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: active
                          ? _purpleLight.withValues(alpha: 0.6)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: active ? Border.all(color: _purple) : null,
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 11,
                          backgroundColor:
                              active || done ? _purple : Colors.grey.shade300,
                          child: done
                              ? const Icon(Icons.check,
                                  size: 13, color: Colors.white)
                              : Text(
                                  '${i + 1}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: active
                                        ? Colors.white
                                        : AppTheme.textPrimary,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            steps[i],
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight:
                                  active ? FontWeight.bold : FontWeight.w500,
                              color: active
                                  ? AppTheme.primaryGreenDark
                                  : AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
        // Main Form Card + Right Live Preview
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: _buildStepCard(steps)),
                const SizedBox(width: 24),
                Expanded(flex: 2, child: _buildPreviewPanel()),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactLayout(List<String> steps) {
    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Step ${_currentStep + 1} of ${steps.length}: ${steps[_currentStep]}',
                    style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 13),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: (_currentStep + 1) / steps.length,
                backgroundColor: AppTheme.primaryGreenLight,
                color: AppTheme.primaryGreen,
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: _showMobilePreview
                ? _buildPreviewPanel()
                : _buildStepCard(steps),
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewPanel() {
    final meta = _typeMeta(_selectedListingType);
    return ListingLivePreviewPanel(
      title: _titleCtrl.text,
      categoryName: _selectedMainService?['name']?.toString() ?? '',
      subcategoryName: _selectedSubcategoryNode?['display_path']?.toString() ??
          _selectedSubcategoryNode?['name']?.toString() ??
          '',
      serviceTypeLabel: meta['label'] as String,
      serviceTypeColor: meta['color'] as Color,
      description: _descCtrl.text,
      images: _images,
      regularPrice: double.tryParse(_regularPriceCtrl.text.trim()) ?? 0.0,
      discountType: _discountType,
      discountValue: double.tryParse(_discountValCtrl.text.trim()) ?? 0.0,
      finalPrice: _computedFinalPrice,
      pricingUnit:
          _unitCtrl.text.trim().isEmpty ? 'piece' : _unitCtrl.text.trim(),
      isAvailable: _isAvailable,
      configuredComponents: _previewComponents,
    );
  }

  Widget _buildStepCard(List<String> steps) {
    final stepName = steps[_currentStep];
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_error != null)
            Container(
              padding: const EdgeInsets.all(10),
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.red.shade200),
              ),
              child: Text(_error!,
                  style: const TextStyle(color: Colors.red, fontSize: 12.5)),
            ),
          if (stepName == 'Basic Info & Type') _buildStep1BasicAndType(),
          if (stepName == 'Service Details') _buildStep2ServiceDetails(),
          if (stepName == 'Service Components') _buildStep3Components(),
          if (stepName == 'Review & Submit') _buildStep4Review(steps),
          const SizedBox(height: 24),
          const Divider(height: 1),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            children: [
              if (_currentStep > 0)
                OutlinedButton(
                  onPressed:
                      _isSaving ? null : () => setState(() => _currentStep--),
                  child: const Text('Back'),
                )
              else
                const SizedBox.shrink(),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton(
                    onPressed: _isSaving ? null : () => _submit(asDraft: true),
                    child: const Text('Save as Draft'),
                  ),
                  if (_currentStep < steps.length - 1)
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                          backgroundColor: _purple,
                          foregroundColor: Colors.white),
                      onPressed: () => setState(() => _currentStep++),
                      child: const Text('Continue'),
                    )
                  else
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                          backgroundColor: _purple,
                          foregroundColor: Colors.white),
                      onPressed:
                          _isSaving ? null : () => _submit(asDraft: false),
                      child: _isSaving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Text('Submit for Approval'),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStep1BasicAndType() {
    final eligibleNodes = _selectedMainService != null
        ? _collectEligibleNodes(_selectedMainService!)
        : <Map<String, dynamic>>[];
    final permittedTypes = _selectedSubcategoryNode != null
        ? _permittedTypesForNode(_selectedSubcategoryNode!)
        : <String>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Basic Service Information',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        TextField(
          controller: _titleCtrl,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Listing Name *',
            hintText: 'e.g. Home Cleaning Service or Red Bricks Premium',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          initialValue: _selectedMainService?['id']?.toString(),
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Approved Category (Main Service) *',
            border: OutlineInputBorder(),
          ),
          items: widget.approvedMainServices
              .map((ms) => DropdownMenuItem<String>(
                    value: ms['id']?.toString(),
                    child: Text(ms['name']?.toString() ?? 'Service'),
                  ))
              .toList(),
          onChanged: widget.lockedMainService != null
              ? null
              : (val) {
                  if (val == null) return;
                  final match = widget.approvedMainServices
                      .firstWhere((m) => m['id']?.toString() == val);
                  final subLeaves = _collectEligibleNodes(match);
                  setState(() {
                    _selectedMainService = match;
                    _selectedVendorCategoryId = null;
                    _selectedSubcategoryNode =
                        subLeaves.isNotEmpty ? subLeaves.first : null;
                    if (_selectedSubcategoryNode != null) {
                      final allowed =
                          _permittedTypesForNode(_selectedSubcategoryNode!);
                      if (allowed.isNotEmpty) {
                        _selectedListingType = allowed.first;
                      }
                    }
                  });
                  if (_selectedSubcategoryNode != null) {
                    _loadPermittedComponents(
                        _selectedSubcategoryNode!['id']?.toString() ?? '');
                  }
                },
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          initialValue: _selectedSubcategoryNode?['id']?.toString(),
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Subcategory / Service Node *',
            border: OutlineInputBorder(),
          ),
          items: eligibleNodes
              .map((n) => DropdownMenuItem<String>(
                    value: n['id']?.toString(),
                    child: Text(
                      n['display_path']?.toString() ??
                          n['name']?.toString() ??
                          'Node',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ))
              .toList(),
          onChanged: (val) {
            if (val == null) return;
            final match =
                eligibleNodes.firstWhere((n) => n['id']?.toString() == val);
            final allowed = _permittedTypesForNode(match);
            setState(() {
              _selectedSubcategoryNode = match;
              if (allowed.isNotEmpty &&
                  !allowed.contains(_selectedListingType)) {
                _selectedListingType = allowed.first;
              }
            });
            _loadPermittedComponents(val);
          },
        ),
        const SizedBox(height: 14),
        Builder(
          builder: (context) {
            final mainId = _selectedMainService?['id']?.toString() ?? '';
            final groupOptions = buildVendorCategoryOptions(
              _vendorCategories,
              mainServiceId: mainId.isNotEmpty ? mainId : null,
            )
                .where(
                    (o) => o.isActive || o.id == _selectedVendorCategoryId)
                .toList();
            final validSelected = _selectedVendorCategoryId != null &&
                    groupOptions.any((o) => o.id == _selectedVendorCategoryId)
                ? _selectedVendorCategoryId
                : null;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    key: ValueKey('vc_${mainId}_${groupOptions.length}'),
                    initialValue: validSelected,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'My Catalogue Group (Optional)',
                      hintText: 'Organise under your custom category tree',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Direct (No custom group)'),
                      ),
                      ...groupOptions.map((opt) => DropdownMenuItem<String?>(
                            value: opt.id,
                            child: Text(
                              opt.path,
                              overflow: TextOverflow.ellipsis,
                            ),
                          )),
                    ],
                    onChanged: (val) =>
                        setState(() => _selectedVendorCategoryId = val),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 54,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _purple,
                      side: const BorderSide(color: _purple),
                    ),
                    icon: const Icon(Icons.account_tree_outlined, size: 18),
                    label: const Text('Groups'),
                    onPressed: () async {
                      await showDialog(
                        context: context,
                        builder: (_) => VendorCategoryManagerDialog(
                          apiClient: _api,
                          approvedMainServices: widget.approvedMainServices,
                          lockedMainService: _selectedMainService,
                          listings: const [],
                        ),
                      );
                      await _loadVendorCategories();
                    },
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        const Text('Permitted Service Type *',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 4),
        const Text(
          'Only service types permitted by Admin for this category are shown.',
          style: TextStyle(fontSize: 11.5, color: Colors.grey),
        ),
        const SizedBox(height: 8),
        if (permittedTypes.isEmpty)
          const Text('No listing types permitted for this node.',
              style: TextStyle(color: Colors.red, fontSize: 12))
        else
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: permittedTypes.map((typeKey) {
              final meta = _typeMeta(typeKey);
              final selected = _selectedListingType == typeKey;
              return InkWell(
                onTap: () => setState(() => _selectedListingType = typeKey),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: 170,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: selected ? _purpleLight : Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: selected ? _purple : Colors.grey.shade300,
                        width: selected ? 1.5 : 1),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(meta['icon'] as IconData,
                          color: selected ? _purple : meta['color'] as Color,
                          size: 20),
                      const SizedBox(height: 6),
                      Text(
                        meta['label'] as String,
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12.5,
                            color: selected ? _purple : _navy),
                      ),
                      const SizedBox(height: 2),
                      Text(meta['desc'] as String,
                          style: TextStyle(
                              fontSize: 11, color: Colors.grey.shade600)),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        const SizedBox(height: 16),
        TextField(
          controller: _descCtrl,
          maxLines: 3,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Description',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),
        ListingImageUploader(
          apiClient: _api,
          images: _images,
          onImagesChanged: (updated) {
            setState(() {
              _images
                ..clear()
                ..addAll(updated);
            });
          },
        ),
      ],
    );
  }

  Widget _buildStep2ServiceDetails() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${_typeMeta(_selectedListingType)['label']} Details',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        if (_selectedListingType == 'direct_order' ||
            _selectedListingType == 'product_installation') ...[
          ResponsiveRowColumn(
            spacing: 12,
            children: [
              Expanded(
                child: TextField(
                  controller: _regularPriceCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                      labelText: 'Selling Price (₹) *',
                      border: OutlineInputBorder()),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _unitCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                      labelText: 'Pricing Unit *',
                      border: OutlineInputBorder()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ResponsiveRowColumn(
            spacing: 12,
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _discountType,
                  decoration: const InputDecoration(
                      labelText: 'Discount Type', border: OutlineInputBorder()),
                  items: const [
                    DropdownMenuItem(value: 'none', child: Text('None')),
                    DropdownMenuItem(
                        value: 'percentage', child: Text('% Percent')),
                    DropdownMenuItem(value: 'fixed', child: Text('₹ Fixed')),
                  ],
                  onChanged: (v) => setState(() => _discountType = v ?? 'none'),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _discountValCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                      labelText: 'Discount Value',
                      border: OutlineInputBorder()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ResponsiveRowColumn(
            spacing: 12,
            children: [
              Expanded(
                child: TextField(
                  controller: _moqCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                      labelText: 'Minimum Order Quantity',
                      border: OutlineInputBorder()),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _stockCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                      labelText: 'Stock Available',
                      border: OutlineInputBorder()),
                ),
              ),
            ],
          ),
        ] else if (_selectedListingType == 'appointment_booking') ...[
          ResponsiveRowColumn(
            spacing: 12,
            children: [
              Expanded(
                child: TextField(
                  controller: _regularPriceCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                      labelText: 'Booking Price (₹) *',
                      border: OutlineInputBorder()),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _slotDurationCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'Booking Duration (mins)',
                      border: OutlineInputBorder()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ResponsiveRowColumn(
            spacing: 12,
            children: [
              Expanded(
                child: TextField(
                  controller: _bookingCapacityCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'Booking Capacity per Slot',
                      border: OutlineInputBorder()),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _advanceDaysCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'Advance Booking Window (days)',
                      border: OutlineInputBorder()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text('Available Days',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children:
                ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'].map((d) {
              final sel = _availableDays.contains(d);
              return FilterChip(
                label: Text(d),
                selected: sel,
                onSelected: (v) => setState(
                    () => v ? _availableDays.add(d) : _availableDays.remove(d)),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          const Text('Available Time Slots',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              '09:00 - 12:00',
              '12:00 - 14:00',
              '14:00 - 17:00',
              '17:00 - 20:00'
            ].map((s) {
              final sel = _availableSlots.contains(s);
              return FilterChip(
                label: Text(s),
                selected: sel,
                onSelected: (v) => setState(() =>
                    v ? _availableSlots.add(s) : _availableSlots.remove(s)),
              );
            }).toList(),
          ),
        ] else if (_selectedListingType == 'direct_enquiry') ...[
          DropdownButtonFormField<String>(
            initialValue: _enquiryPricingMethod,
            decoration: const InputDecoration(
                labelText: 'Enquiry Pricing Mode',
                border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(
                  value: 'quotation_required',
                  child: Text('Custom Quotation Required')),
              DropdownMenuItem(
                  value: 'starting_price',
                  child: Text('Starting Price + Custom Quote')),
            ],
            onChanged: (v) => setState(
                () => _enquiryPricingMethod = v ?? 'quotation_required'),
          ),
          if (_enquiryPricingMethod == 'starting_price') ...[
            const SizedBox(height: 12),
            TextField(
              controller: _regularPriceCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                  labelText: 'Starting Price (₹)',
                  border: OutlineInputBorder()),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _serviceAreaCtrl,
            decoration: const InputDecoration(
                labelText: 'Service Area / Coverage',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _customerInfoReqCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
                labelText: 'Customer Information Requirements',
                border: OutlineInputBorder()),
          ),
        ] else if (_selectedListingType == 'rental') ...[
          ResponsiveRowColumn(
            spacing: 12,
            children: [
              Expanded(
                child: TextField(
                  controller: _regularPriceCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                      labelText: 'Rental Price (₹) *',
                      border: OutlineInputBorder()),
                ),
              ),
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _rentalDuration,
                  decoration: const InputDecoration(
                      labelText: 'Pricing Duration',
                      border: OutlineInputBorder()),
                  items: const [
                    DropdownMenuItem(value: 'hour', child: Text('Per Hour')),
                    DropdownMenuItem(value: 'day', child: Text('Per Day')),
                    DropdownMenuItem(value: 'week', child: Text('Per Week')),
                  ],
                  onChanged: (v) {
                    setState(() {
                      _rentalDuration = v ?? 'day';
                      _unitCtrl.text = _rentalDuration;
                    });
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _securityDepositCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
                labelText: 'Security Deposit (₹)',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _rentalRulesCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
                labelText: 'Rental Rules & Terms',
                border: OutlineInputBorder()),
          ),
        ],
        const SizedBox(height: 12),
        Material(
          color: Colors.transparent,
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Listing Available for Ordering / Booking',
                style: TextStyle(fontSize: 13)),
            value: _isAvailable,
            onChanged: (v) => setState(() => _isAvailable = v),
          ),
        ),
      ],
    );
  }

  Widget _buildStep3Components() {
    if (_isLoadingComponents) {
      return const Center(
          child: Padding(
              padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Admin-Mapped Service Components',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text(
          'Configure offering modes and pricing within Admin policies. Dynamic requirement fields update based on your selection.',
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
        const SizedBox(height: 14),
        ..._componentState.entries.map((entry) {
          final st = entry.value;
          final mapping = st['mapping'] as Map<String, dynamic>;
          final comp = st['component'] as Map<String, dynamic>;
          final name = comp['display_name']?.toString() ?? 'Component';
          final mode = st['offering_mode']?.toString() ?? 'NOT_OFFERED';
          final priceControl =
              mapping['price_control']?.toString() ?? 'VENDOR_CONFIGURED';
          final isMandatory = mapping['is_mandatory'] == true;
          final allowInc = mapping['allow_vendor_inclusion'] != false;
          final allowOpt = mapping['allow_vendor_optional'] != false;
          final allowCust = mapping['allow_customer_arranged'] != false;
          final allowExcl = mapping['allow_exclusion'] != false && !isMandatory;

          final rawReqFields = comp['requirement_fields'];
          final reqFields = rawReqFields is List
              ? rawReqFields
                  .whereType<Map>()
                  .map((f) => Map<String, dynamic>.from(f))
                  .where((f) {
                  final appliesTo = f['applies_to']?.toString() ?? 'ALWAYS';
                  if (appliesTo == 'ALWAYS') return mode != 'NOT_OFFERED';
                  if (appliesTo == 'WHEN_VENDOR_PROVIDES') {
                    return mode == 'INCLUDED_IN_BASE' ||
                        mode == 'OPTIONAL_ADDON';
                  }
                  if (appliesTo == 'WHEN_CUSTOMER_ARRANGES') {
                    return mode == 'CUSTOMER_ARRANGED';
                  }
                  return false;
                }).toList()
              : <Map<String, dynamic>>[];

          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.grey.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 14)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (allowInc)
                      ChoiceChip(
                        label: const Text('Included in Base'),
                        selected: mode == 'INCLUDED_IN_BASE',
                        selectedColor: AppTheme.primaryGreenLight,
                        checkmarkColor: AppTheme.primaryGreenDark,
                        onSelected: (_) => setState(
                            () => st['offering_mode'] = 'INCLUDED_IN_BASE'),
                      ),
                    if (allowOpt)
                      ChoiceChip(
                        label: const Text('Optional Add-on'),
                        selected: mode == 'OPTIONAL_ADDON',
                        selectedColor: AppTheme.primaryGreenLight,
                        checkmarkColor: AppTheme.primaryGreenDark,
                        onSelected: (_) => setState(
                            () => st['offering_mode'] = 'OPTIONAL_ADDON'),
                      ),
                    if (allowCust)
                      ChoiceChip(
                        label: const Text('Customer Arranged'),
                        selected: mode == 'CUSTOMER_ARRANGED',
                        selectedColor: AppTheme.primaryGreenLight,
                        checkmarkColor: AppTheme.primaryGreenDark,
                        onSelected: (_) => setState(
                            () => st['offering_mode'] = 'CUSTOMER_ARRANGED'),
                      ),
                    if (allowExcl)
                      ChoiceChip(
                        label: const Text('Not Offered'),
                        selected: mode == 'NOT_OFFERED',
                        selectedColor: Colors.grey.shade300,
                        onSelected: (_) =>
                            setState(() => st['offering_mode'] = 'NOT_OFFERED'),
                      ),
                  ],
                ),
                if (mode == 'CUSTOMER_ARRANGED') ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Not provided by vendor — customer arranges this and fills the Admin-configured form during booking.',
                    style: TextStyle(
                        fontSize: 11.5, color: AppTheme.textSecondary),
                  ),
                ],
                if (mode == 'OPTIONAL_ADDON' &&
                    priceControl == 'VENDOR_CONFIGURED') ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: st['base_fee_ctrl'] as TextEditingController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Add-on Base Fee (₹)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                if (reqFields.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Dynamic Fields Shown to Customer (${reqFields.length}):',
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _purple),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: reqFields
                        .map((f) => Chip(
                              label: Text(
                                '${f['field_label']}${f['is_required'] == true ? ' *' : ''}',
                                style: const TextStyle(fontSize: 11),
                              ),
                              visualDensity: VisualDensity.compact,
                            ))
                        .toList(),
                  ),
                ],
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildStep4Review(List<String> steps) {
    final meta = _typeMeta(_selectedListingType);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Review & Submit',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text(
          'Verify all details before saving as draft or submitting for Admin approval.',
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
        const SizedBox(height: 14),
        _reviewRow('Listing Name', _titleCtrl.text.trim(),
            () => setState(() => _currentStep = 0)),
        _reviewRow(
          'Category / Subcategory',
          _selectedSubcategoryNode?['display_path']?.toString() ?? '-',
          () => setState(() => _currentStep = 0),
        ),
        if (_selectedVendorCategoryId != null &&
            _selectedVendorCategoryId!.isNotEmpty)
          _reviewRow(
            'My Catalogue Group',
            buildVendorCategoryOptions(_vendorCategories)
                .where((o) => o.id == _selectedVendorCategoryId)
                .map((o) => o.path)
                .firstOrNull ??
                'Custom Group',
            () => setState(() => _currentStep = 0),
          ),
        _reviewRow('Service Type', meta['label'] as String,
            () => setState(() => _currentStep = 0)),
        _reviewRow(
          'Price',
          '₹${_computedFinalPrice.toStringAsFixed(2)} / ${_unitCtrl.text.trim()}',
          () => setState(() => _currentStep = 1),
        ),
        if (_hasComponentsStep)
          _reviewRow(
            'Components Configured',
            '${_previewComponents.where((c) => c['offering_mode'] != 'NOT_OFFERED').length} active',
            () => setState(() => _currentStep = 2),
          ),
      ],
    );
  }

  Widget _reviewRow(String label, String value, VoidCallback onEdit) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
                const SizedBox(height: 2),
                Text(value.isEmpty ? '-' : value,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 13)),
              ],
            ),
          ),
          TextButton(onPressed: onEdit, child: const Text('Edit')),
        ],
      ),
    );
  }
}

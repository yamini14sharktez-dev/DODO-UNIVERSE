import 'package:flutter/material.dart';
import '../../../core/api/api_client.dart';
import '../../../core/auth/go_auth_service.dart';
import '../../../core/responsive/responsive_layout.dart';
import '../../../core/sync/data_sync_service.dart';
import '../../../core/theme/app_theme.dart';
import 'widgets/listing_image_uploader.dart';
import 'widgets/listing_live_preview.dart';
import 'widgets/suggest_category_dialog.dart';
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
  static const Color _purple = AppTheme.primaryGreen;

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
  final _brandCtrl = TextEditingController();
  final _highlightsCtrl = TextEditingController();
  String _dispatchTime = '1-2 days';
  final List<String> _images = [];

  Map<String, dynamic>? _selectedMainService;
  Map<String, dynamic>? _selectedSubcategoryNode;
  String? _selectedVendorCategoryId;
  List<Map<String, dynamic>> _vendorCategories = [];
  bool _showExtraSpecs = false;
  String _selectedListingType = 'direct_order';

  // Step 2: Type-specific Fields
  final _regularPriceCtrl = TextEditingController();
  String _discountType = 'none';
  final _discountValCtrl = TextEditingController();
  final _unitCtrl = TextEditingController(text: 'piece');
  final _moqCtrl = TextEditingController(text: '1');
  final _maxOrderQtyCtrl = TextEditingController();
  final _quantityPresetsCtrl = TextEditingController();
  final _customLotInputCtrl = TextEditingController();
  final _stockCtrl = TextEditingController();
  final _lowStockThresholdCtrl = TextEditingController();
  final _quantityStepCtrl = TextEditingController(text: '1');
  String _stockTrackingMode = 'tracked';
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
    _brandCtrl.dispose();
    _highlightsCtrl.dispose();
    _regularPriceCtrl.dispose();
    _discountValCtrl.dispose();
    _unitCtrl.dispose();
    _moqCtrl.dispose();
    _maxOrderQtyCtrl.dispose();
    _quantityPresetsCtrl.dispose();
    _customLotInputCtrl.dispose();
    _stockCtrl.dispose();
    _lowStockThresholdCtrl.dispose();
    _quantityStepCtrl.dispose();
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
      if (existing['low_stock_threshold'] != null) {
        _lowStockThresholdCtrl.text =
            existing['low_stock_threshold'].toString();
      }
      if (existing['quantity_step'] != null) {
        _quantityStepCtrl.text = existing['quantity_step'].toString();
      }
      _selectedListingType =
          existing['listing_type']?.toString() ?? 'direct_order';
      _stockTrackingMode = existing['stock_tracking_mode']?.toString() ??
          ((_selectedListingType == 'appointment_booking' ||
                  _selectedListingType == 'direct_enquiry')
              ? 'untracked'
              : 'tracked');
      final rawVcId = existing['vendor_category_id']?.toString().trim();
      _selectedVendorCategoryId =
          (rawVcId != null && rawVcId.isNotEmpty) ? rawVcId : null;
      if (existing['service_rules'] is Map) {
        final rules =
            Map<String, dynamic>.from(existing['service_rules'] as Map);
        if (rules.containsKey('is_available')) {
          _isAvailable = rules['is_available'] != false;
        }
        if (rules['slot_duration_minutes'] != null) {
          _slotDurationCtrl.text = rules['slot_duration_minutes'].toString();
        }
        if (rules['booking_capacity'] != null) {
          _bookingCapacityCtrl.text = rules['booking_capacity'].toString();
        }
        if (rules['max_advance_booking_days'] != null) {
          _advanceDaysCtrl.text = rules['max_advance_booking_days'].toString();
        }
        if (rules['cancellation_lead_hours'] != null) {
          _cancellationHoursCtrl.text =
              rules['cancellation_lead_hours'].toString();
        }
        if (rules['available_days'] is List &&
            (rules['available_days'] as List).isNotEmpty) {
          _availableDays
            ..clear()
            ..addAll(
                (rules['available_days'] as List).map((e) => e.toString()));
        }
        if (rules['available_slots'] is List &&
            (rules['available_slots'] as List).isNotEmpty) {
          _availableSlots
            ..clear()
            ..addAll(
                (rules['available_slots'] as List).map((e) => e.toString()));
        }
        if (rules['pricing_method'] != null &&
            rules['pricing_method'].toString().isNotEmpty) {
          _enquiryPricingMethod = rules['pricing_method'].toString();
        }
        if (rules['service_area'] != null) {
          _serviceAreaCtrl.text = rules['service_area'].toString();
        }
        if (rules['customer_requirements'] != null) {
          _customerInfoReqCtrl.text = rules['customer_requirements'].toString();
        }
        if (rules['rental_duration'] != null &&
            rules['rental_duration'].toString().isNotEmpty) {
          _rentalDuration = rules['rental_duration'].toString();
        }
        if (rules['security_deposit'] != null) {
          _securityDepositCtrl.text = rules['security_deposit'].toString();
        }
        if (rules['rental_rules'] != null) {
          _rentalRulesCtrl.text = rules['rental_rules'].toString();
        }
        if (rules['quantity_presets'] is List) {
          _quantityPresetsCtrl.text = (rules['quantity_presets'] as List)
              .map((e) => e.toString())
              .join(', ');
        }
        if (rules['brand'] != null) {
          _brandCtrl.text = rules['brand'].toString();
        }
        if (rules['highlights'] != null) {
          _highlightsCtrl.text = rules['highlights'].toString();
        }
        if (_brandCtrl.text.trim().isNotEmpty ||
            _highlightsCtrl.text.trim().isNotEmpty) {
          _showExtraSpecs = true;
        }
        if (rules['dispatch_time'] != null &&
            rules['dispatch_time'].toString().isNotEmpty) {
          _dispatchTime = rules['dispatch_time'].toString();
        }
      }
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
      if (existing == null) {
        _applyCategoryPresetDefaults(_selectedSubcategoryNode!);
      }
      final initialCatId = _selectedSubcategoryNode!['id']?.toString() ?? '';
      _loadPermittedComponents(initialCatId, showSpinner: false);
    }
  }

  void _applyCategoryPresetDefaults(Map<String, dynamic> node) {
    final rules = node['booking_rules'];
    if (rules is! Map) return;
    if (_quantityPresetsCtrl.text.trim().isEmpty &&
        rules['quantity_presets'] is List) {
      _quantityPresetsCtrl.text = (rules['quantity_presets'] as List)
          .map((e) => e.toString())
          .join(', ');
    }
    if ((_moqCtrl.text.trim().isEmpty || _moqCtrl.text.trim() == '1') &&
        rules['min_order_quantity'] != null) {
      _moqCtrl.text = rules['min_order_quantity'].toString();
    }
    if (_maxOrderQtyCtrl.text.trim().isEmpty &&
        rules['max_order_quantity'] != null) {
      _maxOrderQtyCtrl.text = rules['max_order_quantity'].toString();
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
    void walk(Map<String, dynamic> node, String? parentPath,
        {bool isRoot = false}) {
      if (node['is_active'] == false) return;
      final name = node['name']?.toString() ?? 'Service';
      // Omit the already-selected root Main Service name from child paths so
      // deeply nested categories remain readable instead of repeating it.
      final String? childParentPath;
      final String displayPath;
      if (isRoot && parentPath == null) {
        displayPath = name;
        childParentPath = null;
      } else {
        displayPath = parentPath != null ? '$parentPath › $name' : name;
        childParentPath = displayPath;
      }
      final catType = node['category_type']?.toString().trim() ?? '';
      final isContainer = catType == 'container' || catType == 'category_only';
      final permitted = _permittedTypesForNode(node);
      if (!isContainer &&
          (node['allow_listings'] == true || permitted.isNotEmpty)) {
        final copy = Map<String, dynamic>.from(node);
        copy['display_path'] = displayPath;
        copy['leaf_name'] = name;
        copy['group_path'] = parentPath ?? '';
        out.add(copy);
      }
      if (node['children'] is List) {
        for (final c in node['children'] as List) {
          if (c is Map) {
            walk(Map<String, dynamic>.from(c), childParentPath);
          }
        }
      }
    }

    walk(root, prefix, isRoot: true);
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

      // When editing an existing listing in the same category, preserve previously saved component configs
      final Map<String, Map<String, dynamic>> existingConfigured = {};
      final existingId = widget.existingListing?['id']?.toString() ?? '';
      final existingCatId =
          widget.existingListing?['category_id']?.toString() ?? '';
      if (existingId.isNotEmpty &&
          (existingCatId.isEmpty || existingCatId == categoryId)) {
        try {
          final savedRes = await _api.listComponentsForListing(existingId);
          if (savedRes is Map && savedRes['items'] is List) {
            for (final rawItem in savedRes['items'] as List) {
              if (rawItem is Map) {
                final itemMap = Map<String, dynamic>.from(rawItem);
                final cid = itemMap['component_id']?.toString() ?? '';
                if (cid.isNotEmpty) {
                  existingConfigured[cid] = itemMap;
                }
              }
            }
          }
        } catch (_) {}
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

        // Default: mandatory -> INCLUDED_IN_BASE; optional -> NOT_OFFERED (Not Available).
        String defaultMode = 'NOT_OFFERED';
        if (isMandatory && allowInc) {
          defaultMode = 'INCLUDED_IN_BASE';
        } else if (allowExcl) {
          defaultMode = 'NOT_OFFERED';
        } else if (allowOpt) {
          defaultMode = 'OPTIONAL_ADDON';
        } else if (allowInc) {
          defaultMode = 'INCLUDED_IN_BASE';
        } else if (allowCust) {
          defaultMode = 'CUSTOMER_ARRANGED';
        }

        final saved = existingConfigured[compId];
        final savedMode = saved?['offering_mode']?.toString();
        final resolvedMode = (savedMode != null && savedMode.isNotEmpty)
            ? savedMode
            : defaultMode;
        final savedPricing = saved?['pricing_config'] is Map
            ? Map<String, dynamic>.from(saved!['pricing_config'] as Map)
            : <String, dynamic>{};
        final fixedPrice = (m['admin_fixed_price'] as num?)?.toDouble() ?? 0.0;
        final priceControl =
            m['price_control']?.toString() ?? 'VENDOR_CONFIGURED';
        final initialBaseFee = priceControl == 'ADMIN_FIXED'
            ? (fixedPrice > 0 ? fixedPrice.toStringAsFixed(2) : '0')
            : (savedPricing['base_fee'] != null
                ? savedPricing['base_fee'].toString()
                : (fixedPrice > 0 ? fixedPrice.toStringAsFixed(2) : '0'));
        final initialRate =
            (savedPricing['per_km_rate'] ?? savedPricing['unit_rate'] ?? 0)
                .toString();
        final initialRadius = (saved?['service_radius_km'] ?? 25).toString();

        _componentState[compId] = {
          'mapping': m,
          'component': comp,
          'offering_mode': resolvedMode,
          'base_fee_ctrl': TextEditingController(text: initialBaseFee),
          'rate_ctrl': TextEditingController(text: initialRate),
          'radius_ctrl': TextEditingController(text: initialRadius),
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
          'desc': 'Customers pick a date & time',
          'icon': Icons.calendar_month_outlined,
          'color': AppTheme.infoBlue,
          'bg': AppTheme.infoBg,
          'border': AppTheme.infoBorder,
        };
      case 'direct_enquiry':
        return {
          'label': 'Enquiry / Quote',
          'desc': 'Customers request a custom quote',
          'icon': Icons.request_quote_outlined,
          'color': AppTheme.purpleAccent,
          'bg': AppTheme.purpleBg,
          'border': const Color(0xFFDDD6FE),
        };
      case 'rental':
        return {
          'label': 'Rental',
          'desc': 'Rent by hour, day, or week',
          'icon': Icons.vpn_key_outlined,
          'color': AppTheme.warningAmber,
          'bg': AppTheme.warningBg,
          'border': AppTheme.warningBorder,
        };
      case 'product_installation':
        return {
          'label': 'Product + Setup',
          'desc': 'Product with installation',
          'icon': Icons.build_circle_outlined,
          'color': AppTheme.tealAccent,
          'bg': AppTheme.tealBg,
          'border': const Color(0xFF99F6E4),
        };
      default:
        return {
          'label': 'Product',
          'desc': 'Customers buy by quantity',
          'icon': Icons.inventory_2_outlined,
          'color': AppTheme.successGreen,
          'bg': AppTheme.successBg,
          'border': AppTheme.successBorder,
        };
    }
  }

  String get _step2Label {
    switch (_selectedListingType) {
      case 'appointment_booking':
        return 'Price & Schedule';
      case 'direct_enquiry':
        return 'Pricing & Area';
      case 'rental':
        return 'Rental Price';
      default:
        return 'Price & Stock';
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
      final rate = double.tryParse(
              (st['rate_ctrl'] as TextEditingController).text.trim()) ??
          0.0;
      list.add({
        'name': comp['display_name']?.toString() ??
            comp['component_key']?.toString() ??
            'Component',
        'pricing_type': comp['pricing_type']?.toString() ?? 'fixed_flat',
        'offering_mode': mode,
        'fee': fee,
        'rate': rate,
      });
    }
    return list;
  }

  bool get _hasComponentsStep => _permittedComponents.isNotEmpty;

  Future<void> _submit({required bool asDraft}) async {
    if (_titleCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Please enter an Item Name.');
      return;
    }
    if (_selectedSubcategoryNode == null) {
      setState(
          () => _error = 'Please select a Main Category and Sub-category.');
      return;
    }
    final catId = _selectedSubcategoryNode!['id']?.toString() ?? '';
    final regPrice = double.tryParse(_regularPriceCtrl.text.trim()) ?? 0.0;
    if (!asDraft && _selectedListingType != 'direct_enquiry' && regPrice <= 0) {
      setState(() => _error = 'Please enter a valid price greater than 0.');
      return;
    }

    final moqVal = double.tryParse(_moqCtrl.text.trim()) ?? 1.0;
    final maxOrderVal = _maxOrderQtyCtrl.text.trim().isEmpty
        ? null
        : double.tryParse(_maxOrderQtyCtrl.text.trim());
    final stockVal = _stockCtrl.text.trim().isEmpty
        ? null
        : double.tryParse(_stockCtrl.text.trim());
    final lowThreshVal = _lowStockThresholdCtrl.text.trim().isEmpty
        ? null
        : double.tryParse(_lowStockThresholdCtrl.text.trim());
    final stepVal = _quantityStepCtrl.text.trim().isEmpty
        ? 1.0
        : double.tryParse(_quantityStepCtrl.text.trim());
    final unitLower = _unitCtrl.text.trim().toLowerCase();
    final isProductOrRental = _selectedListingType == 'direct_order' ||
        _selectedListingType == 'product_installation' ||
        _selectedListingType == 'rental';

    if (isProductOrRental) {
      if (moqVal < 1) {
        setState(() => _error = 'Minimum Order must be at least 1.');
        return;
      }
      if (maxOrderVal != null && maxOrderVal < moqVal) {
        setState(() => _error =
            'Maximum Order must be greater than or equal to Minimum Order.');
        return;
      }
      if (_stockCtrl.text.trim().isNotEmpty &&
          (stockVal == null || stockVal < 0)) {
        setState(() => _error = 'Available Stock cannot be negative.');
        return;
      }
      if (_lowStockThresholdCtrl.text.trim().isNotEmpty &&
          (lowThreshVal == null || lowThreshVal < 0)) {
        setState(() => _error = 'Low-Stock Threshold must be 0 or greater.');
        return;
      }
      if (stepVal == null || stepVal < 1) {
        setState(() => _error = 'Quantity Step must be at least 1.');
        return;
      }
      if (unitLower.startsWith('lot')) {
        if ((moqVal - moqVal.round()).abs() > 0.001 ||
            (maxOrderVal != null &&
                (maxOrderVal - maxOrderVal.round()).abs() > 0.001) ||
            (stockVal != null && (stockVal - stockVal.round()).abs() > 0.001) ||
            (stepVal - stepVal.round()).abs() > 0.001) {
          setState(() => _error =
              'Lot-based listings require whole integer numbers for MOQ, Max, Stock, and Step.');
          return;
        }
      }
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      final serviceRules = <String, dynamic>{
        'is_available': _isAvailable,
        if (_brandCtrl.text.trim().isNotEmpty) 'brand': _brandCtrl.text.trim(),
        if (_highlightsCtrl.text.trim().isNotEmpty)
          'highlights': _highlightsCtrl.text.trim(),
        'dispatch_time': _dispatchTime,
      };
      if (_selectedListingType == 'direct_order' ||
          _selectedListingType == 'product_installation') {
        final parsedPresets = _quantityPresetsCtrl.text
            .split(',')
            .map((s) => num.tryParse(s.trim()))
            .whereType<num>()
            .where((n) => n > 0)
            .toList();
        if (parsedPresets.isNotEmpty) {
          serviceRules['quantity_presets'] = parsedPresets;
        }
      }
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
        'stock_tracking_mode': (_selectedListingType == 'appointment_booking' ||
                _selectedListingType == 'direct_enquiry')
            ? 'untracked'
            : _stockTrackingMode,
        if (_lowStockThresholdCtrl.text.trim().isNotEmpty)
          'low_stock_threshold':
              double.tryParse(_lowStockThresholdCtrl.text.trim()),
        if (_quantityStepCtrl.text.trim().isNotEmpty)
          'quantity_step':
              double.tryParse(_quantityStepCtrl.text.trim()) ?? 1.0,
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
          final comp = st['component'] as Map<String, dynamic>? ?? const {};
          final pType = comp['pricing_type']?.toString() ?? 'fixed_flat';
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
              'per_km_rate':
                  (mode == 'OPTIONAL_ADDON' && pType == 'distance_matrix')
                      ? rate
                      : 0.0,
              'unit_rate': (mode == 'OPTIONAL_ADDON' &&
                      (pType == 'unit_multiplier' || pType == 'tiered_slab'))
                  ? rate
                  : 0.0,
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
                ? 'Saved as draft.'
                : 'Item submitted! We\'ll review and publish it shortly.',
          ),
          backgroundColor: asDraft ? AppTheme.infoBlue : AppTheme.successGreen,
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
    final steps = <({String id, String label})>[
      (id: 'basic', label: 'Item Details'),
      (id: 'details', label: _step2Label),
      if (_hasComponentsStep) (id: 'components', label: 'Delivery & Extras'),
      (id: 'review', label: 'Review & Submit'),
    ];
    if (_currentStep >= steps.length) {
      _currentStep = steps.length - 1;
    }

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppTheme.white,
        foregroundColor: AppTheme.black,
        iconTheme: const IconThemeData(color: AppTheme.black),
        title: Text(
          widget.existingListing != null
              ? 'Edit Product or Service'
              : 'Add Product or Service',
          style: const TextStyle(
              fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.black),
        ),
        actions: [
          if (MediaQuery.of(context).size.width < 1024)
            TextButton.icon(
              icon: Icon(
                _showMobilePreview
                    ? Icons.edit_outlined
                    : Icons.visibility_outlined,
                color: AppTheme.black,
                size: 18,
              ),
              label: Text(
                _showMobilePreview ? 'Back to Form' : 'Preview',
                style: const TextStyle(color: AppTheme.black),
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

  Widget _buildDesktopLayout(List<({String id, String label})> steps) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Clean Sidebar Stepper
        Container(
          width: 240,
          decoration: const BoxDecoration(
            color: AppTheme.white,
            border: Border(right: BorderSide(color: AppTheme.borderSubtle)),
          ),
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'SETUP STEPS',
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
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: active ? AppTheme.infoBg : AppTheme.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: active
                            ? AppTheme.infoBorder
                            : AppTheme.borderSubtle,
                      ),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 11,
                          backgroundColor: done
                              ? AppTheme.successBg
                              : (active
                                  ? AppTheme.infoBlue
                                  : AppTheme.surfaceMuted),
                          child: done
                              ? const Icon(Icons.check,
                                  size: 13, color: AppTheme.successGreen)
                              : Text(
                                  '${i + 1}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: active
                                        ? AppTheme.white
                                        : AppTheme.textSecondary,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            steps[i].label,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight:
                                  active ? FontWeight.bold : FontWeight.w500,
                              color: active
                                  ? AppTheme.infoBlue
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
                Expanded(
                    flex: 2, child: _buildPreviewPanel(steps[_currentStep].id)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactLayout(List<({String id, String label})> steps) {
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
                  Expanded(
                    child: Text(
                      'Step ${_currentStep + 1} of ${steps.length}: ${steps[_currentStep].label}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: AppTheme.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 13),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: (_currentStep + 1) / steps.length,
                backgroundColor: AppTheme.infoBg,
                color: AppTheme.infoBlue,
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: _showMobilePreview
                ? _buildPreviewPanel(steps[_currentStep].id)
                : _buildStepCard(steps),
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewPanel(String stepId) {
    final meta = _typeMeta(_selectedListingType);
    final showComponents = stepId == 'components' || stepId == 'review';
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
      pricingUnit: _unitCtrl.text.trim().isEmpty
          ? (_selectedListingType == 'rental' ? _rentalDuration : 'piece')
          : _unitCtrl.text.trim(),
      isAvailable: _isAvailable,
      configuredComponents: _previewComponents,
      showComponents: showComponents,
    );
  }

  Widget _buildStepCard(List<({String id, String label})> steps) {
    final stepId = steps[_currentStep].id;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_error != null)
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: AppTheme.errorBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.errorBorder),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline,
                      color: AppTheme.errorRed, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_error!,
                        style: const TextStyle(
                            color: AppTheme.errorRed,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500)),
                  ),
                ],
              ),
            ),
          if (stepId == 'basic') _buildStep1BasicAndType(),
          if (stepId == 'details') _buildStep2ServiceDetails(),
          if (stepId == 'components') _buildStep3Components(),
          if (stepId == 'review') _buildStep4Review(steps),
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

  InputDecoration _modernDecoration({
    required String labelText,
    String? hintText,
    String? helperText,
    Widget? prefixIcon,
    Color fillColor = AppTheme.backgroundLight,
  }) {
    return InputDecoration(
      labelText: labelText,
      hintText: hintText,
      helperText: helperText,
      prefixIcon: prefixIcon,
      filled: true,
      fillColor: fillColor,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      floatingLabelStyle: const TextStyle(
        fontSize: 12.5,
        height: 1.25,
        fontWeight: FontWeight.w600,
        color: AppTheme.textSecondary,
      ),
      contentPadding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppTheme.borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppTheme.borderSubtle),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppTheme.infoBlue, width: 1.5),
      ),
    );
  }

  Widget _stepSectionCard({
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
    required String title,
    String? subtitle,
    required Widget child,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 18, color: iconColor),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        subtitle,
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
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Future<void> _openUnifiedCategoryPicker() async {
    final sources = widget.lockedMainService != null
        ? <Map<String, dynamic>>[widget.lockedMainService!]
        : widget.approvedMainServices;
    if (sources.isEmpty) return;

    final picked = await showDialog<({String mainServiceId, String nodeId})>(
      context: context,
      builder: (_) => _ServiceCategoryTreePickerDialog(
        apiClient: _api,
        mainServices: sources,
        selectedMainServiceId: _selectedMainService?['id']?.toString(),
        selectedId: _selectedSubcategoryNode?['id']?.toString(),
        permittedTypesForNode: _permittedTypesForNode,
      ),
    );
    if (picked == null) return;

    Map<String, dynamic> match =
        Map<String, dynamic>.from(_selectedMainService ?? sources.first);
    for (final item in sources) {
      if (item['id']?.toString() == picked.mainServiceId) {
        match = Map<String, dynamic>.from(item);
        break;
      }
    }
    final changedMain =
        match['id']?.toString() != _selectedMainService?['id']?.toString();
    final eligibleNodes = _collectEligibleNodes(match);
    setState(() {
      _selectedMainService = match;
      if (changedMain) {
        _selectedVendorCategoryId = null;
      }
    });
    _selectSubcategoryById(picked.nodeId, eligibleNodes);
  }

  Widget _buildStep1BasicAndType() {
    final permittedTypes = _selectedSubcategoryNode != null
        ? _permittedTypesForNode(_selectedSubcategoryNode!)
        : <String>[];
    final mainName = _selectedMainService?['name']?.toString().trim() ?? '';
    final subPath =
        _selectedSubcategoryNode?['display_path']?.toString().trim() ??
            _selectedSubcategoryNode?['name']?.toString().trim() ??
            '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _stepSectionCard(
          icon: Icons.category_outlined,
          iconColor: AppTheme.infoBlue,
          iconBg: AppTheme.infoBg,
          title: 'Item Name & Category',
          subtitle: 'Help customers find your product or service quickly',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _titleCtrl,
                onChanged: (_) => setState(() {}),
                decoration: _modernDecoration(
                  labelText: 'Item / Variant Name *',
                  hintText:
                      'e.g. Premium Burnt Clay Bricks, Normal Grade B Bricks',
                  prefixIcon: const Icon(Icons.sell_outlined,
                      size: 18, color: AppTheme.textSecondary),
                ),
              ),
              const SizedBox(height: 14),
              InkWell(
                onTap: _openUnifiedCategoryPicker,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceMuted,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppTheme.infoBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.account_tree_outlined,
                            size: 18, color: AppTheme.infoBlue),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Category / Service Type *',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            if (mainName.isNotEmpty)
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppTheme.white,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                          color: AppTheme.borderSubtle),
                                    ),
                                    child: Text(
                                      mainName,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.infoBlue,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    subPath.isNotEmpty
                                        ? subPath
                                        : 'Tap Change to pick item type',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: subPath.isNotEmpty
                                          ? AppTheme.textPrimary
                                          : AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                              )
                            else
                              const Text(
                                'Tap to select a category or service',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: _openUnifiedCategoryPicker,
                        icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                        label: const Text('Change'),
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.infoBlue,
                          backgroundColor: AppTheme.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: const BorderSide(color: AppTheme.infoBorder),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if ((widget.lockedMainService != null ||
                  widget.approvedMainServices.isNotEmpty)) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Put grades (Premium, Normal) in the name above. Missing type?',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        final sources = widget.lockedMainService != null
                            ? <Map<String, dynamic>>[widget.lockedMainService!]
                            : widget.approvedMainServices;
                        showSuggestCategoryDialog(
                          context: context,
                          apiClient: _api,
                          approvedMainServices: sources,
                          initialMainServiceId:
                              _selectedMainService?['id']?.toString(),
                          initialParentCategoryId:
                              _selectedSubcategoryNode?['parent_id']
                                  ?.toString(),
                        );
                      },
                      icon:
                          const Icon(Icons.lightbulb_outline_rounded, size: 14),
                      label: const Text(
                        'Request Admin',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.infoBlue,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (permittedTypes.length != 1) ...[
          const SizedBox(height: 14),
          _stepSectionCard(
            icon: Icons.storefront_outlined,
            iconColor: AppTheme.successGreen,
            iconBg: AppTheme.successBg,
            title: 'How You Sell This',
            subtitle: 'Choose whether customers buy by quantity or book a slot',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (permittedTypes.isEmpty)
                  const Text(
                      'No selling types available for this sub-category.',
                      style: TextStyle(color: AppTheme.errorRed, fontSize: 12))
                else ...[
                  const Text('Selling Type *',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: permittedTypes.map((typeKey) {
                      final meta = _typeMeta(typeKey);
                      final selected = _selectedListingType == typeKey;
                      final accent = meta['color'] as Color;
                      final bg = meta['bg'] as Color;
                      return InkWell(
                        onTap: () => setState(() {
                          _selectedListingType = typeKey;
                          _stockTrackingMode =
                              (typeKey == 'appointment_booking' ||
                                      typeKey == 'direct_enquiry')
                                  ? 'untracked'
                                  : 'tracked';
                        }),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: 170,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: selected ? bg : AppTheme.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: selected ? accent : AppTheme.borderSubtle,
                              width: selected ? 1.5 : 1.0,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                      color: selected ? AppTheme.white : bg,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Icon(meta['icon'] as IconData,
                                        color: accent, size: 18),
                                  ),
                                  if (selected)
                                    Icon(Icons.check_circle,
                                        size: 16, color: accent),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                meta['label'] as String,
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                    color: selected
                                        ? accent
                                        : AppTheme.textPrimary),
                              ),
                              const SizedBox(height: 2),
                              Text(meta['desc'] as String,
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.textSecondary)),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        _stepSectionCard(
          icon: Icons.auto_awesome_outlined,
          iconColor: AppTheme.purpleAccent,
          iconBg: AppTheme.purpleBg,
          title: 'Description & Photos',
          subtitle:
              'Show clear photos and details so customers trust your listing',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _descCtrl,
                maxLines: 3,
                onChanged: (_) => setState(() {}),
                decoration: _modernDecoration(
                  labelText: 'Description',
                  hintText:
                      'Describe material quality, size, usage, or what is included...',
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
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: AppTheme.surfaceMuted,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Column(
                  children: [
                    InkWell(
                      onTap: () =>
                          setState(() => _showExtraSpecs = !_showExtraSpecs),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        child: Row(
                          children: [
                            const Icon(Icons.tune_rounded,
                                size: 17, color: AppTheme.purpleAccent),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'Brand, Dispatch Time & Key Specs (Optional)',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ),
                            Icon(
                              _showExtraSpecs
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                              size: 20,
                              color: AppTheme.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_showExtraSpecs) ...[
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          children: [
                            ResponsiveRowColumn(
                              spacing: 12,
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _brandCtrl,
                                    decoration: _modernDecoration(
                                      labelText: 'Brand / Make (Optional)',
                                      hintText:
                                          'e.g. Ultratech, Tata, Own Kiln',
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    initialValue: const [
                                      'Same day',
                                      '1-2 days',
                                      '3-5 days',
                                      'Scheduled'
                                    ].contains(_dispatchTime)
                                        ? _dispatchTime
                                        : '1-2 days',
                                    isExpanded: true,
                                    decoration: _modernDecoration(
                                      labelText: 'Dispatch / Turnaround',
                                    ),
                                    items: const [
                                      DropdownMenuItem(
                                          value: 'Same day',
                                          child: Text('Same Day')),
                                      DropdownMenuItem(
                                          value: '1-2 days',
                                          child: Text('1–2 Days')),
                                      DropdownMenuItem(
                                          value: '3-5 days',
                                          child: Text('3–5 Days')),
                                      DropdownMenuItem(
                                          value: 'Scheduled',
                                          child: Text('Scheduled / Custom')),
                                    ],
                                    onChanged: (v) {
                                      if (v != null) {
                                        setState(() => _dispatchTime = v);
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _highlightsCtrl,
                              decoration: _modernDecoration(
                                labelText: 'Key Highlights / Specs (Optional)',
                                hintText:
                                    'e.g. Grade A • 9x4x3 inch • Kiln Fired',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<int> _parsedLotPresets() {
    final seen = <int>{};
    final result = <int>[];
    for (final part in _quantityPresetsCtrl.text.split(',')) {
      final parsed = num.tryParse(part.trim())?.toInt();
      if (parsed != null && parsed > 0 && seen.add(parsed)) {
        result.add(parsed);
      }
    }
    return result;
  }

  void _setLotPresets(List<int> nextLots) {
    final sorted = nextLots.where((n) => n > 0).toSet().toList()..sort();
    setState(() {
      _quantityPresetsCtrl.text = sorted.join(', ');
    });
  }

  void _addCustomLotFromInput() {
    final parsed = num.tryParse(_customLotInputCtrl.text.trim())?.toInt();
    if (parsed == null || parsed <= 0) return;
    final next = _parsedLotPresets();
    if (!next.contains(parsed)) {
      next.add(parsed);
    }
    _customLotInputCtrl.clear();
    _setLotPresets(next);
  }

  /// Interactive lot size builder so vendors can toggle or add customer lot
  /// presets cleanly without typing comma-separated numbers.
  Widget _buildVendorLotBuilder(String unitLabel) {
    final lots = _parsedLotPresets();
    const commonLots = [100, 250, 500, 1000, 2000, 5000];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Customer Lot Sizes (Optional)',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Customers pick one of these radio options (+ Custom) when ordering',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.white,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Text(
                  lots.isEmpty
                      ? 'Optional'
                      : '${lots.length} ${lots.length == 1 ? 'lot' : 'lots'}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryGreenDark,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (lots.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: lots.map((qty) {
                return InputChip(
                  label: Text('$qty $unitLabel'),
                  backgroundColor: AppTheme.white,
                  side: const BorderSide(color: AppTheme.primaryGreen),
                  labelStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryGreenDark,
                  ),
                  deleteIcon: const Icon(Icons.close, size: 15),
                  deleteIconColor: AppTheme.textSecondary,
                  deleteButtonTooltipMessage: 'Remove lot $qty',
                  onDeleted: () {
                    final updated = lots.where((v) => v != qty).toList();
                    _setLotPresets(updated);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _customLotInputCtrl,
                  keyboardType: TextInputType.number,
                  onSubmitted: (_) => _addCustomLotFromInput(),
                  decoration: _modernDecoration(
                    labelText: 'Add Lot Size ($unitLabel)',
                    hintText: 'e.g. 1500',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.black,
                    foregroundColor: AppTheme.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: _addCustomLotFromInput,
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('Add Lot',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Quick pick:',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
              ...commonLots.map((preset) {
                final active = lots.contains(preset);
                return FilterChip(
                  label: Text('+ $preset'),
                  selected: active,
                  visualDensity: VisualDensity.compact,
                  backgroundColor: AppTheme.white,
                  selectedColor: AppTheme.successBg,
                  checkmarkColor: AppTheme.primaryGreenDark,
                  side: BorderSide(
                    color:
                        active ? AppTheme.primaryGreen : AppTheme.borderSubtle,
                  ),
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: active
                        ? AppTheme.primaryGreenDark
                        : AppTheme.textPrimary,
                  ),
                  onSelected: (sel) {
                    final next = List<int>.from(lots);
                    if (sel) {
                      if (!next.contains(preset)) next.add(preset);
                    } else {
                      next.remove(preset);
                    }
                    _setLotPresets(next);
                  },
                );
              }),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStep2ServiceDetails() {
    final availabilityLabel = switch (_selectedListingType) {
      'appointment_booking' => 'Available for Customers to Book',
      'direct_enquiry' => 'Available for Customer Enquiries',
      'rental' => 'Available for Customers to Rent',
      _ => 'Available for Customers to Order',
    };
    final regPrice = double.tryParse(_regularPriceCtrl.text.trim()) ?? 0.0;
    final unitLabel =
        _unitCtrl.text.trim().isEmpty ? 'piece' : _unitCtrl.text.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _step2Label,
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
                      labelText: 'Price (₹) *', border: OutlineInputBorder()),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _unitCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                      labelText: 'Sold Per *',
                      hintText: 'e.g. piece, bag, load',
                      border: OutlineInputBorder()),
                ),
              ),
            ],
          ),
          if (regPrice > 0) ...[
            const SizedBox(height: 6),
            Text(
              'Customers will see: ₹${_computedFinalPrice.toStringAsFixed(2)} per $unitLabel',
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.successGreen,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 12),
          ResponsiveRowColumn(
            spacing: 12,
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _discountType,
                  decoration: const InputDecoration(
                      labelText: 'Discount', border: OutlineInputBorder()),
                  items: const [
                    DropdownMenuItem(value: 'none', child: Text('No Discount')),
                    DropdownMenuItem(value: 'percentage', child: Text('% Off')),
                    DropdownMenuItem(value: 'fixed', child: Text('₹ Off')),
                  ],
                  onChanged: (v) => setState(() => _discountType = v ?? 'none'),
                ),
              ),
              if (_discountType != 'none')
                Expanded(
                  child: TextField(
                    controller: _discountValCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: _discountType == 'percentage'
                          ? 'Discount (%)'
                          : 'Discount Amount (₹)',
                      border: const OutlineInputBorder(),
                    ),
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
                  initialValue: _stockTrackingMode == 'untracked'
                      ? 'tracked'
                      : _stockTrackingMode,
                  isExpanded: true,
                  decoration: _modernDecoration(labelText: 'Stock Mode'),
                  items: const [
                    DropdownMenuItem(
                        value: 'tracked',
                        child: Text('Tracked Inventory',
                            overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(
                        value: 'unlimited',
                        child: Text('Unlimited (Made to Order)',
                            overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) =>
                      setState(() => _stockTrackingMode = v ?? 'tracked'),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _moqCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: _modernDecoration(labelText: 'Minimum Order'),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _maxOrderQtyCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration:
                      _modernDecoration(labelText: 'Max Order (Optional)'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ResponsiveRowColumn(
            spacing: 12,
            children: [
              if (_stockTrackingMode != 'unlimited')
                Expanded(
                  child: TextField(
                    controller: _stockCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: _modernDecoration(
                      labelText: 'Available Stock ($unitLabel) *',
                      hintText: 'e.g. 5000',
                    ),
                  ),
                ),
              if (_stockTrackingMode != 'unlimited')
                Expanded(
                  child: TextField(
                    controller: _lowStockThresholdCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: _modernDecoration(
                      labelText: 'Low-Stock Warning (Optional)',
                      hintText: 'Auto default by unit (0 = mute)',
                    ),
                  ),
                ),
              Expanded(
                child: TextField(
                  controller: _quantityStepCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: _modernDecoration(
                    labelText: 'Qty Step ($unitLabel)',
                    hintText: 'e.g. 1 or 50',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildVendorLotBuilder(unitLabel),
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
                      labelText: 'Service Price (₹) *',
                      border: OutlineInputBorder()),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _slotDurationCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'Duration (minutes)',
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
                      labelText: 'Bookings per Time Slot',
                      border: OutlineInputBorder()),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _advanceDaysCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'Book Ahead Limit (days)',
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
                labelText: 'How Do You Price This?',
                border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(
                  value: 'quotation_required',
                  child: Text('Give Quote After Enquiry')),
              DropdownMenuItem(
                  value: 'starting_price',
                  child: Text('Show Starting Price + Quote')),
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
                labelText: 'Areas You Serve', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _customerInfoReqCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
                labelText: 'Details You Need From Customer',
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
                      labelText: 'Charged Per', border: OutlineInputBorder()),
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
          ResponsiveRowColumn(
            spacing: 12,
            children: [
              Expanded(
                child: TextField(
                  controller: _stockCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'Fleet Units Available *',
                      hintText: 'e.g. 3',
                      border: OutlineInputBorder()),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: _lowStockThresholdCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'Low-Fleet Alert (Optional)',
                      border: OutlineInputBorder()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _securityDepositCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
                labelText: 'Refundable Deposit (₹)',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _rentalRulesCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
                labelText: 'Rental Rules (Optional)',
                border: OutlineInputBorder()),
          ),
        ],
        const SizedBox(height: 12),
        Material(
          color: Colors.transparent,
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            activeThumbColor: AppTheme.successGreen,
            activeTrackColor: AppTheme.successBorder,
            title:
                Text(availabilityLabel, style: const TextStyle(fontSize: 13)),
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
        const Text('Delivery & Extra Services',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text(
          'Choose which extra services you offer with this item.',
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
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
          final adminFixedPrice =
              (mapping['admin_fixed_price'] as num?)?.toDouble() ?? 0.0;
          final isMandatory = mapping['is_mandatory'] == true;
          final allowInc = mapping['allow_vendor_inclusion'] != false;
          final allowOpt = mapping['allow_vendor_optional'] != false;
          final allowExcl = mapping['allow_exclusion'] != false && !isMandatory;
          final allowCust = mapping['allow_customer_arranged'] != false &&
              (isMandatory || !allowExcl || mode == 'CUSTOMER_ARRANGED');

          String helperText;
          if (mode == 'INCLUDED_IN_BASE') {
            helperText =
                'Included in the item\'s base price. Customer pays ₹0 extra.';
          } else if (mode == 'OPTIONAL_ADDON') {
            if (priceControl == 'ADMIN_FIXED') {
              helperText =
                  'Fixed price set by DODO: ₹${adminFixedPrice.toStringAsFixed(2)}';
            } else if (priceControl == 'FREE') {
              helperText = 'Optional extra provided at ₹0 additional charge.';
            } else {
              helperText = 'Customer can add this for an extra charge.';
            }
          } else if (mode == 'CUSTOMER_ARRANGED') {
            helperText = 'Customer arranges this on their own.';
          } else {
            helperText = 'Not offered for this item.';
          }

          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(name,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 14)),
                    ),
                    if ((comp['pricing_type']?.toString() ?? '').isNotEmpty)
                      Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceMuted,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        child: Text(
                          switch (comp['pricing_type']?.toString()) {
                            'distance_matrix' => 'Per KM',
                            'unit_multiplier' => 'Per Unit',
                            'tiered_slab' => 'Tiered',
                            'custom_quote' => 'Custom Quote',
                            _ => 'Flat Fee',
                          },
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    if (isMandatory)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.warningBg,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppTheme.warningBorder),
                        ),
                        child: const Text(
                          'Required',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.warningAmber,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (allowInc)
                      _buildModeChoiceChip(
                        label: 'Included in Price',
                        selected: mode == 'INCLUDED_IN_BASE',
                        selectedColor: AppTheme.successGreen,
                        selectedBg: AppTheme.successBg,
                        selectedBorder: AppTheme.successBorder,
                        onSelected: () => setState(
                            () => st['offering_mode'] = 'INCLUDED_IN_BASE'),
                      ),
                    if (allowOpt)
                      _buildModeChoiceChip(
                        label: 'Extra Charge',
                        selected: mode == 'OPTIONAL_ADDON',
                        selectedColor: AppTheme.infoBlue,
                        selectedBg: AppTheme.infoBg,
                        selectedBorder: AppTheme.infoBorder,
                        onSelected: () => setState(
                            () => st['offering_mode'] = 'OPTIONAL_ADDON'),
                      ),
                    if (allowCust)
                      _buildModeChoiceChip(
                        label: 'Customer Arranges',
                        selected: mode == 'CUSTOMER_ARRANGED',
                        selectedColor: AppTheme.warningAmber,
                        selectedBg: AppTheme.warningBg,
                        selectedBorder: AppTheme.warningBorder,
                        onSelected: () => setState(
                            () => st['offering_mode'] = 'CUSTOMER_ARRANGED'),
                      ),
                    if (allowExcl)
                      _buildModeChoiceChip(
                        label: 'Not Available',
                        selected: mode == 'NOT_OFFERED',
                        selectedColor: AppTheme.textSecondary,
                        selectedBg: AppTheme.surfaceMuted,
                        selectedBorder: AppTheme.borderSubtle,
                        onSelected: () =>
                            setState(() => st['offering_mode'] = 'NOT_OFFERED'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  helperText,
                  style: const TextStyle(
                      fontSize: 11.5, color: AppTheme.textSecondary),
                ),
                if (mode == 'OPTIONAL_ADDON' &&
                    priceControl == 'VENDOR_CONFIGURED') ...[
                  const SizedBox(height: 10),
                  Builder(builder: (_) {
                    final pType =
                        comp['pricing_type']?.toString() ?? 'fixed_flat';
                    final showVariableRate = pType == 'distance_matrix' ||
                        pType == 'unit_multiplier' ||
                        pType == 'tiered_slab';
                    final baseField = TextField(
                      controller: st['base_fee_ctrl'] as TextEditingController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: showVariableRate
                            ? 'Base Fee (₹, optional)'
                            : 'Extra Charge (₹)',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    );
                    if (!showVariableRate) return baseField;
                    final rateLabel = pType == 'distance_matrix'
                        ? 'Per KM Rate (₹)'
                        : 'Per Unit Rate (₹)';
                    return ResponsiveRowColumn(
                      spacing: 10,
                      children: [
                        Expanded(child: baseField),
                        Expanded(
                          child: TextField(
                            controller:
                                st['rate_ctrl'] as TextEditingController,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: rateLabel,
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              ],
            ),
          );
        }),
      ],
    );
  }

  String _formatReviewPrice() {
    if (_selectedListingType == 'direct_enquiry') {
      if (_enquiryPricingMethod == 'starting_price' &&
          _computedFinalPrice > 0) {
        return 'Starts at ₹${_computedFinalPrice.toStringAsFixed(2)}';
      }
      return 'Custom Quote';
    }
    final unit = _unitCtrl.text.trim().isEmpty
        ? (_selectedListingType == 'rental' ? _rentalDuration : 'piece')
        : _unitCtrl.text.trim();
    return '₹${_computedFinalPrice.toStringAsFixed(2)} / $unit';
  }

  String _formatComponentsReviewSummary() {
    final activeParts = <String>[];
    for (final c in _previewComponents) {
      final mode = c['offering_mode']?.toString() ?? 'NOT_OFFERED';
      if (mode == 'NOT_OFFERED') continue;
      final name = c['name']?.toString() ?? 'Extra';
      final modeLabel = ListingLivePreviewPanel.formatAddonSummary(c);
      activeParts.add('$name ($modeLabel)');
    }
    if (activeParts.isEmpty) return 'None selected';
    return activeParts.join(' · ');
  }

  Widget _buildStep4Review(List<({String id, String label})> steps) {
    final meta = _typeMeta(_selectedListingType);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Review & Submit',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text(
          'Please check your details before submitting.',
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 14),
        _reviewRow('Item Name', _titleCtrl.text.trim(),
            () => setState(() => _currentStep = 0)),
        _reviewRow(
          'Category',
          _selectedSubcategoryNode?['display_path']?.toString() ?? '-',
          () => setState(() => _currentStep = 0),
        ),
        if (_selectedVendorCategoryId != null &&
            _selectedVendorCategoryId!.isNotEmpty)
          _reviewRow(
            'Store Folder',
            buildVendorCategoryOptions(_vendorCategories)
                    .where((o) => o.id == _selectedVendorCategoryId)
                    .map((o) => o.path)
                    .firstOrNull ??
                'Store Folder',
            () => setState(() => _currentStep = 0),
          ),
        _reviewRow('Selling Type', meta['label'] as String,
            () => setState(() => _currentStep = 0)),
        _reviewRow(
          'Price',
          _formatReviewPrice(),
          () => setState(() => _currentStep = 1),
        ),
        if (_hasComponentsStep)
          _reviewRow(
            'Delivery & Extras',
            _formatComponentsReviewSummary(),
            () => setState(() => _currentStep = 2),
          ),
      ],
    );
  }

  Widget _buildModeChoiceChip({
    required String label,
    required bool selected,
    required Color selectedColor,
    required Color selectedBg,
    required Color selectedBorder,
    required VoidCallback onSelected,
  }) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      backgroundColor: AppTheme.white,
      selectedColor: selectedBg,
      checkmarkColor: selectedColor,
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: selected ? selectedColor : AppTheme.textSecondary,
      ),
      side: BorderSide(
        color: selected ? selectedBorder : AppTheme.borderSubtle,
      ),
      onSelected: (_) => onSelected(),
    );
  }

  void _selectSubcategoryById(
    String? val,
    List<Map<String, dynamic>> eligibleNodes,
  ) {
    if (val == null) return;
    final idx = eligibleNodes.indexWhere((n) => n['id']?.toString() == val);
    if (idx < 0) return;
    final match = eligibleNodes[idx];
    final allowed = _permittedTypesForNode(match);
    setState(() {
      _selectedSubcategoryNode = match;
      if (allowed.isNotEmpty && !allowed.contains(_selectedListingType)) {
        _selectedListingType = allowed.first;
      }
      if (widget.existingListing == null) {
        _applyCategoryPresetDefaults(match);
      }
    });
    _loadPermittedComponents(val);
  }

  Widget _reviewRow(String label, String value, VoidCallback onEdit) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        fontSize: 11, color: AppTheme.textSecondary)),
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

class _ServiceCategoryTreePickerDialog extends StatefulWidget {
  final ApiClient apiClient;
  final List<Map<String, dynamic>> mainServices;
  final String? selectedMainServiceId;
  final String? selectedId;
  final List<String> Function(Map<String, dynamic> node) permittedTypesForNode;

  const _ServiceCategoryTreePickerDialog({
    required this.apiClient,
    required this.mainServices,
    required this.selectedMainServiceId,
    required this.selectedId,
    required this.permittedTypesForNode,
  });

  @override
  State<_ServiceCategoryTreePickerDialog> createState() =>
      _ServiceCategoryTreePickerDialogState();
}

class _ServiceCategoryTreePickerDialogState
    extends State<_ServiceCategoryTreePickerDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _expandedIds = {};
  String _query = '';

  @override
  void initState() {
    super.initState();
    _expandFirstTwoLevelsAndSelected();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _expandFirstTwoLevelsAndSelected() {
    void walk(Map<String, dynamic> node, int depth, List<String> ancestors) {
      final id = node['id']?.toString() ?? '';
      if (id.isNotEmpty && depth <= 1) {
        _expandedIds.add(id);
      }
      if (id == widget.selectedId) {
        _expandedIds.addAll(ancestors);
      }
      if (node['children'] is List) {
        for (final c in node['children'] as List) {
          if (c is Map) {
            walk(
              Map<String, dynamic>.from(c),
              depth + 1,
              [...ancestors, if (id.isNotEmpty) id],
            );
          }
        }
      }
    }

    for (final ms in widget.mainServices) {
      walk(ms, 0, const []);
    }
  }

  bool _isSelectable(Map<String, dynamic> node) {
    final catType = node['category_type']?.toString().trim() ?? '';
    final isContainer = catType == 'container' || catType == 'category_only';
    final permitted = widget.permittedTypesForNode(node);
    return !isContainer &&
        (node['allow_listings'] == true || permitted.isNotEmpty);
  }

  bool _subtreeHasSelectableOrMatch(Map<String, dynamic> node, String q) {
    if (node['is_active'] == false) return false;
    final name = node['name']?.toString().toLowerCase() ?? '';
    final selectable = _isSelectable(node);
    if (selectable && (q.isEmpty || name.contains(q))) {
      return true;
    }
    if (node['children'] is List) {
      for (final c in node['children'] as List) {
        if (c is Map &&
            _subtreeHasSelectableOrMatch(Map<String, dynamic>.from(c), q)) {
          return true;
        }
      }
    }
    return false;
  }

  List<Widget> _buildTreeRows(
      Map<String, dynamic> node, int depth, String mainServiceId) {
    if (node['is_active'] == false) return const [];
    final q = _query.trim().toLowerCase();
    if (!_subtreeHasSelectableOrMatch(node, q)) return const [];

    final id = node['id']?.toString() ?? '';
    final name = node['name']?.toString() ?? 'Category';
    final children = (node['children'] is List)
        ? (node['children'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((c) => _subtreeHasSelectableOrMatch(c, q))
            .toList()
        : <Map<String, dynamic>>[];

    final hasChildren = children.isNotEmpty;
    final selectable = _isSelectable(node);
    final isSelected = id.isNotEmpty && id == widget.selectedId;
    final isExpanded = q.isNotEmpty || _expandedIds.contains(id);

    final widgets = <Widget>[
      InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          if (selectable && id.isNotEmpty) {
            Navigator.of(context)
                .pop((mainServiceId: mainServiceId, nodeId: id));
          } else if (hasChildren && id.isNotEmpty) {
            setState(() {
              if (_expandedIds.contains(id)) {
                _expandedIds.remove(id);
              } else {
                _expandedIds.add(id);
              }
            });
          }
        },
        child: Container(
          margin:
              EdgeInsets.only(left: (depth * 16.0).clamp(0.0, 64.0), bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: isSelected
                ? AppTheme.infoBg
                : selectable
                    ? AppTheme.white
                    : AppTheme.surfaceMuted,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected ? AppTheme.infoBlue : AppTheme.borderSubtle,
            ),
          ),
          child: Row(
            children: [
              if (hasChildren)
                InkWell(
                  onTap: id.isEmpty
                      ? null
                      : () {
                          setState(() {
                            if (_expandedIds.contains(id)) {
                              _expandedIds.remove(id);
                            } else {
                              _expandedIds.add(id);
                            }
                          });
                        },
                  child: Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(
                      isExpanded ? Icons.expand_more : Icons.chevron_right,
                      size: 18,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                )
              else
                const SizedBox(width: 24),
              Icon(
                selectable
                    ? Icons.inventory_2_outlined
                    : Icons.folder_open_outlined,
                size: 16,
                color: selectable ? AppTheme.infoBlue : AppTheme.warningAmber,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  name,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selectable ? FontWeight.w600 : FontWeight.w500,
                    color: selectable
                        ? AppTheme.textPrimary
                        : AppTheme.textSecondary,
                  ),
                ),
              ),
              if (selectable)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color:
                        isSelected ? AppTheme.infoBlue : AppTheme.surfaceMuted,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    isSelected ? 'Selected' : 'Select',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color:
                          isSelected ? AppTheme.white : AppTheme.textSecondary,
                    ),
                  ),
                )
              else
                const Text(
                  'Group',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ),
    ];

    if (hasChildren && isExpanded) {
      for (final c in children) {
        widgets.addAll(_buildTreeRows(c, depth + 1, mainServiceId));
      }
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    final singleMode = widget.mainServices.length == 1;
    final rows = <Widget>[];
    for (final ms in widget.mainServices) {
      final msId = ms['id']?.toString() ?? '';
      final msName = ms['name']?.toString() ?? 'Service';
      if (!singleMode &&
          !_subtreeHasSelectableOrMatch(ms, _query.trim().toLowerCase())) {
        continue;
      }
      if (!singleMode) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 6),
            child: Row(
              children: [
                Icon(
                  Icons.layers_outlined,
                  size: 15,
                  color: msId == widget.selectedMainServiceId
                      ? AppTheme.infoBlue
                      : AppTheme.textSecondary,
                ),
                const SizedBox(width: 6),
                Text(
                  msName.toUpperCase(),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: msId == widget.selectedMainServiceId
                        ? AppTheme.infoBlue
                        : AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        );
      }
      final topChildren = (ms['children'] is List)
          ? (ms['children'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];

      if (_isSelectable(ms)) {
        rows.addAll(_buildTreeRows(ms, 0, msId));
      } else {
        for (final c in topChildren) {
          rows.addAll(_buildTreeRows(c, 0, msId));
        }
      }
    }

    final titleText = singleMode
        ? 'Choose ${widget.mainServices.first['name']?.toString() ?? 'Service'} Type'
        : 'Choose Category / Service Type';

    return Dialog(
      backgroundColor: AppTheme.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(Icons.account_tree_outlined,
                      size: 20, color: AppTheme.infoBlue),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      titleText,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const Text(
                'Folders help organize categories. Tap any selectable item below.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: 'Search products or services...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: rows.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'No matching product or service types found.',
                            style: TextStyle(color: AppTheme.textSecondary),
                          ),
                        ),
                      )
                    : ListView(
                        shrinkWrap: true,
                        children: rows,
                      ),
              ),
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceMuted,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Can\'t find your subcategory or item?',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        await showSuggestCategoryDialog(
                          context: context,
                          apiClient: widget.apiClient,
                          approvedMainServices: widget.mainServices,
                          initialMainServiceId: widget.selectedMainServiceId,
                        );
                      },
                      icon:
                          const Icon(Icons.lightbulb_outline_rounded, size: 16),
                      label: const Text('Request New'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.infoBlue,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

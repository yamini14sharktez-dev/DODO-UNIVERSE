import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/admin_badge.dart';
import '../widgets/empty_state_view.dart';

enum CatalogSectionMode { all, mainServices, predefinedServices }

enum _NodeCreationIntent { subcategory, nestedSubcategory, predefinedService }

/// Unified Services Catalogue hub:
/// Displays Main Services, Subcategories, Nested Subcategories, and Predefined
/// Services in a single expandable tree with Active/Archived filtering, search,
/// inline child creation, rules & pricing, component mapping, and sort controls.
class ServicesHubScreen extends StatelessWidget {
  const ServicesHubScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ServicesCategoriesScreen(mode: CatalogSectionMode.all);
  }
}

class ServicesCategoriesScreen extends StatefulWidget {
  final CatalogSectionMode mode;
  const ServicesCategoriesScreen(
      {super.key, this.mode = CatalogSectionMode.all});

  @override
  State<ServicesCategoriesScreen> createState() =>
      _ServicesCategoriesScreenState();
}

class _ServicesCategoriesScreenState extends State<ServicesCategoriesScreen>
    with AdminAutoRefreshMixin {
  final _client = AdminApiClient();
  List<ServiceCategoryItem> _categories = [];
  bool _isLoading = true;
  String? _error;

  // Expansion, Main Service selection, and Search State
  final Set<String> _expandedNodeIds = {};
  String? _selectedMainServiceId;
  bool _showArchivedMainServices = false;
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  Set<AdminSyncTopic> get syncTopics => const {
        AdminSyncTopic.servicesCategories,
      };

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadCategories(silent: silent);

  static String _formatQuantityPresets(dynamic raw) {
    if (raw is! List) return '';
    return raw.map((e) => e.toString()).join(', ');
  }

  static List<num> _parseQuantityPresets(String raw) {
    return raw
        .split(',')
        .map((s) => num.tryParse(s.trim()))
        .whereType<num>()
        .where((n) => n > 0)
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _invalidateCatalogTopics() {
    AdminSyncService.instance.invalidate(const [
      AdminSyncTopic.servicesCategories,
      AdminSyncTopic.dashboardMetrics,
      AdminSyncTopic.homeSections,
    ]);
  }

  Future<void> _loadCategories({bool silent = false}) async {
    if (!silent && _categories.isEmpty) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final list = await _client.getCategories();
      if (mounted) {
        final activeMain = list.where((c) => !c.isArchived).toList();
        final shouldAutoExpand = _expandedNodeIds.isEmpty;
        setState(() {
          _categories = list;
          if (_selectedMainServiceId == null ||
              !activeMain.any((c) => c.id == _selectedMainServiceId)) {
            _selectedMainServiceId =
                activeMain.isNotEmpty ? activeMain.first.id : null;
          }
          // Auto-expand root categories on initial load only (preserve user collapse state on silent refresh)
          if (shouldAutoExpand) {
            for (final c in list) {
              _expandedNodeIds.add(c.id);
            }
          }
          _error = null;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_categories.isEmpty) {
            _error = e.toString().replaceAll('Exception: ', '');
          }
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _confirmAndArchiveMainService(ServiceCategoryItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Archive "${item.name}"?'),
        content: const Text(
          'Archiving hides this Main Service and its entire hierarchy (subcategories, predefined services, and listings) from active Admin, Vendor, and Customer views. Existing orders and child active/inactive states are preserved, and you can restore it anytime.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.archive_outlined, size: 16),
            label: const Text('Archive Main Service'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AdminTheme.black,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _client.archiveMainService(item.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Archived "${item.name}"')),
        );
      }
      _invalidateCatalogTopics();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceAll('Exception: ', '')),
            backgroundColor: AdminTheme.error,
          ),
        );
      }
    }
  }

  Future<void> _restoreMainService(ServiceCategoryItem item) async {
    try {
      await _client.restoreMainService(item.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content:
                  Text('Restored "${item.name}" with previous child statuses')),
        );
      }
      _invalidateCatalogTopics();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceAll('Exception: ', '')),
            backgroundColor: AdminTheme.error,
          ),
        );
      }
    }
  }

  Future<void> _showPermanentDeleteDialog(ServiceCategoryItem item) async {
    CategoryDeleteImpact? impact;
    String? loadError;
    bool isLoading = true;
    bool isDeleting = false;
    final reasonCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (isLoading && impact == null && loadError == null) {
            _client.getCategoryDeleteImpact(item.id).then((res) {
              if (ctx.mounted) {
                setDialogState(() {
                  impact = res;
                  isLoading = false;
                });
              }
            }).catchError((e) {
              if (ctx.mounted) {
                setDialogState(() {
                  loadError = e.toString().replaceAll('Exception: ', '');
                  isLoading = false;
                });
              }
            });
          }

          final canSubmit = !isLoading &&
              impact != null &&
              !isDeleting &&
              reasonCtrl.text.trim().isNotEmpty &&
              confirmCtrl.text.trim().toLowerCase() ==
                  item.name.trim().toLowerCase();

          Widget countRow(String label, int value) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(label, style: const TextStyle(fontSize: 12.5)),
                  Text(
                    '$value',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color:
                          value > 0 ? AdminTheme.error : AdminTheme.textPrimary,
                    ),
                  ),
                ],
              ),
            );
          }

          return AlertDialog(
            title: Row(
              children: [
                const Icon(Icons.warning_amber_rounded,
                    color: AdminTheme.error),
                const SizedBox(width: 8),
                Expanded(child: Text('Permanently Delete "${item.name}"')),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: SingleChildScrollView(
                child: isLoading
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : loadError != null
                        ? Text(loadError!,
                            style: const TextStyle(color: AdminTheme.error))
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AdminTheme.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: AdminTheme.black),
                                ),
                                child: Text(
                                  impact!.hasBusinessRecords
                                      ? 'Historical or vendor business records exist. This Main Service and its entire hierarchy will be irreversibly removed from Admin, Vendor, and Customer views while preserving all orders, bookings, payments, and audit logs.'
                                      : 'No vendor listings or historical orders reference this hierarchy. Physical deletion will remove this Main Service and its unused taxonomy permanently, while preserving an audit record.',
                                  style: TextStyle(
                                      fontSize: 12.5, color: AdminTheme.black),
                                ),
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Dependency Impact Summary',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              const SizedBox(height: 6),
                              countRow('Subcategories & Nested Levels',
                                  impact!.subcategoriesCount),
                              countRow('Predefined Services',
                                  impact!.predefinedServicesCount),
                              countRow('Component Mappings',
                                  impact!.componentMappingsCount),
                              countRow('Dynamic Forms',
                                  impact!.formDefinitionsCount),
                              countRow('Vendor Listings',
                                  impact!.vendorListingsCount),
                              countRow('Vendor Applications',
                                  impact!.vendorApplicationsCount),
                              countRow('Orders & Bookings',
                                  impact!.ordersCount + impact!.bookingsCount),
                              countRow('Payment Records',
                                  impact!.paymentRecordsCount),
                              const SizedBox(height: 14),
                              TextField(
                                controller: reasonCtrl,
                                maxLines: 2,
                                onChanged: (_) => setDialogState(() {}),
                                decoration: const InputDecoration(
                                  labelText: 'Deletion Reason *',
                                  hintText:
                                      'Explain why this Main Service is being permanently deleted',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: confirmCtrl,
                                onChanged: (_) => setDialogState(() {}),
                                decoration: InputDecoration(
                                  labelText: 'Type "${item.name}" to confirm *',
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ],
                          ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isDeleting ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: !canSubmit
                    ? null
                    : () async {
                        setDialogState(() => isDeleting = true);
                        try {
                          await _client.permanentDeleteMainService(
                            item.id,
                            reason: reasonCtrl.text.trim(),
                            confirmName: confirmCtrl.text.trim(),
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text(
                                      'Permanently deleted "${item.name}"')),
                            );
                          }
                          _invalidateCatalogTopics();
                        } catch (e) {
                          setDialogState(() {
                            loadError =
                                e.toString().replaceAll('Exception: ', '');
                            isDeleting = false;
                          });
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AdminTheme.error,
                  foregroundColor: Colors.white,
                ),
                child: Text(isDeleting ? 'Deleting...' : 'Permanently Delete'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _toggleExpanded(String id) {
    setState(() {
      if (_expandedNodeIds.contains(id)) {
        _expandedNodeIds.remove(id);
      } else {
        _expandedNodeIds.add(id);
      }
    });
  }

  void _expandAll() {
    void collectAll(List<ServiceCategoryItem> items) {
      for (final item in items) {
        if (item.children.isNotEmpty) {
          _expandedNodeIds.add(item.id);
          collectAll(item.children);
        }
      }
    }

    setState(() {
      collectAll(_categories);
    });
  }

  void _collapseAll() {
    setState(() {
      _expandedNodeIds.clear();
    });
  }

  bool _matchesSearch(ServiceCategoryItem item, String query) {
    if (query.isEmpty) return true;
    final q = query.toLowerCase();
    if (item.name.toLowerCase().contains(q) ||
        item.slug.toLowerCase().contains(q)) {
      return true;
    }
    for (final child in item.children) {
      if (_matchesSearch(child, query)) return true;
    }
    return false;
  }

  bool _isAncestorInactive(String? parentId) {
    if (parentId == null || parentId.isEmpty) return false;
    final parent = _findCategory(parentId, _categories);
    if (parent == null) return false;
    if (!parent.isActive) return true;
    return _isAncestorInactive(parent.parentId);
  }

  ServiceCategoryItem? _findCategory(
      String id, List<ServiceCategoryItem> items) {
    for (final item in items) {
      if (item.id == id) return item;
      final found = _findCategory(id, item.children);
      if (found != null) return found;
    }
    return null;
  }

  String? _findRootMainServiceId(String? categoryId) {
    if (categoryId == null || categoryId.isEmpty) return null;
    ServiceCategoryItem? current = _findCategory(categoryId, _categories);
    if (current == null) return categoryId;
    while (current != null &&
        current.parentId != null &&
        current.parentId!.isNotEmpty) {
      final parent = _findCategory(current.parentId!, _categories);
      if (parent == null) break;
      current = parent;
    }
    return current?.id ?? categoryId;
  }

  static const List<Map<String, String>> _pricingUnitOptions = [
    {'value': 'piece', 'label': 'piece (Per Piece)'},
    {'value': 'bag', 'label': 'bag (Per Bag)'},
    {'value': 'kg', 'label': 'kg (Per Kilogram)'},
    {'value': 'ton', 'label': 'ton (Per Metric Tonne)'},
    {'value': 'visit', 'label': 'visit (Per Service Visit)'},
    {'value': 'hour', 'label': 'hour (Per Hour)'},
    {'value': 'day', 'label': 'day (Per Day)'},
    {'value': 'trip', 'label': 'trip (Per Trip)'},
    {'value': 'job', 'label': 'job (Per Fixed Job)'},
    {'value': 'km', 'label': 'km (Per Kilometer)'},
    {'value': 'trip', 'label': 'trip (Per Trip)'},
    {'value': 'worker', 'label': 'worker (Per Worker)'},
    {'value': 'shift', 'label': 'shift (Per Shift)'},
    {'value': 'load', 'label': 'load (Per Load)'},
    {'value': 'sqft', 'label': 'sqft (Per Square Foot)'},
    {'value': 'meter', 'label': 'meter (Per Meter)'},
    {'value': 'unit', 'label': 'unit (Fixed Service)'},
  ];

  static const List<Map<String, String>> _listingTemplateOptions = [
    {
      'value': 'material_product',
      'label': 'Material / Product (Stock, Min/Max, Variants)',
    },
    {
      'value': 'transport_vehicle',
      'label': 'Transport / Vehicle (Per km/trip, Base Fare, Load Capacity)',
    },
    {
      'value': 'labour_manpower',
      'label': 'Labour / Manpower (Per worker/hr/day, Crew Size, Shift)',
    },
    {
      'value': 'booking_rental',
      'label': 'Booking / Rental (Hourly/Daily Rate, Slots, Deposit)',
    },
  ];

  /// Shared Selling Unit, Listing Template, and Lot Presets fields used in both category & rules dialogs.
  Widget _buildUnitAndLotFields({
    required String pricingUnit,
    required ValueChanged<String> onUnitChanged,
    required TextEditingController quantityPresetsCtrl,
    String? listingTemplate,
    ValueChanged<String>? onTemplateChanged,
    bool isMainService = false,
  }) {
    final safeUnit = _pricingUnitOptions.any((o) => o['value'] == pricingUnit)
        ? pricingUnit
        : 'piece';
    final safeTemplate = _listingTemplateOptions
            .any((o) => o['value'] == listingTemplate)
        ? listingTemplate!
        : 'material_product';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (onTemplateChanged != null) ...[
          DropdownButtonFormField<String>(
            initialValue: safeTemplate,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Vendor Listing Template *',
              helperText:
                  'Controls which pricing & detail fields vendors see when creating listings under this service.',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: _listingTemplateOptions
                .map(
                  (o) => DropdownMenuItem<String>(
                    value: o['value'],
                    child: Text(o['label']!, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(),
            onChanged: (val) {
              if (val != null) onTemplateChanged(val);
            },
          ),
          const SizedBox(height: 12),
        ],
        DropdownButtonFormField<String>(
          initialValue: safeUnit,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Selling Unit (Measure) *',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: _pricingUnitOptions
              .map(
                (o) => DropdownMenuItem<String>(
                  value: o['value'],
                  child: Text(o['label']!),
                ),
              )
              .toList(),
          onChanged: (val) {
            if (val != null) onUnitChanged(val);
          },
        ),
        if (isMainService) ...[
          const SizedBox(height: 10),
          TextField(
            controller: quantityPresetsCtrl,
            decoration: const InputDecoration(
              labelText: 'Lot Option (Optional)',
              hintText: 'e.g. 100 or 100, 500',
              helperText:
                  'Only the lot number(s) set here are shown to customers for this Main Service.',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _showCategoryDialog({
    ServiceCategoryItem? existing,
    String? parentId,
    String? parentName,
    _NodeCreationIntent? creationIntent,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final slugCtrl = TextEditingController(text: existing?.slug ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final isRootMainService = existing?.parentId == null && parentId == null;
    final isMainServiceDialog = isRootMainService;
    String categoryType = isMainServiceDialog
        ? 'container'
        : (existing?.categoryType ??
            (creationIntent == _NodeCreationIntent.predefinedService
                ? 'product_category'
                : 'container'));
    if (categoryType == 'category_only') {
      categoryType = 'container';
    }
    bool allowListings = isMainServiceDialog
        ? false
        : (existing?.allowListings ?? (categoryType != 'container'));
    final Set<String> permittedListingTypes = {
      ...(existing?.permittedListingTypes ?? const <String>[]),
    };
    List<String> defaultPermittedFor(String catType) {
      switch (catType) {
        case 'bookable_service':
        case 'appointment_booking':
          return ['appointment_booking'];
        case 'direct_enquiry':
          return ['direct_enquiry'];
        case 'rental':
          return ['rental'];
        case 'product_installation':
          return ['product_installation'];
        case 'hybrid':
          return [
            'product_installation',
            'direct_order',
            'appointment_booking'
          ];
        case 'direct_order':
        case 'product_category':
          return ['direct_order'];
        default:
          return [];
      }
    }

    if (permittedListingTypes.isEmpty &&
        categoryType != 'container' &&
        categoryType != 'category_only') {
      permittedListingTypes.addAll(defaultPermittedFor(categoryType));
    }
    final effectiveParentId = parentId ?? existing?.parentId;
    final parentIsInactive = _isAncestorInactive(effectiveParentId);
    bool isActive = parentIsInactive ? false : (existing?.isActive ?? true);

    // Booking rules controllers
    final existingRules = existing?.bookingRules ?? {};
    final slotDurationCtrl = TextEditingController(
        text: (existingRules['slot_duration_minutes'] ?? 60).toString());
    final bufferCtrl = TextEditingController(
        text: (existingRules['buffer_minutes'] ?? 15).toString());
    final maxDaysCtrl = TextEditingController(
        text: (existingRules['max_advance_booking_days'] ?? 90).toString());
    final minHoursCtrl = TextEditingController(
        text: (existingRules['min_advance_booking_hours'] ?? 1).toString());
    final cancelHoursCtrl = TextEditingController(
        text: (existingRules['cancellation_lead_hours'] ?? 2).toString());
    final rescheduleLimitCtrl = TextEditingController(
        text: (existingRules['reschedule_limit'] ?? 3).toString());

    // Selling Unit, Listing Template & Lot Preset defaults (Vendors set price, stock & MOQ per item)
    String pricingUnit = existingRules['pricing_unit']?.toString() ?? 'piece';
    String listingTemplate =
        existingRules['listing_template']?.toString() ?? 'material_product';
    final quantityPresetsCtrl = TextEditingController(
        text: _formatQuantityPresets(existingRules['quantity_presets']));
    final imageUrlCtrl =
        TextEditingController(text: existing?.effectiveImageUrl ?? '');
    bool isUploadingImage = false;
    String? imageUploadError;
    bool showSlugField = false;
    bool showPermittedOverrides = false;
    bool showPricingSection = isRootMainService ||
        (existingRules['quantity_presets'] is List &&
            (existingRules['quantity_presets'] as List).isNotEmpty);
    bool showImageSection = isMainServiceDialog ||
        (existing?.effectiveImageUrl?.isNotEmpty == true);

    // Fetch mapped service components from the root Main Service
    List<Map<String, dynamic>> mappedComponents = [];
    final rootMainServiceId =
        _findRootMainServiceId(parentId ?? existing?.parentId ?? existing?.id);
    final rootMainService = rootMainServiceId != null
        ? _findCategory(rootMainServiceId, _categories)
        : null;
    final rootName = rootMainService?.name ??
        (existing?.name ?? parentName ?? 'Main Service');
    if (rootMainServiceId != null) {
      try {
        mappedComponents =
            await _client.getComponentsForService(rootMainServiceId);
      } catch (_) {}
    }

    final savedServiceComponents = (existingRules['service_components'] is List)
        ? List<Map<String, dynamic>>.from(
            (existingRules['service_components'] as List)
                .map((e) => Map<String, dynamic>.from(e as Map)))
        : <Map<String, dynamic>>[];
    final excludedIdSet = <String>{
      if (existingRules['excluded_component_ids'] is List)
        ...(existingRules['excluded_component_ids'] as List)
            .map((e) => e.toString()),
      for (final s in savedServiceComponents)
        if (s['is_enabled'] == false && s['component_id'] != null)
          s['component_id'].toString(),
    };

    // Component inheritance state: compId -> { 'enabled': bool, 'component_data': Map }
    final Map<String, Map<String, dynamic>> componentConfigs = {};
    for (final c in mappedComponents) {
      final compId = c['component_id']?.toString() ?? c['id']?.toString() ?? '';
      if (compId.isEmpty) continue;

      componentConfigs[compId] = {
        'component_data': c,
        'enabled': !excludedIdSet.contains(compId),
      };
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          return AlertDialog(
            title: Text(existing == null
                ? (parentName != null
                    ? 'Add Inside "$parentName"'
                    : 'New Main Service')
                : 'Edit "${existing.name}"'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!isMainServiceDialog) ...[
                        // Clear 2-mode selector: Folder (can nest N levels) vs Final Service with Cost (no children)
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () {
                                  setDialogState(() {
                                    categoryType = 'container';
                                    allowListings = false;
                                    permittedListingTypes.clear();
                                  });
                                },
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: (categoryType == 'container' ||
                                            categoryType == 'category_only')
                                        ? AdminTheme.infoBg
                                        : AdminTheme.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: (categoryType == 'container' ||
                                              categoryType == 'category_only')
                                          ? AdminTheme.info
                                          : AdminTheme.border,
                                      width: (categoryType == 'container' ||
                                              categoryType == 'category_only')
                                          ? 1.5
                                          : 1,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            Icons.folder_outlined,
                                            size: 16,
                                            color:
                                                (categoryType == 'container' ||
                                                        categoryType ==
                                                            'category_only')
                                                    ? AdminTheme.info
                                                    : AdminTheme.textSecondary,
                                          ),
                                          const SizedBox(width: 6),
                                          const Text(
                                            'Subcategory',
                                            style: TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 13),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      const Text(
                                        'Folder · can have nested subcategories',
                                        style: TextStyle(
                                            fontSize: 11,
                                            color: AdminTheme.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: InkWell(
                                onTap: () {
                                  setDialogState(() {
                                    if (categoryType == 'container' ||
                                        categoryType == 'category_only') {
                                      categoryType = 'bookable_service';
                                    }
                                    allowListings = true;
                                    if (permittedListingTypes.isEmpty) {
                                      permittedListingTypes.addAll(
                                          defaultPermittedFor(categoryType));
                                    }
                                  });
                                },
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: (categoryType != 'container' &&
                                            categoryType != 'category_only')
                                        ? AdminTheme.successBg
                                        : AdminTheme.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: (categoryType != 'container' &&
                                              categoryType != 'category_only')
                                          ? AdminTheme.success
                                          : AdminTheme.border,
                                      width: (categoryType != 'container' &&
                                              categoryType != 'category_only')
                                          ? 1.5
                                          : 1,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            Icons.sell_outlined,
                                            size: 16,
                                            color:
                                                (categoryType != 'container' &&
                                                        categoryType !=
                                                            'category_only')
                                                    ? AdminTheme.success
                                                    : AdminTheme.textSecondary,
                                          ),
                                          const SizedBox(width: 6),
                                          const Text(
                                            'Service / Product',
                                            style: TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 13),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      const Text(
                                        'Final item with cost · no subcategories',
                                        style: TextStyle(
                                            fontSize: 11,
                                            color: AdminTheme.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      TextField(
                        controller: nameCtrl,
                        onChanged: (val) {
                          if (existing == null) {
                            slugCtrl.text = val
                                .toLowerCase()
                                .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
                                .replaceAll(RegExp(r'^-|-$'), '');
                            setDialogState(() {});
                          }
                        },
                        decoration: InputDecoration(
                          labelText: isMainServiceDialog
                              ? 'Main Service Name *'
                              : (categoryType == 'container' ||
                                      categoryType == 'category_only')
                                  ? 'Subcategory Name *'
                                  : 'Service / Product Name *',
                        ),
                      ),
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: InkWell(
                          onTap: () => setDialogState(
                              () => showSlugField = !showSlugField),
                          borderRadius: BorderRadius.circular(6),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 4),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  showSlugField
                                      ? Icons.expand_less
                                      : Icons.link_rounded,
                                  size: 14,
                                  color: AdminTheme.info,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  showSlugField
                                      ? 'Hide URL Slug'
                                      : 'Slug: ${slugCtrl.text.trim().isEmpty ? '(auto-generated)' : slugCtrl.text.trim()} · Edit',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AdminTheme.info,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (showSlugField) ...[
                        const SizedBox(height: 8),
                        TextField(
                          controller: slugCtrl,
                          decoration: const InputDecoration(
                            labelText: 'URL Slug *',
                            helperText:
                                'Auto-generated from name unless customized',
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      TextField(
                        controller: descCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                            labelText: 'Description (optional)'),
                      ),
                      if (!isMainServiceDialog &&
                          categoryType != 'container' &&
                          categoryType != 'category_only') ...[
                        const SizedBox(height: 16),
                        DropdownButtonFormField<String>(
                          initialValue: const [
                            'product_category',
                            'bookable_service',
                            'hybrid'
                          ].contains(categoryType)
                              ? categoryType
                              : 'bookable_service',
                          decoration: const InputDecoration(
                              labelText: 'Service / Product Type'),
                          items: const [
                            DropdownMenuItem(
                                value: 'bookable_service',
                                child: Text('Bookable Service (Time slots)')),
                            DropdownMenuItem(
                                value: 'product_category',
                                child: Text('Product (Goods, MOQ)')),
                            DropdownMenuItem(
                                value: 'hybrid',
                                child: Text('Hybrid (Goods & Onsite Service)')),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setDialogState(() {
                                categoryType = val;
                                allowListings = true;
                                permittedListingTypes
                                  ..clear()
                                  ..addAll(defaultPermittedFor(categoryType));
                              });
                            }
                          },
                        ),
                      ],

                      if (categoryType != 'container' &&
                          categoryType != 'category_only') ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AdminTheme.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              InkWell(
                                onTap: () => setDialogState(() =>
                                    showPermittedOverrides =
                                        !showPermittedOverrides),
                                child: Row(
                                  children: [
                                    const Icon(Icons.storefront_outlined,
                                        size: 15,
                                        color: AdminTheme.textSecondary),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Vendor Selling Modes (${permittedListingTypes.length} selected)',
                                        style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                    Text(
                                      showPermittedOverrides
                                          ? 'Done'
                                          : 'Customize',
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          color: AdminTheme.info,
                                          fontWeight: FontWeight.w600),
                                    ),
                                    Icon(
                                      showPermittedOverrides
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                      size: 18,
                                      color: AdminTheme.textSecondary,
                                    ),
                                  ],
                                ),
                              ),
                              if (showPermittedOverrides) ...[
                                const SizedBox(height: 8),
                                const Text(
                                  'Choose which listing modes vendors may use here:',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: AdminTheme.textSecondary),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    for (final opt in const [
                                      {
                                        'key': 'direct_order',
                                        'label': 'Product'
                                      },
                                      {
                                        'key': 'appointment_booking',
                                        'label': 'Bookable Service'
                                      },
                                      {
                                        'key': 'direct_enquiry',
                                        'label': 'Enquiry'
                                      },
                                      {'key': 'rental', 'label': 'Rental'},
                                      {
                                        'key': 'product_installation',
                                        'label': 'Product + Setup'
                                      },
                                    ])
                                      FilterChip(
                                        label: Text(
                                          opt['label']!,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: permittedListingTypes
                                                    .contains(opt['key'])
                                                ? AdminTheme.white
                                                : AdminTheme.textPrimary,
                                          ),
                                        ),
                                        selected: permittedListingTypes
                                            .contains(opt['key']),
                                        selectedColor: AdminTheme.black,
                                        checkmarkColor: AdminTheme.white,
                                        onSelected: (selected) {
                                          setDialogState(() {
                                            if (selected) {
                                              permittedListingTypes
                                                  .add(opt['key']!);
                                            } else {
                                              permittedListingTypes
                                                  .remove(opt['key']!);
                                            }
                                          });
                                        },
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],

                      // Pricing & Ordering Configuration Card (Main Service Lot Option + Selling Unit)
                      if (isRootMainService ||
                          categoryType != 'container') ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AdminTheme.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AdminTheme.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              InkWell(
                                onTap: () => setDialogState(() =>
                                    showPricingSection = !showPricingSection),
                                child: Row(
                                  children: [
                                    const Icon(Icons.payments_outlined,
                                        size: 16, color: AdminTheme.pine700),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            isRootMainService
                                                ? 'Selling Unit & Lot Option (Optional)'
                                                : 'Selling Unit (Optional)',
                                            style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13),
                                          ),
                                          Text(
                                            isRootMainService &&
                                                    quantityPresetsCtrl.text
                                                        .trim()
                                                        .isNotEmpty
                                                ? 'Unit: $pricingUnit · Lot: ${quantityPresetsCtrl.text.trim()}'
                                                : 'Unit: $pricingUnit',
                                            style: const TextStyle(
                                                fontSize: 11,
                                                color:
                                                    AdminTheme.textSecondary),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      showPricingSection
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                      size: 18,
                                      color: AdminTheme.textSecondary,
                                    ),
                                  ],
                                ),
                              ),
                              if (showPricingSection) ...[
                                const SizedBox(height: 12),
                                _buildUnitAndLotFields(
                                  pricingUnit: pricingUnit,
                                  onUnitChanged: (val) =>
                                      setDialogState(() => pricingUnit = val),
                                  quantityPresetsCtrl: quantityPresetsCtrl,
                                  listingTemplate: listingTemplate,
                                  onTemplateChanged: (val) => setDialogState(
                                      () => listingTemplate = val),
                                  isMainService: isRootMainService,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],

                      // Universal Category / Subcategory / Service Image Upload & Preview (Admin-only)
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AdminTheme.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            InkWell(
                              onTap: () => setDialogState(
                                  () => showImageSection = !showImageSection),
                              child: Row(
                                children: [
                                  const Icon(Icons.image_outlined,
                                      size: 16,
                                      color: AdminTheme.textSecondary),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      imageUrlCtrl.text.trim().isNotEmpty
                                          ? 'Category Image (Added)'
                                          : 'Category / Service Image (Optional)',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13),
                                    ),
                                  ),
                                  Icon(
                                    showImageSection
                                        ? Icons.expand_less
                                        : Icons.expand_more,
                                    size: 18,
                                    color: AdminTheme.textSecondary,
                                  ),
                                ],
                              ),
                            ),
                            if (showImageSection) ...[
                              const SizedBox(height: 4),
                              const Text(
                                'Shown on Customer Home, Explore, and Vendor Catalog. Supports JPG, PNG, WebP (max 5 MB).',
                                style: TextStyle(
                                    fontSize: 11.5,
                                    color: AdminTheme.textSecondary),
                              ),
                              if (imageUploadError != null) ...[
                                const SizedBox(height: 8),
                                Text(
                                  imageUploadError!,
                                  style: const TextStyle(
                                      color: AdminTheme.error, fontSize: 12),
                                ),
                              ],
                              const SizedBox(height: 12),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 92,
                                    height: 92,
                                    decoration: BoxDecoration(
                                      color: AdminTheme.white,
                                      borderRadius: BorderRadius.circular(10),
                                      border:
                                          Border.all(color: AdminTheme.black),
                                    ),
                                    child: imageUrlCtrl.text.trim().isNotEmpty
                                        ? ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(9),
                                            child: Image.network(
                                              imageUrlCtrl.text.trim(),
                                              width: 92,
                                              height: 92,
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, __, ___) =>
                                                  const Center(
                                                child: Icon(
                                                    Icons.broken_image_outlined,
                                                    color: AdminTheme.black),
                                              ),
                                            ),
                                          )
                                        : const Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                  Icons
                                                      .image_not_supported_outlined,
                                                  color: AdminTheme.black,
                                                  size: 24),
                                              SizedBox(height: 4),
                                              Text('No Image',
                                                  style: TextStyle(
                                                      fontSize: 10,
                                                      color: AdminTheme.black)),
                                            ],
                                          ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            ElevatedButton.icon(
                                              icon: Icon(
                                                isUploadingImage
                                                    ? Icons
                                                        .hourglass_top_rounded
                                                    : (imageUrlCtrl.text
                                                            .trim()
                                                            .isNotEmpty
                                                        ? Icons
                                                            .swap_horiz_rounded
                                                        : Icons
                                                            .upload_file_outlined),
                                                size: 16,
                                              ),
                                              label: Text(
                                                isUploadingImage
                                                    ? 'Uploading...'
                                                    : (imageUrlCtrl.text
                                                            .trim()
                                                            .isNotEmpty
                                                        ? 'Replace Image'
                                                        : 'Upload Image'),
                                              ),
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor:
                                                    AdminTheme.pine700,
                                                foregroundColor: Colors.white,
                                              ),
                                              onPressed: isUploadingImage
                                                  ? null
                                                  : () async {
                                                      final picked =
                                                          await FilePicker
                                                              .pickFile(
                                                        type: FileType.custom,
                                                        allowedExtensions: const [
                                                          'jpg',
                                                          'jpeg',
                                                          'png',
                                                          'webp'
                                                        ],
                                                      );
                                                      if (picked == null)
                                                        return;
                                                      final bytes = await picked
                                                          .readAsBytes();
                                                      if (bytes.isEmpty) {
                                                        setDialogState(() {
                                                          imageUploadError =
                                                              'Could not read selected image file.';
                                                        });
                                                        return;
                                                      }
                                                      setDialogState(() {
                                                        isUploadingImage = true;
                                                        imageUploadError = null;
                                                      });
                                                      try {
                                                        final uploadedUrl =
                                                            await _client
                                                                .uploadAdminImage(
                                                          filename: picked.name,
                                                          bytes: bytes,
                                                          folder: 'categories',
                                                        );
                                                        setDialogState(() {
                                                          imageUrlCtrl.text =
                                                              uploadedUrl;
                                                          isUploadingImage =
                                                              false;
                                                        });
                                                      } catch (e) {
                                                        setDialogState(() {
                                                          isUploadingImage =
                                                              false;
                                                          imageUploadError = e
                                                              .toString()
                                                              .replaceAll(
                                                                  'Exception: ',
                                                                  '');
                                                        });
                                                      }
                                                    },
                                            ),
                                            if (imageUrlCtrl.text
                                                .trim()
                                                .isNotEmpty)
                                              OutlinedButton.icon(
                                                icon: const Icon(
                                                    Icons.delete_outline,
                                                    size: 16),
                                                label: const Text('Remove'),
                                                style: OutlinedButton.styleFrom(
                                                  foregroundColor:
                                                      AdminTheme.error,
                                                  side: const BorderSide(
                                                      color: AdminTheme.error),
                                                ),
                                                onPressed: isUploadingImage
                                                    ? null
                                                    : () => setDialogState(() {
                                                          imageUrlCtrl.clear();
                                                          imageUploadError =
                                                              null;
                                                        }),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 10),
                                        TextField(
                                          controller: imageUrlCtrl,
                                          onChanged: (_) =>
                                              setDialogState(() {}),
                                          decoration: const InputDecoration(
                                            labelText:
                                                'Image URL (auto-filled on upload, or paste URL)',
                                            hintText: 'https://...',
                                            border: OutlineInputBorder(),
                                            isDense: true,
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

                      if (categoryType != 'container') ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AdminTheme.pine50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AdminTheme.pine100),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.hub_outlined,
                                      size: 18, color: AdminTheme.pine700),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Service Components (${mappedComponents.length})',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13,
                                              color: AdminTheme.pine800),
                                        ),
                                        Text(
                                          'Inherited from Main Service: "$rootName"',
                                          style: const TextStyle(
                                              fontSize: 11,
                                              color: AdminTheme.textSecondary),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              if (mappedComponents.isEmpty)
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: AdminTheme.black),
                                  ),
                                  child: Text(
                                    'No service components (Transport, Loading, etc.) are mapped to "$rootName" yet.\nTo map components to "$rootName", use the modular components option on "$rootName" in the catalog.',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: AdminTheme.textSecondary,
                                        fontStyle: FontStyle.italic),
                                  ),
                                )
                              else ...[
                                const Text(
                                  'Inherited automatically from Main Service. Uncheck any component that does not apply to this item (vendors set their own rates when creating listings):',
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      color: AdminTheme.textSecondary),
                                ),
                                const SizedBox(height: 10),
                                ...mappedComponents.map((c) {
                                  final compId =
                                      c['component_id']?.toString() ??
                                          c['id']?.toString() ??
                                          '';
                                  final cfg = componentConfigs[compId] ??
                                      {
                                        'enabled': true,
                                      };
                                  final isEnabled = cfg['enabled'] == true;
                                  final compMap = (c['component'] is Map)
                                      ? (c['component'] as Map)
                                      : null;
                                  final name = compMap?['display_name'] ??
                                      compMap?['component_key'] ??
                                      c['component_name'] ??
                                      c['display_name'] ??
                                      c['name'] ??
                                      'Component';
                                  final pType = (compMap?['pricing_type'] ??
                                          c['pricing_type'] ??
                                          '')
                                      .toString();
                                  final pTypeLabel = switch (pType) {
                                    'distance_matrix' => 'Per KM',
                                    'unit_multiplier' => 'Per Unit',
                                    'tiered_slab' => 'Tiered',
                                    'custom_quote' => 'Quote',
                                    'fixed_flat' => 'Flat Fee',
                                    _ => '',
                                  };

                                  IconData getComponentIcon(String compTitle) {
                                    final lower = compTitle.toLowerCase();
                                    if (lower.contains('transport') ||
                                        lower.contains('vehicle') ||
                                        lower.contains('deliver')) {
                                      return Icons.local_shipping_outlined;
                                    } else if (lower.contains('driver') ||
                                        lower.contains('chauffeur')) {
                                      return Icons.person_pin_outlined;
                                    } else if (lower.contains('load') ||
                                        lower.contains('pack')) {
                                      return Icons.inventory_2_outlined;
                                    } else if (lower.contains('labor') ||
                                        lower.contains('mechanic') ||
                                        lower.contains('install')) {
                                      return Icons.build_outlined;
                                    }
                                    return Icons.extension_outlined;
                                  }

                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: isEnabled
                                          ? Colors.white
                                          : Colors.grey.shade100,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: isEnabled
                                            ? AdminTheme.pine700
                                            : AdminTheme.border,
                                        width: isEnabled ? 1.3 : 1,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Checkbox(
                                          value: isEnabled,
                                          activeColor: AdminTheme.pine700,
                                          onChanged: (val) {
                                            setDialogState(() {
                                              cfg['enabled'] = val ?? false;
                                            });
                                          },
                                        ),
                                        Icon(getComponentIcon(name.toString()),
                                            size: 16,
                                            color: isEnabled
                                                ? AdminTheme.pine700
                                                : AdminTheme.textSecondary),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            name.toString(),
                                            style: TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 12.5,
                                              color: isEnabled
                                                  ? AdminTheme.textPrimary
                                                  : AdminTheme.textSecondary,
                                              decoration: isEnabled
                                                  ? null
                                                  : TextDecoration.lineThrough,
                                            ),
                                          ),
                                        ),
                                        if (pTypeLabel.isNotEmpty)
                                          Container(
                                            margin:
                                                const EdgeInsets.only(right: 6),
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: AdminTheme.infoBg,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              pTypeLabel,
                                              style: const TextStyle(
                                                  fontSize: 10,
                                                  color: AdminTheme.info,
                                                  fontWeight: FontWeight.w600),
                                            ),
                                          ),
                                        if (c['is_mandatory'] == true)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: AdminTheme.warningBg,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: const Text('Mandatory',
                                                style: TextStyle(
                                                    fontSize: 10,
                                                    color: AdminTheme.warning,
                                                    fontWeight:
                                                        FontWeight.bold)),
                                          ),
                                      ],
                                    ),
                                  );
                                }),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        SwitchListTile(
                          title: const Text(
                              'Allow Vendor Listings & Component Fulfillment',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600)),
                          subtitle: const Text(
                              'Permits vendors to create listings and set pricing for this service and its mapped components',
                              style: TextStyle(fontSize: 11)),
                          value: allowListings,
                          onChanged: (val) =>
                              setDialogState(() => allowListings = val),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ],
                      if (parentIsInactive) ...[
                        Container(
                          padding: const EdgeInsets.all(10),
                          margin: const EdgeInsets.only(top: 8, bottom: 8),
                          decoration: BoxDecoration(
                            color: AdminTheme.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AdminTheme.black),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.info_outline,
                                  size: 18, color: AdminTheme.black),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Parent Category is Inactive. This subcategory is locked to Inactive until the parent is activated.',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: AdminTheme.black,
                                      fontWeight: FontWeight.w500),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      SwitchListTile(
                        title: const Text('Active Status',
                            style: TextStyle(fontSize: 13)),
                        subtitle: parentIsInactive
                            ? const Text(
                                'Disabled: Parent category is inactive',
                                style: TextStyle(
                                    fontSize: 11, color: AdminTheme.black))
                            : null,
                        value: isActive,
                        onChanged: parentIsInactive
                            ? null
                            : (val) => setDialogState(() => isActive = val),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                style: ElevatedButton.styleFrom(
                    backgroundColor: AdminTheme.pine700),
                child: Text(
                  isMainServiceDialog ? 'Save Main Service' : 'Save Category',
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ],
          );
        },
      ),
    );

    if (result == true && nameCtrl.text.trim().isNotEmpty) {
      if (slugCtrl.text.trim().isEmpty) {
        slugCtrl.text = nameCtrl.text
            .trim()
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
            .replaceAll(RegExp(r'^-|-$'), '');
      }
      final bookingRules =
          Map<String, dynamic>.from(existing?.bookingRules ?? {});
      if (categoryType == 'bookable_service' ||
          categoryType == 'hybrid' ||
          permittedListingTypes.contains('appointment_booking') ||
          permittedListingTypes.contains('product_installation')) {
        bookingRules['slot_duration_minutes'] =
            int.tryParse(slotDurationCtrl.text) ?? 60;
        bookingRules['buffer_minutes'] = int.tryParse(bufferCtrl.text) ?? 15;
        bookingRules['max_advance_booking_days'] =
            int.tryParse(maxDaysCtrl.text) ?? 90;
        bookingRules['min_advance_booking_hours'] =
            int.tryParse(minHoursCtrl.text) ?? 1;
        bookingRules['cancellation_lead_hours'] =
            int.tryParse(cancelHoursCtrl.text) ?? 2;
        bookingRules['reschedule_limit'] =
            int.tryParse(rescheduleLimitCtrl.text) ?? 3;
      }
      if (isRootMainService || categoryType != 'container') {
        bookingRules['pricing_unit'] = pricingUnit;
        bookingRules['listing_template'] = listingTemplate;
      }
      if (isRootMainService) {
        final parsedPresets = _parseQuantityPresets(quantityPresetsCtrl.text);
        if (parsedPresets.isNotEmpty) {
          bookingRules['quantity_presets'] = parsedPresets;
        } else {
          bookingRules.remove('quantity_presets');
        }
      } else {
        bookingRules.remove('quantity_presets');
      }
      if (categoryType != 'container') {
        // Save only explicit child exclusions from Main Service mappings
        final excludedIds = <String>[];
        for (final entry in componentConfigs.entries) {
          if (entry.value['enabled'] == false) {
            excludedIds.add(entry.key);
          }
        }
        if (excludedIds.isNotEmpty) {
          bookingRules['excluded_component_ids'] = excludedIds;
        } else {
          bookingRules.remove('excluded_component_ids');
        }
        bookingRules.remove('service_components');
      }

      final imgUrl = imageUrlCtrl.text.trim();
      if (imgUrl.isNotEmpty) {
        bookingRules['image_url'] = imgUrl;
      } else {
        bookingRules.remove('image_url');
      }

      final payload = {
        'name': nameCtrl.text.trim(),
        'slug': slugCtrl.text.trim(),
        'description':
            descCtrl.text.trim().isEmpty ? null : descCtrl.text.trim(),
        'category_type': categoryType,
        'permitted_listing_types':
            (categoryType == 'container' || categoryType == 'category_only')
                ? <String>[]
                : permittedListingTypes.toList(),
        'allow_listings': allowListings,
        'is_active': isActive,
        'sort_order': existing?.sortOrder ?? 0,
        'icon_url': imgUrl,
        if (bookingRules.isNotEmpty) 'booking_rules': bookingRules,
        if (existing == null && parentId != null) 'parent_id': parentId,
      };

      try {
        if (existing == null) {
          await _client.createCategory(payload);
        } else {
          await _client.updateCategory(existing.id, payload);
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Category "${nameCtrl.text.trim()}" saved.')),
          );
        }
        _invalidateCatalogTopics();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to save category: $e'),
              backgroundColor: AdminTheme.error,
            ),
          );
        }
      }
    }
  }

  Future<void> _toggleCategoryActive(ServiceCategoryItem cat) async {
    final newStatus = !cat.isActive;

    // 1. If activating, prevent if any ancestor is inactive
    if (newStatus && _isAncestorInactive(cat.parentId)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Cannot activate subcategory: The parent category is inactive. Please activate the parent category first.'),
            backgroundColor: AdminTheme.black,
            duration: Duration(seconds: 3),
          ),
        );
      }
      return;
    }

    // 2. If deactivating and category has children, confirm cascading deactivation
    if (!newStatus && cat.children.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded,
                  color: AdminTheme.black, size: 24),
              SizedBox(width: 8),
              Text('Deactivate All Subcategories?'),
            ],
          ),
          content: Text(
            'Deactivating "${cat.name}" will automatically deactivate ALL ${cat.children.length} subcategories, bookable services, and listings under it.\n\nAre you sure you want to proceed?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AdminTheme.black,
                  foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Deactivate All'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    try {
      final payload = {
        'name': cat.name,
        'slug': cat.slug,
        'description': cat.description,
        'category_type': cat.categoryType,
        'allow_listings': cat.allowListings,
        'is_active': newStatus,
        'sort_order': cat.sortOrder,
        if (cat.bookingRules != null && cat.bookingRules!.isNotEmpty)
          'booking_rules': cat.bookingRules,
        if (cat.parentId != null) 'parent_id': cat.parentId,
      };
      await _client.updateCategory(cat.id, payload);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Category "${cat.name}" and its tree is now ${newStatus ? "Active" : "Inactive"}.'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
      _invalidateCatalogTopics();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update status: $e')),
        );
      }
    }
  }

  Future<void> _deleteCategory(ServiceCategoryItem cat) async {
    CategoryDeleteImpact? impact;
    String? loadError;
    try {
      impact = await _client.getCategoryDeleteImpact(cat.id);
    } catch (e) {
      loadError = e.toString().replaceAll('Exception: ', '');
    }
    if (!mounted) return;

    Widget countRow(String label, int value) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 12.5)),
            Text(
              '$value',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: value > 0 ? AdminTheme.error : AdminTheme.textPrimary,
              ),
            ),
          ],
        ),
      );
    }

    final isServiceNode =
        cat.categoryType != 'container' && cat.categoryType != 'category_only';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.delete_forever, color: AdminTheme.error, size: 22),
            const SizedBox(width: 8),
            Expanded(
                child: Text(
                    'Delete ${isServiceNode ? "Predefined Service" : "Category"} "${cat.name}"?')),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            child: loadError != null
                ? Text(
                    'Could not load dependency check: $loadError\n\nDeletion is blocked until the dependency check succeeds.',
                    style: const TextStyle(color: AdminTheme.error),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: impact!.hasBusinessRecords
                              ? AdminTheme.white
                              : AdminTheme.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: impact.hasBusinessRecords
                                ? AdminTheme.black
                                : AdminTheme.black,
                          ),
                        ),
                        child: Text(
                          impact.hasBusinessRecords
                              ? 'Vendor or historical business records reference this branch. It will be safely DEACTIVATED instead of removed, preserving all listings, orders, bookings, and payments.'
                              : 'No vendor listings or historical records reference this branch. It and its unused child categories will be permanently removed.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: impact.hasBusinessRecords
                                ? AdminTheme.black
                                : AdminTheme.black,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text('Dependency Impact Summary',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 6),
                      countRow(
                          'Child Subcategories', impact.subcategoriesCount),
                      countRow('Child Predefined Services',
                          impact.predefinedServicesCount),
                      countRow(
                          'Component Mappings', impact.componentMappingsCount),
                      countRow('Vendor Listings', impact.vendorListingsCount),
                      countRow('Vendor Applications',
                          impact.vendorApplicationsCount),
                      countRow('Orders & Bookings',
                          impact.ordersCount + impact.bookingsCount),
                      countRow('Payment Records', impact.paymentRecordsCount),
                      countRow(
                          'Quotations & Disputes',
                          impact.quotationRequestsCount +
                              impact.disputeTicketsCount),
                    ],
                  ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed:
                loadError != null ? null : () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.error),
            child: Text(
              impact?.hasBusinessRecords == true
                  ? 'Deactivate Safely'
                  : 'Delete Permanently',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await _client.deleteCategory(cat.id);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text(impact?.hasBusinessRecords == true
                    ? '"${cat.name}" deactivated safely (records preserved).'
                    : '"${cat.name}" deleted.')),
          );
        }
        _invalidateCatalogTopics();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to delete category: $e')),
          );
        }
      }
    }
  }

  Future<void> _updateSortOrder(ServiceCategoryItem item, int delta) async {
    final newOrder = (item.sortOrder + delta).clamp(0, 9999);
    await _setSortOrder(item, newOrder);
  }

  Future<void> _setSortOrder(ServiceCategoryItem item, int targetOrder) async {
    final newOrder = targetOrder.clamp(0, 9999);
    if (newOrder == item.sortOrder) return;
    try {
      await _client.updateCategory(item.id, {
        'name': item.name,
        'slug': item.slug,
        'description': item.description,
        'category_type': item.categoryType,
        'allow_listings': item.allowListings,
        'is_active': item.isActive,
        'sort_order': newOrder,
        if (item.bookingRules != null && item.bookingRules!.isNotEmpty)
          'booking_rules': item.bookingRules,
        if (item.parentId != null) 'parent_id': item.parentId,
      });
      _invalidateCatalogTopics();
    } catch (_) {}
  }

  Future<void> _showJumpToPositionDialog(ServiceCategoryItem item) async {
    final ctrl = TextEditingController(text: '${item.sortOrder}');
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(
          'Set Sort Position — ${item.name}',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Sort Order (0 – 9999)',
              hintText: 'e.g. 1',
              isDense: true,
            ),
            onSubmitted: (val) {
              final parsed = int.tryParse(val.trim());
              if (parsed != null) Navigator.pop(ctx, parsed);
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final parsed = int.tryParse(ctrl.text.trim());
              if (parsed != null) Navigator.pop(ctx, parsed);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AdminTheme.black,
              foregroundColor: AdminTheme.white,
            ),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (result != null) {
      await _setSortOrder(item, result);
    }
  }

  Future<void> _showRulesAndPricingDialog(ServiceCategoryItem item) async {
    final rules = Map<String, dynamic>.from(item.bookingRules ?? {});
    final slotDurationCtrl = TextEditingController(
        text: (rules['slot_duration_minutes'] ?? 60).toString());
    final bufferCtrl =
        TextEditingController(text: (rules['buffer_minutes'] ?? 15).toString());
    final maxDaysCtrl = TextEditingController(
        text: (rules['max_advance_booking_days'] ?? 90).toString());
    final minHoursCtrl = TextEditingController(
        text: (rules['min_advance_booking_hours'] ?? 1).toString());
    final cancelHoursCtrl = TextEditingController(
        text: (rules['cancellation_lead_hours'] ?? 2).toString());
    final rescheduleLimitCtrl = TextEditingController(
        text: (rules['reschedule_limit'] ?? 3).toString());

    String pricingUnit = rules['pricing_unit']?.toString() ?? 'piece';
    final quantityPresetsCtrl = TextEditingController(
        text: _formatQuantityPresets(rules['quantity_presets']));
    bool allowListings = item.allowListings;
    bool isSaving = false;
    String? dialogErr;
    final supportsBookingSlots = item.categoryType == 'bookable_service' ||
        item.categoryType == 'hybrid';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.tune, color: AdminTheme.pine700, size: 22),
                const SizedBox(width: 8),
                Expanded(
                    child: Text('Selling Unit & Lot Rules: "${item.name}"',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 17))),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540, maxHeight: 600),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (dialogErr != null)
                      Container(
                        padding: const EdgeInsets.all(8),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                            color: AdminTheme.white,
                            borderRadius: BorderRadius.circular(6)),
                        child: Text(dialogErr!,
                            style: const TextStyle(
                                color: AdminTheme.black, fontSize: 12)),
                      ),

                    // Selling Unit & Lot Presets Section
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AdminTheme.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AdminTheme.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.payments_outlined,
                                  size: 16, color: AdminTheme.pine700),
                              SizedBox(width: 6),
                              Text('Selling Unit & Lot Presets',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13)),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _buildUnitAndLotFields(
                            pricingUnit: pricingUnit,
                            onUnitChanged: (val) =>
                                setDialogState(() => pricingUnit = val),
                            quantityPresetsCtrl: quantityPresetsCtrl,
                          ),
                        ],
                      ),
                    ),
                    if (supportsBookingSlots) ...[
                      const SizedBox(height: 14),

                      // Booking Rules Section
                      const Text('Service Booking Rules & Constraints:',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: AdminTheme.pine700)),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: slotDurationCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                  labelText: 'Slot Duration (mins)',
                                  isDense: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: bufferCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                  labelText: 'Buffer (mins)', isDense: true),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: maxDaysCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                  labelText: 'Max Advance (days)',
                                  isDense: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: minHoursCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                  labelText: 'Min Notice (hrs)', isDense: true),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: cancelHoursCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                  labelText: 'Cancel Window (hrs)',
                                  isDense: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: rescheduleLimitCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                  labelText: 'Reschedule Limit', isDense: true),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    SwitchListTile(
                      title: const Text('Allow Vendor Listings & Quotes',
                          style: TextStyle(fontSize: 13)),
                      subtitle: const Text(
                          'Permits qualified vendors to offer this service',
                          style: TextStyle(fontSize: 11)),
                      value: allowListings,
                      onChanged: (val) =>
                          setDialogState(() => allowListings = val),
                      contentPadding: EdgeInsets.zero,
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
                    backgroundColor: AdminTheme.pine700,
                    foregroundColor: Colors.white),
                onPressed: isSaving
                    ? null
                    : () async {
                        setDialogState(() => isSaving = true);
                        try {
                          final updatedRules = Map<String, dynamic>.from(
                              item.bookingRules ?? {});
                          if (supportsBookingSlots) {
                            updatedRules['slot_duration_minutes'] =
                                int.tryParse(slotDurationCtrl.text.trim()) ??
                                    60;
                            updatedRules['buffer_minutes'] =
                                int.tryParse(bufferCtrl.text.trim()) ?? 15;
                            updatedRules['max_advance_booking_days'] =
                                int.tryParse(maxDaysCtrl.text.trim()) ?? 90;
                            updatedRules['min_advance_booking_hours'] =
                                int.tryParse(minHoursCtrl.text.trim()) ?? 1;
                            updatedRules['cancellation_lead_hours'] =
                                int.tryParse(cancelHoursCtrl.text.trim()) ?? 2;
                            updatedRules['reschedule_limit'] =
                                int.tryParse(rescheduleLimitCtrl.text.trim()) ??
                                    3;
                          }
                          updatedRules['pricing_unit'] = pricingUnit;
                          final parsedPresets =
                              _parseQuantityPresets(quantityPresetsCtrl.text);
                          if (parsedPresets.isNotEmpty) {
                            updatedRules['quantity_presets'] = parsedPresets;
                          } else {
                            updatedRules.remove('quantity_presets');
                          }

                          await _client.updateCategory(item.id, {
                            'name': item.name,
                            'slug': item.slug,
                            'description': item.description,
                            'category_type': item.categoryType,
                            'allow_listings': allowListings,
                            'is_active': item.isActive,
                            'sort_order': item.sortOrder,
                            'booking_rules': updatedRules,
                            if (item.parentId != null)
                              'parent_id': item.parentId,
                          });

                          Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content:
                                      Text('Updated rules for "${item.name}"!'),
                                  backgroundColor: AdminTheme.black),
                            );
                          }
                          _invalidateCatalogTopics();
                        } catch (e) {
                          setDialogState(() {
                            isSaving = false;
                            dialogErr = e.toString();
                          });
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Save Rules'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showComponentMappingDialog(ServiceCategoryItem item) async {
    List<Map<String, dynamic>> mapped = [];
    List<Map<String, dynamic>> allComponents = [];
    bool isLoading = true;
    String? dialogErr;
    String? selectedCompId;
    bool isMandatory = true;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          void fetch() async {
            try {
              final results = await Future.wait<dynamic>([
                _client.getComponentsForService(item.id),
                _client.getServiceComponents(),
              ]);
              if (ctx.mounted) {
                setDialogState(() {
                  mapped = results[0];
                  allComponents = results[1];
                  isLoading = false;
                });
              }
            } catch (e) {
              if (ctx.mounted) {
                setDialogState(() {
                  dialogErr = e.toString();
                  isLoading = false;
                });
              }
            }
          }

          if (isLoading) {
            fetch();
          }

          final directOverrideIds = mapped
              .where((m) => m['main_service_id']?.toString() == item.id)
              .map((m) => m['component_id']?.toString() ?? m['id']?.toString())
              .toSet();
          final availableToAdd = allComponents
              .where((c) => !directOverrideIds.contains(c['id']?.toString()))
              .toList();

          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.link, color: AdminTheme.pine700, size: 22),
                const SizedBox(width: 8),
                Expanded(
                    child: Text('Modular Components: "${item.name}"',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 17))),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 550, maxHeight: 520),
              child: isLoading
                  ? const Center(
                      child: Padding(
                          padding: EdgeInsets.all(32),
                          child: CircularProgressIndicator(
                              color: AdminTheme.pine700)))
                  : SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (dialogErr != null)
                            Container(
                              padding: const EdgeInsets.all(8),
                              margin: const EdgeInsets.only(bottom: 12),
                              decoration: BoxDecoration(
                                  color: AdminTheme.white,
                                  borderRadius: BorderRadius.circular(6)),
                              child: Text(dialogErr!,
                                  style: const TextStyle(
                                      color: AdminTheme.black, fontSize: 12)),
                            ),
                          const Text(
                            'Attach modular components (Transport, Driver, Loading/Unloading, Site Inspection) that accompany this service.',
                            style: TextStyle(
                                fontSize: 12, color: AdminTheme.black),
                          ),
                          const SizedBox(height: 14),

                          // Currently Mapped List
                          const Text('Currently Mapped Components:',
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 13)),
                          const SizedBox(height: 8),
                          if (mapped.isEmpty)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                  color: AdminTheme.white,
                                  borderRadius: BorderRadius.circular(8)),
                              child: const Text(
                                  'No modular components mapped yet to this service.',
                                  style: TextStyle(
                                      fontSize: 12, color: AdminTheme.black)),
                            )
                          else
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: mapped.map<Widget>((m) {
                                final compMap = (m['component'] is Map)
                                    ? (m['component'] as Map)
                                    : null;
                                final compName = compMap?['display_name'] ??
                                    compMap?['component_key'] ??
                                    m['component_name'] ??
                                    m['display_name'] ??
                                    m['component_key'] ??
                                    'Component';
                                final isMand = m['is_mandatory'] == true;
                                final compId = m['component_id']?.toString() ??
                                    m['id']?.toString() ??
                                    '';
                                final isDirectOverride =
                                    m['main_service_id']?.toString() == item.id;
                                return Chip(
                                  avatar: Icon(
                                    isDirectOverride
                                        ? Icons.tune
                                        : Icons.extension_outlined,
                                    size: 14,
                                    color: isDirectOverride
                                        ? AdminTheme.black
                                        : AdminTheme.pine700,
                                  ),
                                  label: Text(
                                    '$compName ${isMand ? "(Mandatory)" : "(Optional)"} · ${isDirectOverride ? "Service Override" : "Inherited Default"}',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  backgroundColor: Colors.white,
                                  deleteIcon: isDirectOverride
                                      ? const Icon(Icons.close,
                                          size: 14, color: AdminTheme.black)
                                      : null,
                                  deleteButtonTooltipMessage: isDirectOverride
                                      ? 'Remove override for $compName'
                                      : null,
                                  onDeleted: isDirectOverride
                                      ? () async {
                                          try {
                                            await _client
                                                .removeComponentFromService(
                                                    item.id, compId);
                                            setDialogState(
                                                () => isLoading = true);
                                          } catch (e) {
                                            setDialogState(() => dialogErr =
                                                'Failed to unlink: $e');
                                          }
                                        }
                                      : null,
                                );
                              }).toList(),
                            ),
                          const Divider(height: 28),

                          // Add New Mapping
                          const Text('Add / Link a Component:',
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 13)),
                          const SizedBox(height: 8),
                          if (availableToAdd.isEmpty)
                            const Text(
                                'All available platform components are already mapped.',
                                style: TextStyle(
                                    fontSize: 12, color: AdminTheme.black))
                          else ...[
                            DropdownButtonFormField<String>(
                              value: selectedCompId,
                              hint: const Text('Select Component to Link'),
                              decoration: const InputDecoration(isDense: true),
                              items: availableToAdd.map((c) {
                                return DropdownMenuItem<String>(
                                  value: c['id'].toString(),
                                  child: Text(
                                      '${c['display_name'] ?? c['component_key']} (${c['pricing_type'] ?? "unit"})'),
                                );
                              }).toList(),
                              onChanged: (val) =>
                                  setDialogState(() => selectedCompId = val),
                            ),
                            const SizedBox(height: 10),
                            CheckboxListTile(
                              title: const Text(
                                  'Mandatory Component (Fulfillment cannot proceed without it)',
                                  style: TextStyle(fontSize: 12)),
                              value: isMandatory,
                              onChanged: (val) => setDialogState(
                                  () => isMandatory = val ?? true),
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                            ),
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                    backgroundColor: AdminTheme.pine700,
                                    foregroundColor: Colors.white),
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text('Link to Service'),
                                onPressed: selectedCompId == null
                                    ? null
                                    : () async {
                                        try {
                                          await _client
                                              .mapComponentToService(item.id, {
                                            'component_id': selectedCompId,
                                            'is_mandatory': isMandatory,
                                            'is_default_selected': true,
                                            'is_chargeable': true,
                                            'price_control':
                                                'VENDOR_CONFIGURED',
                                            'permitted_pricing_types': [
                                              'unit_multiplier',
                                              'distance_matrix',
                                              'fixed_flat'
                                            ],
                                            'allow_vendor_inclusion': true,
                                            'allow_vendor_optional': true,
                                            'allow_customer_arranged': true,
                                            'allow_exclusion': !isMandatory,
                                            'dependency_rules': {},
                                          });
                                          selectedCompId = null;
                                          setDialogState(
                                              () => isLoading = true);
                                        } catch (e) {
                                          setDialogState(() =>
                                              dialogErr = 'Failed to link: $e');
                                        }
                                      },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close')),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMainOnly = widget.mode == CatalogSectionMode.mainServices;
    final isPredefinedOnly =
        widget.mode == CatalogSectionMode.predefinedServices;
    final isUnified = widget.mode == CatalogSectionMode.all;

    final activeMainServices = _categories.where((c) => !c.isArchived).toList();
    final archivedMainServices =
        _categories.where((c) => c.isArchived).toList();

    ServiceCategoryItem? selectedMain;
    if (isPredefinedOnly && activeMainServices.isNotEmpty) {
      selectedMain = activeMainServices.firstWhere(
        (c) => c.id == _selectedMainServiceId,
        orElse: () => activeMainServices.first,
      );
    } else if (isUnified &&
        !_showArchivedMainServices &&
        _selectedMainServiceId != null &&
        _selectedMainServiceId!.isNotEmpty) {
      final match =
          activeMainServices.where((c) => c.id == _selectedMainServiceId);
      if (match.isNotEmpty) selectedMain = match.first;
    }

    final List<ServiceCategoryItem> baseNodes = isMainOnly
        ? (_showArchivedMainServices
            ? archivedMainServices
            : activeMainServices)
        : isPredefinedOnly
            ? (selectedMain?.children ?? const [])
            : (_showArchivedMainServices
                ? archivedMainServices
                : (selectedMain != null ? [selectedMain] : activeMainServices));

    final filteredCategories = _searchQuery.isEmpty
        ? baseNodes
        : baseNodes.where((c) => _matchesSearch(c, _searchQuery)).toList();

    int totalCategories = 0;
    int activeCategories = 0;
    void countAll(List<ServiceCategoryItem> items,
        {bool parentInactive = false}) {
      for (final item in items) {
        totalCategories++;
        final effInactive = !item.isActive || parentInactive;
        if (!effInactive) activeCategories++;
        if (!isMainOnly && !_showArchivedMainServices) {
          countAll(item.children, parentInactive: effInactive);
        }
      }
    }

    countAll(
      baseNodes,
      parentInactive:
          isPredefinedOnly && selectedMain != null && !selectedMain.isActive,
    );

    final headerTitle = isMainOnly
        ? 'Main Services'
        : isPredefinedOnly
            ? 'Predefined Services'
            : 'Service Catalogue';
    final headerSubtitle = isMainOnly
        ? 'Top-level parent services (Construction, Agriculture, Home Services, Transportation)'
        : isPredefinedOnly
            ? 'Select a Main Service to manage categories, nested subcategories, predefined services & component mappings'
            : 'Expandable catalogue tree · Main Services, nested categories, predefined services & components';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Title & Quick Actions
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      headerTitle,
                      style:
                          Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: AdminTheme.textPrimary,
                              ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      headerSubtitle,
                      style: const TextStyle(
                          color: AdminTheme.textSecondary, fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (!isPredefinedOnly)
                    ElevatedButton.icon(
                      onPressed: () => _showCategoryDialog(),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('New Main Service'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AdminTheme.black,
                        foregroundColor: Colors.white,
                      ),
                    )
                  else ...[
                    OutlinedButton.icon(
                      onPressed: selectedMain == null
                          ? null
                          : () => _showCategoryDialog(
                                parentId: selectedMain!.id,
                                parentName: selectedMain.name,
                                creationIntent: _NodeCreationIntent.subcategory,
                              ),
                      icon: const Icon(Icons.create_new_folder_outlined,
                          size: 16),
                      label: const Text('Add Subcategory'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AdminTheme.pine700,
                        side: const BorderSide(color: AdminTheme.pine700),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: selectedMain == null
                          ? null
                          : () => _showCategoryDialog(
                                parentId: selectedMain!.id,
                                parentName: selectedMain.name,
                                creationIntent:
                                    _NodeCreationIntent.predefinedService,
                              ),
                      icon: const Icon(Icons.add_business_outlined, size: 16),
                      label: const Text('Add Predefined Service'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AdminTheme.black,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (isMainOnly || isUnified) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  label: Text(
                      'Active Main Services (${activeMainServices.length})'),
                  selected: !_showArchivedMainServices,
                  selectedColor: AdminTheme.black,
                  checkmarkColor: AdminTheme.white,
                  labelStyle: TextStyle(
                    color: !_showArchivedMainServices
                        ? AdminTheme.white
                        : AdminTheme.black,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: (_) =>
                      setState(() => _showArchivedMainServices = false),
                ),
                ChoiceChip(
                  label: Text(
                      'Archived Main Services (${archivedMainServices.length})'),
                  selected: _showArchivedMainServices,
                  selectedColor: AdminTheme.black,
                  checkmarkColor: AdminTheme.white,
                  labelStyle: TextStyle(
                    color: _showArchivedMainServices
                        ? AdminTheme.white
                        : AdminTheme.black,
                    fontWeight: FontWeight.w600,
                  ),
                  onSelected: (_) =>
                      setState(() => _showArchivedMainServices = true),
                ),
                if (isUnified &&
                    !_showArchivedMainServices &&
                    activeMainServices.isNotEmpty)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: DropdownButtonFormField<String>(
                      initialValue: _selectedMainServiceId ?? '',
                      isDense: true,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AdminTheme.white,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide:
                              const BorderSide(color: AdminTheme.border),
                        ),
                      ),
                      items: [
                        const DropdownMenuItem<String>(
                          value: '',
                          child: Text('All Main Services',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600)),
                        ),
                        ...activeMainServices.map(
                          (m) => DropdownMenuItem<String>(
                            value: m.id,
                            child: Text(
                              m.isActive ? m.name : '${m.name} (Inactive)',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        setState(() {
                          _selectedMainServiceId =
                              (val == null || val.isEmpty) ? null : val;
                          if (_selectedMainServiceId != null) {
                            _expandedNodeIds.add(_selectedMainServiceId!);
                          }
                        });
                      },
                    ),
                  ),
              ],
            ),
          ],
          if (isPredefinedOnly) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AdminTheme.border),
              ),
              child: Row(
                children: [
                  const Icon(Icons.category_outlined,
                      size: 20, color: AdminTheme.pine700),
                  const SizedBox(width: 12),
                  const Text(
                    'Selected Main Service:',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: activeMainServices.isEmpty
                        ? const Text(
                            'No active Main Services found. Create or restore a Main Service first.',
                            style: TextStyle(
                                color: AdminTheme.textSecondary, fontSize: 13),
                          )
                        : DropdownButtonFormField<String>(
                            initialValue: selectedMain?.id,
                            isDense: true,
                            decoration: const InputDecoration(
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                            ),
                            items: activeMainServices
                                .map(
                                  (m) => DropdownMenuItem<String>(
                                    value: m.id,
                                    child: Text(
                                      m.isActive
                                          ? m.name
                                          : '${m.name} (Inactive)',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13),
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (val) {
                              if (val != null) {
                                setState(() {
                                  _selectedMainServiceId = val;
                                });
                              }
                            },
                          ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),

          // Search Bar & Filter Controls
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AdminTheme.border),
            ),
            child: Row(
              children: [
                const Icon(Icons.search,
                    size: 20, color: AdminTheme.textSecondary),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Search catalog by category name or slug...',
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onChanged: (val) {
                      setState(() {
                        _searchQuery = val.trim();
                        if (_searchQuery.isNotEmpty) {
                          _expandAll();
                        }
                      });
                    },
                  ),
                ),
                if (_searchQuery.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _searchQuery = '');
                    },
                  ),
                if (!isMainOnly) ...[
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: _expandAll,
                    icon: const Icon(Icons.unfold_more, size: 16),
                    label: const Text('Expand All',
                        style: TextStyle(fontSize: 12)),
                    style: TextButton.styleFrom(
                        foregroundColor: AdminTheme.pine700),
                  ),
                  TextButton.icon(
                    onPressed: _collapseAll,
                    icon: const Icon(Icons.unfold_less, size: 16),
                    label: const Text('Collapse All',
                        style: TextStyle(fontSize: 12)),
                    style: TextButton.styleFrom(
                        foregroundColor: AdminTheme.textSecondary),
                  ),
                ],
                const SizedBox(width: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AdminTheme.pine50,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AdminTheme.pine100),
                  ),
                  child: Text(
                    '$activeCategories / $totalCategories Active',
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AdminTheme.pine700),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Tree Container
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AdminTheme.border),
            ),
            child: _isLoading
                ? const Padding(
                    padding: EdgeInsets.all(48),
                    child: Center(
                        child: CircularProgressIndicator(
                            color: AdminTheme.pine700)),
                  )
                : _error != null
                    ? Padding(
                        padding: const EdgeInsets.all(32),
                        child: Center(
                            child: Text(_error!,
                                style:
                                    const TextStyle(color: AdminTheme.error))),
                      )
                    : filteredCategories.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 48),
                            child: EmptyStateView(
                              title: _searchQuery.isNotEmpty
                                  ? 'No matches found'
                                  : 'No categories created yet',
                              message: _searchQuery.isNotEmpty
                                  ? 'No category or service matches "$_searchQuery". Try another keyword.'
                                  : 'Create your first root category to start organizing platform services.',
                              icon: Icons.layers_clear_outlined,
                            ),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: filteredCategories.length,
                            separatorBuilder: (_, __) => const Divider(
                                height: 1, color: AdminTheme.borderLight),
                            itemBuilder: (context, index) {
                              return _buildCategoryNode(
                                filteredCategories[index],
                                0,
                                parentIsInactive: isPredefinedOnly &&
                                    selectedMain != null &&
                                    !selectedMain.isActive,
                                renderChildren:
                                    !isMainOnly && !_showArchivedMainServices,
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryNode(
    ServiceCategoryItem item,
    int depth, {
    bool parentIsInactive = false,
    bool renderChildren = true,
  }) {
    final hasChildren = renderChildren && item.children.isNotEmpty;
    final isEffectivelyInactive = !item.isActive || parentIsInactive;
    final isExpanded =
        _expandedNodeIds.contains(item.id) || _searchQuery.isNotEmpty;
    final isRootMainService = widget.mode == CatalogSectionMode.mainServices ||
        (widget.mode == CatalogSectionMode.all && depth == 0);
    final isContainerNode = isRootMainService ||
        item.categoryType == 'container' ||
        item.categoryType == 'category_only';
    final isLeafService = !isContainerNode;

    // Extract optional default reference price for at-a-glance leaf pill
    String? leafPriceLabel;
    if (isLeafService && item.bookingRules != null) {
      final rules = item.bookingRules!;
      final rawPrice =
          rules['final_price'] ?? rules['regular_price'] ?? rules['price'];
      final parsedPrice = rawPrice is num
          ? rawPrice.toDouble()
          : double.tryParse(rawPrice?.toString() ?? '');
      if (parsedPrice != null && parsedPrice > 0) {
        final unit = rules['pricing_unit']?.toString().trim() ?? '';
        final priceStr = parsedPrice == parsedPrice.roundToDouble()
            ? parsedPrice.toStringAsFixed(0)
            : parsedPrice.toStringAsFixed(2);
        leafPriceLabel = unit.isNotEmpty ? '₹$priceStr/$unit' : '₹$priceStr';
      }
    }

    return Column(
      children: [
        InkWell(
          onTap: hasChildren ? () => _toggleExpanded(item.id) : null,
          child: Container(
            color:
                isEffectivelyInactive ? AdminTheme.white : Colors.transparent,
            padding: EdgeInsets.only(
                left: 12.0 + (depth * 24.0), right: 16, top: 8, bottom: 8),
            child: Row(
              children: [
                // Expand / Collapse Caret Arrow
                if (hasChildren)
                  InkWell(
                    borderRadius: BorderRadius.circular(4),
                    onTap: () => _toggleExpanded(item.id),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        isExpanded
                            ? Icons.keyboard_arrow_down
                            : Icons.keyboard_arrow_right,
                        size: 20,
                        color: AdminTheme.textSecondary,
                      ),
                    ),
                  )
                else
                  const SizedBox(width: 28),

                // Folder / Type Icon or Admin-uploaded Category Image
                if (item.effectiveImageUrl != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Image.network(
                      item.effectiveImageUrl!,
                      width: 24,
                      height: 24,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Icon(
                        hasChildren
                            ? (isExpanded
                                ? Icons.folder_open_outlined
                                : Icons.folder_outlined)
                            : (item.categoryType == 'bookable_service'
                                ? Icons.handyman_outlined
                                : Icons.inventory_2_outlined),
                        size: 20,
                        color: isEffectivelyInactive
                            ? AdminTheme.black
                            : AdminTheme.pine700,
                      ),
                    ),
                  )
                else
                  Icon(
                    hasChildren
                        ? (isExpanded
                            ? Icons.folder_open_outlined
                            : Icons.folder_outlined)
                        : (item.categoryType == 'bookable_service'
                            ? Icons.handyman_outlined
                            : (item.categoryType == 'product_category'
                                ? Icons.inventory_2_outlined
                                : Icons.hub_outlined)),
                    size: 20,
                    color: isEffectivelyInactive
                        ? AdminTheme.black
                        : (depth == 0
                            ? AdminTheme.pine700
                            : AdminTheme.textPrimary),
                  ),
                const SizedBox(width: 10),

                // Title, Badges & Counter
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          item.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight:
                                depth == 0 ? FontWeight.bold : FontWeight.w600,
                            fontSize: depth == 0 ? 15 : 13.5,
                            color: isEffectivelyInactive
                                ? AdminTheme.black
                                : AdminTheme.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Child Count Pill
                      if (hasChildren)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: AdminTheme.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AdminTheme.border),
                          ),
                          child: Text(
                            '${item.children.length}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: AdminTheme.textSecondary,
                            ),
                          ),
                        ),
                      const SizedBox(width: 8),

                      // Missing Image Indicator
                      if (item.effectiveImageUrl == null &&
                          isRootMainService) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: AdminTheme.warningBg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AdminTheme.warningBorder),
                          ),
                          child: const Text(
                            'No Image',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: AdminTheme.warning,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],

                      // Classification Badge
                      AdminBadge(
                        label: isRootMainService
                            ? 'Main Service'
                            : isContainerNode
                                ? (depth <= 1
                                    ? 'Subcategory'
                                    : 'Nested Subcategory')
                                : (item.categoryType == 'bookable_service'
                                    ? 'Bookable'
                                    : (item.categoryType == 'hybrid'
                                        ? 'Hybrid'
                                        : 'Product')),
                        status: isContainerNode
                            ? 'info'
                            : (isEffectivelyInactive ? 'default' : 'active'),
                      ),

                      // Default Reference Price Pill on leaf Predefined Services
                      if (leafPriceLabel != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: AdminTheme.successBg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AdminTheme.successBorder),
                          ),
                          child: Text(
                            leafPriceLabel,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AdminTheme.success,
                            ),
                          ),
                        ),
                      ],

                      // Active / Archived / Inactive Badge
                      if (item.isArchived) ...[
                        const SizedBox(width: 6),
                        const AdminBadge(label: 'Archived', status: 'warning'),
                      ] else if (parentIsInactive) ...[
                        const SizedBox(width: 6),
                        const AdminBadge(
                            label: 'Parent Inactive', status: 'error'),
                      ] else if (!item.isActive) ...[
                        const SizedBox(width: 6),
                        const AdminBadge(label: 'Inactive', status: 'error'),
                      ],
                    ],
                  ),
                ),

                // Right-Side Action Toolbar
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isRootMainService && item.isArchived) ...[
                      TextButton.icon(
                        onPressed: () => _restoreMainService(item),
                        icon: const Icon(Icons.restore_outlined, size: 16),
                        label: const Text('Restore',
                            style: TextStyle(fontSize: 12)),
                        style: TextButton.styleFrom(
                            foregroundColor: AdminTheme.success),
                      ),
                      IconButton(
                        icon:
                            const Icon(Icons.delete_forever_outlined, size: 20),
                        tooltip: 'Permanently Delete Main Service',
                        color: AdminTheme.error,
                        onPressed: () => _showPermanentDeleteDialog(item),
                      ),
                    ] else ...[
                      // 1. Active / Inactive Toggle Switch
                      IconButton(
                        icon: Icon(
                          parentIsInactive
                              ? Icons.toggle_off
                              : (item.isActive
                                  ? Icons.toggle_on
                                  : Icons.toggle_off),
                          size: 26,
                          color: parentIsInactive
                              ? AdminTheme.textMuted
                              : (item.isActive
                                  ? AdminTheme.success
                                  : AdminTheme.textMuted),
                        ),
                        tooltip: parentIsInactive
                            ? 'Parent category is inactive. Activate parent first.'
                            : (item.isActive
                                ? 'Active (Click to Deactivate)'
                                : 'Inactive (Click to Activate)'),
                        onPressed: () {
                          if (parentIsInactive) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'Cannot activate: Parent category is inactive. Please activate the parent first.'),
                                backgroundColor: AdminTheme.warning,
                                duration: Duration(seconds: 3),
                              ),
                            );
                            return;
                          }
                          _toggleCategoryActive(item);
                        },
                      ),

                      // 2. Direct 1-click "+ Add Inside" button on Main Services & Subcategories only (never on leaf services with cost)
                      if (widget.mode != CatalogSectionMode.mainServices &&
                          isContainerNode)
                        IconButton(
                          tooltip:
                              'Add Subcategory or Service inside "${item.name}"',
                          icon: const Icon(
                            Icons.add_circle_outline_rounded,
                            size: 19,
                            color: AdminTheme.info,
                          ),
                          onPressed: () => _showCategoryDialog(
                            parentId: item.id,
                            parentName: item.name,
                            creationIntent: depth == 0
                                ? _NodeCreationIntent.subcategory
                                : _NodeCreationIntent.nestedSubcategory,
                          ),
                        ),

                      // 3. Rules & Pricing Sliders (🎚️) - Subcategories & Predefined Services
                      if (!isRootMainService)
                        IconButton(
                          icon: const Icon(Icons.tune, size: 18),
                          tooltip: 'Booking & Pricing Rules',
                          color: AdminTheme.info,
                          onPressed: () => _showRulesAndPricingDialog(item),
                        ),

                      // 4. Modular Components Mapping (🔗) - Individual Predefined Services
                      if (isLeafService)
                        IconButton(
                          icon:
                              const Icon(Icons.account_tree_outlined, size: 18),
                          tooltip: 'Configure Service Components',
                          color: AdminTheme.purple,
                          onPressed: () => _showComponentMappingDialog(item),
                        ),

                      // 5. Edit Details & Image (✏️)
                      IconButton(
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        tooltip: 'Edit details & image',
                        color: AdminTheme.textSecondary,
                        onPressed: () => _showCategoryDialog(existing: item),
                      ),

                      // 6. Sort Order Controls (Click badge to jump, or ▲ ▼)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Tooltip(
                            message: 'Click to set sort position',
                            child: InkWell(
                              onTap: () => _showJumpToPositionDialog(item),
                              borderRadius: BorderRadius.circular(4),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AdminTheme.surfaceAlt,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: AdminTheme.border),
                                ),
                                child: Text(
                                  '${item.sortOrder}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: AdminTheme.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InkWell(
                                onTap: () => _updateSortOrder(item, 1),
                                child: const Icon(Icons.arrow_drop_up,
                                    size: 16, color: AdminTheme.textSecondary),
                              ),
                              InkWell(
                                onTap: () => _updateSortOrder(item, -1),
                                child: const Icon(Icons.arrow_drop_down,
                                    size: 16, color: AdminTheme.textSecondary),
                              ),
                            ],
                          ),
                        ],
                      ),

                      // 7. Archive & Permanent Delete on Main Services; Delete on child nodes
                      if (isRootMainService) ...[
                        IconButton(
                          icon: const Icon(Icons.archive_outlined, size: 18),
                          tooltip: 'Archive Main Service',
                          color: AdminTheme.warning,
                          onPressed: () => _confirmAndArchiveMainService(item),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_forever_outlined,
                              size: 20),
                          tooltip: 'Permanently Delete Main Service',
                          color: AdminTheme.error,
                          onPressed: () => _showPermanentDeleteDialog(item),
                        ),
                      ] else
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          tooltip: 'Delete Category',
                          color: AdminTheme.error,
                          onPressed: () => _deleteCategory(item),
                        ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),

        // Recursive Nested Children (Only rendered if expanded)
        if (hasChildren && isExpanded)
          ...item.children
              .where((child) => _matchesSearch(child, _searchQuery))
              .map((child) => _buildCategoryNode(
                    child,
                    depth + 1,
                    parentIsInactive: isEffectivelyInactive,
                    renderChildren: renderChildren,
                  )),
      ],
    );
  }
}

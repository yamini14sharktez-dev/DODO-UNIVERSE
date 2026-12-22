import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/auth/guest_auth_guard.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/category_visuals.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../core/widgets/header_location_and_search.dart';
import '../../core/widgets/shared_location_picker.dart';
import 'vendor_listings_screen.dart';

/// Filtered Business Catalog screen:
/// - Sub-header with back button, breadcrumb, address switcher, and real vendor count
/// - Left Filter sidebar (Services checkboxes with real counts, Price Range chips)
/// - Responsive grid of globally approved businesses filtered by selected address radius
class VendorCatalogScreen extends StatefulWidget {
  final Map<String, dynamic>? initialCategory;
  final bool scopeToInitialCategory;
  final String? initialQuery;
  final Map<String, dynamic>? selectedAddress;
  final List<Map<String, dynamic>> savedAddresses;
  final ValueChanged<List<Map<String, dynamic>>>? onAddressesUpdated;
  final VoidCallback onOrderPlaced;

  const VendorCatalogScreen({
    super.key,
    this.initialCategory,
    this.scopeToInitialCategory = false,
    this.initialQuery,
    this.selectedAddress,
    this.savedAddresses = const [],
    this.onAddressesUpdated,
    required this.onOrderPlaced,
  });

  @override
  State<VendorCatalogScreen> createState() => _VendorCatalogScreenState();
}

class _VendorCatalogScreenState extends State<VendorCatalogScreen>
    with AutoRefreshMixin<VendorCatalogScreen> {
  ApiClient get _api => GoAuthService.instance.apiClient;
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _searchDebounce;

  bool _loading = true;
  bool _hasLoadedOnce = false;
  String? _error;

  @override
  Set<SyncTopic> get syncTopics =>
      const {SyncTopic.catalog, SyncTopic.addresses};

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadData(silent: silent, reloadCategories: false);

  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _vendors = [];
  Map<String, int> _categoryVendorCounts = {};
  final Set<String> _expandedCategoryIds = {};
  bool _locationVerified = false;

  Map<String, dynamic>? _activeAddress;
  late List<Map<String, dynamic>> _savedAddresses;

  String? _selectedCategoryId;
  String _selectedCategoryName = 'All Services';
  String _searchQuery = '';
  String _pricePreset = 'all'; // 'all', 'under300', '300to600', 'over600'
  double? _minPrice;
  double? _maxPrice;

  @override
  void initState() {
    super.initState();
    _selectedCategoryId = widget.initialCategory?['id']?.toString();
    _selectedCategoryName =
        widget.initialCategory?['name']?.toString() ?? 'All Services';
    _searchQuery = widget.initialQuery?.trim() ?? '';
    _searchCtrl.text = _searchQuery;
    _activeAddress = widget.selectedAddress;
    _savedAddresses = List<Map<String, dynamic>>.from(widget.savedAddresses);
    _loadData();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    final trimmed = value.trim();
    _searchDebounce?.cancel();
    setState(() {
      _searchQuery = trimmed;
    });
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      _loadData(silent: true, reloadCategories: false);
    });
  }

  void _submitSearch(String value) {
    _searchDebounce?.cancel();
    final trimmed = value.trim();
    setState(() {
      _searchQuery = trimmed;
    });
    _loadData(silent: true, reloadCategories: false);
  }

  Widget _buildSearchBar() {
    final hint = _selectedCategoryId != null
        ? 'Search vendors or items in $_selectedCategoryName...'
        : 'Search vendors or services...';
    return SizedBox(
      height: 40,
      child: TextField(
        controller: _searchCtrl,
        onChanged: _onSearchChanged,
        onSubmitted: _submitSearch,
        textInputAction: TextInputAction.search,
        style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
          prefixIcon: const Icon(
            Icons.search_rounded,
            size: 18,
            color: AppTheme.textSecondary,
          ),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: AppTheme.textSecondary,
                  ),
                  onPressed: () {
                    _searchCtrl.clear();
                    _submitSearch('');
                  },
                )
              : null,
          filled: true,
          fillColor: AppTheme.surfaceMuted,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(22),
            borderSide: const BorderSide(color: AppTheme.borderSubtle),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(22),
            borderSide: const BorderSide(color: AppTheme.borderSubtle),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(22),
            borderSide:
                const BorderSide(color: AppTheme.borderFocused, width: 1.4),
          ),
        ),
      ),
    );
  }

  Future<void> _loadData({
    bool silent = false,
    bool reloadCategories = true,
  }) async {
    final shouldFetchCats = reloadCategories || _categories.isEmpty;
    if (!silent && !_hasLoadedOnce) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final (lat, lng) = ApiClient.extractAddressCoordinates(_activeAddress);
      final futures = <Future<dynamic>>[
        _api.getCatalogVendors(
          categoryId: _selectedCategoryId,
          query: _searchQuery.isNotEmpty ? _searchQuery : null,
          minPrice: _minPrice,
          maxPrice: _maxPrice,
          lat: lat,
          lng: lng,
        ),
        if (shouldFetchCats) _api.getPublicCatalogCategories(),
      ];
      final results = await Future.wait(futures);

      if (!mounted) return;

      final vendorRes = results[0] is Map<String, dynamic>
          ? results[0] as Map<String, dynamic>
          : <String, dynamic>{};
      final vendors = (vendorRes['vendors'] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();

      final counts = <String, int>{};
      if (vendorRes['category_vendor_counts'] is Map) {
        for (final e in (vendorRes['category_vendor_counts'] as Map).entries) {
          final v = (e.value as num?)?.toInt();
          if (v != null) counts[e.key.toString()] = v;
        }
      }

      List<Map<String, dynamic>> cats = _categories;
      if (shouldFetchCats && results.length > 1) {
        cats = (results[1] is List ? results[1] as List : [])
            .whereType<Map<String, dynamic>>()
            .where((c) => c['is_active'] != false)
            .toList();
      }

      setState(() {
        _categories = cats;
        _vendors = vendors;
        _categoryVendorCounts = counts;
        _locationVerified = vendorRes['location_verified'] == true;
        _hasLoadedOnce = true;
        _loading = false;
        _error = null;
        if (_selectedCategoryId != null) {
          for (final ancestor in _ancestorTrail(_selectedCategoryId)) {
            final aid = ancestor['id']?.toString() ?? '';
            if (aid.isNotEmpty) _expandedCategoryIds.add(aid);
          }
          _expandedCategoryIds.add(_selectedCategoryId!);
        }
      });
    } catch (e) {
      if (!mounted) return;
      if (!silent || !_hasLoadedOnce) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  Future<void> _openAddressPicker() async {
    if (!GuestAuthGuard.isAuthenticated()) {
      final chosen = await showGuestLocationPicker(
        context,
        initialAddress: _activeAddress,
      );
      if (chosen != null && mounted) {
        setState(() {
          _activeAddress = chosen;
        });
        _loadData();
      }
      return;
    }
    final isWide = MediaQuery.sizeOf(context).width >= 700;
    final sheet = SavedAddressSelectorSheet(
      apiClient: _api,
      initialAddresses: _savedAddresses,
      selectedAddressId: _activeAddress?['id']?.toString(),
      onAddressesUpdated: (updated) {
        final def = updated.cast<Map<String, dynamic>?>().firstWhere(
              (a) => a?['is_default'] == true,
              orElse: () => updated.isNotEmpty ? updated.first : null,
            );
        if (mounted) {
          setState(() {
            _savedAddresses = updated;
            _activeAddress = def;
          });
        }
        widget.onAddressesUpdated?.call(updated);
        _loadData();
      },
      onCurrentLocationSelected: (loc) {
        if (mounted) {
          setState(() => _activeAddress = loc);
        }
        _loadData();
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

  void _applyPricePreset(String preset) {
    setState(() {
      _pricePreset = preset;
      switch (preset) {
        case 'under300':
          _minPrice = null;
          _maxPrice = 300;
          break;
        case '300to600':
          _minPrice = 300;
          _maxPrice = 600;
          break;
        case 'over600':
          _minPrice = 600;
          _maxPrice = null;
          break;
        default:
          _minPrice = null;
          _maxPrice = null;
      }
    });
    _loadData(silent: true, reloadCategories: false);
  }

  Map<String, dynamic>? get _scopedRootCategory {
    if (!widget.scopeToInitialCategory || widget.initialCategory == null) {
      return null;
    }
    final initId = widget.initialCategory!['id']?.toString() ?? '';
    if (initId.isNotEmpty && _categories.isNotEmpty) {
      final trail = _ancestorTrail(initId);
      if (trail.isNotEmpty) return trail.first;
    }
    return widget.initialCategory;
  }

  String? get _scopedRootId {
    final id = _scopedRootCategory?['id']?.toString();
    return (id != null && id.isNotEmpty) ? id : null;
  }

  String get _scopedRootName =>
      _scopedRootCategory?['name']?.toString() ??
      widget.initialCategory?['name']?.toString() ??
      'Service';

  void _clearAllFilters() {
    _searchCtrl.clear();
    final scoped = _scopedRootCategory;
    setState(() {
      _selectedCategoryId = scoped?['id']?.toString();
      _selectedCategoryName = scoped?['name']?.toString() ?? 'All Services';
      _searchQuery = '';
      _pricePreset = 'all';
      _minPrice = null;
      _maxPrice = null;
    });
    _loadData(silent: true, reloadCategories: false);
  }

  List<Map<String, dynamic>> _childCategoriesOf(String? parentId) {
    final target = (parentId ?? '').trim();
    return _categories.where((c) {
      final pid = (c['parent_id']?.toString() ?? '').trim();
      return pid == target;
    }).toList();
  }

  List<Map<String, dynamic>> _ancestorTrail(String? categoryId) {
    if (categoryId == null || categoryId.isEmpty) return const [];
    final byId = <String, Map<String, dynamic>>{
      for (final c in _categories)
        if ((c['id']?.toString() ?? '').isNotEmpty) c['id'].toString(): c,
    };
    final trail = <Map<String, dynamic>>[];
    final visited = <String>{};
    String? cur = categoryId;
    while (cur != null && cur.isNotEmpty && !visited.contains(cur)) {
      visited.add(cur);
      final node = byId[cur];
      if (node == null) break;
      trail.add(node);
      final pid = (node['parent_id']?.toString() ?? '').trim();
      cur = pid.isNotEmpty ? pid : null;
    }
    return trail.reversed.toList();
  }

  void _selectCategory(Map<String, dynamic>? cat) {
    setState(() {
      if (cat == null) {
        _selectedCategoryId = null;
        _selectedCategoryName = 'All Services';
      } else {
        final id = cat['id']?.toString() ?? '';
        _selectedCategoryId = id.isEmpty ? null : id;
        _selectedCategoryName = cat['name']?.toString() ?? 'All Services';
        if (id.isNotEmpty) {
          _expandedCategoryIds.add(id);
          for (final ancestor in _ancestorTrail(id)) {
            final aid = ancestor['id']?.toString() ?? '';
            if (aid.isNotEmpty) _expandedCategoryIds.add(aid);
          }
        }
      }
    });
    _loadData(silent: true, reloadCategories: false);
  }

  void _openVendorOfferings(Map<String, dynamic> vendor) {
    final vendorId = vendor['vendor_id']?.toString() ?? '';
    if (vendorId.isEmpty) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VendorListingsScreen(
          apiClient: _api,
          vendorId: vendorId,
          initialVendor: vendor,
          initialCategoryId: _selectedCategoryId,
          initialCategoryName:
              _selectedCategoryId != null ? _selectedCategoryName : null,
          initialQuery: _searchQuery.isNotEmpty ? _searchQuery : null,
          selectedAddress: _activeAddress,
          savedAddresses: _savedAddresses,
          onAddressesUpdated: (updated) {
            final def = updated.cast<Map<String, dynamic>?>().firstWhere(
                  (a) => a?['is_default'] == true,
                  orElse: () => updated.isNotEmpty ? updated.first : null,
                );
            if (mounted) {
              setState(() {
                _savedAddresses = updated;
                _activeAddress = def;
              });
            }
            widget.onAddressesUpdated?.call(updated);
            _loadData();
          },
          onOrderPlaced: widget.onOrderPlaced,
        ),
      ),
    );
  }

  List<Widget> _buildCategoryTreeNodes({
    required String? parentId,
    required int depth,
    void Function(void Function())? modalSetState,
    bool closeModalOnSelect = false,
  }) {
    final nodes = _childCategoriesOf(parentId);
    final widgets = <Widget>[];
    for (final cat in nodes) {
      final id = cat['id']?.toString() ?? '';
      final name = cat['name']?.toString() ?? 'Category';
      final count = _categoryVendorCounts[id];
      final checked = _selectedCategoryId == id;
      final children = _childCategoriesOf(id);
      final hasChildren = children.isNotEmpty;
      final expanded = _expandedCategoryIds.contains(id);

      widgets.add(
        InkWell(
          onTap: () {
            if (checked) {
              _selectCategory(_scopedRootCategory);
            } else {
              _selectCategory(cat);
            }
            modalSetState?.call(() {});
            if (closeModalOnSelect && Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            }
          },
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: EdgeInsets.only(
              left: depth * 14.0,
              top: 5,
              bottom: 5,
              right: 2,
            ),
            child: Row(
              children: [
                if (hasChildren)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      setState(() {
                        if (expanded) {
                          _expandedCategoryIds.remove(id);
                        } else {
                          _expandedCategoryIds.add(id);
                        }
                      });
                      modalSetState?.call(() {});
                    },
                    child: Padding(
                      padding: const EdgeInsets.only(right: 2),
                      child: Icon(
                        expanded
                            ? Icons.keyboard_arrow_down_rounded
                            : Icons.keyboard_arrow_right_rounded,
                        size: 16,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  )
                else
                  const SizedBox(width: 18),
                Icon(
                  checked
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  size: 18,
                  color: checked ? AppTheme.primaryGreen : AppTheme.textMuted,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: depth == 0 ? 13 : 12.5,
                      fontWeight: checked
                          ? FontWeight.w700
                          : (depth == 0 ? FontWeight.w600 : FontWeight.w500),
                      color: checked
                          ? AppTheme.primaryGreenDark
                          : AppTheme.textPrimary,
                    ),
                  ),
                ),
                if (count != null)
                  Text(
                    '$count',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );

      if (hasChildren && expanded) {
        widgets.addAll(
          _buildCategoryTreeNodes(
            parentId: id,
            depth: depth + 1,
            modalSetState: modalSetState,
            closeModalOnSelect: closeModalOnSelect,
          ),
        );
      }
    }
    return widgets;
  }

  Widget _buildFilterPanel({
    void Function(void Function())? modalSetState,
    bool closeModalOnSelect = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Filter',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              TextButton(
                onPressed: () {
                  _clearAllFilters();
                  modalSetState?.call(() {});
                  if (closeModalOnSelect && Navigator.of(context).canPop()) {
                    Navigator.of(context).pop();
                  }
                },
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Clear All',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const Divider(color: AppTheme.borderSubtle),
          const SizedBox(height: 8),
          Text(
            _scopedRootId != null ? '$_scopedRootName Categories' : 'Services',
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          ..._buildCategoryTreeNodes(
            parentId: _scopedRootId,
            depth: 0,
            modalSetState: modalSetState,
            closeModalOnSelect: closeModalOnSelect,
          ),
          const SizedBox(height: 14),
          const Divider(color: AppTheme.borderSubtle),
          const SizedBox(height: 8),
          const Text(
            'Price Range',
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
            children: [
              _priceChip('All', 'all'),
              _priceChip('< ₹300', 'under300'),
              _priceChip('₹300 – ₹600', '300to600'),
              _priceChip('> ₹600', 'over600'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _priceChip(String label, String value) {
    final selected = _pricePreset == value;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: AppTheme.primaryGreen,
      backgroundColor: AppTheme.surfaceWhite,
      labelStyle: TextStyle(
        color: selected ? Colors.white : AppTheme.textPrimary,
        fontWeight: FontWeight.w600,
        fontSize: 12,
      ),
      side: BorderSide(
        color: selected ? AppTheme.primaryGreen : AppTheme.borderSubtle,
      ),
      onSelected: (_) => _applyPricePreset(value),
    );
  }

  Widget _buildCategoryDrilldownBar() {
    final trail = _ancestorTrail(_selectedCategoryId);
    final children = _selectedCategoryId != null
        ? _childCategoriesOf(_selectedCategoryId)
        : const <Map<String, dynamic>>[];

    if (trail.length <= 1 && children.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (trail.length > 1) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (_scopedRootId == null) ...[
                    ActionChip(
                      label: const Text('All Services'),
                      onPressed: () => _selectCategory(null),
                      backgroundColor: AppTheme.surfaceWhite,
                      side: const BorderSide(color: AppTheme.borderSubtle),
                      labelStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: Icon(Icons.chevron_right_rounded,
                          size: 16, color: AppTheme.textMuted),
                    ),
                  ],
                  for (var idx = 0; idx < trail.length; idx++) ...[
                    if (idx > 0)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: Icon(Icons.chevron_right_rounded,
                            size: 16, color: AppTheme.textMuted),
                      ),
                    ActionChip(
                      label: Text(trail[idx]['name']?.toString() ?? 'Category'),
                      onPressed: () => _selectCategory(trail[idx]),
                      backgroundColor:
                          trail[idx]['id']?.toString() == _selectedCategoryId
                              ? AppTheme.black
                              : AppTheme.surfaceWhite,
                      side: BorderSide(
                        color:
                            trail[idx]['id']?.toString() == _selectedCategoryId
                                ? AppTheme.black
                                : AppTheme.borderSubtle,
                      ),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color:
                            trail[idx]['id']?.toString() == _selectedCategoryId
                                ? AppTheme.white
                                : AppTheme.textPrimary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (children.isNotEmpty) const SizedBox(height: 10),
          ],
          if (children.isNotEmpty) ...[
            const Text(
              'Subcategories',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: children.map((sub) {
                final subName = sub['name']?.toString() ?? 'Subcategory';
                return ActionChip(
                  avatar: const Icon(
                    Icons.subdirectory_arrow_right_rounded,
                    size: 15,
                    color: AppTheme.primaryGreenDark,
                  ),
                  label: Text(subName),
                  onPressed: () => _selectCategory(sub),
                  backgroundColor: AppTheme.surfaceWhite,
                  side: const BorderSide(color: AppTheme.borderSubtle),
                  labelStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildVendorGrid(double width) {
    if (_vendors.isEmpty) {
      final hasFilters = _selectedCategoryId != null ||
          _searchQuery.isNotEmpty ||
          _pricePreset != 'all';
      return Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: AppTheme.surfaceWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.borderSubtle),
        ),
        child: EmptyStateView(
          icon: Icons.storefront_outlined,
          title: 'No vendors found',
          subtitle: 'No approved vendors match the current filters.',
          actionLabel: hasFilters ? 'Clear All Filters' : null,
          onAction: hasFilters ? _clearAllFilters : null,
        ),
      );
    }

    final cols = width >= 1100 ? 3 : (width >= 600 ? 2 : 1);
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _vendors.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
        mainAxisExtent: 264,
      ),
      itemBuilder: (context, index) {
        final v = _vendors[index];
        final name = v['business_name']?.toString() ?? 'Approved Vendor';
        final city = v['city']?.toString().trim() ?? '';
        final count = (v['listing_count'] as num?)?.toInt() ?? 0;
        final dist = (v['distance_km'] as num?)?.toDouble();
        final logoUrl = v['logo_url']?.toString().trim() ?? '';
        final ratingNum =
            (v['average_rating'] ?? v['rating'] ?? v['avg_rating']) as num?;
        final withinRadius = v['within_radius'] != false;
        final isOnline =
            v['is_online'] == true || (_locationVerified && withinRadius);

        return Material(
          color: AppTheme.surfaceWhite,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: () => _openVendorOfferings(v),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Align(
                    alignment: Alignment.topRight,
                    child: Icon(Icons.chevron_right_rounded,
                        size: 18, color: AppTheme.textMuted),
                  ),
                  logoUrl.startsWith('http')
                      ? ClipOval(
                          child: Image.network(
                            logoUrl,
                            width: 58,
                            height: 58,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                              width: 58,
                              height: 58,
                              decoration: const BoxDecoration(
                                color: AppTheme.primaryGreenLight,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.storefront_rounded,
                                color: AppTheme.primaryGreenDark,
                                size: 28,
                              ),
                            ),
                          ),
                        )
                      : Container(
                          width: 58,
                          height: 58,
                          decoration: const BoxDecoration(
                            color: AppTheme.primaryGreenLight,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.storefront_rounded,
                            color: AppTheme.primaryGreenDark,
                            size: 28,
                          ),
                        ),
                  const SizedBox(height: 10),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  if (city.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      city,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  if (isOnline) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.successBg,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AppTheme.successBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: AppTheme.successGreen,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            dist != null
                                ? '${dist.toStringAsFixed(1)} km • Delivers'
                                : 'Available',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.successGreen,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                  if (ratingNum != null) ...[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.star_rounded,
                          size: 14,
                          color: AppTheme.warningAmber,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          ratingNum.toDouble().toStringAsFixed(1),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                  ],
                  Text(
                    '$count ${count == 1 ? 'service' : 'services'}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Open Store',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      SizedBox(width: 2),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 14,
                        color: AppTheme.textSecondary,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 1024;
    final showInlineSearch = width >= 768;

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      body: SafeArea(
        child: Column(
          children: [
            // Sub-header breadcrumb bar
            Container(
              width: double.infinity,
              padding: EdgeInsets.symmetric(
                horizontal: width < 600 ? 12 : 20,
                vertical: 12,
              ),
              decoration: const BoxDecoration(
                color: AppTheme.surfaceWhite,
                border: Border(
                  bottom: BorderSide(color: AppTheme.borderSubtle),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_rounded,
                            color: AppTheme.textPrimary),
                        onPressed: () => Navigator.pop(context),
                      ),
                      if (_selectedCategoryId != null) ...[
                        const SizedBox(width: 4),
                        CategoryVisuals.buildThumbnail(
                          item: _categories.firstWhere(
                            (c) => c['id']?.toString() == _selectedCategoryId,
                            orElse: () => widget.initialCategory ?? const {},
                          ),
                          fallbackTitle: _selectedCategoryName,
                          size: 36,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        const SizedBox(width: 10),
                      ] else
                        const SizedBox(width: 6),
                      Flexible(
                        flex: showInlineSearch ? 0 : 1,
                        fit: showInlineSearch ? FlexFit.loose : FlexFit.tight,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: showInlineSearch ? 220 : double.infinity,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _searchQuery.isNotEmpty
                                    ? 'Search: "$_searchQuery"'
                                    : _selectedCategoryName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${_vendors.length} ${_vendors.length == 1 ? 'vendor' : 'vendors'} available',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (showInlineSearch) ...[
                        const SizedBox(width: 16),
                        Expanded(
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 440),
                              child: _buildSearchBar(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                      ],
                      OutlinedButton.icon(
                        icon: Icon(
                          _locationVerified
                              ? Icons.location_on_rounded
                              : Icons.location_searching_rounded,
                          size: 16,
                          color: AppTheme.textSecondary,
                        ),
                        label: Text(
                          _activeAddress?['label']
                                      ?.toString()
                                      .trim()
                                      .isNotEmpty ==
                                  true
                              ? _activeAddress!['label'].toString()
                              : (isDesktop
                                  ? (_locationVerified
                                      ? 'Address Set'
                                      : 'Verify Address')
                                  : 'Address'),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                        ),
                        onPressed: _openAddressPicker,
                      ),
                      if (!isDesktop) ...[
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.filter_list_rounded, size: 16),
                          label: const Text('Filter',
                              style: TextStyle(fontSize: 12)),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                          ),
                          onPressed: () {
                            showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: AppTheme.surfaceWhite,
                              builder: (_) => StatefulBuilder(
                                builder: (ctx, modalSetState) => SafeArea(
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: SingleChildScrollView(
                                      child: _buildFilterPanel(
                                        modalSetState: modalSetState,
                                        closeModalOnSelect: true,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                  if (!showInlineSearch) ...[
                    const SizedBox(height: 10),
                    _buildSearchBar(),
                  ],
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: AppTheme.primaryGreen,
                      ),
                    )
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!,
                                  style: const TextStyle(
                                      color: AppTheme.errorRed)),
                              const SizedBox(height: 12),
                              ElevatedButton(
                                onPressed: _loadData,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          color: AppTheme.primaryGreen,
                          onRefresh: () => _loadData(silent: true),
                          child: SingleChildScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(20),
                            child: isDesktop
                                ? Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SizedBox(
                                        width: 250,
                                        child: _buildFilterPanel(),
                                      ),
                                      const SizedBox(width: 24),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            _buildCategoryDrilldownBar(),
                                            _buildVendorGrid(width),
                                          ],
                                        ),
                                      ),
                                    ],
                                  )
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _buildCategoryDrilldownBar(),
                                      _buildVendorGrid(width),
                                    ],
                                  ),
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

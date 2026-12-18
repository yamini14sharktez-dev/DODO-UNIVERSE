import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/category_visuals.dart';
import '../../core/widgets/empty_state_view.dart';
import 'product_order_sheet.dart';
import 'service_booking_sheet.dart';

/// CatalogBrowseScreen: Explore screen matching the reference two-column
/// layout on desktop (Categories left sidebar + Subcategory / Horizontal
/// Service Cards right) and responsive single-column layout on mobile/tablet.
class CatalogBrowseScreen extends StatefulWidget {
  final VoidCallback onOrderPlaced;
  final Map<String, dynamic>? initialCategory;
  final bool scopeToInitialRoot;
  final String? initialFilter;
  final Widget? footer;
  final bool isTabActive;

  const CatalogBrowseScreen({
    super.key,
    required this.onOrderPlaced,
    this.initialCategory,
    this.scopeToInitialRoot = false,
    this.initialFilter,
    this.footer,
    this.isTabActive = true,
  });

  @override
  State<CatalogBrowseScreen> createState() => _CatalogBrowseScreenState();
}

class _CatalogBrowseScreenState extends State<CatalogBrowseScreen>
    with AutoRefreshMixin<CatalogBrowseScreen> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  final TextEditingController _searchCtrl = TextEditingController();

  List<dynamic> _allCategories = [];
  List<dynamic> _allListings = [];
  bool _isLoading = true;
  String? _error;

  String _searchQuery = '';
  String _typeFilter = 'all'; // 'all', 'product', 'service'

  final List<Map<String, dynamic>> _navStack = [];

  @override
  Set<SyncTopic> get syncTopics => const {SyncTopic.catalog};

  @override
  Duration get passiveRefreshCooldown => const Duration(seconds: 60);

  @override
  bool get initialTabVisible => widget.isTabActive;

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadCatalog(silent: silent);

  @override
  void initState() {
    super.initState();
    if (widget.initialCategory != null) {
      _navStack.add(widget.initialCategory!);
    }
    if (widget.initialFilter != null) {
      _typeFilter = widget.initialFilter!;
    }
    _loadCatalog();
  }

  List<Map<String, dynamic>> _buildAncestorChain(
      Map<String, dynamic> target, List<Map<String, dynamic>> activeCats) {
    final byId = <String, Map<String, dynamic>>{};
    for (final c in activeCats) {
      final id = c['id']?.toString() ?? '';
      if (id.isNotEmpty) byId[id] = c;
    }

    final targetId = target['id']?.toString() ?? '';
    var curr = byId[targetId];
    if (curr == null) {
      return [target];
    }

    final chain = <Map<String, dynamic>>[];
    final visited = <String>{};
    while (curr != null) {
      final id = curr['id']?.toString() ?? '';
      if (id.isEmpty || !visited.add(id)) break;
      chain.insert(0, curr);
      final parentId = curr['parent_id']?.toString() ?? '';
      if (parentId.isEmpty) break;
      curr = byId[parentId];
    }
    return chain;
  }

  @override
  void didUpdateWidget(covariant CatalogBrowseScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isTabActive != oldWidget.isTabActive) {
      setTabVisible(widget.isTabActive);
    }
    if (widget.initialCategory != null &&
        widget.initialCategory != oldWidget.initialCategory) {
      setState(() {
        _navStack.clear();
        final active = _allCategories
            .whereType<Map<String, dynamic>>()
            .where((c) => c['is_active'] != false)
            .toList();
        if (active.isNotEmpty) {
          _navStack
              .addAll(_buildAncestorChain(widget.initialCategory!, active));
        } else {
          _navStack.add(widget.initialCategory!);
        }
      });
    } else if (widget.initialCategory == null &&
        oldWidget.initialCategory != null) {
      setState(() => _navStack.clear());
    }
    if (widget.initialFilter != null &&
        widget.initialFilter != oldWidget.initialFilter) {
      setState(() => _typeFilter = widget.initialFilter!);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog({bool silent = false}) async {
    final hasData = _allCategories.isNotEmpty || _allListings.isNotEmpty;
    if (!silent && !hasData) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final results = await Future.wait([
        _api.getCatalogCategories(),
        _api.getCatalogListings(),
      ]);

      if (!mounted) return;
      final cats = results[0] is List ? results[0] as List : [];
      final list = (results[1] is Map && results[1]['items'] is List)
          ? results[1]['items'] as List
          : (results[1] is List ? results[1] as List : []);

      setState(() {
        _allCategories = cats;
        _allListings = list;
        if (!silent &&
            widget.initialCategory != null &&
            _navStack.length <= 1) {
          final active = cats
              .whereType<Map<String, dynamic>>()
              .where((c) => c['is_active'] != false)
              .toList();
          if (active.isNotEmpty) {
            _navStack
              ..clear()
              ..addAll(_buildAncestorChain(widget.initialCategory!, active));
          }
        }
        _isLoading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (!silent || !hasData) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> get _activeCategories => _allCategories
      .whereType<Map<String, dynamic>>()
      .where((c) => c['is_active'] != false)
      .toList();

  List<Map<String, dynamic>> get _rootCategories =>
      _activeCategories.where((c) {
        final pid = c['parent_id']?.toString();
        return pid == null || pid.isEmpty;
      }).toList();

  Map<String, dynamic>? get _scopedRootCategory {
    if (!widget.scopeToInitialRoot || widget.initialCategory == null) {
      return null;
    }
    return _navStack.isNotEmpty ? _navStack.first : widget.initialCategory;
  }

  Map<String, dynamic>? get _currentCategory =>
      _navStack.isNotEmpty ? _navStack.last : null;

  List<Map<String, dynamic>> get _displayedSubcategories {
    final currentId = _currentCategory?['id']?.toString();
    return _activeCategories.where((c) {
      final parentId = c['parent_id']?.toString();
      if (currentId == null) {
        return parentId == null || parentId.isEmpty;
      }
      return parentId == currentId;
    }).toList();
  }

  Set<String> _collectCategoryTreeIds(String rootId) {
    final ids = <String>{rootId};
    bool added = true;
    while (added) {
      added = false;
      for (final c in _activeCategories) {
        final id = c['id']?.toString() ?? '';
        final parentId = c['parent_id']?.toString() ?? '';
        if (id.isNotEmpty && ids.contains(parentId) && !ids.contains(id)) {
          ids.add(id);
          added = true;
        }
      }
    }
    return ids;
  }

  int _optionCountForCategory(String categoryId) {
    final treeIds = _collectCategoryTreeIds(categoryId);
    return _allListings.whereType<Map<String, dynamic>>().where((l) {
      if (l['is_active'] != true) return false;
      if (l['approval_status'] != null &&
          l['approval_status']?.toString().toLowerCase() != 'approved') {
        return false;
      }
      return treeIds.contains(l['category_id']?.toString());
    }).length;
  }

  List<Map<String, dynamic>> get _displayedListings {
    final currentId = _currentCategory?['id']?.toString();
    final allowedCatIds =
        currentId == null ? null : _collectCategoryTreeIds(currentId);

    return _allListings.whereType<Map<String, dynamic>>().where((l) {
      if (l['is_active'] != true) return false;
      if (l['approval_status'] != null &&
          l['approval_status']?.toString().toLowerCase() != 'approved') {
        return false;
      }
      if (allowedCatIds != null &&
          !allowedCatIds.contains(l['category_id']?.toString())) {
        return false;
      }
      if (_typeFilter != 'all') {
        final type = l['listing_type']?.toString().toLowerCase() ?? 'service';
        final isService =
            type.contains('service') || type == 'bookable_service';
        if (_typeFilter == 'product' && isService) return false;
        if (_typeFilter == 'service' && !isService) return false;
      }
      if (_searchQuery.isNotEmpty) {
        final title = l['title']?.toString().toLowerCase() ?? '';
        if (!title.contains(_searchQuery.toLowerCase())) return false;
      }
      return true;
    }).toList();
  }

  void _openOrderSheet(Map<String, dynamic> listing) {
    final type = listing['listing_type']?.toString().toLowerCase() ?? 'service';
    final isService = type.contains('service') || type == 'bookable_service';
    final isWide = MediaQuery.sizeOf(context).width >= 700;

    final sheetContent = isService
        ? ServiceBookingSheet(listing: listing, onBooked: widget.onOrderPlaced)
        : ProductOrderSheet(
            listing: listing, onOrderPlaced: widget.onOrderPlaced);

    if (isWide) {
      showDialog(
        context: context,
        builder: (_) => Dialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 740),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Material(color: Colors.white, child: sheetContent),
            ),
          ),
        ),
      );
    } else {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => sheetContent,
      );
    }
  }

  void _showTypeFilterSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Filter Listings',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              _buildFilterOption(ctx, 'All Listings', 'all'),
              _buildFilterOption(ctx, 'Products & Materials', 'product'),
              _buildFilterOption(ctx, 'Services & Bookings', 'service'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterOption(BuildContext ctx, String label, String value) {
    final selected = _typeFilter == value;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_off,
        color: selected ? AppTheme.primaryGreen : AppTheme.textMuted,
      ),
      title: Text(
        label,
        style: TextStyle(
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: AppTheme.textPrimary,
        ),
      ),
      onTap: () {
        setState(() => _typeFilter = value);
        Navigator.pop(ctx);
      },
    );
  }

  Widget _buildCategorySidebar() {
    final scopedRoot = _scopedRootCategory;
    final scopedRootId = scopedRoot?['id']?.toString();
    final List<Map<String, dynamic>> sidebarCats = scopedRootId != null
        ? _activeCategories.where((c) {
            final pid = c['parent_id']?.toString() ?? '';
            return pid == scopedRootId;
          }).toList()
        : _rootCategories;
    final activeNodeId = _currentCategory?['id']?.toString();
    final headingLabel = scopedRoot != null
        ? '${scopedRoot['name'] ?? 'Service'}'
        : 'Categories';

    return Container(
      width: 250,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            headingLabel,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 18,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          if (scopedRoot != null) ...[
            Builder(builder: (context) {
              final allSelected = activeNodeId == scopedRootId;
              final rootCount = _optionCountForCategory(scopedRootId!);
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color:
                      allSelected ? AppTheme.primaryGreen : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    onTap: () {
                      setState(() {
                        _navStack
                          ..clear()
                          ..add(scopedRoot);
                      });
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Icon(
                            Icons.grid_view_rounded,
                            size: 18,
                            color: allSelected
                                ? Colors.white
                                : AppTheme.primaryGreenDark,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'All in ${scopedRoot['name'] ?? 'Service'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: allSelected
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: allSelected
                                    ? Colors.white
                                    : AppTheme.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$rootCount',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: allSelected
                                  ? Colors.white
                                  : AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
          ...sidebarCats.map((cat) {
            final id = cat['id']?.toString() ?? '';
            final name = cat['name']?.toString() ?? 'Category';
            final count = _optionCountForCategory(id);
            final selected = scopedRoot != null
                ? activeNodeId == id
                : (_navStack.isNotEmpty &&
                    _navStack.first['id']?.toString() == id);
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: selected ? AppTheme.primaryGreen : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  onTap: () {
                    setState(() {
                      if (scopedRoot != null) {
                        _navStack
                          ..clear()
                          ..add(scopedRoot)
                          ..add(cat);
                      } else {
                        _navStack
                          ..clear()
                          ..add(cat);
                      }
                    });
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    child: Row(
                      children: [
                        Icon(
                          CategoryVisuals.iconForName(name),
                          size: 18,
                          color: selected
                              ? Colors.white
                              : AppTheme.primaryGreenDark,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight:
                                  selected ? FontWeight.w700 : FontWeight.w600,
                              color: selected
                                  ? Colors.white
                                  : AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '$count',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: selected
                                ? Colors.white
                                : AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    final hint = _currentCategory != null
        ? 'Search in ${_currentCategory!['name']}...'
        : 'Search products & services...';

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: TextField(
        controller: _searchCtrl,
        onChanged: (val) => setState(() => _searchQuery = val.trim()),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 13.5),
          prefixIcon: const Icon(Icons.search_rounded,
              color: AppTheme.primaryGreen, size: 20),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.close_rounded,
                      size: 18, color: AppTheme.textSecondary),
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _searchQuery = '');
                  },
                )
              : null,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
      ),
    );
  }

  Widget _buildFilterChipsRow() {
    final subcats = _displayedSubcategories;
    final scopedRoot = _scopedRootCategory;
    final isAllSelected =
        scopedRoot != null ? _navStack.length <= 1 : _navStack.isEmpty;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: _buildPillChip(
              label: 'All',
              icon: Icons.grid_view_rounded,
              isSelected: isAllSelected,
              onTap: () => setState(() {
                _navStack.clear();
                if (scopedRoot != null) {
                  _navStack.add(scopedRoot);
                }
              }),
            ),
          ),
          ...subcats.map((cat) {
            final name = cat['name']?.toString() ?? 'Category';
            final isSelected =
                _currentCategory?['id']?.toString() == cat['id']?.toString();
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _buildPillChip(
                label: name,
                icon: CategoryVisuals.iconForName(name),
                isSelected: isSelected,
                onTap: () {
                  setState(() {
                    _navStack.add(cat);
                  });
                },
              ),
            );
          }),
          Container(
            height: 24,
            width: 1,
            color: AppTheme.borderSubtle,
            margin: const EdgeInsets.symmetric(horizontal: 4),
          ),
          const SizedBox(width: 4),
          _buildPillChip(
            label: _typeFilter == 'all'
                ? 'Filter'
                : (_typeFilter == 'product' ? 'Products' : 'Services'),
            icon: Icons.filter_alt_outlined,
            isSelected: _typeFilter != 'all',
            onTap: _showTypeFilterSheet,
          ),
        ],
      ),
    );
  }

  Widget _buildPillChip({
    required String label,
    IconData? icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: isSelected ? AppTheme.primaryGreen : AppTheme.surfaceWhite,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: isSelected ? AppTheme.primaryGreen : AppTheme.borderSubtle,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 15,
                  color: isSelected ? Colors.white : AppTheme.textSecondary,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isSelected ? Colors.white : AppTheme.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSubcategoryCards(
      List<Map<String, dynamic>> subcats, bool isWide) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: subcats.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final sub = subcats[index];
        final id = sub['id']?.toString() ?? '';
        final name = sub['name']?.toString() ?? 'Subcategory';
        final count = _optionCountForCategory(id);
        final imgWidth = isWide ? 180.0 : 104.0;

        return Material(
          color: AppTheme.surfaceWhite,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            onTap: () => setState(() => _navStack.add(sub)),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              height: isWide ? 128 : 106,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Row(
                children: [
                  CategoryVisuals.buildThumbnail(
                    item: sub,
                    fallbackTitle: name,
                    size: imgWidth,
                    borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(13),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15.5,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '$count ${count == 1 ? 'option' : 'options'}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          Align(
                            alignment: Alignment.bottomRight,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 7),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryGreen,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Browse',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  SizedBox(width: 4),
                                  Icon(Icons.arrow_forward_rounded,
                                      size: 14, color: Colors.white),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Horizontal service/product card matching the reference video:
  /// Left image | Right: Title + ₹Price/unit + View Details + Add to Cart.
  /// Strictly omits vendor names, MOQ, transport controls, and fake discounts/ratings.
  Widget _buildHorizontalServiceCard(Map<String, dynamic> item, bool isWide) {
    final title = item['title']?.toString() ?? 'Listing';
    final type = item['listing_type']?.toString().toLowerCase() ?? '';
    final isService = type.contains('service') || type == 'bookable_service';
    final finP = (item['final_price'] as num?)?.toDouble();
    final regP = (item['regular_price'] as num?)?.toDouble();
    final uPrice = (item['unit_price'] as num?)?.toDouble();
    final price = finP ?? regP ?? uPrice;
    final unit = item['pricing_unit']?.toString().trim() ?? '';
    final imgSize = isWide ? 156.0 : 108.0;

    return Material(
      color: AppTheme.surfaceWhite,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: () => _openOrderSheet(item),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.borderSubtle),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CategoryVisuals.buildThumbnail(
                item: item,
                fallbackTitle: title,
                size: imgSize,
                borderRadius: BorderRadius.circular(12),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15.5,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    if (price != null && price > 0) ...[
                      const SizedBox(height: 6),
                      Text(
                        unit.isNotEmpty
                            ? '₹${price.toStringAsFixed(0)} / $unit'
                            : '₹${price.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                          color: AppTheme.primaryGreenDark,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => _openOrderSheet(item),
                          style: TextButton.styleFrom(
                            foregroundColor: AppTheme.textSecondary,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                          ),
                          child: const Text(
                            'View Details',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ),
                        ElevatedButton.icon(
                          onPressed: () => _openOrderSheet(item),
                          icon: Icon(
                            isService
                                ? Icons.calendar_today_rounded
                                : Icons.add_shopping_cart_rounded,
                            size: 16,
                          ),
                          label: Text(isService ? 'Book' : 'Add to Cart'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryGreen,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(999),
                            ),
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
    );
  }

  Widget _buildMainContent(bool isWide) {
    final current = _currentCategory;
    final subcats = _displayedSubcategories;
    final listings = _displayedListings;
    final heading = current?['name']?.toString() ?? 'Explore Catalog';
    final showSubcategoryCards =
        current != null && subcats.isNotEmpty && _searchQuery.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_scopedRootCategory != null
            ? _navStack.length > 1
            : _navStack.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: TextButton.icon(
              onPressed: () => setState(() => _navStack.removeLast()),
              icon: const Icon(Icons.arrow_back_rounded, size: 16),
              label: const Text('Back'),
              style: TextButton.styleFrom(
                foregroundColor: AppTheme.textSecondary,
                padding: EdgeInsets.zero,
              ),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Text(
                '$heading (${listings.length} ${listings.length == 1 ? 'result' : 'results'})',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 20,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (!isWide) ...[
          _buildSearchBar(),
          const SizedBox(height: 12),
        ],
        _buildFilterChipsRow(),
        const SizedBox(height: 16),
        if (showSubcategoryCards) ...[
          _buildSubcategoryCards(subcats, isWide),
          const SizedBox(height: 18),
        ],
        if (listings.isEmpty)
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: AppTheme.surfaceWhite,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: EmptyStateView(
              icon: Icons.inventory_2_outlined,
              title: 'No listings found',
              subtitle:
                  'Try clearing your filters or choosing another category.',
              actionLabel: ((_scopedRootCategory != null
                          ? _navStack.length > 1
                          : _navStack.isNotEmpty) ||
                      _searchQuery.isNotEmpty ||
                      _typeFilter != 'all')
                  ? 'Reset Filters'
                  : null,
              onAction: ((_scopedRootCategory != null
                          ? _navStack.length > 1
                          : _navStack.isNotEmpty) ||
                      _searchQuery.isNotEmpty ||
                      _typeFilter != 'all')
                  ? () {
                      _searchCtrl.clear();
                      final scoped = _scopedRootCategory;
                      setState(() {
                        _navStack.clear();
                        if (scoped != null) _navStack.add(scoped);
                        _searchQuery = '';
                        _typeFilter = 'all';
                      });
                    }
                  : null,
            ),
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: listings.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, index) =>
                _buildHorizontalServiceCard(listings[index], isWide),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 1024;

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.primaryGreen),
            )
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline_rounded,
                            size: 48, color: AppTheme.primaryGreen),
                        const SizedBox(height: 12),
                        Text(
                          'Error loading catalog: $_error',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: _loadCatalog,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryGreen,
                            foregroundColor: Colors.white,
                          ),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  color: AppTheme.primaryGreen,
                  onRefresh: () => _loadCatalog(silent: true),
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: Column(
                      children: [
                        ResponsiveContainer(
                          maxWidth: 1280,
                          padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
                          child: isDesktop
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildCategorySidebar(),
                                    const SizedBox(width: 24),
                                    Expanded(child: _buildMainContent(true)),
                                  ],
                                )
                              : _buildMainContent(false),
                        ),
                        if (widget.footer != null) widget.footer!,
                      ],
                    ),
                  ),
                ),
    );
  }
}

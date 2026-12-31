import 'dart:async';
import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/responsive.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/admin_badge.dart';
import '../widgets/empty_state_view.dart';

class HomeSectionsScreen extends StatefulWidget {
  final AdminApiClient? client;

  const HomeSectionsScreen({super.key, this.client});

  @override
  State<HomeSectionsScreen> createState() => _HomeSectionsScreenState();
}

class _HomeSectionsScreenState extends State<HomeSectionsScreen>
    with AdminAutoRefreshMixin {
  late final AdminApiClient _client = widget.client ?? AdminApiClient();

  @override
  Set<AdminSyncTopic> get syncTopics => const {
        AdminSyncTopic.homeSections,
        AdminSyncTopic.servicesCategories,
      };

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadData(silent: silent);

  bool _loading = true;
  String? _error;
  String _savingSection = '';
  String _searchQuery = '';
  final Set<String> _dirtySections = {};
  Timer? _autoSaveTimer;

  List<ServiceCategoryItem> _mainServices = [];
  List<HomeServiceSectionEntry> _ourServices = [];
  List<HomeServiceSectionEntry> _popularServices = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadData({bool silent = false}) async {
    if (!silent &&
        _mainServices.isEmpty &&
        _ourServices.isEmpty &&
        _popularServices.isEmpty) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final results = await Future.wait([
        _client.getCategories(),
        _client.getHomeServiceSections(),
      ]);
      if (!mounted) return;

      final cats = results[0] as List<ServiceCategoryItem>;
      final roots = cats
          .where((c) =>
              (c.parentId == null || c.parentId!.isEmpty) &&
              !c.isArchived &&
              c.isActive)
          .toList()
        ..sort((a, b) => a.sortOrder != b.sortOrder
            ? a.sortOrder.compareTo(b.sortOrder)
            : a.name.toLowerCase().compareTo(b.name.toLowerCase()));

      final secData = results[1] as HomeServiceSectionsData;
      setState(() {
        _mainServices = roots;
        if (!silent || !_dirtySections.contains('our_services')) {
          _ourServices =
              List<HomeServiceSectionEntry>.from(secData.ourServices);
        }
        if (!silent || !_dirtySections.contains('popular_services')) {
          _popularServices =
              List<HomeServiceSectionEntry>.from(secData.popularServices);
        }
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_mainServices.isEmpty &&
            _ourServices.isEmpty &&
            _popularServices.isEmpty) {
          _error = e.toString().replaceAll('Exception: ', '');
        }
        _loading = false;
      });
    }
  }

  List<HomeServiceSectionEntry> _listFor(String sectionType) =>
      sectionType == 'our_services' ? _ourServices : _popularServices;

  void _setListFor(String sectionType, List<HomeServiceSectionEntry> items,
      {bool markDirty = true}) {
    final normalized = [
      for (int i = 0; i < items.length; i++) items[i].copyWith(displayOrder: i),
    ];
    setState(() {
      if (markDirty) {
        _dirtySections.add(sectionType);
      } else {
        _dirtySections.remove(sectionType);
      }
      if (sectionType == 'our_services') {
        _ourServices = normalized;
      } else {
        _popularServices = normalized;
      }
    });
    if (markDirty) {
      _autoSaveTimer?.cancel();
      _autoSaveTimer = Timer(const Duration(milliseconds: 500), () {
        if (mounted && _dirtySections.contains(sectionType)) {
          _saveSection(sectionType, silentSuccess: true);
        }
      });
    }
  }

  void _addMainService(String sectionType, ServiceCategoryItem cat) {
    final current = List<HomeServiceSectionEntry>.from(_listFor(sectionType));
    if (current.any((e) => e.categoryId == cat.id)) return;
    current.add(HomeServiceSectionEntry(
      sectionType: sectionType,
      categoryId: cat.id,
      displayOrder: current.length,
      isActive: true,
      name: cat.name,
      slug: cat.slug,
      iconUrl: cat.iconUrl,
      bookingRules: cat.bookingRules,
      categoryIsActive: cat.isActive,
    ));
    _setListFor(sectionType, current);
  }

  void _removeAt(String sectionType, int index) {
    final current = List<HomeServiceSectionEntry>.from(_listFor(sectionType));
    if (index < 0 || index >= current.length) return;
    current.removeAt(index);
    _setListFor(sectionType, current);
  }

  void _moveItem(String sectionType, int index, int delta) {
    final current = List<HomeServiceSectionEntry>.from(_listFor(sectionType));
    final target = index + delta;
    if (target < 0 || target >= current.length) return;
    final item = current.removeAt(index);
    current.insert(target, item);
    _setListFor(sectionType, current);
  }

  void _toggleActive(String sectionType, int index, bool val) {
    final current = List<HomeServiceSectionEntry>.from(_listFor(sectionType));
    if (index < 0 || index >= current.length) return;
    current[index] = current[index].copyWith(isActive: val);
    _setListFor(sectionType, current);
  }

  Future<void> _saveSection(String sectionType,
      {bool silentSuccess = false}) async {
    _autoSaveTimer?.cancel();
    if (_savingSection.isNotEmpty) return;
    setState(() => _savingSection = sectionType);
    try {
      final saved = await _client.saveHomeServiceSection(
          sectionType, _listFor(sectionType));
      if (!mounted) return;
      _setListFor(sectionType, saved, markDirty: false);
      AdminSyncService.instance.invalidate(const [AdminSyncTopic.homeSections]);
      if (!silentSuccess) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AdminTheme.pine700,
            content: Text(sectionType == 'our_services'
                ? 'Our Services configuration saved.'
                : 'Popular Services configuration saved.'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AdminTheme.error,
          content: Text('Failed to save: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _savingSection = '');
    }
  }

  Widget _buildServiceThumb(String? imageUrl, {double size = 40}) {
    final url = imageUrl?.trim() ?? '';
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AdminTheme.pine50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Icon(Icons.layers_outlined,
          size: size * 0.5, color: AdminTheme.pine700),
    );
    if (!url.startsWith('http')) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => fallback,
      ),
    );
  }

  Widget _buildConfiguredCard(String sectionType) {
    final items = _listFor(sectionType);
    final isPopular = sectionType == 'popular_services';
    final isSaving = _savingSection == sectionType;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isPopular
                        ? 'Popular Services Configuration'
                        : 'Our Services Configuration',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AdminTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    isPopular
                        ? 'Customer Home displays all active selections configured here regardless of customer location.'
                        : 'Customer Home displays all active selections regardless of vendor availability or address.',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AdminTheme.textSecondary,
                    ),
                  ),
                ],
              ),
              ElevatedButton.icon(
                onPressed: isSaving ? null : () => _saveSection(sectionType),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AdminTheme.pine700,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                ),
                icon: isSaving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.save_outlined, size: 17),
                label: Text(isSaving ? 'Saving...' : 'Save Configuration'),
              ),
            ],
          ),
          const Divider(height: 24, color: AdminTheme.border),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: EmptyStateView(
                icon: Icons.layers_clear_outlined,
                title: 'No Main Services Selected',
                message: isPopular
                    ? 'Select existing Main Services to feature under Popular Services.'
                    : 'Select existing Main Services to feature under Our Services.',
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, idx) {
                final item = items[idx];
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AdminTheme.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AdminTheme.border),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: AdminTheme.pine50,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Center(
                          child: Text(
                            '${idx + 1}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                              color: AdminTheme.pine700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _buildServiceThumb(item.effectiveImageUrl),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                                color: AdminTheme.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Wrap(
                              spacing: 6,
                              children: [
                                AdminBadge(
                                  label: item.isActive ? 'Active' : 'Inactive',
                                  status: item.isActive ? 'active' : 'inactive',
                                ),
                                if (!item.categoryIsActive)
                                  const AdminBadge(
                                    label: 'Catalogue Inactive',
                                    status: 'warning',
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Move Up',
                        onPressed: idx > 0
                            ? () => _moveItem(sectionType, idx, -1)
                            : null,
                        icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                      ),
                      IconButton(
                        tooltip: 'Move Down',
                        onPressed: idx < items.length - 1
                            ? () => _moveItem(sectionType, idx, 1)
                            : null,
                        icon:
                            const Icon(Icons.arrow_downward_rounded, size: 18),
                      ),
                      Switch(
                        value: item.isActive,
                        onChanged: (v) => _toggleActive(sectionType, idx, v),
                      ),
                      IconButton(
                        tooltip: 'Remove from section',
                        onPressed: () => _removeAt(sectionType, idx),
                        icon: const Icon(Icons.delete_outline_rounded,
                            size: 19, color: AdminTheme.error),
                      ),
                    ],
                  ),
                );
              },
            ),
          const SizedBox(height: 18),
          _buildSectionPreview(sectionType, items),
        ],
      ),
    );
  }

  Widget _buildSectionPreview(
      String sectionType, List<HomeServiceSectionEntry> items) {
    final activePreview = items.where((e) => e.isActive).toList();
    final title =
        sectionType == 'our_services' ? 'Our Services' : 'Popular Services';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AdminTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.visibility_outlined,
                  size: 16, color: AdminTheme.pine700),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Customer Home Preview — $title (${activePreview.length} active)',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AdminTheme.pine700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (activePreview.isEmpty)
            const Text(
              'No active Main Services in preview.',
              style: TextStyle(fontSize: 12.5, color: AdminTheme.textSecondary),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: activePreview.map((entry) {
                  return Container(
                    width: 140,
                    margin: const EdgeInsets.only(right: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AdminTheme.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildServiceThumb(entry.effectiveImageUrl, size: 78),
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            entry.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                              color: AdminTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMainServicesBrowser(String sectionType) {
    final selectedIds = _listFor(sectionType).map((e) => e.categoryId).toSet();
    final q = _searchQuery.toLowerCase();
    final filtered = _mainServices
        .where((c) => q.isEmpty || c.name.toLowerCase().contains(q))
        .toList();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Existing Main Services',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AdminTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Select Main Services created in Services Management. Same Main Service can appear in both sections.',
            style: TextStyle(fontSize: 12.5, color: AdminTheme.textSecondary),
          ),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(
              hintText: 'Search Main Services...',
              prefixIcon: Icon(Icons.search, size: 18),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _searchQuery = v.trim()),
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  'No matching active Main Services found.',
                  style: TextStyle(color: AdminTheme.textSecondary),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: filtered.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, idx) {
                final cat = filtered[idx];
                final added = selectedIds.contains(cat.id);
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: added ? AdminTheme.pine50 : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AdminTheme.border),
                  ),
                  child: Row(
                    children: [
                      _buildServiceThumb(cat.effectiveImageUrl, size: 36),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          cat.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                      added
                          ? const AdminBadge(
                              label: 'Selected',
                              status: 'active',
                            )
                          : OutlinedButton.icon(
                              onPressed: () =>
                                  _addMainService(sectionType, cat),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AdminTheme.pine700,
                                side:
                                    const BorderSide(color: AdminTheme.pine700),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              icon: const Icon(Icons.add, size: 15),
                              label: const Text('Add',
                                  style: TextStyle(fontSize: 12)),
                            ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildSectionTab(String sectionType) {
    final hasUnsaved = _dirtySections.contains(sectionType);
    final isSaving = _savingSection == sectionType;
    return Column(
      children: [
        Expanded(
          child: AdminResponsiveBuilder(
            mobile: (_, __) => SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  _buildConfiguredCard(sectionType),
                  const SizedBox(height: 16),
                  _buildMainServicesBrowser(sectionType),
                ],
              ),
            ),
            desktop: (_, __) => SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: _buildConfiguredCard(sectionType)),
                  const SizedBox(width: 20),
                  Expanded(
                      flex: 2, child: _buildMainServicesBrowser(sectionType)),
                ],
              ),
            ),
          ),
        ),
        if (hasUnsaved)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            decoration: const BoxDecoration(
              color: AdminTheme.white,
              border: Border(top: BorderSide(color: AdminTheme.border)),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline,
                    size: 18, color: AdminTheme.warning),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'You have unsaved order or selection changes.',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AdminTheme.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: isSaving ? null : () => _saveSection(sectionType),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AdminTheme.pine700,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 12),
                  ),
                  icon: isSaving
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.save_outlined, size: 17),
                  label: Text(isSaving ? 'Saving...' : 'Save Changes'),
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AdminTheme.pine700),
      );
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: AdminTheme.error)),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _loadData,
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: AdminTheme.border)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              children: [
                const Expanded(
                  child: TabBar(
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    labelColor: AdminTheme.pine700,
                    unselectedLabelColor: AdminTheme.textSecondary,
                    indicatorColor: AdminTheme.pine700,
                    indicatorWeight: 3,
                    labelStyle:
                        TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                    tabs: [
                      Tab(text: 'Our Services'),
                      Tab(text: 'Popular Services'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                _buildSectionTab('our_services'),
                _buildSectionTab('popular_services'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

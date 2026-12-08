import 'package:flutter/material.dart';
import '../../../core/api/api_client.dart';
import '../../../core/catalog/vendor_category_tree.dart';
import '../../../core/sync/data_sync_service.dart';
import '../../../core/theme/app_theme.dart';

export '../../../core/catalog/vendor_category_tree.dart';

class VendorCategoryManagerDialog extends StatefulWidget {
  final ApiClient apiClient;
  final List<Map<String, dynamic>> approvedMainServices;
  final Map<String, dynamic>? lockedMainService;
  final List<dynamic> listings;
  final void Function(VendorCategoryOption category)? onAddListingInCategory;

  const VendorCategoryManagerDialog({
    super.key,
    required this.apiClient,
    required this.approvedMainServices,
    this.lockedMainService,
    required this.listings,
    this.onAddListingInCategory,
  });

  @override
  State<VendorCategoryManagerDialog> createState() =>
      _VendorCategoryManagerDialogState();
}

class _VendorCategoryManagerDialogState
    extends State<VendorCategoryManagerDialog> {
  String? _selectedMainServiceId;
  String _visibilityFilter = 'active'; // active | archived | all
  List<Map<String, dynamic>> _categories = [];
  bool _loading = true;
  bool _hasLoadedOnce = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectedMainServiceId = widget.lockedMainService?['id']?.toString() ??
        (widget.approvedMainServices.isNotEmpty
            ? widget.approvedMainServices.first['id']?.toString()
            : null);
    _loadCategories();
  }

  Future<void> _loadCategories({bool silent = false}) async {
    final shouldSilent = silent || _hasLoadedOnce;
    if (!shouldSilent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final raw = await widget.apiClient.listVendorCategories(
        mainServiceId: _selectedMainServiceId,
      );
      if (!mounted) return;
      final list = raw is List
          ? raw
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];
      setState(() {
        _categories = list;
        _hasLoadedOnce = true;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (!shouldSilent) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  int _childCount(String categoryId) {
    return _categories
        .where((c) => c['parent_id']?.toString() == categoryId)
        .length;
  }

  int _listingCount(String categoryId) {
    return widget.listings
        .whereType<Map>()
        .where((l) => l['vendor_category_id']?.toString() == categoryId)
        .length;
  }

  Future<void> _openCreateOrEditModal({
    VendorCategoryOption? editing,
    String? initialParentId,
  }) async {
    final mainId = _selectedMainServiceId ?? '';
    if (mainId.isEmpty) {
      setState(() => _error = 'Please select an approved Main Service first.');
      return;
    }

    String? parentId = editing != null ? editing.parentId : initialParentId;
    final excludedIds = editing != null
        ? collectVendorCategorySubtreeIds(_categories, editing.id)
        : <String>{};
    final parentOptions = buildVendorCategoryOptions(
      _categories,
      mainServiceId: mainId,
      excludeSubtreeRootIds: excludedIds,
    );
    if (parentId != null &&
        parentOptions.every((opt) => opt.id != parentId)) {
      parentId = null;
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _VendorCategoryFormDialog(
        apiClient: widget.apiClient,
        mainServiceId: mainId,
        editing: editing,
        initialParentId: parentId,
        parentOptions: parentOptions,
      ),
    );

    if (saved == true) {
      await _loadCategories(silent: true);
      DataSyncService.instance.invalidate(const [
        SyncTopic.vendorCategories,
        SyncTopic.vendorListings,
      ]);
    }
  }

  Future<void> _moveSibling(VendorCategoryOption node, int delta) async {
    if (_busy) return;
    final siblings = _categories.where((c) {
      if (c['main_service_id']?.toString() != node.mainServiceId) return false;
      final pid = c['parent_id']?.toString();
      final npid = node.parentId;
      if ((pid == null || pid.isEmpty) && (npid == null || npid.isEmpty)) {
        return true;
      }
      return pid == npid;
    }).toList();

    siblings.sort((a, b) {
      final sa = (a['sort_order'] as num?)?.toInt() ?? 0;
      final sb = (b['sort_order'] as num?)?.toInt() ?? 0;
      if (sa != sb) return sa.compareTo(sb);
      return (a['name']?.toString() ?? '')
          .toLowerCase()
          .compareTo((b['name']?.toString() ?? '').toLowerCase());
    });

    final idx = siblings.indexWhere((c) => c['id']?.toString() == node.id);
    final swapIdx = idx + delta;
    if (idx < 0 || swapIdx < 0 || swapIdx >= siblings.length) return;

    final moved = siblings.removeAt(idx);
    siblings.insert(swapIdx, moved);

    final reorderItems = List.generate(
      siblings.length,
      (i) => {'id': siblings[i]['id'].toString(), 'sort_order': i},
    );

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.apiClient.reorderVendorCategories(reorderItems);
      await _loadCategories(silent: true);
      DataSyncService.instance.invalidate(const [
        SyncTopic.vendorCategories,
        SyncTopic.vendorListings,
      ]);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceAll('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDelete(VendorCategoryOption node) async {
    final childCnt = _childCount(node.id);
    if (childCnt > 0) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cannot Delete Parent Group'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              '"${node.name}" still has $childCnt nested subgroup${childCnt == 1 ? '' : 's'}. Move or delete its subgroups first so nested items are not lost.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Got it'),
            ),
          ],
        ),
      );
      return;
    }

    final assignedCnt = _listingCount(node.id);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${node.name}"?'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            assignedCnt > 0
                ? '$assignedCnt listing${assignedCnt == 1 ? '' : 's'} currently use this group. Deleting the group will NOT delete those listings — they will safely become ungrouped.'
                : 'This category group has no subgroups or listings and will be removed.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Group'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.apiClient.deleteVendorCategory(node.id);
      await _loadCategories(silent: true);
      DataSyncService.instance.invalidate(const [
        SyncTopic.vendorCategories,
        SyncTopic.vendorListings,
      ]);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceAll('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmArchiveOrRestore(VendorCategoryOption node) async {
    if (_busy) return;
    final archiving = node.isActive;
    if (archiving) {
      final subtreeIds = collectVendorCategorySubtreeIds(_categories, node.id);
      final descendantCount = (subtreeIds.length - 1).clamp(0, 9999);
      final affectedListings = widget.listings
          .whereType<Map>()
          .where((l) => subtreeIds.contains(l['vendor_category_id']?.toString() ?? ''))
          .length;
      final hasChildrenOrListings = descendantCount > 0 || affectedListings > 0;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Archive "${node.name}"?'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hasChildrenOrListings) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.amber.shade300),
                    ),
                    child: Text(
                      [
                        'Warning:',
                        if (descendantCount > 0)
                          '$descendantCount nested subgroup${descendantCount == 1 ? '' : 's'}',
                        if (descendantCount > 0 && affectedListings > 0) 'and',
                        if (affectedListings > 0)
                          '$affectedListings assigned listing${affectedListings == 1 ? '' : 's'}',
                        'belong under "${node.name}". Archiving a parent category hides its descendants and their category grouping from customers.',
                      ].join(' '),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.amber.shade900,
                      ),
                    ),
                  ),
                ],
                const Text(
                  'No categories, listings, or historical orders will be deleted. You can restore this category anytime from the Archived filter.',
                  style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade800,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Archive Category'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.apiClient.updateVendorCategory(node.id, {
        'main_service_id': node.mainServiceId,
        if (node.parentId != null && node.parentId!.isNotEmpty)
          'parent_id': node.parentId
        else
          'move_to_root': true,
        'name': node.name,
        'description': node.description,
        'is_active': !archiving,
      });
      await _loadCategories(silent: true);
      DataSyncService.instance.invalidate(const [
        SyncTopic.vendorCategories,
        SyncTopic.vendorListings,
      ]);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceAll('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allOptions = buildVendorCategoryOptions(
      _categories,
      mainServiceId: _selectedMainServiceId,
    );
    final activeCount = allOptions.where((o) => o.isActive).length;
    final archivedCount = allOptions.where((o) => !o.isActive).length;
    final options = _visibilityFilter == 'active'
        ? allOptions.where((o) => o.isActive).toList()
        : (_visibilityFilter == 'archived'
            ? allOptions.where((o) => !o.isActive).toList()
            : allOptions);

    final siblingGroups = <String, int>{};
    for (final opt in options) {
      final key = opt.parentId ?? '__root__';
      siblingGroups[key] = (siblingGroups[key] ?? 0) + 1;
    }

    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.account_tree_outlined, color: AppTheme.primaryGreen),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'My Catalogue Categories',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 560),
        child: SizedBox(
          width: double.maxFinite,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Organise your products and services into custom groups and unlimited nested subgroups under your approved Admin Main Services.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 260,
                    child: DropdownButtonFormField<String>(
                      initialValue: _selectedMainServiceId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Approved Main Service',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: widget.approvedMainServices
                          .map((ms) => DropdownMenuItem<String>(
                                value: ms['id']?.toString(),
                                child: Text(
                                  ms['name']?.toString() ?? 'Service',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ))
                          .toList(),
                      onChanged: widget.lockedMainService != null
                          ? null
                          : (val) {
                              setState(() => _selectedMainServiceId = val);
                              _loadCategories();
                            },
                    ),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryGreen,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add Root Group'),
                    onPressed: _busy ? null : () => _openCreateOrEditModal(),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: Text('Active ($activeCount)',
                        style: const TextStyle(fontSize: 12)),
                    selected: _visibilityFilter == 'active',
                    selectedColor: AppTheme.primaryGreenLight,
                    onSelected: (_) =>
                        setState(() => _visibilityFilter = 'active'),
                  ),
                  ChoiceChip(
                    label: Text('Archived ($archivedCount)',
                        style: const TextStyle(fontSize: 12)),
                    selected: _visibilityFilter == 'archived',
                    selectedColor: Colors.amber.shade100,
                    onSelected: (_) =>
                        setState(() => _visibilityFilter = 'archived'),
                  ),
                  ChoiceChip(
                    label: Text('All (${allOptions.length})',
                        style: const TextStyle(fontSize: 12)),
                    selected: _visibilityFilter == 'all',
                    selectedColor: AppTheme.primaryGreenLight,
                    onSelected: (_) =>
                        setState(() => _visibilityFilter = 'all'),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.red.shade200),
                  ),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.red, fontSize: 12),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Expanded(
                child: _loading
                    ? const Center(
                        child: CircularProgressIndicator(
                            color: AppTheme.primaryGreen),
                      )
                    : options.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _visibilityFilter == 'archived'
                                        ? Icons.archive_outlined
                                        : Icons.folder_open_outlined,
                                    size: 42,
                                    color: Colors.grey,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _visibilityFilter == 'archived'
                                        ? 'No archived categories'
                                        : 'No custom categories created yet',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _visibilityFilter == 'archived'
                                        ? 'Archived categories remain saved here and can be restored anytime.'
                                        : 'Your listings currently display directly under this service. Add custom groups anytime to organise them.',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: options.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 6),
                            itemBuilder: (_, idx) {
                              final node = options[idx];
                              final siblingsTotal =
                                  siblingGroups[node.parentId ?? '__root__'] ??
                                      1;
                              final listingCnt = _listingCount(node.id);
                              final indent = _visibilityFilter == 'archived'
                                  ? 0.0
                                  : (node.depth * 18.0).clamp(0.0, 90.0);

                              return Padding(
                                padding: EdgeInsets.only(left: indent),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: node.isActive
                                        ? Colors.white
                                        : Colors.grey.shade100,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: node.depth == 0
                                          ? AppTheme.primaryGreen
                                              .withValues(alpha: 0.35)
                                          : Colors.grey.shade300,
                                    ),
                                  ),
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    alignment: WrapAlignment.spaceBetween,
                                    children: [
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                            minWidth: 180, maxWidth: 340),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  node.depth == 0
                                                      ? Icons.folder_outlined
                                                      : Icons
                                                          .subdirectory_arrow_right_rounded,
                                                  size: 16,
                                                  color: AppTheme.primaryGreen,
                                                ),
                                                const SizedBox(width: 6),
                                                Flexible(
                                                  child: Text(
                                                    node.name,
                                                    style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      fontSize: 13.5,
                                                      color: node.isActive
                                                          ? AppTheme.textPrimary
                                                          : Colors.grey,
                                                    ),
                                                  ),
                                                ),
                                                  if (!node.isActive) ...[
                                                    const SizedBox(width: 6),
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 6,
                                                          vertical: 1),
                                                      decoration: BoxDecoration(
                                                        color: Colors
                                                            .amber.shade100,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(4),
                                                      ),
                                                      child: Text(
                                                        'Archived',
                                                        style: TextStyle(
                                                          fontSize: 10,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: Colors
                                                              .amber.shade900,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                _visibilityFilter == 'archived' &&
                                                        node.depth > 0
                                                    ? '${node.path} • $listingCnt listing${listingCnt == 1 ? '' : 's'}'
                                                    : '$listingCnt listing${listingCnt == 1 ? '' : 's'}',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  color: AppTheme.textSecondary,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                        Wrap(
                                          spacing: 2,
                                          children: [
                                            if (node.isActive &&
                                                siblingsTotal > 1) ...[
                                              IconButton(
                                                icon: const Icon(
                                                    Icons.arrow_upward_rounded,
                                                    size: 17),
                                                tooltip: 'Move Up',
                                                onPressed: _busy
                                                    ? null
                                                    : () =>
                                                        _moveSibling(node, -1),
                                              ),
                                              IconButton(
                                                icon: const Icon(
                                                    Icons
                                                        .arrow_downward_rounded,
                                                    size: 17),
                                                tooltip: 'Move Down',
                                                onPressed: _busy
                                                    ? null
                                                    : () =>
                                                        _moveSibling(node, 1),
                                              ),
                                            ],
                                            if (node.isActive &&
                                                widget.onAddListingInCategory !=
                                                    null)
                                              TextButton.icon(
                                                icon: const Icon(
                                                    Icons.add_box_outlined,
                                                    size: 15,
                                                    color:
                                                        AppTheme.primaryGreen),
                                                label: const Text('Add Listing',
                                                    style: TextStyle(
                                                        fontSize: 12,
                                                        color: AppTheme
                                                            .primaryGreenDark)),
                                                onPressed: _busy
                                                    ? null
                                                    : () {
                                                        Navigator.pop(
                                                            context, false);
                                                        widget
                                                            .onAddListingInCategory!(
                                                                node);
                                                      },
                                              ),
                                            if (node.isActive)
                                              TextButton.icon(
                                                icon: const Icon(
                                                    Icons
                                                        .create_new_folder_outlined,
                                                    size: 15),
                                                label: const Text('Subgroup',
                                                    style: TextStyle(
                                                        fontSize: 12)),
                                                onPressed: _busy
                                                    ? null
                                                    : () =>
                                                        _openCreateOrEditModal(
                                                          initialParentId:
                                                              node.id,
                                                        ),
                                              ),
                                            if (node.isActive)
                                              IconButton(
                                                icon: Icon(
                                                    Icons.archive_outlined,
                                                    size: 17,
                                                    color:
                                                        Colors.amber.shade800),
                                                tooltip: 'Archive Group',
                                                onPressed: _busy
                                                    ? null
                                                    : () =>
                                                        _confirmArchiveOrRestore(
                                                            node),
                                              )
                                            else
                                              TextButton.icon(
                                                icon: const Icon(
                                                    Icons.unarchive_outlined,
                                                    size: 15,
                                                    color:
                                                        AppTheme.primaryGreen),
                                                label: const Text('Restore',
                                                    style: TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: AppTheme
                                                            .primaryGreenDark)),
                                                onPressed: _busy
                                                    ? null
                                                    : () =>
                                                        _confirmArchiveOrRestore(
                                                            node),
                                              ),
                                            IconButton(
                                              icon: const Icon(
                                                  Icons.edit_outlined,
                                                  size: 17,
                                                  color: Colors.blueGrey),
                                              tooltip: 'Edit / Move',
                                              onPressed: _busy
                                                  ? null
                                                  : () =>
                                                      _openCreateOrEditModal(
                                                          editing: node),
                                            ),
                                            IconButton(
                                              icon: const Icon(
                                                  Icons.delete_outline_rounded,
                                                  size: 17,
                                                  color: Colors.red),
                                              tooltip: 'Delete Group',
                                              onPressed: _busy
                                                  ? null
                                                  : () => _confirmDelete(node),
                                            ),
                                          ],
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryGreen,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _VendorCategoryFormDialog extends StatefulWidget {
  final ApiClient apiClient;
  final String mainServiceId;
  final VendorCategoryOption? editing;
  final String? initialParentId;
  final List<VendorCategoryOption> parentOptions;

  const _VendorCategoryFormDialog({
    required this.apiClient,
    required this.mainServiceId,
    required this.editing,
    required this.initialParentId,
    required this.parentOptions,
  });

  @override
  State<_VendorCategoryFormDialog> createState() =>
      _VendorCategoryFormDialogState();
}

class _VendorCategoryFormDialogState extends State<_VendorCategoryFormDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  String? _parentId;
  bool _isActive = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.editing?.name ?? '');
    _descCtrl = TextEditingController(text: widget.editing?.description ?? '');
    _parentId = widget.initialParentId;
    _isActive = widget.editing?.isActive ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final trimmedName = _nameCtrl.text.trim();
    if (trimmedName.isEmpty) {
      setState(() => _error = 'Please enter a group name.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (widget.editing == null) {
        await widget.apiClient.createVendorCategory({
          'main_service_id': widget.mainServiceId,
          if (_parentId != null) 'parent_id': _parentId,
          'name': trimmedName,
          'description': _descCtrl.text.trim(),
        });
      } else {
        await widget.apiClient.updateVendorCategory(widget.editing!.id, {
          'main_service_id': widget.mainServiceId,
          if (_parentId != null) 'parent_id': _parentId else 'move_to_root': true,
          'name': trimmedName,
          'description': _descCtrl.text.trim(),
          'is_active': _isActive,
        });
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.editing != null;
    return AlertDialog(
      title: Text(isEditing
          ? 'Edit Category Group'
          : (_parentId != null ? 'Add Subgroup' : 'Add Category Group')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_error != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.red, fontSize: 12),
                  ),
                ),
              ],
              TextField(
                controller: _nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Group Name *',
                  hintText: 'e.g. Red Bricks, Fly Ash Bricks, 4-inch Bricks',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: _parentId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Parent Group (Unlimited Nesting)',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Top Level (Directly under Main Service)'),
                  ),
                  ...widget.parentOptions.map((opt) => DropdownMenuItem<String?>(
                        value: opt.id,
                        child: Text(
                          opt.path,
                          overflow: TextOverflow.ellipsis,
                        ),
                      )),
                ],
                onChanged: (val) => setState(() => _parentId = val),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _descCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Description (Optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              if (isEditing) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Active in Customer Catalogue'),
                  value: _isActive,
                  activeThumbColor: AppTheme.primaryGreen,
                  onChanged: (v) => setState(() => _isActive = v),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryGreen,
            foregroundColor: Colors.white,
          ),
          onPressed: _saving ? null : _submit,
          child: Text(_saving
              ? 'Saving...'
              : (isEditing ? 'Save Changes' : 'Create Group')),
        ),
      ],
    );
  }
}

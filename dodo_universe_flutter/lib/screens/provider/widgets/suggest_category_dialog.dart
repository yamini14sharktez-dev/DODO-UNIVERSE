import 'package:flutter/material.dart';
import '../../../core/api/api_client.dart';
import '../../../core/theme/app_theme.dart';

List<({String id, String label})> _collectParentContainerOptions(
  Map<String, dynamic> mainService,
) {
  final options = <({String id, String label})>[];

  void walk(dynamic childrenRaw, String? prefix) {
    if (childrenRaw is! List) return;
    for (final raw in childrenRaw) {
      if (raw is! Map) continue;
      final node = Map<String, dynamic>.from(raw);
      if (node['is_active'] == false) continue;
      final id = node['id']?.toString() ?? '';
      final name = node['name']?.toString().trim() ?? '';
      if (id.isEmpty || name.isEmpty) continue;
      final catType = node['category_type']?.toString().trim() ?? '';
      final isContainer = catType == 'container' || catType == 'category_only';
      final hasChildren =
          node['children'] is List && (node['children'] as List).isNotEmpty;
      final path = prefix == null ? name : '$prefix › $name';
      if (isContainer || hasChildren) {
        options.add((id: id, label: path));
      }
      walk(node['children'], path);
    }
  }

  walk(mainService['children'], null);
  return options;
}

/// Prompts an approved vendor to propose a missing subcategory or sellable item
/// under one of their approved Main Services for Admin review.
Future<bool> showSuggestCategoryDialog({
  required BuildContext context,
  required ApiClient apiClient,
  required List<Map<String, dynamic>> approvedMainServices,
  String? initialMainServiceId,
  String? initialParentCategoryId,
}) async {
  if (approvedMainServices.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Get approved in at least one Main Category before requesting a subcategory.',
        ),
        backgroundColor: AppTheme.warningAmber,
      ),
    );
    return false;
  }

  final submitted = await showDialog<bool>(
    context: context,
    builder: (_) => _SuggestCategoryDialog(
      apiClient: apiClient,
      approvedMainServices: approvedMainServices,
      initialMainServiceId: initialMainServiceId,
      initialParentCategoryId: initialParentCategoryId,
    ),
  );

  if (submitted == true && context.mounted) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger != null) {
      try {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Category request sent to Admin for review!'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
      } on AssertionError {
        // Embedded views rendered standalone in tests may not wrap a Scaffold.
      }
    }
    return true;
  }
  return false;
}

class _SuggestCategoryDialog extends StatefulWidget {
  final ApiClient apiClient;
  final List<Map<String, dynamic>> approvedMainServices;
  final String? initialMainServiceId;
  final String? initialParentCategoryId;

  const _SuggestCategoryDialog({
    required this.apiClient,
    required this.approvedMainServices,
    this.initialMainServiceId,
    this.initialParentCategoryId,
  });

  @override
  State<_SuggestCategoryDialog> createState() => _SuggestCategoryDialogState();
}

class _SuggestCategoryDialogState extends State<_SuggestCategoryDialog> {
  late final List<Map<String, dynamic>> _normalizedServices;
  late String _selectedMainId;
  String? _selectedParentId;
  String _offeringType = 'product_category';
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _normalizedServices = widget.approvedMainServices
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    _selectedMainId = _normalizedServices.first['id']?.toString() ?? '';
    if (widget.initialMainServiceId != null &&
        _normalizedServices
            .any((s) => s['id']?.toString() == widget.initialMainServiceId)) {
      _selectedMainId = widget.initialMainServiceId!;
    }
    _selectedParentId = widget.initialParentCategoryId;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selectedMain = _normalizedServices.firstWhere(
      (s) => s['id']?.toString() == _selectedMainId,
      orElse: () => _normalizedServices.first,
    );
    final parentOptions = _collectParentContainerOptions(selectedMain);
    final validParentId = _selectedParentId != null &&
            parentOptions.any((o) => o.id == _selectedParentId)
        ? _selectedParentId
        : null;

    return AlertDialog(
      backgroundColor: AppTheme.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Row(
        children: [
          Icon(Icons.lightbulb_outline_rounded,
              size: 20, color: AppTheme.infoBlue),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Request Missing Subcategory',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Need a missing product type or subcategory under this Main Category? Send it to Admin — once approved, it appears for your listings.\nNote: For grades like Premium or Normal, enter them directly in Item Name instead.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: _selectedMainId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Main Category *',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: _normalizedServices
                    .map(
                      (ms) => DropdownMenuItem<String>(
                        value: ms['id']?.toString() ?? '',
                        child: Text(
                          ms['name']?.toString() ?? 'Category',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: _normalizedServices.length <= 1 || _isSubmitting
                    ? null
                    : (val) {
                        if (val == null) return;
                        setState(() {
                          _selectedMainId = val;
                          _selectedParentId = null;
                        });
                      },
              ),
              if (parentOptions.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  key: ValueKey('parent_$_selectedMainId'),
                  initialValue: validParentId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Inside Subcategory (Optional)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Directly under Main Category'),
                    ),
                    ...parentOptions.map(
                      (opt) => DropdownMenuItem<String?>(
                        value: opt.id,
                        child: Text(
                          opt.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: _isSubmitting
                      ? null
                      : (val) => setState(() => _selectedParentId = val),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _nameCtrl,
                enabled: !_isSubmitting,
                decoration: const InputDecoration(
                  labelText: 'Subcategory / Item Name *',
                  hintText: 'e.g. Fly Ash Bricks, Interior Painting',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _offeringType,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Type *',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'product_category',
                    child: Text('Product (Buy by Quantity)'),
                  ),
                  DropdownMenuItem(
                    value: 'bookable_service',
                    child: Text('Bookable Service (Date & Time)'),
                  ),
                  DropdownMenuItem(
                    value: 'hybrid',
                    child: Text('Product + Onsite Setup'),
                  ),
                  DropdownMenuItem(
                    value: 'container',
                    child: Text('Subcategory Folder (Group items inside)'),
                  ),
                ],
                onChanged: _isSubmitting
                    ? null
                    : (val) {
                        if (val != null) {
                          setState(() => _offeringType = val);
                        }
                      },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _descCtrl,
                enabled: !_isSubmitting,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Notes for Admin (Optional)',
                  hintText:
                      'Briefly describe what items or services belong here...',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorMessage!,
                  style: const TextStyle(
                    color: AppTheme.errorRed,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryGreen,
            foregroundColor: Colors.white,
          ),
          onPressed: _isSubmitting
              ? null
              : () async {
                  final trimmedName = _nameCtrl.text.trim();
                  if (trimmedName.isEmpty) {
                    setState(() {
                      _errorMessage =
                          'Please enter a subcategory or item name.';
                    });
                    return;
                  }
                  setState(() {
                    _isSubmitting = true;
                    _errorMessage = null;
                  });
                  try {
                    final body = <String, dynamic>{
                      'main_service_id': _selectedMainId,
                      if (validParentId != null && validParentId.isNotEmpty)
                        'parent_category_id': validParentId,
                      'name': trimmedName,
                      'offering_type': _offeringType,
                      'description': _descCtrl.text.trim(),
                    };
                    await widget.apiClient.suggestCategory(body);
                    if (context.mounted) Navigator.pop(context, true);
                  } catch (e) {
                    if (mounted) {
                      setState(() {
                        _isSubmitting = false;
                        _errorMessage =
                            e.toString().replaceAll('Exception: ', '');
                      });
                    }
                  }
                },
          child: Text(_isSubmitting ? 'Submitting...' : 'Submit Request'),
        ),
      ],
    );
  }
}

/// Displays the vendor's submitted category/subcategory proposals and allows
/// requesting a new one under any approved Main Category.
Future<void> showCategoryProposalsDialog({
  required BuildContext context,
  required ApiClient apiClient,
  required List<Map<String, dynamic>> approvedMainServices,
  String? initialMainServiceId,
}) async {
  List<Map<String, dynamic>> proposals = [];
  bool loading = true;
  String? error;

  Future<void> load(StateSetter setDialogState) async {
    setDialogState(() {
      loading = true;
      error = null;
    });
    try {
      final res = await apiClient.listMyCategorySuggestions();
      final list = (res is List ? res : const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      setDialogState(() {
        proposals = list;
        loading = false;
      });
    } catch (e) {
      setDialogState(() {
        error = e.toString().replaceAll('Exception: ', '');
        loading = false;
      });
    }
  }

  (Color fg, Color bg, String label) statusStyle(String raw) {
    switch (raw.toLowerCase()) {
      case 'approved':
        return (AppTheme.successGreen, AppTheme.successBg, 'Approved');
      case 'rejected':
        return (AppTheme.errorRed, AppTheme.errorBg, 'Rejected');
      case 'changes_requested':
        return (AppTheme.warningAmber, AppTheme.warningBg, 'Changes Requested');
      default:
        return (AppTheme.warningAmber, AppTheme.warningBg, 'Waiting Approval');
    }
  }

  bool started = false;
  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (dialogCtx, setDialogState) {
        if (!started) {
          started = true;
          Future.microtask(() => load(setDialogState));
        }

        return AlertDialog(
          backgroundColor: AppTheme.surfaceWhite,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.lightbulb_outline_rounded,
                  size: 20, color: AppTheme.infoBlue),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Subcategory Requests',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
              if (approvedMainServices.isNotEmpty)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.black,
                    foregroundColor: AppTheme.white,
                    elevation: 0,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text(
                    'Request New',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () async {
                    final created = await showSuggestCategoryDialog(
                      context: dialogCtx,
                      apiClient: apiClient,
                      approvedMainServices: approvedMainServices,
                      initialMainServiceId: initialMainServiceId,
                    );
                    if (created && dialogCtx.mounted) {
                      await load(setDialogState);
                    }
                  },
                ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 440),
            child: SizedBox(
              width: double.maxFinite,
              child: loading
                  ? const Center(child: CircularProgressIndicator())
                  : error != null
                      ? Center(
                          child: Text(
                            error!,
                            style: const TextStyle(color: AppTheme.errorRed),
                          ),
                        )
                      : proposals.isEmpty
                          ? const Center(
                              child: Padding(
                                padding: EdgeInsets.all(24),
                                child: Text(
                                  'No subcategory requests yet.\nIf a product or service subcategory is missing under your Main Category, click "Request New" to propose it to Admin.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              itemCount: proposals.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (_, idx) {
                                final p = proposals[idx];
                                final name = p['name']?.toString() ?? 'Request';
                                final mainName =
                                    p['main_service_name']?.toString().trim() ??
                                        '';
                                final parentName = p['parent_category_name']
                                        ?.toString()
                                        .trim() ??
                                    '';
                                final type =
                                    p['offering_type']?.toString() ?? '';
                                final status =
                                    p['status']?.toString() ?? 'pending';
                                final notes =
                                    p['admin_notes']?.toString().trim() ?? '';
                                final (fg, bg, label) = statusStyle(status);

                                final pathParts = <String>[
                                  if (mainName.isNotEmpty) mainName,
                                  if (parentName.isNotEmpty &&
                                      parentName != 'None')
                                    parentName,
                                  if (type.isNotEmpty)
                                    type.replaceAll('_', ' '),
                                ];

                                return Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: AppTheme.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                        color: AppTheme.borderSubtle),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              name,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 14,
                                                color: AppTheme.textPrimary,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: bg,
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              label,
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: fg,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (pathParts.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          pathParts.join(' · '),
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                      ],
                                      if (notes.isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          'Admin note: $notes',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: AppTheme.textPrimary,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        );
      },
    ),
  );
}

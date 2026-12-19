import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/admin_badge.dart';
import '../widgets/empty_state_view.dart';

class ListingsScreen extends StatefulWidget {
  const ListingsScreen({super.key});

  @override
  State<ListingsScreen> createState() => _ListingsScreenState();
}

class _ListingsScreenState extends State<ListingsScreen>
    with AdminAutoRefreshMixin {
  final _client = AdminApiClient();
  String _statusFilter = '';
  List<ProductListingItem> _listings = [];
  bool _isLoading = true;
  String? _error;

  @override
  Set<AdminSyncTopic> get syncTopics => const {AdminSyncTopic.listings};

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadListings(silent: silent);

  @override
  void initState() {
    super.initState();
    _loadListings();
  }

  Future<void> _loadListings({bool silent = false}) async {
    if (!silent && _listings.isEmpty) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final list = await _client.getListings(status: _statusFilter);
      if (mounted) {
        setState(() {
          _listings = list;
          _error = null;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_listings.isEmpty) {
            _error = e.toString().replaceAll('Exception: ', '');
          }
          _isLoading = false;
        });
      }
    }
  }

  void _invalidateListingTopics() {
    AdminSyncService.instance.invalidate(const [
      AdminSyncTopic.listings,
      AdminSyncTopic.dashboardMetrics,
      AdminSyncTopic.notifications,
    ]);
  }

  Future<void> _updateApproval(ProductListingItem item, String approval,
      {String? reviewNotes}) async {
    try {
      await _client.updateListingApproval(item.id, approval,
          reviewNotes: reviewNotes);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Listing "${item.title}" updated to $approval.')),
        );
      }
      _invalidateListingTopics();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update listing: $e')),
        );
      }
    }
  }

  Future<void> _promptReviewNotesAndUpdate(
      ProductListingItem item, String approval, String title) async {
    final notesCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: TextField(
            controller: notesCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Review Notes for Vendor (Optional)',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _updateApproval(item, approval, reviewNotes: notesCtrl.text.trim());
    }
    notesCtrl.dispose();
  }

  Future<void> _toggleActive(ProductListingItem item) async {
    try {
      await _client.updateListingStatus(item.id, !item.isActive);
      _invalidateListingTopics();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to toggle status: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Products & Listings',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: AdminTheme.textPrimary,
                        ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Moderate vendor catalog listings, pricing, and active status',
                    style: TextStyle(
                        color: AdminTheme.textSecondary, fontSize: 13),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Filters
          Wrap(
            spacing: 8,
            children: [
              _filterChip('All Listings', ''),
              _filterChip('Pending Moderation', 'pending'),
              _filterChip('Approved', 'approved'),
              _filterChip('Rejected', 'rejected'),
            ],
          ),
          const SizedBox(height: 24),

          // Main Table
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
                    : _listings.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 48),
                            child: EmptyStateView(
                              title: 'No listings found',
                              message:
                                  'Vendor catalog listings will appear here for administrative moderation.',
                              icon: Icons.inventory_2_outlined,
                            ),
                          )
                        : SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: DataTable(
                              headingRowColor: WidgetStateProperty.all(
                                  AdminTheme.surfaceAlt),
                              columns: const [
                                DataColumn(
                                    label: Text('Item Title',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Vendor',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Category',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Price & Unit',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Stock / Mode',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Transport Fee',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Status',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Approval',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Actions',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                              ],
                              rows: _listings.map((item) {
                                return DataRow(
                                  cells: [
                                    DataCell(Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(item.title,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 13)),
                                        if (item.description != null &&
                                            item.description!.isNotEmpty)
                                          Text(
                                            item.description!.length > 40
                                                ? '${item.description!.substring(0, 40)}...'
                                                : item.description!,
                                            style: const TextStyle(
                                                fontSize: 11,
                                                color:
                                                    AdminTheme.textSecondary),
                                          ),
                                        if (item.reviewNotes != null &&
                                            item.reviewNotes!.trim().isNotEmpty)
                                          Text(
                                            'Note: ${item.reviewNotes}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontSize: 10.5,
                                                color: AdminTheme.warning),
                                          ),
                                      ],
                                    )),
                                    DataCell(
                                        Text(item.vendorName ?? item.vendorId)),
                                    DataCell(Text(
                                        item.categoryName ?? item.categoryId)),
                                    DataCell(Text(
                                        '₹${item.unitPrice.toStringAsFixed(2)} / ${item.pricingUnit}')),
                                    DataCell(Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          item.stockTrackingMode == 'unlimited'
                                              ? 'Unlimited'
                                              : (item.stockTrackingMode ==
                                                      'untracked'
                                                  ? 'Untracked'
                                                  : (item.availableStock != null
                                                      ? '${item.availableStock!.toStringAsFixed(0)} ${item.pricingUnit}'
                                                      : 'Not Set (NULL)')),
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12.5,
                                            color: item.stockTrackingMode ==
                                                        'tracked' &&
                                                    (item.availableStock ==
                                                            null ||
                                                        item.availableStock! <=
                                                            0)
                                                ? AdminTheme.error
                                                : AdminTheme.textPrimary,
                                          ),
                                        ),
                                        if (item.reservedStock > 0)
                                          Text(
                                            'Reserved: ${item.reservedStock.toStringAsFixed(0)}',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AdminTheme.textSecondary,
                                            ),
                                          ),
                                      ],
                                    )),
                                    DataCell(Text(item.hasTransportation
                                        ? '₹${item.transportationFee.toStringAsFixed(2)}'
                                        : 'None')),
                                    DataCell(
                                      Switch(
                                        value: item.isActive,
                                        onChanged: (_) => _toggleActive(item),
                                      ),
                                    ),
                                    DataCell(AdminBadge(
                                        label:
                                            item.approvalStatus.toUpperCase(),
                                        status: item.approvalStatus)),
                                    DataCell(
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            icon: const Icon(
                                                Icons.photo_library_outlined,
                                                size: 18),
                                            tooltip:
                                                'Manage Images (${item.images.length})',
                                            color: AdminTheme.pine700,
                                            onPressed: () =>
                                                _showListingImagesDialog(item),
                                          ),
                                          if (item.approvalStatus != 'approved')
                                            IconButton(
                                              icon: const Icon(
                                                  Icons.check_circle_outline,
                                                  size: 18),
                                              tooltip: 'Approve Listing',
                                              color: AdminTheme.success,
                                              onPressed: () => _updateApproval(
                                                  item, 'approved'),
                                            ),
                                          if (item.approvalStatus !=
                                              'changes_requested')
                                            IconButton(
                                              icon: const Icon(
                                                  Icons.edit_note_outlined,
                                                  size: 18),
                                              tooltip: 'Request Changes',
                                              color: AdminTheme.warning,
                                              onPressed: () =>
                                                  _promptReviewNotesAndUpdate(
                                                      item,
                                                      'changes_requested',
                                                      'Request Changes for "${item.title}"'),
                                            ),
                                          if (item.approvalStatus != 'rejected')
                                            IconButton(
                                              icon: const Icon(
                                                  Icons.cancel_outlined,
                                                  size: 18),
                                              tooltip: 'Reject Listing',
                                              color: AdminTheme.error,
                                              onPressed: () =>
                                                  _promptReviewNotesAndUpdate(
                                                      item,
                                                      'rejected',
                                                      'Reject "${item.title}"'),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                );
                              }).toList(),
                            ),
                          ),
          ),
        ],
      ),
    );
  }

  Future<void> _showListingImagesDialog(ProductListingItem item) async {
    final urlCtrl = TextEditingController();
    var currentImages = List<String>.from(item.images);
    var busy = false;
    String? dialogErr;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Listing Images — ${item.title}'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (dialogErr != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(dialogErr!,
                          style: const TextStyle(
                              color: AdminTheme.error, fontSize: 12)),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: urlCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Add Image URL',
                            hintText: 'https://...',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: busy
                            ? null
                            : () async {
                                final url = urlCtrl.text.trim();
                                if (url.isEmpty) return;
                                setDialogState(() {
                                  busy = true;
                                  dialogErr = null;
                                });
                                try {
                                  await _client.addListingImage(item.id, url);
                                  urlCtrl.clear();
                                  setDialogState(() {
                                    currentImages.add(url);
                                    busy = false;
                                  });
                                  _invalidateListingTopics();
                                } catch (e) {
                                  setDialogState(() {
                                    busy = false;
                                    dialogErr = e
                                        .toString()
                                        .replaceAll('Exception: ', '');
                                  });
                                }
                              },
                        child: const Text('Add'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (currentImages.isEmpty)
                    const Text('No images attached to this listing.',
                        style: TextStyle(color: AdminTheme.textSecondary))
                  else
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: List.generate(currentImages.length, (i) {
                        final img = currentImages[i];
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Container(
                                  width: 96,
                                  height: 96,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: i == 0
                                          ? AdminTheme.black
                                          : AdminTheme.border,
                                      width: i == 0 ? 2 : 1,
                                    ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: Image.network(
                                      img,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => const Icon(
                                          Icons.broken_image_outlined,
                                          color: AdminTheme.textMuted),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: -6,
                                  right: -6,
                                  child: InkWell(
                                    onTap: busy
                                        ? null
                                        : () async {
                                            setDialogState(() {
                                              busy = true;
                                              dialogErr = null;
                                            });
                                            try {
                                              await _client.removeListingImage(
                                                  item.id, img);
                                              setDialogState(() {
                                                currentImages.removeAt(i);
                                                busy = false;
                                              });
                                              _invalidateListingTopics();
                                            } catch (e) {
                                              setDialogState(() {
                                                busy = false;
                                                dialogErr = e
                                                    .toString()
                                                    .replaceAll(
                                                        'Exception: ', '');
                                              });
                                            }
                                          },
                                    child: Container(
                                      padding: const EdgeInsets.all(2),
                                      decoration: const BoxDecoration(
                                          color: AdminTheme.error,
                                          shape: BoxShape.circle),
                                      child: const Icon(Icons.close,
                                          size: 14, color: Colors.white),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (currentImages.length > 1)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.chevron_left,
                                        size: 18),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                        minWidth: 28, minHeight: 28),
                                    onPressed: busy || i == 0
                                        ? null
                                        : () async {
                                            final updated = List<String>.from(
                                                currentImages);
                                            final moved = updated.removeAt(i);
                                            updated.insert(i - 1, moved);
                                            setDialogState(() => busy = true);
                                            try {
                                              final res = await _client
                                                  .reorderListingImages(
                                                      item.id, updated);
                                              setDialogState(() {
                                                currentImages = res;
                                                busy = false;
                                              });
                                              _invalidateListingTopics();
                                            } catch (e) {
                                              setDialogState(() {
                                                busy = false;
                                                dialogErr = e
                                                    .toString()
                                                    .replaceAll(
                                                        'Exception: ', '');
                                              });
                                            }
                                          },
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.chevron_right,
                                        size: 18),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                        minWidth: 28, minHeight: 28),
                                    onPressed: busy ||
                                            i == currentImages.length - 1
                                        ? null
                                        : () async {
                                            final updated = List<String>.from(
                                                currentImages);
                                            final moved = updated.removeAt(i);
                                            updated.insert(i + 1, moved);
                                            setDialogState(() => busy = true);
                                            try {
                                              final res = await _client
                                                  .reorderListingImages(
                                                      item.id, updated);
                                              setDialogState(() {
                                                currentImages = res;
                                                busy = false;
                                              });
                                              _invalidateListingTopics();
                                            } catch (e) {
                                              setDialogState(() {
                                                busy = false;
                                                dialogErr = e
                                                    .toString()
                                                    .replaceAll(
                                                        'Exception: ', '');
                                              });
                                            }
                                          },
                                  ),
                                ],
                              ),
                          ],
                        );
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
    urlCtrl.dispose();
  }

  Widget _filterChip(String label, String value) {
    final isSelected = _statusFilter == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) {
        setState(() => _statusFilter = value);
        _loadListings();
      },
      selectedColor: AdminTheme.black,
      checkmarkColor: AdminTheme.white,
      labelStyle: TextStyle(
        color: isSelected ? AdminTheme.white : AdminTheme.textSecondary,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        fontSize: 12,
      ),
    );
  }
}

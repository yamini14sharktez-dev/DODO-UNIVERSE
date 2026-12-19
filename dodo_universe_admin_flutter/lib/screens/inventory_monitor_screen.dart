import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/responsive.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/admin_badge.dart';
import '../widgets/empty_state_view.dart';

class InventoryMonitorScreen extends StatefulWidget {
  final AdminApiClient? apiClient;

  const InventoryMonitorScreen({super.key, this.apiClient});

  @override
  State<InventoryMonitorScreen> createState() => _InventoryMonitorScreenState();
}

class _InventoryMonitorScreenState extends State<InventoryMonitorScreen>
    with AdminAutoRefreshMixin {
  AdminApiClient get _client => widget.apiClient ?? AdminApiClient();

  Map<String, dynamic>? _overview;
  bool _isLoading = true;
  String? _error;
  String _selectedTab = 'out_of_stock';

  @override
  Set<AdminSyncTopic> get syncTopics =>
      const {AdminSyncTopic.listings, AdminSyncTopic.dashboardMetrics};

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadOverview(silent: silent);

  @override
  void initState() {
    super.initState();
    _loadOverview();
  }

  Future<void> _loadOverview({bool silent = false}) async {
    if (!silent && _overview == null) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      final data = await _client.getInventoryOverview();
      if (mounted) {
        setState(() {
          _overview = data;
          _error = null;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error ??= e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> _alertList(String key) {
    final raw = _overview?[key];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading && _overview == null) {
      return const Center(
          child: CircularProgressIndicator(color: AdminTheme.pine700));
    }

    if (_error != null && _overview == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: AdminTheme.error)),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => _loadOverview(),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    final tracked = (_overview?['total_tracked_count'] as num?)?.toInt() ?? 0;
    final unlimited =
        (_overview?['total_unlimited_count'] as num?)?.toInt() ?? 0;
    final untracked =
        (_overview?['total_untracked_count'] as num?)?.toInt() ?? 0;
    final outList = _alertList('out_of_stock');
    final lowList = _alertList('low_stock');
    final unconfList = _alertList('unconfigured_stock');
    final suspiciousList = _alertList('suspicious_changes');
    final expiryMin =
        (_overview?['online_expiry_minutes'] as num?)?.toInt() ?? 20;
    final deadlineHrs =
        (_overview?['vendor_deadline_hours'] as num?)?.toInt() ?? 24;

    return AdminResponsiveBuilder(
      mobile: (context, constraints) => _buildContent(
        isMobile: true,
        tracked: tracked,
        unlimited: unlimited,
        untracked: untracked,
        outList: outList,
        lowList: lowList,
        unconfList: unconfList,
        suspiciousList: suspiciousList,
        expiryMin: expiryMin,
        deadlineHrs: deadlineHrs,
      ),
      desktop: (context, constraints) => _buildContent(
        isMobile: false,
        tracked: tracked,
        unlimited: unlimited,
        untracked: untracked,
        outList: outList,
        lowList: lowList,
        unconfList: unconfList,
        suspiciousList: suspiciousList,
        expiryMin: expiryMin,
        deadlineHrs: deadlineHrs,
      ),
    );
  }

  Widget _buildContent({
    required bool isMobile,
    required int tracked,
    required int unlimited,
    required int untracked,
    required List<Map<String, dynamic>> outList,
    required List<Map<String, dynamic>> lowList,
    required List<Map<String, dynamic>> unconfList,
    required List<Map<String, dynamic>> suspiciousList,
    required int expiryMin,
    required int deadlineHrs,
  }) {
    return Padding(
      padding: EdgeInsets.all(isMobile ? 14 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Inventory & Stock Monitoring',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: AdminTheme.textPrimary,
                        ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Read-only oversight of stock health, NULL configurations, ledger velocity & expiry timers (Online: ${expiryMin}m, COD/Vendor: ${deadlineHrs}h)',
                    style: const TextStyle(
                        color: AdminTheme.textSecondary, fontSize: 13),
                  ),
                ],
              ),
              OutlinedButton.icon(
                onPressed: () => _loadOverview(),
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Refresh Metrics'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _kpiCard('Tracked Listings', '$tracked', AdminTheme.pine700),
              _kpiCard('Unlimited Mode', '$unlimited', AdminTheme.success),
              _kpiCard(
                  'Untracked Services', '$untracked', AdminTheme.textSecondary),
              _kpiCard('Out of Stock', '${outList.length}', AdminTheme.error),
              _kpiCard('Low Stock', '${lowList.length}', AdminTheme.warning),
              _kpiCard('Unconfigured NULL', '${unconfList.length}',
                  AdminTheme.error),
              _kpiCard('Velocity Alerts', '${suspiciousList.length}',
                  AdminTheme.warning),
            ],
          ),
          const SizedBox(height: 18),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<String>(
              segments: [
                ButtonSegment(
                  value: 'out_of_stock',
                  label: Text('Out of Stock (${outList.length})'),
                ),
                ButtonSegment(
                  value: 'low_stock',
                  label: Text('Low Stock (${lowList.length})'),
                ),
                ButtonSegment(
                  value: 'unconfigured_stock',
                  label: Text('Unconfigured NULL (${unconfList.length})'),
                ),
                ButtonSegment(
                  value: 'suspicious_changes',
                  label: Text('Suspicious Ledger (${suspiciousList.length})'),
                ),
              ],
              selected: {_selectedTab},
              onSelectionChanged: (s) => setState(() => _selectedTab = s.first),
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AdminTheme.border),
              ),
              child: _selectedTab == 'suspicious_changes'
                  ? _buildSuspiciousTable(suspiciousList)
                  : _buildAlertsTable(
                      _selectedTab == 'out_of_stock'
                          ? outList
                          : (_selectedTab == 'low_stock'
                              ? lowList
                              : unconfList),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kpiCard(String label, String value, Color accent) {
    return Container(
      width: 175,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AdminTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAlertsTable(List<Map<String, dynamic>> items) {
    if (items.isEmpty) {
      return const EmptyStateView(
        icon: Icons.check_circle_outline,
        title: 'Healthy Inventory',
        message: 'No listings currently match this alert bucket.',
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.vertical,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowColor: WidgetStateProperty.all(AdminTheme.surfaceAlt),
          columns: const [
            DataColumn(
                label: Text('Listing',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(
                label: Text('Vendor',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(
                label: Text('Mode',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(
                label: Text('Available / Reserved',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(
                label: Text('Threshold',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(
                label: Text('Alert',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(
                label: Text('Actions',
                    style: TextStyle(fontWeight: FontWeight.bold))),
          ],
          rows: items.map((row) {
            final l = row['listing'] is Map
                ? Map<String, dynamic>.from(row['listing'] as Map)
                : <String, dynamic>{};
            final lId = l['id']?.toString() ?? '';
            final title = l['title']?.toString() ?? 'Listing';
            final vendorName = l['vendor_name']?.toString() ??
                l['vendor_id']?.toString() ??
                '';
            final unit = l['pricing_unit']?.toString() ?? 'unit';
            final mode = l['stock_tracking_mode']?.toString() ?? 'tracked';
            final avail = (l['available_stock'] as num?)?.toDouble();
            final resv = (l['reserved_stock'] as num?)?.toDouble() ?? 0.0;
            final thresh =
                (row['effective_low_stock_threshold'] as num?)?.toDouble() ??
                    0.0;
            final kind = row['alert_kind']?.toString() ?? '';
            final msg = row['message']?.toString() ?? '';

            return DataRow(
              cells: [
                DataCell(Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
                    if (msg.isNotEmpty)
                      Text(msg,
                          style: const TextStyle(
                              fontSize: 11, color: AdminTheme.textSecondary)),
                  ],
                )),
                DataCell(Text(vendorName)),
                DataCell(Text(mode)),
                DataCell(Text(
                  '${avail != null ? avail.toStringAsFixed(0) : 'NULL'} / ${resv.toStringAsFixed(0)} $unit',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                )),
                DataCell(Text('${thresh.toStringAsFixed(0)} $unit')),
                DataCell(AdminBadge(
                  label: kind.replaceAll('_', ' ').toUpperCase(),
                  status: kind == 'low_stock' ? 'pending' : 'rejected',
                )),
                DataCell(Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.history_rounded, size: 18),
                      tooltip: 'View Stock Ledger',
                      onPressed: () => _showLedgerDialog(lId, title, unit),
                    ),
                    IconButton(
                      icon: const Icon(Icons.tune_rounded, size: 18),
                      tooltip: 'Admin Stock Adjustment',
                      color: AdminTheme.pine700,
                      onPressed: () => _showAdminAdjustDialog(l),
                    ),
                  ],
                )),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildSuspiciousTable(List<Map<String, dynamic>> entries) {
    if (entries.isEmpty) {
      return const EmptyStateView(
        icon: Icons.verified_outlined,
        title: 'No Velocity Anomalies',
        message:
            'All recent stock adjustments fall within normal operational deltas.',
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.vertical,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowColor: WidgetStateProperty.all(AdminTheme.surfaceAlt),
          columns: const [
            DataColumn(
                label: Text('Listing ID',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(
                label: Text('Event',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(
                label: Text('Delta',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(
                label: Text('Before -> After',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(
                label: Text('Reason',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            DataColumn(
                label: Text('Timestamp',
                    style: TextStyle(fontWeight: FontWeight.bold))),
          ],
          rows: entries.map((e) {
            final lId = e['listing_id']?.toString() ?? '';
            final ev = e['event_type']?.toString() ?? '';
            final delta = (e['available_delta'] as num?)?.toDouble() ?? 0.0;
            final before = (e['available_before'] as num?)?.toDouble();
            final after = (e['available_after'] as num?)?.toDouble();
            final reason = e['reason']?.toString() ?? '—';
            final created = e['created_at']?.toString() ?? '';
            return DataRow(
              cells: [
                DataCell(TextButton(
                  onPressed: () => _showLedgerDialog(lId, lId, 'unit'),
                  child:
                      Text(lId.length > 8 ? '${lId.substring(0, 8)}...' : lId),
                )),
                DataCell(Text(ev)),
                DataCell(Text(
                  '${delta > 0 ? '+' : ''}${delta.toStringAsFixed(0)}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: delta >= 0 ? AdminTheme.success : AdminTheme.error,
                  ),
                )),
                DataCell(Text(
                    '${before?.toStringAsFixed(0) ?? 'NULL'} -> ${after?.toStringAsFixed(0) ?? 'NULL'}')),
                DataCell(Text(reason)),
                DataCell(Text(created)),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }

  Future<void> _showLedgerDialog(
      String listingId, String title, String unit) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 540),
          child: FutureBuilder<Map<String, dynamic>>(
            future: _client.getListingStockLedger(listingId),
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
                            'Stock Ledger — $title',
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 15),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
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
                                child: Text('${snap.error}',
                                    style: const TextStyle(
                                        color: AdminTheme.error)))
                            : () {
                                final entries = (snap.data?['entries']
                                            as List? ??
                                        [])
                                    .whereType<Map>()
                                    .map((e) => Map<String, dynamic>.from(e))
                                    .toList();
                                if (entries.isEmpty) {
                                  return const Center(
                                      child: Text('No ledger entries found.'));
                                }
                                return ListView.separated(
                                  padding: const EdgeInsets.all(14),
                                  itemCount: entries.length,
                                  separatorBuilder: (_, __) =>
                                      const Divider(height: 14),
                                  itemBuilder: (_, i) {
                                    final e = entries[i];
                                    final delta = (e['available_delta'] as num?)
                                            ?.toDouble() ??
                                        0.0;
                                    final ev =
                                        (e['event_type'] ?? '').toString();
                                    final reason =
                                        (e['reason'] ?? '').toString();
                                    return ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      title: Text(ev.toUpperCase(),
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 12.5)),
                                      subtitle: Text(
                                          '$reason  (${e['created_at'] ?? ''})'),
                                      trailing: Text(
                                        '${delta > 0 ? '+' : ''}${delta.toStringAsFixed(0)} $unit',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: delta >= 0
                                              ? AdminTheme.success
                                              : AdminTheme.error,
                                        ),
                                      ),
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

  Future<void> _showAdminAdjustDialog(Map<String, dynamic> listing) async {
    final lId = listing['id']?.toString() ?? '';
    final cur = (listing['available_stock'] as num?)?.toDouble();
    final stockCtrl =
        TextEditingController(text: cur != null ? cur.toStringAsFixed(0) : '');
    final reasonCtrl = TextEditingController();
    String mode = listing['stock_tracking_mode']?.toString() ?? 'tracked';
    bool busy = false;
    String? err;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDState) => AlertDialog(
          title: Text('Admin Inventory Adjust — ${listing['title']}'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (err != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(err!,
                        style: const TextStyle(
                            color: AdminTheme.error, fontSize: 12)),
                  ),
                DropdownButtonFormField<String>(
                  initialValue: mode,
                  decoration: const InputDecoration(
                    labelText: 'Tracking Mode',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(value: 'tracked', child: Text('Tracked')),
                    DropdownMenuItem(
                        value: 'unlimited', child: Text('Unlimited')),
                    DropdownMenuItem(
                        value: 'untracked', child: Text('Untracked')),
                  ],
                  onChanged: (v) => setDState(() => mode = v ?? 'tracked'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: stockCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Set Available Stock',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Audit Reason *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: busy
                  ? null
                  : () async {
                      final parsed = stockCtrl.text.trim().isEmpty
                          ? null
                          : double.tryParse(stockCtrl.text.trim());
                      if (parsed != null && parsed < 0) {
                        setDState(() => err = 'Stock must be 0 or greater.');
                        return;
                      }
                      setDState(() {
                        busy = true;
                        err = null;
                      });
                      try {
                        await _client.adjustListingStock(lId, {
                          'mode':
                              parsed != null ? 'set_available' : 'config_only',
                          if (parsed != null) 'available_stock': parsed,
                          'stock_tracking_mode': mode,
                          'reason': reasonCtrl.text.trim().isNotEmpty
                              ? reasonCtrl.text.trim()
                              : 'Admin inventory correction',
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        _loadOverview();
                      } catch (e) {
                        setDState(() {
                          busy = false;
                          err = e.toString().replaceAll('Exception: ', '');
                        });
                      }
                    },
              child: const Text('Apply Adjustment'),
            ),
          ],
        ),
      ),
    );
  }
}

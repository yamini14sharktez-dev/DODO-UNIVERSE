import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';

/// CustomRequestsScreen: Customer RFQ submission, request history,
/// and vendor quotation acceptance/rejection.
class CustomRequestsScreen extends StatefulWidget {
  final ApiClient? apiClient;
  const CustomRequestsScreen({super.key, this.apiClient});

  @override
  State<CustomRequestsScreen> createState() => _CustomRequestsScreenState();
}

class _CustomRequestsScreenState extends State<CustomRequestsScreen>
    with AutoRefreshMixin<CustomRequestsScreen> {
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  String? _error;
  List<Map<String, dynamic>> _requests = [];

  @override
  Set<SyncTopic> get syncTopics => const {SyncTopic.customRequests};

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadRequests(silent: silent);

  @override
  void initState() {
    super.initState();
    _loadRequests();
  }

  Future<void> _loadRequests({bool silent = false}) async {
    final shouldSilent = silent || _hasLoadedOnce;
    if (!shouldSilent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      final res = await _api.listCustomRequests();
      if (!mounted) return;
      final list = res is List
          ? res
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];
      setState(() {
        _requests = list;
        _hasLoadedOnce = true;
        _isLoading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted && !shouldSilent) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _showCreateRequestDialog() async {
    final titleCtrl = TextEditingController();
    final qtyCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final messenger = ScaffoldMessenger.of(context);
    bool saving = false;
    String? dialogErr;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: AppTheme.surfaceWhite,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('New Custom Request (RFQ)',
              style: TextStyle(fontWeight: FontWeight.w800)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (dialogErr != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFEBE6),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(dialogErr!,
                        style: const TextStyle(
                            color: AppTheme.errorRed, fontSize: 12)),
                  ),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Request Title *',
                    hintText: 'e.g. 5000 Red Clay Bricks to Site A',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: qtyCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Quantity / Specifications',
                    hintText: 'e.g. 5000 pieces, unloading needed',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Additional Notes',
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
              ),
              onPressed: saving
                  ? null
                  : () async {
                      if (titleCtrl.text.trim().isEmpty) {
                        setDialogState(
                            () => dialogErr = 'Request title is required.');
                        return;
                      }
                      setDialogState(() {
                        saving = true;
                        dialogErr = null;
                      });
                      try {
                        await _api.createCustomRequest({
                          'title': titleCtrl.text.trim(),
                          'details': {
                            if (qtyCtrl.text.trim().isNotEmpty)
                              'specifications': qtyCtrl.text.trim(),
                            if (notesCtrl.text.trim().isNotEmpty)
                              'notes': notesCtrl.text.trim(),
                          },
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        DataSyncService.instance
                            .invalidate(const [SyncTopic.customRequests]);
                        await _loadRequests(silent: true);
                        if (mounted) {
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('Custom request submitted'),
                              backgroundColor: AppTheme.primaryGreen,
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() {
                          saving = false;
                          dialogErr =
                              e.toString().replaceAll('Exception: ', '');
                        });
                      }
                    },
              child: saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Submit RFQ'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _viewRequestDetails(String requestId) async {
    try {
      final res = await _api.getCustomRequest(requestId);
      if (!mounted || res is! Map) return;
      final req = Map<String, dynamic>.from(res);
      final quotes = req['quotations'] is List
          ? (req['quotations'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];

      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppTheme.surfaceWhite,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(req['title']?.toString() ?? 'Request Details',
              style: const TextStyle(fontWeight: FontWeight.w800)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      'Status: ${(req['status'] ?? '').toString().toUpperCase()}',
                      style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryGreenDark)),
                  const SizedBox(height: 12),
                  const Text('Vendor Quotations',
                      style:
                          TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 8),
                  if (quotes.isEmpty)
                    const Text('No vendor quotations received yet.',
                        style: TextStyle(
                            color: AppTheme.textSecondary, fontSize: 13))
                  else
                    ...quotes.map((q) {
                      final qId = q['id']?.toString() ?? '';
                      final qStatus = q['status']?.toString() ?? 'pending';
                      final price =
                          (q['offered_price'] as num?)?.toDouble() ?? 0.0;
                      return Card(
                        elevation: 0,
                        color: AppTheme.surfaceMuted,
                        child: ListTile(
                          title: Text('₹${price.toStringAsFixed(2)}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text(
                              '${q['vendor_name'] ?? 'Vendor'} • ${qStatus.toUpperCase()}\n${q['notes'] ?? ''}'),
                          trailing: qStatus == 'pending'
                              ? Wrap(
                                  spacing: 4,
                                  children: [
                                    TextButton(
                                      onPressed: () async {
                                        await _api.respondToQuotation(
                                            requestId, qId, 'reject');
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        DataSyncService.instance.invalidate(
                                            const [SyncTopic.customRequests]);
                                        _loadRequests(silent: true);
                                      },
                                      child: const Text('Reject'),
                                    ),
                                    ElevatedButton(
                                      style: ElevatedButton.styleFrom(
                                          backgroundColor:
                                              AppTheme.primaryGreen,
                                          foregroundColor: Colors.white),
                                      onPressed: () async {
                                        await _api.respondToQuotation(
                                            requestId, qId, 'accept');
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        DataSyncService.instance.invalidate(
                                            const [
                                              SyncTopic.customRequests,
                                              SyncTopic.orders,
                                            ]);
                                        _loadRequests();
                                      },
                                      child: const Text('Accept'),
                                    ),
                                  ],
                                )
                              : null,
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close')),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Failed to load quotes: $e'),
              backgroundColor: AppTheme.errorRed),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppTheme.surfaceWhite,
        foregroundColor: AppTheme.textPrimary,
        elevation: 0,
        title: const Text('Custom Requests (RFQ)',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadRequests,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppTheme.primaryGreen,
        foregroundColor: Colors.white,
        onPressed: _showCreateRequestDialog,
        icon: const Icon(Icons.add),
        label: const Text('New Request',
            style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.primaryGreen))
          : _error != null
              ? Center(child: Text('Error: $_error'))
              : _requests.isEmpty
                  ? const Center(
                      child: Text(
                        'No custom quote requests yet.\nTap "New Request" to request bulk pricing.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    )
                  : ResponsiveContainer(
                      maxWidth: 900,
                      padding: const EdgeInsets.all(16),
                      child: ListView.separated(
                        itemCount: _requests.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final r = _requests[index];
                          final status =
                              (r['status'] ?? 'open').toString().toUpperCase();
                          return Card(
                            elevation: 0,
                            color: AppTheme.surfaceWhite,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: const BorderSide(
                                  color: AppTheme.borderSubtle),
                            ),
                            child: ListTile(
                              title: Text(
                                r['title']?.toString() ?? 'Custom Request',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700),
                              ),
                              subtitle: Text('Status: $status'),
                              trailing: const Icon(Icons.chevron_right_rounded,
                                  color: AppTheme.primaryGreen),
                              onTap: () => _viewRequestDetails(
                                  r['id']?.toString() ?? ''),
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}

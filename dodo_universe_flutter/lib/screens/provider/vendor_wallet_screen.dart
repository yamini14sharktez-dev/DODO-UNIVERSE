import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';

/// VendorWalletScreen: Real vendor earnings, commission deductions,
/// financial ledger entries, and payout request history.
class VendorWalletScreen extends StatefulWidget {
  final ApiClient? apiClient;
  final bool isEmbedded;
  const VendorWalletScreen({
    super.key,
    this.apiClient,
    this.isEmbedded = false,
  });

  @override
  State<VendorWalletScreen> createState() => _VendorWalletScreenState();
}

class _VendorWalletScreenState extends State<VendorWalletScreen>
    with AutoRefreshMixin<VendorWalletScreen> {
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  bool _isFetching = false;
  String? _error;
  Map<String, dynamic> _wallet = {};
  List<Map<String, dynamic>> _ledger = [];
  List<Map<String, dynamic>> _payouts = [];

  @override
  Set<SyncTopic> get syncTopics =>
      const {SyncTopic.vendorWallet, SyncTopic.vendorOrders};

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadWalletData(silent: true);

  @override
  void initState() {
    super.initState();
    _loadWalletData();
  }

  Future<void> _loadWalletData({bool silent = false}) async {
    if (_isFetching) return;
    _isFetching = true;
    final shouldSilent = silent || _hasLoadedOnce;
    if (!shouldSilent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      final res = await _api.getVendorWalletTransactions();
      if (!mounted) return;
      if (res is Map) {
        final wallet = res['wallet'] is Map
            ? Map<String, dynamic>.from(res['wallet'] as Map)
            : <String, dynamic>{};
        final ledger = res['ledger'] is List
            ? (res['ledger'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : <Map<String, dynamic>>[];
        final payouts = res['payouts'] is List
            ? (res['payouts'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : <Map<String, dynamic>>[];
        setState(() {
          _wallet = wallet;
          _ledger = ledger;
          _payouts = payouts;
          _hasLoadedOnce = true;
          _isLoading = false;
          _error = null;
        });
      } else {
        setState(() {
          _hasLoadedOnce = true;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && !shouldSilent) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    } finally {
      _isFetching = false;
    }
  }

  Future<void> _showPayoutDialog() async {
    final avail = (_wallet['available'] as num?)?.toDouble() ?? 0.0;
    final amountCtrl =
        TextEditingController(text: avail > 0 ? avail.toStringAsFixed(2) : '');
    final notesCtrl = TextEditingController();
    final messenger = ScaffoldMessenger.of(context);
    bool submitting = false;
    String? dialogErr;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: AppTheme.surfaceWhite,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Withdraw to Bank',
              style: TextStyle(fontWeight: FontWeight.w800)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ready to Withdraw: ₹${avail.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryGreenDark,
                  ),
                ),
                const SizedBox(height: 12),
                if (dialogErr != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: AppTheme.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.errorBorder),
                    ),
                    child: Text(dialogErr!,
                        style: const TextStyle(
                            color: AppTheme.errorRed, fontSize: 12)),
                  ),
                TextField(
                  controller: amountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Withdrawal Amount (₹) *',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Note or Bank Reference (Optional)',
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
              onPressed: submitting
                  ? null
                  : () async {
                      final amt = double.tryParse(amountCtrl.text.trim()) ?? 0;
                      if (amt <= 0 || amt > avail) {
                        setDialogState(() => dialogErr =
                            'Enter an amount between ₹1 and ₹${avail.toStringAsFixed(2)}.');
                        return;
                      }
                      setDialogState(() {
                        submitting = true;
                        dialogErr = null;
                      });
                      try {
                        await _api.requestVendorPayout(amt,
                            notes: notesCtrl.text.trim());
                        if (ctx.mounted) Navigator.pop(ctx);
                        await _loadWalletData(silent: true);
                        DataSyncService.instance.invalidate(const [
                          SyncTopic.vendorWallet,
                          SyncTopic.vendorOverview,
                        ]);
                        if (mounted) {
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('Withdrawal request submitted'),
                              backgroundColor: AppTheme.primaryGreen,
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() {
                          submitting = false;
                          dialogErr =
                              e.toString().replaceAll('Exception: ', '');
                        });
                      }
                    },
              child: submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Request Withdrawal'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final avail = (_wallet['available'] as num?)?.toDouble() ?? 0.0;
    final pending = (_wallet['pending'] as num?)?.toDouble() ?? 0.0;
    final earned = (_wallet['total_earned'] as num?)?.toDouble() ?? 0.0;
    final comm = (_wallet['commission_deducted'] as num?)?.toDouble() ?? 0.0;
    final withdrawn = (_wallet['total_withdrawn'] as num?)?.toDouble() ?? 0.0;

    final bodyContent = _isLoading
        ? const Center(
            child: CircularProgressIndicator(color: AppTheme.primaryGreen))
        : _error != null
            ? Center(child: Text('Error: $_error'))
            : RefreshIndicator(
                color: AppTheme.primaryGreen,
                onRefresh: _loadWalletData,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: ResponsiveContainer(
                    maxWidth: 1000,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Responsive Summary Grid
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final width = constraints.maxWidth;
                            final cols =
                                width >= 900 ? 5 : (width >= 600 ? 3 : 2);
                            const spacing = 12.0;
                            final cardWidth =
                                (width - spacing * (cols - 1)) / cols;
                            final cards = [
                              _statCard(
                                'Ready to Withdraw',
                                '₹${avail.toStringAsFixed(2)}',
                                true,
                                icon: Icons.account_balance_wallet_outlined,
                                iconColor: AppTheme.successGreen,
                                iconBg: AppTheme.white,
                                width: cardWidth,
                              ),
                              _statCard(
                                'On the Way',
                                '₹${pending.toStringAsFixed(2)}',
                                false,
                                icon: Icons.schedule_rounded,
                                iconColor: AppTheme.warningAmber,
                                iconBg: AppTheme.warningBg,
                                subtitle:
                                    'Moves to Ready to Withdraw after delivery',
                                width: cardWidth,
                              ),
                              _statCard(
                                'Total Sales',
                                '₹${earned.toStringAsFixed(2)}',
                                false,
                                icon: Icons.trending_up_rounded,
                                iconColor: AppTheme.infoBlue,
                                iconBg: AppTheme.infoBg,
                                width: cardWidth,
                              ),
                              _statCard(
                                'Platform Fee',
                                '₹${comm.toStringAsFixed(2)}',
                                false,
                                icon: Icons.receipt_outlined,
                                iconColor: AppTheme.purpleAccent,
                                iconBg: AppTheme.purpleBg,
                                width: cardWidth,
                              ),
                              _statCard(
                                'Paid to Bank',
                                '₹${withdrawn.toStringAsFixed(2)}',
                                false,
                                icon: Icons.account_balance_outlined,
                                iconColor: AppTheme.tealAccent,
                                iconBg: AppTheme.tealBg,
                                width: cardWidth,
                              ),
                            ];
                            return Wrap(
                              spacing: spacing,
                              runSpacing: spacing,
                              children: cards,
                            );
                          },
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 44,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryGreen,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: avail > 0 ? _showPayoutDialog : null,
                            icon: const Icon(Icons.account_balance_wallet),
                            label: const Text('Withdraw to Bank',
                                style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ),
                        if (avail <= 0) ...[
                          const SizedBox(height: 8),
                          const Text(
                            'No balance ready to withdraw yet. Completed order earnings move here automatically.',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        const Text(
                          'Withdrawal Requests',
                          style: TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 16),
                        ),
                        const SizedBox(height: 8),
                        if (_payouts.isEmpty)
                          const Text('No withdrawal requests yet.',
                              style: TextStyle(color: AppTheme.textSecondary))
                        else
                          ..._payouts.map((p) => Card(
                                elevation: 0,
                                color: AppTheme.surfaceWhite,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: const BorderSide(
                                      color: AppTheme.borderSubtle),
                                ),
                                child: ListTile(
                                  title: Text(
                                    '₹${((p['amount'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                  subtitle: Text(
                                    'Status: ${(p['status'] ?? '').toString().toUpperCase()}${(p['bank_reference']?.toString() ?? '').isNotEmpty ? ' • Ref: ${p['bank_reference']}' : ''}',
                                  ),
                                ),
                              )),
                        const SizedBox(height: 24),
                        const Text(
                          'Payment History',
                          style: TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 16),
                        ),
                        const SizedBox(height: 8),
                        if (_ledger.isEmpty)
                          const Text('No payment transactions yet.',
                              style: TextStyle(color: AppTheme.textSecondary))
                        else
                          ..._ledger.map((e) => Card(
                                elevation: 0,
                                color: AppTheme.surfaceWhite,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: const BorderSide(
                                      color: AppTheme.borderSubtle),
                                ),
                                child: ListTile(
                                  title: Text(
                                    e['description']?.toString() ??
                                        e['entry_type']?.toString() ??
                                        'Entry',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14),
                                  ),
                                  subtitle: Text(
                                    e['entry_type']?.toString().toUpperCase() ??
                                        '',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  trailing: Text(
                                    '₹${((e['amount'] as num?)?.toDouble() ?? 0).toStringAsFixed(2)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryGreenDark,
                                    ),
                                  ),
                                ),
                              )),
                      ],
                    ),
                  ),
                ),
              );

    if (widget.isEmbedded) {
      return Container(
        color: AppTheme.backgroundLight,
        child: bodyContent,
      );
    }

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppTheme.white,
        foregroundColor: AppTheme.black,
        iconTheme: const IconThemeData(color: AppTheme.black),
        title: const Text(
          'Earnings & Payouts',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 17,
            color: AppTheme.black,
          ),
        ),
      ),
      body: bodyContent,
    );
  }

  Widget _statCard(
    String label,
    String value,
    bool highlight, {
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
    String? subtitle,
    required double width,
  }) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: highlight ? AppTheme.successBg : AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: highlight ? AppTheme.successBorder : AppTheme.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 16, color: iconColor),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(value,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: highlight
                    ? AppTheme.successGreen
                    : AppTheme.textPrimary,
              )),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 10.5,
                color: AppTheme.textSecondary,
                height: 1.25,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

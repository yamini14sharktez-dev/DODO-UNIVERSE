import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';

class SettingsScreen extends StatefulWidget {
  final AdminApiClient? apiClient;

  const SettingsScreen({super.key, this.apiClient});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with AdminAutoRefreshMixin {
  AdminApiClient get _client => widget.apiClient ?? AdminApiClient();
  bool _maintenanceMode = false;
  final int _maxLoginAttempts = 5;
  final _onlineExpiryCtrl = TextEditingController(text: '20');
  final _vendorDeadlineCtrl = TextEditingController(text: '24');
  bool _isLoading = true;
  bool _hasLoadedOnce = false;

  @override
  void dispose() {
    _onlineExpiryCtrl.dispose();
    _vendorDeadlineCtrl.dispose();
    super.dispose();
  }

  @override
  Set<AdminSyncTopic> get syncTopics => const {AdminSyncTopic.settings};

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadSettings(silent: silent);

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings({bool silent = false}) async {
    if (!silent && !_hasLoadedOnce) {
      setState(() {
        _isLoading = true;
      });
    }

    try {
      final s = await _client.getSettings();
      if (mounted) {
        setState(() {
          _maintenanceMode =
              s['maintenance_mode'] == true || s['maintenance_mode'] == 'true';
          final rawExpiry = s['online_payment_expiry_minutes'];
          if (rawExpiry is Map && rawExpiry['minutes'] != null) {
            _onlineExpiryCtrl.text = rawExpiry['minutes'].toString();
          } else if (rawExpiry != null) {
            _onlineExpiryCtrl.text = rawExpiry.toString();
          }
          final rawVendorHrs = s['vendor_response_deadline_hours'];
          if (rawVendorHrs is Map && rawVendorHrs['hours'] != null) {
            _vendorDeadlineCtrl.text = rawVendorHrs['hours'].toString();
          } else if (rawVendorHrs != null) {
            _vendorDeadlineCtrl.text = rawVendorHrs.toString();
          }
          _hasLoadedOnce = true;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _updateSetting(String key, dynamic value) async {
    final previousMaintenance = _maintenanceMode;
    if (key == 'maintenance_mode' && value is bool) {
      setState(() => _maintenanceMode = value);
    }
    try {
      await _client.updateSetting(key, value);
      AdminSyncService.instance.invalidate(const [AdminSyncTopic.settings]);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Setting "$key" updated.')),
        );
      }
    } catch (e) {
      if (mounted) {
        if (key == 'maintenance_mode') {
          setState(() => _maintenanceMode = previousMaintenance);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update setting: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(
          child: CircularProgressIndicator(color: AdminTheme.pine700));
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Platform & Security Settings',
                      style:
                          Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: AdminTheme.textPrimary,
                              ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Operational parameters, maintenance schedules, and global security policies',
                      style: TextStyle(
                          color: AdminTheme.textSecondary, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Operational Controls Card
          Material(
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: const BorderSide(color: AdminTheme.border),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Operational Safeguards',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    title: const Text('Emergency Maintenance Mode',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 14)),
                    subtitle: const Text(
                        'When enabled, non-admin API traffic will return 503 Service Unavailable.',
                        style: TextStyle(
                            fontSize: 12, color: AdminTheme.textSecondary)),
                    value: _maintenanceMode,
                    activeTrackColor: AdminTheme.error,
                    onChanged: (val) {
                      _updateSetting('maintenance_mode', val);
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),

          // Security Parameters Card
          Material(
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: const BorderSide(color: AdminTheme.border),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Security Hardening Defaults',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  const SizedBox(height: 16),
                  ListTile(
                    title: const Text('Max Login Attempts Before Lockout',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                        'Temporarily locks administrative accounts after consecutive failures',
                        style: TextStyle(fontSize: 11)),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                          color: AdminTheme.pine50,
                          borderRadius: BorderRadius.circular(6)),
                      child: Text('$_maxLoginAttempts attempts',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: AdminTheme.pine800)),
                    ),
                  ),
                  const Divider(color: AdminTheme.borderLight),
                  ListTile(
                    title: const Text('Access Token Expiry',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                        'Stateless cryptographic JWT validity window',
                        style: TextStyle(fontSize: 11)),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                          color: AdminTheme.pine50,
                          borderRadius: BorderRadius.circular(6)),
                      child: const Text('15 minutes',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: AdminTheme.pine800)),
                    ),
                  ),
                  const Divider(color: AdminTheme.borderLight),
                  ListTile(
                    title: const Text('Refresh Token Rotation Window',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                        'Single-use sliding token window stored in database',
                        style: TextStyle(fontSize: 11)),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                          color: AdminTheme.pine50,
                          borderRadius: BorderRadius.circular(6)),
                      child: const Text('7 days',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: AdminTheme.pine800)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Material(
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: const BorderSide(color: AdminTheme.border),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Order & Stock Reservation Deadlines',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Configurable reservation release timers enforced by the backend expiry sweeper',
                    style: TextStyle(
                        fontSize: 12, color: AdminTheme.textSecondary),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 16,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: 280,
                        child: TextField(
                          controller: _onlineExpiryCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Razorpay Unpaid Expiry (minutes)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      ElevatedButton(
                        onPressed: () {
                          final v = int.tryParse(_onlineExpiryCtrl.text.trim());
                          if (v != null && v > 0) {
                            _updateSetting('online_payment_expiry_minutes',
                                {'minutes': v});
                          }
                        },
                        child: const Text('Save Expiry'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 16,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: 280,
                        child: TextField(
                          controller: _vendorDeadlineCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'COD / Vendor-Confirm Deadline (hours)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      ElevatedButton(
                        onPressed: () {
                          final v =
                              int.tryParse(_vendorDeadlineCtrl.text.trim());
                          if (v != null && v > 0) {
                            _updateSetting(
                                'vendor_response_deadline_hours', {'hours': v});
                          }
                        },
                        child: const Text('Save Deadline'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

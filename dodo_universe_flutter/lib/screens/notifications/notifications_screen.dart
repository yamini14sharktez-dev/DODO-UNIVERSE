import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/notifications/notification_navigation.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';

/// NotificationsScreen: Unified tri-category notification center for DODO Universe.
/// Displays Customer Updates, Vendor Updates, and Account & General notifications
/// with live unread counts, status filters, and individual or batch mark-as-read actions.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen>
    with SingleTickerProviderStateMixin, AutoRefreshMixin<NotificationsScreen> {
  late TabController _tabController;
  ApiClient get _api => GoAuthService.instance.apiClient;

  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  String? _error;
  List<dynamic> _allNotifications = [];
  Map<String, dynamic> _summary = {
    'total_unread': 0,
    'customer_unread': 0,
    'vendor_unread': 0,
    'account_unread': 0,
  };

  @override
  Set<SyncTopic> get syncTopics => const {SyncTopic.notifications};

  @override
  Duration? get autoRefreshInterval => const Duration(seconds: 15);

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadData(isBackground: true);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) {
        setState(() {});
      }
    });
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData({bool isBackground = false}) async {
    final silent = isBackground || _hasLoadedOnce;
    if (!silent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final results = await Future.wait([
        DataSyncService.instance.fetchNotificationSummary(_api, force: true),
        _api.getNotifications(),
      ]);

      if (mounted) {
        setState(() {
          if (results[0] is Map<String, dynamic>) {
            _summary = results[0] as Map<String, dynamic>;
          }
          _allNotifications = results[1] is List ? results[1] as List : [];
          _hasLoadedOnce = true;
          _isLoading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _markRead(String id, int index) async {
    try {
      await _api.markNotificationRead(id);
      if (mounted) {
        setState(() {
          if (index >= 0 && index < _allNotifications.length) {
            final item =
                Map<String, dynamic>.from(_allNotifications[index] as Map);
            item['is_read'] = true;
            _allNotifications[index] = item;
          }
        });
        DataSyncService.instance.invalidate(const [SyncTopic.notifications]);
      }
    } catch (_) {}
  }

  Future<void> _markAllRead() async {
    try {
      await _api.markAllNotificationsRead();
      if (mounted) {
        setState(() {
          _allNotifications = _allNotifications.map((n) {
            if (n is Map) {
              final copy = Map<String, dynamic>.from(n);
              copy['is_read'] = true;
              return copy;
            }
            return n;
          }).toList();
          _summary = {
            'total_unread': 0,
            'customer_unread': 0,
            'vendor_unread': 0,
            'account_unread': 0,
          };
        });
        DataSyncService.instance.invalidate(const [SyncTopic.notifications]);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('All notifications marked as read')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to mark all as read: $e')),
        );
      }
    }
  }

  List<dynamic> _getCategoryNotifications(String category) {
    return _allNotifications.where((n) {
      if (n is! Map) return false;
      final cat = (n['category'] ?? '').toString().toLowerCase();
      return cat == category;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: const Text(
          'Notifications',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
        actions: [
          TextButton.icon(
            onPressed:
                (_summary['total_unread'] ?? 0) > 0 ? _markAllRead : null,
            icon: const Icon(Icons.done_all_rounded, size: 18),
            label: const Text('Mark all read', style: TextStyle(fontSize: 13)),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh',
            onPressed: _loadData,
          ),
          const SizedBox(width: 8),
        ],
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppTheme.primaryGreen,
          unselectedLabelColor: AppTheme.textSecondary,
          indicatorColor: AppTheme.primaryGreen,
          indicatorWeight: 3,
          tabs: [
            _buildTab(
              label: 'Customer',
              count: _summary['customer_unread'] as int? ?? 0,
              icon: Icons.shopping_bag_outlined,
            ),
            _buildTab(
              label: 'Vendor',
              count: _summary['vendor_unread'] as int? ?? 0,
              icon: Icons.storefront_outlined,
            ),
            _buildTab(
              label: 'Account',
              count: _summary['account_unread'] as int? ?? 0,
              icon: Icons.shield_outlined,
            ),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _buildErrorView()
              : ResponsiveContainer(
                  maxWidth: 900,
                  padding: EdgeInsets.zero,
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildNotificationList(
                          'customer', 'No customer updates at this time.'),
                      _buildNotificationList(
                          'vendor', 'No vendor updates at this time.'),
                      _buildNotificationList('account',
                          'No account & general notices at this time.'),
                    ],
                  ),
                ),
    );
  }

  Widget _buildTab(
      {required String label, required int count, required IconData icon}) {
    return Tab(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 6),
          Text(label),
          if (count > 0) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.red.shade600,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                count > 99 ? '99+' : '$count',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildNotificationList(String category, String emptyMessage) {
    final list = _getCategoryNotifications(category);

    if (list.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                category == 'customer'
                    ? Icons.shopping_bag_outlined
                    : category == 'vendor'
                        ? Icons.storefront_outlined
                        : Icons.notifications_none_rounded,
                size: 64,
                color: Colors.grey.shade400,
              ),
              const SizedBox(height: 16),
              Text(
                emptyMessage,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadData,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, idx) {
              final n = list[idx] as Map<String, dynamic>;
              final id = (n['id'] ?? '').toString();
              final title = (n['title'] ?? 'Notification').toString();
              final message = (n['message'] ?? '').toString();
              final isRead = n['is_read'] == true;
              final type = (n['notification_type'] ?? '').toString();
              final timeStr = (n['created_at'] ?? '').toString();

              return InkWell(
                onTap: () async {
                  if (!isRead && id.isNotEmpty) {
                    final origIdx = _allNotifications.indexOf(n);
                    _markRead(id, origIdx);
                  }
                  await NotificationNavigationHelper.openNotificationTarget(
                    context,
                    Map<String, dynamic>.from(n),
                    apiClient: _api,
                  );
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isRead
                        ? Colors.white
                        : Colors.green.shade50.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color:
                          isRead ? Colors.grey.shade200 : Colors.green.shade200,
                      width: isRead ? 1 : 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.02),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: _getIconBackgroundColor(type),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          _getNotificationIcon(type),
                          size: 20,
                          color: _getIconColor(type),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    title,
                                    style: TextStyle(
                                      fontWeight: isRead
                                          ? FontWeight.w600
                                          : FontWeight.bold,
                                      fontSize: 14,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                ),
                                if (!isRead)
                                  Container(
                                    width: 8,
                                    height: 8,
                                    margin: const EdgeInsets.only(left: 6),
                                    decoration: const BoxDecoration(
                                      color: AppTheme.primaryGreen,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              message,
                              style: TextStyle(
                                fontSize: 13,
                                color: isRead
                                    ? AppTheme.textSecondary
                                    : Colors.black87,
                                height: 1.3,
                              ),
                            ),
                            if (timeStr.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                _formatDate(timeStr),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey.shade500,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 48, color: Colors.red),
            const SizedBox(height: 16),
            Text(
              _error ?? 'An error occurred',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.red),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _loadData,
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  IconData _getNotificationIcon(String type) {
    switch (type.toLowerCase()) {
      case 'order_accepted':
        return Icons.check_circle_outline_rounded;
      case 'order_rejected':
        return Icons.cancel_outlined;
      case 'incoming_order':
        return Icons.receipt_long_rounded;
      case 'registration_approved':
        return Icons.verified_user_outlined;
      case 'registration_suspended':
      case 'registration_rejected':
        return Icons.warning_amber_rounded;
      case 'form_update_reverification':
        return Icons.edit_note_rounded;
      default:
        return Icons.notifications_none_rounded;
    }
  }

  Color _getIconColor(String type) {
    switch (type.toLowerCase()) {
      case 'order_accepted':
      case 'registration_approved':
        return AppTheme.primaryGreenDark;
      case 'order_rejected':
      case 'registration_suspended':
      case 'registration_rejected':
        return AppTheme.errorRed;
      case 'incoming_order':
      default:
        return AppTheme.primaryGreenDark;
    }
  }

  Color _getIconBackgroundColor(String type) {
    switch (type.toLowerCase()) {
      case 'order_accepted':
      case 'registration_approved':
        return AppTheme.primaryGreenLight;
      case 'order_rejected':
      case 'registration_suspended':
      case 'registration_rejected':
        return const Color(0xFFFFEBE6);
      case 'incoming_order':
      default:
        return AppTheme.primaryGreenLight;
    }
  }

  String _formatDate(String isoString) {
    try {
      final dt = DateTime.parse(isoString).toLocal();
      final now = DateTime.now();
      final diff = now.difference(dt);

      if (diff.inMinutes < 1) return 'Just now';
      if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
      if (diff.inHours < 24) return '${diff.inHours}h ago';
      if (diff.inDays < 7) return '${diff.inDays}d ago';
      return '${dt.day}/${dt.month}/${dt.year}';
    } catch (_) {
      return isoString;
    }
  }
}

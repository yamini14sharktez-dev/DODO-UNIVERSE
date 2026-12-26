import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/admin_badge.dart';
import '../widgets/admin_sidebar.dart';
import '../widgets/empty_state_view.dart';

class NotificationsScreen extends StatefulWidget {
  final void Function(AdminModule)? onNavigateToModule;

  const NotificationsScreen({super.key, this.onNavigateToModule});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen>
    with SingleTickerProviderStateMixin, AdminAutoRefreshMixin {
  late TabController _tabController;
  final _client = AdminApiClient();

  @override
  Set<AdminSyncTopic> get syncTopics => const {AdminSyncTopic.notifications};

  @override
  Duration? get autoRefreshInterval => const Duration(seconds: 20);

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadNotifications(silent: silent);

  // Tab 1: System Alerts (Live Persisted Notifications)
  List<AdminNotificationItem> _notifications = [];
  bool _isLoadingNotifications = true;
  String? _notificationsError;
  String _filterType = 'all';

  // Tab 2: Broadcast Composer
  final _titleController = TextEditingController();
  final _messageController = TextEditingController();
  String _targetAudience = 'all';
  bool _isHighPriority = false;
  bool _isSending = false;
  final List<Map<String, dynamic>> _sentHistory = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadNotifications();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _titleController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _loadNotifications({bool silent = false}) async {
    if (!silent && _notifications.isEmpty) {
      setState(() {
        _isLoadingNotifications = true;
        _notificationsError = null;
      });
    }

    try {
      final list = await _client.getNotifications();
      if (mounted) {
        setState(() {
          _notifications = list;
          _notificationsError = null;
          _isLoadingNotifications = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_notifications.isEmpty) {
            _notificationsError = e.toString().replaceAll('Exception: ', '');
          }
          _isLoadingNotifications = false;
        });
      }
    }
  }

  Future<void> _markRead(String id) async {
    try {
      await _client.markNotificationRead(id);
      AdminSyncService.instance.invalidate(const [
        AdminSyncTopic.notifications,
        AdminSyncTopic.dashboardMetrics,
      ]);
    } catch (_) {}
  }

  Future<void> _sendBroadcast() async {
    final title = _titleController.text.trim();
    final message = _messageController.text.trim();

    if (title.isEmpty || message.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content:
                Text('Please provide both announcement title and message.')),
      );
      return;
    }

    setState(() => _isSending = true);

    try {
      await _client.createNotification({
        'title': title,
        'message': message,
        'notification_type': _isHighPriority ? 'alert' : 'broadcast',
        'target_role': _targetAudience,
      });

      setState(() {
        _sentHistory.insert(0, {
          'id': 'notif_${DateTime.now().millisecondsSinceEpoch}',
          'title': title,
          'message': message,
          'target': _targetAudience,
          'priority': _isHighPriority ? 'high' : 'normal',
          'created_at': DateTime.now().toIso8601String(),
        });
        _titleController.clear();
        _messageController.clear();
        _isSending = false;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'Broadcast announcement dispatched and recorded successfully.')),
        );
      }
      AdminSyncService.instance.invalidate(const [
        AdminSyncTopic.notifications,
        AdminSyncTopic.dashboardMetrics,
      ]);
    } catch (e) {
      setState(() => _isSending = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to dispatch notification: $e')),
        );
      }
    }
  }

  String _categorizeNotification(AdminNotificationItem n) {
    final ref = (n.referenceType ?? '').toLowerCase();
    final type = n.notificationType.toLowerCase();
    final title = n.title.toLowerCase();
    final msg = n.message.toLowerCase();
    final all = '$ref $type $title $msg';

    // 1. Issues & Disputes (highest priority so problems stand out)
    if (ref.contains('dispute') ||
        ref.contains('report') ||
        ref.contains('incident') ||
        ref.contains('issue') ||
        type.contains('dispute') ||
        type.contains('report') ||
        type.contains('incident') ||
        type.contains('issue') ||
        type.contains('complaint') ||
        title.contains('dispute') ||
        title.contains('incident') ||
        title.contains('issue') ||
        title.contains('complaint') ||
        title.contains('report') ||
        title.contains('suspended') ||
        title.contains('failed')) {
      return 'issues';
    }

    // 2. Payments & Payouts
    if (ref.contains('payment') ||
        ref.contains('payout') ||
        ref.contains('escrow') ||
        ref.contains('wallet') ||
        ref.contains('refund') ||
        ref.contains('commission') ||
        type.contains('payment') ||
        type.contains('payout') ||
        type.contains('escrow') ||
        type.contains('wallet') ||
        type.contains('refund') ||
        title.contains('payment') ||
        title.contains('payout') ||
        title.contains('escrow') ||
        title.contains('wallet') ||
        title.contains('refund') ||
        title.contains('commission')) {
      return 'payment';
    }

    // 3. Orders & Bookings
    if (ref.contains('order') ||
        ref.contains('booking') ||
        ref.contains('quotation') ||
        ref.contains('rfq') ||
        type.contains('order') ||
        type.contains('booking') ||
        type.contains('quotation') ||
        title.contains('order') ||
        title.contains('booking') ||
        title.contains('quotation')) {
      return 'orders';
    }

    // 4. Vendors (onboarding, applications, listings, price changes, categories)
    if (ref.contains('vendor') ||
        ref.contains('application') ||
        ref.contains('listing') ||
        ref.contains('price') ||
        ref.contains('category') ||
        type.contains('vendor') ||
        type.contains('application') ||
        type.contains('listing') ||
        type.contains('price') ||
        type.contains('category') ||
        title.contains('vendor') ||
        title.contains('registration') ||
        title.contains('service application') ||
        title.contains('qualification') ||
        title.contains('listing') ||
        title.contains('price') ||
        title.contains('category')) {
      return 'vendor';
    }

    // 5. Users / Customers
    if (ref.contains('user') ||
        ref.contains('customer') ||
        ref.contains('profile') ||
        ref.contains('review') ||
        type.contains('user') ||
        type.contains('customer') ||
        type.contains('review') ||
        all.contains('customer') ||
        all.contains('user account')) {
      return 'user';
    }

    return 'system';
  }

  List<AdminNotificationItem> get _filteredNotifications {
    if (_filterType == 'unread') {
      return _notifications.where((n) => !n.isRead).toList();
    }
    if (_filterType == 'all') {
      return _notifications;
    }
    return _notifications
        .where((n) => _categorizeNotification(n) == _filterType)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final unreadCount = _notifications.where((n) => !n.isRead).length;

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
                    'Notifications & System Alerts',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: AdminTheme.textPrimary,
                        ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Real-time operational alerts for vendor applications, price changes, and broadcast announcements',
                    style: TextStyle(
                        color: AdminTheme.textSecondary, fontSize: 13),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Tab Bar
          TabBar(
            controller: _tabController,
            labelColor: AdminTheme.pine700,
            unselectedLabelColor: AdminTheme.textSecondary,
            indicatorColor: AdminTheme.pine700,
            indicatorWeight: 3,
            isScrollable: true,
            tabs: [
              Tab(
                child: Row(
                  children: [
                    const Icon(Icons.notifications_active_outlined, size: 18),
                    const SizedBox(width: 8),
                    const Text('Admin System Alerts',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    if (unreadCount > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                            color: AdminTheme.errorBg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AdminTheme.errorBorder)),
                        child: Text(
                          '$unreadCount new',
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: AdminTheme.error),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Tab(
                child: Row(
                  children: [
                    const Icon(Icons.campaign_outlined, size: 18),
                    const SizedBox(width: 8),
                    const Text('Broadcast Announcements',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          SizedBox(
            height: 700,
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildSystemAlertsTab(),
                _buildBroadcastComposerTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSystemAlertsTab() {
    final filtered = _filteredNotifications;
    final unreadCount = _notifications.where((n) => !n.isRead).length;
    final vendorCount = _notifications
        .where((n) => _categorizeNotification(n) == 'vendor')
        .length;
    final userCount = _notifications
        .where((n) => _categorizeNotification(n) == 'user')
        .length;
    final ordersCount = _notifications
        .where((n) => _categorizeNotification(n) == 'orders')
        .length;
    final paymentCount = _notifications
        .where((n) => _categorizeNotification(n) == 'payment')
        .length;
    final issuesCount = _notifications
        .where((n) => _categorizeNotification(n) == 'issues')
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _filterChip('All (${_notifications.length})', 'all'),
            _filterChip('Unread ($unreadCount)', 'unread'),
            _filterChip('Vendors ($vendorCount)', 'vendor'),
            _filterChip('Users ($userCount)', 'user'),
            _filterChip('Orders ($ordersCount)', 'orders'),
            _filterChip('Payments ($paymentCount)', 'payment'),
            _filterChip('Issues ($issuesCount)', 'issues'),
          ],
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
            child: _isLoadingNotifications
                ? const Padding(
                    padding: EdgeInsets.all(48),
                    child: Center(
                        child: CircularProgressIndicator(
                            color: AdminTheme.pine700)),
                  )
                : _notificationsError != null
                    ? Padding(
                        padding: const EdgeInsets.all(32),
                        child: Center(
                            child: Text(_notificationsError!,
                                style:
                                    const TextStyle(color: AdminTheme.error))),
                      )
                    : filtered.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 48),
                            child: EmptyStateView(
                              title: 'No notifications in this category',
                              message:
                                  'Alerts for vendors, users, orders, payments, and issues will appear here.',
                              icon: Icons.notifications_none_outlined,
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(8),
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => const Divider(
                                height: 1, color: AdminTheme.borderLight),
                            itemBuilder: (context, index) {
                              final item = filtered[index];
                              final category = _categorizeNotification(item);

                              IconData icon = Icons.notifications_outlined;
                              Color iconColor = AdminTheme.info;
                              Color avatarBg = AdminTheme.infoBg;
                              String categoryLabel = 'SYSTEM';
                              Color categoryBg = AdminTheme.surfaceAlt;
                              Color categoryFg = AdminTheme.textSecondary;
                              AdminModule? targetModule;

                              if (category == 'vendor') {
                                final ref =
                                    (item.referenceType ?? '').toLowerCase();
                                final title = item.title.toLowerCase();
                                final isListing = ref.contains('listing') ||
                                    ref.contains('price') ||
                                    title.contains('listing') ||
                                    title.contains('price');
                                icon = isListing
                                    ? Icons.inventory_2_outlined
                                    : Icons.storefront_outlined;
                                iconColor = AdminTheme.info;
                                avatarBg = AdminTheme.infoBg;
                                categoryLabel = 'VENDOR';
                                categoryBg = AdminTheme.infoBg;
                                categoryFg = AdminTheme.info;
                                targetModule = isListing
                                    ? AdminModule.listings
                                    : AdminModule.vendorApplications;
                              } else if (category == 'user') {
                                icon = Icons.person_outline_rounded;
                                iconColor = AdminTheme.pine700;
                                avatarBg = AdminTheme.pine50;
                                categoryLabel = 'USER';
                                categoryBg = AdminTheme.pine50;
                                categoryFg = AdminTheme.pine700;
                                targetModule = AdminModule.people;
                              } else if (category == 'orders') {
                                icon = Icons.receipt_long_outlined;
                                iconColor = AdminTheme.teal;
                                avatarBg = AdminTheme.tealBg;
                                categoryLabel = 'ORDER';
                                categoryBg = AdminTheme.tealBg;
                                categoryFg = AdminTheme.teal;
                                targetModule = AdminModule.orders;
                              } else if (category == 'payment') {
                                icon = Icons.account_balance_wallet_outlined;
                                iconColor = AdminTheme.success;
                                avatarBg = AdminTheme.successBg;
                                categoryLabel = 'PAYMENT';
                                categoryBg = AdminTheme.successBg;
                                categoryFg = AdminTheme.success;
                                targetModule = AdminModule.paymentsCommission;
                              } else if (category == 'issues') {
                                icon = Icons.report_problem_outlined;
                                iconColor = AdminTheme.error;
                                avatarBg = AdminTheme.errorBg;
                                categoryLabel = 'ISSUE';
                                categoryBg = AdminTheme.errorBg;
                                categoryFg = AdminTheme.error;
                                targetModule = AdminModule.orders;
                              }

                              return Container(
                                color: item.isRead
                                    ? Colors.transparent
                                    : AdminTheme.infoBg,
                                child: ListTile(
                                  onTap: () {
                                    if (!item.isRead) _markRead(item.id);
                                    if (targetModule != null &&
                                        widget.onNavigateToModule != null) {
                                      widget.onNavigateToModule!(targetModule);
                                    }
                                  },
                                  leading: CircleAvatar(
                                    backgroundColor: avatarBg,
                                    child:
                                        Icon(icon, color: iconColor, size: 20),
                                  ),
                                  title: Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: categoryBg,
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          border: Border.all(color: categoryFg),
                                        ),
                                        child: Text(
                                          categoryLabel,
                                          style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                              color: categoryFg),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          item.title,
                                          style: TextStyle(
                                            fontWeight: item.isRead
                                                ? FontWeight.w600
                                                : FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (!item.isRead) ...[
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                              color: AdminTheme.errorBg,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                              border: Border.all(
                                                  color:
                                                      AdminTheme.errorBorder)),
                                          child: const Text('NEW',
                                              style: TextStyle(
                                                  fontSize: 9,
                                                  fontWeight: FontWeight.bold,
                                                  color: AdminTheme.error)),
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Text(
                                        item.createdAt.contains('T')
                                            ? item.createdAt.split('T').first
                                            : item.createdAt,
                                        style: const TextStyle(
                                            fontSize: 11,
                                            color: AdminTheme.textSecondary),
                                      ),
                                    ],
                                  ),
                                  subtitle: Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            item.message,
                                            style: TextStyle(
                                                fontSize: 12,
                                                color: item.isRead
                                                    ? AdminTheme.textSecondary
                                                    : AdminTheme.textPrimary),
                                          ),
                                        ),
                                        if (widget.onNavigateToModule != null &&
                                            targetModule != null) ...[
                                          const SizedBox(width: 8),
                                          const Icon(Icons.arrow_forward_ios,
                                              size: 12,
                                              color: AdminTheme.pine700),
                                        ],
                                      ],
                                    ),
                                  ),
                                  trailing: !item.isRead
                                      ? IconButton(
                                          icon: const Icon(
                                              Icons.mark_email_read_outlined,
                                              size: 18),
                                          tooltip: 'Mark as read',
                                          color: AdminTheme.pine700,
                                          onPressed: () => _markRead(item.id),
                                        )
                                      : null,
                                ),
                              );
                            },
                          ),
          ),
        ),
      ],
    );
  }

  Widget _buildBroadcastComposerTab() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AdminTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Compose Platform Announcement',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 16),
                TextField(
                  controller: _titleController,
                  decoration: const InputDecoration(
                      labelText: 'Notification Title *',
                      hintText: 'e.g. Scheduled Platform Maintenance'),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _messageController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Message Body *',
                    hintText:
                        'Enter announcement details to be delivered to targeted devices...',
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 16,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Target Audience: ',
                            style: TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 13)),
                        const SizedBox(width: 8),
                        DropdownButton<String>(
                          value: _targetAudience,
                          items: const [
                            DropdownMenuItem(
                                value: 'all',
                                child: Text('All Registered Users')),
                            DropdownMenuItem(
                                value: 'customers',
                                child: Text('Customers Only')),
                            DropdownMenuItem(
                                value: 'vendors',
                                child: Text('Active Vendors Only')),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setState(() => _targetAudience = val);
                            }
                          },
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Checkbox(
                          value: _isHighPriority,
                          onChanged: (val) =>
                              setState(() => _isHighPriority = val ?? false),
                        ),
                        const Text('High Priority Alert',
                            style: TextStyle(fontSize: 13)),
                      ],
                    ),
                    ElevatedButton.icon(
                      onPressed: _isSending ? null : _sendBroadcast,
                      icon: _isSending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.send, size: 16),
                      label: Text(
                          _isSending ? 'Sending...' : 'Dispatch Broadcast'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AdminTheme.pine700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 14),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          if (_sentHistory.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AdminTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Dispatched Announcements Session Log',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 10),
                  ..._sentHistory.map((s) => ListTile(
                        leading: const Icon(Icons.check_circle,
                            color: AdminTheme.success, size: 18),
                        title: Text(s['title'],
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 13)),
                        subtitle: Text(s['message'],
                            style: const TextStyle(fontSize: 12)),
                        trailing: AdminBadge(
                            label: (s['target'] as String).toUpperCase(),
                            status: 'info'),
                      )),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, String value) {
    final isSelected = _filterType == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) => setState(() => _filterType = value),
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

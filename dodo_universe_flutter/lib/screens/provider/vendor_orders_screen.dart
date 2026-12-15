import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/location/external_map_launcher.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../orders/order_dynamic_tracking_screen.dart';
import '../orders/order_view_helpers.dart';

class VendorOrdersScreen extends StatefulWidget {
  final bool isEmbedded;
  final String? initialOrderId;
  final ApiClient? apiClient;
  const VendorOrdersScreen({
    super.key,
    this.isEmbedded = false,
    this.initialOrderId,
    this.apiClient,
  });

  @override
  State<VendorOrdersScreen> createState() => _VendorOrdersScreenState();
}

class _VendorOrdersScreenState extends State<VendorOrdersScreen>
    with AutoRefreshMixin<VendorOrdersScreen> {
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  List<dynamic> _allOrders = [];
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  bool _isFetching = false;
  String? _error;
  String _selectedStatusFilter = 'all';
  bool _initialOrderHandled = false;

  @override
  Set<SyncTopic> get syncTopics => const {SyncTopic.vendorOrders};

  @override
  Duration? get autoRefreshInterval => const Duration(seconds: 10);

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadOrders(isBackground: true);

  final List<Map<String, String>> _statusFilters = [
    {'key': 'all', 'label': 'All'},
    {'key': 'pending', 'label': 'New'},
    {'key': 'in_progress', 'label': 'In Progress'},
    {'key': 'completed', 'label': 'Completed'},
    {'key': 'cancelled', 'label': 'Cancelled'},
  ];

  @override
  void initState() {
    super.initState();
    _loadOrders();
  }

  Future<void> _loadOrders({bool isBackground = false}) async {
    if (_isFetching) return;
    _isFetching = true;
    final silent = isBackground || _hasLoadedOnce;
    if (!silent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final res = await _api.getVendorOrders();
      if (mounted) {
        final loaded = res is List ? res : <dynamic>[];
        setState(() {
          _allOrders = loaded;
          _hasLoadedOnce = true;
          _isLoading = false;
          _error = null;
        });
        _handleInitialOrderIfNeeded(loaded);
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    } finally {
      _isFetching = false;
    }
  }

  void _handleInitialOrderIfNeeded(List<dynamic> orders) {
    final targetId = widget.initialOrderId?.trim() ?? '';
    if (_initialOrderHandled || targetId.isEmpty) return;
    _initialOrderHandled = true;

    Map<String, dynamic>? match;
    for (final o in orders) {
      if (o is Map && o['id']?.toString() == targetId) {
        match = Map<String, dynamic>.from(o);
        break;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (match != null) {
        _openOrderDetails(match);
      } else {
        final shortId =
            targetId.length > 8 ? targetId.substring(0, 8) : targetId;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Order #$shortId was not found in your vendor orders or belongs to another account.',
            ),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
    });
  }

  List<dynamic> get _filteredOrders {
    if (_selectedStatusFilter == 'all') return _allOrders;
    return _allOrders.where((o) {
      if (o is! Map) return false;
      final st = (o['status'] ?? '').toString().toLowerCase();
      if (_selectedStatusFilter == 'in_progress') {
        return st == 'confirmed' ||
            st == 'processing' ||
            st == 'in_service' ||
            st == 'ready_for_delivery' ||
            st == 'out_for_delivery' ||
            st == 'shipped';
      }
      if (_selectedStatusFilter == 'cancelled') {
        return st == 'rejected' || st == 'cancelled';
      }
      return st == _selectedStatusFilter;
    }).toList();
  }

  int get _pendingCount =>
      _allOrders.where((o) => o is Map && o['status'] == 'pending').length;

  Future<void> _updateOrderStatus(
    String orderId,
    String currentStatus,
    String newStatus, {
    String? bookingId,
    String? reason,
    String? declineReasonKey,
    bool deactivateListing = false,
  }) async {
    try {
      await _api.transitionOrderStatus(orderId, {
        if (bookingId != null && bookingId.isNotEmpty) 'booking_id': bookingId,
        'from_status': currentStatus,
        'to_status': newStatus,
        'reason': reason ?? 'Updated by vendor',
        if (declineReasonKey != null) 'decline_reason_key': declineReasonKey,
        if (deactivateListing) 'deactivate_listing': true,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(newStatus == 'confirmed'
                ? 'Order accepted! Customer notified.'
                : 'Order status updated to ${newStatus.toUpperCase().replaceAll('_', ' ')}'),
            backgroundColor: newStatus == 'confirmed'
                ? AppTheme.primaryGreen
                : (newStatus == 'rejected'
                    ? AppTheme.errorRed
                    : AppTheme.successGreen),
          ),
        );
        DataSyncService.instance.invalidate(const [
          SyncTopic.vendorOrders,
          SyncTopic.vendorOverview,
          SyncTopic.vendorListings,
          SyncTopic.vendorWallet,
          SyncTopic.orders,
          SyncTopic.orderDetail,
          SyncTopic.notifications,
        ]);
        _loadOrders(isBackground: true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update status: $e'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
    }
  }

  Future<void> _promptRejectOrder(String orderId, String currentStatus) async {
    String selectedReasonKey = 'OUT_OF_STOCK';
    bool deactivateListing = true;
    final reasonCtrl =
        TextEditingController(text: 'Out of stock for this material');
    final formKey = GlobalKey<FormState>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(Icons.cancel_outlined, color: AppTheme.errorRed),
                SizedBox(width: 8),
                Text('Decline / Reject Order',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            content: Form(
              key: formKey,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Select reason for declining order:',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      const SizedBox(height: 8),
                      RadioGroup<String>(
                        groupValue: selectedReasonKey,
                        onChanged: (val) {
                          if (val == null) return;
                          setModalState(() {
                            selectedReasonKey = val;
                            if (val == 'OUT_OF_STOCK') {
                              deactivateListing = true;
                              reasonCtrl.text =
                                  'Out of stock for this material';
                            } else if (val == 'CAPACITY_EXCEEDED') {
                              deactivateListing = false;
                              reasonCtrl.text =
                                  'Logistics and delivery vehicles fully booked';
                            } else if (val == 'AREA_OUT_OF_REACH') {
                              deactivateListing = false;
                              reasonCtrl.text =
                                  'Delivery address is outside feasible transit zone';
                            } else {
                              deactivateListing = false;
                              reasonCtrl.text = '';
                            }
                          });
                        },
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const RadioListTile<String>(
                              value: 'OUT_OF_STOCK',
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: Text('Out of Stock',
                                  style: TextStyle(fontSize: 13)),
                            ),
                            if (selectedReasonKey == 'OUT_OF_STOCK')
                              Container(
                                margin:
                                    const EdgeInsets.only(left: 12, bottom: 8),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: AppTheme.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: AppTheme.black),
                                ),
                                child: Material(
                                  color: Colors.transparent,
                                  child: CheckboxListTile(
                                    contentPadding: EdgeInsets.zero,
                                    dense: true,
                                    value: deactivateListing,
                                    activeColor: AppTheme.primaryGreen,
                                    title: const Text(
                                      'Mark listing Inactive (Out of Stock) so other customers cannot order it',
                                      style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.black),
                                    ),
                                    onChanged: (checked) {
                                      setModalState(() =>
                                          deactivateListing = checked ?? false);
                                    },
                                  ),
                                ),
                              ),
                            const RadioListTile<String>(
                              value: 'CAPACITY_EXCEEDED',
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: Text('Busy / No Delivery Available',
                                  style: TextStyle(fontSize: 13)),
                            ),
                            const RadioListTile<String>(
                              value: 'AREA_OUT_OF_REACH',
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: Text('Outside My Delivery Area',
                                  style: TextStyle(fontSize: 13)),
                            ),
                            const RadioListTile<String>(
                              value: 'OTHER',
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: Text('Other Reason',
                                  style: TextStyle(fontSize: 13)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: reasonCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Explanation for Customer *',
                          hintText:
                              'Customer will see this reason in their app...',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        validator: (val) => (val == null || val.trim().isEmpty)
                            ? 'Rejection reason is required'
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.errorRed,
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: AppTheme.errorRed),
                ),
                onPressed: () {
                  if (formKey.currentState?.validate() == true) {
                    Navigator.pop(ctx, true);
                  }
                },
                child: const Text('Confirm Rejection',
                    style: TextStyle(color: Colors.white)),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed == true) {
      await _updateOrderStatus(
        orderId,
        currentStatus,
        'rejected',
        reason: reasonCtrl.text.trim(),
        declineReasonKey: selectedReasonKey,
        deactivateListing: deactivateListing,
      );
    }
  }

  void _openOrderDetails(Map<String, dynamic> order) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _VendorOrderDetailModal(
        order: order,
        onStatusChanged: () {
          Navigator.pop(ctx);
          DataSyncService.instance.invalidate(const [
            SyncTopic.vendorOrders,
            SyncTopic.vendorOverview,
            SyncTopic.vendorListings,
            SyncTopic.vendorWallet,
            SyncTopic.orders,
            SyncTopic.orderDetail,
            SyncTopic.notifications,
          ]);
          _loadOrders(isBackground: true);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bodyContent = Column(
      children: [
        _buildFilterChips(),
        Expanded(
          child: _isLoading
              ? const Center(
                  child:
                      CircularProgressIndicator(color: AppTheme.primaryGreen))
              : _error != null
                  ? _buildErrorView()
                  : _filteredOrders.isEmpty
                      ? _buildEmptyState()
                      : _buildOrdersList(),
        ),
      ],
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
        title: Row(
          children: [
            const Text('Orders Received',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            if (_pendingCount > 0) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.warningBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.warningBorder),
                ),
                child: Text('$_pendingCount New',
                    style: const TextStyle(
                        color: AppTheme.warningAmber,
                        fontSize: 11,
                        fontWeight: FontWeight.bold)),
              ),
            ],
          ],
        ),
      ),
      body: bodyContent,
    );
  }

  Widget _buildErrorView() {
    final isNotApproved =
        (_error ?? '').contains('GLOBAL_VENDOR_NOT_APPROVED') ||
            (_error ?? '').toLowerCase().contains('approval');

    if (isNotApproved) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: const BoxDecoration(
                  color: AppTheme.white,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.storefront_outlined,
                    size: 56, color: AppTheme.black),
              ),
              const SizedBox(height: 20),
              const Text(
                'Vendor Service Orders',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              ),
              const SizedBox(height: 8),
              const Text(
                'You are currently viewing orders as a customer. To receive and manage incoming customer orders as a vendor, submit and receive approval for your Global Vendor Registration.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: AppTheme.textSecondary, fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: () async {
                  try {
                    await Navigator.pushNamed(context, '/provider-gate');
                  } catch (_) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text(
                                'Please navigate to the Account & Business tab to complete Vendor Registration.')),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.verified_user_outlined, size: 18),
                label: const Text('Check Vendor Verification Status'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 48, color: AppTheme.errorRed),
            const SizedBox(height: 16),
            Text('Error: $_error',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.textSecondary)),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _loadOrders,
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChips() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: _statusFilters.map((f) {
            final key = f['key']!;
            final isSelected = _selectedStatusFilter == key;
            final label = key == 'pending' && _pendingCount > 0
                ? 'New ($_pendingCount)'
                : f['label']!;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilterChip(
                label: Text(label),
                selected: isSelected,
                selectedColor: AppTheme.black,
                checkmarkColor: AppTheme.white,
                labelStyle: TextStyle(
                  color: isSelected ? AppTheme.white : AppTheme.black,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  fontSize: 12,
                ),
                backgroundColor: AppTheme.white,
                side: const BorderSide(color: AppTheme.black),
                onSelected: (_) {
                  setState(() => _selectedStatusFilter = key);
                },
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.inbox_outlined, size: 64, color: AppTheme.black),
          const SizedBox(height: 12),
          Text(
            _selectedStatusFilter == 'all'
                ? 'No customer orders received yet.'
                : 'No orders found in "${_statusFilters.firstWhere((f) => f['key'] == _selectedStatusFilter)['label']}".',
            style: const TextStyle(color: AppTheme.textSecondary, fontSize: 14),
          ),
        ],
      ),
    );
  }

  Widget _buildOrdersList() {
    return ResponsiveContainer(
      maxWidth: 1100,
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 720;
          if (isWide) {
            return GridView.builder(
              itemCount: _filteredOrders.length,
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 520,
                mainAxisExtent: 184,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              ),
              itemBuilder: (ctx, i) =>
                  _buildOrderCard(_filteredOrders[i] as Map<String, dynamic>),
            );
          }
          return ListView.separated(
            itemCount: _filteredOrders.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (ctx, i) =>
                _buildOrderCard(_filteredOrders[i] as Map<String, dynamic>),
          );
        },
      ),
    );
  }

  String _formatOrderDate(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final parsed = DateTime.tryParse(trimmed);
    if (parsed == null) {
      return trimmed.replaceAll('T', ' ').split('.').first;
    }
    final dt = parsed.isUtc ? parsed.toLocal() : parsed;
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final hour12 = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final min = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${dt.day} ${months[dt.month - 1]}, $hour12:$min $ampm';
  }

  String _formatPaymentLine(OrderPaymentView payment) {
    final noMethod = payment.methodLabel.toLowerCase().contains('not recorded');
    final noStatus = payment.statusLabel.toLowerCase().contains('not recorded');
    if (noMethod && noStatus) return 'Payment: Not Paid Yet';
    if (noMethod) return 'Payment: ${payment.statusLabel}';
    if (noStatus) return '${payment.methodLabel} • Not Paid Yet';
    return '${payment.methodLabel} • ${payment.statusLabel}';
  }

  Widget _buildOrderCard(Map<String, dynamic> order) {
    final orderId = order['id']?.toString() ?? '';
    final status = order['status']?.toString() ?? 'pending';
    final total = (order['total_amount'] as num?)?.toDouble() ?? 0.0;
    final title = order['listing_title']?.toString() ?? 'Product Item';
    final customerName = order['customer_name']?.toString() ?? 'Customer';
    final customerPhone = order['customer_phone']?.toString() ?? '';
    final date = _formatOrderDate(order['created_at']?.toString() ?? '');
    final booking = asJsonMap(order['booking']);
    final isBooking = booking.isNotEmpty ||
        order['order_type']?.toString() == 'service_booking';
    final bookingId = booking['id']?.toString() ?? '';
    final bookingStatus = booking['booking_status']?.toString() ?? '';
    final effectiveFrom =
        isBooking && bookingStatus.isNotEmpty ? bookingStatus : status;
    final items = extractOrderItems(order);
    final primaryItem = items.first;
    final payment = extractOrderPaymentInfo(order);
    final paymentText = _formatPaymentLine(payment);

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: status == 'pending' ? AppTheme.black : AppTheme.black,
          width: status == 'pending' ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _openOrderDetails(order),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '#${orderId.length >= 8 ? orderId.substring(0, 8).toUpperCase() : orderId}',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: AppTheme.textPrimary),
                      ),
                      _statusBadge(status),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    title,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 14),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.person_outline,
                          size: 14, color: AppTheme.textSecondary),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '$customerName ${customerPhone.isNotEmpty ? '($customerPhone)' : ''}',
                          style: const TextStyle(
                              color: AppTheme.textSecondary, fontSize: 12),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isBooking
                        ? '${formatBookingScheduleText(order)}${date.isNotEmpty ? ' • $date' : ''}'
                        : (items.length > 1
                            ? '${items.length} items${date.isNotEmpty ? ' • $date' : ''}'
                            : 'Qty: ${primaryItem.formattedQuantity}${date.isNotEmpty ? ' • $date' : ''}'),
                    style: const TextStyle(
                        color: AppTheme.textSecondary, fontSize: 11.5),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Column(
                children: [
                  const Divider(height: 1),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('₹${total.toStringAsFixed(2)}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: AppTheme.primaryGreen)),
                            Text(
                              paymentText,
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color: payment.badgeForeground,
                                  fontWeight: FontWeight.w600),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (status == 'pending') ...[
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppTheme.infoBlue,
                                side: const BorderSide(
                                    color: AppTheme.infoBorder),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => _openOrderDetails(order),
                              child: const Text('Details',
                                  style: TextStyle(fontSize: 11)),
                            ),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                backgroundColor: AppTheme.errorBg,
                                foregroundColor: AppTheme.errorRed,
                                side: const BorderSide(
                                    color: AppTheme.errorBorder),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () =>
                                  _promptRejectOrder(orderId, status),
                              child: const Text('Reject',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600)),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.successGreen,
                                foregroundColor: Colors.white,
                                side: const BorderSide(
                                    color: AppTheme.successGreen),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => _updateOrderStatus(
                                  orderId, effectiveFrom, 'confirmed',
                                  bookingId: bookingId,
                                  reason: 'Accepted by vendor'),
                              child: const Text('Accept',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold)),
                            ),
                          ] else ...[
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.white,
                                foregroundColor: AppTheme.infoBlue,
                                elevation: 0,
                                side: const BorderSide(
                                    color: AppTheme.infoBorder),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(Icons.visibility_outlined,
                                  size: 14, color: AppTheme.infoBlue),
                              label: const Text('View Details',
                                  style: TextStyle(fontSize: 11)),
                              onPressed: () => _openOrderDetails(order),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusBadge(String status) {
    final s = status.toLowerCase();
    Color bg = AppTheme.surfaceMuted;
    Color fg = AppTheme.textSecondary;
    Color borderCol = AppTheme.borderSubtle;
    if (s == 'completed' ||
        s == 'confirmed' ||
        s == 'delivered' ||
        s == 'accepted') {
      bg = AppTheme.successBg;
      fg = AppTheme.successGreen;
      borderCol = AppTheme.successBorder;
    } else if (s == 'pending' ||
        s == 'pending_vendor_confirmation' ||
        s == 'requested') {
      bg = AppTheme.warningBg;
      fg = AppTheme.warningAmber;
      borderCol = AppTheme.warningBorder;
    } else if (s == 'processing' ||
        s == 'ready_for_delivery' ||
        s == 'out_for_delivery' ||
        s == 'in_progress') {
      bg = AppTheme.infoBg;
      fg = AppTheme.infoBlue;
      borderCol = AppTheme.infoBorder;
    } else if (s == 'cancelled' || s == 'rejected' || s == 'declined') {
      bg = AppTheme.errorBg;
      fg = AppTheme.errorRed;
      borderCol = AppTheme.errorBorder;
    }
    final String label = status.toUpperCase().replaceAll('_', ' ');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderCol, width: 1.0),
      ),
      child: Text(label,
          style:
              TextStyle(color: fg, fontWeight: FontWeight.bold, fontSize: 10)),
    );
  }
}

class _VendorOrderDetailModal extends StatefulWidget {
  final Map<String, dynamic> order;
  final VoidCallback onStatusChanged;

  const _VendorOrderDetailModal(
      {required this.order, required this.onStatusChanged});

  @override
  State<_VendorOrderDetailModal> createState() =>
      _VendorOrderDetailModalState();
}

class _VendorOrderDetailModalState extends State<_VendorOrderDetailModal> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  Map<String, dynamic>? _fullDetails;
  bool _isLoading = true;
  // ignore: unused_field
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadFullDetails();
  }

  Future<void> _loadFullDetails() async {
    final orderId = widget.order['id']?.toString() ?? '';
    try {
      final res = await _api.getOrderDetails(orderId);
      if (mounted) {
        setState(() {
          _fullDetails = res is Map<String, dynamic> ? res : null;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _updateStatus(String newStatus, {String? reason}) async {
    final order = _fullDetails?['order'] is Map
        ? _fullDetails!['order'] as Map<String, dynamic>
        : widget.order;
    final booking = asJsonMap(_fullDetails?['booking'] ?? order['booking']);
    final isBooking = booking.isNotEmpty ||
        order['order_type']?.toString() == 'service_booking';
    final bookingId = booking['id']?.toString() ?? '';
    final bookingStatus = booking['booking_status']?.toString() ?? '';
    final orderId = order['id']?.toString() ?? '';
    final curStatus = (isBooking && bookingStatus.isNotEmpty)
        ? bookingStatus
        : (order['status']?.toString() ?? 'pending');

    try {
      await _api.transitionOrderStatus(orderId, {
        if (isBooking && bookingId.isNotEmpty) 'booking_id': bookingId,
        'from_status': curStatus,
        'to_status': newStatus,
        'reason': reason ?? 'Updated by vendor',
      });
      if (mounted) {
        widget.onStatusChanged();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Failed: $e'), backgroundColor: AppTheme.errorRed),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = _fullDetails?['order'] is Map
        ? _fullDetails!['order'] as Map<String, dynamic>
        : widget.order;
    final orderId = order['id']?.toString() ?? '';
    final status = order['status']?.toString() ?? 'pending';
    final total = (order['total_amount'] as num?)?.toDouble() ?? 0.0;
    final title = order['listing_title']?.toString() ?? 'Product Item';
    final customerName = order['customer_name']?.toString() ?? 'Customer';
    final customerPhone = order['customer_phone']?.toString() ?? '';
    final components = (_fullDetails?['components'] as List<dynamic>?) ?? [];
    final booking = asJsonMap(_fullDetails?['booking'] ?? order['booking']);
    final isBooking = booking.isNotEmpty ||
        order['order_type']?.toString() == 'service_booking';
    final deliveryAddress = extractOrderOrBookingAddress(
        order, booking.isNotEmpty ? booking : null);
    final payment = extractOrderPaymentInfo(order);

    // Parse snapshot
    Map<String, dynamic> snapshot = {};
    if (order['configuration_snapshot'] is Map) {
      snapshot = order['configuration_snapshot'] as Map<String, dynamic>;
    } else if (order['configuration_snapshot'] is String) {
      try {
        snapshot =
            jsonDecode(order['configuration_snapshot']) as Map<String, dynamic>;
      } catch (_) {}
    }

    final customerInputs =
        (snapshot['customer_inputs'] as Map<String, dynamic>?) ?? {};

    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        children: [
          // Drag handle & title
          Container(
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppTheme.black)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        'Order #${orderId.length >= 8 ? orderId.substring(0, 8).toUpperCase() : orderId}',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 16)),
                    Text(title,
                        style: const TextStyle(
                            color: AppTheme.textSecondary, fontSize: 12)),
                  ],
                ),
                IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context)),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(
                    child:
                        CircularProgressIndicator(color: AppTheme.primaryGreen))
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      // Status Banner
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.black),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Current Status',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryGreen,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                status.toUpperCase().replaceAll('_', ' '),
                                style: const TextStyle(
                                    color: AppTheme.primaryGreen,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Customer & Delivery Details
                      _buildSectionHeader(
                          Icons.person, 'Customer & Delivery Information'),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.black),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildInfoRow('Customer Name', customerName),
                            if (customerPhone.isNotEmpty)
                              _buildInfoRow('Contact Phone', customerPhone),
                            _buildInfoRow(
                              isBooking
                                  ? 'Service Address'
                                  : 'Delivery Address',
                              deliveryAddress,
                            ),
                            ...() {
                              final coords = extractCoordinatesFromAny(
                                    booking.isNotEmpty
                                        ? booking['service_address']
                                        : null,
                                  ) ??
                                  extractCoordinatesFromAny(
                                      order['order_details']);
                              if (coords == null) return const <Widget>[];
                              return [
                                const SizedBox(height: 8),
                                MapVerificationButtons(
                                  lat: coords.lat,
                                  lng: coords.lng,
                                ),
                              ];
                            }(),
                            if (order['customer_notes'] != null &&
                                order['customer_notes'].toString().isNotEmpty)
                              _buildInfoRow('Customer Instructions',
                                  order['customer_notes'].toString()),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Service Components Breakdown (Provided vs Customer Arranged)
                      _buildSectionHeader(
                          Icons.tune, 'Service Components & Responsibilities'),
                      const SizedBox(height: 8),
                      if (components.isNotEmpty)
                        ...components.map((c) {
                          final cMap = c as Map<String, dynamic>;
                          final name = cMap['component_name'] ??
                              cMap['component_key'] ??
                              'Component';
                          final mode =
                              cMap['provision_mode'] ?? 'vendor_provided';
                          final isSelf = mode == 'customer_arranged';
                          final fee =
                              (cMap['charge_amount'] as num?)?.toDouble() ??
                                  0.0;

                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: isSelf ? AppTheme.white : AppTheme.white,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                  color:
                                      isSelf ? AppTheme.black : AppTheme.black),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                        isSelf
                                            ? Icons.person_pin_circle_outlined
                                            : Icons.check_circle_outline,
                                        size: 16,
                                        color: isSelf
                                            ? AppTheme.black
                                            : AppTheme.black),
                                    const SizedBox(width: 8),
                                    Text(name,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13)),
                                  ],
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    isSelf
                                        ? 'Customer Arranged (₹0)'
                                        : 'Provided by You (₹${fee.toStringAsFixed(2)})',
                                    style: TextStyle(
                                      color: isSelf
                                          ? AppTheme.black
                                          : AppTheme.black,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        })
                      else
                        const Text('Standard direct fulfillment.',
                            style: TextStyle(
                                color: AppTheme.textSecondary, fontSize: 12)),
                      const SizedBox(height: 16),

                      // Customer Arranged Inputs (Driver, Vehicle, Site specifics)
                      if (customerInputs.isNotEmpty) ...[
                        _buildSectionHeader(Icons.local_shipping_outlined,
                            'Customer Arrangement Details'),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppTheme.black),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: customerInputs.entries.map((e) {
                              final label =
                                  e.key.replaceAll('_', ' ').toUpperCase();
                              return Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 3),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(label,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                            color: AppTheme.black)),
                                    Text('${e.value}',
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.black)),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Price Breakdown
                      _buildSectionHeader(
                          Icons.receipt_long, 'Price Breakdown'),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.black),
                        ),
                        child: Column(
                          children: [
                            _buildInfoRow(
                                'Order Total', '₹${total.toStringAsFixed(2)}'),
                            _buildInfoRow(
                                'Payment Method', payment.methodLabel),
                            _buildInfoRow(
                                'Payment Status', payment.statusLabel),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Actionable Status Workflow Buttons
                      _buildActionButtons(
                        orderId,
                        status,
                        isBooking: isBooking,
                        booking: booking,
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(IconData icon, String title) {
    return Row(
      children: [
        Icon(icon, size: 16, color: AppTheme.primaryGreen),
        const SizedBox(width: 6),
        Text(title,
            style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: AppTheme.textPrimary)),
      ],
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style:
                  const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
          Flexible(
            child: Text(value,
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                textAlign: TextAlign.right),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(
    String orderId,
    String currentStatus, {
    required bool isBooking,
    required Map<String, dynamic> booking,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Update Order Status',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (currentStatus == 'pending') ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen),
                icon: const Icon(Icons.check, size: 16, color: Colors.white),
                label: const Text('Accept Order',
                    style: TextStyle(color: Colors.white)),
                onPressed: () => _updateStatus('confirmed',
                    reason: 'Order accepted by vendor'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.black,
                    side: const BorderSide(color: AppTheme.black)),
                icon: const Icon(Icons.close, size: 16),
                label: const Text('Reject Order'),
                onPressed: () => _updateStatus('rejected',
                    reason: 'Order rejected by vendor'),
              ),
            ],
            if (isBooking &&
                (currentStatus == 'confirmed' ||
                    currentStatus == 'rescheduled' ||
                    (booking['booking_status']?.toString() == 'confirmed' ||
                        booking['booking_status']?.toString() ==
                            'rescheduled'))) ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.infoBlue,
                    side: const BorderSide(color: AppTheme.infoBlue)),
                icon: const Icon(Icons.engineering,
                    size: 16, color: Colors.white),
                label: const Text('Start Service',
                    style: TextStyle(color: Colors.white)),
                onPressed: () => _updateStatus('in_service',
                    reason: 'Service started by provider'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.successGreen,
                    side: const BorderSide(color: AppTheme.successGreen)),
                icon: const Icon(Icons.done_all, size: 16, color: Colors.white),
                label: const Text('Mark Completed',
                    style: TextStyle(color: Colors.white)),
                onPressed: () => _updateStatus('completed',
                    reason: 'Service completed by provider'),
              ),
            ] else if (isBooking &&
                (currentStatus == 'in_service' ||
                    booking['booking_status']?.toString() == 'in_service')) ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.successGreen,
                    side: const BorderSide(color: AppTheme.successGreen)),
                icon: const Icon(Icons.done_all, size: 16, color: Colors.white),
                label: const Text('Mark Completed',
                    style: TextStyle(color: Colors.white)),
                onPressed: () => _updateStatus('completed',
                    reason: 'Service completed by provider'),
              ),
            ] else if (currentStatus == 'confirmed') ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.infoBlue,
                    side: const BorderSide(color: AppTheme.infoBlue)),
                icon: const Icon(Icons.engineering,
                    size: 16, color: Colors.white),
                label: const Text('Start Processing',
                    style: TextStyle(color: Colors.white)),
                onPressed: () => _updateStatus('processing',
                    reason: 'Processing started by vendor'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.infoBlue,
                    side: const BorderSide(color: AppTheme.infoBlue)),
                icon: const Icon(Icons.inventory_2_outlined,
                    size: 16, color: Colors.white),
                label: const Text('Mark Ready for Delivery',
                    style: TextStyle(color: Colors.white)),
                onPressed: () => _updateStatus('ready_for_delivery',
                    reason: 'Goods packed and ready'),
              ),
            ],
            if (currentStatus == 'processing') ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.infoBlue,
                    side: const BorderSide(color: AppTheme.infoBlue)),
                icon: const Icon(Icons.inventory_2_outlined,
                    size: 16, color: Colors.white),
                label: const Text('Mark Ready for Delivery',
                    style: TextStyle(color: Colors.white)),
                onPressed: () => _updateStatus('ready_for_delivery',
                    reason: 'Goods packed and ready'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.infoBlue,
                    side: const BorderSide(color: AppTheme.infoBlue)),
                icon: const Icon(Icons.local_shipping,
                    size: 16, color: Colors.white),
                label: const Text('Dispatch / Out for Delivery',
                    style: TextStyle(color: Colors.white)),
                onPressed: () => _updateStatus('out_for_delivery',
                    reason: 'Dispatched for delivery'),
              ),
            ],
            if (currentStatus == 'ready_for_delivery') ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.infoBlue,
                    side: const BorderSide(color: AppTheme.infoBlue)),
                icon: const Icon(Icons.local_shipping,
                    size: 16, color: Colors.white),
                label: const Text('Dispatch / Out for Delivery',
                    style: TextStyle(color: Colors.white)),
                onPressed: () => _updateStatus('out_for_delivery',
                    reason: 'Dispatched for delivery'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.successGreen,
                    side: const BorderSide(color: AppTheme.successGreen)),
                icon: const Icon(Icons.done_all, size: 16, color: Colors.white),
                label: const Text('Mark Completed',
                    style: TextStyle(color: Colors.white)),
                onPressed: () => _updateStatus('completed',
                    reason: 'Delivered and fulfilled'),
              ),
            ],
            if (currentStatus == 'out_for_delivery') ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.successGreen,
                    side: const BorderSide(color: AppTheme.successGreen)),
                icon: const Icon(Icons.done_all, size: 16, color: Colors.white),
                label: const Text('Mark Completed',
                    style: TextStyle(color: Colors.white)),
                onPressed: () => _updateStatus('completed',
                    reason: 'Delivered and fulfilled'),
              ),
            ],
            OutlinedButton.icon(
              icon: const Icon(Icons.alt_route, size: 16),
              label: const Text('Live Tracking Stages'),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        OrderDynamicTrackingScreen(order: widget.order),
                  ),
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

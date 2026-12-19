import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/location_link_helper.dart';
import '../core/models.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/admin_badge.dart';
import '../widgets/empty_state_view.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen>
    with AdminAutoRefreshMixin {
  final _client = AdminApiClient();
  final _searchController = TextEditingController();
  String _statusFilter = '';
  String _typeFilter = '';
  List<AdminOrderItem> _orders = [];
  bool _isLoading = true;
  String? _error;

  @override
  Set<AdminSyncTopic> get syncTopics => const {AdminSyncTopic.orders};

  @override
  Duration? get autoRefreshInterval => const Duration(seconds: 20);

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadOrders(silent: silent);

  @override
  void initState() {
    super.initState();
    _loadOrders();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadOrders({bool silent = false}) async {
    if (!silent && _orders.isEmpty) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final list = await _client.getOrders(
        status: _statusFilter,
        search: _searchController.text.trim(),
      );
      if (mounted) {
        setState(() {
          _orders = list;
          _error = null;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_orders.isEmpty) {
            _error = e.toString().replaceAll('Exception: ', '');
          }
          _isLoading = false;
        });
      }
    }
  }

  void _viewOrder(AdminOrderItem order) async {
    AdminOrderItem fullOrder = order;
    List<OrderStatusHistoryItem> history = [];
    bool isLoadingExtra = true;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (isLoadingExtra) {
            Future.wait([
              _client.getOrderDetails(order.id),
              _client.getOrderStatusHistory(order.id),
            ]).then((results) {
              if (context.mounted) {
                setDialogState(() {
                  fullOrder = results[0] as AdminOrderItem;
                  history = results[1] as List<OrderStatusHistoryItem>;
                  isLoadingExtra = false;
                });
              }
            }).catchError((_) {
              if (context.mounted) {
                setDialogState(() => isLoadingExtra = false);
              }
            });
          }

          final booking = fullOrder.booking;

          return AlertDialog(
            title: Row(
              children: [
                Icon(
                  fullOrder.orderType == 'service_booking'
                      ? Icons.calendar_today_outlined
                      : Icons.receipt_long,
                  color: AdminTheme.pine700,
                ),
                const SizedBox(width: 8),
                Text(
                    'Order #${fullOrder.id.length >= 8 ? fullOrder.id.substring(0, 8) : fullOrder.id}'),
                const Spacer(),
                AdminBadge(
                    label:
                        fullOrder.orderType.replaceAll('_', ' ').toUpperCase(),
                    status: 'neutral'),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 650),
              child: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _row(
                          'Order Type',
                          fullOrder.orderType
                              .replaceAll('_', ' ')
                              .toUpperCase()),
                      _row('Status', fullOrder.status.toUpperCase()),
                      _row('Total Amount',
                          '₹${fullOrder.totalAmount.toStringAsFixed(2)}'),
                      _row('Platform Commission',
                          '₹${fullOrder.commissionAmount.toStringAsFixed(2)}'),
                      const Divider(height: 16),
                      _row('Customer Name', fullOrder.customerName ?? '—'),
                      _row('Customer Phone', fullOrder.customerPhone ?? '—'),
                      const Divider(height: 16),
                      _row('Vendor Name', fullOrder.vendorName ?? '—'),
                      _row('Vendor Phone', fullOrder.vendorPhone ?? '—'),
                      const Divider(height: 16),
                      if (fullOrder.disputeReason != null) ...[
                        _row('Dispute Reason', fullOrder.disputeReason!),
                        if (fullOrder.disputeResolution != null)
                          _row('Dispute Resolution',
                              fullOrder.disputeResolution!),
                        const Divider(height: 16),
                      ],

                      // Appointment Card if this is a service booking
                      if (booking != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AdminTheme.pine100,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AdminTheme.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.event_available,
                                      color: AdminTheme.pine800, size: 18),
                                  SizedBox(width: 6),
                                  Text('Appointment Specification',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                          color: AdminTheme.pine800)),
                                ],
                              ),
                              const SizedBox(height: 8),
                              _row('Service Date', booking.serviceDate),
                              _row('Time Slot',
                                  '${booking.startAt} - ${booking.endAt} (${booking.timezone})'),
                              _row('Duration',
                                  '${booking.durationMinutes} mins'),
                              _row('Booking Status',
                                  booking.bookingStatus.toUpperCase()),
                              _row('Reschedule Count',
                                  '${booking.rescheduleCount} / 3'),
                              if (booking.specialInstructions != null &&
                                  booking.specialInstructions!.isNotEmpty)
                                _row('Special Instructions',
                                    booking.specialInstructions!),
                              ...() {
                                final lines = extractReadableAddressLines(
                                    booking.serviceAddress);
                                if (lines.isNotEmpty) {
                                  return lines
                                      .map((l) => _row(l.label, l.value))
                                      .toList();
                                }
                                return [
                                  _row(
                                      'Service Location',
                                      booking.serviceAddress.isEmpty
                                          ? 'Not specified'
                                          : booking.serviceAddress.toString()),
                                ];
                              }(),
                              if (extractCoordinates(booking.serviceAddress) !=
                                  null) ...[
                                const SizedBox(height: 8),
                                Builder(builder: (_) {
                                  final coords = extractCoordinates(
                                      booking.serviceAddress)!;
                                  return LocationPreviewActions(
                                      lat: coords.lat, lng: coords.lng);
                                }),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      if (booking == null &&
                          extractCoordinates(fullOrder.orderDetails) !=
                              null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AdminTheme.surfaceAlt,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AdminTheme.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Delivery Location',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: AdminTheme.pine800),
                              ),
                              const SizedBox(height: 8),
                              ...extractReadableAddressLines(
                                      fullOrder.orderDetails)
                                  .map((l) => _row(l.label, l.value)),
                              const SizedBox(height: 8),
                              Builder(builder: (_) {
                                final coords =
                                    extractCoordinates(fullOrder.orderDetails)!;
                                return LocationPreviewActions(
                                    lat: coords.lat, lng: coords.lng);
                              }),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      const Text('Order Details & Parameters (JSONB):',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: AdminTheme.pine800)),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AdminTheme.surfaceAlt,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AdminTheme.border),
                        ),
                        child: Text(
                          fullOrder.orderDetails.isEmpty
                              ? 'No extra line items.'
                              : fullOrder.orderDetails.toString(),
                          style: const TextStyle(
                              fontFamily: 'monospace', fontSize: 12),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Immutable Configuration Snapshot Inspector (Phase 6)
                      if (fullOrder.configurationSnapshot != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AdminTheme.infoBg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AdminTheme.infoBorder),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.lock_clock,
                                      size: 16, color: AdminTheme.info),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'Frozen Configuration Snapshot',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: AdminTheme.info),
                                  ),
                                  const Spacer(),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AdminTheme.white,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(
                                          color: AdminTheme.infoBorder),
                                    ),
                                    child: const Text('IMMUTABLE',
                                        style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: AdminTheme.info)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Locked pricing, active component rules, and customer requirements at checkout time.',
                                style: TextStyle(
                                    fontSize: 11, color: AdminTheme.info),
                              ),
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(6),
                                  border:
                                      Border.all(color: AdminTheme.infoBorder),
                                ),
                                child: Text(
                                  fullOrder.configurationSnapshot.toString(),
                                  style: const TextStyle(
                                      fontFamily: 'monospace', fontSize: 11),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Append-Only Status History Timeline
                      const Text('Append-Only Status Transition History:',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: AdminTheme.pine800)),
                      const SizedBox(height: 8),
                      if (isLoadingExtra)
                        const Center(
                            child: Padding(
                                padding: EdgeInsets.all(16),
                                child: CircularProgressIndicator()))
                      else if (history.isEmpty)
                        const Text('No status transitions recorded yet.',
                            style: TextStyle(
                                fontSize: 12, color: AdminTheme.textSecondary))
                      else
                        Container(
                          decoration: BoxDecoration(
                            border: Border.all(color: AdminTheme.border),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: history.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (ctx, i) {
                              final h = history[i];
                              return ListTile(
                                dense: true,
                                leading: const Icon(Icons.history,
                                    size: 18, color: AdminTheme.pine700),
                                title: Text(
                                  '${h.previousStatus == null || h.previousStatus!.isEmpty ? "NEW" : h.previousStatus!.toUpperCase()} ➔ ${h.newStatus.toUpperCase()}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12),
                                ),
                                subtitle: Text(
                                  'Actor: ${h.actorType ?? "system"} | Reason: ${h.reason ?? "N/A"}',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                trailing: Text(
                                  h.createdAt.length >= 19
                                      ? h.createdAt
                                          .substring(0, 19)
                                          .replaceAll('T', ' ')
                                      : h.createdAt,
                                  style: const TextStyle(
                                      fontSize: 10,
                                      color: AdminTheme.textSecondary),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Close')),
            ],
          );
        },
      ),
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
              width: 150,
              child: Text(label,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                      color: AdminTheme.textSecondary))),
          Expanded(
              child: Text(value,
                  style: const TextStyle(
                      fontSize: 12, color: AdminTheme.textPrimary))),
        ],
      ),
    );
  }

  Future<void> _resolveDispute(AdminOrderItem order) async {
    final resolutionController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Resolve Order Dispute'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                'Enter formal administrative resolution for Order #${order.id}:'),
            const SizedBox(height: 12),
            TextField(
              controller: resolutionController,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText:
                    'e.g. Refund issued to customer / Vendor penalty applied...',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style:
                ElevatedButton.styleFrom(backgroundColor: AdminTheme.pine700),
            child: const Text('Confirm Resolution',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true && resolutionController.text.trim().isNotEmpty) {
      try {
        await _client.resolveOrderDispute(
            order.id, resolutionController.text.trim());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Dispute on Order #${order.id} resolved.')),
          );
        }
        AdminSyncService.instance.invalidate(const [
          AdminSyncTopic.orders,
          AdminSyncTopic.dashboardMetrics,
        ]);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to resolve dispute: $e')),
          );
        }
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Bookings & Orders',
                      style:
                          Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: AdminTheme.textPrimary,
                              ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Track platform bookings, commissions, order states, and dispute resolution',
                      style: TextStyle(
                          color: AdminTheme.textSecondary, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Filters and Search
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 42,
                  child: TextField(
                    controller: _searchController,
                    onSubmitted: (_) => _loadOrders(),
                    decoration: InputDecoration(
                      hintText: 'Search orders by ID, customer, or vendor...',
                      hintStyle: const TextStyle(fontSize: 13),
                      prefixIcon: const Icon(Icons.search, size: 18),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 16),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: AdminTheme.border),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton(
                onPressed: _loadOrders,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AdminTheme.pine700,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                ),
                child: const Text('Search'),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Type Filter and Status Filter
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Filter Type:',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: AdminTheme.textSecondary)),
              _typeFilterChip('All Types', ''),
              _typeFilterChip('Product Orders', 'product_order'),
              _typeFilterChip('Service Bookings', 'service_booking'),
              _typeFilterChip('Hybrid', 'hybrid'),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              _filterChip('All Statuses', ''),
              _filterChip('Pending', 'pending'),
              _filterChip('Confirmed', 'confirmed'),
              _filterChip('Completed', 'completed'),
              _filterChip('Cancelled', 'cancelled'),
              _filterChip('Disputed', 'disputed'),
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
                    : _filteredOrders.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 48),
                            child: EmptyStateView(
                              title: 'No orders found',
                              message:
                                  'Placed orders and service bookings will appear here in real time.',
                              icon: Icons.shopping_bag_outlined,
                            ),
                          )
                        : SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: DataTable(
                              headingRowColor: WidgetStateProperty.all(
                                  AdminTheme.surfaceAlt),
                              columns: const [
                                DataColumn(
                                    label: Text('Order ID',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Type',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Customer',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Vendor',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Total (₹)',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Commission (₹)',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Status',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Created At',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                                DataColumn(
                                    label: Text('Actions',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold))),
                              ],
                              rows: _filteredOrders.map((order) {
                                return DataRow(
                                  cells: [
                                    DataCell(Text(
                                        order.id.length >= 8
                                            ? '#${order.id.substring(0, 8)}'
                                            : order.id,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600))),
                                    DataCell(AdminBadge(
                                      label:
                                          order.orderType == 'service_booking'
                                              ? 'SERVICE'
                                              : (order.orderType == 'hybrid'
                                                  ? 'HYBRID'
                                                  : 'PRODUCT'),
                                      status:
                                          order.orderType == 'service_booking'
                                              ? 'info'
                                              : 'neutral',
                                      color:
                                          order.orderType == 'service_booking'
                                              ? AdminTheme.purple
                                              : (order.orderType == 'hybrid'
                                                  ? AdminTheme.teal
                                                  : AdminTheme.info),
                                      backgroundColor:
                                          order.orderType == 'service_booking'
                                              ? AdminTheme.purpleBg
                                              : (order.orderType == 'hybrid'
                                                  ? AdminTheme.tealBg
                                                  : AdminTheme.infoBg),
                                    )),
                                    DataCell(Text(order.customerName ??
                                        order.customerId)),
                                    DataCell(Text(
                                        order.vendorName ?? order.vendorId)),
                                    DataCell(Text(
                                        '₹${order.totalAmount.toStringAsFixed(2)}')),
                                    DataCell(Text(
                                        '₹${order.commissionAmount.toStringAsFixed(2)}')),
                                    DataCell(AdminBadge(
                                        label: order.status.toUpperCase(),
                                        status: order.status)),
                                    DataCell(Text(order.createdAt.length >= 10
                                        ? order.createdAt.substring(0, 10)
                                        : order.createdAt)),
                                    DataCell(
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            icon: const Icon(
                                                Icons.visibility_outlined,
                                                size: 18),
                                            tooltip: 'View Order Details',
                                            color: AdminTheme.info,
                                            onPressed: () => _viewOrder(order),
                                          ),
                                          if (order.status == 'disputed')
                                            IconButton(
                                              icon: const Icon(
                                                  Icons.gavel_outlined,
                                                  size: 18),
                                              tooltip: 'Resolve Dispute',
                                              color: AdminTheme.warning,
                                              onPressed: () =>
                                                  _resolveDispute(order),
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

  List<AdminOrderItem> get _filteredOrders {
    if (_typeFilter.isEmpty) return _orders;
    return _orders.where((o) => o.orderType == _typeFilter).toList();
  }

  Widget _typeFilterChip(String label, String value) {
    final isSelected = _typeFilter == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) {
        setState(() => _typeFilter = value);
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

  Widget _filterChip(String label, String value) {
    final isSelected = _statusFilter == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) {
        setState(() => _statusFilter = value);
        _loadOrders();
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

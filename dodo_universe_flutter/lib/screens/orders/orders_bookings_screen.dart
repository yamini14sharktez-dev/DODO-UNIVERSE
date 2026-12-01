import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/theme/app_theme.dart';
import '../provider/vendor_orders_screen.dart';
import 'order_details_screen.dart';
import 'order_dynamic_tracking_screen.dart';

class OrdersBookingsScreen extends StatefulWidget {
  final int initialPerspective; // 0 = My Orders, 1 = My Service Orders
  const OrdersBookingsScreen({super.key, this.initialPerspective = 0});

  @override
  State<OrdersBookingsScreen> createState() => _OrdersBookingsScreenState();
}

class _OrdersBookingsScreenState extends State<OrdersBookingsScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late TabController _tabController;
  ApiClient get _api => GoAuthService.instance.apiClient;

  int _selectedOrderPerspective = 0; // 0: My Orders, 1: My Service Orders
  List<dynamic> _allOrders = [];
  bool _isLoading = true;
  String? _error;
  String _selectedStatusFilter = 'all';
  Timer? _pollingTimer;

  final List<Map<String, String>> _statusFilters = [
    {'key': 'all', 'label': 'All Orders'},
    {'key': 'pending', 'label': 'Pending Confirmation'},
    {'key': 'confirmed', 'label': 'Confirmed'},
    {'key': 'processing', 'label': 'Processing'},
    {'key': 'ready_for_delivery', 'label': 'Ready for Delivery'},
    {'key': 'out_for_delivery', 'label': 'Out for Delivery'},
    {'key': 'completed', 'label': 'Completed'},
    {'key': 'cancelled', 'label': 'Cancelled'},
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedOrderPerspective = widget.initialPerspective;
    _tabController = TabController(length: 2, vsync: this);
    _loadOrders();
    _startPolling();
  }

  void _startPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted && !_isLoading && _selectedOrderPerspective == 0) {
        _loadOrders(isBackground: true);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadOrders(isBackground: true);
      _startPolling();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _pollingTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadOrders({bool isBackground = false}) async {
    if (!isBackground) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final res = await _api.getCustomerOrders();
      if (mounted) {
        setState(() {
          _allOrders = res is List ? res : [];
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && !isBackground) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  List<dynamic> get _productOrders => _allOrders.where((o) {
        if (o is! Map) return false;
        final type = (o['order_type'] ?? 'product_order').toString();
        return type == 'product_order' || o['booking'] == null;
      }).toList();

  List<dynamic> get _filteredProductOrders {
    final list = _productOrders;
    if (_selectedStatusFilter == 'all') return list;
    return list.where((o) {
      if (o is! Map) return false;
      final st = (o['status'] ?? '').toString().toLowerCase();
      if (_selectedStatusFilter == 'processing') {
        return st == 'processing' || st == 'in_service';
      }
      if (_selectedStatusFilter == 'ready_for_delivery') {
        return st == 'ready_for_delivery';
      }
      if (_selectedStatusFilter == 'out_for_delivery') {
        return st == 'out_for_delivery' || st == 'shipped';
      }
      if (_selectedStatusFilter == 'cancelled') {
        return st == 'cancelled' || st == 'rejected';
      }
      return st == _selectedStatusFilter;
    }).toList();
  }

  List<dynamic> get _serviceBookings => _allOrders.where((o) {
        if (o is! Map) return false;
        final type = (o['order_type'] ?? '').toString();
        return type == 'service_booking' || o['booking'] != null;
      }).toList();

  Future<void> _showStatusHistory(String orderId) async {
    List<dynamic> history = [];
    bool loading = true;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (loading) {
            _api.getOrderHistory(orderId).then((res) {
              if (context.mounted) {
                setDialogState(() {
                  history = res is List ? res : [];
                  loading = false;
                });
              }
            }).catchError((_) {
              if (context.mounted) setDialogState(() => loading = false);
            });
          }

          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.history, color: AppTheme.primaryGreen),
                SizedBox(width: 8),
                Text('Status History Timeline', style: TextStyle(fontSize: 16)),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SizedBox(
                width: double.maxFinite,
                child: loading
                    ? const Center(
                        child: Padding(
                            padding: EdgeInsets.all(24),
                            child: CircularProgressIndicator()))
                    : history.isEmpty
                        ? const Text('No historical transitions recorded.')
                        : ListView.separated(
                            shrinkWrap: true,
                            itemCount: history.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (ctx, i) {
                              final h = history[i] as Map<String, dynamic>;
                              final prev =
                                  h['previous_status']?.toString() ?? 'NEW';
                              final current = h['new_status']?.toString() ?? '';
                              final reason = h['reason']?.toString() ?? 'N/A';
                              final actor =
                                  h['actor_type']?.toString() ?? 'system';
                              final date = (h['created_at']?.toString() ?? '')
                                  .replaceAll('T', ' ');

                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  '${prev.isEmpty ? "NEW" : prev.toUpperCase()} ➔ ${current.toUpperCase()}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12),
                                ),
                                subtitle: Text(
                                    'By: $actor | Reason: $reason\n$date',
                                    style: const TextStyle(fontSize: 11)),
                              );
                            },
                          ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close')),
            ],
          );
        },
      ),
    );
  }

  Future<void> _cancelOrder(String orderId, String currentStatus) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Order'),
        content: const Text('Are you sure you want to cancel this order?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('No')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Yes, Cancel',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await _api.transitionOrderStatus(orderId, {
          'from_status': currentStatus,
          'to_status': 'cancelled',
          'reason': 'Cancelled by customer',
        });
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Order cancelled.')));
          _loadOrders();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Error: $e'), backgroundColor: Colors.red));
        }
      }
    }
  }

  Future<void> _rescheduleAppointment(Map<String, dynamic> booking) async {
    final bookingId = booking['id']?.toString() ?? '';
    final count = (booking['reschedule_count'] as num?)?.toInt() ?? 0;
    if (count >= 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content:
                Text('Maximum 3 reschedules allowed for this appointment.'),
            backgroundColor: Colors.red),
      );
      return;
    }

    DateTime pickedDate = DateTime.now().add(const Duration(days: 2));
    int pickedHour = 11;
    final reasonCtrl = TextEditingController(text: 'Customer schedule change');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Reschedule Appointment'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Reschedule attempt ${count + 1} of 3 maximum:'),
                  const SizedBox(height: 12),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title:
                        const Text('New Date', style: TextStyle(fontSize: 12)),
                    subtitle: Text(
                        '${pickedDate.day}/${pickedDate.month}/${pickedDate.year}',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    trailing: const Icon(Icons.edit_calendar),
                    onTap: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: pickedDate,
                        firstDate: DateTime.now(),
                        lastDate: DateTime.now().add(const Duration(days: 60)),
                      );
                      if (d != null) setDialogState(() => pickedDate = d);
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: pickedHour,
                    decoration: const InputDecoration(
                        labelText: 'New Time Slot',
                        border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem(
                          value: 9, child: Text('09:00 - 11:00 AM')),
                      DropdownMenuItem(
                          value: 11, child: Text('11:00 AM - 01:00 PM')),
                      DropdownMenuItem(
                          value: 14, child: Text('02:00 - 04:00 PM')),
                      DropdownMenuItem(
                          value: 16, child: Text('04:00 - 06:00 PM')),
                    ],
                    onChanged: (val) {
                      if (val != null) setDialogState(() => pickedHour = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: reasonCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Reason for Reschedule',
                        border: OutlineInputBorder()),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm Reschedule',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      try {
        final startAt = DateTime.utc(
            pickedDate.year, pickedDate.month, pickedDate.day, pickedHour, 0);
        final endAt = startAt.add(const Duration(hours: 2));
        final dateStr =
            '${pickedDate.year}-${pickedDate.month.toString().padLeft(2, '0')}-${pickedDate.day.toString().padLeft(2, '0')}';

        await _api.rescheduleBooking(bookingId, {
          'new_date': dateStr,
          'new_start': startAt.toIso8601String(),
          'new_end': endAt.toIso8601String(),
          'timezone': 'Asia/Kolkata',
          'reason': reasonCtrl.text.trim(),
        });

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Appointment successfully rescheduled!')));
          _loadOrders();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Error: $e'), backgroundColor: Colors.red));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: const Text('Orders & Services',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        elevation: 0,
        centerTitle: false,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              if (_selectedOrderPerspective == 0) {
                _loadOrders();
              } else {
                setState(() {});
              }
            },
          ),
          const SizedBox(width: 8),
        ],
        bottom: PreferredSize(
          preferredSize:
              Size.fromHeight(_selectedOrderPerspective == 0 ? 104 : 56),
          child: Column(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<int>(
                    style: SegmentedButton.styleFrom(
                      selectedBackgroundColor:
                          AppTheme.primaryGreen.withValues(alpha: 0.12),
                      selectedForegroundColor: AppTheme.primaryGreen,
                    ),
                    segments: const [
                      ButtonSegment<int>(
                        value: 0,
                        icon: Icon(Icons.shopping_bag_outlined, size: 16),
                        label: Text('My Orders',
                            style: TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 12)),
                      ),
                      ButtonSegment<int>(
                        value: 1,
                        icon: Icon(Icons.storefront_outlined, size: 16),
                        label: Text('My Service Orders',
                            style: TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 12)),
                      ),
                    ],
                    selected: {_selectedOrderPerspective},
                    onSelectionChanged: (val) {
                      setState(() => _selectedOrderPerspective = val.first);
                    },
                  ),
                ),
              ),
              if (_selectedOrderPerspective == 0)
                TabBar(
                  controller: _tabController,
                  labelColor: AppTheme.primaryGreen,
                  indicatorColor: AppTheme.primaryGreen,
                  tabs: [
                    Tab(
                        icon: const Icon(Icons.inventory_2_outlined, size: 18),
                        text: 'Products (${_productOrders.length})'),
                    Tab(
                        icon: const Icon(Icons.event_available_outlined,
                            size: 18),
                        text: 'Appointments (${_serviceBookings.length})'),
                  ],
                ),
            ],
          ),
        ),
      ),
      body: _selectedOrderPerspective == 1
          ? const VendorOrdersScreen(isEmbedded: true)
          : _isLoading
              ? const Center(
                  child:
                      CircularProgressIndicator(color: AppTheme.primaryGreen))
              : _error != null
                  ? Center(
                      child: Text('Error: $_error',
                          style: const TextStyle(color: Colors.red)))
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        _buildProductOrdersList(),
                        _buildServiceBookingsList(),
                      ],
                    ),
    );
  }

  Widget _buildProductOrdersList() {
    return Column(
      children: [
        // Status Filter Chips
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _statusFilters.map((f) {
                final isSelected = _selectedStatusFilter == f['key'];
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: Text(f['label']!),
                    selected: isSelected,
                    selectedColor:
                        AppTheme.primaryGreen.withValues(alpha: 0.15),
                    checkmarkColor: AppTheme.primaryGreen,
                    labelStyle: TextStyle(
                      color: isSelected
                          ? AppTheme.primaryGreen
                          : AppTheme.textPrimary,
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                      fontSize: 12,
                    ),
                    backgroundColor: Colors.grey.shade100,
                    side: BorderSide(
                        color: isSelected
                            ? AppTheme.primaryGreen
                            : Colors.grey.shade300),
                    onSelected: (_) {
                      setState(() => _selectedStatusFilter = f['key']!);
                    },
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        Expanded(
          child: _filteredProductOrders.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.shopping_bag_outlined,
                            size: 54, color: Colors.grey.shade400),
                        const SizedBox(height: 12),
                        Text(
                          _selectedStatusFilter == 'all'
                              ? 'You have not placed any product orders yet.'
                              : 'No orders found matching "${_statusFilters.firstWhere((f) => f['key'] == _selectedStatusFilter)['label']}".',
                          style: const TextStyle(
                              color: AppTheme.textSecondary, fontSize: 14),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : ResponsiveContainer(
                  maxWidth: 1100,
                  padding: const EdgeInsets.all(16),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final isWide = constraints.maxWidth >= 720;
                      if (isWide) {
                        return GridView.builder(
                          itemCount: _filteredProductOrders.length,
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 520,
                            mainAxisExtent: 255,
                            crossAxisSpacing: 14,
                            mainAxisSpacing: 14,
                          ),
                          itemBuilder: (ctx, i) => _buildProductOrderCard(
                              _filteredProductOrders[i]
                                  as Map<String, dynamic>),
                        );
                      }
                      return ListView.separated(
                        itemCount: _filteredProductOrders.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 12),
                        itemBuilder: (ctx, i) => _buildProductOrderCard(
                            _filteredProductOrders[i] as Map<String, dynamic>),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildProductOrderCard(Map<String, dynamic> order) {
    final orderId = order['id']?.toString() ?? '';
    final status = order['status']?.toString() ?? 'pending';
    final total = (order['total_amount'] as num?)?.toDouble() ?? 0.0;
    final vendorName = order['vendor_name']?.toString() ?? 'Vendor';
    final title = order['listing_title']?.toString() ?? 'Product Item';
    final date = (order['created_at']?.toString() ?? '')
        .replaceAll('T', ' ')
        .split('.')
        .first;
    final qty = (order['quantity'] as num?)?.toDouble() ?? 1.0;
    final unit = order['pricing_unit']?.toString() ?? 'piece';

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: Colors.grey.shade300),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => OrderDetailScreen(
                initialOrder: order,
                onOrderUpdated: _loadOrders,
              ),
            ),
          );
        },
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
                  Text(title,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 15),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.storefront_outlined,
                          size: 14, color: AppTheme.textSecondary),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'Vendor: $vendorName',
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
                    'Qty: ${qty.toInt()} $unit • Date: $date',
                    style: const TextStyle(
                        color: AppTheme.textSecondary, fontSize: 11),
                  ),
                ],
              ),
              Column(
                children: [
                  const Divider(height: 1),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('₹${total.toStringAsFixed(2)}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: AppTheme.primaryGreen)),
                          const Text('PAID via UPI',
                              style: TextStyle(
                                  fontSize: 10,
                                  color: Colors.green,
                                  fontWeight: FontWeight.w600)),
                        ],
                      ),
                      Flexible(
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryGreen,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                elevation: 0,
                              ),
                              icon: const Icon(Icons.alt_route,
                                  size: 14, color: Colors.white),
                              label: const Text('Track Stages',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold)),
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => OrderDynamicTrackingScreen(
                                        order: order),
                                  ),
                                );
                              },
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.history, size: 14),
                              label: const Text('History',
                                  style: TextStyle(fontSize: 11)),
                              style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 6)),
                              onPressed: () => _showStatusHistory(orderId),
                            ),
                            if (status == 'pending' ||
                                status == 'confirmed') ...[
                              TextButton(
                                style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 4)),
                                child: const Text('Cancel',
                                    style: TextStyle(
                                        color: Colors.red, fontSize: 11)),
                                onPressed: () => _cancelOrder(orderId, status),
                              ),
                            ],
                          ],
                        ),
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

  Widget _buildServiceBookingsList() {
    if (_serviceBookings.isEmpty) {
      return const Center(
          child: Text('You have no booked service appointments.'));
    }

    return ResponsiveContainer(
      maxWidth: 1100,
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 720;
          if (isWide) {
            return GridView.builder(
              itemCount: _serviceBookings.length,
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 520,
                mainAxisExtent: 255,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              ),
              itemBuilder: (ctx, i) => _buildServiceBookingCard(
                  _serviceBookings[i] as Map<String, dynamic>),
            );
          }
          return ListView.separated(
            itemCount: _serviceBookings.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (ctx, i) => _buildServiceBookingCard(
                _serviceBookings[i] as Map<String, dynamic>),
          );
        },
      ),
    );
  }

  Widget _buildServiceBookingCard(Map<String, dynamic> order) {
    final orderId = order['id']?.toString() ?? '';
    final status = order['status']?.toString() ?? 'confirmed';
    final total = (order['total_amount'] as num?)?.toDouble() ?? 0.0;
    final vendorName = order['vendor_name']?.toString() ?? 'Provider';
    final title = order['listing_title']?.toString() ?? 'Service Appointment';
    final booking = (order['booking'] is Map)
        ? order['booking'] as Map<String, dynamic>
        : <String, dynamic>{};

    final slotDate = booking['service_date']?.toString() ?? 'Scheduled';
    final startAt = booking['start_at']?.toString() ?? '';
    final endAt = booking['end_at']?.toString() ?? '';
    final rescheduleCount = (booking['reschedule_count'] as num?)?.toInt() ?? 0;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: Colors.grey.shade300),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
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
                        'Appointment #${orderId.length >= 8 ? orderId.substring(0, 8) : orderId}',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 13)),
                    _statusBadge(status),
                  ],
                ),
                const SizedBox(height: 8),
                Text(title,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 15),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                Text('Provider: $vendorName',
                    style: const TextStyle(
                        color: AppTheme.textSecondary, fontSize: 12),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreenLight,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.event,
                          color: AppTheme.primaryGreen, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Slot: $slotDate (${startAt.length >= 16 ? startAt.substring(11, 16) : ""} - ${endAt.length >= 16 ? endAt.substring(11, 16) : ""})',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                              color: AppTheme.primaryGreenDark),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (rescheduleCount > 0)
                        Text(' ($rescheduleCount/3)',
                            style: TextStyle(
                                fontSize: 10, color: Colors.orange.shade800)),
                    ],
                  ),
                ),
              ],
            ),
            Column(
              children: [
                const Divider(height: 1),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Total: ₹${total.toStringAsFixed(2)}',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: AppTheme.primaryGreen)),
                    Flexible(
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryGreen,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                            ),
                            icon: const Icon(Icons.alt_route,
                                size: 14, color: Colors.white),
                            label: const Text('Track Stages',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold)),
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      OrderDynamicTrackingScreen(order: order),
                                ),
                              );
                            },
                          ),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.history, size: 14),
                            label: const Text('History',
                                style: TextStyle(fontSize: 12)),
                            onPressed: () => _showStatusHistory(orderId),
                          ),
                          if (booking.isNotEmpty &&
                              (status == 'confirmed' ||
                                  status == 'rescheduled')) ...[
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryGreen,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                              ),
                              onPressed: () => _rescheduleAppointment(booking),
                              child: const Text('Reschedule',
                                  style: TextStyle(
                                      color: Colors.white, fontSize: 11)),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusBadge(String status) {
    Color bg = Colors.grey.shade200;
    Color fg = Colors.grey.shade800;

    switch (status.toLowerCase()) {
      case 'confirmed':
        bg = Colors.green.shade100;
        fg = Colors.green.shade800;
        break;
      case 'in_service':
      case 'shipped':
        bg = Colors.blue.shade100;
        fg = Colors.blue.shade800;
        break;
      case 'completed':
        bg = Colors.teal.shade100;
        fg = Colors.teal.shade800;
        break;
      case 'rescheduled':
        bg = Colors.orange.shade100;
        fg = Colors.orange.shade800;
        break;
      case 'cancelled':
        bg = Colors.red.shade100;
        fg = Colors.red.shade800;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(status.toUpperCase(),
          style:
              TextStyle(color: fg, fontSize: 10, fontWeight: FontWeight.bold)),
    );
  }
}

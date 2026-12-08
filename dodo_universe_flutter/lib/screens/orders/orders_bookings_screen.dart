import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/category_visuals.dart';
import '../provider/vendor_orders_screen.dart';
import 'order_details_screen.dart';
import 'order_dynamic_tracking_screen.dart';
import 'order_view_helpers.dart';

class OrdersBookingsScreen extends StatefulWidget {
  final int initialPerspective; // 0 = My Orders, 1 = My Service Orders
  final bool isTabActive;
  const OrdersBookingsScreen({
    super.key,
    this.initialPerspective = 0,
    this.isTabActive = true,
  });

  @override
  State<OrdersBookingsScreen> createState() => _OrdersBookingsScreenState();
}

class _OrdersBookingsScreenState extends State<OrdersBookingsScreen>
    with
        SingleTickerProviderStateMixin,
        AutoRefreshMixin<OrdersBookingsScreen> {
  late TabController _tabController;
  ApiClient get _api => GoAuthService.instance.apiClient;

  int _selectedOrderPerspective = 0; // 0: Customer My Orders, 1: Vendor Orders
  List<dynamic> _allOrders = [];
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  String? _error;
  String _selectedStatusFilter = 'all';
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  Set<SyncTopic> get syncTopics => const {SyncTopic.orders};

  @override
  Duration? get autoRefreshInterval => const Duration(seconds: 15);

  @override
  bool get initialTabVisible => widget.isTabActive;

  @override
  Future<void> onAutoRefresh({required bool silent}) async {
    if (_selectedOrderPerspective == 0) {
      await _loadOrders(isBackground: true);
    }
  }

  static const List<Map<String, String>> _productFilters = [
    {'key': 'all', 'label': 'All Orders'},
    {'key': 'pending', 'label': 'Pending Confirmation'},
    {'key': 'confirmed', 'label': 'Confirmed'},
    {'key': 'processing', 'label': 'Processing'},
    {'key': 'ready_for_delivery', 'label': 'Ready for Delivery'},
    {'key': 'out_for_delivery', 'label': 'Out for Delivery'},
    {'key': 'completed', 'label': 'Completed'},
    {'key': 'cancelled', 'label': 'Cancelled / Declined'},
  ];

  static const List<Map<String, String>> _bookingFilters = [
    {'key': 'all', 'label': 'All Bookings'},
    {'key': 'pending', 'label': 'Requested'},
    {'key': 'confirmed', 'label': 'Confirmed'},
    {'key': 'rescheduled', 'label': 'Rescheduled'},
    {'key': 'processing', 'label': 'In Service'},
    {'key': 'completed', 'label': 'Completed'},
    {'key': 'cancelled', 'label': 'Cancelled / Declined'},
    {'key': 'no_show', 'label': 'No Show'},
  ];

  @override
  void initState() {
    super.initState();
    _selectedOrderPerspective = widget.initialPerspective;
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging && mounted) {
        setState(() {
          _selectedStatusFilter = 'all';
        });
      }
    });
    _loadOrders();
  }

  @override
  void didUpdateWidget(covariant OrdersBookingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isTabActive != oldWidget.isTabActive) {
      setTabVisible(widget.isTabActive);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadOrders({bool isBackground = false}) async {
    final silent = isBackground || _hasLoadedOnce;
    if (!silent) {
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

  List<Map<String, dynamic>> get _productOrders => _allOrders
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((o) {
        final type = (o['order_type'] ?? 'product_order').toString();
        return type != 'service_booking' && o['booking'] == null;
      }).toList();

  List<Map<String, dynamic>> get _serviceBookings => _allOrders
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((o) {
        final type = (o['order_type'] ?? '').toString();
        return type == 'service_booking' || o['booking'] != null;
      }).toList();

  bool _matchesFilterAndSearch(
    Map<String, dynamic> order, {
    required bool isBooking,
  }) {
    final booking = asJsonMap(order['booking']);
    final orderStatus = (order['status'] ?? '').toString().toLowerCase();
    final bookingStatus =
        (booking['booking_status'] ?? '').toString().toLowerCase();
    final effectiveStatus = isBooking
        ? ((orderStatus == 'rejected' || orderStatus == 'cancelled')
            ? orderStatus
            : (bookingStatus.isNotEmpty ? bookingStatus : orderStatus))
        : orderStatus;

    if (_selectedStatusFilter != 'all') {
      switch (_selectedStatusFilter) {
        case 'pending':
          if (effectiveStatus != 'pending' && effectiveStatus != 'requested') {
            return false;
          }
          break;
        case 'processing':
          if (effectiveStatus != 'processing' &&
              effectiveStatus != 'in_service') {
            return false;
          }
          break;
        case 'out_for_delivery':
          if (effectiveStatus != 'out_for_delivery' &&
              effectiveStatus != 'shipped') {
            return false;
          }
          break;
        case 'cancelled':
          if (effectiveStatus != 'cancelled' && effectiveStatus != 'rejected') {
            return false;
          }
          break;
        default:
          if (effectiveStatus != _selectedStatusFilter) return false;
      }
    }

    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return true;

    final id = (order['id']?.toString() ?? '').toLowerCase();
    final shortRef = id.length >= 8 ? id.substring(0, 8) : id;
    final vendor = extractVendorBusinessName(order).toLowerCase();
    final title = (order['listing_title']?.toString() ?? '').toLowerCase();
    final items = extractOrderItems(order);
    final anyItemMatch = items.any((it) => it.title.toLowerCase().contains(q));

    return id.contains(q) ||
        shortRef.contains(q) ||
        vendor.contains(q) ||
        title.contains(q) ||
        anyItemMatch;
  }

  List<Map<String, dynamic>> get _filteredProductOrders => _productOrders
      .where((o) => _matchesFilterAndSearch(o, isBooking: false))
      .toList();

  List<Map<String, dynamic>> get _filteredServiceBookings => _serviceBookings
      .where((o) => _matchesFilterAndSearch(o, isBooking: true))
      .toList();

  Future<void> _showFiltersSheet({required bool isBooking}) async {
    final filters = isBooking ? _bookingFilters : _productFilters;
    final isWide = MediaQuery.sizeOf(context).width >= 600;

    Widget buildBody(BuildContext ctx) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tune_rounded,
                  size: 18, color: AppTheme.primaryGreen),
              const SizedBox(width: 8),
              Text(
                isBooking ? 'Filter Service Bookings' : 'Filter Product Orders',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
              const Spacer(),
              if (_selectedStatusFilter != 'all')
                TextButton(
                  onPressed: () {
                    setState(() => _selectedStatusFilter = 'all');
                    Navigator.pop(ctx);
                  },
                  child: const Text('Reset'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: filters.map((f) {
              final selected = _selectedStatusFilter == f['key'];
              return ChoiceChip(
                label: Text(f['label']!),
                selected: selected,
                selectedColor: AppTheme.primaryGreenLight,
                labelStyle: TextStyle(
                  color: selected
                      ? AppTheme.primaryGreenDark
                      : AppTheme.textPrimary,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  fontSize: 13,
                ),
                side: BorderSide(
                  color:
                      selected ? AppTheme.primaryGreen : AppTheme.borderSubtle,
                ),
                backgroundColor: AppTheme.surfaceWhite,
                onSelected: (_) {
                  setState(() => _selectedStatusFilter = f['key']!);
                  Navigator.pop(ctx);
                },
              );
            }).toList(),
          ),
        ],
      );
    }

    if (isWide) {
      await showDialog(
        context: context,
        builder: (ctx) => Dialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: buildBody(ctx),
            ),
          ),
        ),
      );
    } else {
      await showModalBottomSheet(
        context: context,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
            child: buildBody(ctx),
          ),
        ),
      );
    }
  }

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
                          child: CircularProgressIndicator(),
                        ),
                      )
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
                                  .replaceAll('T', ' ')
                                  .split('.')
                                  .first;

                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  '${prev.isEmpty ? "NEW" : prev.toUpperCase()} ➔ ${current.toUpperCase()}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                  ),
                                ),
                                subtitle: Text(
                                  'By: $actor | Reason: $reason\n$date',
                                  style: const TextStyle(fontSize: 11),
                                ),
                              );
                            },
                          ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _cancelOrder(
    String orderId,
    String currentStatus, {
    String? bookingId,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(bookingId != null ? 'Cancel Booking' : 'Cancel Order'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Text(bookingId != null
              ? 'Are you sure you want to cancel this service booking?'
              : 'Are you sure you want to cancel this order?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('No'),
          ),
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
          if (bookingId != null && bookingId.isNotEmpty)
            'booking_id': bookingId,
          'from_status': currentStatus,
          'to_status': 'cancelled',
          'reason': 'Cancelled by customer',
        });
        DataSyncService.instance.invalidate(const [
          SyncTopic.orders,
          SyncTopic.orderDetail,
          SyncTopic.notifications,
          SyncTopic.vendorOrders,
        ]);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(bookingId != null
                  ? 'Booking cancelled.'
                  : 'Order cancelled.'),
            ),
          );
          _loadOrders();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
          );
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
          content: Text('Maximum 3 reschedules allowed for this appointment.'),
          backgroundColor: Colors.red,
        ),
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
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    trailing: const Icon(Icons.edit_calendar),
                    onTap: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: pickedDate,
                        firstDate: DateTime.now(),
                        lastDate: DateTime.now().add(const Duration(days: 90)),
                      );
                      if (d != null) setDialogState(() => pickedDate = d);
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: pickedHour,
                    decoration: const InputDecoration(
                        labelText: 'Start Hour', isDense: true),
                    items: List.generate(11, (i) => 8 + i)
                        .map((h) => DropdownMenuItem(
                              value: h,
                              child: Text('${h.toString().padLeft(2, '0')}:00'),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDialogState(() => pickedHour = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: reasonCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Reason for Reschedule', isDense: true),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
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
        DataSyncService.instance.invalidate(const [
          SyncTopic.orders,
          SyncTopic.orderDetail,
          SyncTopic.notifications,
          SyncTopic.vendorOrders,
        ]);

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Appointment successfully rescheduled!')),
          );
          _loadOrders();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  void _copyOrderRef(String orderId) {
    if (orderId.isEmpty) return;
    Clipboard.setData(ClipboardData(text: orderId));
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Order reference copied'),
        backgroundColor: AppTheme.primaryGreen,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _openDetails(Map<String, dynamic> order) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OrderDetailScreen(
          initialOrder: order,
          onOrderUpdated: _loadOrders,
        ),
      ),
    );
  }

  void _openTracking(Map<String, dynamic> order) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OrderDynamicTrackingScreen(order: order),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: const Text(
          'Orders & Services',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        elevation: 0,
        centerTitle: false,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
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
                        label: Text(
                          'My Orders',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 12),
                        ),
                      ),
                      ButtonSegment<int>(
                        value: 1,
                        icon: Icon(Icons.storefront_outlined, size: 16),
                        label: Text(
                          'My Service Orders',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 12),
                        ),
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
                      text: 'Products (${_productOrders.length})',
                    ),
                    Tab(
                      icon:
                          const Icon(Icons.event_available_outlined, size: 18),
                      text: 'Service Bookings (${_serviceBookings.length})',
                    ),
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
                      CircularProgressIndicator(color: AppTheme.primaryGreen),
                )
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Error: $_error',
                              style: const TextStyle(color: Colors.red),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            ElevatedButton(
                              onPressed: _loadOrders,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        _buildOrdersTab(
                          items: _filteredProductOrders,
                          isBooking: false,
                        ),
                        _buildOrdersTab(
                          items: _filteredServiceBookings,
                          isBooking: true,
                        ),
                      ],
                    ),
    );
  }

  Widget _buildSearchAndFiltersBar({required bool isBooking}) {
    final filters = isBooking ? _bookingFilters : _productFilters;
    final activeFilterLabel = _selectedStatusFilter == 'all'
        ? null
        : filters.firstWhere(
            (f) => f['key'] == _selectedStatusFilter,
            orElse: () => {'label': _selectedStatusFilter},
          )['label'];

    return Container(
      color: AppTheme.surfaceWhite,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 42,
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (v) => setState(() => _searchQuery = v),
                        decoration: InputDecoration(
                          hintText: isBooking
                              ? 'Search service, business, or REF...'
                              : 'Search product, business, or REF...',
                          hintStyle: const TextStyle(
                              fontSize: 13, color: AppTheme.textMuted),
                          prefixIcon: const Icon(Icons.search,
                              size: 19, color: AppTheme.textSecondary),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close, size: 17),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                )
                              : null,
                          filled: true,
                          fillColor: AppTheme.backgroundLight,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 0),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide:
                                const BorderSide(color: AppTheme.borderSubtle),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide:
                                const BorderSide(color: AppTheme.borderSubtle),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide:
                                const BorderSide(color: AppTheme.primaryGreen),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: () => _showFiltersSheet(isBooking: isBooking),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _selectedStatusFilter == 'all'
                          ? AppTheme.textPrimary
                          : AppTheme.primaryGreenDark,
                      backgroundColor: _selectedStatusFilter == 'all'
                          ? AppTheme.surfaceWhite
                          : AppTheme.primaryGreenLight,
                      side: BorderSide(
                        color: _selectedStatusFilter == 'all'
                            ? AppTheme.borderSubtle
                            : AppTheme.primaryGreen,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                    ),
                    icon: const Icon(Icons.tune_rounded, size: 17),
                    label: Text(
                      activeFilterLabel ?? 'Filters',
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOrdersTab({
    required List<Map<String, dynamic>> items,
    required bool isBooking,
  }) {
    return Column(
      children: [
        _buildSearchAndFiltersBar(isBooking: isBooking),
        const Divider(height: 1, color: AppTheme.borderSubtle),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          isBooking
                              ? Icons.event_note_outlined
                              : Icons.shopping_bag_outlined,
                          size: 52,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          isBooking
                              ? (_selectedStatusFilter == 'all' &&
                                      _searchQuery.trim().isEmpty
                                  ? 'You have no service bookings yet.'
                                  : 'No service bookings match your current filter.')
                              : (_selectedStatusFilter == 'all' &&
                                      _searchQuery.trim().isEmpty
                                  ? 'You have not placed any product orders yet.'
                                  : 'No product orders match your current filter.'),
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 14,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  color: AppTheme.primaryGreen,
                  onRefresh: _loadOrders,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    child: ResponsiveContainer(
                      maxWidth: 1120,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final isWide = constraints.maxWidth >= 720;
                          if (!isWide) {
                            return Column(
                              children: [
                                for (int i = 0; i < items.length; i++) ...[
                                  if (i > 0) const SizedBox(height: 12),
                                  _buildUnifiedCard(items[i],
                                      isBooking: isBooking),
                                ],
                              ],
                            );
                          }

                          final rows = <Widget>[];
                          for (int i = 0; i < items.length; i += 2) {
                            final first = items[i];
                            final second =
                                (i + 1 < items.length) ? items[i + 1] : null;
                            rows.add(
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: _buildUnifiedCard(first,
                                        isBooking: isBooking),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: second != null
                                        ? _buildUnifiedCard(second,
                                            isBooking: isBooking)
                                        : const SizedBox.shrink(),
                                  ),
                                ],
                              ),
                            );
                            if (i + 2 < items.length) {
                              rows.add(const SizedBox(height: 14));
                            }
                          }
                          return Column(children: rows);
                        },
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildUnifiedCard(
    Map<String, dynamic> order, {
    required bool isBooking,
  }) {
    final orderId = order['id']?.toString() ?? '';
    final shortRef =
        orderId.length >= 8 ? orderId.substring(0, 8).toUpperCase() : orderId;
    final booking = asJsonMap(order['booking']);
    final orderStatus =
        (order['status']?.toString() ?? 'pending').toLowerCase();
    final bookingStatus =
        (booking['booking_status']?.toString() ?? '').toLowerCase();
    final effectiveStatus = isBooking
        ? ((orderStatus == 'rejected' || orderStatus == 'cancelled')
            ? orderStatus
            : (bookingStatus.isNotEmpty ? bookingStatus : orderStatus))
        : orderStatus;

    final visuals = orderStatusVisuals(effectiveStatus);
    final businessName = extractVendorBusinessName(order);
    final total = (order['total_amount'] as num?)?.toDouble() ?? 0.0;
    final payment = extractOrderPaymentInfo(order);
    final items = extractOrderItems(order);
    final primary = items.first;
    final extraCount = items.length > 1 ? items.length - 1 : 0;
    final placedDate = formatOrderDateShort(order['created_at']?.toString());
    final rescheduleCount = (booking['reschedule_count'] as num?)?.toInt() ?? 0;

    final bookingId = booking['id']?.toString() ?? '';
    final canCancel = orderStatus == 'pending' || orderStatus == 'confirmed';
    final canReschedule = isBooking &&
        booking.isNotEmpty &&
        (bookingStatus == 'requested' || bookingStatus == 'confirmed') &&
        rescheduleCount < 3;

    final thumbItem = <String, dynamic>{
      ...order,
      if (primary.imageUrl != null && primary.imageUrl!.isNotEmpty)
        'images': [primary.imageUrl],
    };

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Status Header Strip
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            decoration: const BoxDecoration(
              color: Color(0xFFFAFAFA),
              borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
              border: Border(
                bottom: BorderSide(color: AppTheme.borderSubtle),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: visuals.bg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    isBooking ? Icons.event_available_rounded : visuals.icon,
                    size: 16,
                    color: visuals.fg,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        formatOrderStatusLabel(effectiveStatus),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: visuals.fg,
                        ),
                      ),
                      if (placedDate.isNotEmpty)
                        Text(
                          'Ordered $placedDate',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () => _copyOrderRef(orderId),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceWhite,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppTheme.borderSubtle),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'REF $shortRef',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 11,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.copy_rounded,
                            size: 12, color: AppTheme.primaryGreen),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 2. Main Item Summary Body (Tapping opens View Details)
          InkWell(
            onTap: () => _openDetails(order),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  CategoryVisuals.buildThumbnail(
                    item: thumbItem,
                    fallbackTitle: primary.title,
                    size: 66,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          extraCount > 0
                              ? '${primary.title} + $extraCount more ${extraCount == 1 ? 'item' : 'items'}'
                              : primary.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          businessName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 12.5,
                            color: AppTheme.primaryGreenDark,
                          ),
                        ),
                        const SizedBox(height: 4),
                        if (isBooking) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryGreenLight,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.schedule_rounded,
                                    size: 13, color: AppTheme.primaryGreenDark),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    formatBookingScheduleText(order),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.primaryGreenDark,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            extractOrderOrBookingAddress(order, booking),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ] else ...[
                          Text(
                            extraCount > 0
                                ? '${items.length} products in this order'
                                : [
                                    'Qty: ${primary.formattedQuantity}',
                                    if (primary.unitPrice != null &&
                                        primary.unitPrice! > 0)
                                      '₹${primary.unitPrice!.toStringAsFixed(2)}${primary.pricingUnit.isNotEmpty ? '/${primary.pricingUnit}' : ''}',
                                  ].join(' • '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '₹${total.toStringAsFixed(2)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: payment.badgeBackground,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${payment.methodLabel} • ${payment.statusLabel}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: payment.badgeForeground,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: AppTheme.textMuted,
                    size: 22,
                  ),
                ],
              ),
            ),
          ),

          // 3. Action Buttons Row
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: _buildActionBox(
                    icon: Icons.visibility_outlined,
                    label: 'View Details',
                    onTap: () => _openDetails(order),
                    isPrimary: true,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildActionBox(
                    icon: Icons.alt_route_rounded,
                    label: 'Track',
                    onTap: () => _openTracking(order),
                  ),
                ),
                const SizedBox(width: 8),
                if (canReschedule)
                  Expanded(
                    child: _buildActionBox(
                      icon: Icons.edit_calendar_outlined,
                      label: 'Reschedule',
                      onTap: () => _rescheduleAppointment(booking),
                    ),
                  )
                else if (canCancel)
                  Expanded(
                    child: _buildActionBox(
                      icon: Icons.close_rounded,
                      label: 'Cancel',
                      isDestructive: true,
                      onTap: () => _cancelOrder(
                        orderId,
                        isBooking && bookingStatus.isNotEmpty
                            ? bookingStatus
                            : orderStatus,
                        bookingId: isBooking && bookingId.isNotEmpty
                            ? bookingId
                            : null,
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: _buildActionBox(
                      icon: Icons.history_rounded,
                      label: 'History',
                      onTap: () => _showStatusHistory(orderId),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionBox({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool isPrimary = false,
    bool isDestructive = false,
  }) {
    final fg = isDestructive
        ? AppTheme.errorRed
        : (isPrimary ? AppTheme.primaryGreenDark : AppTheme.textPrimary);
    final bg = isPrimary ? AppTheme.primaryGreenLight : AppTheme.surfaceWhite;
    final border = isDestructive
        ? AppTheme.errorRed.withValues(alpha: 0.35)
        : (isPrimary
            ? AppTheme.primaryGreen.withValues(alpha: 0.35)
            : AppTheme.borderSubtle);

    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        backgroundColor: bg,
        side: BorderSide(color: border),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        minimumSize: const Size(0, 38),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

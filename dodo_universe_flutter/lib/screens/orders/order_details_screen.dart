import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/category_visuals.dart';
import '../catalog/alternative_vendors_sheet.dart';
import 'order_dynamic_tracking_screen.dart';
import 'order_view_helpers.dart';
import 'widgets/order_component_fulfillment_card.dart';
import 'widgets/order_stack_coordination_card.dart';

class OrderDetailScreen extends StatefulWidget {
  final Map<String, dynamic> initialOrder;
  final VoidCallback? onOrderUpdated;
  final bool openReviewOnLoad;

  const OrderDetailScreen({
    super.key,
    required this.initialOrder,
    this.onOrderUpdated,
    this.openReviewOnLoad = false,
  });

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen>
    with AutoRefreshMixin<OrderDetailScreen> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  late Map<String, dynamic> _order;
  Map<String, dynamic>? _booking;
  List<dynamic> _components = [];
  List<dynamic> _stages = [];
  List<dynamic> _history = [];
  List<Map<String, dynamic>> _linkedStackOrders = [];

  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  String? _error;
  bool _isCancelling = false;

  @override
  Set<SyncTopic> get syncTopics =>
      const {SyncTopic.orders, SyncTopic.orderDetail};

  @override
  Duration? get autoRefreshInterval => const Duration(seconds: 15);

  @override
  Future<void> onAutoRefresh({required bool silent}) async {
    final status = (_order['status'] ?? '').toString().toLowerCase();
    if (status == 'completed' ||
        status == 'cancelled' ||
        status == 'rejected') {
      return;
    }
    await _loadOrderFullDetails(silent: true);
  }

  bool _hasTriggeredInitialReview = false;

  @override
  void initState() {
    super.initState();
    _syncFromInitialOrder();
    _loadOrderFullDetails().then((_) {
      if (mounted && widget.openReviewOnLoad && !_hasTriggeredInitialReview) {
        _hasTriggeredInitialReview = true;
        final oStatus = _order['status']?.toString() ?? '';
        final bStatus = _booking?['booking_status']?.toString() ?? '';
        final phase = classifyOrderActionPhase(
          oStatus,
          rawBookingStatus: bStatus,
          isBooking: _isBooking,
        );
        if (phase == OrderActionPhase.completed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _showReviewDialog();
          });
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant OrderDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialOrder['id'] != oldWidget.initialOrder['id']) {
      _booking = null;
      _components = [];
      _stages = [];
      _history = [];
      _syncFromInitialOrder();
      _loadOrderFullDetails();
    }
  }

  void _syncFromInitialOrder() {
    _order = Map<String, dynamic>.from(widget.initialOrder);
    if (_order['booking'] is Map) {
      _booking = Map<String, dynamic>.from(_order['booking'] as Map);
    }
  }

  Future<void> _loadOrderFullDetails({bool silent = false}) async {
    final orderId = _order['id']?.toString() ?? '';
    if (orderId.isEmpty) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    final shouldSilent = silent || _hasLoadedOnce;
    if (!shouldSilent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final res = await _api.getOrderDetails(orderId);
      if (mounted && res is Map) {
        setState(() {
          if (res['order'] is Map) {
            _order = Map<String, dynamic>.from(res['order'] as Map);
          }
          if (res['booking'] is Map) {
            _booking = Map<String, dynamic>.from(res['booking'] as Map);
          } else if (_order['booking'] is Map) {
            _booking = Map<String, dynamic>.from(_order['booking'] as Map);
          }
          if (res['components'] is List) {
            _components = res['components'] as List;
          }
          if (res['stages'] is List) {
            _stages = res['stages'] as List;
          }
          if (res['history'] is List) {
            _history = res['history'] as List;
          }
          if (res['linked_stack_orders'] is List) {
            _linkedStackOrders = (res['linked_stack_orders'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
          }
          _hasLoadedOnce = true;
          _isLoading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && !shouldSilent) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  bool get _isBooking =>
      _booking != null || _order['order_type']?.toString() == 'service_booking';

  Future<void> _openReplaceVendorForOrder(
      Map<String, dynamic> targetOrder) async {
    final targetOrderId = targetOrder['id']?.toString() ?? '';
    final sourceListingId = targetOrder['listing_id']?.toString() ?? '';
    final title = targetOrder['listing_title']?.toString() ?? 'Order';
    if (targetOrderId.isEmpty || sourceListingId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to find alternative vendors for this order.'),
        ),
      );
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: AlternativeVendorsSheet(
          sourceListingId: sourceListingId,
          listingTitle: title,
          requestedQty: 1,
          pricingUnit: 'unit',
          selectedComponentIds: const [],
          deliveryDistanceKm: 10.0,
          apiClient: _api,
          onSelectVendor: (alt) async {
            final rawListing = alt['listing'];
            final newListingId = (rawListing is Map
                    ? rawListing['id']?.toString()
                    : alt['listing_id']?.toString()) ??
                '';
            if (newListingId.isEmpty) return;
            try {
              final res =
                  await _api.replaceOrderVendor(targetOrderId, newListingId);
              final note =
                  (res is Map ? res['settlement_note'] : null)?.toString() ??
                      'Vendor replaced successfully.';
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(note),
                  backgroundColor: AppTheme.successGreen,
                ),
              );
              DataSyncService.instance.invalidate(const [
                SyncTopic.orders,
                SyncTopic.vendorOrders,
                SyncTopic.notifications,
              ]);
              await _loadOrderFullDetails(silent: true);
            } catch (e) {
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                      'Replace failed: ${e.toString().replaceAll('Exception: ', '')}'),
                  backgroundColor: AppTheme.errorRed,
                ),
              );
            }
          },
        ),
      ),
    );
  }

  Future<void> _handleCancelOrder() async {
    final orderId = _order['id']?.toString() ?? '';
    final currentStatus = _order['status']?.toString() ?? 'pending';
    final bookingStatus = _booking?['booking_status']?.toString() ?? '';
    final bookingId = _booking?['id']?.toString() ?? '';
    final fromStatus =
        _isBooking && bookingStatus.isNotEmpty ? bookingStatus : currentStatus;

    final reasonCtrl = TextEditingController(text: 'Cancelled by customer');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          _isBooking ? 'Cancel Service Booking' : 'Cancel Order',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _isBooking
                    ? 'Are you sure you want to cancel this service booking?'
                    : 'Are you sure you want to cancel this order?',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Reason for cancellation',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_isBooking ? 'Keep Booking' : 'Keep Order'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorRed,
              foregroundColor: AppTheme.white,
              side: const BorderSide(color: AppTheme.errorRed),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Yes, Cancel'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      setState(() => _isCancelling = true);
      try {
        await _api.transitionOrderStatus(orderId, {
          if (_isBooking && bookingId.isNotEmpty) 'booking_id': bookingId,
          'from_status': fromStatus,
          'to_status': 'cancelled',
          'reason': reasonCtrl.text.trim().isNotEmpty
              ? reasonCtrl.text.trim()
              : 'Cancelled by customer',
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
              content: Text(_isBooking
                  ? 'Service booking cancelled.'
                  : 'Order cancelled successfully!'),
              backgroundColor: AppTheme.warningAmber,
            ),
          );
          widget.onOrderUpdated?.call();
          _loadOrderFullDetails();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to cancel: $e'),
              backgroundColor: AppTheme.errorRed,
            ),
          );
        }
      } finally {
        if (mounted) setState(() => _isCancelling = false);
      }
    }
  }

  Future<void> _handleRescheduleBooking() async {
    final booking = _booking;
    if (booking == null) return;
    final bookingId = booking['id']?.toString() ?? '';
    final count = (booking['reschedule_count'] as num?)?.toInt() ?? 0;
    if (bookingId.isEmpty || count >= 3) return;

    DateTime pickedDate = DateTime.now().add(const Duration(days: 2));
    int pickedHour = 11;
    final reasonCtrl = TextEditingController(text: 'Customer schedule change');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Reschedule Appointment'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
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
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm Reschedule'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      try {
        final durHours =
            (((booking['duration_minutes'] as num?)?.toInt() ?? 60) / 60)
                .ceil()
                .clamp(1, 12);
        final startAt = DateTime.utc(
            pickedDate.year, pickedDate.month, pickedDate.day, pickedHour, 0);
        final endAt = startAt.add(Duration(hours: durHours));
        final dateStr =
            '${pickedDate.year}-${pickedDate.month.toString().padLeft(2, '0')}-${pickedDate.day.toString().padLeft(2, '0')}';

        await _api.rescheduleBooking(bookingId, {
          'new_date': dateStr,
          'new_start': startAt.toIso8601String(),
          'new_end': endAt.toIso8601String(),
          'timezone': booking['timezone']?.toString() ?? 'Asia/Kolkata',
          'reason': reasonCtrl.text.trim(),
        });

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Appointment successfully rescheduled!'),
              backgroundColor: AppTheme.primaryGreen,
            ),
          );
          widget.onOrderUpdated?.call();
          _loadOrderFullDetails();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Error: $e'), backgroundColor: AppTheme.errorRed),
          );
        }
      }
    }
  }

  Future<void> _showChangeOrderAddressDialog() async {
    final orderId = _order['id']?.toString() ?? '';
    final snapshot = asJsonMap(_order['configuration_snapshot']);
    final orderDetails = asJsonMap(_order['order_details']);
    final bookingAddr = asJsonMap(_booking?['service_address']);
    final curAddr = bookingAddr.isNotEmpty
        ? bookingAddr
        : (asJsonMap(snapshot['delivery_address']).isNotEmpty
            ? asJsonMap(snapshot['delivery_address'])
            : asJsonMap(orderDetails['delivery_address']));
    final curFullAddr = curAddr['full_address']?.toString() ??
        curAddr['address_line1']?.toString() ??
        '';

    final addrCtrl = TextEditingController(text: curFullAddr);
    final cityCtrl =
        TextEditingController(text: curAddr['city']?.toString() ?? '');
    final postalCtrl =
        TextEditingController(text: curAddr['postal_code']?.toString() ?? '');
    bool isSaving = false;
    String? dialogError;
    List<Map<String, dynamic>> savedAddresses = [];

    try {
      savedAddresses = await _api.getCustomerAddresses();
    } catch (_) {}

    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(_isBooking
              ? 'Change Service Address'
              : 'Change Delivery Address'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 450),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Note: Address can only be modified while pending vendor confirmation. Historical pricing snapshots remain unchanged.',
                    style: TextStyle(fontSize: 12, color: AppTheme.black),
                  ),
                  const SizedBox(height: 12),
                  if (dialogError != null)
                    Container(
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.white,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppTheme.black, width: 1.5),
                      ),
                      child: Text(
                        dialogError!,
                        style: const TextStyle(
                            color: AppTheme.black, fontSize: 12),
                      ),
                    ),
                  if (savedAddresses.isNotEmpty) ...[
                    DropdownButtonFormField<Map<String, dynamic>>(
                      decoration: const InputDecoration(
                        labelText: 'Select from Saved Addresses',
                        isDense: true,
                      ),
                      items: savedAddresses.map((addr) {
                        final label = addr['label'] ?? 'Address';
                        final line1 =
                            addr['full_address'] ?? addr['address_line1'] ?? '';
                        return DropdownMenuItem(
                          value: addr,
                          child: Text('$label: $line1',
                              overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            addrCtrl.text = val['full_address']?.toString() ??
                                val['address_line1']?.toString() ??
                                '';
                            cityCtrl.text = val['city']?.toString() ?? '';
                            postalCtrl.text =
                                val['postal_code']?.toString() ?? '';
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: addrCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                        labelText: 'Full Address / Street *', isDense: true),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: cityCtrl,
                          decoration: const InputDecoration(
                              labelText: 'City', isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: postalCtrl,
                          decoration: const InputDecoration(
                              labelText: 'Postal Code', isDense: true),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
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
              onPressed: isSaving
                  ? null
                  : () async {
                      if (addrCtrl.text.trim().isEmpty) {
                        setDialogState(
                            () => dialogError = 'Address cannot be empty.');
                        return;
                      }
                      setDialogState(() {
                        isSaving = true;
                        dialogError = null;
                      });
                      try {
                        final payload = {
                          'full_address': addrCtrl.text.trim(),
                          'address_line1': addrCtrl.text.trim(),
                          'city': cityCtrl.text.trim(),
                          'postal_code': postalCtrl.text.trim(),
                        };
                        await _api.updateOrderDeliveryAddress(orderId, payload);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Address updated!'),
                              backgroundColor: AppTheme.successGreen,
                            ),
                          );
                          _loadOrderFullDetails();
                          widget.onOrderUpdated?.call();
                        }
                      } catch (e) {
                        setDialogState(() {
                          isSaving = false;
                          dialogError =
                              e.toString().replaceAll('Exception: ', '');
                        });
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Save Address'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showReviewDialog() async {
    int rating = 5;
    final commentCtrl = TextEditingController();
    final messenger = ScaffoldMessenger.of(context);
    final orderId = _order['id']?.toString() ?? '';
    final vendorId = _order['vendor_id']?.toString() ?? '';
    bool submitting = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: AppTheme.surfaceWhite,
          title: const Text('Rate & Review Order',
              style: TextStyle(fontWeight: FontWeight.w800)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(5, (idx) {
                    final star = idx + 1;
                    return IconButton(
                      icon: Icon(
                        star <= rating
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        color: star <= rating
                            ? AppTheme.warningAmber
                            : AppTheme.textMuted,
                        size: 30,
                      ),
                      onPressed: () => setDialogState(() => rating = star),
                    );
                  }),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: commentCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Your Review (Optional)',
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
                      setDialogState(() => submitting = true);
                      try {
                        await _api.submitReview({
                          'order_id': orderId,
                          if (vendorId.isNotEmpty) 'target_id': vendorId,
                          'rating': rating,
                          'comment': commentCtrl.text.trim(),
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('Thank you for your review!'),
                              backgroundColor: AppTheme.primaryGreen,
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() => submitting = false);
                        if (mounted) {
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text('Review failed: $e'),
                              backgroundColor: AppTheme.errorRed,
                            ),
                          );
                        }
                      }
                    },
              child: const Text('Submit Review'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showReportDialog() async {
    final subjectCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final messenger = ScaffoldMessenger.of(context);
    final orderId = _order['id']?.toString() ?? '';
    bool submitting = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: AppTheme.surfaceWhite,
          title: const Text('Report an Issue',
              style: TextStyle(fontWeight: FontWeight.w800)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: subjectCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Subject *',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Description *',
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
                      if (subjectCtrl.text.trim().isEmpty ||
                          descCtrl.text.trim().isEmpty) {
                        return;
                      }
                      setDialogState(() => submitting = true);
                      try {
                        await _api.submitReport({
                          if (orderId.isNotEmpty) 'order_id': orderId,
                          'subject': subjectCtrl.text.trim(),
                          'description': descCtrl.text.trim(),
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('Issue report submitted'),
                              backgroundColor: AppTheme.primaryGreen,
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() => submitting = false);
                        if (mounted) {
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text('Report failed: $e'),
                              backgroundColor: AppTheme.errorRed,
                            ),
                          );
                        }
                      }
                    },
              child: const Text('Submit Report'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final orderId = _order['id']?.toString() ?? '';
    final displayId =
        orderId.length >= 8 ? orderId.substring(0, 8).toUpperCase() : orderId;
    final orderStatus =
        (_order['status']?.toString() ?? 'pending').toLowerCase();
    final bookingStatus =
        (_booking?['booking_status']?.toString() ?? '').toLowerCase();
    final effectiveStatus = _isBooking
        ? ((orderStatus == 'rejected' || orderStatus == 'cancelled')
            ? orderStatus
            : (bookingStatus.isNotEmpty ? bookingStatus : orderStatus))
        : orderStatus;

    final businessName = extractVendorBusinessName(_order);
    final vendorPhone = _order['vendor_phone']?.toString() ?? '';
    final customerName = _order['customer_name']?.toString() ?? '';
    final customerPhone = _order['customer_phone']?.toString() ?? '';
    final placedDate = formatOrderDateShort(_order['created_at']?.toString());

    final orderDetails = asJsonMap(_order['order_details']);
    final snapshot = asJsonMap(_order['configuration_snapshot']);
    final customerNotes = (_booking?['special_instructions']
                ?.toString()
                .trim()
                .isNotEmpty ??
            false)
        ? _booking!['special_instructions'].toString().trim()
        : (orderDetails['special_instructions']?.toString().trim().isNotEmpty ??
                false)
            ? orderDetails['special_instructions'].toString().trim()
            : (orderDetails['customer_notes']?.toString().trim().isNotEmpty ??
                    false)
                ? orderDetails['customer_notes'].toString().trim()
                : (snapshot['customer_notes']?.toString().trim() ?? '');

    final addressText = extractOrderOrBookingAddress(_order, _booking);
    final items = extractOrderItems(_order);
    final breakdown = extractReliableBreakdown(_order, items);
    final payment = extractOrderPaymentInfo(_order);

    final phase = classifyOrderActionPhase(
      orderStatus,
      rawBookingStatus: bookingStatus,
      isBooking: _isBooking,
    );
    final canCancel = canCustomerCancelOrder(phase);
    final canTrack = canCustomerTrackOrder(phase);
    final rescheduleCount =
        (_booking?['reschedule_count'] as num?)?.toInt() ?? 0;
    final canReschedule = _isBooking &&
        _booking != null &&
        (bookingStatus == 'requested' ||
            bookingStatus == 'confirmed' ||
            bookingStatus == 'rescheduled') &&
        phase != OrderActionPhase.cancelledOrRejected &&
        phase != OrderActionPhase.completed &&
        phase != OrderActionPhase.inProgress &&
        rescheduleCount < 3;

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: Text(
          _isBooking
              ? 'Booking Details #$displayId'
              : 'Order Details #$displayId',
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.primaryGreen),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              child: ResponsiveContainer(
                maxWidth: 900,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_error != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.errorBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.errorBorder),
                        ),
                        child: Text(
                          'Could not refresh latest details: $_error',
                          style: const TextStyle(
                              color: AppTheme.errorRed, fontSize: 12),
                        ),
                      ),
                    _buildStatusBanner(
                      effectiveStatus,
                      orderId,
                      displayId,
                      placedDate,
                    ),
                    if (effectiveStatus.toLowerCase() == 'rejected' ||
                        effectiveStatus.toLowerCase() == 'expired') ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.warningBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.warningBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'Vendor did not accept this order',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'You can switch to another nearby approved vendor without re-creating your order.',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 10),
                            ElevatedButton.icon(
                              onPressed: () =>
                                  _openReplaceVendorForOrder(_order),
                              icon: const Icon(Icons.swap_horiz_rounded,
                                  size: 18),
                              label: const Text('Replace Vendor'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.textPrimary,
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    OrderStackCoordinationCard(
                      order: _order,
                      linkedStackOrders: _linkedStackOrders,
                      onReplaceVendor: _openReplaceVendorForOrder,
                    ),
                    if (_linkedStackOrders.isNotEmpty ||
                        (_order['stack_role']?.toString() ?? '') ==
                            'addon_partner')
                      const SizedBox(height: 14),
                    if (_isBooking) ...[
                      _buildBookingScheduleCard(canReschedule),
                      const SizedBox(height: 14),
                    ],
                    _buildItemsCard(items, orderDetails),
                    const SizedBox(height: 14),
                    if (_components.isNotEmpty) ...[
                      _buildComponentsCard(),
                      const SizedBox(height: 14),
                    ],
                    _buildVendorInfoCard(businessName, vendorPhone),
                    const SizedBox(height: 14),
                    _buildAddressAndNotesCard(
                      addressText,
                      customerNotes,
                      customerName,
                      customerPhone,
                      allowEditAddress: orderStatus == 'pending',
                    ),
                    const SizedBox(height: 14),
                    _buildPriceAndPaymentCard(breakdown, payment),
                    const SizedBox(height: 14),
                    _buildTimelineCard(),
                    if (phase == OrderActionPhase.completed) ...[
                      const SizedBox(height: 14),
                      _buildCompletedActionsCard(),
                    ],
                    const SizedBox(height: 16),
                    _buildBottomActions(
                      phase: phase,
                      canTrack: canTrack,
                      canCancel: canCancel,
                      canReschedule: canReschedule,
                    ),
                    const SizedBox(height: 28),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildSectionCard({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: child,
    );
  }

  Widget _buildStatusBanner(
    String effectiveStatus,
    String fullOrderId,
    String displayId,
    String placedDate,
  ) {
    final visuals = orderStatusVisuals(effectiveStatus);
    String? reasonText;
    if (effectiveStatus == 'rejected' ||
        effectiveStatus == 'cancelled' ||
        effectiveStatus == 'declined') {
      final entry = _history.lastWhere(
        (h) =>
            h is Map &&
            (h['new_status'] == 'rejected' ||
                h['new_status'] == 'cancelled' ||
                h['new_status'] == 'declined'),
        orElse: () => null,
      );
      if (entry is Map &&
          (entry['reason']?.toString().trim().isNotEmpty ?? false)) {
        reasonText = entry['reason'].toString().trim();
      } else {
        for (final key in const [
          'cancellation_reason',
          'rejection_reason',
          'reason',
        ]) {
          final candidate = _order[key]?.toString().trim() ?? '';
          if (candidate.isNotEmpty) {
            reasonText = candidate;
            break;
          }
        }
      }
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: visuals.bg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(visuals.icon, size: 22, color: visuals.fg),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatOrderStatusLabel(effectiveStatus),
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: visuals.fg,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_isBooking ? "Booking Ref" : "Order Ref"}: #$displayId${placedDate.isNotEmpty ? " • $placedDate" : ""}',
                      style: const TextStyle(
                          fontSize: 12.5, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Copy full reference',
                icon: const Icon(Icons.copy_rounded,
                    size: 18, color: AppTheme.primaryGreen),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: fullOrderId));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Reference copied'),
                      backgroundColor: AppTheme.primaryGreen,
                    ),
                  );
                },
              ),
            ],
          ),
          if (reasonText != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: visuals.bg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Reason: $reasonText',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: visuals.fg,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBookingScheduleCard(bool canReschedule) {
    final tz = (_booking?['timezone']?.toString().trim().isNotEmpty ?? false)
        ? _booking!['timezone'].toString().trim()
        : 'Asia/Kolkata';
    final reschedCount = (_booking?['reschedule_count'] as num?)?.toInt() ?? 0;

    return _buildSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.event_available_rounded,
                  size: 19, color: AppTheme.primaryGreen),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Scheduled Appointment',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
              if (canReschedule)
                TextButton.icon(
                  onPressed: _handleRescheduleBooking,
                  icon: const Icon(Icons.edit_calendar_outlined, size: 16),
                  label: const Text('Reschedule'),
                ),
            ],
          ),
          const Divider(height: 18, color: AppTheme.borderSubtle),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.primaryGreenLight,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formatBookingScheduleText(_order),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: AppTheme.primaryGreenDark,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Timezone: $tz${reschedCount > 0 ? " • Rescheduled $reschedCount of 3 times" : ""}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.primaryGreenDark,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildItemsCard(
    List<OrderItemView> items,
    Map<String, dynamic> orderDetails,
  ) {
    final categoryName =
        orderDetails['category_name']?.toString().trim().isNotEmpty == true
            ? orderDetails['category_name'].toString().trim()
            : (_order['category_name']?.toString().trim() ?? '');

    return _buildSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _isBooking
                    ? Icons.handyman_outlined
                    : Icons.inventory_2_outlined,
                size: 19,
                color: AppTheme.primaryGreen,
              ),
              const SizedBox(width: 8),
              Text(
                _isBooking
                    ? 'Service Details'
                    : (items.length > 1
                        ? 'Items Ordered (${items.length})'
                        : 'Item Ordered'),
                style:
                    const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
            ],
          ),
          if (categoryName.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Category: $categoryName',
              style:
                  const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
          ],
          const Divider(height: 18, color: AppTheme.borderSubtle),
          for (int i = 0; i < items.length; i++) ...[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Divider(height: 1, color: AppTheme.borderSubtle),
              ),
            _buildSingleItemRow(items[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildSingleItemRow(OrderItemView item) {
    final thumbItem = <String, dynamic>{
      if (item.imageUrl != null && item.imageUrl!.isNotEmpty)
        'images': [item.imageUrl],
    };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CategoryVisuals.buildThumbnail(
          item: thumbItem,
          fallbackTitle: item.title,
          size: 62,
          borderRadius: BorderRadius.circular(10),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.title,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14.5,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              if (!_isBooking)
                Text(
                  [
                    'Qty: ${item.formattedQuantity}',
                    if (item.unitPrice != null && item.unitPrice! > 0)
                      'Unit Price: ₹${item.unitPrice!.toStringAsFixed(2)}',
                  ].join(' • '),
                  style: const TextStyle(
                      fontSize: 12.5, color: AppTheme.textSecondary),
                )
              else if (item.unitPrice != null && item.unitPrice! > 0)
                Text(
                  'Rate: ₹${item.unitPrice!.toStringAsFixed(2)}${item.pricingUnit.isNotEmpty ? '/${item.pricingUnit}' : ''}',
                  style: const TextStyle(
                      fontSize: 12.5, color: AppTheme.textSecondary),
                ),
              if (item.regularPrice != null &&
                  item.unitPrice != null &&
                  item.regularPrice! > item.unitPrice!)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    'Regular Unit Price: ₹${item.regularPrice!.toStringAsFixed(2)}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textMuted,
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (item.baseSubtotal != null && item.baseSubtotal! > 0)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Text(
              '₹${item.baseSubtotal!.toStringAsFixed(2)}',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildComponentsCard() {
    final orderId = _order['id']?.toString() ?? '';
    return _buildSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.tune_rounded, size: 19, color: AppTheme.primaryGreen),
              SizedBox(width: 8),
              Text(
                'Service Components & Arrangements',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
            ],
          ),
          const Divider(height: 18, color: AppTheme.borderSubtle),
          OrderComponentFulfillmentSection(
            orderId: orderId,
            components: _components,
            isVendorView: false,
          ),
        ],
      ),
    );
  }

  Widget _buildVendorInfoCard(String businessName, String vendorPhone) {
    return _buildSectionCard(
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.primaryGreenLight,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.storefront_rounded,
                color: AppTheme.primaryGreenDark, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _isBooking ? 'Service Business' : 'Fulfilling Business',
                  style: const TextStyle(
                      fontSize: 11.5, color: AppTheme.textMuted),
                ),
                Text(
                  businessName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                    color: AppTheme.primaryGreenDark,
                  ),
                ),
                if (vendorPhone.isNotEmpty)
                  Text(
                    'Phone: $vendorPhone',
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAddressAndNotesCard(
    String address,
    String notes,
    String customerName,
    String customerPhone, {
    required bool allowEditAddress,
  }) {
    return _buildSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.location_on_outlined,
                  size: 19, color: AppTheme.primaryGreen),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _isBooking
                      ? 'Service Address & Requirements'
                      : 'Delivery Address & Notes',
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
              if (allowEditAddress)
                TextButton.icon(
                  onPressed: _showChangeOrderAddressDialog,
                  icon: const Icon(Icons.edit_location_alt_outlined, size: 16),
                  label: const Text('Change'),
                ),
            ],
          ),
          const Divider(height: 18, color: AppTheme.borderSubtle),
          Text(
            _isBooking ? 'Service Location' : 'Delivery Address',
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 3),
          Text(
            address,
            style: const TextStyle(fontSize: 13.5, color: AppTheme.textPrimary),
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              _isBooking
                  ? 'Special Instructions / Requirements'
                  : 'Order Notes',
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 3),
            Text(
              notes,
              style:
                  const TextStyle(fontSize: 13.5, color: AppTheme.textPrimary),
            ),
          ],
          if (customerName.isNotEmpty || customerPhone.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Contact: ${[
                if (customerName.isNotEmpty) customerName,
                if (customerPhone.isNotEmpty) customerPhone,
              ].join(" • ")}',
              style:
                  const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPriceAndPaymentCard(
    OrderBreakdownView breakdown,
    OrderPaymentView payment,
  ) {
    Widget row(String label, String value, {bool bold = false, Color? color}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: bold ? 14.5 : 13,
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                  color: bold ? AppTheme.textPrimary : AppTheme.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              value,
              style: TextStyle(
                fontSize: bold ? 16 : 13,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                color: color ?? AppTheme.textPrimary,
              ),
            ),
          ],
        ),
      );
    }

    return _buildSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.receipt_long_outlined,
                  size: 19, color: AppTheme.primaryGreen),
              SizedBox(width: 8),
              Text(
                'Pricing & Payment',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
            ],
          ),
          const Divider(height: 18, color: AppTheme.borderSubtle),
          if (breakdown.hasBaseSubtotal)
            row(
              _isBooking ? 'Service Base Price' : 'Base Items Subtotal',
              '₹${breakdown.baseSubtotal.toStringAsFixed(2)}',
            ),
          if (breakdown.discountSavings > 0)
            row(
              'Discount Applied',
              '- ₹${breakdown.discountSavings.toStringAsFixed(2)}',
              color: AppTheme.primaryGreenDark,
            ),
          if (breakdown.componentOrDeliveryCharges > 0)
            row(
              breakdown.isDirectOrderBreakdown
                  ? 'Delivery / Transportation Charges'
                  : 'Delivery & Service Components',
              '+ ₹${breakdown.componentOrDeliveryCharges.toStringAsFixed(2)}',
            ),
          if (breakdown.surcharges > 0)
            row(
              'Additional Surcharges',
              '+ ₹${breakdown.surcharges.toStringAsFixed(2)}',
            ),
          if (breakdown.platformFee > 0)
            row(
              'Platform Fee',
              '+ ₹${breakdown.platformFee.toStringAsFixed(2)}',
            ),
          if (breakdown.taxes > 0)
            row(
              'Taxes & GST',
              '+ ₹${breakdown.taxes.toStringAsFixed(2)}',
            ),
          if (breakdown.hasBaseSubtotal)
            const Divider(height: 16, color: AppTheme.borderSubtle),
          row(
            payment.isVerifiedPaid
                ? 'Total Paid'
                : (_isBooking ? 'Booking Total' : 'Order Total'),
            '₹${breakdown.authoritativeTotal.toStringAsFixed(2)}',
            bold: true,
            color: AppTheme.primaryGreenDark,
          ),
          const Divider(height: 18, color: AppTheme.borderSubtle),
          row('Payment Method', payment.methodLabel),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Payment Status',
                  style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: payment.badgeBackground,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    payment.statusLabel,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 11.5,
                      color: payment.badgeForeground,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (payment.isVerifiedPaid && payment.paidAmount > 0)
            row(
              'Verified Payment Recorded',
              '₹${payment.paidAmount.toStringAsFixed(2)}',
              color: AppTheme.primaryGreenDark,
            ),
        ],
      ),
    );
  }

  Widget _buildTimelineCard() {
    return _buildSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.timeline_rounded,
                      size: 19, color: AppTheme.primaryGreen),
                  const SizedBox(width: 8),
                  Text(
                    _isBooking
                        ? 'Booking Status Timeline'
                        : 'Order & Fulfillment Timeline',
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                ],
              ),
              TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => OrderDynamicTrackingScreen(order: _order),
                    ),
                  );
                },
                child: const Text('Live Tracking →',
                    style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const Divider(height: 16, color: AppTheme.borderSubtle),
          if (_stages.isNotEmpty) ...[
            ..._stages.map((st) {
              final stage = asJsonMap(st);
              final name = stage['stage_name']?.toString() ??
                  stage['stage_key']?.toString() ??
                  '';
              final sStatus =
                  (stage['status']?.toString() ?? 'pending').toLowerCase();
              Color dotColor = AppTheme.textMuted;
              IconData dotIcon = Icons.circle_outlined;
              if (sStatus == 'completed') {
                dotColor = AppTheme.successGreen;
                dotIcon = Icons.check_circle_rounded;
              } else if (sStatus == 'active') {
                dotColor = AppTheme.infoBlue;
                dotIcon = Icons.play_circle_fill_rounded;
              } else if (sStatus == 'cancelled') {
                dotColor = AppTheme.errorRed;
                dotIcon = Icons.cancel_rounded;
              }
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(dotIcon, size: 17, color: dotColor),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        name,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: sStatus == 'active'
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    Text(
                      sStatus.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: dotColor,
                      ),
                    ),
                  ],
                ),
              );
            }),
            if (_history.isNotEmpty)
              const Divider(height: 18, color: AppTheme.borderSubtle),
          ],
          if (_history.isEmpty && _stages.isEmpty)
            const Text(
              'No timeline events recorded yet.',
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            )
          else
            ..._history.map((h) {
              final m = asJsonMap(h);
              final newSt = m['new_status']?.toString() ?? '';
              final actor = m['actor_type']?.toString() ?? '';
              final reason = m['reason']?.toString() ?? '';
              final at = formatOrderDateShort(m['created_at']?.toString());
              final hhmm = formatTimeHHMM(m['created_at']?.toString());
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Icon(Icons.circle,
                          size: 7, color: AppTheme.primaryGreen),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            formatOrderStatusLabel(newSt),
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                          if (reason.isNotEmpty)
                            Text(
                              '$reason${actor.isNotEmpty ? " ($actor)" : ""}',
                              style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppTheme.textSecondary),
                            ),
                        ],
                      ),
                    ),
                    if (at.isNotEmpty)
                      Text(
                        hhmm.isNotEmpty ? '$at $hhmm' : at,
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.textMuted),
                      ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildCompletedActionsCard() {
    return _buildSectionCard(
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text(
            'Order Feedback & Support',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          Wrap(
            spacing: 8,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  foregroundColor: Colors.white,
                  elevation: 0,
                ),
                onPressed: _showReviewDialog,
                icon: const Icon(Icons.star_outline_rounded, size: 16),
                label: const Text('Rate & Review'),
              ),
              OutlinedButton.icon(
                onPressed: _showReportDialog,
                icon: const Icon(Icons.flag_outlined, size: 16),
                label: const Text('Report Issue'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBottomActions({
    required OrderActionPhase phase,
    required bool canTrack,
    required bool canCancel,
    required bool canReschedule,
  }) {
    final isInProgress = phase == OrderActionPhase.inProgress;
    if (!canTrack && !canReschedule && !canCancel && !isInProgress) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 460;
        final trackLabel =
            phase == OrderActionPhase.inProgress ? 'Track Live' : 'Track Order';

        final trackBtn = canTrack
            ? ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.alt_route, size: 18),
                label: Text(trackLabel,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => OrderDynamicTrackingScreen(order: _order),
                    ),
                  );
                },
              )
            : null;

        final reschedBtn = canReschedule
            ? OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryGreenDark,
                  side: const BorderSide(color: AppTheme.primaryGreen),
                  padding:
                      const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.edit_calendar_outlined, size: 18),
                label: const Text('Reschedule',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                onPressed: _handleRescheduleBooking,
              )
            : null;

        final cancelBtn = canCancel
            ? OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.errorRed,
                  backgroundColor: AppTheme.errorBg,
                  side:
                      const BorderSide(color: AppTheme.errorBorder, width: 1.2),
                  padding:
                      const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                icon: _isCancelling
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppTheme.errorRed),
                      )
                    : const Icon(Icons.cancel_outlined, size: 18),
                label: Text(
                  _isBooking ? 'Cancel Booking' : 'Cancel Order',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                onPressed: _isCancelling ? null : _handleCancelOrder,
              )
            : isInProgress
                ? OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.textMuted,
                      side: const BorderSide(color: AppTheme.borderSubtle),
                      padding: const EdgeInsets.symmetric(
                          vertical: 14, horizontal: 16),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.cancel_outlined, size: 18),
                    label: Text(
                      _isBooking ? 'Cancel Booking' : 'Cancel Order',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onPressed: null,
                  )
                : null;

        final cancelDisabledNote = isInProgress
            ? Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline_rounded,
                        size: 15, color: AppTheme.textSecondary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _isBooking
                            ? 'Cancellation is disabled because this service is already in progress.'
                            : 'Cancellation is disabled because this order is already in progress or dispatched.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : null;

        final buttons = <Widget>[
          if (trackBtn != null) trackBtn,
          if (reschedBtn != null) reschedBtn,
          if (cancelBtn != null) cancelBtn,
        ];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isNarrow)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < buttons.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    buttons[i],
                  ],
                ],
              )
            else
              Row(
                children: [
                  for (var i = 0; i < buttons.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Expanded(child: buttons[i]),
                  ],
                ],
              ),
            if (cancelDisabledNote != null) cancelDisabledNote,
          ],
        );
      },
    );
  }
}

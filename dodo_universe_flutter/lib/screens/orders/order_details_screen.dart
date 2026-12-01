import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/theme/app_theme.dart';
import 'order_dynamic_tracking_screen.dart';

class OrderDetailScreen extends StatefulWidget {
  final Map<String, dynamic> initialOrder;
  final VoidCallback? onOrderUpdated;

  const OrderDetailScreen({
    super.key,
    required this.initialOrder,
    this.onOrderUpdated,
  });

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  late Map<String, dynamic> _order;
  // ignore: unused_field
  Map<String, dynamic>? _booking;
  List<dynamic> _components = [];
  List<dynamic> _stages = [];
  List<dynamic> _history = [];

  bool _isLoading = true;
  // ignore: unused_field
  String? _error;
  bool _isCancelling = false;

  @override
  void initState() {
    super.initState();
    _order = Map<String, dynamic>.from(widget.initialOrder);
    _loadOrderFullDetails();
  }

  Future<void> _loadOrderFullDetails() async {
    final orderId = _order['id']?.toString() ?? '';
    if (orderId.isEmpty) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final res = await _api.getOrderDetails(orderId);
      if (mounted && res is Map) {
        setState(() {
          if (res['order'] is Map) {
            _order = Map<String, dynamic>.from(res['order'] as Map);
          }
          if (res['booking'] is Map) {
            _booking = Map<String, dynamic>.from(res['booking'] as Map);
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

  Future<void> _handleCancelOrder() async {
    final orderId = _order['id']?.toString() ?? '';
    final currentStatus = _order['status']?.toString() ?? 'pending';

    final reasonCtrl = TextEditingController(text: 'Cancelled by customer');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Order',
            style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
                'Are you sure you want to cancel this order? Any authorized escrow payment will be refunded.'),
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
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep Order')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Yes, Cancel Order'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      setState(() => _isCancelling = true);
      try {
        await _api.transitionOrderStatus(orderId, {
          'from_status': currentStatus,
          'to_status': 'cancelled',
          'reason': reasonCtrl.text.trim(),
        });

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Order cancelled successfully!'),
                backgroundColor: Colors.orange),
          );
          widget.onOrderUpdated?.call();
          _loadOrderFullDetails();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Failed to cancel: $e'),
                backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) setState(() => _isCancelling = false);
      }
    }
  }

  Future<void> _showChangeOrderAddressDialog() async {
    final orderId = _order['id']?.toString() ?? '';
    final orderDetails =
        _order['order_details'] is Map ? (_order['order_details'] as Map) : {};
    final curAddr = orderDetails['delivery_address'] is Map
        ? (orderDetails['delivery_address'] as Map)
        : {};
    final curFullAddr = curAddr['full_address']?.toString() ??
        curAddr['address_line1']?.toString() ??
        '';

    final addrCtrl = TextEditingController(text: curFullAddr);
    final cityCtrl =
        TextEditingController(text: curAddr['city']?.toString() ?? 'Hyderabad');
    final postalCtrl =
        TextEditingController(text: curAddr['postal_code']?.toString() ?? '');
    bool isSaving = false;
    String? dialogError;
    List<dynamic> savedAddresses = [];

    try {
      final res = await _api.getCustomerAddresses();
      if (res is List) savedAddresses = res;
    } catch (_) {}

    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Change Delivery Address'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 450),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Note: Delivery address can only be modified while the order is pending vendor confirmation. Historical configuration snapshots remain frozen.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 12),
                  if (dialogError != null)
                    Container(
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(6)),
                      child: Text(dialogError!,
                          style:
                              const TextStyle(color: Colors.red, fontSize: 12)),
                    ),
                  if (savedAddresses.isNotEmpty) ...[
                    DropdownButtonFormField<Map<String, dynamic>>(
                      decoration: const InputDecoration(
                          labelText: 'Select from Saved Addresses',
                          isDense: true),
                      items: savedAddresses.map((a) {
                        final addr = a as Map<String, dynamic>;
                        final label = addr['label'] ?? 'Address';
                        final line1 = addr['address_line1'] ?? '';
                        return DropdownMenuItem(
                          value: addr,
                          child: Text('$label: $line1',
                              overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            addrCtrl.text =
                                val['address_line1']?.toString() ?? '';
                            cityCtrl.text =
                                val['city']?.toString() ?? 'Hyderabad';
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
                              labelText: 'City *', isDense: true),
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
                  foregroundColor: Colors.white),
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
                          'city': cityCtrl.text.trim().isEmpty
                              ? 'Hyderabad'
                              : cityCtrl.text.trim(),
                          'postal_code': postalCtrl.text.trim(),
                        };
                        await _api.updateOrderDeliveryAddress(orderId, payload);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('Delivery address updated!'),
                                backgroundColor: Colors.green),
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
                          strokeWidth: 2, color: Colors.white))
                  : const Text('Save Address'),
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
    final status = _order['status']?.toString() ?? 'pending';
    final total = (_order['total_amount'] as num?)?.toDouble() ?? 0.0;
    final title =
        _order['listing_title']?.toString() ?? 'Material / Service Order';
    final vendorName = _order['vendor_name']?.toString() ?? 'Vendor';
    final vendorPhone = _order['vendor_phone']?.toString() ?? '';
    final customerName = _order['customer_name']?.toString() ?? 'Customer';
    final customerPhone = _order['customer_phone']?.toString() ?? '';
    final createdAt =
        (_order['created_at']?.toString() ?? '').replaceAll('T', ' ');
    final date =
        createdAt.length >= 16 ? createdAt.substring(0, 16) : createdAt;

    // Snapshot & Order details
    final snapshot =
        _order['configuration_snapshot'] as Map<String, dynamic>? ?? {};
    final orderDetails = _order['order_details'] as Map<String, dynamic>? ?? {};
    final deliveryAddr =
        (snapshot['delivery_address'] as Map<String, dynamic>?) ??
            (orderDetails['delivery_address'] as Map<String, dynamic>?) ??
            {};
    final fullAddress = deliveryAddr['full_address']?.toString() ??
        deliveryAddr['street']?.toString() ??
        'Standard site delivery address provided during checkout';
    final customerNotes = orderDetails['customer_notes']?.toString() ??
        snapshot['customer_notes']?.toString() ??
        '';
    final paymentMethod =
        snapshot['payment_method']?.toString() ?? 'Instant UPI';
    final paymentStatus = snapshot['payment_status']?.toString() ?? 'PAID';

    final canCancel = status == 'pending' || status == 'confirmed';

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: Text('Order Details #$displayId',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loadOrderFullDetails,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.primaryGreen))
          : SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              child: ResponsiveContainer(
                maxWidth: 900,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Status & Overview Card
                    _buildStatusBanner(status, displayId, date),
                    const SizedBox(height: 16),

                    // Product & Service Offering Card
                    _buildProductOfferingCard(title, total),
                    const SizedBox(height: 16),

                    // Service Components (Vendor vs Customer Responsibilities)
                    _buildComponentsCard(),
                    const SizedBox(height: 16),

                    // Delivery & Customer Information
                    _buildDeliveryAndCustomerCard(fullAddress, customerNotes,
                        customerName, customerPhone),
                    const SizedBox(height: 16),

                    // Vendor Information
                    _buildVendorInfoCard(vendorName, vendorPhone),
                    const SizedBox(height: 16),

                    // Price & Payment Breakdown
                    _buildPriceAndPaymentCard(
                        total, paymentMethod, paymentStatus),
                    const SizedBox(height: 16),

                    // Dynamic Tracking & Timeline Stages
                    _buildTrackingStagesCard(),
                    const SizedBox(height: 24),

                    // Actions Row (Track Order Live + Cancel Order)
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final isNarrow = constraints.maxWidth < 420;
                        final trackBtn = ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryGreen,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                vertical: 14, horizontal: 16),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.alt_route, size: 18),
                          label: const Text('Live Tracking & Stages',
                              style: TextStyle(fontWeight: FontWeight.bold)),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    OrderDynamicTrackingScreen(order: _order),
                              ),
                            );
                          },
                        );

                        Widget? cancelBtn;
                        if (canCancel) {
                          cancelBtn = OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.red,
                              side: const BorderSide(color: Colors.red),
                              padding: const EdgeInsets.symmetric(
                                  vertical: 14, horizontal: 16),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                            icon: _isCancelling
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: Colors.red))
                                : const Icon(Icons.cancel_outlined, size: 18),
                            label: const Text('Cancel Order',
                                style: TextStyle(fontWeight: FontWeight.bold)),
                            onPressed:
                                _isCancelling ? null : _handleCancelOrder,
                          );
                        }

                        if (isNarrow) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              trackBtn,
                              if (cancelBtn != null) ...[
                                const SizedBox(height: 10),
                                cancelBtn,
                              ],
                            ],
                          );
                        }

                        return Row(
                          children: [
                            Expanded(child: trackBtn),
                            if (cancelBtn != null) ...[
                              const SizedBox(width: 12),
                              cancelBtn,
                            ],
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildStatusBanner(String status, String displayId, String date) {
    Color bg = Colors.blue.shade50;
    Color fg = Colors.blue.shade800;
    IconData icon = Icons.info_outline;
    String label = status.toUpperCase();
    String? subMessage;

    if (status == 'pending') {
      bg = Colors.amber.shade50;
      fg = Colors.amber.shade900;
      icon = Icons.hourglass_top_rounded;
      label = 'PENDING VENDOR ACCEPTANCE';
      subMessage = 'Awaiting vendor review and acceptance.';
    } else if (status == 'confirmed') {
      bg = Colors.green.shade50;
      fg = Colors.green.shade800;
      icon = Icons.check_circle_outline;
      label = 'ORDER ACCEPTED BY VENDOR';
      subMessage =
          'Your order has been accepted by the vendor and is proceeding through fulfillment.';
    } else if (status == 'processing' || status == 'in_service') {
      bg = Colors.indigo.shade50;
      fg = Colors.indigo.shade800;
      icon = Icons.precision_manufacturing_outlined;
      label = 'PROCESSING / PACKING';
    } else if (status == 'ready_for_delivery') {
      bg = Colors.teal.shade50;
      fg = Colors.teal.shade800;
      icon = Icons.inventory_2_outlined;
      label = 'READY FOR DELIVERY / PICKUP';
    } else if (status == 'out_for_delivery' || status == 'shipped') {
      bg = Colors.deepPurple.shade50;
      fg = Colors.deepPurple.shade800;
      icon = Icons.local_shipping_outlined;
      label = 'OUT FOR DELIVERY';
    } else if (status == 'completed') {
      bg = Colors.green.shade50;
      fg = Colors.green.shade800;
      icon = Icons.verified_outlined;
      label = 'COMPLETED';
    } else if (status == 'cancelled' || status == 'rejected') {
      bg = Colors.red.shade50;
      fg = Colors.red.shade800;
      icon = Icons.cancel_outlined;
      label = status == 'rejected' ? 'REJECTED BY VENDOR' : 'CANCELLED';

      if (status == 'rejected') {
        final rejEntry = _history.firstWhere(
          (h) => h is Map && h['new_status'] == 'rejected',
          orElse: () => null,
        );
        if (rejEntry is Map &&
            rejEntry['reason'] != null &&
            rejEntry['reason'].toString().isNotEmpty) {
          subMessage = 'Reason: ${rejEntry['reason']}';
        }
      }
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 28, color: fg),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 14, color: fg)),
                const SizedBox(height: 2),
                Text('Order ID: #$displayId • Placed on $date',
                    style:
                        TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                if (subMessage != null) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      subMessage,
                      style: TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 12, color: fg),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProductOfferingCard(String title, double total) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.grey.shade300)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.inventory_2_outlined,
                    size: 20, color: AppTheme.primaryGreen),
                SizedBox(width: 8),
                Text('Product & Service Offering',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              ],
            ),
            const Divider(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: AppTheme.primaryGreenLight,
                      borderRadius: BorderRadius.circular(8)),
                  child: const Icon(Icons.handyman_outlined,
                      color: AppTheme.primaryGreenDark, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 16)),
                      const SizedBox(height: 4),
                      Text('Category: Construction & Building Materials',
                          style: TextStyle(
                              fontSize: 12, color: Colors.grey.shade600)),
                      const SizedBox(height: 8),
                      Text('Total Charged: ₹${total.toStringAsFixed(2)}',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: AppTheme.primaryGreenDark)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildComponentsCard() {
    if (_components.isEmpty) {
      return Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.grey.shade300)),
        child: const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Standard Material Supply',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        ),
      );
    }

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.grey.shade300)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.tune, size: 20, color: AppTheme.primaryGreen),
                SizedBox(width: 8),
                Text('Selected Service Components',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              ],
            ),
            const Divider(height: 20),
            ..._components.map((c) {
              final comp = c as Map<String, dynamic>;
              final key = comp['component_key']?.toString() ?? '';
              final provMode =
                  comp['provision_mode']?.toString() ?? 'VENDOR_PROVIDED';
              final isCustomerArranged = provMode == 'CUSTOMER_ARRANGED';
              final price = (comp['total_price'] as num?)?.toDouble() ?? 0.0;
              final inputs =
                  comp['customer_inputs'] as Map<String, dynamic>? ?? {};

              String label = key.toUpperCase();
              if (key == 'material') label = 'MATERIAL SUPPLY';
              if (key == 'transportation') label = 'TRANSPORTATION & FREIGHT';
              if (key == 'loading') label = 'LOADING SERVICES';
              if (key == 'unloading') label = 'UNLOADING SERVICES';
              if (key == 'installation') label = 'INSTALLATION / LAYING';

              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isCustomerArranged
                      ? Colors.blue.shade50.withValues(alpha: 0.4)
                      : Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: isCustomerArranged
                          ? Colors.blue.shade200
                          : Colors.grey.shade300),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Text(label,
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 13)),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: isCustomerArranged
                                    ? Colors.blue.shade100
                                    : Colors.green.shade100,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                isCustomerArranged
                                    ? 'CUSTOMER ARRANGED'
                                    : 'VENDOR PROVIDED',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: isCustomerArranged
                                      ? Colors.blue.shade900
                                      : Colors.green.shade900,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          isCustomerArranged
                              ? '₹0.00'
                              : '₹${price.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: isCustomerArranged
                                ? Colors.blue.shade900
                                : AppTheme.primaryGreenDark,
                          ),
                        ),
                      ],
                    ),
                    if (inputs.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      const Text('Arrangement Details:',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.black87)),
                      const SizedBox(height: 4),
                      ...inputs.entries
                          .where((e) =>
                              e.value != null && e.value.toString().isNotEmpty)
                          .map((e) {
                        return Padding(
                          padding: const EdgeInsets.only(left: 8, bottom: 2),
                          child: Text(
                            '• ${e.key.replaceAll('_', ' ').toUpperCase()}: ${e.value}',
                            style: TextStyle(
                                fontSize: 11, color: Colors.grey.shade800),
                          ),
                        );
                      }),
                    ],
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildDeliveryAndCustomerCard(
      String address, String notes, String customerName, String customerPhone) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.grey.shade300)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.location_on_outlined,
                    size: 20, color: AppTheme.primaryGreen),
                const SizedBox(width: 8),
                const Text('Delivery & Booking Information',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const Spacer(),
                if (_order['status']?.toString() == 'pending')
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.primaryGreen,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                    ),
                    icon:
                        const Icon(Icons.edit_location_alt_outlined, size: 16),
                    label: const Text('Change Address',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 12)),
                    onPressed: _showChangeOrderAddressDialog,
                  ),
              ],
            ),
            const Divider(height: 20),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.place_outlined, color: Colors.red),
              title: const Text('Site Delivery Address',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              subtitle: Text(address, style: const TextStyle(fontSize: 13)),
            ),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading:
                    const Icon(Icons.note_alt_outlined, color: Colors.blue),
                title: const Text('Customer Instructions / Notes',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                subtitle: Text(notes, style: const TextStyle(fontSize: 13)),
              ),
            ],
            const SizedBox(height: 8),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person_outline, color: Colors.indigo),
              title: const Text('Recipient Contact',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              subtitle: Text(
                  '$customerName ${customerPhone.isNotEmpty ? "• $customerPhone" : ""}'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVendorInfoCard(String vendorName, String vendorPhone) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.grey.shade300)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: Colors.indigo.shade50,
                  borderRadius: BorderRadius.circular(8)),
              child:
                  const Icon(Icons.storefront, color: Colors.indigo, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Fulfilling Vendor',
                      style: TextStyle(fontSize: 11, color: Colors.grey)),
                  Text(vendorName,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: Colors.indigo)),
                  if (vendorPhone.isNotEmpty)
                    Text('Phone: $vendorPhone',
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey.shade700)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPriceAndPaymentCard(
      double total, String paymentMethod, String paymentStatus) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.grey.shade300)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.receipt_long_outlined,
                    size: 20, color: AppTheme.primaryGreen),
                SizedBox(width: 8),
                Text('Price Breakdown & Payment',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              ],
            ),
            const Divider(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Payment Method:', style: TextStyle(fontSize: 13)),
                Text(paymentMethod,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 13)),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Payment Status:', style: TextStyle(fontSize: 13)),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                      color: Colors.green.shade100,
                      borderRadius: BorderRadius.circular(4)),
                  child: Text(paymentStatus,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                          color: Colors.green)),
                ),
              ],
            ),
            const Divider(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Grand Total Paid:',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                Text('₹${total.toStringAsFixed(2)}',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                        color: AppTheme.primaryGreenDark)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrackingStagesCard() {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.grey.shade300)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.timeline,
                        size: 20, color: AppTheme.primaryGreen),
                    SizedBox(width: 8),
                    Text('Fulfillment Progress',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15)),
                  ],
                ),
                TextButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            OrderDynamicTrackingScreen(order: _order),
                      ),
                    );
                  },
                  child: const Text('View Full Tracking →',
                      style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const Divider(height: 16),
            if (_stages.isEmpty)
              const Text('Standard fulfillment pipeline active.')
            else
              ..._stages.map((st) {
                final stage = st as Map<String, dynamic>;
                final name = stage['stage_name']?.toString() ??
                    stage['stage_key']?.toString() ??
                    '';
                final sStatus = stage['status']?.toString() ?? 'pending';

                Color dotColor = Colors.grey;
                IconData dotIcon = Icons.circle_outlined;
                if (sStatus == 'completed') {
                  dotColor = Colors.green;
                  dotIcon = Icons.check_circle;
                } else if (sStatus == 'active') {
                  dotColor = Colors.orange;
                  dotIcon = Icons.play_circle_fill;
                }

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(dotIcon, size: 16, color: dotColor),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: sStatus == 'active'
                                ? FontWeight.bold
                                : FontWeight.normal,
                            color: sStatus == 'completed'
                                ? Colors.black87
                                : Colors.grey.shade700,
                          ),
                        ),
                      ),
                      Text(sStatus.toUpperCase(),
                          style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: dotColor)),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

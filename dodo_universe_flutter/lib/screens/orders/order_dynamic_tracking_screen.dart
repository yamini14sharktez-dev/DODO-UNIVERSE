import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import 'widgets/order_component_fulfillment_card.dart';

class OrderDynamicTrackingScreen extends StatefulWidget {
  final Map<String, dynamic> order;

  const OrderDynamicTrackingScreen({super.key, required this.order});

  @override
  State<OrderDynamicTrackingScreen> createState() =>
      _OrderDynamicTrackingScreenState();
}

class _OrderDynamicTrackingScreenState extends State<OrderDynamicTrackingScreen>
    with AutoRefreshMixin<OrderDynamicTrackingScreen> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  late String _orderId;
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  String? _error;

  List<dynamic> _stages = [];
  List<dynamic> _trips = [];
  List<dynamic> _components = [];
  List<dynamic> _additionalRequests = [];
  Map<String, dynamic>? _orderDetails;
  bool _isDeciding = false;
  String? _decidingReqId;

  @override
  Set<SyncTopic> get syncTopics =>
      const {SyncTopic.orderDetail, SyncTopic.orders};

  @override
  Duration? get autoRefreshInterval => const Duration(seconds: 8);

  @override
  Future<void> onAutoRefresh({required bool silent}) async {
    if (_isDeciding) return;
    await _loadTrackingData(isBackground: true);
  }

  @override
  void initState() {
    super.initState();
    _orderId = widget.order['id']?.toString() ?? '';
    _loadTrackingData();
  }

  Future<void> _loadTrackingData({bool isBackground = false}) async {
    final silent = isBackground || _hasLoadedOnce;
    if (!silent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final results = await Future.wait([
        _api.getOrderStages(_orderId),
        _api.getOrderTrips(_orderId),
        _api.getOrderDetails(_orderId),
        _api.listAdditionalRequests(_orderId),
      ]);

      if (mounted) {
        setState(() {
          _stages = results[0] is List ? results[0] as List : [];
          _trips = results[1] is List ? results[1] as List : [];
          if (results[2] is Map && results[2]['components'] is List) {
            _components = results[2]['components'] as List;
          }
          if (results[2] is Map && results[2]['order'] is Map) {
            _orderDetails = results[2]['order'] as Map<String, dynamic>;
          } else if (results[2] is Map) {
            _orderDetails = results[2] as Map<String, dynamic>;
          }
          _additionalRequests = results[3] is List ? results[3] as List : [];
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

  void _showDriverVerificationModal(Map<String, dynamic> trip) {
    final tripId = trip['id']?.toString() ?? '';
    final tripNum = trip['trip_number'] ?? 1;
    final otpCtrl = TextEditingController();
    final photoCtrl = TextEditingController(
        text: 'https://storage.dodouniverse.com/pod/proof_delivered.jpg');
    final notesCtrl = TextEditingController();
    bool submitting = false;
    String? modalError;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.verified_user, color: AppTheme.primaryGreen),
                const SizedBox(width: 8),
                Text('Verify Trip #$tripNum Delivery',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.infoBg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.infoBorder),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.security,
                              color: AppTheme.infoBlue, size: 20),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Ask the customer for the 6-digit delivery OTP before completing this trip.',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.infoBlue,
                                  fontWeight: FontWeight.w500),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: otpCtrl,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      style: const TextStyle(
                          letterSpacing: 8,
                          fontSize: 20,
                          fontWeight: FontWeight.bold),
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(
                        labelText: 'Enter Customer OTP',
                        hintText: '••••••',
                        border: OutlineInputBorder(),
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: photoCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Proof of Delivery (Photo URL)',
                        hintText: 'https://...',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Driver / Delivery Notes (optional)',
                        hintText: 'e.g. Unloaded at front gate',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    if (modalError != null) ...[
                      const SizedBox(height: 10),
                      Text(modalError!,
                          style: const TextStyle(
                              color: AppTheme.errorRed,
                              fontSize: 12,
                              fontWeight: FontWeight.bold)),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen),
                onPressed: submitting
                    ? null
                    : () async {
                        final enteredPin = otpCtrl.text.trim();
                        if (enteredPin.length < 4) {
                          setDialogState(() =>
                              modalError = 'Please enter a valid OTP code');
                          return;
                        }
                        setDialogState(() {
                          submitting = true;
                          modalError = null;
                        });
                        try {
                          await _api.verifyTripDelivery(
                            tripId,
                            verificationPin: enteredPin,
                            proofPhotos: photoCtrl.text.isNotEmpty
                                ? [photoCtrl.text.trim()]
                                : [],
                            notes: notesCtrl.text.trim(),
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text(
                                      'Trip #$tripNum delivered and verified!'),
                                  backgroundColor: AppTheme.primaryGreen),
                            );
                            _loadTrackingData();
                          }
                        } catch (e) {
                          setDialogState(() {
                            submitting = false;
                            modalError =
                                e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      },
                child: submitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2))
                    : const Text('Confirm Delivery',
                        style: TextStyle(
                            color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showNewTripDispatchModal() {
    final order = _orderDetails ?? widget.order;
    final totalQty = (order['quantity'] as num?)?.toDouble() ?? 100.0;
    final vehicleCtrl = TextEditingController(text: 'TS09-EA-7890');
    final driverNameCtrl = TextEditingController(text: 'Ramesh Singh');
    final driverPhoneCtrl = TextEditingController(text: '+91-9876543210');
    final qtyCtrl = TextEditingController(text: '${(totalQty / 2).toInt()}');
    bool submitting = false;
    String? modalError;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(Icons.local_shipping, color: AppTheme.primaryGreen),
                SizedBox(width: 8),
                Text('Dispatch Consignment Trip',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Quantity for this Truckload',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: vehicleCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Vehicle Registration Number',
                        hintText: 'e.g. TS09-EA-1234',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: driverNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Driver Name',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: driverPhoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Driver Contact Phone',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    if (modalError != null) ...[
                      const SizedBox(height: 10),
                      Text(modalError!,
                          style: const TextStyle(
                              color: AppTheme.errorRed,
                              fontSize: 12,
                              fontWeight: FontWeight.bold)),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen),
                onPressed: submitting
                    ? null
                    : () async {
                        final qty = double.tryParse(qtyCtrl.text.trim()) ?? 0.0;
                        if (qty <= 0) {
                          setDialogState(() => modalError =
                              'Please enter a valid consignment quantity');
                          return;
                        }
                        setDialogState(() {
                          submitting = true;
                          modalError = null;
                        });
                        try {
                          final newTrip =
                              await _api.createFulfillmentTrip(_orderId, {
                            'dispatched_quantity': qty,
                            'vehicle_registration': vehicleCtrl.text.trim(),
                            'driver_name': driverNameCtrl.text.trim(),
                            'driver_phone': driverPhoneCtrl.text.trim(),
                          });

                          // Dispatch trip automatically
                          final tripId = newTrip['id']?.toString() ?? '';
                          if (tripId.isNotEmpty) {
                            await _api.dispatchTrip(tripId);
                          }

                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text(
                                      'Consignment dispatched successfully!'),
                                  backgroundColor: AppTheme.primaryGreen),
                            );
                            _loadTrackingData();
                          }
                        } catch (e) {
                          setDialogState(() {
                            submitting = false;
                            modalError =
                                e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      },
                child: submitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2))
                    : const Text('Dispatch Trip',
                        style: TextStyle(
                            color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final order = _orderDetails ?? widget.order;
    final title = order['listing_title']?.toString() ?? 'Material / Service';
    final vendorName = order['vendor_name']?.toString() ?? 'Vendor';
    final status = order['status']?.toString() ?? 'pending';
    final total = (order['total_amount'] as num?)?.toDouble() ?? 0.0;

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: const Text('Dynamic Stage & Trip Tracking',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.primaryGreen))
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline,
                            size: 48, color: AppTheme.black),
                        const SizedBox(height: 12),
                        Text('Error loading tracking: $_error',
                            textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton(
                            onPressed: _loadTrackingData,
                            child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : ResponsiveContainer(
                  maxWidth: 960,
                  padding: const EdgeInsets.all(16),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Breakdown Hold Alert Banner
                        _buildBreakdownHoldBanner(),

                        // Order Header Card
                        _buildOrderHeaderCard(title, vendorName, status, total),
                        const SizedBox(height: 16),

                        // Delivery Handshake Verification OTP Card
                        _buildOtpVerificationCard(),
                        const SizedBox(height: 20),

                        // Dynamic Lifecycle Stages Stepper
                        _buildDynamicStagesTimeline(),
                        const SizedBox(height: 24),

                        // Component Fulfillment Details & Arrangements
                        if (_components.isNotEmpty) ...[
                          OrderComponentFulfillmentSection(
                            orderId: _orderId,
                            components: _components,
                            isVendorView: (order['vendor_id']?.toString() ??
                                    '') ==
                                (GoAuthService.instance.currentUser?.id ?? ''),
                            onUpdated: () => _loadTrackingData(),
                          ),
                          const SizedBox(height: 24),
                        ],

                        // Multi-Trip Fulfillment Consignments
                        _buildTripsSection(),
                        const SizedBox(height: 24),

                        // Emergency & Auxiliary Incident Support (Phase 6)
                        _buildAdditionalRequestsSection(),
                      ],
                    ),
                  ),
                ),
    );
  }

  Widget _buildBreakdownHoldBanner() {
    final onHoldTrip = _trips.firstWhere(
      (t) => t is Map && t['trip_status'] == 'ON_HOLD_BREAKDOWN',
      orElse: () => null,
    );
    if (onHoldTrip == null) return const SizedBox.shrink();

    final onHoldTripId =
        onHoldTrip is Map ? onHoldTrip['id']?.toString() : null;
    final activeBreakdownReq = _additionalRequests.firstWhere(
      (r) =>
          r is Map &&
          r['status'] != 'RESOLVED' &&
          r['status'] != 'REJECTED' &&
          r['status'] != 'CUSTOMER_DECLINED',
      orElse: () => null,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.warningBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.warningBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded,
                  color: AppTheme.warningAmber, size: 28),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Fulfillment Trip On Hold (Incident / Breakdown)',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: AppTheme.warningAmber),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'A transit incident or vehicle breakdown was reported. Trip deliveries are temporarily on hold while assistance is arranged.',
                      style:
                          TextStyle(fontSize: 12, color: AppTheme.textPrimary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 20),
          const Text(
            'Recommended Emergency Assistance (Book or Resolve):',
            style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 12,
                color: AppTheme.black),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.white,
                  foregroundColor: AppTheme.black,
                  elevation: 0,
                  side: const BorderSide(color: AppTheme.black),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
                icon:
                    const Icon(Icons.handyman, size: 14, color: AppTheme.black),
                label: const Text('Book Verified Mechanic',
                    style:
                        TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                onPressed: () => _showNewSupportRequestModal(
                  defaultType: 'BREAKDOWN_ASSISTANCE',
                  defaultDesc:
                      'Vehicle breakdown: Mobile commercial mechanic needed for urgent roadside repair',
                  tripId: onHoldTripId,
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.white,
                  foregroundColor: AppTheme.black,
                  elevation: 0,
                  side: const BorderSide(color: AppTheme.black),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
                icon:
                    const Icon(Icons.settings, size: 14, color: AppTheme.black),
                label: const Text('Emergency Spare Parts',
                    style:
                        TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                onPressed: () => _showNewSupportRequestModal(
                  defaultType: 'EXTRA_MATERIAL',
                  defaultDesc:
                      'Spare parts supply needed: replacement tyre, fan belt, or hydraulic parts',
                  tripId: onHoldTripId,
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.white,
                  foregroundColor: AppTheme.black,
                  elevation: 0,
                  side: const BorderSide(color: AppTheme.black),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
                icon: const Icon(Icons.local_shipping,
                    size: 14, color: AppTheme.black),
                label: const Text('Tow Truck / Crane',
                    style:
                        TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                onPressed: () => _showNewSupportRequestModal(
                  defaultType: 'EQUIPMENT_SUPPORT',
                  defaultDesc:
                      'Heavy vehicle towing & recovery crane support needed',
                  tripId: onHoldTripId,
                ),
              ),
              if (activeBreakdownReq != null && activeBreakdownReq is Map)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.black,
                    side: const BorderSide(color: AppTheme.black),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  icon: const Icon(Icons.person_outline, size: 14),
                  label: const Text('Resolve Offline (Driver\'s Own Mechanic)',
                      style: TextStyle(fontSize: 11)),
                  onPressed: () => _confirmResolveOffline(
                      activeBreakdownReq['id'].toString()),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmResolveOffline(String reqId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Resolve Offline?',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: const Text(
          'Confirm that the driver or vendor has resolved the vehicle issue offline using their own mechanic.\n\nNo platform fees will be added, and the fulfillment trip will immediately resume to In-Transit.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm & Resume Trip',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        await _api.resolveAdditionalRequest(reqId, {
          'status': 'RESOLVED',
          'resolution_mode': 'SELF_RESOLVE',
          'additional_fee': 0.0,
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  'Breakdown marked resolved offline. Fulfillment trip resumed!'),
              backgroundColor: AppTheme.primaryGreen,
            ),
          );
          await _loadTrackingData();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Failed: $e'),
                backgroundColor: AppTheme.errorRed),
          );
          setState(() => _isLoading = false);
        }
      }
    }
  }

  Widget _buildOrderHeaderCard(
      String title, String vendorName, String status, double total) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.black),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Order #${_orderId.length >= 8 ? _orderId.substring(0, 8) : _orderId}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 14),
                ),
              ),
              const SizedBox(width: 8),
              _statusBadge(status),
            ],
          ),
          const SizedBox(height: 8),
          Text(title,
              style:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 4),
          Text('Fulfilled by $vendorName',
              style: const TextStyle(color: AppTheme.black, fontSize: 13)),
          const Divider(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Total Order Value:',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(width: 8),
              Text('₹${total.toStringAsFixed(2)}',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: AppTheme.primaryGreen)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOtpVerificationCard() {
    // Find pin from any active trip
    String? pin;
    for (final t in _trips) {
      if (t is Map &&
          t['verification_pin'] != null &&
          t['verification_pin'].toString().isNotEmpty) {
        pin = t['verification_pin'].toString();
        break;
      }
    }

    if (pin == null || pin.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.infoBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.infoBorder),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: AppTheme.infoBlue,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.key, color: AppTheme.white, size: 28),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Delivery Verification OTP',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: AppTheme.infoBlue),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Provide this code to the driver upon delivery to confirm handover.',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppTheme.infoBorder),
                  ),
                  child: Text(
                    pin,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                        letterSpacing: 4,
                        color: AppTheme.primaryGreen),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDynamicStagesTimeline() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.black),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.alt_route,
                  size: 20, color: AppTheme.primaryGreen),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Dynamic Fulfillment Pipeline',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
              const SizedBox(width: 8),
              Text('${_stages.length} Stages',
                  style: const TextStyle(fontSize: 12, color: AppTheme.black)),
            ],
          ),
          const SizedBox(height: 16),
          if (_stages.isEmpty)
            const Text('Stages are being calibrated...',
                style: TextStyle(color: AppTheme.black))
          else
            ..._stages.asMap().entries.map((entry) {
              final idx = entry.key;
              final st = entry.value as Map<String, dynamic>;
              final isLast = idx == _stages.length - 1;
              return _buildStageStep(st, isLast);
            }),
        ],
      ),
    );
  }

  Widget _buildStageStep(Map<String, dynamic> stage, bool isLast) {
    final name = stage['stage_name']?.toString() ??
        stage['stage_key']?.toString() ??
        'Stage';
    final status = stage['status']?.toString() ?? 'PENDING';
    final role = stage['assigned_role']?.toString() ?? 'SYSTEM';
    final completedAt = stage['completed_at']?.toString();

    final upperStatus = status.toUpperCase();
    final isCompleted = upperStatus == 'COMPLETED';
    final isActive = upperStatus == 'ACTIVE' || upperStatus == 'IN_PROGRESS';
    final isCancelled = upperStatus == 'CANCELLED' || upperStatus == 'REJECTED';
    final isPending = upperStatus == 'PENDING' || upperStatus == 'WAITING';

    Color circleColor = AppTheme.textMuted;
    IconData icon = Icons.circle_outlined;
    if (isCompleted) {
      circleColor = AppTheme.successGreen;
      icon = Icons.check_circle;
    } else if (isCancelled) {
      circleColor = AppTheme.errorRed;
      icon = Icons.cancel;
    } else if (isActive) {
      circleColor = AppTheme.infoBlue;
      icon = Icons.pending;
    } else if (isPending) {
      circleColor = AppTheme.warningAmber;
      icon = Icons.schedule;
    }

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Indicator column
          Column(
            children: [
              Icon(icon, color: circleColor, size: 22),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: isCompleted ? 2 : 1.5,
                    color: isCompleted
                        ? AppTheme.successGreen
                        : AppTheme.borderSubtle,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),

          // Details column
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          style: TextStyle(
                            fontWeight: isActive || isCompleted
                                ? FontWeight.bold
                                : FontWeight.normal,
                            fontSize: 14,
                            color: isActive
                                ? AppTheme.infoBlue
                                : (isCancelled
                                    ? AppTheme.errorRed
                                    : (isCompleted
                                        ? AppTheme.textPrimary
                                        : AppTheme.textSecondary)),
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceMuted,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        child: Text(role,
                            style: const TextStyle(
                                fontSize: 10,
                                color: AppTheme.textSecondary,
                                fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                  if (completedAt != null)
                    Text(
                      'Completed: ${completedAt.split('T').first}',
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.textSecondary),
                    ),
                  if (isActive)
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Text('In Progress...',
                          style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.infoBlue,
                              fontWeight: FontWeight.w600)),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTripsSection() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.black),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.local_shipping,
                      size: 20, color: AppTheme.primaryGreen),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Consignment Trips & Truckloads',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.add, size: 16),
                label:
                    const Text('Dispatch Trip', style: TextStyle(fontSize: 12)),
                onPressed: _showNewTripDispatchModal,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_trips.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              alignment: Alignment.center,
              child: const Text('No truckload consignments dispatched yet.',
                  style: TextStyle(color: AppTheme.black, fontSize: 13)),
            )
          else
            ..._trips.map((t) => _buildTripCard(t as Map<String, dynamic>)),
        ],
      ),
    );
  }

  Widget _buildTripCard(Map<String, dynamic> trip) {
    final tripNum = trip['trip_number'] ?? 1;
    final qty = trip['dispatched_quantity'] ?? 0;
    final status = trip['trip_status']?.toString() ?? 'ASSIGNED';
    final vehicle =
        trip['vehicle_registration']?.toString() ?? 'Vehicle not specified';
    final driverName = trip['driver_name']?.toString() ?? 'Driver';
    final driverPhone = trip['driver_phone']?.toString() ?? '';
    final isDelivered = status == 'DELIVERED';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: AppTheme.black,
          width: isDelivered ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Trip #$tripNum • $qty units',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 14)),
              _tripStatusBadge(status),
            ],
          ),
          const SizedBox(height: 6),
          Text('Vehicle: $vehicle',
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
          Text('Driver: $driverName ($driverPhone)',
              style: const TextStyle(fontSize: 12, color: AppTheme.black)),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (!isDelivered)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  ),
                  icon:
                      const Icon(Icons.verified, size: 16, color: Colors.white),
                  label: const Text('Verify Delivery',
                      style: TextStyle(
                          fontSize: 12,
                          color: Colors.white,
                          fontWeight: FontWeight.bold)),
                  onPressed: () => _showDriverVerificationModal(trip),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAdditionalRequestsSection() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.black),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.emergency_outlined,
                      size: 20, color: AppTheme.black),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'On-Demand Incident & Auxiliary Support',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.black,
                    side: const BorderSide(color: AppTheme.black)),
                icon: const Icon(Icons.add_alert, size: 16),
                label:
                    const Text('Request Help', style: TextStyle(fontSize: 12)),
                onPressed: _showNewSupportRequestModal,
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Request breakdown assistance, extra unloading labour, or equipment support in real-time.',
            style: TextStyle(fontSize: 12, color: AppTheme.black),
          ),
          const SizedBox(height: 12),
          if (_additionalRequests.isEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              alignment: Alignment.center,
              child: const Text(
                  'No emergency or additional support requests logged.',
                  style: TextStyle(color: AppTheme.black, fontSize: 13)),
            )
          else
            ..._additionalRequests.map(
                (r) => _buildAdditionalRequestCard(r as Map<String, dynamic>)),
        ],
      ),
    );
  }

  Future<void> _handleCustomerDecision(String reqId, String action) async {
    setState(() {
      _isDeciding = true;
      _decidingReqId = reqId;
    });

    try {
      await _api.submitIncidentDecision(reqId, action);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(action == 'APPROVE'
                ? 'Additional fee approved. Fulfillment will resume.'
                : 'Additional fee declined.'),
            backgroundColor:
                action == 'APPROVE' ? AppTheme.successGreen : AppTheme.errorRed,
          ),
        );
        await _loadTrackingData();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Failed to process decision: ${e.toString().replaceAll('Exception: ', '')}'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isDeciding = false;
          _decidingReqId = null;
        });
      }
    }
  }

  Widget _buildAdditionalRequestCard(Map<String, dynamic> req) {
    final reqId = req['id']?.toString() ?? '';
    final rType =
        req['request_type']?.toString().replaceAll('_', ' ') ?? 'Incident';
    final status = req['status']?.toString() ?? 'REQUESTED';
    final desc = req['description']?.toString() ?? '';
    final fee = (req['additional_fee'] as num?)?.toDouble() ?? 0.0;
    final resMode = req['resolution_mode']?.toString() ?? 'PLATFORM_DISPATCH';

    final isPendingApproval = status == 'PENDING_CUSTOMER_APPROVAL';
    final isCustomerApproved = status == 'CUSTOMER_APPROVED';

    const Color bg = AppTheme.white;
    const Color fg = AppTheme.black;
    final bool isHighlighted = status == 'RESOLVED' ||
        isCustomerApproved ||
        isPendingApproval ||
        status == 'DISPATCHED' ||
        status == 'APPROVED';

    final isThisDeciding = _isDeciding && _decidingReqId == reqId;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppTheme.black,
          width: (isPendingApproval || isHighlighted) ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Icon(
                      isPendingApproval
                          ? Icons.notification_important
                          : Icons.info_outline,
                      size: 16,
                      color: fg,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        rType,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: fg),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isPendingApproval ? AppTheme.black : AppTheme.white,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.black),
                ),
                child: Text(
                  isPendingApproval ? 'ACTION REQUIRED' : status,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: isPendingApproval ? AppTheme.white : AppTheme.black,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(desc,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Resolution: $resMode',
                  style: const TextStyle(fontSize: 11, color: AppTheme.black)),
              if (fee > 0)
                Text(
                  '+₹${fee.toStringAsFixed(2)}',
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.bold, color: fg),
                ),
            ],
          ),
          if (isPendingApproval) ...[
            const Divider(height: 20),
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
                  Row(
                    children: [
                      const Icon(Icons.price_check,
                          color: AppTheme.primaryGreen, size: 20),
                      const SizedBox(width: 6),
                      Text(
                        'Additional Fee Quoted: ₹${fee.toStringAsFixed(2)}',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: AppTheme.primaryGreen),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Vendor requires this additional fee to proceed with assistance. Approve to commit the charge and resume transit.',
                    style: TextStyle(fontSize: 11, color: AppTheme.black),
                  ),
                  const SizedBox(height: 12),
                  if (isThisDeciding)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(8.0),
                        child: CircularProgressIndicator(
                            color: AppTheme.primaryGreen, strokeWidth: 2),
                      ),
                    )
                  else
                    ResponsiveRowColumn(
                      spacing: 10,
                      children: [
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.black,
                            backgroundColor: AppTheme.white,
                            side: const BorderSide(color: AppTheme.black),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                          ),
                          onPressed: () =>
                              _handleCustomerDecision(reqId, 'DECLINE'),
                          child: const Text('Decline Quote',
                              style: TextStyle(fontSize: 12)),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryGreen,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                          ),
                          icon: const Icon(Icons.check, size: 16),
                          label: Text(
                            'Approve Fee (₹${fee.toStringAsFixed(2)})',
                            style: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                          onPressed: () =>
                              _handleCustomerDecision(reqId, 'APPROVE'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _showNewSupportRequestModal({
    String defaultType = 'BREAKDOWN_ASSISTANCE',
    String defaultDesc = '',
    String? tripId,
  }) {
    String selectedType = defaultType;
    final descCtrl = TextEditingController(text: defaultDesc);
    bool submitting = false;
    String? modalError;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(Icons.emergency, color: AppTheme.black),
                SizedBox(width: 8),
                Text('Emergency / Auxiliary Request',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: selectedType,
                      decoration: const InputDecoration(
                          labelText: 'Support Type',
                          border: OutlineInputBorder(),
                          isDense: true),
                      items: const [
                        DropdownMenuItem(
                            value: 'BREAKDOWN_ASSISTANCE',
                            child: Text('Vehicle Breakdown / Towing')),
                        DropdownMenuItem(
                            value: 'EXTRA_LABOUR',
                            child: Text('Extra Site Unloading Labour')),
                        DropdownMenuItem(
                            value: 'EQUIPMENT_SUPPORT',
                            child: Text('Crane / Machinery Support')),
                        DropdownMenuItem(
                            value: 'EXTRA_MATERIAL',
                            child: Text('Emergency Commercial Spare Parts')),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() => selectedType = val);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Describe the issue or exact requirement',
                        hintText:
                            'e.g. Flat tire near Ring Road junction, need mobile tyre mechanic',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (modalError != null) ...[
                      const SizedBox(height: 10),
                      Text(modalError!,
                          style: const TextStyle(
                              color: AppTheme.errorRed,
                              fontSize: 12,
                              fontWeight: FontWeight.bold)),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.black,
                  foregroundColor: AppTheme.white,
                ),
                onPressed: submitting
                    ? null
                    : () async {
                        final desc = descCtrl.text.trim();
                        if (desc.isEmpty) {
                          setDialogState(() => modalError =
                              'Please provide a brief description');
                          return;
                        }
                        setDialogState(() {
                          submitting = true;
                          modalError = null;
                        });
                        try {
                          await _api.createAdditionalRequest(_orderId, {
                            'request_type': selectedType,
                            'description': desc,
                            'resolution_mode': 'PLATFORM_DISPATCH',
                            if (tripId != null) 'trip_id': tripId,
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('Support request dispatched!'),
                                  backgroundColor: AppTheme.successGreen),
                            );
                            _loadTrackingData();
                          }
                        } catch (e) {
                          setDialogState(() {
                            submitting = false;
                            modalError =
                                e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      },
                child: submitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2))
                    : const Text('Submit Request',
                        style: TextStyle(
                            color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _statusBadge(String status) {
    Color bg = AppTheme.surfaceMuted;
    Color fg = AppTheme.textSecondary;
    switch (status.toLowerCase()) {
      case 'confirmed':
      case 'in_progress':
      case 'completed':
        bg = AppTheme.primaryGreenLight;
        fg = AppTheme.primaryGreenDark;
        break;
      case 'cancelled':
        bg = AppTheme.white;
        fg = AppTheme.black;
        break;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(status.toUpperCase(),
          style:
              TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: fg)),
    );
  }

  Widget _tripStatusBadge(String status) {
    Color bg = AppTheme.surfaceMuted;
    Color fg = AppTheme.textSecondary;
    if (status == 'DELIVERED' || status == 'IN_TRANSIT') {
      bg = AppTheme.primaryGreenLight;
      fg = AppTheme.primaryGreenDark;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(status,
          style:
              TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: fg)),
    );
  }
}

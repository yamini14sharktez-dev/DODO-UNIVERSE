import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/cart/cart_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/theme/app_theme.dart';
import '../orders/order_dynamic_tracking_screen.dart';

class MultiVendorCartScreen extends StatefulWidget {
  const MultiVendorCartScreen({super.key});

  @override
  State<MultiVendorCartScreen> createState() => _MultiVendorCartScreenState();
}

class _MultiVendorCartScreenState extends State<MultiVendorCartScreen> {
  final _cart = CartService.instance;
  ApiClient get _api => GoAuthService.instance.apiClient;

  final _addressCtrl =
      TextEditingController(text: 'Plot 42, Hitech City, Hyderabad, 500081');
  final _notesCtrl = TextEditingController();

  List<dynamic> _savedAddresses = [];
  Map<String, dynamic>? _selectedSavedAddress;
  // ignore: unused_field
  bool _loadingAddresses = false;

  bool _isRevalidating = false;
  bool _isCheckingOut = false;
  String? _error;
  List<dynamic> _revalidationIssues = [];
  // ignore: unused_field
  Map<String, dynamic>? _revalidationData;

  String _selectedPaymentMethod = 'UPI';

  @override
  void initState() {
    super.initState();
    _cart.addListener(_onCartChanged);
    _revalidateCartSilently();
    _loadSavedAddresses();
  }

  Future<void> _loadSavedAddresses() async {
    setState(() => _loadingAddresses = true);
    try {
      final res = await _api.getCustomerAddresses();
      if (mounted && res is List) {
        setState(() {
          _savedAddresses = res;
          _loadingAddresses = false;
          if (_savedAddresses.isNotEmpty) {
            final def = _savedAddresses.firstWhere(
              (a) => a is Map && a['is_default'] == true,
              orElse: () => _savedAddresses.first,
            );
            if (def is Map<String, dynamic>) {
              _selectedSavedAddress = def;
              final line1 = def['address_line1']?.toString() ?? '';
              final city = def['city']?.toString() ?? '';
              final postal = def['postal_code']?.toString() ?? '';
              _addressCtrl.text =
                  [line1, city, postal].where((s) => s.isNotEmpty).join(', ');
            }
          }
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingAddresses = false);
    }
  }

  Future<void> _showAddNewAddressDialog() async {
    final labelCtrl = TextEditingController(text: 'Site');
    final line1Ctrl = TextEditingController();
    final line2Ctrl = TextEditingController();
    final cityCtrl = TextEditingController(text: 'Hyderabad');
    final stateCtrl = TextEditingController(text: 'Telangana');
    final postalCtrl = TextEditingController(text: '500081');
    bool isDefault = _savedAddresses.isEmpty;
    bool isSaving = false;
    String? dialogError;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add Delivery Address'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 450),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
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
                  TextField(
                    controller: labelCtrl,
                    decoration: const InputDecoration(
                        labelText:
                            'Label (e.g. Home, Office, Project Site A) *',
                        isDense: true),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: line1Ctrl,
                    decoration: const InputDecoration(
                        labelText: 'Address Line 1 (Street/Plot/Building) *',
                        isDense: true),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: line2Ctrl,
                    decoration: const InputDecoration(
                        labelText: 'Address Line 2 (Landmark / Area)',
                        isDense: true),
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
                              labelText: 'Postal Code *', isDense: true),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: const Text('Set as Default Address',
                        style: TextStyle(fontSize: 13)),
                    value: isDefault,
                    onChanged: (val) => setDialogState(() => isDefault = val),
                    contentPadding: EdgeInsets.zero,
                  ),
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
                  backgroundColor: AppTheme.primaryGreen,
                  foregroundColor: Colors.white),
              onPressed: isSaving
                  ? null
                  : () async {
                      if (labelCtrl.text.trim().isEmpty ||
                          line1Ctrl.text.trim().isEmpty) {
                        setDialogState(() => dialogError =
                            'Label and Address Line 1 are required.');
                        return;
                      }
                      setDialogState(() {
                        isSaving = true;
                        dialogError = null;
                      });
                      try {
                        final body = {
                          'label': labelCtrl.text.trim(),
                          'address_line1': line1Ctrl.text.trim(),
                          'address_line2': line2Ctrl.text.trim(),
                          'city': cityCtrl.text.trim(),
                          'state': stateCtrl.text.trim(),
                          'postal_code': postalCtrl.text.trim(),
                          'is_default': isDefault,
                        };
                        final res = await _api.createCustomerAddress(body);
                        if (ctx.mounted) Navigator.pop(ctx);
                        await _loadSavedAddresses();
                        if (res is Map && mounted) {
                          setState(() {
                            _selectedSavedAddress =
                                Map<String, dynamic>.from(res);
                            final line1 =
                                res['address_line1']?.toString() ?? '';
                            final city = res['city']?.toString() ?? '';
                            final postal = res['postal_code']?.toString() ?? '';
                            _addressCtrl.text = [line1, city, postal]
                                .where((s) => s.isNotEmpty)
                                .join(', ');
                          });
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
                  : const Text('Save & Use'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _cart.removeListener(_onCartChanged);
    _addressCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _onCartChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _revalidateCartSilently() async {
    if (_cart.isEmpty) return;
    setState(() {
      _isRevalidating = true;
      _error = null;
    });

    final payload = _cart.items.map((it) => it.toCheckoutJson()).toList();
    try {
      final res = await _api.revalidateCart(payload);
      if (mounted) {
        final quotesList =
            (res is Map && res['quotes'] is List) ? res['quotes'] as List : [];
        for (int i = 0; i < _cart.items.length && i < quotesList.length; i++) {
          final item = _cart.items[i];
          final q = quotesList[i];
          if (q is Map<String, dynamic>) {
            _cart.updateQuote(item.id, q);
          }
        }
        setState(() {
          _revalidationData = res is Map<String, dynamic> ? res : null;
          _revalidationIssues =
              (res is Map && res['issues'] is List) ? res['issues'] : [];
          _isRevalidating = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Revalidation failed: $e';
          _isRevalidating = false;
        });
      }
    }
  }

  Future<void> _updateItemQuantity(CartItem item, double newQuantity) async {
    if (newQuantity < item.moq) {
      final remove = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Remove Item?'),
          content: Text(
            '${item.listingTitle} has a minimum order quantity of ${item.moq.toInt()} ${item.pricingUnit}. Would you like to remove it from your cart?',
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remove'),
            ),
          ],
        ),
      );
      if (remove == true) {
        _cart.removeItem(item.id);
      }
      return;
    }

    _cart.updateQuantity(item.id, newQuantity);
    try {
      final quote = await _api.calculateQuote(
        listingId: item.listingId,
        quantity: newQuantity,
        selectedComponentIds: item.selectedComponentIds.toList(),
        customerInputs: item.customerInputs,
        deliveryDistanceKm: item.deliveryDistanceKm,
      );
      if (mounted) {
        _cart.updateQuote(item.id, quote);
      }
    } catch (_) {
      // Keep optimistic quantity if quote calculation fails
    }
  }

  Future<void> _processCheckout() async {
    if (_cart.isEmpty) return;
    if (_addressCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Please provide a valid delivery address');
      return;
    }

    setState(() {
      _isCheckingOut = true;
      _error = null;
    });

    final maxDistance = _cart.items.fold<double>(
        10.0,
        (prev, it) =>
            it.deliveryDistanceKm > prev ? it.deliveryDistanceKm : prev);
    final itemsPayload = _cart.items.map((it) => it.toCheckoutJson()).toList();
    final checkoutPayload = {
      'items': itemsPayload,
      'payment_method': _selectedPaymentMethod,
      'customer_notes': _notesCtrl.text.trim(),
      'delivery_address': {
        'full_address': _addressCtrl.text.trim(),
        'address_line1':
            _selectedSavedAddress?['address_line1'] ?? _addressCtrl.text.trim(),
        'city': _selectedSavedAddress?['city'] ?? 'Hyderabad',
        'state': _selectedSavedAddress?['state'] ?? 'Telangana',
        'postal_code': _selectedSavedAddress?['postal_code'] ?? '',
      },
      'delivery_distance_km': maxDistance,
    };

    try {
      final res = await _api.processCheckout(checkoutPayload);
      if (mounted) {
        final masterId = res['master_order_id']?.toString() ?? '';
        final subOrders = res['sub_orders'] as List<dynamic>? ?? [];
        final total =
            (res['grand_total'] as num?)?.toDouble() ?? _cart.estimatedTotal;

        _cart.clearCart();

        _showSuccessDialog(masterId, total, subOrders);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Checkout failed: $e';
          _isCheckingOut = false;
        });
      }
    }
  }

  void _showSuccessDialog(
      String masterId, double total, List<dynamic> subOrders) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.check_circle, color: Colors.green, size: 28),
            SizedBox(width: 10),
            Text('Order Confirmed!'),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'Your multi-vendor checkout was processed successfully!'),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.green.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Master Order Reference:',
                        style: TextStyle(
                            fontSize: 12, color: Colors.green.shade800)),
                    Text(masterId,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            fontFamily: 'monospace')),
                    const SizedBox(height: 6),
                    Text('Total Paid: ₹${total.toStringAsFixed(2)}',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15)),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text('Independent Vendor Sub-Orders (${subOrders.length}):',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 8),
              ...subOrders.map((so) {
                final vTitle = so['listing_title'] ?? 'Vendor Order';
                final sTotal = (so['total_amount'] as num?)?.toDouble() ?? 0.0;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                          child: Text('• $vTitle',
                              style: const TextStyle(fontSize: 13))),
                      Text('₹${sTotal.toStringAsFixed(2)}',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13)),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 12),
              const Text(
                'Each vendor will independently confirm, pack, and dispatch their portion of the order with dedicated live tracking.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pop(context); // return to home/catalog
            },
            child: const Text('Continue Browsing'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryColor,
                foregroundColor: Colors.white),
            icon: const Icon(Icons.location_on_outlined, size: 16),
            onPressed: () {
              Navigator.pop(ctx);
              final firstSubOrder =
                  subOrders.isNotEmpty ? subOrders.first : null;
              final firstSubId = firstSubOrder != null
                  ? (firstSubOrder['id']?.toString() ?? '')
                  : '';
              final firstSubTitle = firstSubOrder != null
                  ? (firstSubOrder['listing_title']?.toString() ??
                      'Order Tracking')
                  : 'Order Tracking';
              if (firstSubId.isNotEmpty) {
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                    builder: (_) => OrderDynamicTrackingScreen(
                      order: firstSubOrder is Map<String, dynamic>
                          ? firstSubOrder
                          : {
                              'id': firstSubId,
                              'listing_title': firstSubTitle,
                            },
                    ),
                  ),
                );
              } else {
                Navigator.pop(context);
              }
            },
            label: const Text('Track Live Order'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 768;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Your Multi-Vendor Cart'),
        actions: [
          if (_cart.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: 'Clear Cart',
              onPressed: () {
                _cart.clearCart();
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Cart cleared')));
              },
            ),
        ],
      ),
      body: _cart.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.shopping_cart_outlined,
                      size: 64, color: Colors.grey.shade400),
                  const SizedBox(height: 16),
                  const Text('Your cart is empty',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  const Text(
                      'Browse services and configure dynamic packages to add items.',
                      style: TextStyle(color: Colors.grey)),
                  const SizedBox(height: 20),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Browse Catalogue'),
                  ),
                ],
              ),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: ResponsiveRowColumn(
                isColumn: isMobile,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 24,
                children: [
                  Expanded(
                    flex: 3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildCartItemsList(),
                        _buildIncidentSupportBanner(),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: _buildCheckoutSummaryCard(),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildCartItemsList() {
    final groups = _cart.itemsByVendor;

    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      children: [
        if (_revalidationIssues.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.shade300),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.warning_amber_rounded,
                        color: Colors.amber, size: 20),
                    SizedBox(width: 8),
                    Text('Cart Availability Updates',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14)),
                  ],
                ),
                const SizedBox(height: 6),
                ..._revalidationIssues.map((iss) => Text(
                    '• ${(iss as Map)['message'] ?? ''}',
                    style: const TextStyle(fontSize: 12))),
              ],
            ),
          ),
        ],
        ...groups.entries.map((entry) {
          final vendorItems = entry.value;
          final vendorName = vendorItems.first.vendorName.isNotEmpty
              ? vendorItems.first.vendorName
              : 'Vendor Consignment';

          return Card(
            margin: const EdgeInsets.only(bottom: 16),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Colors.grey.shade300)),
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.storefront_outlined,
                          size: 20, color: Colors.indigo),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          vendorName,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: Colors.indigo),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                            color: Colors.indigo.shade50,
                            borderRadius: BorderRadius.circular(4)),
                        child: Text('${vendorItems.length} item(s)',
                            style: TextStyle(
                                fontSize: 11, color: Colors.indigo.shade800)),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  ...vendorItems.map((item) => _buildCartItemTile(item)),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildCartItemTile(CartItem item) {
    final quote = item.latestQuote;
    final itemTotal = (quote?['grand_total'] as num?)?.toDouble() ??
        (item.quantity * item.unitPrice);
    final compCosts = quote?['component_costs'] as Map<String, dynamic>? ?? {};

    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.listingTitle,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14)),
                    const SizedBox(height: 2),
                    Text(
                      '${item.quantity.toInt()} ${item.pricingUnit} @ ₹${item.unitPrice.toStringAsFixed(2)}/${item.pricingUnit}',
                      style:
                          TextStyle(fontSize: 12, color: Colors.grey.shade600),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 18, color: Colors.red),
                tooltip: 'Remove',
                onPressed: () => _cart.removeItem(item.id),
              ),
            ],
          ),
          if (compCosts.isNotEmpty ||
              item.selectedComponents
                  .any((c) => c['provision_mode'] == 'CUSTOMER_ARRANGED')) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ...compCosts.entries.map((e) {
                  return Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Colors.blue.shade200),
                    ),
                    child: Text(
                      '+ ${e.key}: ₹${(e.value as num).toStringAsFixed(2)}',
                      style:
                          TextStyle(fontSize: 11, color: Colors.blue.shade800),
                    ),
                  );
                }),
                ...item.selectedComponents
                    .where((c) => c['provision_mode'] == 'CUSTOMER_ARRANGED')
                    .map((c) => Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.teal.shade50,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: Colors.teal.shade300),
                          ),
                          child: Text(
                            '• ${c['name'] ?? c['code'] ?? 'Service'}: Self-Arranged (₹0)',
                            style: TextStyle(
                                fontSize: 11,
                                color: Colors.teal.shade900,
                                fontWeight: FontWeight.bold),
                          ),
                        )),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.remove_circle_outline, size: 20),
                    onPressed: () =>
                        _updateItemQuantity(item, item.quantity - 1),
                  ),
                  Text('${item.quantity.toInt()}',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline, size: 20),
                    onPressed: () =>
                        _updateItemQuantity(item, item.quantity + 1),
                  ),
                ],
              ),
              Text(
                '₹${itemTotal.toStringAsFixed(2)}',
                style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: Colors.green),
              ),
            ],
          ),
          const Divider(),
        ],
      ),
    );
  }

  Widget _buildCheckoutSummaryCard() {
    final total = _cart.estimatedTotal;
    double baseMaterialTotal = 0.0;
    double servicesTotal = 0.0;
    double platformFeeTotal = 0.0;
    double taxesTotal = 0.0;

    for (var it in _cart.items) {
      final q = it.latestQuote;
      if (q != null) {
        baseMaterialTotal += (q['base_material_price'] as num?)?.toDouble() ??
            (it.quantity * it.unitPrice);
        final compCosts = q['component_costs'] as Map<String, dynamic>? ?? {};
        for (var c in compCosts.values) {
          if (c is num) servicesTotal += c.toDouble();
        }
        final surcharges = q['surcharges'] as Map<String, dynamic>? ?? {};
        for (var s in surcharges.values) {
          if (s is num) servicesTotal += s.toDouble();
        }
        platformFeeTotal += (q['platform_fee'] as num?)?.toDouble() ?? 0.0;
        taxesTotal += (q['tax_amount'] as num?)?.toDouble() ?? 0.0;
      } else {
        baseMaterialTotal += it.quantity * it.unitPrice;
      }
    }

    return Card(
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.grey.shade300)),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('Checkout & Delivery Details',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const Spacer(),
                TextButton.icon(
                  style: TextButton.styleFrom(
                      foregroundColor: AppTheme.primaryGreen,
                      padding: EdgeInsets.zero),
                  icon: const Icon(Icons.add_location_alt_outlined, size: 16),
                  label: const Text('+ New Address',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  onPressed: _showAddNewAddressDialog,
                ),
              ],
            ),
            const Divider(height: 16),
            if (_savedAddresses.isNotEmpty) ...[
              DropdownButtonFormField<Map<String, dynamic>>(
                initialValue: _selectedSavedAddress,
                decoration: const InputDecoration(
                  labelText: 'Select Saved Address',
                  isDense: true,
                  prefixIcon: Icon(Icons.bookmark_outline, size: 18),
                ),
                items: _savedAddresses.map((a) {
                  final addr = a as Map<String, dynamic>;
                  final label = addr['label'] ?? 'Address';
                  final line1 = addr['address_line1'] ?? '';
                  final isDef = addr['is_default'] == true;
                  return DropdownMenuItem(
                    value: addr,
                    child: Text('$label${isDef ? " (Default)" : ""}: $line1',
                        overflow: TextOverflow.ellipsis),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _selectedSavedAddress = val;
                      final line1 = val['address_line1']?.toString() ?? '';
                      final city = val['city']?.toString() ?? '';
                      final postal = val['postal_code']?.toString() ?? '';
                      _addressCtrl.text = [line1, city, postal]
                          .where((s) => s.isNotEmpty)
                          .join(', ');
                    });
                  }
                },
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _addressCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Delivery Address *',
                hintText: 'Enter site address or road landmark',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notesCtrl,
              decoration: const InputDecoration(
                labelText: 'Site Delivery Notes',
                hintText: 'e.g. Call driver before entering gate',
                isDense: true,
              ),
            ),
            const SizedBox(height: 16),
            const Text('Safe Payment Method',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _selectedPaymentMethod,
              decoration: const InputDecoration(isDense: true),
              items: const [
                DropdownMenuItem(
                    value: 'UPI', child: Text('Instant UPI (GPay / PhonePe)')),
                DropdownMenuItem(
                    value: 'CARD', child: Text('Credit / Debit Card')),
                DropdownMenuItem(
                    value: 'NET_BANKING', child: Text('Net Banking')),
                DropdownMenuItem(
                    value: 'ESCROW_WALLET',
                    child: Text('DODO Universe Escrow Wallet')),
              ],
              onChanged: (val) {
                if (val != null) setState(() => _selectedPaymentMethod = val);
              },
            ),
            const Divider(height: 24),
            const Text('Payment Summary',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Items Subtotal:',
                    style:
                        TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
                Text('₹${baseMaterialTotal.toStringAsFixed(2)}',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500)),
              ],
            ),
            if (servicesTotal > 0) ...[
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Services & Logistics:',
                      style: TextStyle(
                          fontSize: 13, color: AppTheme.textSecondary)),
                  Text('+ ₹${servicesTotal.toStringAsFixed(2)}',
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w500)),
                ],
              ),
            ],
            if (platformFeeTotal > 0) ...[
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Platform Escrow & Quality Fee (5%):',
                      style: TextStyle(
                          fontSize: 13, color: AppTheme.textSecondary)),
                  Text('₹${platformFeeTotal.toStringAsFixed(2)}',
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w500)),
                ],
              ),
            ],
            if (taxesTotal > 0) ...[
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Estimated Taxes & GST (5%):',
                      style: TextStyle(
                          fontSize: 13, color: AppTheme.textSecondary)),
                  Text('₹${taxesTotal.toStringAsFixed(2)}',
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w500)),
                ],
              ),
            ],
            const Divider(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Estimated Grand Total',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                Text('₹${total.toStringAsFixed(2)}',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                        color: Colors.green)),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.green.shade200),
              ),
              child: const Row(
                children: [
                  Icon(Icons.verified_user_outlined,
                      size: 16, color: Colors.green),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Protected by DODO Universe Escrow & Incident Support',
                      style: TextStyle(
                          fontSize: 11,
                          color: Colors.green,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(_error!,
                    style: const TextStyle(color: Colors.red, fontSize: 12)),
              ),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed:
                    _isCheckingOut || _isRevalidating ? null : _processCheckout,
                icon: const Icon(Icons.lock_outline, size: 18),
                label: _isCheckingOut
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Pay & Place Orders',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIncidentSupportBanner() {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.orange.shade50.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.orange.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.orange.shade100,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(Icons.car_repair,
                    color: Colors.orange, size: 20),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Incident Support Available',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: Colors.black87),
                    ),
                    Text(
                      'Emergency mechanic, towing & parts assistance available during order transit.',
                      style: TextStyle(fontSize: 11, color: Colors.black54),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: const Icon(Icons.emergency_outlined, size: 16),
              label: const Text('View Support Options',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              style: TextButton.styleFrom(
                foregroundColor: Colors.orange.shade900,
                backgroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                  side: BorderSide(color: Colors.orange.shade300),
                ),
              ),
              onPressed: _showIncidentSupportInfoDialog,
            ),
          ),
        ],
      ),
    );
  }

  void _showIncidentSupportInfoDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.shield_outlined, color: Colors.orange),
            SizedBox(width: 8),
            Text('Incident Support Services',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          ],
        ),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'DODO Universe provides on-demand incident support services mapped to your active material transit lines:',
              style: TextStyle(fontSize: 13, height: 1.4),
            ),
            SizedBox(height: 12),
            Text(
                '• 🔧 Mechanic Assistance: On-road breakdown diagnosis and on-site repair.',
                style: TextStyle(fontSize: 12)),
            SizedBox(height: 6),
            Text(
                '• 🚛 Emergency Towing: Heavy-duty and flatbed recovery assistance.',
                style: TextStyle(fontSize: 12)),
            SizedBox(height: 6),
            Text(
                '• ⚙️ Spare Parts Assistance: Rapid dispatch of replacement fittings.',
                style: TextStyle(fontSize: 12)),
            SizedBox(height: 12),
            Text(
              'Note: Incident assistance is a separate on-demand booking service available on your Order Tracking screen and will never alter your current order pricing or vendor invoice.',
              style: TextStyle(
                  fontSize: 11,
                  color: Colors.grey,
                  fontStyle: FontStyle.italic),
            ),
          ],
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryColor,
                foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }
}

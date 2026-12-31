import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/auth/guest_auth_guard.dart';
import '../../core/cart/cart_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/category_visuals.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../core/widgets/shared_location_picker.dart';
import '../catalog/alternative_vendors_sheet.dart';
import 'order_success_screen.dart';

class MultiVendorCartScreen extends StatefulWidget {
  final VoidCallback? onBrowseCatalog;
  final ApiClient? apiClient;

  const MultiVendorCartScreen({
    super.key,
    this.onBrowseCatalog,
    this.apiClient,
  });

  @override
  State<MultiVendorCartScreen> createState() => _MultiVendorCartScreenState();
}

class _MultiVendorCartScreenState extends State<MultiVendorCartScreen>
    with AutoRefreshMixin<MultiVendorCartScreen> {
  final _cart = CartService.instance;
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  final _addressCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  List<dynamic> _savedAddresses = [];
  Map<String, dynamic>? _selectedSavedAddress;
  bool _loadingAddresses = false;

  bool _isRevalidating = false;
  bool _revalidationFailed = false;
  bool _isCheckingOut = false;
  String? _error;
  String? _checkoutIdempotencyKey;
  List<dynamic> _revalidationIssues = [];
  Map<String, dynamic>? _revalidationData;

  String _selectedPaymentMethod = 'UPI';

  @override
  Set<SyncTopic> get syncTopics => const {SyncTopic.addresses};

  @override
  Future<void> onAutoRefresh({required bool silent}) async {
    await _loadSavedAddresses(force: false, revalidateAfter: true);
  }

  bool get _hasBlockingIssues {
    if (_revalidationFailed) return true;
    if (_revalidationData?['is_valid'] == false) return true;
    for (final raw in _revalidationIssues) {
      if (raw is Map) {
        if (raw['blocking'] == true || raw['is_blocking'] == true) return true;
        final sev = (raw['severity'] ?? raw['level'] ?? raw['type'] ?? '')
            .toString()
            .toLowerCase();
        if (sev == 'error' || sev == 'blocking' || sev == 'critical') {
          return true;
        }
        final code = (raw['code'] ?? '').toString().toUpperCase();
        if (code == 'INSUFFICIENT_STOCK' ||
            code == 'OUT_OF_STOCK' ||
            code == 'STOCK_NOT_CONFIGURED' ||
            code == 'RENTAL_WINDOW_UNAVAILABLE' ||
            code == 'MOQ_VIOLATION' ||
            code == 'MAX_QTY_EXCEEDED' ||
            code == 'WHOLE_LOTS_REQUIRED' ||
            code == 'INVALID_QTY_STEP') {
          return true;
        }
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _cart.addListener(_onCartChanged);
    _loadSavedAddresses(revalidateAfter: true);
  }

  @override
  void dispose() {
    _cart.removeListener(_onCartChanged);
    _addressCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _onCartChanged() {
    _checkoutIdempotencyKey = null;
    if (mounted) setState(() {});
  }

  String _formatAddress(Map<String, dynamic> addr) {
    final full = addr['full_address']?.toString().trim() ?? '';
    if (full.isNotEmpty) {
      return full;
    }
    final line1 = addr['address_line1']?.toString().trim() ?? '';
    final line2 = addr['address_line2']?.toString().trim() ??
        addr['landmark']?.toString().trim() ??
        '';
    final city = addr['city']?.toString().trim() ?? '';
    final state = addr['state']?.toString().trim() ?? '';
    final postal = addr['postal_code']?.toString().trim() ?? '';
    return [line1, line2, city, state, postal]
        .where((s) => s.isNotEmpty)
        .join(', ');
  }

  Future<void> _loadSavedAddresses({
    bool force = false,
    bool revalidateAfter = false,
  }) async {
    if (!GuestAuthGuard.isAuthenticated()) {
      if (mounted) {
        setState(() => _loadingAddresses = false);
      }
      return;
    }
    if (_savedAddresses.isEmpty) {
      setState(() => _loadingAddresses = true);
    }
    try {
      final res =
          await DataSyncService.instance.fetchAddresses(_api, force: force);
      if (!mounted) return;
      String resolvedAddress = _addressCtrl.text.trim();
      Map<String, dynamic>? selected = _selectedSavedAddress;
      if (res.isNotEmpty) {
        final def = res.firstWhere(
          (a) => a['is_default'] == true,
          orElse: () => res.first,
        );
        selected = def;
        resolvedAddress = _formatAddress(def);
      }
      setState(() {
        _savedAddresses = res;
        _selectedSavedAddress = selected;
        _addressCtrl.text = resolvedAddress;
        _loadingAddresses = false;
      });
      if (revalidateAfter) {
        await _revalidateCartSilently();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingAddresses = false);
        if (revalidateAfter) {
          await _revalidateCartSilently();
        }
      }
    }
  }

  Future<void> _showAddressPickerSheet() async {
    if (!GuestAuthGuard.isAuthenticated()) {
      final ok = await GuestAuthGuard.requireAuth(
        context,
        actionDescription: 'select or add a delivery address',
      );
      if (!ok || !mounted) return;
      await _loadSavedAddresses(force: true, revalidateAfter: true);
      if (!mounted) return;
    }
    if (_savedAddresses.isEmpty) {
      await _showAddNewAddressDialog();
      return;
    }

    await showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Select Delivery Address',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 17,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _showAddNewAddressDialog();
                    },
                    icon: const Icon(Icons.add_location_alt_outlined,
                        size: 16, color: AppTheme.primaryGreen),
                    label: const Text(
                      'Add New',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryGreen,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _savedAddresses.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, index) {
                    final raw = _savedAddresses[index];
                    if (raw is! Map) return const SizedBox.shrink();
                    final addr = Map<String, dynamic>.from(raw);
                    final isSelected = _selectedSavedAddress?['id'] != null &&
                        _selectedSavedAddress?['id'] == addr['id'];
                    final label = addr['label']?.toString() ?? 'Address';
                    final formatted = _formatAddress(addr);
                    final isDef = addr['is_default'] == true;

                    return InkWell(
                      onTap: () {
                        setState(() {
                          _selectedSavedAddress = addr;
                          _addressCtrl.text = formatted;
                          _error = null;
                        });
                        Navigator.pop(ctx);
                        _revalidateCartSilently();
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? AppTheme.primaryGreenLight
                              : AppTheme.surfaceWhite,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isSelected
                                ? AppTheme.primaryGreen
                                : AppTheme.borderSubtle,
                            width: isSelected ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isSelected
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_off,
                              color: isSelected
                                  ? AppTheme.primaryGreen
                                  : AppTheme.textMuted,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        label,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                          color: AppTheme.textPrimary,
                                        ),
                                      ),
                                      if (isDef) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AppTheme.primaryGreenLight,
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: const Text(
                                            'Default',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.primaryGreenDark,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    formatted,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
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
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAddNewAddressDialog() async {
    final labelCtrl = TextEditingController();
    final line1Ctrl = TextEditingController();
    final line2Ctrl = TextEditingController();
    final cityCtrl = TextEditingController();
    final stateCtrl = TextEditingController();
    final postalCtrl = TextEditingController();
    double? selectedLat;
    double? selectedLng;
    bool isDefault = _savedAddresses.isEmpty;
    bool isSaving = false;
    String? dialogError;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: AppTheme.surfaceWhite,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text(
            'Add Delivery Address',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (dialogError != null)
                    Container(
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.black, width: 1.5),
                      ),
                      child: Text(
                        dialogError!,
                        style: const TextStyle(
                            color: AppTheme.errorRed, fontSize: 12),
                      ),
                    ),
                  SharedLocationPicker(
                    searchHint: 'Search area, street, landmark, or PIN...',
                    onLocationChanged: (loc) {
                      setDialogState(() {
                        selectedLat = loc.latitude;
                        selectedLng = loc.longitude;
                        if (loc.addressLine1.isNotEmpty &&
                            line1Ctrl.text.trim().isEmpty) {
                          line1Ctrl.text = loc.addressLine1;
                        }
                        if (loc.city.isNotEmpty) cityCtrl.text = loc.city;
                        if (loc.state.isNotEmpty) stateCtrl.text = loc.state;
                        if (loc.postalCode.isNotEmpty) {
                          postalCtrl.text = loc.postalCode;
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: labelCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Label *',
                      hintText: 'e.g. Home, Office, Site A',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: line1Ctrl,
                    decoration: const InputDecoration(
                      labelText: 'Address Line 1 *',
                      hintText: 'Plot / Building / Street',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: line2Ctrl,
                    decoration: const InputDecoration(
                      labelText: 'Address Line 2',
                      hintText: 'Landmark / Area (Optional)',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: cityCtrl,
                          decoration: const InputDecoration(
                            labelText: 'City *',
                            hintText: 'City',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: stateCtrl,
                          decoration: const InputDecoration(
                            labelText: 'State (Optional)',
                            hintText: 'State',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: postalCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Postal Code *',
                      hintText: 'PIN / Postal Code',
                      isDense: true,
                    ),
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
              onPressed: isSaving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel',
                  style: TextStyle(color: AppTheme.textSecondary)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
                elevation: 0,
              ),
              onPressed: isSaving
                  ? null
                  : () async {
                      if (isSaving) return;
                      final Map<String, dynamic> body;
                      try {
                        body = ApiClient.buildCustomerAddressPayload(
                          label: labelCtrl.text,
                          line1: line1Ctrl.text,
                          line2: line2Ctrl.text,
                          city: cityCtrl.text,
                          state: stateCtrl.text,
                          postalCode: postalCtrl.text,
                          latitude: selectedLat,
                          longitude: selectedLng,
                          isDefault: isDefault,
                        );
                      } on FormatException catch (e) {
                        setDialogState(() => dialogError = e.message);
                        return;
                      }
                      setDialogState(() {
                        isSaving = true;
                        dialogError = null;
                      });
                      try {
                        final res = await _api.createCustomerAddress(body);
                        if (res is! Map ||
                            (res['id']?.toString().trim().isEmpty ?? true)) {
                          throw Exception(
                              'Server did not return a saved address ID.');
                        }
                        final saved = Map<String, dynamic>.from(res);
                        await _loadSavedAddresses(force: true);
                        if (_savedAddresses.isNotEmpty) {
                          DataSyncService.instance.updateAddressesCache(
                            _savedAddresses
                                .whereType<Map>()
                                .map((e) => Map<String, dynamic>.from(e))
                                .toList(),
                          );
                        }
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          setState(() {
                            _selectedSavedAddress = saved;
                            _addressCtrl.text = _formatAddress(saved);
                            _error = null;
                          });
                          _revalidateCartSilently();
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          setDialogState(() {
                            isSaving = false;
                            dialogError =
                                e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Save & Use'),
            ),
          ],
        ),
      ),
    );
  }

  List<Map<String, dynamic>> _buildCartItemsPayload() {
    final address = _addressCtrl.text.trim();
    return _cart.buildStackCheckoutItems().map((json) {
      if (address.isNotEmpty) {
        final rawInputs = json['customer_inputs'];
        final inputs = rawInputs is Map
            ? Map<String, dynamic>.from(rawInputs)
            : <String, dynamic>{};
        final existing = inputs['delivery_address']?.toString().trim() ?? '';
        if (existing.isEmpty) {
          inputs['delivery_address'] = address;
        }
        json['customer_inputs'] = inputs;
      }
      return json;
    }).toList();
  }

  Future<void> _revalidateCartSilently() async {
    if (_cart.isEmpty) return;
    setState(() {
      _isRevalidating = true;
      _revalidationFailed = false;
      _error = null;
    });

    final payload = _buildCartItemsPayload();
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
          _revalidationFailed = false;
          _isRevalidating = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _revalidationFailed = true;
          _error =
              'Unable to verify cart stock & prices right now. Tap Retry before checkout.';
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
          backgroundColor: AppTheme.surfaceWhite,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Remove Item?'),
          content: Text(
            '${item.listingTitle} has a minimum order quantity of ${item.moq.toInt()} ${item.pricingUnit}. Would you like to remove it from your cart?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel',
                  style: TextStyle(color: AppTheme.textSecondary)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.errorRed,
                foregroundColor: Colors.white,
              ),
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
        customerArrangedComponentIds:
            item.customerArrangedComponentIds.toList(),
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
    if (!GuestAuthGuard.isAuthenticated()) {
      final ok = await GuestAuthGuard.requireAuth(
        context,
        actionDescription: 'complete checkout and place your order',
      );
      if (!ok || !mounted) return;
      await _loadSavedAddresses(force: true, revalidateAfter: true);
      if (!mounted) return;
    }
    if (_hasBlockingIssues) {
      setState(() => _error =
          'Please resolve the cart issues above before confirming your order.');
      return;
    }

    final addressText = _addressCtrl.text.trim();
    if (addressText.isEmpty) {
      setState(() => _error =
          'Please select or add a delivery address before placing your order.');
      await _showAddressPickerSheet();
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
    _checkoutIdempotencyKey ??= 'chk_${DateTime.now().microsecondsSinceEpoch}';
    final isOnlinePayment = _selectedPaymentMethod == 'UPI' ||
        _selectedPaymentMethod == 'CARD' ||
        _selectedPaymentMethod == 'NET_BANKING';
    final itemsPayload = _buildCartItemsPayload();
    final checkoutPayload = {
      'items': itemsPayload,
      'payment_method': _selectedPaymentMethod,
      'await_online_payment': isOnlinePayment,
      'idempotency_key': _checkoutIdempotencyKey,
      'customer_notes': _notesCtrl.text.trim(),
      'delivery_address': {
        if (_selectedSavedAddress?['id'] != null)
          'address_id': _selectedSavedAddress!['id'].toString(),
        if (_selectedSavedAddress?['label'] != null)
          'label': _selectedSavedAddress!['label'].toString(),
        'full_address': addressText,
        'address_line1': _selectedSavedAddress?['address_line1']?.toString() ??
            _selectedSavedAddress?['full_address']?.toString() ??
            addressText,
        'city': _selectedSavedAddress?['city']?.toString() ?? '',
        'state': _selectedSavedAddress?['state']?.toString() ?? '',
        'postal_code': _selectedSavedAddress?['postal_code']?.toString() ?? '',
        if (_selectedSavedAddress?['latitude'] != null)
          'latitude': _selectedSavedAddress!['latitude'],
        if (_selectedSavedAddress?['longitude'] != null)
          'longitude': _selectedSavedAddress!['longitude'],
      },
      'delivery_distance_km': maxDistance,
    };

    try {
      final res = await _api.processCheckout(checkoutPayload);
      if (!mounted) return;

      final masterId = res['master_order_id']?.toString() ?? '';
      final subOrders = res['sub_orders'] as List<dynamic>? ?? [];
      final total =
          (res['grand_total'] as num?)?.toDouble() ?? _cart.estimatedTotal;
      final orderStatus = res['status']?.toString();
      final paymentStatus = res['payment_status']?.toString();

      _cart.clearCart();
      _checkoutIdempotencyKey = null;
      DataSyncService.instance.invalidate(const [
        SyncTopic.orders,
        SyncTopic.notifications,
        SyncTopic.vendorOrders,
      ]);

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => OrderSuccessScreen(
            masterOrderId: masterId,
            grandTotal: total,
            deliveryAddress: addressText,
            subOrders: subOrders,
            orderStatus: orderStatus,
            paymentStatus: paymentStatus,
            paymentMethod: _selectedPaymentMethod,
          ),
        ),
      );
    } on ApiException catch (e) {
      if (mounted) {
        if (e.statusCode == 409) {
          _checkoutIdempotencyKey = null;
          setState(() {
            _error = e.message;
            _isCheckingOut = false;
          });
          await _revalidateCartSilently();
        } else {
          setState(() {
            _error = e.message;
            _isCheckingOut = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error =
              'Checkout failed: ${e.toString().replaceAll('Exception: ', '')}';
          _isCheckingOut = false;
        });
      }
    }
  }

  Future<void> _openAlternativesForCartItem(CartItem item) async {
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: AlternativeVendorsSheet(
          sourceListingId: item.listingId,
          listingTitle: item.listingTitle,
          requestedQty: item.quantity,
          pricingUnit: item.pricingUnit,
          selectedComponentIds: item.selectedComponentIds.toList(),
          deliveryDistanceKm: item.deliveryDistanceKm,
          customerLat: (_selectedSavedAddress?['latitude'] as num?)?.toDouble(),
          customerLng:
              (_selectedSavedAddress?['longitude'] as num?)?.toDouble(),
          apiClient: _api,
          onSelectVendor: (alt) {
            final listing = alt['listing'] is Map
                ? Map<String, dynamic>.from(alt['listing'] as Map)
                : <String, dynamic>{};
            final newListingId = listing['id']?.toString() ?? '';
            if (newListingId.isEmpty) return;

            final newAvail = (listing['available_stock'] as num?)?.toDouble() ??
                (alt['available_qty'] as num?)?.toDouble();
            final newMode =
                listing['stock_tracking_mode']?.toString() ?? 'tracked';
            final newMoq =
                (listing['min_order_quantity'] as num?)?.toDouble() ?? 1.0;
            final newMax = (listing['max_order_quantity'] as num?)?.toDouble();
            var targetQty = item.quantity < newMoq ? newMoq : item.quantity;
            if (newMode == 'tracked' &&
                newAvail != null &&
                targetQty > newAvail) {
              targetQty = newAvail;
            }
            if (newMax != null && newMax > 0 && targetQty > newMax) {
              targetQty = newMax;
            }

            final altComps = (alt['components'] as List? ?? [])
                .whereType<Map>()
                .map((c) => Map<String, dynamic>.from(c))
                .toList();
            final selIds = <String>{};
            final selComps = <Map<String, dynamic>>[];
            for (final c in altComps) {
              final cid = (c['component_id'] ?? c['id'] ?? '').toString();
              if (item.selectedComponentIds.contains(cid) ||
                  c['is_mandatory'] == true) {
                if (cid.isNotEmpty) selIds.add(cid);
                selComps.add(c);
              }
            }

            final replacement = CartItem(
              id: '${newListingId}_${DateTime.now().millisecondsSinceEpoch}',
              listingId: newListingId,
              listingTitle: listing['title']?.toString() ?? item.listingTitle,
              vendorId: listing['vendor_id']?.toString() ?? '',
              vendorName:
                  (alt['vendor_business_name'] ?? 'Eligible Vendor').toString(),
              quantity: targetQty,
              unitPrice: (alt['unit_price'] as num?)?.toDouble() ??
                  (listing['unit_price'] as num?)?.toDouble() ??
                  item.unitPrice,
              moq: newMoq > 0 ? newMoq : 1.0,
              maxOrderQuantity: newMax,
              availableStock: newAvail,
              stockTrackingMode: newMode,
              quantityStep:
                  (listing['quantity_step'] as num?)?.toDouble() ?? 1.0,
              categoryId: listing['category_id']?.toString() ?? item.categoryId,
              listingType:
                  listing['listing_type']?.toString() ?? item.listingType,
              pricingUnit:
                  listing['pricing_unit']?.toString() ?? item.pricingUnit,
              selectedComponentIds: selIds,
              selectedComponents: selComps,
              customerInputs: Map<String, dynamic>.from(item.customerInputs),
              deliveryDistanceKm: item.deliveryDistanceKm,
            );
            _cart.replaceItem(item.id, replacement);
            _revalidateCartSilently();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 768;

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppTheme.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          _cart.isEmpty ? 'Your Cart' : 'Cart (${_cart.itemCount})',
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 18,
            color: AppTheme.textPrimary,
          ),
        ),
        actions: [
          if (_cart.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined,
                  color: AppTheme.textSecondary),
              tooltip: 'Clear Cart',
              onPressed: () {
                _cart.clearCart();
                DataSyncService.instance.invalidate(const [
                  SyncTopic.orders,
                  SyncTopic.notifications,
                  SyncTopic.vendorOrders,
                ]);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Cart cleared'),
                    backgroundColor: AppTheme.primaryGreen,
                  ),
                );
              },
            ),
        ],
      ),
      body: _cart.isEmpty
          ? EmptyStateView(
              icon: Icons.shopping_cart_outlined,
              title: 'Your cart is empty',
              subtitle:
                  'Browse materials and services to add items to your cart.',
              actionLabel: 'Browse Catalogue',
              actionIcon: Icons.explore_outlined,
              onAction: () {
                Navigator.pop(context, 'browse');
                widget.onBrowseCatalog?.call();
              },
            )
          : SingleChildScrollView(
              child: ResponsiveContainer(
                maxWidth: 1200,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildCompactDeliveryAddressBar(),
                    const SizedBox(height: 14),
                    if (isMobile)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildCartItemsList(),
                          _buildCheckoutSummaryCard(),
                        ],
                      )
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: _buildCartItemsList(),
                          ),
                          const SizedBox(width: 20),
                          Expanded(
                            flex: 2,
                            child: _buildCheckoutSummaryCard(),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
      bottomNavigationBar: _cart.isEmpty ? null : _buildStickyCheckoutBar(),
    );
  }

  Widget _buildCompactDeliveryAddressBar() {
    final hasAddress = _addressCtrl.text.trim().isNotEmpty;
    final label = _selectedSavedAddress?['label']?.toString() ?? 'Deliver to';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppTheme.black,
          width: hasAddress ? 1.0 : 1.5,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppTheme.primaryGreenLight,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.location_on_rounded,
              size: 18,
              color: AppTheme.primaryGreen,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _loadingAddresses
                ? const Text(
                    'Loading saved addresses...',
                    style:
                        TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hasAddress ? 'Deliver to · $label' : 'Delivery Address',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hasAddress
                            ? _addressCtrl.text.trim()
                            : 'Select or add a delivery address to continue',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: hasAddress
                              ? AppTheme.textPrimary
                              : AppTheme.primaryGreenDark,
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: _showAddressPickerSheet,
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.primaryGreen,
              backgroundColor: AppTheme.primaryGreenLight,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(
              hasAddress ? 'Change >' : '+ Add',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 12,
                color: AppTheme.primaryGreenDark,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCartItemsList() {
    final groups = _cart.itemsByVendor;

    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      children: [
        if (_revalidationIssues.isNotEmpty || _revalidationFailed) ...[
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: _hasBlockingIssues ? AppTheme.errorBg : AppTheme.infoBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _hasBlockingIssues
                    ? AppTheme.errorBorder
                    : AppTheme.infoBorder,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _hasBlockingIssues
                          ? Icons.error_outline_rounded
                          : Icons.info_outline_rounded,
                      color: _hasBlockingIssues
                          ? AppTheme.errorRed
                          : AppTheme.infoBlue,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _hasBlockingIssues
                            ? 'Action Required Before Checkout'
                            : 'Cart Updates',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: _hasBlockingIssues
                              ? AppTheme.errorRed
                              : AppTheme.infoBlue,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ..._revalidationIssues.map((iss) {
                  final issMap = iss is Map ? iss : const {};
                  final code = (issMap['code'] ?? '').toString().toUpperCase();
                  final msg =
                      (iss is Map ? iss['message'] : iss)?.toString() ?? '';
                  final lId = (issMap['listing_id'] ?? '').toString();
                  final matchedItem = lId.isNotEmpty
                      ? _cart.items
                          .where((it) => it.listingId == lId)
                          .firstOrNull
                      : null;
                  final isStockIssue = code == 'INSUFFICIENT_STOCK' ||
                      code == 'OUT_OF_STOCK' ||
                      code == 'STOCK_NOT_CONFIGURED';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '• $msg',
                          style: TextStyle(
                            fontSize: 12,
                            color: _hasBlockingIssues
                                ? AppTheme.errorRed
                                : AppTheme.textPrimary,
                          ),
                        ),
                        if (isStockIssue && matchedItem != null) ...[
                          const SizedBox(height: 4),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.primaryGreenDark,
                              side: const BorderSide(
                                  color: AppTheme.primaryGreen),
                              backgroundColor: AppTheme.white,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () =>
                                _openAlternativesForCartItem(matchedItem),
                            icon:
                                const Icon(Icons.storefront_outlined, size: 15),
                            label: const Text(
                              'Find Alternative Vendor',
                              style: TextStyle(
                                  fontSize: 11.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                }),
                if (_revalidationFailed) ...[
                  Text(
                    _error ??
                        'Unable to verify cart stock & prices right now. Tap Retry before checkout.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.errorRed,
                    ),
                  ),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: _revalidateCartSilently,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry Verification'),
                  ),
                ],
              ],
            ),
          ),
        ],
        ...groups.entries.map((entry) {
          final vendorItems = entry.value;
          final vendorName = vendorItems.first.vendorName.isNotEmpty
              ? vendorItems.first.vendorName
              : 'Vendor Consignment';

          return Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppTheme.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryGreenLight,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.storefront_outlined,
                        size: 16,
                        color: AppTheme.primaryGreen,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        vendorName,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryGreenLight,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${vendorItems.length} item${vendorItems.length == 1 ? '' : 's'}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryGreenDark,
                        ),
                      ),
                    ),
                  ],
                ),
                const Divider(height: 20, color: AppTheme.borderSubtle),
                ...vendorItems.asMap().entries.map((itEntry) {
                  final isLast = itEntry.key == vendorItems.length - 1;
                  return _buildCartItemTile(itEntry.value,
                      showDivider: !isLast);
                }),
              ],
            ),
          );
        }),
      ],
    );
  }

  String _extractComponentLabel(Map<String, dynamic> c) {
    final nested = c['component'] is Map ? c['component'] as Map : null;
    final rawLabel = (c['display_name'] ??
            c['name'] ??
            nested?['display_name'] ??
            nested?['component_key'] ??
            c['component_key'] ??
            c['code'])
        ?.toString()
        .trim();
    if (rawLabel == null || rawLabel.isEmpty) return 'Service';
    if (!rawLabel.contains(' ') && rawLabel.contains('_')) {
      return _humanizeSlug(rawLabel);
    }
    return rawLabel;
  }

  String _humanizeSlug(String slug) {
    final cleaned = slug.trim();
    if (cleaned.isEmpty) return 'Service';
    if (cleaned.toLowerCase() == 'loading_component') return 'Loading Services';
    if (cleaned.toLowerCase() == 'unloading_component') {
      return 'Unloading Services';
    }
    return cleaned
        .split('_')
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  String _friendlyCostLabel(
      CartItem item, Map<String, dynamic>? quote, String slug) {
    final namesMap = quote?['component_display_names'] is Map
        ? quote!['component_display_names'] as Map
        : null;
    final mapped = namesMap?[slug]?.toString().trim();
    if (mapped != null && mapped.isNotEmpty) return mapped;

    final target = slug.toLowerCase().trim();
    for (final c in item.selectedComponents) {
      final nested = c['component'] is Map ? c['component'] as Map : null;
      final cKey =
          (c['component_key'] ?? c['code'] ?? nested?['component_key'] ?? '')
              .toString()
              .toLowerCase()
              .trim();
      if (cKey == target) {
        return _extractComponentLabel(c);
      }
    }
    return _humanizeSlug(slug);
  }

  Widget _buildCartItemTile(CartItem item, {bool showDivider = true}) {
    final quote = item.latestQuote;
    final itemTotal = (quote?['grand_total'] as num?)?.toDouble() ??
        (item.quantity * item.unitPrice);
    final compCosts = quote?['component_costs'] as Map<String, dynamic>? ?? {};
    final custArrangedComps = item.selectedComponents
        .where((c) => c['provision_mode'] == 'CUSTOMER_ARRANGED')
        .toList();
    final custArrangedKeys = <String>{};
    for (final c in custArrangedComps) {
      final nested = c['component'] is Map ? c['component'] as Map : null;
      final cKey =
          (c['component_key'] ?? c['code'] ?? nested?['component_key'] ?? '')
              .toString()
              .toLowerCase()
              .trim();
      if (cKey.isNotEmpty) custArrangedKeys.add(cKey);
    }
    final paidOrIncludedCosts = compCosts.entries.where((e) {
      final k = e.key.toLowerCase().trim();
      final val = (e.value as num).toDouble();
      if (custArrangedKeys.contains(k) && val <= 0) return false;
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CategoryVisuals.buildThumbnail(
              item: const {},
              fallbackTitle: item.listingTitle,
              size: 62,
              borderRadius: BorderRadius.circular(12),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          item.listingTitle,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: () => _cart.removeItem(item.id),
                        borderRadius: BorderRadius.circular(8),
                        child: const Padding(
                          padding: EdgeInsets.all(2),
                          child: Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '₹${item.unitPrice.toStringAsFixed(2)} / ${item.pricingUnit}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      // Green quantity stepper
                      Container(
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceMuted,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            InkWell(
                              onTap: () =>
                                  _updateItemQuantity(item, item.quantity - 1),
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                width: 26,
                                height: 26,
                                decoration: const BoxDecoration(
                                  color: AppTheme.primaryGreenLight,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.remove_rounded,
                                  size: 15,
                                  color: AppTheme.primaryGreenDark,
                                ),
                              ),
                            ),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              child: Text(
                                '${item.quantity.toInt()}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: (item.effectiveMaxQuantity == null ||
                                      item.quantity <
                                          item.effectiveMaxQuantity!)
                                  ? () => _updateItemQuantity(
                                      item,
                                      item.quantity +
                                          (item.quantityStep > 1
                                              ? item.quantityStep
                                              : 1))
                                  : null,
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  color: (item.effectiveMaxQuantity == null ||
                                          item.quantity <
                                              item.effectiveMaxQuantity!)
                                      ? AppTheme.primaryGreenLight
                                      : AppTheme.surfaceMuted,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.add_rounded,
                                  size: 15,
                                  color: (item.effectiveMaxQuantity == null ||
                                          item.quantity <
                                              item.effectiveMaxQuantity!)
                                      ? AppTheme.primaryGreenDark
                                      : AppTheme.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        '₹${itemTotal.toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: AppTheme.primaryGreen,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (paidOrIncludedCosts.isNotEmpty ||
            custArrangedComps.isNotEmpty ||
            item.excludedComponents.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ...paidOrIncludedCosts.map((e) {
                final friendly = _friendlyCostLabel(item, quote, e.key);
                final costVal = (e.value as num).toDouble();
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreenLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    costVal > 0
                        ? '+ $friendly: ₹${costVal.toStringAsFixed(2)}'
                        : '✓ $friendly: Included (₹0)',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primaryGreenDark,
                    ),
                  ),
                );
              }),
              ...custArrangedComps.map(
                (c) => Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceMuted,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.borderSubtle),
                  ),
                  child: Text(
                    '• ${_extractComponentLabel(c)}: Self-Arranged (₹0)',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
              ),
              ...item.excludedComponents.map(
                (c) => Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.backgroundLight,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.borderSubtle),
                  ),
                  child: Text(
                    '• ${_extractComponentLabel(c)}: Not Needed',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textMuted,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
        if (item.attachedPartnerAddons.isNotEmpty) ...[
          const SizedBox(height: 10),
          ...List.generate(item.attachedPartnerAddons.length, (pIdx) {
            final partner = item.attachedPartnerAddons[pIdx];
            final isTransport =
                partner.componentName.toLowerCase().contains('transport');
            final bgColor = isTransport ? AppTheme.infoBg : AppTheme.warningBg;
            final borderColor =
                isTransport ? AppTheme.infoBorder : AppTheme.warningBorder;
            final accentColor =
                isTransport ? AppTheme.infoBlue : AppTheme.warningAmber;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    isTransport
                        ? Icons.local_shipping_outlined
                        : Icons.engineering_outlined,
                    size: 18,
                    color: accentColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Partner Vendor ${pIdx + 2} • ${partner.partnerVendorName}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: accentColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isTransport
                              ? '${partner.componentName} • ${item.vendorName} → Site'
                              : '${partner.componentName} • ${partner.partnerListingTitle}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '₹${partner.unitPrice % 1 == 0 ? partner.unitPrice.toInt() : partner.unitPrice.toStringAsFixed(2)}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
        if (showDivider)
          const Divider(height: 22, color: AppTheme.borderSubtle),
      ],
    );
  }

  Widget _buildCheckoutSummaryCard() {
    final total = _cart.estimatedTotal;
    double baseMaterialTotal = 0.0;
    double servicesTotal = 0.0;
    double platformFeeTotal = 0.0;
    double taxesTotal = 0.0;

    for (var it in _cart.items) {
      servicesTotal += it.partnerAddonsTotal;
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

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.black),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Order Summary',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 16,
              color: AppTheme.textPrimary,
            ),
          ),
          const Divider(height: 18, color: AppTheme.borderSubtle),
          TextField(
            controller: _notesCtrl,
            decoration: const InputDecoration(
              labelText: 'Delivery Notes (optional)',
              hintText: 'e.g. Call before arrival',
              isDense: true,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Payment Method',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Builder(builder: (_) {
            final hasPartners =
                _cart.items.any((it) => it.attachedPartnerAddons.isNotEmpty);
            final effectiveMethod =
                (hasPartners && _selectedPaymentMethod == 'COD')
                    ? 'UPI'
                    : _selectedPaymentMethod;
            if (hasPartners && _selectedPaymentMethod == 'COD') {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _selectedPaymentMethod == 'COD') {
                  setState(() => _selectedPaymentMethod = 'UPI');
                }
              });
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: effectiveMethod,
                  isExpanded: true,
                  decoration: const InputDecoration(isDense: true),
                  items: [
                    const DropdownMenuItem(
                        value: 'UPI',
                        child: Text('UPI (GPay / PhonePe)',
                            overflow: TextOverflow.ellipsis)),
                    const DropdownMenuItem(
                        value: 'CARD',
                        child: Text('Credit / Debit Card',
                            overflow: TextOverflow.ellipsis)),
                    const DropdownMenuItem(
                        value: 'NET_BANKING',
                        child: Text('Net Banking',
                            overflow: TextOverflow.ellipsis)),
                    if (!hasPartners)
                      const DropdownMenuItem(
                          value: 'COD',
                          child: Text(
                              'Cash on Delivery',
                              overflow: TextOverflow.ellipsis)),
                    const DropdownMenuItem(
                        value: 'ESCROW_WALLET',
                        child: Text('DODO Escrow Wallet',
                            overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedPaymentMethod = val);
                    }
                  },
                ),
                if (hasPartners) ...[
                  const SizedBox(height: 6),
                  const Text(
                    'Online payment required for multi-vendor orders.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ],
            );
          }),
          const Divider(height: 22, color: AppTheme.borderSubtle),
          _buildPriceRow('Items Subtotal', baseMaterialTotal),
          if (servicesTotal > 0) ...[
            const SizedBox(height: 6),
            _buildPriceRow('Add-ons & Logistics', servicesTotal, prefix: '+ '),
          ],
          if (platformFeeTotal > 0) ...[
            const SizedBox(height: 6),
            _buildPriceRow('Platform Fee', platformFeeTotal),
          ],
          if (taxesTotal > 0) ...[
            const SizedBox(height: 6),
            _buildPriceRow('Taxes & GST', taxesTotal),
          ],
          const Divider(height: 18, color: AppTheme.borderSubtle),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Grand Total',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              Text(
                '₹${total.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 18,
                  color: AppTheme.primaryGreen,
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.errorBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.errorBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _error!,
                    style:
                        const TextStyle(color: AppTheme.errorRed, fontSize: 12),
                  ),
                  if (_revalidationFailed) ...[
                    const SizedBox(height: 6),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.errorRed,
                        backgroundColor: AppTheme.white,
                        side: const BorderSide(color: AppTheme.errorBorder),
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: _revalidateCartSilently,
                      icon: const Icon(Icons.refresh_rounded, size: 15),
                      label: const Text('Retry Verification',
                          style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPriceRow(String label, double amount, {String prefix = ''}) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '$prefix₹${amount.toStringAsFixed(2)}',
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppTheme.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _buildStickyCheckoutBar() {
    final total = _cart.estimatedTotal;
    final canCheckout =
        !_isCheckingOut && !_isRevalidating && !_hasBlockingIssues;

    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.white,
        border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
      ),
      child: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.center,
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '₹${total.toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 17,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      Text(
                        _hasBlockingIssues
                            ? 'Resolve issues'
                            : 'Estimated Total',
                        style: TextStyle(
                          fontSize: 11,
                          color: _hasBlockingIssues
                              ? AppTheme.errorRed
                              : AppTheme.textSecondary,
                          fontWeight: _hasBlockingIssues
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.black,
                          foregroundColor: AppTheme.white,
                          disabledBackgroundColor: AppTheme.white,
                          disabledForegroundColor: AppTheme.black,
                          side: const BorderSide(color: AppTheme.black),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: canCheckout ? _processCheckout : null,
                        icon: _isCheckingOut
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.arrow_forward_rounded, size: 18),
                        iconAlignment: IconAlignment.end,
                        label: Text(
                          _isCheckingOut
                              ? 'Confirming...'
                              : (_hasBlockingIssues
                                  ? 'Resolve Issues'
                                  : 'Confirm Order'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

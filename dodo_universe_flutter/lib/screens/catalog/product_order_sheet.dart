import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/theme/app_theme.dart';

class ProductOrderSheet extends StatefulWidget {
  final Map<String, dynamic> listing;
  final VoidCallback onOrderPlaced;

  const ProductOrderSheet({
    super.key,
    required this.listing,
    required this.onOrderPlaced,
  });

  @override
  State<ProductOrderSheet> createState() => _ProductOrderSheetState();
}

class _ProductOrderSheetState extends State<ProductOrderSheet> {
  final _addressCtrl = TextEditingController(text: 'Plot 42, Hitech City, Hyderabad');
  final _notesCtrl = TextEditingController();
  ApiClient get _api => GoAuthService.instance.apiClient;

  late double _quantity;
  late double _moq;
  late double _unitPrice;
  late double _transportFee;
  bool _isSubmitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _unitPrice = (widget.listing['unit_price'] as num?)?.toDouble() ?? 100.0;
    _moq = (widget.listing['min_order_quantity'] as num?)?.toDouble() ?? 1.0;
    _quantity = _moq > 0 ? _moq : 1.0;
    final hasTrans = widget.listing['has_transportation'] == true;
    _transportFee = hasTrans ? ((widget.listing['transportation_fee'] as num?)?.toDouble() ?? 0.0) : 0.0;
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  double get _subtotal => _quantity * _unitPrice;
  double get _total => _subtotal + _transportFee;

  Future<void> _submitOrder() async {
    if (_addressCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Delivery address is required');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      final vendorId = widget.listing['vendor_id']?.toString() ?? '';
      final listingId = widget.listing['id']?.toString() ?? '';

      await _api.placeProductOrder({
        'vendor_id': vendorId,
        'listing_id': listingId,
        'quantity': _quantity,
        'delivery_address': {'full_address': _addressCtrl.text.trim()},
        'customer_notes': _notesCtrl.text.trim(),
      });

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Order placed successfully! Track status in My Orders.'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
        widget.onOrderPlaced();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isSubmitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.listing['title']?.toString() ?? 'Product';
    final pricingUnit = widget.listing['pricing_unit']?.toString() ?? 'piece';

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: Container(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.all(Radius.circular(20)),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Row(
              children: [
                const Icon(Icons.shopping_bag_outlined, color: AppTheme.primaryGreen),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const Divider(),
            const SizedBox(height: 8),

            if (_error != null)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(6)),
                child: Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
              ),

            // Price & MOQ info
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Unit Price: ₹${_unitPrice.toStringAsFixed(2)} / $pricingUnit', style: const TextStyle(fontWeight: FontWeight.bold)),
                Text('MOQ: $_moq $pricingUnit', style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
              ],
            ),
            const SizedBox(height: 16),

            // Quantity Selector
            Row(
              children: [
                const Text('Quantity:', style: TextStyle(fontWeight: FontWeight.bold)),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: _quantity > _moq
                      ? () => setState(() => _quantity = (_quantity - 1).clamp(_moq, 10000))
                      : null,
                ),
                Text('$_quantity', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                IconButton(
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: () => setState(() => _quantity += 1),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Address
            TextFormField(
              controller: _addressCtrl,
              decoration: const InputDecoration(
                labelText: 'Delivery Address *',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),

            TextFormField(
              controller: _notesCtrl,
              decoration: const InputDecoration(
                labelText: 'Special Delivery Instructions (optional)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 16),

            // Price Breakdown
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.backgroundLight,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Subtotal ($_quantity $pricingUnit):', style: const TextStyle(fontSize: 13)),
                      Text('₹${_subtotal.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                  if (_transportFee > 0) ...[
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Transportation / Delivery:', style: TextStyle(fontSize: 13)),
                        Text('₹${_transportFee.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13)),
                      ],
                    ),
                  ],
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Total Amount:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      Text('₹${_total.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.primaryGreen)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _isSubmitting ? null : _submitOrder,
                child: _isSubmitting
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : const Text('Confirm & Place Order', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);
  }
}

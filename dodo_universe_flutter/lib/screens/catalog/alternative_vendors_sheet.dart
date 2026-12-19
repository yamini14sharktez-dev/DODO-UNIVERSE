import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/theme/app_theme.dart';

/// Displays eligible alternative vendors matching an Admin predefined service or
/// compatible variant, cleanly separating full-order fulfillment from partial stock.
class AlternativeVendorsSheet extends StatefulWidget {
  final String sourceListingId;
  final String listingTitle;
  final double requestedQty;
  final String pricingUnit;
  final List<String> selectedComponentIds;
  final double deliveryDistanceKm;
  final double? customerLat;
  final double? customerLng;
  final ApiClient? apiClient;
  final ValueChanged<Map<String, dynamic>> onSelectVendor;

  const AlternativeVendorsSheet({
    super.key,
    required this.sourceListingId,
    required this.listingTitle,
    required this.requestedQty,
    required this.pricingUnit,
    this.selectedComponentIds = const [],
    this.deliveryDistanceKm = 10.0,
    this.customerLat,
    this.customerLng,
    this.apiClient,
    required this.onSelectVendor,
  });

  @override
  State<AlternativeVendorsSheet> createState() =>
      _AlternativeVendorsSheetState();
}

class _AlternativeVendorsSheetState extends State<AlternativeVendorsSheet> {
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _fullVendors = const [];
  List<Map<String, dynamic>> _partialVendors = const [];

  @override
  void initState() {
    super.initState();
    _loadAlternatives();
  }

  Future<void> _loadAlternatives() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp = await _api.findAlternativeVendors({
        'listing_id': widget.sourceListingId,
        'requested_qty': widget.requestedQty,
        'selected_component_ids': widget.selectedComponentIds,
        'delivery_distance_km': widget.deliveryDistanceKm,
        if (widget.customerLat != null) 'lat': widget.customerLat,
        if (widget.customerLng != null) 'lng': widget.customerLng,
      });
      if (!mounted) return;
      final data = resp is Map ? Map<String, dynamic>.from(resp) : {};
      final fullList = (data['full_fulfillment_vendors'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final partialList = (data['partial_stock_vendors'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      setState(() {
        _fullVendors = fullList;
        _partialVendors = partialList;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Unable to search alternative vendors right now.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 660,
          maxHeight: screenH * 0.88,
        ),
        child: Material(
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: ResponsiveBuilder(
            mobile: (context, constraints) =>
                _buildDialogContent(isMobile: true),
            tablet: (context, constraints) =>
                _buildDialogContent(isMobile: false),
            desktop: (context, constraints) =>
                _buildDialogContent(isMobile: false),
          ),
        ),
      ),
    );
  }

  Widget _buildDialogContent({required bool isMobile}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildHeader(isMobile),
        const Divider(height: 1, color: AppTheme.borderSubtle),
        Flexible(
          child: _loading
              ? const Padding(
                  padding: EdgeInsets.all(36),
                  child: Center(
                    child: CircularProgressIndicator(
                      color: AppTheme.primaryGreen,
                    ),
                  ),
                )
              : _error != null
                  ? _buildErrorState()
                  : _buildBody(isMobile),
        ),
      ],
    );
  }

  Widget _buildHeader(bool isMobile) {
    final qtyStr = widget.requestedQty % 1 == 0
        ? widget.requestedQty.toInt().toString()
        : widget.requestedQty.toStringAsFixed(1);
    return Padding(
      padding: EdgeInsets.fromLTRB(isMobile ? 16 : 20, 14, 12, 14),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppTheme.surfaceMuted,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.storefront_rounded,
              size: 20,
              color: AppTheme.primaryGreenDark,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Alternative Eligible Vendors',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'For $qtyStr ${widget.pricingUnit} of ${widget.listingTitle}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline_rounded,
              size: 36, color: AppTheme.textSecondary),
          const SizedBox(height: 10),
          Text(
            _error ?? 'Something went wrong.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _loadAlternatives,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(bool isMobile) {
    if (_fullVendors.isEmpty && _partialVendors.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.inventory_2_outlined,
                size: 40, color: AppTheme.textSecondary),
            SizedBox(height: 10),
            Text(
              'No other eligible vendors currently carry matching stock in your delivery area.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.all(isMobile ? 16 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.backgroundLight,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline_rounded,
                    size: 16, color: AppTheme.textSecondary),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Vendors are suggestions only. Switching loads that vendor\'s live price, stock, and add-on rates.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_fullVendors.isNotEmpty) ...[
            _sectionHeader(
              'Can Fulfil Complete Order (${_fullVendors.length})',
              AppTheme.primaryGreenDark,
            ),
            const SizedBox(height: 8),
            ..._fullVendors.map((v) => _buildVendorCard(v, canFulfill: true)),
          ] else ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceMuted,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                'No single vendor can currently fulfil the full requested quantity.',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
          ],
          if (_partialVendors.isNotEmpty) ...[
            const SizedBox(height: 18),
            _sectionHeader(
              'Insufficient Stock — Partial Availability (${_partialVendors.length})',
              Colors.orange.shade800,
            ),
            const SizedBox(height: 4),
            const Text(
              'These vendors do not have enough stock to fulfil the entire order on their own.',
              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 8),
            ..._partialVendors
                .map((v) => _buildVendorCard(v, canFulfill: false)),
          ],
        ],
      ),
    );
  }

  Widget _sectionHeader(String title, Color color) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w800,
        color: color,
      ),
    );
  }

  Widget _buildVendorCard(Map<String, dynamic> alt,
      {required bool canFulfill}) {
    final listing = alt['listing'] is Map
        ? Map<String, dynamic>.from(alt['listing'] as Map)
        : <String, dynamic>{};
    final vendorName =
        (alt['vendor_business_name'] ?? 'Eligible Vendor').toString();
    final title = (listing['title'] ?? widget.listingTitle).toString();
    final unit = (listing['pricing_unit'] ?? widget.pricingUnit).toString();
    final mode = (listing['stock_tracking_mode'] ?? 'tracked').toString();
    final availQty = (alt['available_qty'] as num?)?.toDouble() ??
        (listing['available_stock'] as num?)?.toDouble();
    final unitPrice = (alt['unit_price'] as num?)?.toDouble() ??
        (listing['unit_price'] as num?)?.toDouble() ??
        0.0;
    final grandTotal =
        (alt['estimated_grand_total'] as num?)?.toDouble() ?? 0.0;
    final distKm = (listing['distance_km'] as num?)?.toDouble();
    final exactMatch = alt['exact_product_match'] == true;

    final stockText = mode == 'unlimited'
        ? 'Unlimited / Made to Order'
        : (availQty != null
            ? 'Available: ${availQty % 1 == 0 ? availQty.toInt() : availQty.toStringAsFixed(1)} $unit'
            : 'Available');

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: canFulfill
              ? AppTheme.primaryGreen.withValues(alpha: 0.45)
              : Colors.orange.shade200,
        ),
      ),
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
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          vendorName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        _badge(
                          exactMatch ? 'Exact Match' : 'Compatible Variant',
                          exactMatch
                              ? AppTheme.successBg
                              : AppTheme.surfaceMuted,
                          exactMatch
                              ? AppTheme.primaryGreenDark
                              : AppTheme.textSecondary,
                        ),
                        if (!canFulfill)
                          _badge(
                            'Partial Stock Only',
                            Colors.orange.shade50,
                            Colors.orange.shade900,
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '₹${unitPrice.toStringAsFixed(0)}/$unit',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  if (grandTotal > 0)
                    Text(
                      'Est. ₹${grandTotal.toStringAsFixed(0)}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryGreenDark,
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _chipInfo(Icons.inventory_2_outlined, stockText),
              if (distKm != null && distKm > 0)
                _chipInfo(Icons.location_on_outlined,
                    '${distKm.toStringAsFixed(1)} km away'),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: canFulfill
                ? ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryGreen,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onSelectVendor(alt);
                    },
                    child: const Text(
                      'Switch to This Vendor',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  )
                : OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.orange.shade900,
                      side: BorderSide(color: Colors.orange.shade300),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onSelectVendor(alt);
                    },
                    child: Text(
                      'Order Partial Stock (${availQty?.toInt() ?? 0} $unit max)',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _badge(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  Widget _chipInfo(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.backgroundLight,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: AppTheme.textSecondary),
          const SizedBox(width: 5),
          Text(
            text,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

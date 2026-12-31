import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/cart/cart_service.dart';
import '../../core/theme/app_theme.dart';

/// Responsive Partner Vendor Picker (Screen 2 of the Order Stack flow).
/// Lets customers pick an eligible partner vendor (e.g. Transportation or Labour)
/// when Vendor 1 does not bundle that Add-on Service.
class PartnerAddonVendorSheet extends StatefulWidget {
  final String componentId;
  final String componentName;
  final String addonServiceId;
  final String primaryVendorId;
  final String primaryVendorName;
  final String loadSummaryText;
  final String? dropLocationText;
  final double? deliveryDistanceKm;
  final ApiClient apiClient;
  final ValueChanged<PartnerAddonSelection> onVendorSelected;

  const PartnerAddonVendorSheet({
    super.key,
    required this.componentId,
    required this.componentName,
    required this.addonServiceId,
    required this.primaryVendorId,
    required this.primaryVendorName,
    required this.loadSummaryText,
    this.dropLocationText,
    this.deliveryDistanceKm,
    required this.apiClient,
    required this.onVendorSelected,
  });

  @override
  State<PartnerAddonVendorSheet> createState() =>
      _PartnerAddonVendorSheetState();
}

class _PartnerAddonVendorSheetState extends State<PartnerAddonVendorSheet> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _vendors = [];

  @override
  void initState() {
    super.initState();
    _loadPartnerVendors();
  }

  Future<void> _loadPartnerVendors() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.apiClient.getAddonPartnerVendors(
        widget.addonServiceId,
        excludeVendorId: widget.primaryVendorId,
      );
      final rawList =
          (res is Map ? res['vendors'] : res) as List<dynamic>? ?? const [];
      if (mounted) {
        setState(() {
          _vendors = rawList
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
      child: Material(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Choose ${widget.componentName} Vendor',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),

            // Pickup -> Drop + Load Summary Card
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.backgroundLight,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.circle,
                            size: 10, color: AppTheme.successGreen),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Pickup: ${widget.primaryVendorName}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.location_on,
                            size: 14, color: AppTheme.errorRed),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Drop: ${widget.dropLocationText ?? 'Your Delivery Site'}${widget.deliveryDistanceKm != null ? ' (${widget.deliveryDistanceKm!.toStringAsFixed(1)} km)' : ''}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.inventory_2_outlined,
                            size: 14, color: AppTheme.textSecondary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Load: ${widget.loadSummaryText}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Partner Vendor List
            Flexible(
              child: _loading
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(32),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  : _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      color: AppTheme.errorRed, fontSize: 13),
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton(
                                  onPressed: _loadPartnerVendors,
                                  child: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _vendors.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(28),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.local_shipping_outlined,
                                      size: 40, color: AppTheme.textSecondary),
                                  const SizedBox(height: 10),
                                  Text(
                                    'No ${widget.componentName} partner vendors available nearby yet.',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    'You can choose Self-Arrange (₹0) instead.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                              shrinkWrap: true,
                              itemCount: _vendors.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (context, index) {
                                final v = _vendors[index];
                                final vName = v['vendor_name']?.toString() ??
                                    'Partner Vendor';
                                final lTitle = v['listing_title']?.toString() ??
                                    widget.componentName;
                                final price =
                                    (v['unit_price'] as num?)?.toDouble() ??
                                        0.0;
                                final unit =
                                    v['pricing_unit']?.toString() ?? 'trip';
                                final dist =
                                    (v['distance_km'] as num?)?.toDouble();
                                final img = v['image_url']?.toString() ?? '';

                                return Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: AppTheme.white,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                        color: AppTheme.borderSubtle),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Row(
                                        children: [
                                          Container(
                                            width: 52,
                                            height: 52,
                                            decoration: BoxDecoration(
                                              color: AppTheme.surfaceMuted,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                            clipBehavior: Clip.antiAlias,
                                            child: img.isNotEmpty
                                                ? Image.network(
                                                    img,
                                                    fit: BoxFit.cover,
                                                    errorBuilder:
                                                        (_, __, ___) =>
                                                            const Icon(
                                                      Icons
                                                          .local_shipping_outlined,
                                                      color: AppTheme
                                                          .textSecondary,
                                                    ),
                                                  )
                                                : const Icon(
                                                    Icons
                                                        .local_shipping_outlined,
                                                    color:
                                                        AppTheme.textSecondary,
                                                  ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  vName,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: 14.5,
                                                    color: AppTheme.textPrimary,
                                                  ),
                                                ),
                                                Text(
                                                  lTitle,
                                                  style: const TextStyle(
                                                    fontSize: 12.5,
                                                    color:
                                                        AppTheme.textSecondary,
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                if (dist != null)
                                                  Text(
                                                    '${dist.toStringAsFixed(1)} km away',
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      color: AppTheme
                                                          .textSecondary,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          Text(
                                            '₹${price % 1 == 0 ? price.toInt() : price.toStringAsFixed(2)}',
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.successGreen,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      ElevatedButton(
                                        onPressed: () {
                                          widget.onVendorSelected(
                                            PartnerAddonSelection(
                                              componentId: widget.componentId,
                                              componentName:
                                                  widget.componentName,
                                              addonServiceId:
                                                  widget.addonServiceId,
                                              partnerVendorId:
                                                  v['vendor_id']?.toString() ??
                                                      '',
                                              partnerVendorName: vName,
                                              partnerListingId:
                                                  v['listing_id']?.toString() ??
                                                      '',
                                              partnerListingTitle: lTitle,
                                              unitPrice: price,
                                              pricingUnit: unit,
                                              distanceKm: dist,
                                              imageUrl:
                                                  img.isEmpty ? null : img,
                                            ),
                                          );
                                          Navigator.of(context).pop();
                                        },
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppTheme.textPrimary,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 11),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                        ),
                                        child: Text(
                                            'Add to Order • ₹${price % 1 == 0 ? price.toInt() : price.toStringAsFixed(2)} / $unit'),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

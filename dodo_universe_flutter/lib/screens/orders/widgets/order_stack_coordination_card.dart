import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/location/external_map_launcher.dart';
import '../../../core/theme/app_theme.dart';

/// Responsive Synced Order Stack Coordination Card (Screen 4 of the Order Stack flow).
///
/// - For Partner Vendors (`stack_role == 'addon_partner'`, e.g. Vendor 2 Transporter):
///   Shows Pickup Address (Vendor 1 yard), Drop Address (Customer site), and Load Summary.
/// - For Primary Vendors & Customers (`stack_role == 'primary'` with linked partner orders):
///   Shows Customer Drop Location, Authorized Partner Transporter / Labour status,
///   and a live `Loaded -> In Transit -> Delivered` timeline.
class OrderStackCoordinationCard extends StatelessWidget {
  final Map<String, dynamic> order;
  final List<Map<String, dynamic>> linkedStackOrders;
  final Map<String, dynamic>? dropAddress;
  final void Function(Map<String, dynamic> targetOrder)? onReplaceVendor;

  const OrderStackCoordinationCard({
    super.key,
    required this.order,
    this.linkedStackOrders = const [],
    this.dropAddress,
    this.onReplaceVendor,
  });

  Map<String, dynamic> _asMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return const {};
  }

  String _formatAddress(Map<String, dynamic> addr) {
    if (addr.isEmpty) return '';
    final full = addr['full_address']?.toString().trim() ?? '';
    if (full.isNotEmpty) return full;
    final inner = _asMap(addr['business_address']);
    final parts = <String>[
      addr['business_name']?.toString().trim() ?? '',
      addr['address_line1']?.toString().trim() ??
          addr['address']?.toString().trim() ??
          inner['address_line1']?.toString().trim() ??
          inner['street']?.toString().trim() ??
          '',
      addr['city']?.toString().trim() ?? inner['city']?.toString().trim() ?? '',
      addr['state']?.toString().trim() ??
          inner['state']?.toString().trim() ??
          '',
      addr['pincode']?.toString().trim() ??
          addr['postal_code']?.toString().trim() ??
          inner['pincode']?.toString().trim() ??
          '',
    ].where((s) => s.isNotEmpty).toList();
    return parts.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final details = _asMap(order['order_details']);
    final role =
        (order['stack_role'] ?? details['stack_role'] ?? 'primary').toString();
    final isPartner = role.toLowerCase() == 'addon_partner';

    final pickupMap = _asMap(order['pickup_address']).isNotEmpty
        ? _asMap(order['pickup_address'])
        : _asMap(details['pickup_address']);
    final loadMap = _asMap(order['load_summary']).isNotEmpty
        ? _asMap(order['load_summary'])
        : _asMap(details['load_summary']);

    if (!isPartner && linkedStackOrders.isEmpty && pickupMap.isEmpty) {
      return const SizedBox.shrink();
    }

    final dropMap = dropAddress ??
        _asMap(_asMap(order['configuration_snapshot'])['delivery_address']);
    final dropText = _formatAddress(dropMap);

    if (isPartner) {
      return _buildPartnerTransporterView(
        pickupMap: pickupMap,
        dropMap: dropMap,
        loadMap: loadMap,
        dropText: dropText,
      );
    }

    return _buildPrimaryVendorView(
      dropMap: dropMap,
      dropText: dropText,
      partners: linkedStackOrders,
    );
  }

  double? _extractCoord(Map<String, dynamic> addr, String key) {
    final direct = addr[key];
    if (direct is num) return direct.toDouble();
    if (direct is String) return double.tryParse(direct.trim());
    final inner = _asMap(addr['business_address']);
    final nested = inner[key];
    if (nested is num) return nested.toDouble();
    if (nested is String) return double.tryParse(nested.trim());
    return null;
  }

  void _openDirections(Map<String, dynamic> addr, String fallbackText) {
    final lat = _extractCoord(addr, 'latitude');
    final lng = _extractCoord(addr, 'longitude');
    if (lat != null && lng != null && (lat != 0 || lng != 0)) {
      openExternalMapUrl(buildGoogleMapsUrl(lat, lng));
    } else if (fallbackText.trim().isNotEmpty) {
      openExternalMapUrl(
        'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(fallbackText.trim())}',
      );
    }
  }

  Widget _buildPartnerTransporterView({
    required Map<String, dynamic> pickupMap,
    required Map<String, dynamic> dropMap,
    required Map<String, dynamic> loadMap,
    required String dropText,
  }) {
    final pickupText = _formatAddress(pickupMap);
    final pickupPhone = pickupMap['phone']?.toString().trim() ?? '';
    final customerPhone = order['customer_phone']?.toString().trim() ?? '';
    final loadItem = loadMap['item']?.toString().trim() ?? '';
    final loadQty = loadMap['quantity'];
    final loadUnit = loadMap['unit']?.toString().trim() ?? '';
    final loadLine = [
      if (loadQty != null) '$loadQty',
      if (loadUnit.isNotEmpty) loadUnit,
      if (loadItem.isNotEmpty) loadItem,
    ].join(' ');

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.infoBorder, width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppTheme.infoBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.local_shipping_outlined,
                    size: 16, color: AppTheme.infoBlue),
                SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Partner Order Stack • Pickup & Drop',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.infoBlue,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (loadLine.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              loadLine,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
              ),
            ),
          ],
          const SizedBox(height: 12),
          _addressRow(
            dotColor: AppTheme.successGreen,
            label: 'PICKUP (VENDOR 1 YARD)',
            value: pickupText.isNotEmpty
                ? pickupText
                : 'Vendor 1 Yard (see order details)',
            subtitle: pickupPhone.isNotEmpty ? 'Contact: $pickupPhone' : null,
            phone: pickupPhone,
            onMapTap: pickupText.isNotEmpty
                ? () => _openDirections(pickupMap, pickupText)
                : null,
          ),
          const SizedBox(height: 10),
          _addressRow(
            dotColor: AppTheme.errorRed,
            label: 'DROP (CUSTOMER SITE)',
            value: dropText.isNotEmpty ? dropText : 'Customer delivery address',
            phone: customerPhone,
            onMapTap: dropText.isNotEmpty
                ? () => _openDirections(dropMap, dropText)
                : null,
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryVendorView({
    required Map<String, dynamic> dropMap,
    required String dropText,
    required List<Map<String, dynamic>> partners,
  }) {
    // Compute combined delivery progress from linked partner orders
    bool isLoaded = false;
    bool isInTransit = false;
    bool isDelivered = false;
    for (final p in partners) {
      final st = (p['status']?.toString() ?? '').toLowerCase();
      if (st == 'confirmed' ||
          st == 'processing' ||
          st == 'ready_for_delivery') {
        isLoaded = true;
      } else if (st == 'out_for_delivery' || st == 'shipped') {
        isLoaded = true;
        isInTransit = true;
      } else if (st == 'completed') {
        isLoaded = true;
        isInTransit = true;
        isDelivered = true;
      }
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.successBorder, width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppTheme.successBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.hub_outlined,
                    size: 16, color: AppTheme.successGreen),
                SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Synced Order Stack Coordination',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.successGreen,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (dropText.isNotEmpty) ...[
            const SizedBox(height: 12),
            _addressRow(
              dotColor: AppTheme.successGreen,
              label: 'DROP LOCATION',
              value: dropText,
              onMapTap: () => _openDirections(dropMap, dropText),
            ),
          ],
          if (partners.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              'AUTHORIZED PARTNER VENDORS',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.textSecondary,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 6),
            ...partners.map((p) {
              final vName = p['vendor_name']?.toString().trim() ?? '';
              final lTitle = p['listing_title']?.toString().trim() ?? 'Partner';
              final rawStatus =
                  (p['status']?.toString() ?? 'pending').toLowerCase();
              final status = rawStatus == 'awaiting_primary_acceptance'
                  ? 'QUEUED (AFTER VENDOR 1)'
                  : rawStatus.replaceAll('_', ' ').toUpperCase();
              final canReplace = onReplaceVendor != null &&
                  (rawStatus == 'rejected' ||
                      rawStatus == 'cancelled' ||
                      rawStatus == 'expired');
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color:
                      canReplace ? AppTheme.errorBg : AppTheme.backgroundLight,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: canReplace
                          ? AppTheme.errorBorder
                          : AppTheme.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.local_shipping_outlined,
                            size: 16, color: AppTheme.textPrimary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            vName.isNotEmpty ? '$vName • $lTitle' : lTitle,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.white,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AppTheme.borderSubtle),
                          ),
                          child: Text(
                            status,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: canReplace
                                  ? AppTheme.errorRed
                                  : AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (canReplace) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () => onReplaceVendor!(p),
                          icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                          label: const Text('Replace Partner Vendor'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textPrimary,
                            backgroundColor: AppTheme.white,
                            side: const BorderSide(color: AppTheme.textPrimary),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.successBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _timelineStep('Loaded', isLoaded),
                  const Icon(Icons.arrow_forward,
                      size: 14, color: AppTheme.textSecondary),
                  _timelineStep('In Transit', isInTransit),
                  const Icon(Icons.arrow_forward,
                      size: 14, color: AppTheme.textSecondary),
                  _timelineStep('Delivered', isDelivered),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _addressRow({
    required Color dotColor,
    required String label,
    required String value,
    String? subtitle,
    String? phone,
    VoidCallback? onMapTap,
  }) {
    final cleanPhone = phone?.trim() ?? '';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Icon(Icons.location_on, size: 16, color: dotColor),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (cleanPhone.isNotEmpty)
          IconButton(
            tooltip: 'Call $cleanPhone',
            icon: const Icon(Icons.call_outlined,
                size: 18, color: AppTheme.successGreen),
            visualDensity: VisualDensity.compact,
            onPressed: () => openExternalMapUrl('tel:$cleanPhone'),
          ),
        if (onMapTap != null)
          IconButton(
            tooltip: 'Open in Google Maps',
            icon: const Icon(Icons.directions_outlined,
                size: 18, color: AppTheme.infoBlue),
            visualDensity: VisualDensity.compact,
            onPressed: onMapTap,
          ),
      ],
    );
  }

  Widget _timelineStep(String label, bool active) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          active ? Icons.check_circle : Icons.radio_button_unchecked,
          size: 15,
          color: active ? AppTheme.successGreen : AppTheme.textSecondary,
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? AppTheme.textPrimary : AppTheme.textSecondary,
          ),
        ),
      ],
    );
  }
}

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import 'external_url_stub.dart' if (dart.library.html) 'external_url_web.dart'
    as url_impl;

/// Builds official free Google Maps & Street View URLs (Maps URLs — no API key required).
String buildGoogleMapsUrl(double lat, double lng) =>
    'https://www.google.com/maps/search/?api=1&query=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';

String buildGoogleStreetViewUrl(double lat, double lng) =>
    'https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';

Future<bool> openExternalMapUrl(String url) =>
    url_impl.openExternalUrlImpl(url);

double? _asDouble(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim());
  return null;
}

Map<String, dynamic> _asMap(dynamic raw) {
  if (raw == null) return const {};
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

/// Formats a compact locality + city label (e.g., "Begumpet, Hyderabad")
/// so switching neighborhoods inside the same city is clearly reflected.
String formatCompactPlaceLabel(Map<String, dynamic>? addr) {
  if (addr == null) return '';
  final city = addr['city']?.toString().trim() ?? '';
  String area = '';
  for (final key in const [
    'address_line1',
    'line1',
    'street',
    'area',
    'address_line2',
    'line2',
  ]) {
    final raw = addr[key]?.toString().trim() ?? '';
    if (raw.isEmpty || raw == 'null') continue;
    final firstSegment = raw.split(',').first.trim();
    if (firstSegment.isNotEmpty && !RegExp(r'^\d+$').hasMatch(firstSegment)) {
      area = firstSegment;
      break;
    }
  }
  if (area.isEmpty) {
    final full = addr['full_address']?.toString().trim() ?? '';
    if (full.isNotEmpty && full != 'null') {
      for (final rawPart in full.split(',')) {
        final part = rawPart.trim();
        if (part.isEmpty || RegExp(r'^\d+$').hasMatch(part)) continue;
        area = part;
        break;
      }
    }
  }
  if (area.isEmpty) {
    final lm = addr['landmark']?.toString().trim() ?? '';
    if (lm.isNotEmpty && lm != 'null') {
      final firstSegment = lm.split(',').first.trim();
      if (firstSegment.isNotEmpty && !RegExp(r'^\d+$').hasMatch(firstSegment)) {
        area = firstSegment;
      }
    }
  }
  if (area.isEmpty && city.isEmpty) return '';
  if (area.isEmpty) return city;
  if (city.isEmpty || area.toLowerCase() == city.toLowerCase()) return area;
  return '$area, $city';
}

/// Extracts (lat, lng) from an order, booking, or address map if present.
({double lat, double lng})? extractCoordinatesFromAny(dynamic raw) {
  final map = _asMap(raw);
  if (map.isEmpty) return null;

  const pairs = [
    ('latitude', 'longitude'),
    ('lat', 'lng'),
    ('delivery_lat', 'delivery_lng'),
  ];
  for (final pair in pairs) {
    final lat = _asDouble(map[pair.$1]);
    final lng = _asDouble(map[pair.$2]);
    if (lat != null && lng != null && (lat != 0 || lng != 0)) {
      return (lat: lat, lng: lng);
    }
  }
  for (final key in const ['delivery_address', 'service_address', 'address']) {
    final nested = _asMap(map[key]);
    if (nested.isNotEmpty) {
      final found = extractCoordinatesFromAny(nested);
      if (found != null) return found;
    }
  }
  return null;
}

/// Compact responsive buttons to verify any pinned coordinates on Google Maps or Street View.
class MapVerificationButtons extends StatelessWidget {
  final double lat;
  final double lng;
  final String? helperLabel;

  const MapVerificationButtons({
    super.key,
    required this.lat,
    required this.lng,
    this.helperLabel,
  });

  Future<void> _launch(BuildContext context, String url, String name) async {
    final launched = await openExternalMapUrl(url);
    if (!launched && context.mounted) {
      await Clipboard.setData(ClipboardData(text: url));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('$name link copied — paste in browser to view.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (helperLabel != null && helperLabel!.trim().isNotEmpty) ...[
          Text(
            helperLabel!,
            style: const TextStyle(
              fontSize: 11.5,
              color: AppTheme.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () =>
                  _launch(context, buildGoogleMapsUrl(lat, lng), 'Google Maps'),
              icon: const Icon(Icons.map_outlined, size: 15),
              label: const Text('View on Google Maps'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.textPrimary,
                side: const BorderSide(color: AppTheme.borderSubtle),
                backgroundColor: AppTheme.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                textStyle:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                visualDensity: VisualDensity.compact,
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => _launch(
                  context, buildGoogleStreetViewUrl(lat, lng), 'Street View'),
              icon: const Icon(Icons.streetview_outlined, size: 15),
              label: const Text('Open Street View'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.infoBlue,
                side: const BorderSide(color: AppTheme.borderSubtle),
                backgroundColor: AppTheme.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                textStyle:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

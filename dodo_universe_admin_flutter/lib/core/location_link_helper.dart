import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'document_launcher.dart';
import 'theme.dart';

/// Builds official free Google Maps & Street View URLs (Maps URLs — no API key required).
String buildGoogleMapsUrl(double lat, double lng) =>
    'https://www.google.com/maps/search/?api=1&query=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';

String buildGoogleStreetViewUrl(double lat, double lng) =>
    'https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';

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

double? _toDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim());
  return null;
}

/// Extracts (latitude, longitude) from an address, order_details, or booking map.
({double lat, double lng})? extractCoordinates(dynamic raw) {
  final map = _asMap(raw);
  if (map.isEmpty) return null;

  const keyPairs = [
    ('latitude', 'longitude'),
    ('lat', 'lng'),
    ('delivery_lat', 'delivery_lng'),
  ];
  for (final pair in keyPairs) {
    final lat = _toDouble(map[pair.$1]);
    final lng = _toDouble(map[pair.$2]);
    if (lat != null && lng != null && (lat != 0 || lng != 0)) {
      return (lat: lat, lng: lng);
    }
  }

  for (final nestedKey in const [
    'delivery_address',
    'service_address',
    'address'
  ]) {
    final nested = _asMap(map[nestedKey]);
    if (nested.isNotEmpty) {
      final found = extractCoordinates(nested);
      if (found != null) return found;
    }
  }
  return null;
}

/// Formats structured address JSON into readable label-value lines for Admin inspection.
List<({String label, String value})> extractReadableAddressLines(dynamic raw) {
  final root = _asMap(raw);
  if (root.isEmpty) return const [];

  final nested = _asMap(root['delivery_address']);
  final m = nested.isNotEmpty ? nested : root;

  final lines = <({String label, String value})>[];
  void addIfPresent(String label, List<String> keys, {String suffix = ''}) {
    for (final k in keys) {
      final val = m[k]?.toString().trim() ?? '';
      if (val.isNotEmpty && val != 'null') {
        lines.add((label: label, value: '$val$suffix'));
        return;
      }
    }
  }

  addIfPresent('Formatted Address', ['formatted_address', 'full_address']);
  addIfPresent('Street / Locality',
      ['street', 'address_line1', 'address_line_1', 'line1']);
  addIfPresent('Landmark / Area',
      ['landmark', 'address_line2', 'address_line_2', 'area']);
  addIfPresent('City', ['city', 'town', 'district']);
  addIfPresent('State', ['state']);
  addIfPresent('Pin Code', ['postal_code', 'pincode', 'pin_code', 'zip']);
  addIfPresent('Coverage Radius', ['coverage_radius_km', 'radius_km'],
      suffix: ' km');

  final coords = extractCoordinates(root);
  if (coords != null) {
    lines.add((
      label: 'Coordinates',
      value:
          '${coords.lat.toStringAsFixed(5)}, ${coords.lng.toStringAsFixed(5)}',
    ));
  }
  return lines;
}

/// Compact button row to inspect any saved location in Google Maps or Street View.
class LocationPreviewActions extends StatelessWidget {
  final double lat;
  final double lng;

  const LocationPreviewActions({
    super.key,
    required this.lat,
    required this.lng,
  });

  void _openUrl(BuildContext context, String url, String label) {
    final opened = openDocumentUrl(url);
    if (!opened) {
      Clipboard.setData(ClipboardData(text: url));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$label link copied to clipboard.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: () =>
              _openUrl(context, buildGoogleMapsUrl(lat, lng), 'Google Maps'),
          icon: const Icon(Icons.map_outlined, size: 16),
          label: const Text('View on Google Maps'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AdminTheme.pine800,
            side: const BorderSide(color: AdminTheme.border),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            visualDensity: VisualDensity.compact,
          ),
        ),
        OutlinedButton.icon(
          onPressed: () => _openUrl(context, buildGoogleStreetViewUrl(lat, lng),
              'Google Street View'),
          icon: const Icon(Icons.streetview_outlined, size: 16),
          label: const Text('Open Street View'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AdminTheme.info,
            side: const BorderSide(color: AdminTheme.border),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            visualDensity: VisualDensity.compact,
          ),
        ),
      ],
    );
  }
}

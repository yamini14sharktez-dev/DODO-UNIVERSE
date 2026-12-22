import 'dart:convert';
import 'package:http/http.dart' as http;
import '../auth/go_auth_service.dart';

class LocationSuggestion {
  final String title;
  final String subtitle;
  final String shopBuilding;
  final String street;
  final String city;
  final String state;
  final String pinCode;
  final String country;
  final double lat;
  final double lng;

  const LocationSuggestion({
    required this.title,
    required this.subtitle,
    this.shopBuilding = '',
    this.street = '',
    required this.city,
    required this.state,
    required this.pinCode,
    this.country = 'India',
    required this.lat,
    required this.lng,
  });
}

class ReverseGeocodeAddress {
  final String shopBuilding;
  final String street;
  final String city;
  final String state;
  final String pinCode;
  final String country;
  final String formattedAddress;
  final double lat;
  final double lng;

  const ReverseGeocodeAddress({
    this.shopBuilding = '',
    this.street = '',
    required this.city,
    required this.state,
    required this.pinCode,
    this.country = 'India',
    required this.formattedAddress,
    required this.lat,
    required this.lng,
  });
}

class _CachedSearch {
  final List<LocationSuggestion> results;
  final DateTime expiresAt;
  const _CachedSearch(this.results, this.expiresAt);
}

class _CachedReverse {
  final ReverseGeocodeAddress result;
  final DateTime expiresAt;
  const _CachedReverse(this.result, this.expiresAt);
}

/// Shared geocoding and location autocomplete service backed by Go backend
/// OpenStreetMap Nominatim proxy with client-side TTL caching.
/// Never returns fake or hardcoded location suggestions.
class LocationGeocodingService {
  LocationGeocodingService._();
  static final LocationGeocodingService instance = LocationGeocodingService._();

  static const Duration _cacheTtl = Duration(minutes: 5);
  static const Map<String, String> _nominatimHeaders = {
    'User-Agent': 'DodoUniverseApp/1.0 (support@dodouniverse.com)',
    'Accept-Language': 'en-IN,en;q=0.9',
  };

  final Map<String, _CachedSearch> _searchCache = {};
  final Map<String, _CachedReverse> _reverseCache = {};

  Future<List<LocationSuggestion>> search(String query, {int limit = 6}) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) return const [];

    final cacheKey = '${trimmed.toLowerCase()}|$limit';
    final cached = _searchCache[cacheKey];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
      return cached.results;
    }

    try {
      final res = await GoAuthService.instance.apiClient
          .searchLocations(trimmed, limit: limit);
      if (res is List) {
        final mapped = res
            .whereType<Map>()
            .map((item) {
              final m = Map<String, dynamic>.from(item);
              return LocationSuggestion(
                title: m['title']?.toString() ?? trimmed,
                subtitle: m['subtitle']?.toString() ?? '',
                shopBuilding: m['shop_building']?.toString() ?? '',
                street: m['street']?.toString() ?? '',
                city: m['city']?.toString() ?? '',
                state: m['state']?.toString() ?? '',
                pinCode: m['pin_code']?.toString() ?? '',
                country: m['country']?.toString() ?? 'India',
                lat: (m['latitude'] as num?)?.toDouble() ?? 0.0,
                lng: (m['longitude'] as num?)?.toDouble() ?? 0.0,
              );
            })
            .where((s) => s.lat != 0.0 && s.lng != 0.0)
            .toList();

        _searchCache[cacheKey] =
            _CachedSearch(mapped, DateTime.now().add(_cacheTtl));
        return mapped;
      }
    } catch (_) {
      // Fallback to direct Nominatim if Go proxy is temporarily unreachable.
    }

    final uri = Uri.parse(
      'https://nominatim.openstreetmap.org/search?'
      'q=${Uri.encodeComponent(trimmed)}&'
      'format=json&addressdetails=1&limit=$limit&countrycodes=in',
    );
    final response = await http
        .get(uri, headers: _nominatimHeaders)
        .timeout(const Duration(seconds: 6));

    if (response.statusCode != 200) {
      throw Exception('Location search unavailable (${response.statusCode})');
    }

    final list = jsonDecode(response.body) as List<dynamic>;
    final mapped = list
        .map((raw) {
          final item = raw as Map<String, dynamic>;
          final addr = item['address'] as Map<String, dynamic>? ?? {};
          final disp = item['display_name']?.toString() ?? '';
          final name = item['name']?.toString().trim() ?? '';
          final title = name.isNotEmpty
              ? name
              : (disp.isNotEmpty ? disp.split(',').first.trim() : trimmed);
          final locality = addr['suburb'] ??
              addr['neighbourhood'] ??
              addr['road'] ??
              addr['quarter'] ??
              '';
          final city = addr['city'] ??
              addr['town'] ??
              addr['village'] ??
              addr['state_district'] ??
              addr['county'] ??
              '';
          final state = addr['state'] ?? '';
          final pinCode = addr['postcode'] ?? '';
          return LocationSuggestion(
            title: title,
            subtitle: disp,
            street: locality.toString(),
            city: city.toString(),
            state: state.toString(),
            pinCode: pinCode.toString(),
            country: addr['country']?.toString() ?? 'India',
            lat: double.tryParse(item['lat']?.toString() ?? '') ?? 0.0,
            lng: double.tryParse(item['lon']?.toString() ?? '') ?? 0.0,
          );
        })
        .where((s) => s.lat != 0.0 && s.lng != 0.0)
        .toList();

    _searchCache[cacheKey] =
        _CachedSearch(mapped, DateTime.now().add(_cacheTtl));
    return mapped;
  }

  Future<ReverseGeocodeAddress?> reverse(double lat, double lng) async {
    final cacheKey = '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';
    final cached = _reverseCache[cacheKey];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
      return cached.result;
    }

    // Try direct OpenStreetMap Nominatim first from the client's IP so shared
    // cloud-hosting IPs (e.g. Render) never trigger Nominatim rate-limits or
    // fall back to generic city hub addresses.
    try {
      final uri = Uri.parse(
        'https://nominatim.openstreetmap.org/reverse?'
        'lat=$lat&lon=$lng&format=json&addressdetails=1',
      );
      final response = await http
          .get(uri, headers: _nominatimHeaders)
          .timeout(const Duration(seconds: 6));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final addr = data['address'] as Map<String, dynamic>? ?? {};
        final shopBuilding =
            (addr['building'] ?? addr['house_number'] ?? addr['amenity'] ?? '')
                .toString();
        final streetParts = <String>[];
        for (final key in const [
          'road',
          'neighbourhood',
          'residential',
          'suburb',
          'quarter',
        ]) {
          final v = addr[key]?.toString().trim() ?? '';
          if (v.isNotEmpty && !streetParts.contains(v)) {
            streetParts.add(v);
          }
        }
        final city = (addr['city'] ??
                addr['town'] ??
                addr['village'] ??
                addr['state_district'] ??
                addr['county'] ??
                '')
            .toString();
        final state = (addr['state'] ?? '').toString();
        final pinCode = (addr['postcode'] ?? '').toString();
        final formatted = data['display_name']?.toString() ?? '';
        if (formatted.isNotEmpty || streetParts.isNotEmpty || city.isNotEmpty) {
          final parsed = ReverseGeocodeAddress(
            shopBuilding: shopBuilding,
            street: streetParts.join(', '),
            city: city,
            state: state,
            pinCode: pinCode,
            country: addr['country']?.toString() ?? 'India',
            formattedAddress: formatted,
            lat: lat,
            lng: lng,
          );
          _reverseCache[cacheKey] =
              _CachedReverse(parsed, DateTime.now().add(_cacheTtl));
          return parsed;
        }
      }
    } catch (_) {
      // Fallback to Go backend proxy if direct Nominatim is unreachable.
    }

    try {
      final res =
          await GoAuthService.instance.apiClient.reverseGeocode(lat, lng);
      if (res is Map<String, dynamic>) {
        final parsed = ReverseGeocodeAddress(
          shopBuilding: res['shop_building']?.toString() ?? '',
          street: res['street']?.toString() ?? '',
          city: res['city']?.toString() ?? '',
          state: res['state']?.toString() ?? '',
          pinCode: res['pin_code']?.toString() ?? '',
          country: res['country']?.toString() ?? 'India',
          formattedAddress: res['formatted_address']?.toString() ?? '',
          lat: lat,
          lng: lng,
        );
        _reverseCache[cacheKey] =
            _CachedReverse(parsed, DateTime.now().add(_cacheTtl));
        return parsed;
      }
    } catch (_) {
      return null;
    }

    return null;
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'location_geocoding_service.dart';

/// Calculates great-circle distance in kilometers between two coordinates.
double haversineDistanceKm(
  double lat1,
  double lng1,
  double lat2,
  double lng2,
) {
  const earthRadiusKm = 6371.0;
  final dLat = (lat2 - lat1) * math.pi / 180.0;
  final dLng = (lng2 - lng1) * math.pi / 180.0;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180.0) *
          math.cos(lat2 * math.pi / 180.0) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusKm * c;
}

/// Formats a distance in km cleanly (e.g. "250 m", "2.1 km", "136 km").
String formatDistanceKm(double km) {
  if (km < 1.0) {
    final meters = (km * 1000).round();
    return '$meters m';
  }
  if (km < 10.0) {
    return '${km.toStringAsFixed(1)} km';
  }
  return '${km.round()} km';
}

class CurrentLocationResult {
  final double latitude;
  final double longitude;
  final String addressLine1;
  final String addressLine2;
  final String city;
  final String state;
  final String postalCode;
  final String country;
  final String formattedAddress;

  const CurrentLocationResult({
    required this.latitude,
    required this.longitude,
    this.addressLine1 = '',
    this.addressLine2 = '',
    this.city = '',
    this.state = '',
    this.postalCode = '',
    this.country = 'India',
    this.formattedAddress = '',
  });

  /// Short primary locality title (e.g. "Hyder Nagar" or "Brindavan Colony").
  String get shortTitle {
    if (addressLine2.trim().isNotEmpty) {
      return addressLine2.split(',').first.trim();
    }
    if (addressLine1.trim().isNotEmpty) {
      return addressLine1.split(',').first.trim();
    }
    if (formattedAddress.trim().isNotEmpty) {
      return formattedAddress.split(',').first.trim();
    }
    if (city.trim().isNotEmpty) return city.trim();
    return 'Current Location';
  }

  /// Clean full address summary for subtitles and previews (avoids raw OSM
  /// administrative noise like "Ward 123 ... Municipal Corporation").
  String get formattedSummary {
    final parts = <String>[];
    void addUnique(String raw) {
      for (final seg in raw.split(',')) {
        final s = seg.trim();
        if (s.isNotEmpty &&
            !parts.any((p) => p.toLowerCase() == s.toLowerCase())) {
          parts.add(s);
        }
      }
    }

    addUnique(addressLine1);
    addUnique(addressLine2);
    addUnique(city);
    addUnique(state);
    addUnique(postalCode);
    if (parts.isNotEmpty) return parts.join(', ');
    return formattedAddress.trim();
  }

  /// Converts to the standard address map format used by HomeScreen,
  /// VendorCatalogScreen, and ApiClient.extractAddressCoordinates.
  Map<String, dynamic> toAddressMap() {
    final full = formattedSummary;
    return <String, dynamic>{
      'id': 'current_location',
      'label': shortTitle,
      'address_line1': addressLine1,
      'address_line2': addressLine2,
      'city': city,
      'state': state,
      'postal_code': postalCode,
      'country': country,
      'full_address': full,
      'latitude': latitude,
      'longitude': longitude,
      'is_default': false,
      'is_current_location': true,
    };
  }
}

class CurrentLocationFetchOutcome {
  final CurrentLocationResult? result;
  final String? errorMessage;

  const CurrentLocationFetchOutcome._({this.result, this.errorMessage});

  const CurrentLocationFetchOutcome.success(CurrentLocationResult result)
      : this._(result: result);

  const CurrentLocationFetchOutcome.failure(String message)
      : this._(errorMessage: message);

  bool get isSuccess => result != null;
}

typedef PositionFetcher = Future<({double lat, double lng})> Function();
typedef ReverseGeocoder = Future<ReverseGeocodeAddress?> Function(
    double lat, double lng);

/// Detects the user's current GPS/browser location via [Geolocator] and
/// resolves it into a structured address using OpenStreetMap Nominatim
/// ([LocationGeocodingService]).
class CurrentLocationService {
  CurrentLocationService._();
  static final CurrentLocationService instance = CurrentLocationService._();

  static const String _recentPrefsKey = 'dodo_recent_locations_v1';

  CurrentLocationResult? _cachedResult;
  Future<CurrentLocationFetchOutcome>? _inFlight;
  final List<CurrentLocationResult> _recentLocations = [];
  bool _recentsLoaded = false;

  @visibleForTesting
  PositionFetcher? testPositionFetcher;

  @visibleForTesting
  ReverseGeocoder? testReverseGeocoder;

  CurrentLocationResult? get cachedResult => _cachedResult;

  List<CurrentLocationResult> get recentLocations =>
      List.unmodifiable(_recentLocations);

  Map<String, dynamic>? get cachedAddressMap => _cachedResult?.toAddressMap();

  Future<List<CurrentLocationResult>> loadRecentLocations() async {
    if (_recentsLoaded) return recentLocations;
    _recentsLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_recentPrefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _recentLocations.clear();
          for (final item in decoded.whereType<Map>()) {
            final lat = (item['latitude'] as num?)?.toDouble();
            final lng = (item['longitude'] as num?)?.toDouble();
            if (lat == null || lng == null || (lat == 0 && lng == 0)) continue;
            _recentLocations.add(
              CurrentLocationResult(
                latitude: lat,
                longitude: lng,
                addressLine1: item['address_line1']?.toString() ?? '',
                addressLine2: item['address_line2']?.toString() ?? '',
                city: item['city']?.toString() ?? '',
                state: item['state']?.toString() ?? '',
                postalCode: item['postal_code']?.toString() ?? '',
                country: item['country']?.toString() ?? 'India',
                formattedAddress: item['formatted_address']?.toString() ?? '',
              ),
            );
          }
        }
      }
    } catch (_) {
      // Ignore storage errors in tests or restricted environments.
    }
    return recentLocations;
  }

  Future<void> addRecentLocation(CurrentLocationResult loc) async {
    if (loc.latitude == 0 && loc.longitude == 0) return;
    _recentLocations.removeWhere(
      (e) =>
          e.shortTitle.toLowerCase() == loc.shortTitle.toLowerCase() ||
          ((e.latitude - loc.latitude).abs() < 0.0005 &&
              (e.longitude - loc.longitude).abs() < 0.0005),
    );
    _recentLocations.insert(0, loc);
    if (_recentLocations.length > 5) {
      _recentLocations.removeRange(5, _recentLocations.length);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(
        _recentLocations
            .map((e) => {
                  'latitude': e.latitude,
                  'longitude': e.longitude,
                  'address_line1': e.addressLine1,
                  'address_line2': e.addressLine2,
                  'city': e.city,
                  'state': e.state,
                  'postal_code': e.postalCode,
                  'country': e.country,
                  'formatted_address': e.formattedAddress,
                })
            .toList(),
      );
      await prefs.setString(_recentPrefsKey, encoded);
    } catch (_) {}
  }

  void setCachedResult(CurrentLocationResult result) {
    _cachedResult = result;
  }

  void clearCache() {
    _cachedResult = null;
  }

  /// Detects the user's current location and reverse-geocodes it via OSM.
  ///
  /// When [silent] is true (e.g. automatic startup detection), failures are
  /// returned quietly without throwing. Results are cached for the session
  /// unless [forceRefresh] is true.
  Future<CurrentLocationFetchOutcome> detectCurrentLocation({
    bool forceRefresh = false,
    bool silent = false,
  }) async {
    if (!forceRefresh && _cachedResult != null) {
      return CurrentLocationFetchOutcome.success(_cachedResult!);
    }

    if (_inFlight != null && !forceRefresh) {
      return _inFlight!;
    }

    final future = _performDetection(forceRefresh: forceRefresh);
    _inFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight, future)) {
        _inFlight = null;
      }
    }
  }

  Future<CurrentLocationFetchOutcome> _performDetection({
    bool forceRefresh = false,
  }) async {
    try {
      final ({double lat, double lng}) coords;
      if (testPositionFetcher != null) {
        coords = await testPositionFetcher!();
      } else if (kIsWeb) {
        // On Web, calling getCurrentPosition directly triggers the browser's
        // permission prompt (if needed) and resolves immediately once the user
        // clicks Allow, avoiding double geolocation requests or premature timeouts.
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: LocationSettings(
            accuracy:
                forceRefresh ? LocationAccuracy.high : LocationAccuracy.medium,
          ),
        );
        coords = (lat: pos.latitude, lng: pos.longitude);
      } else {
        final serviceEnabled = await Geolocator.isLocationServiceEnabled();
        if (!serviceEnabled) {
          return const CurrentLocationFetchOutcome.failure(
            'Location services are disabled. Please enable GPS or search manually.',
          );
        }

        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.denied) {
          return const CurrentLocationFetchOutcome.failure(
            'Location permission denied. You can search or tap the map instead.',
          );
        }
        if (permission == LocationPermission.deniedForever) {
          return const CurrentLocationFetchOutcome.failure(
            'Location permission is permanently blocked in browser/device settings.',
          );
        }

        Position pos;
        try {
          pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 15),
            ),
          );
        } on TimeoutException {
          pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.medium,
              timeLimit: Duration(seconds: 10),
            ),
          );
        }
        coords = (lat: pos.latitude, lng: pos.longitude);
      }

      if (coords.lat == 0.0 && coords.lng == 0.0) {
        return const CurrentLocationFetchOutcome.failure(
          'Unable to determine your current coordinates.',
        );
      }

      ReverseGeocodeAddress? rev;
      try {
        rev = testReverseGeocoder != null
            ? await testReverseGeocoder!(coords.lat, coords.lng)
            : await LocationGeocodingService.instance
                .reverse(coords.lat, coords.lng);
      } catch (e) {
        debugPrint('CurrentLocationService reverse geocode error: $e');
        rev = null;
      }

      final detected = CurrentLocationResult(
        latitude: coords.lat,
        longitude: coords.lng,
        addressLine1: rev?.shopBuilding ?? '',
        addressLine2: rev?.street ?? '',
        city: rev?.city ?? '',
        state: rev?.state ?? '',
        postalCode: rev?.pinCode ?? '',
        country: rev?.country ?? 'India',
        formattedAddress: rev?.formattedAddress ?? '',
      );
      _cachedResult = detected;
      return CurrentLocationFetchOutcome.success(detected);
    } on TimeoutException {
      return const CurrentLocationFetchOutcome.failure(
        'Location request timed out. Please ensure Windows/Device Location is ON and try again.',
      );
    } catch (e) {
      debugPrint('CurrentLocationService error: $e');
      return const CurrentLocationFetchOutcome.failure(
        'Unable to detect current location. Check that browser & Windows Location permissions are enabled, or search/tap the map.',
      );
    }
  }
}

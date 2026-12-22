import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'location_geocoding_service.dart';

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

  /// Converts to the standard address map format used by HomeScreen,
  /// VendorCatalogScreen, and ApiClient.extractAddressCoordinates.
  Map<String, dynamic> toAddressMap() {
    final full = formattedAddress.isNotEmpty
        ? formattedAddress
        : [addressLine1, addressLine2, city, state, postalCode]
            .where((s) => s.trim().isNotEmpty)
            .join(', ');
    return <String, dynamic>{
      'id': 'current_location',
      'label': 'Current Location',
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

  CurrentLocationResult? _cachedResult;
  Future<CurrentLocationFetchOutcome>? _inFlight;

  @visibleForTesting
  PositionFetcher? testPositionFetcher;

  @visibleForTesting
  ReverseGeocoder? testReverseGeocoder;

  CurrentLocationResult? get cachedResult => _cachedResult;

  Map<String, dynamic>? get cachedAddressMap => _cachedResult?.toAddressMap();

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

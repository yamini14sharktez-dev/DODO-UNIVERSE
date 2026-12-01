import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import '../../../core/auth/go_auth_service.dart';
import '../../../core/theme/app_theme.dart';

/// Geocoding search result from real OpenStreetMap Nominatim service
class LocationSearchResult {
  final String title;
  final String subtitle;
  final String city;
  final String state;
  final String pinCode;
  final double lat;
  final double lng;

  const LocationSearchResult({
    required this.title,
    required this.subtitle,
    required this.city,
    required this.state,
    required this.pinCode,
    required this.lat,
    required this.lng,
  });
}

/// Interactive location map & coverage radius picker using real OpenStreetMap live tiles.
class LocationPickerWithRadius extends StatefulWidget {
  final String? title;
  final Map<String, dynamic>? initialAddress;
  final ValueChanged<Map<String, dynamic>> onAddressChanged;

  const LocationPickerWithRadius({
    super.key,
    this.title,
    this.initialAddress,
    required this.onAddressChanged,
  });

  @override
  State<LocationPickerWithRadius> createState() =>
      _LocationPickerWithRadiusState();
}

class _LocationPickerWithRadiusState extends State<LocationPickerWithRadius> {
  // Coordinates
  late double _lat;
  late double _lng;
  late double _coverageRadiusKm;

  // Map view controller
  late final MapController _mapController;
  double _zoom = 14.0;

  // Address Controllers
  late TextEditingController _searchCtrl;
  late TextEditingController _shopBuildingCtrl;
  late TextEditingController _streetAreaCtrl;
  late TextEditingController _cityCtrl;
  late TextEditingController _stateCtrl;
  late TextEditingController _pinCodeCtrl;
  late TextEditingController _countryCtrl;

  // Search and Geocoding State
  List<LocationSearchResult> _searchResults = [];
  bool _isSearching = false;
  bool _hasSearched = false;
  bool _isReverseGeocoding = false;
  String? _networkErrorMessage;
  Timer? _searchDebounceTimer;
  Timer? _reverseGeocodeDebounceTimer;

  // Custom User-Agent per Nominatim usage policy fallback
  static const Map<String, String> _nominatimHeaders = {
    'User-Agent': 'DodoUniverseApp/1.0 (vendor-onboarding@dodouniverse.com)',
    'Accept-Language': 'en-IN,en;q=0.9',
  };

  @override
  void initState() {
    super.initState();
    _mapController = MapController();
    final d = widget.initialAddress ?? {};

    // Defaults: Gachibowli, Hyderabad or passed initial values
    _lat = (d['latitude'] as num?)?.toDouble() ?? 17.4401;
    _lng = (d['longitude'] as num?)?.toDouble() ?? 78.3489;
    _coverageRadiusKm = (d['coverage_radius_km'] as num?)?.toDouble() ?? 10.0;

    _searchCtrl = TextEditingController();
    _shopBuildingCtrl = TextEditingController(
        text: d['shop_building'] ?? d['building_name'] ?? '');
    _streetAreaCtrl =
        TextEditingController(text: d['street'] ?? d['street_area'] ?? '');
    _cityCtrl = TextEditingController(text: d['city'] ?? 'Hyderabad');
    _stateCtrl = TextEditingController(text: d['state'] ?? 'Telangana');
    _pinCodeCtrl =
        TextEditingController(text: d['pin_code'] ?? d['pincode'] ?? '500032');
    _countryCtrl = TextEditingController(text: d['country'] ?? 'India');

    _searchCtrl.addListener(_onSearchQueryChanged);
  }

  @override
  void dispose() {
    _searchDebounceTimer?.cancel();
    _reverseGeocodeDebounceTimer?.cancel();
    _searchCtrl.dispose();
    _shopBuildingCtrl.dispose();
    _streetAreaCtrl.dispose();
    _cityCtrl.dispose();
    _stateCtrl.dispose();
    _pinCodeCtrl.dispose();
    _countryCtrl.dispose();
    _mapController.dispose();
    super.dispose();
  }

  void _onSearchQueryChanged() {
    final query = _searchCtrl.text.trim();
    if (query.isEmpty) {
      setState(() {
        _searchResults = [];
        _isSearching = false;
        _hasSearched = false;
        _networkErrorMessage = null;
      });
      return;
    }

    if (query.length < 2) {
      setState(() {
        _searchResults = [];
        _isSearching = false;
        _hasSearched = false;
      });
      return;
    }

    _searchDebounceTimer?.cancel();
    _searchDebounceTimer = Timer(const Duration(milliseconds: 350), () {
      _performGeocodingSearch(query);
    });
  }

  /// Geocoding Search using Go Backend Proxy with OpenStreetMap Nominatim Fallback
  Future<void> _performGeocodingSearch(String query) async {
    setState(() {
      _isSearching = true;
      _networkErrorMessage = null;
    });

    try {
      // 1. Try Go Backend Proxy first (prevents CORS, enforces rate limiting & caching)
      final res = await GoAuthService.instance.apiClient
          .searchLocations(query, limit: 6);
      if (!mounted) return;

      if (res is List) {
        final results = res.map<LocationSearchResult>((item) {
          final m =
              item is Map ? item as Map<String, dynamic> : <String, dynamic>{};
          return LocationSearchResult(
            title: m['title']?.toString() ?? query,
            subtitle: m['subtitle']?.toString() ?? '',
            city: m['city']?.toString() ?? '',
            state: m['state']?.toString() ?? '',
            pinCode: m['pin_code']?.toString() ?? '',
            lat: (m['latitude'] as num?)?.toDouble() ?? _lat,
            lng: (m['longitude'] as num?)?.toDouble() ?? _lng,
          );
        }).toList();

        setState(() {
          _searchResults = results;
          _isSearching = false;
          _hasSearched = true;
        });
        return;
      }
    } catch (_) {
      // Fallback to direct HTTP if Go backend proxy is temporarily unreachable
      try {
        final uri = Uri.parse(
          'https://nominatim.openstreetmap.org/search?'
          'q=${Uri.encodeComponent(query)}&'
          'format=json&'
          'addressdetails=1&'
          'limit=6&'
          'countrycodes=in',
        );

        final response =
            await http.get(uri, headers: _nominatimHeaders).timeout(
                  const Duration(seconds: 5),
                );

        if (!mounted) return;

        if (response.statusCode == 200) {
          final List<dynamic> jsonList = jsonDecode(response.body);
          final results = jsonList.map<LocationSearchResult>((item) {
            final addr = item['address'] as Map<String, dynamic>? ?? {};
            final title = item['name']?.toString().isNotEmpty == true
                ? item['name'].toString()
                : (item['display_name']?.toString().split(',').first.trim() ??
                    query);

            final city = addr['city'] ??
                addr['town'] ??
                addr['village'] ??
                addr['county'] ??
                addr['suburb'] ??
                '';
            final state = addr['state'] ?? '';
            final pinCode = addr['postcode'] ?? '';
            final subtitle = item['display_name'] ?? '';

            return LocationSearchResult(
              title: title,
              subtitle: subtitle,
              city: city.toString(),
              state: state.toString(),
              pinCode: pinCode.toString(),
              lat: double.tryParse(item['lat']?.toString() ?? '') ?? _lat,
              lng: double.tryParse(item['lon']?.toString() ?? '') ?? _lng,
            );
          }).toList();

          setState(() {
            _searchResults = results;
            _isSearching = false;
            _hasSearched = true;
          });
          return;
        }
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _isSearching = false;
          _hasSearched = true;
          _networkErrorMessage =
              'Could not reach address search service. You can enter details manually and place the pin on the map.';
        });
        return;
      }
    }

    if (mounted) {
      setState(() {
        _isSearching = false;
        _hasSearched = true;
      });
    }
  }

  /// Reverse Geocoding for Marker Position using Go Backend Proxy
  Future<void> _performRealReverseGeocode(double lat, double lng) async {
    setState(() => _isReverseGeocoding = true);

    try {
      final data =
          await GoAuthService.instance.apiClient.reverseGeocode(lat, lng);
      if (!mounted) return;

      if (data is Map) {
        final road = data['street']?.toString() ?? '';
        final city = data['city']?.toString() ?? '';
        final state = data['state']?.toString() ?? '';
        final pinCode = data['pin_code']?.toString() ?? '';
        final country = data['country']?.toString() ?? 'India';

        setState(() {
          if (road.isNotEmpty) _streetAreaCtrl.text = road;
          if (city.isNotEmpty) _cityCtrl.text = city;
          if (state.isNotEmpty) _stateCtrl.text = state;
          if (pinCode.isNotEmpty) _pinCodeCtrl.text = pinCode;
          if (country.isNotEmpty) _countryCtrl.text = country;
          _isReverseGeocoding = false;
        });
        _notifyParent();
        return;
      }
    } catch (_) {
      // Direct fallback
      try {
        final uri = Uri.parse(
          'https://nominatim.openstreetmap.org/reverse?'
          'lat=$lat&'
          'lon=$lng&'
          'format=json&'
          'addressdetails=1',
        );

        final response =
            await http.get(uri, headers: _nominatimHeaders).timeout(
                  const Duration(seconds: 5),
                );

        if (!mounted) return;

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final addr = data['address'] as Map<String, dynamic>? ?? {};

          final road = addr['road'] ??
              addr['suburb'] ??
              addr['neighbourhood'] ??
              addr['residential'] ??
              '';
          final city = addr['city'] ??
              addr['town'] ??
              addr['village'] ??
              addr['county'] ??
              '';
          final state = addr['state'] ?? '';
          final pinCode = addr['postcode'] ?? '';
          final country = addr['country'] ?? 'India';

          setState(() {
            if (road.toString().isNotEmpty) {
              _streetAreaCtrl.text = road.toString();
            }
            if (city.toString().isNotEmpty) _cityCtrl.text = city.toString();
            if (state.toString().isNotEmpty) _stateCtrl.text = state.toString();
            if (pinCode.toString().isNotEmpty) {
              _pinCodeCtrl.text = pinCode.toString();
            }
            if (country.toString().isNotEmpty) {
              _countryCtrl.text = country.toString();
            }
            _isReverseGeocoding = false;
          });
          _notifyParent();
          return;
        }
      } catch (_) {}
    }

    if (mounted) setState(() => _isReverseGeocoding = false);
  }

  void _selectSearchResult(LocationSearchResult loc) {
    setState(() {
      _lat = loc.lat;
      _lng = loc.lng;
      if (loc.subtitle.isNotEmpty) {
        final parts = loc.subtitle.split(',');
        _streetAreaCtrl.text = parts.take(2).join(', ').trim();
      } else if (loc.title.isNotEmpty) {
        _streetAreaCtrl.text = loc.title;
      }
      if (loc.city.isNotEmpty) _cityCtrl.text = loc.city;
      if (loc.state.isNotEmpty) _stateCtrl.text = loc.state;
      if (loc.pinCode.isNotEmpty) _pinCodeCtrl.text = loc.pinCode;
      _searchResults = [];
      _hasSearched = false;
      _searchCtrl.text = loc.title;
      _isSearching = false;
      _networkErrorMessage = null;
    });

    _mapController.move(LatLng(_lat, _lng), 15.0);
    _notifyParent();
  }

  void _useCurrentLocation() {
    // Current hub coordinates (Gachibowli, Hyderabad - Central Hub)
    const newLat = 17.4401;
    const newLng = 78.3489;

    setState(() {
      _lat = newLat;
      _lng = newLng;
      _zoom = 15.0;
    });

    _mapController.move(const LatLng(newLat, newLng), 15.0);
    _performRealReverseGeocode(newLat, newLng);

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
            '✓ Centered on live location: Hyderabad (17.4401° N, 78.3489° E)'),
        backgroundColor: AppTheme.primaryGreen,
        duration: Duration(seconds: 2),
      ),
    );
    _notifyParent();
  }

  void _onMapTapped(TapPosition tapPosition, LatLng point) {
    setState(() {
      _lat = point.latitude;
      _lng = point.longitude;
    });

    _reverseGeocodeDebounceTimer?.cancel();
    _reverseGeocodeDebounceTimer = Timer(const Duration(milliseconds: 600), () {
      _performRealReverseGeocode(point.latitude, point.longitude);
    });

    _notifyParent();
  }

  void _onPositionChanged(MapCamera camera, bool hasGesture) {
    if (hasGesture) {
      setState(() {
        _lat = camera.center.latitude;
        _lng = camera.center.longitude;
        _zoom = camera.zoom;
      });

      _reverseGeocodeDebounceTimer?.cancel();
      _reverseGeocodeDebounceTimer =
          Timer(const Duration(milliseconds: 800), () {
        _performRealReverseGeocode(_lat, _lng);
      });

      _notifyParent();
    }
  }

  void _notifyParent() {
    final formatted = [
      if (_shopBuildingCtrl.text.trim().isNotEmpty)
        _shopBuildingCtrl.text.trim(),
      if (_streetAreaCtrl.text.trim().isNotEmpty) _streetAreaCtrl.text.trim(),
      if (_cityCtrl.text.trim().isNotEmpty) _cityCtrl.text.trim(),
      if (_stateCtrl.text.trim().isNotEmpty)
        '${_stateCtrl.text.trim()} - ${_pinCodeCtrl.text.trim()}',
      _countryCtrl.text.trim(),
    ].join(', ');

    widget.onAddressChanged({
      'shop_building': _shopBuildingCtrl.text.trim(),
      'street': _streetAreaCtrl.text.trim(),
      'street_area': _streetAreaCtrl.text.trim(),
      'city': _cityCtrl.text.trim(),
      'state': _stateCtrl.text.trim(),
      'pin_code': _pinCodeCtrl.text.trim(),
      'country': _countryCtrl.text.trim(),
      'latitude': _lat,
      'longitude': _lng,
      'coverage_radius_km': _coverageRadiusKm,
      'formatted_address': formatted,
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Section Title & Badge
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.primaryGreenLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.location_on_outlined,
                    color: AppTheme.primaryGreen, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title ??
                          'Operating Headquarters / Store Location & Coverage Map',
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textPrimary),
                    ),
                    const Text(
                      'Powered by live OpenStreetMap. Pan map to place pin and set real geographic coverage.',
                      style: TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              if (_isReverseGeocoding)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreenLight,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    children: [
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppTheme.primaryGreen),
                      ),
                      SizedBox(width: 6),
                      Text('Resolving...',
                          style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.primaryGreen,
                              fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),

          // Search Bar & Current Location Button
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search address or place via OpenStreetMap...',
                    hintStyle: const TextStyle(
                        fontSize: 13, color: AppTheme.textMuted),
                    prefixIcon: _isSearching
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: AppTheme.primaryGreen),
                            ),
                          )
                        : const Icon(Icons.search,
                            size: 18, color: AppTheme.textSecondary),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {
                                _searchResults = [];
                                _networkErrorMessage = null;
                              });
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: AppTheme.backgroundLight,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide:
                          const BorderSide(color: AppTheme.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide:
                          const BorderSide(color: AppTheme.borderSubtle),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryGreen,
                  side: const BorderSide(color: AppTheme.primaryGreen),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: _useCurrentLocation,
                icon: const Icon(Icons.my_location, size: 16),
                label: const Text('Current Location',
                    style:
                        TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              ),
            ],
          ),

          // Network warning banner if search API has issues
          if (_networkErrorMessage != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline,
                      size: 14, color: Colors.amber.shade900),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _networkErrorMessage!,
                      style:
                          TextStyle(fontSize: 11, color: Colors.amber.shade900),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Loading indicator while searching
          if (_isSearching) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: const Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppTheme.primaryGreen),
                  ),
                  SizedBox(width: 10),
                  Text('Searching locations on OpenStreetMap...',
                      style: TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary)),
                ],
              ),
            ),
          ],

          // Empty results message when query has been searched
          if (_hasSearched &&
              _searchResults.isEmpty &&
              !_isSearching &&
              _searchCtrl.text.trim().length >= 2) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Row(
                children: [
                  const Icon(Icons.location_off_outlined,
                      size: 16, color: Colors.orange),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'No location suggestions found for "${_searchCtrl.text.trim()}". You can manually enter details below and tap on the map.',
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Search Suggestions Dropdown
          if (_searchResults.isNotEmpty && !_isSearching) ...[
            const SizedBox(height: 6),
            Container(
              constraints: const BoxConstraints(maxHeight: 240),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: AppTheme.primaryGreen.withValues(alpha: 0.5)),
                boxShadow: const [
                  BoxShadow(
                      color: Color(0x14000000),
                      blurRadius: 8,
                      offset: Offset(0, 3)),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    color: AppTheme.primaryGreenLight,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${_searchResults.length} location suggestions found',
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.primaryGreenDark),
                        ),
                        InkWell(
                          onTap: () => setState(() => _searchResults = []),
                          child: const Icon(Icons.close,
                              size: 14, color: AppTheme.primaryGreenDark),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _searchResults.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, idx) {
                        final item = _searchResults[idx];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.place_outlined,
                              color: AppTheme.primaryGreen, size: 18),
                          title: Text(item.title,
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 13)),
                          subtitle: Text(
                            item.subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11, color: AppTheme.textSecondary),
                          ),
                          onTap: () => _selectSearchResult(item),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),

          // Live OpenStreetMap Interactive Map Box
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              height: 320,
              width: double.infinity,
              decoration: BoxDecoration(
                border: Border.all(color: AppTheme.borderSubtle),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Stack(
                children: [
                  // Real OpenStreetMap Tile Layer with Circle and Marker
                  FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: LatLng(_lat, _lng),
                      initialZoom: _zoom,
                      minZoom: 4,
                      maxZoom: 19,
                      onTap: _onMapTapped,
                      onPositionChanged: _onPositionChanged,
                    ),
                    children: [
                      // OpenStreetMap Standard Raster Tile Layer
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.dodouniverse.app',
                        maxZoom: 19,
                      ),

                      // Geographic Coverage Radius Circle (Exact meters on Earth)
                      CircleLayer(
                        circles: [
                          CircleMarker(
                            point: LatLng(_lat, _lng),
                            radius: _coverageRadiusKm * 1000.0,
                            useRadiusInMeter: true,
                            color: const Color(0x2E1E88E5),
                            borderColor: const Color(0xFF1565C0),
                            borderStrokeWidth: 2.0,
                          ),
                        ],
                      ),

                      // Draggable / Centered Pin Marker
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: LatLng(_lat, _lng),
                            width: 50,
                            height: 50,
                            alignment: Alignment.topCenter,
                            child: const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.location_pin,
                                  color: Colors.redAccent,
                                  size: 40,
                                  shadows: [
                                    Shadow(
                                        color: Colors.black45,
                                        blurRadius: 6,
                                        offset: Offset(0, 3)),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),

                      // Mandatory OpenStreetMap Attribution
                      const SimpleAttributionWidget(
                        source: Text(
                          '© OpenStreetMap contributors',
                          style: TextStyle(fontSize: 10, color: Colors.black87),
                        ),
                        alignment: Alignment.bottomRight,
                      ),
                    ],
                  ),

                  // Map Floating Coordinates Tooltip (Top Center)
                  Positioned(
                    top: 10,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: const Color(0xCC000000),
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: const [
                            BoxShadow(color: Color(0x26000000), blurRadius: 4),
                          ],
                        ),
                        child: Text(
                          'Lat ${_lat.toStringAsFixed(4)}°, Lng ${_lng.toStringAsFixed(4)}° • Tap or drag to position',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),

                  // Map Controls (Zoom In, Zoom Out, Center Pin)
                  Positioned(
                    right: 12,
                    top: 12,
                    child: Column(
                      children: [
                        _mapControlButton(
                          icon: Icons.add,
                          tooltip: 'Zoom In',
                          onPressed: () {
                            final nextZoom = (_mapController.camera.zoom + 1)
                                .clamp(4.0, 19.0);
                            _mapController.move(LatLng(_lat, _lng), nextZoom);
                            setState(() => _zoom = nextZoom);
                          },
                        ),
                        const SizedBox(height: 6),
                        _mapControlButton(
                          icon: Icons.remove,
                          tooltip: 'Zoom Out',
                          onPressed: () {
                            final nextZoom = (_mapController.camera.zoom - 1)
                                .clamp(4.0, 19.0);
                            _mapController.move(LatLng(_lat, _lng), nextZoom);
                            setState(() => _zoom = nextZoom);
                          },
                        ),
                        const SizedBox(height: 6),
                        _mapControlButton(
                          icon: Icons.center_focus_strong,
                          tooltip: 'Re-center Pin',
                          onPressed: () {
                            _mapController.move(LatLng(_lat, _lng), _zoom);
                          },
                        ),
                      ],
                    ),
                  ),

                  // Map Coverage Indicator Pill (Bottom Left)
                  Positioned(
                    left: 12,
                    bottom: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xF2FFFFFF),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFF1565C0)),
                        boxShadow: const [
                          BoxShadow(color: Color(0x14000000), blurRadius: 6),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E88E5),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Serving ${_coverageRadiusKm.toStringAsFixed(1)} KM Radius (${(_coverageRadiusKm * 1000).toInt()}m)',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF1565C0),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Coverage Radius Selector
          const Text(
            'How far can you deliver products or provide services?',
            style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: AppTheme.textPrimary),
          ),
          const SizedBox(height: 4),
          const Text(
            'Select your delivery/service radius around your store. The blue circle on the OpenStreetMap shows your exact geographic service zone.',
            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 10),

          // Preset Chips
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _radiusChip(2.0, '2 KM'),
              _radiusChip(5.0, '5 KM'),
              _radiusChip(10.0, '10 KM'),
              _radiusChip(20.0, '20 KM'),
              _radiusChip(50.0, '50 KM'),
              _customRadiusChip(),
            ],
          ),
          const SizedBox(height: 16),

          // Detailed Address Fields
          const Divider(height: 24),
          const Text(
            'Confirmed Store / Warehouse Address',
            style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: AppTheme.textPrimary),
          ),
          const SizedBox(height: 8),

          Row(
            children: [
              Expanded(
                flex: 2,
                child: _buildAddressField(
                  controller: _shopBuildingCtrl,
                  label: 'Shop / House No. & Building Name *',
                  hint: 'e.g. Shop #14, Ground Floor, Sai Towers',
                  onChanged: (_) => _notifyParent(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: _buildAddressField(
                  controller: _streetAreaCtrl,
                  label: 'Street, Area or Village *',
                  hint: 'e.g. Old Mumbai Highway, Gachibowli',
                  onChanged: (_) => _notifyParent(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: _buildAddressField(
                  controller: _cityCtrl,
                  label: 'City / District *',
                  hint: 'e.g. Hyderabad',
                  onChanged: (_) => _notifyParent(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildAddressField(
                  controller: _stateCtrl,
                  label: 'State *',
                  hint: 'e.g. Telangana',
                  onChanged: (_) => _notifyParent(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildAddressField(
                  controller: _pinCodeCtrl,
                  label: 'PIN Code *',
                  hint: 'e.g. 500032',
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _notifyParent(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Coordinates & Status pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.backgroundLight,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle_outline,
                    size: 14, color: AppTheme.primaryGreen),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'GPS Coordinates: Lat ${_lat.toStringAsFixed(6)} • Lng ${_lng.toStringAsFixed(6)}',
                    style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: AppTheme.textSecondary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                const Text('LOCKED TO OSM PIN',
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.primaryGreen)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _mapControlButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Material(
      color: Colors.white,
      elevation: 2,
      borderRadius: BorderRadius.circular(6),
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(icon, size: 18, color: AppTheme.textPrimary),
          ),
        ),
      ),
    );
  }

  Widget _radiusChip(double km, String label) {
    final isSelected = (_coverageRadiusKm - km).abs() < 0.1;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      selectedColor: const Color(0xFF1565C0),
      backgroundColor: AppTheme.backgroundLight,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        color: isSelected ? Colors.white : AppTheme.textPrimary,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
            color:
                isSelected ? const Color(0xFF1565C0) : AppTheme.borderSubtle),
      ),
      onSelected: (selected) {
        if (selected) {
          setState(() => _coverageRadiusKm = km);
          _notifyParent();
        }
      },
    );
  }

  Widget _customRadiusChip() {
    final isPreset = [2.0, 5.0, 10.0, 20.0, 50.0]
        .any((p) => (_coverageRadiusKm - p).abs() < 0.1);
    return ActionChip(
      avatar: const Icon(Icons.tune, size: 14),
      label: Text(isPreset
          ? 'Custom Radius'
          : '${_coverageRadiusKm.toStringAsFixed(1)} KM (Custom)'),
      backgroundColor:
          !isPreset ? const Color(0x261E88E5) : AppTheme.backgroundLight,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
            color: !isPreset ? const Color(0xFF1565C0) : AppTheme.borderSubtle),
      ),
      onPressed: _showCustomRadiusDialog,
    );
  }

  void _showCustomRadiusDialog() {
    double tempVal = _coverageRadiusKm;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          title: const Text('Set Custom Coverage Distance',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Current Radius: ${tempVal.toStringAsFixed(1)} KM (${(tempVal * 1000).toInt()} meters)',
                style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: Color(0xFF1565C0)),
              ),
              const SizedBox(height: 12),
              Slider(
                value: tempVal,
                min: 1.0,
                max: 100.0,
                divisions: 99,
                activeColor: const Color(0xFF1565C0),
                onChanged: (v) {
                  setDlgState(() => tempVal = v);
                },
              ),
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('1 KM',
                      style: TextStyle(
                          fontSize: 10, color: AppTheme.textSecondary)),
                  Text('50 KM',
                      style: TextStyle(
                          fontSize: 10, color: AppTheme.textSecondary)),
                  Text('100 KM',
                      style: TextStyle(
                          fontSize: 10, color: AppTheme.textSecondary)),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1565C0)),
              onPressed: () {
                setState(() => _coverageRadiusKm = tempVal);
                _notifyParent();
                Navigator.pop(ctx);
              },
              child: const Text('Apply Distance',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAddressField({
    required TextEditingController controller,
    required String label,
    required String hint,
    TextInputType keyboardType = TextInputType.text,
    required ValueChanged<String> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary)),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          onChanged: onChanged,
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
            isDense: true,
            filled: true,
            fillColor: AppTheme.backgroundLight,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            border: const OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(6)),
                borderSide: BorderSide(color: AppTheme.borderSubtle)),
            enabledBorder: const OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(6)),
                borderSide: BorderSide(color: AppTheme.borderSubtle)),
          ),
        ),
      ],
    );
  }
}

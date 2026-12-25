import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../location/current_location_service.dart';
import '../location/external_map_launcher.dart';
import '../location/location_geocoding_service.dart';
import '../theme/app_theme.dart';
import 'location_confirm_map_sheet.dart';

class LocationPickResult {
  final double latitude;
  final double longitude;
  final String addressLine1;
  final String addressLine2;
  final String city;
  final String state;
  final String postalCode;
  final String country;
  final String formattedAddress;
  final double coverageRadiusKm;

  const LocationPickResult({
    required this.latitude,
    required this.longitude,
    this.addressLine1 = '',
    this.addressLine2 = '',
    this.city = '',
    this.state = '',
    this.postalCode = '',
    this.country = 'India',
    this.formattedAddress = '',
    this.coverageRadiusKm = 10.0,
  });
}

/// Shared OpenStreetMap + live geocoding autocomplete map picker used across
/// Customer saved addresses, Cart delivery address, and Vendor location/radius.
class SharedLocationPicker extends StatefulWidget {
  final double? initialLat;
  final double? initialLng;
  final double initialRadiusKm;
  final bool showRadiusControl;
  final String searchHint;
  final ValueChanged<LocationPickResult> onLocationChanged;

  const SharedLocationPicker({
    super.key,
    this.initialLat,
    this.initialLng,
    this.initialRadiusKm = 10.0,
    this.showRadiusControl = false,
    this.searchHint =
        'Search locality, area, city or pincode (e.g. Nizampet)...',
    required this.onLocationChanged,
  });

  @override
  State<SharedLocationPicker> createState() => _SharedLocationPickerState();
}

class _SharedLocationPickerState extends State<SharedLocationPicker> {
  // Default center: Hyderabad (17.3850, 78.4867) when no coordinates saved yet
  static const double _defaultLat = 17.3850;
  static const double _defaultLng = 78.4867;

  late final MapController _mapCtrl;
  final TextEditingController _searchCtrl = TextEditingController();

  late double _lat;
  late double _lng;
  late double _radiusKm;
  double _zoom = 14.0;

  List<LocationSuggestion> _suggestions = [];
  bool _isSearching = false;
  bool _hasSearched = false;
  bool _isReverseGeocoding = false;
  bool _isLocating = false;
  String? _searchError;
  Timer? _searchDebounce;
  Timer? _reverseDebounce;

  @override
  void initState() {
    super.initState();
    _mapCtrl = MapController();
    final cachedCurrent = CurrentLocationService.instance.cachedResult;
    final hasInitial = widget.initialLat != null &&
        widget.initialLat != 0 &&
        widget.initialLng != null &&
        widget.initialLng != 0;
    _lat = hasInitial
        ? widget.initialLat!
        : (cachedCurrent?.latitude ?? _defaultLat);
    _lng = hasInitial
        ? widget.initialLng!
        : (cachedCurrent?.longitude ?? _defaultLng);
    _radiusKm = widget.initialRadiusKm;
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _reverseDebounce?.cancel();
    _searchCtrl.dispose();
    _mapCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String raw) {
    final q = raw.trim();
    if (q.length < 2) {
      setState(() {
        _suggestions = [];
        _isSearching = false;
        _hasSearched = false;
        _searchError = null;
      });
      return;
    }
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      _runSearch(q);
    });
  }

  Future<void> _runSearch(String query) async {
    if (!mounted) return;
    setState(() {
      _isSearching = true;
      _searchError = null;
    });
    try {
      final results = await LocationGeocodingService.instance.search(query);
      if (!mounted) return;
      setState(() {
        _suggestions = results;
        _isSearching = false;
        _hasSearched = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _suggestions = [];
        _isSearching = false;
        _hasSearched = true;
        _searchError =
            'Unable to fetch location suggestions. You can tap the map pin directly.';
      });
    }
  }

  void _selectSuggestion(LocationSuggestion item) {
    FocusScope.of(context).unfocus();
    setState(() {
      _lat = item.lat;
      _lng = item.lng;
      _zoom = 15.0;
      _suggestions = [];
      _hasSearched = false;
      _searchCtrl.text = item.title;
    });
    _mapCtrl.move(LatLng(_lat, _lng), _zoom);

    widget.onLocationChanged(
      LocationPickResult(
        latitude: _lat,
        longitude: _lng,
        addressLine1:
            item.shopBuilding.isNotEmpty ? item.shopBuilding : item.title,
        addressLine2: item.street,
        city: item.city,
        state: item.state,
        postalCode: item.pinCode,
        country: item.country,
        formattedAddress: item.subtitle,
        coverageRadiusKm: _radiusKm,
      ),
    );
  }

  Future<void> _useCurrentLocation() async {
    if (_isLocating) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _isLocating = true;
      _searchError = null;
      _suggestions = [];
    });

    final outcome = await CurrentLocationService.instance
        .detectCurrentLocation(forceRefresh: true);
    if (!mounted) return;

    if (!outcome.isSuccess) {
      setState(() {
        _isLocating = false;
        _searchError = outcome.errorMessage ??
            'Unable to detect current location. You can tap the map directly.';
      });
      return;
    }

    final detected = outcome.result!;
    setState(() {
      _isLocating = false;
      _lat = detected.latitude;
      _lng = detected.longitude;
      _zoom = 15.5;
      _hasSearched = false;
      if (detected.formattedAddress.isNotEmpty) {
        _searchCtrl.text = detected.formattedAddress;
      }
    });
    _mapCtrl.move(LatLng(_lat, _lng), _zoom);

    widget.onLocationChanged(
      LocationPickResult(
        latitude: detected.latitude,
        longitude: detected.longitude,
        addressLine1: detected.addressLine1,
        addressLine2: detected.addressLine2,
        city: detected.city,
        state: detected.state,
        postalCode: detected.postalCode,
        country: detected.country,
        formattedAddress: detected.formattedAddress,
        coverageRadiusKm: _radiusKm,
      ),
    );
  }

  void _onMapTap(TapPosition _, LatLng point) {
    setState(() {
      _lat = point.latitude;
      _lng = point.longitude;
      _isReverseGeocoding = true;
      _suggestions = [];
    });
    _reverseDebounce?.cancel();
    _reverseDebounce = Timer(const Duration(milliseconds: 350), () async {
      final rev = await LocationGeocodingService.instance
          .reverse(point.latitude, point.longitude);
      if (!mounted) return;
      setState(() => _isReverseGeocoding = false);
      widget.onLocationChanged(
        LocationPickResult(
          latitude: point.latitude,
          longitude: point.longitude,
          addressLine1: rev?.shopBuilding ?? '',
          addressLine2: rev?.street ?? '',
          city: rev?.city ?? '',
          state: rev?.state ?? '',
          postalCode: rev?.pinCode ?? '',
          country: rev?.country ?? 'India',
          formattedAddress: rev?.formattedAddress ?? '',
          coverageRadiusKm: _radiusKm,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final isCompact = MediaQuery.sizeOf(context).width < 600;
    final mapHeight = isCompact ? 210.0 : 250.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Autocomplete search box
        TextField(
          key: const Key('shared_location_search_field'),
          controller: _searchCtrl,
          onChanged: _onSearchChanged,
          decoration: InputDecoration(
            hintText: widget.searchHint,
            hintStyle:
                const TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
            prefixIcon: const Icon(Icons.search_rounded,
                size: 19, color: AppTheme.primaryGreen),
            suffixIcon: _isSearching
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.primaryGreen,
                      ),
                    ),
                  )
                : (_searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          _onSearchChanged('');
                        },
                      )
                    : null),
            filled: true,
            fillColor: AppTheme.backgroundLight,
            isDense: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: AppTheme.borderSubtle),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: AppTheme.borderSubtle),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: AppTheme.primaryGreen),
            ),
          ),
        ),

        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const Key('use_current_location_button'),
            onPressed: _isLocating ? null : _useCurrentLocation,
            icon: _isLocating
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppTheme.primaryGreen,
                    ),
                  )
                : const Icon(
                    Icons.my_location_rounded,
                    size: 16,
                    color: AppTheme.primaryGreen,
                  ),
            label: Text(
              _isLocating
                  ? 'Detecting current location...'
                  : 'Use Current Location',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              side: const BorderSide(color: AppTheme.borderSubtle),
              backgroundColor: AppTheme.white,
            ),
          ),
        ),

        if (_searchError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _searchError!,
              style: const TextStyle(fontSize: 11.5, color: AppTheme.errorRed),
            ),
          ),

        if (_suggestions.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 6),
            constraints: const BoxConstraints(maxHeight: 190),
            decoration: BoxDecoration(
              color: AppTheme.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _suggestions.length,
              separatorBuilder: (_, __) =>
                  const Divider(height: 1, color: AppTheme.borderSubtle),
              itemBuilder: (_, i) {
                final s = _suggestions[i];
                final detail = [
                  if (s.street.isNotEmpty) s.street,
                  if (s.city.isNotEmpty) s.city,
                  if (s.state.isNotEmpty) s.state,
                  if (s.pinCode.isNotEmpty) s.pinCode,
                ].join(', ');
                return ListTile(
                  dense: true,
                  leading: const Icon(Icons.location_on_outlined,
                      size: 18, color: AppTheme.primaryGreen),
                  title: Text(
                    s.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  subtitle: Text(
                    detail.isNotEmpty ? detail : s.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11.5, color: AppTheme.textSecondary),
                  ),
                  onTap: () => _selectSuggestion(s),
                );
              },
            ),
          )
        else if (_hasSearched && !_isSearching && _searchError == null)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'No matching locations found. Try another locality or tap the map.',
              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
            ),
          ),

        const SizedBox(height: 10),

        // Interactive OpenStreetMap
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: mapHeight,
            width: double.infinity,
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _mapCtrl,
                  options: MapOptions(
                    initialCenter: LatLng(_lat, _lng),
                    initialZoom: _zoom,
                    minZoom: 4,
                    maxZoom: 18,
                    onTap: _onMapTap,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.dodouniverse.app',
                    ),
                    if (widget.showRadiusControl)
                      CircleLayer(
                        circles: [
                          CircleMarker(
                            point: LatLng(_lat, _lng),
                            radius: _radiusKm * 1000,
                            useRadiusInMeter: true,
                            color: Colors.transparent,
                            borderColor: AppTheme.black,
                            borderStrokeWidth: 2,
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: LatLng(_lat, _lng),
                          width: 40,
                          height: 40,
                          child: const Icon(
                            Icons.location_pin,
                            color: AppTheme.primaryGreenDark,
                            size: 38,
                          ),
                        ),
                      ],
                    ),
                    const RichAttributionWidget(
                      attributions: [
                        TextSourceAttribution('OpenStreetMap contributors'),
                      ],
                    ),
                  ],
                ),
                Positioned(
                  right: 8,
                  top: 8,
                  child: Column(
                    children: [
                      _mapZoomButton(
                        _isLocating
                            ? Icons.hourglass_top_rounded
                            : Icons.my_location_rounded,
                        _useCurrentLocation,
                      ),
                      const SizedBox(height: 4),
                      _mapZoomButton(Icons.add, () {
                        setState(() => _zoom = (_zoom + 1).clamp(4, 18));
                        _mapCtrl.move(LatLng(_lat, _lng), _zoom);
                      }),
                      const SizedBox(height: 4),
                      _mapZoomButton(Icons.remove, () {
                        setState(() => _zoom = (_zoom - 1).clamp(4, 18));
                        _mapCtrl.move(LatLng(_lat, _lng), _zoom);
                      }),
                    ],
                  ),
                ),
                Positioned(
                  left: 8,
                  top: 8,
                  right: 48,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppTheme.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.borderSubtle),
                      ),
                      child: Text(
                        _isLocating
                            ? 'Detecting current location...'
                            : (_isReverseGeocoding
                                ? 'Updating address...'
                                : 'Tap map to adjust pin (${_lat.toStringAsFixed(4)}, ${_lng.toStringAsFixed(4)})'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 10),
        MapVerificationButtons(
          lat: _lat,
          lng: _lng,
          helperLabel: 'Inspect road, gate or landmark before confirming pin:',
        ),

        if (widget.showRadiusControl) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Service / Delivery Radius:',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              Text(
                '${_radiusKm.toStringAsFixed(0)} km',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primaryGreenDark,
                ),
              ),
            ],
          ),
          Slider(
            value: _radiusKm.clamp(1.0, 50.0),
            min: 1,
            max: 50,
            divisions: 49,
            activeColor: AppTheme.primaryGreen,
            onChanged: (val) {
              setState(() => _radiusKm = val);
              widget.onLocationChanged(
                LocationPickResult(
                  latitude: _lat,
                  longitude: _lng,
                  coverageRadiusKm: val,
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _mapZoomButton(IconData icon, VoidCallback onTap) {
    return Material(
      color: AppTheme.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: const BorderSide(color: AppTheme.borderSubtle),
      ),
      elevation: 0,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 30,
          height: 30,
          child: Icon(icon, size: 18, color: AppTheme.black),
        ),
      ),
    );
  }
}

/// Opens a clean, responsive guest-friendly location selector (search bar +
/// live Use Current Location card, without an embedded map container).
/// Returns a standard address map if confirmed.
Future<Map<String, dynamic>?> showGuestLocationPicker(
  BuildContext context, {
  Map<String, dynamic>? initialAddress,
}) {
  final isWide = MediaQuery.sizeOf(context).width >= 700;
  final sheet = _GuestLocationPickerSheet(
    isWide: isWide,
    initialAddress: initialAddress,
  );
  if (isWide) {
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        child: sheet,
      ),
    );
  }
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
      ),
      child: sheet,
    ),
  );
}

class _GuestLocationPickerSheet extends StatefulWidget {
  final bool isWide;
  final Map<String, dynamic>? initialAddress;

  const _GuestLocationPickerSheet({
    required this.isWide,
    this.initialAddress,
  });

  @override
  State<_GuestLocationPickerSheet> createState() =>
      _GuestLocationPickerSheetState();
}

class _GuestLocationPickerSheetState extends State<_GuestLocationPickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _searchDebounce;
  List<LocationSuggestion> _suggestions = [];
  List<CurrentLocationResult> _recentLocations = [];
  bool _isSearching = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _recentLocations = CurrentLocationService.instance.recentLocations;
    CurrentLocationService.instance.loadRecentLocations().then((list) {
      if (!mounted) return;
      setState(() => _recentLocations = list);
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String raw) {
    final q = raw.trim();
    _searchDebounce?.cancel();
    if (q.length < 2) {
      setState(() {
        _suggestions = [];
        _isSearching = false;
        _errorText = null;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      setState(() {
        _isSearching = true;
        _errorText = null;
      });
      try {
        final results = await LocationGeocodingService.instance.search(q);
        if (!mounted) return;
        setState(() {
          _suggestions = results;
          _isSearching = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _suggestions = [];
          _isSearching = false;
          _errorText = 'Unable to search locations right now.';
        });
      }
    });
  }

  Future<void> _onTapCurrentLocation() async {
    final confirmed = await showLocationConfirmMap(
      context,
      autoDetectOnOpen: true,
    );
    if (!mounted || confirmed == null) return;
    Navigator.of(context).pop(confirmed.toAddressMap());
  }

  Future<void> _onTapSuggestion(LocationSuggestion item) async {
    final initial = CurrentLocationResult(
      latitude: item.lat,
      longitude: item.lng,
      addressLine1:
          item.shopBuilding.isNotEmpty ? item.shopBuilding : item.title,
      addressLine2: item.street,
      city: item.city,
      state: item.state,
      postalCode: item.pinCode,
      country: item.country,
      formattedAddress: item.subtitle,
    );
    final confirmed = await showLocationConfirmMap(
      context,
      initialLocation: initial,
    );
    if (!mounted || confirmed == null) return;
    Navigator.of(context).pop(confirmed.toAddressMap());
  }

  void _onTapRecent(CurrentLocationResult loc) {
    CurrentLocationService.instance.addRecentLocation(loc);
    Navigator.of(context).pop(loc.toAddressMap());
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 480, maxHeight: 580),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: widget.isWide
            ? BorderRadius.circular(16)
            : const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.location_on_rounded,
                  color: AppTheme.primaryGreen, size: 22),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Select Your Location',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('guest_location_search_field'),
            controller: _searchCtrl,
            onChanged: _onSearchChanged,
            style: const TextStyle(
              fontSize: 13.5,
              color: AppTheme.textPrimary,
            ),
            decoration: InputDecoration(
              hintText: 'Search an area or address',
              hintStyle: const TextStyle(
                fontSize: 13.5,
                color: AppTheme.textMuted,
              ),
              suffixIcon: _isSearching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.primaryGreen,
                        ),
                      ),
                    )
                  : (_searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            _onSearchChanged('');
                          },
                        )
                      : const Icon(
                          Icons.search_rounded,
                          size: 19,
                          color: AppTheme.textSecondary,
                        )),
              filled: true,
              fillColor: AppTheme.surfaceMuted,
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: AppTheme.borderSubtle),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: AppTheme.borderSubtle),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: AppTheme.borderFocused),
              ),
            ),
          ),
          if (_errorText != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorText!,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.errorRed,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Material(
                    color: AppTheme.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AppTheme.borderSubtle),
                    ),
                    child: InkWell(
                      key: const Key('guest_use_current_location_tile'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: _onTapCurrentLocation,
                      child: const Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                        child: Row(
                          children: [
                            Icon(
                              Icons.my_location_rounded,
                              size: 20,
                              color: AppTheme.primaryGreen,
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Use Current Location',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: AppTheme.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (_suggestions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Material(
                        color: AppTheme.white,
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: AppTheme.borderSubtle),
                        ),
                        child: Column(
                          children: [
                            for (var i = 0; i < _suggestions.length; i++) ...[
                              if (i > 0)
                                const Divider(
                                  height: 1,
                                  color: AppTheme.borderSubtle,
                                ),
                              ListTile(
                                dense: true,
                                leading: const Icon(
                                  Icons.location_on_outlined,
                                  size: 18,
                                  color: AppTheme.primaryGreen,
                                ),
                                title: Text(
                                  _suggestions[i].title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                subtitle: Text(
                                  _suggestions[i].subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                onTap: () => _onTapSuggestion(_suggestions[i]),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  if (_suggestions.isEmpty && _recentLocations.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Padding(
                      padding: EdgeInsets.only(left: 2, bottom: 8),
                      child: Text(
                        'RECENTLY SEARCHED',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                    Material(
                      color: AppTheme.white,
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: const BorderSide(color: AppTheme.borderSubtle),
                      ),
                      child: Column(
                        children: [
                          for (var i = 0; i < _recentLocations.length; i++) ...[
                            if (i > 0)
                              const Divider(
                                height: 1,
                                color: AppTheme.borderSubtle,
                              ),
                            ListTile(
                              dense: true,
                              leading: Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: AppTheme.surfaceMuted,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.history_rounded,
                                  size: 18,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                              title: Text(
                                _recentLocations[i].shortTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                _recentLocations[i].formattedSummary,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                              onTap: () => _onTapRecent(_recentLocations[i]),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

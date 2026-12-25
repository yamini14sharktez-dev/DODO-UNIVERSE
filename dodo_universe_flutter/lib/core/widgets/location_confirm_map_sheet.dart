import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../location/current_location_service.dart';
import '../location/location_geocoding_service.dart';
import '../theme/app_theme.dart';

/// Step 2 of the Swiggy-style location flow:
/// Opens an interactive OpenStreetMap confirmation view with a top search bar,
/// floating "Current location" button, locality preview card, and
/// "Confirm & proceed" CTA.
Future<CurrentLocationResult?> showLocationConfirmMap(
  BuildContext context, {
  CurrentLocationResult? initialLocation,
  bool autoDetectOnOpen = false,
}) {
  final isWide = MediaQuery.sizeOf(context).width >= 700;
  final body = _LocationConfirmMapBody(
    isWide: isWide,
    initialLocation: initialLocation,
    autoDetectOnOpen: autoDetectOnOpen,
  );
  if (isWide) {
    return showDialog<CurrentLocationResult>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(20),
        child: body,
      ),
    );
  }
  return showModalBottomSheet<CurrentLocationResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
      ),
      child: body,
    ),
  );
}

class _LocationConfirmMapBody extends StatefulWidget {
  final bool isWide;
  final CurrentLocationResult? initialLocation;
  final bool autoDetectOnOpen;

  const _LocationConfirmMapBody({
    required this.isWide,
    this.initialLocation,
    this.autoDetectOnOpen = false,
  });

  @override
  State<_LocationConfirmMapBody> createState() =>
      _LocationConfirmMapBodyState();
}

class _LocationConfirmMapBodyState extends State<_LocationConfirmMapBody> {
  static const double _defaultLat = 17.3850;
  static const double _defaultLng = 78.4867;

  late final MapController _mapCtrl;
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _searchDebounce;
  Timer? _reverseDebounce;

  late double _lat;
  late double _lng;
  double _zoom = 16.0;
  CurrentLocationResult? _currentSelection;
  List<LocationSuggestion> _suggestions = [];
  bool _isSearching = false;
  bool _isLocating = false;
  bool _isReverseGeocoding = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _mapCtrl = MapController();
    final init =
        widget.initialLocation ?? CurrentLocationService.instance.cachedResult;
    if (init != null && (init.latitude != 0 || init.longitude != 0)) {
      _lat = init.latitude;
      _lng = init.longitude;
      _currentSelection = init;
    } else {
      _lat = _defaultLat;
      _lng = _defaultLng;
    }

    if (widget.autoDetectOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _detectCurrentLocation();
      });
    } else if (_currentSelection == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reverseGeocodePoint(_lat, _lng);
      });
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _reverseDebounce?.cancel();
    _searchCtrl.dispose();
    _mapCtrl.dispose();
    super.dispose();
  }

  Future<void> _detectCurrentLocation() async {
    if (_isLocating) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _isLocating = true;
      _errorText = null;
      _suggestions = [];
    });
    final outcome = await CurrentLocationService.instance
        .detectCurrentLocation(forceRefresh: true);
    if (!mounted) return;
    if (!outcome.isSuccess) {
      setState(() {
        _isLocating = false;
        _errorText = outcome.errorMessage ??
            'Unable to detect current location. Tap the map to pick a pin.';
      });
      return;
    }
    final detected = outcome.result!;
    setState(() {
      _isLocating = false;
      _lat = detected.latitude;
      _lng = detected.longitude;
      _zoom = 16.5;
      _currentSelection = detected;
    });
    _mapCtrl.move(LatLng(_lat, _lng), _zoom);
  }

  void _onSearchChanged(String raw) {
    final q = raw.trim();
    _searchDebounce?.cancel();
    if (q.length < 2) {
      setState(() {
        _suggestions = [];
        _isSearching = false;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      setState(() => _isSearching = true);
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
        });
      }
    });
  }

  void _selectSuggestion(LocationSuggestion item) {
    FocusScope.of(context).unfocus();
    final res = CurrentLocationResult(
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
    setState(() {
      _lat = res.latitude;
      _lng = res.longitude;
      _zoom = 16.0;
      _currentSelection = res;
      _suggestions = [];
      _searchCtrl.clear();
      _errorText = null;
    });
    _mapCtrl.move(LatLng(_lat, _lng), _zoom);
  }

  void _onMapTap(TapPosition _, LatLng point) {
    FocusScope.of(context).unfocus();
    setState(() {
      _lat = point.latitude;
      _lng = point.longitude;
      _suggestions = [];
      _errorText = null;
    });
    _reverseDebounce?.cancel();
    _reverseDebounce = Timer(const Duration(milliseconds: 300), () {
      _reverseGeocodePoint(point.latitude, point.longitude);
    });
  }

  Future<void> _reverseGeocodePoint(double lat, double lng) async {
    if (!mounted) return;
    setState(() => _isReverseGeocoding = true);
    try {
      final rev = await LocationGeocodingService.instance.reverse(lat, lng);
      if (!mounted) return;
      setState(() {
        _isReverseGeocoding = false;
        _currentSelection = CurrentLocationResult(
          latitude: lat,
          longitude: lng,
          addressLine1: rev?.shopBuilding ?? '',
          addressLine2: rev?.street ?? '',
          city: rev?.city ?? '',
          state: rev?.state ?? '',
          postalCode: rev?.pinCode ?? '',
          country: rev?.country ?? 'India',
          formattedAddress: rev?.formattedAddress ?? '',
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isReverseGeocoding = false;
        _currentSelection = CurrentLocationResult(
          latitude: lat,
          longitude: lng,
        );
      });
    }
  }

  void _confirmAndProceed() {
    final result = _currentSelection ??
        CurrentLocationResult(latitude: _lat, longitude: _lng);
    CurrentLocationService.instance.addRecentLocation(result);
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final sheetHeight = widget.isWide
        ? (size.height * 0.82).clamp(480.0, 660.0)
        : (size.height * 0.88).clamp(460.0, 780.0);
    final title = _isLocating
        ? 'Detecting location...'
        : (_isReverseGeocoding
            ? 'Updating address...'
            : (_currentSelection?.shortTitle ?? 'Selected Location'));
    final subtitle = _isLocating || _isReverseGeocoding
        ? 'Fetching exact address from OpenStreetMap'
        : (_currentSelection?.formattedSummary.isNotEmpty == true
            ? _currentSelection!.formattedSummary
            : '${_lat.toStringAsFixed(4)}, ${_lng.toStringAsFixed(4)}');

    return Container(
      constraints: BoxConstraints(
        maxWidth: widget.isWide ? 560 : double.infinity,
        maxHeight: sheetHeight,
      ),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: widget.isWide
            ? BorderRadius.circular(18)
            : const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        children: [
          // Top bar: Back + Search an area or address
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 12, 14, 10),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_rounded,
                      color: AppTheme.textPrimary),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: TextField(
                    key: const Key('confirm_map_search_field'),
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
                                  icon:
                                      const Icon(Icons.close_rounded, size: 18),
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
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide:
                            const BorderSide(color: AppTheme.borderSubtle),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide:
                            const BorderSide(color: AppTheme.borderSubtle),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide:
                            const BorderSide(color: AppTheme.borderFocused),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Interactive OpenStreetMap
          Expanded(
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _mapCtrl,
                  options: MapOptions(
                    initialCenter: LatLng(_lat, _lng),
                    initialZoom: _zoom,
                    onTap: _onMapTap,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.dodouniverse.app',
                    ),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: LatLng(_lat, _lng),
                          width: 44,
                          height: 44,
                          child: const Icon(
                            Icons.location_pin,
                            color: AppTheme.primaryGreenDark,
                            size: 42,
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

                // Search suggestions dropdown floating over the map
                if (_suggestions.isNotEmpty)
                  Positioned(
                    top: 6,
                    left: 14,
                    right: 14,
                    child: Material(
                      elevation: 4,
                      color: AppTheme.white,
                      borderRadius: BorderRadius.circular(12),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: _suggestions.length,
                          separatorBuilder: (_, __) => const Divider(
                              height: 1, color: AppTheme.borderSubtle),
                          itemBuilder: (_, i) {
                            final s = _suggestions[i];
                            return ListTile(
                              dense: true,
                              leading: const Icon(
                                Icons.location_on_outlined,
                                size: 18,
                                color: AppTheme.primaryGreen,
                              ),
                              title: Text(
                                s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              subtitle: Text(
                                s.subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                              onTap: () => _selectSuggestion(s),
                            );
                          },
                        ),
                      ),
                    ),
                  ),

                // Zoom controls
                Positioned(
                  right: 12,
                  top: 12,
                  child: Column(
                    children: [
                      _zoomBtn(Icons.add, () {
                        setState(() => _zoom = (_zoom + 1).clamp(4, 18));
                        _mapCtrl.move(LatLng(_lat, _lng), _zoom);
                      }),
                      const SizedBox(height: 6),
                      _zoomBtn(Icons.remove, () {
                        setState(() => _zoom = (_zoom - 1).clamp(4, 18));
                        _mapCtrl.move(LatLng(_lat, _lng), _zoom);
                      }),
                    ],
                  ),
                ),

                // Floating "Current location" pill button (Swiggy style)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 14,
                  child: Center(
                    child: Material(
                      elevation: 3,
                      color: AppTheme.white,
                      borderRadius: BorderRadius.circular(24),
                      child: InkWell(
                        onTap: _isLocating ? null : _detectCurrentLocation,
                        borderRadius: BorderRadius.circular(24),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 9),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _isLocating
                                  ? const SizedBox(
                                      width: 15,
                                      height: 15,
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
                              const SizedBox(width: 6),
                              const Text(
                                'Current location',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Bottom confirmation card (Swiggy style)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            decoration: const BoxDecoration(
              color: AppTheme.surfaceWhite,
              border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_errorText != null) ...[
                  Text(
                    _errorText!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.errorRed,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(
                        Icons.location_on_rounded,
                        size: 20,
                        color: AppTheme.primaryGreen,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            subtitle,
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
                  ],
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  key: const Key('confirm_location_proceed_button'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.black,
                    foregroundColor: AppTheme.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: (_isLocating || _isReverseGeocoding)
                      ? null
                      : _confirmAndProceed,
                  child: const Text(
                    'Confirm & proceed',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _zoomBtn(IconData icon, VoidCallback onTap) {
    return Material(
      elevation: 2,
      color: AppTheme.white,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 34,
          height: 34,
          child: Icon(icon, size: 18, color: AppTheme.black),
        ),
      ),
    );
  }
}

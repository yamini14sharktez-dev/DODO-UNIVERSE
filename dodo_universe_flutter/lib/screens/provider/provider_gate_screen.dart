
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../notifications/notifications_screen.dart';
import 'global_registration_screen.dart';
import 'vendor_hub_screen.dart';

/// ProviderGateScreen controls the sequential vendor onboarding flow:
/// 1. If not registered or draft -> Shows Global Vendor Registration form directly.
/// 2. If submitted / pending review -> Shows Submitted Registration Overview with OpenStreetMap & locked Main Services notice.
/// 3. If approved -> Unlocks Stage 2 Main Services selection!
/// 4. If rejected / info required -> Shows Admin feedback and allows updating & resubmission.
/// 5. If suspended -> Shows Account Suspended notice.
class ProviderGateScreen extends StatefulWidget {
  const ProviderGateScreen({super.key});

  @override
  State<ProviderGateScreen> createState() => _ProviderGateScreenState();
}

class _ProviderGateScreenState extends State<ProviderGateScreen>
    with AutoRefreshMixin<ProviderGateScreen> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  String? _error;
  Map<String, dynamic>? _registrationData;

  @override
  Set<SyncTopic> get syncTopics => const {SyncTopic.vendorStatus};

  @override
  Duration? get autoRefreshInterval => const Duration(seconds: 30);

  @override
  Future<void> onAutoRefresh({required bool silent}) async {
    final status = _registrationData?['status']?.toString().toLowerCase() ?? '';
    if (status == 'approved') {
      // Once approved and inside VendorHubScreen, avoid unnecessary re-checks on timer.
      return;
    }
    await _checkStatus(silent: true);
  }

  @override
  void initState() {
    super.initState();
    _checkStatus();
  }

  Future<void> _checkStatus({bool silent = false}) async {
    final shouldSilent = silent || _hasLoadedOnce;
    if (!shouldSilent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    final token = _api.accessToken ?? await _api.tokenStorage.getAccessToken();
    if (token == null || token.isEmpty) {
      if (mounted) {
        setState(() {
          _registrationData = {'status': 'not_started'};
          _hasLoadedOnce = true;
          _isLoading = false;
          _error = null;
        });
      }
      return;
    }

    try {
      final res = await _api.getGlobalVendorStatus();
      if (mounted) {
        setState(() {
          _registrationData = res is Map<String, dynamic> ? res : null;
          _hasLoadedOnce = true;
          _isLoading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && !shouldSilent) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  void _openRegistrationScreen() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GlobalRegistrationScreen(
          initialData: _registrationData,
          onSaved: _checkStatus,
          isEmbedded: false,
        ),
      ),
    );
  }

  PreferredSizeWidget _buildStandaloneAppBar(String title) {
    return AppBar(
      backgroundColor: AppTheme.surfaceWhite,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(height: 1, color: AppTheme.borderSubtle),
      ),
      title: Text(
        title,
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 16,
          color: AppTheme.textPrimary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isStandaloneRoute = Navigator.of(context).canPop();

    if (_isLoading) {
      const loader = Center(
        child: CircularProgressIndicator(color: AppTheme.primaryGreen),
      );
      if (isStandaloneRoute) {
        return Scaffold(
          backgroundColor: AppTheme.surfaceWhite,
          appBar: _buildStandaloneAppBar('Provider Portal'),
          body: loader,
        );
      }
      return loader;
    }

    if (_error != null) {
      final errorBody = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 12),
              const Text('Failed to check status',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.grey, fontSize: 13)),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                icon: const Icon(Icons.refresh),
                label: const Text('Try Again'),
                onPressed: _checkStatus,
              ),
            ],
          ),
        ),
      );
      if (isStandaloneRoute) {
        return Scaffold(
          backgroundColor: AppTheme.surfaceWhite,
          appBar: _buildStandaloneAppBar('Provider Portal'),
          body: errorBody,
        );
      }
      return errorBody;
    }

    final status = _registrationData?['status']?.toString() ?? 'not_started';

    // 1. If approved, unlock and display Vendor Hub (Overview, Trade Access, My Offerings)
    if (status == 'approved') {
      return VendorHubScreen(
        globalRegistration: _registrationData!,
        onStatusChanged: _checkStatus,
      );
    }

    // 2. If not registered or draft, render Global Vendor Registration directly!
    // No Main Services, no listings, and no intermediate button required.
    if (status == 'not_started' || status == 'draft') {
      final regForm = GlobalRegistrationScreen(
        initialData: _registrationData,
        onSaved: _checkStatus,
        isEmbedded: true,
      );
      if (isStandaloneRoute) {
        return Scaffold(
          backgroundColor: AppTheme.backgroundLight,
          appBar: _buildStandaloneAppBar('Provider Registration'),
          body: regForm,
        );
      }
      return regForm;
    }

    // 3. If submitted and pending Admin review, show Submitted Registration Overview with OpenStreetMap
    if (status == 'submitted' ||
        status == 'pending_review' ||
        status == 'under_review' ||
        status == 'legacy_pending_review') {
      return _buildSubmittedOverviewScreen(status);
    }

    // 4. If rejected or suspended, show the gated review action screen
    return _buildReviewActionScreen(status);
  }

  /// Screen displayed after successful Global Vendor Registration submission while awaiting Admin approval
  Widget _buildSubmittedOverviewScreen(String status) {
    final reg = _registrationData ?? const <String, dynamic>{};
    final bName = reg['business_name']?.toString().trim() ?? '';
    final lName = reg['legal_name']?.toString().trim() ?? '';
    final bType = reg['business_type']?.toString().trim() ?? '';
    final phone = reg['contact_phone']?.toString().trim() ?? '';
    final email = reg['contact_email']?.toString().trim() ?? '';

    final rawAddr = reg['business_address'];
    final addrObj = rawAddr is Map
        ? Map<String, dynamic>.from(rawAddr)
        : const <String, dynamic>{};
    final lat =
        _parseOptionalDouble(addrObj['latitude'] ?? reg['latitude']);
    final lng =
        _parseOptionalDouble(addrObj['longitude'] ?? reg['longitude']);
    final radiusKm = _parseOptionalDouble(
      addrObj['coverage_radius_km'] ?? reg['coverage_radius_km'],
    );

    final formattedAddr = [
      if (addrObj['shop_building']?.toString().trim().isNotEmpty == true)
        addrObj['shop_building'].toString().trim(),
      if (addrObj['street']?.toString().trim().isNotEmpty == true)
        addrObj['street'].toString().trim(),
      if (addrObj['street_area']?.toString().trim().isNotEmpty == true &&
          addrObj['street_area'] != addrObj['street'])
        addrObj['street_area'].toString().trim(),
      if (addrObj['city']?.toString().trim().isNotEmpty == true)
        addrObj['city'].toString().trim(),
      if (addrObj['state']?.toString().trim().isNotEmpty == true)
        '${addrObj['state'].toString().trim()}${addrObj['pin_code']?.toString().trim().isNotEmpty == true ? ' - ${addrObj['pin_code'].toString().trim()}' : ''}',
      if (addrObj['country']?.toString().trim().isNotEmpty == true)
        addrObj['country'].toString().trim(),
    ].join(', ');

    final statusBadgeLabel = _submittedStatusBadgeLabel(status);

    return Scaffold(
      backgroundColor: AppTheme.surfaceWhite,
      appBar: AppBar(
        backgroundColor: AppTheme.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: AppTheme.borderSubtle),
        ),
        title: const Text(
          'Vendor Portal — Registration Status',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 16,
            color: AppTheme.textPrimary,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppTheme.textPrimary),
            tooltip: 'Refresh Status',
            onPressed: _checkStatus,
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: ResponsiveContainer(
          maxWidth: 1120,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Stage 1 – Registration Status Card
              _buildStage1StatusBanner(statusBadgeLabel),
              const SizedBox(height: 20),

              // 2. Submitted Business Profile & Interactive Map
              ResponsiveBuilder(
                mobile: (context, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildSubmittedProfileCard(
                      businessName: bName,
                      legalName: lName,
                      businessConstitution: bType,
                      phone: phone,
                      email: email,
                      confirmedAddress: formattedAddr,
                      isCompact: true,
                    ),
                    const SizedBox(height: 16),
                    _buildCoverageMapCard(
                      lat: lat,
                      lng: lng,
                      radiusKm: radiusKm,
                      mapHeight: 240,
                    ),
                  ],
                ),
                tablet: (context, constraints) {
                  if (constraints.maxWidth >= 820) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: _buildSubmittedProfileCard(
                            businessName: bName,
                            legalName: lName,
                            businessConstitution: bType,
                            phone: phone,
                            email: email,
                            confirmedAddress: formattedAddr,
                            isCompact: false,
                          ),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          flex: 6,
                          child: _buildCoverageMapCard(
                            lat: lat,
                            lng: lng,
                            radiusKm: radiusKm,
                            mapHeight: 290,
                          ),
                        ),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildSubmittedProfileCard(
                        businessName: bName,
                        legalName: lName,
                        businessConstitution: bType,
                        phone: phone,
                        email: email,
                        confirmedAddress: formattedAddr,
                        isCompact: false,
                      ),
                      const SizedBox(height: 20),
                      _buildCoverageMapCard(
                        lat: lat,
                        lng: lng,
                        radiusKm: radiusKm,
                        mapHeight: 270,
                      ),
                    ],
                  );
                },
                desktop: (context, _) => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 5,
                      child: _buildSubmittedProfileCard(
                        businessName: bName,
                        legalName: lName,
                        businessConstitution: bType,
                        phone: phone,
                        email: email,
                        confirmedAddress: formattedAddr,
                        isCompact: false,
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      flex: 6,
                      child: _buildCoverageMapCard(
                        lat: lat,
                        lng: lng,
                        radiusKm: radiusKm,
                        mapHeight: 235,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // 3. Stage 2 – Main Services Access (Locked)
              _buildStage2LockedCard(),
            ],
          ),
        ),
      ),
    );
  }

  double? _parseOptionalDouble(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw.toString().trim());
  }

  String _submittedStatusBadgeLabel(String status) {
    switch (status.trim().toLowerCase()) {
      case 'submitted':
      case 'pending_review':
      case 'under_review':
      case 'legacy_pending_review':
        return 'Pending Admin Approval';
      default:
        return status
            .replaceAll('_', ' ')
            .split(' ')
            .where((w) => w.isNotEmpty)
            .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
            .join(' ');
    }
  }

  double _initialMapZoomForRadius(double? radiusKm) {
    if (radiusKm == null || radiusKm <= 0) return 14.0;
    if (radiusKm >= 35) return 9.8;
    if (radiusKm >= 18) return 10.8;
    if (radiusKm >= 10) return 11.6;
    if (radiusKm >= 5) return 12.6;
    return 13.6;
  }

  Widget _buildStage1StatusBanner(String statusBadgeLabel) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: const Color(0xFFF1FBF6),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppTheme.primaryGreen.withValues(alpha: 0.25),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 600;
          final checkIcon = Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              color: AppTheme.primaryGreen,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.check_rounded,
              color: Colors.white,
              size: 22,
            ),
          );
          const heading = Text(
            'Stage 1 Global Registration Submitted',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppTheme.primaryGreenDark,
            ),
          );
          final statusBadge = Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFFCD34D)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.schedule_rounded,
                  size: 14,
                  color: Color(0xFF92400E),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    statusBadgeLabel,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF92400E),
                    ),
                  ),
                ),
              ],
            ),
          );

          if (compact) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                checkIcon,
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      heading,
                      const SizedBox(height: 10),
                      statusBadge,
                    ],
                  ),
                ),
              ],
            );
          }

          return Row(
            children: [
              checkIcon,
              const SizedBox(width: 14),
              const Expanded(child: heading),
              const SizedBox(width: 12),
              statusBadge,
            ],
          );
        },
      ),
    );
  }

  Widget _buildSubmittedProfileCard({
    required String businessName,
    required String legalName,
    required String businessConstitution,
    required String phone,
    required String email,
    required String confirmedAddress,
    required bool isCompact,
  }) {
    final constitutionDisplay = businessConstitution.isEmpty
        ? ''
        : businessConstitution.replaceAll('_', ' ').toUpperCase();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: _overviewCardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.storefront_outlined,
                color: AppTheme.primaryGreen,
                size: 20,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Submitted Business Profile',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 24, color: Color(0xFFF0F2F5)),
          _detailRow(
            'Business Brand Name',
            businessName.isNotEmpty ? businessName : '—',
            isCompact: isCompact,
          ),
          _detailRow(
            'Legal Entity Name',
            legalName.isNotEmpty ? legalName : '—',
            isCompact: isCompact,
          ),
          _detailRow(
            'Business Constitution',
            constitutionDisplay.isNotEmpty ? constitutionDisplay : '—',
            isCompact: isCompact,
          ),
          _detailRow(
            'Contact Phone',
            phone.isNotEmpty ? phone : '—',
            isCompact: isCompact,
          ),
          _detailRow(
            'Contact Email',
            email.isNotEmpty ? email : '—',
            isCompact: isCompact,
          ),
          _detailRow(
            'Confirmed Address',
            confirmedAddress.isNotEmpty ? confirmedAddress : '—',
            isCompact: isCompact,
            isLast: true,
          ),
        ],
      ),
    );
  }

  Widget _buildCoverageMapCard({
    required double? lat,
    required double? lng,
    required double? radiusKm,
    required double mapHeight,
  }) {
    final hasCoordinates = lat != null && lng != null;
    final hasRadius = radiusKm != null && radiusKm > 0;
    final coordLabel = hasCoordinates
        ? 'GPS: ${lat.abs().toStringAsFixed(4)}° ${lat >= 0 ? 'N' : 'S'}, '
            '${lng.abs().toStringAsFixed(4)}° ${lng >= 0 ? 'E' : 'W'}'
        : null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: _overviewCardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.map_outlined,
                      color: AppTheme.primaryGreen,
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Operating Location & Service Coverage',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (hasRadius)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryGreenLight,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: AppTheme.primaryGreen.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      'Serving ${radiusKm.toStringAsFixed(1)} KM Radius',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryGreenDark,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              height: mapHeight,
              width: double.infinity,
              decoration: BoxDecoration(
                color: AppTheme.surfaceMuted,
                border: Border.all(color: AppTheme.borderSubtle),
                borderRadius: BorderRadius.circular(10),
              ),
              child: hasCoordinates
                  ? Stack(
                      children: [
                        FlutterMap(
                          options: MapOptions(
                            initialCenter: LatLng(lat, lng),
                            initialZoom: _initialMapZoomForRadius(radiusKm),
                            minZoom: 4,
                            maxZoom: 19,
                          ),
                          children: [
                            TileLayer(
                              urlTemplate:
                                  'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                              userAgentPackageName: 'com.dodouniverse.app',
                              maxZoom: 19,
                            ),
                            if (hasRadius)
                              CircleLayer(
                                circles: [
                                  CircleMarker(
                                    point: LatLng(lat, lng),
                                    radius: radiusKm * 1000.0,
                                    useRadiusInMeter: true,
                                    color: AppTheme.primaryGreen
                                        .withValues(alpha: 0.14),
                                    borderColor: AppTheme.primaryGreen,
                                    borderStrokeWidth: 2.0,
                                  ),
                                ],
                              ),
                            MarkerLayer(
                              markers: [
                                Marker(
                                  point: LatLng(lat, lng),
                                  width: 44,
                                  height: 44,
                                  alignment: Alignment.topCenter,
                                  child: const Icon(
                                    Icons.location_pin,
                                    color: AppTheme.primaryGreenDark,
                                    size: 40,
                                    shadows: [
                                      Shadow(
                                        color: Colors.black38,
                                        blurRadius: 6,
                                        offset: Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        Positioned(
                          bottom: 6,
                          right: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              '© OpenStreetMap contributors',
                              style: TextStyle(
                                fontSize: 10,
                                color: Colors.black87,
                              ),
                            ),
                          ),
                        ),
                        if (coordLabel != null)
                          Positioned(
                            top: 10,
                            left: 10,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                coordLabel,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ),
                          ),
                      ],
                    )
                  : const Center(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.location_off_outlined,
                              color: AppTheme.textSecondary,
                              size: 28,
                            ),
                            SizedBox(height: 8),
                            Text(
                              'Registered coordinates unavailable',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStage2LockedCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: _overviewCardDecoration(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 600;
          final lockIcon = Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppTheme.primaryGreenLight,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.lock_outline_rounded,
              color: AppTheme.primaryGreen,
              size: 20,
            ),
          );
          const titleText = Text(
            'Stage 2: Main Services Access (Locked)',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 15,
              color: AppTheme.textPrimary,
            ),
          );
          final actionButton = OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.primaryGreen,
              side: const BorderSide(color: AppTheme.primaryGreen),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text(
              'Check Approval Status',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            onPressed: _checkStatus,
          );

          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    lockIcon,
                    const SizedBox(width: 12),
                    const Expanded(child: titleText),
                  ],
                ),
                const SizedBox(height: 14),
                actionButton,
              ],
            );
          }

          return Row(
            children: [
              lockIcon,
              const SizedBox(width: 14),
              const Expanded(child: titleText),
              const SizedBox(width: 12),
              actionButton,
            ],
          );
        },
      ),
    );
  }

  BoxDecoration _overviewCardDecoration() {
    return BoxDecoration(
      color: AppTheme.surfaceWhite,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: AppTheme.borderSubtle),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.03),
          blurRadius: 10,
          offset: const Offset(0, 2),
        ),
      ],
    );
  }

  /// Screen displayed for Rejected, Suspended, or Info Required status
  Widget _buildReviewActionScreen(String status) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: const Text('Vendor Portal — Verification',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        actions: [
          IconButton(
            icon: const Icon(Icons.notifications_none_rounded),
            tooltip: 'Notifications',
            onPressed: _showNotificationsSheet,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Status',
            onPressed: _checkStatus,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(height: 20),
                _buildStatusIcon(status),
                const SizedBox(height: 20),
                Text(
                  _getStatusTitle(status),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textPrimary),
                ),
                const SizedBox(height: 12),
                Text(
                  _getStatusDescription(status),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 14, color: AppTheme.textSecondary, height: 1.4),
                ),
                const SizedBox(height: 24),

                // Rejection reason callout
                if (_registrationData?['rejection_reason'] != null &&
                    _registrationData!['rejection_reason']
                        .toString()
                        .isNotEmpty)
                  _buildCallout(
                    'Rejection Reason from Admin',
                    _registrationData!['rejection_reason'].toString(),
                    Colors.red.shade50,
                    Colors.red.shade700,
                  ),

                // Correction notes callout
                if (_registrationData?['correction_notes'] != null &&
                    _registrationData!['correction_notes']
                        .toString()
                        .isNotEmpty)
                  _buildCallout(
                    'Required Field Corrections from Admin',
                    _registrationData!['correction_notes'].toString(),
                    Colors.amber.shade50,
                    Colors.amber.shade900,
                  ),

                // Review notes callout
                if (_registrationData?['review_notes'] != null &&
                    _registrationData!['review_notes'].toString().isNotEmpty)
                  _buildCallout(
                    'Admin Instructions / Missing Info',
                    _registrationData!['review_notes'].toString(),
                    Colors.orange.shade50,
                    Colors.orange.shade800,
                  ),

                const SizedBox(height: 24),
                _buildActionButtons(status),
                const SizedBox(height: 36),
                _buildWorkflowTimeline(status),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showNotificationsSheet() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const NotificationsScreen()),
    );
    _checkStatus();
  }

  Widget _detailRow(
    String label,
    String value, {
    bool isCompact = false,
    bool isLast = false,
  }) {
    if (isCompact) {
      return Padding(
        padding: EdgeInsets.only(bottom: isLast ? 0 : 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              value,
              style: const TextStyle(
                fontSize: 13.5,
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 13.5,
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusIcon(String status) {
    switch (status) {
      case 'additional_info_required':
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
              color: Colors.orange.shade100, shape: BoxShape.circle),
          child:
              Icon(Icons.help_outline, size: 54, color: Colors.orange.shade800),
        );
      case 'rejected':
        return Container(
          padding: const EdgeInsets.all(20),
          decoration:
              BoxDecoration(color: Colors.red.shade100, shape: BoxShape.circle),
          child:
              Icon(Icons.cancel_outlined, size: 54, color: Colors.red.shade800),
        );
      case 'suspended':
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
              color: Colors.grey.shade300, shape: BoxShape.circle),
          child: const Icon(Icons.block, size: 54, color: Colors.grey),
        );
      case 'correction_requested':
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
              color: Colors.amber.shade100, shape: BoxShape.circle),
          child: Icon(Icons.rule_folder_outlined,
              size: 54, color: Colors.amber.shade900),
        );
      case 'reverification_required':
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
              color: Colors.blue.shade100, shape: BoxShape.circle),
          child: Icon(Icons.published_with_changes_outlined,
              size: 54, color: Colors.blue.shade800),
        );
      default:
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: const BoxDecoration(
              color: AppTheme.primaryGreenLight, shape: BoxShape.circle),
          child: const Icon(Icons.storefront_outlined,
              size: 54, color: AppTheme.primaryGreen),
        );
    }
  }

  String _getStatusTitle(String status) {
    switch (status) {
      case 'additional_info_required':
        return 'Additional Information Required';
      case 'rejected':
        return 'Registration Needs Correction';
      case 'suspended':
        return 'Vendor Account Suspended';
      case 'correction_requested':
        return 'Field Corrections Requested by Admin';
      case 'reverification_required':
        return 'Registration Reverification Required';
      default:
        return 'Global Vendor Registration';
    }
  }

  String _getStatusDescription(String status) {
    switch (status) {
      case 'additional_info_required':
        return 'The administrative team reviewed your registration and requested updated information or documents. Please review the notes below and resubmit.';
      case 'rejected':
        return 'Your registration could not be verified with the details provided. Please review the feedback below, update your details, and resubmit for approval.';
      case 'suspended':
        return 'Your vendor account has been temporarily suspended by the platform administrator. All active services and listings have been temporarily deactivated. Please contact operations support.';
      case 'correction_requested':
        return 'The platform administrator requested corrections for specific fields in your approved registration. Please review the flagged items, enter the corrected values, and resubmit.';
      case 'reverification_required':
        return 'The Global Vendor Registration requirements have been updated with new mandatory details. Please update your registration to maintain your active vendor permit.';
      default:
        return 'Please complete Global Vendor Registration to offer products and services on DODO Universe.';
    }
  }

  Widget _buildCallout(
      String title, String message, Color bg, Color textColor) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: textColor.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  fontWeight: FontWeight.bold, fontSize: 13, color: textColor)),
          const SizedBox(height: 6),
          Text(message, style: TextStyle(fontSize: 13, color: textColor)),
        ],
      ),
    );
  }

  Widget _buildActionButtons(String status) {
    switch (status) {
      case 'additional_info_required':
      case 'rejected':
        return SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGreen,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.edit_note, color: Colors.white),
            label: const Text(
              'Edit Registration & Resubmit',
              style:
                  TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            ),
            onPressed: _openRegistrationScreen,
          ),
        );
      case 'correction_requested':
        return SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.amber.shade900,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.rule_folder_outlined, color: Colors.white),
            label: const Text(
              'Review & Correct Fields',
              style:
                  TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            ),
            onPressed: _openRegistrationScreen,
          ),
        );
      case 'reverification_required':
        return SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGreen,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.update_rounded, color: Colors.white),
            label: const Text(
              'Update Registration Requirements',
              style:
                  TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            ),
            onPressed: _openRegistrationScreen,
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildWorkflowTimeline(String status) {
    final isStage1Done = status == 'approved';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Two-Stage Onboarding Process',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: AppTheme.textPrimary)),
          const SizedBox(height: 12),
          _timelineItem(
            'Stage 1: Global Identity & Coverage Area',
            'Business legal name, PAN, tax identifiers, and OpenStreetMap store location with coverage radius.',
            isStage1Done ? Icons.check_circle : Icons.circle_outlined,
            isStage1Done ? AppTheme.primaryGreen : Colors.orange,
          ),
          const Divider(height: 20),
          _timelineItem(
            'Stage 2: Main Service Applications',
            'Select approved service lines (e.g. Bricks, Construction, Home Services), fill verification forms, and publish listings.',
            Icons.lock_outline,
            Colors.grey,
          ),
        ],
      ),
    );
  }

  Widget _timelineItem(
      String title, String desc, IconData icon, Color iconColor) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: iconColor),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: AppTheme.textPrimary)),
              const SizedBox(height: 2),
              Text(desc,
                  style: const TextStyle(
                      fontSize: 11, color: AppTheme.textSecondary)),
            ],
          ),
        ),
      ],
    );
  }
}

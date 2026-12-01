import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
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

class _ProviderGateScreenState extends State<ProviderGateScreen> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  bool _isLoading = true;
  String? _error;
  Map<String, dynamic>? _registrationData;

  @override
  void initState() {
    super.initState();
    _checkStatus();
  }

  Future<void> _checkStatus() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final token = _api.accessToken ?? await _api.tokenStorage.getAccessToken();
    if (token == null || token.isEmpty) {
      if (mounted) {
        setState(() {
          _registrationData = {'status': 'not_started'};
          _isLoading = false;
        });
      }
      return;
    }

    try {
      final res = await _api.getGlobalVendorStatus();
      if (mounted) {
        setState(() {
          _registrationData = res is Map<String, dynamic> ? res : null;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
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

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.primaryGreen),
      );
    }

    if (_error != null) {
      return Center(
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
      return GlobalRegistrationScreen(
        initialData: _registrationData,
        onSaved: _checkStatus,
        isEmbedded: true,
      );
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
    final bName =
        _registrationData?['business_name']?.toString() ?? 'Registered Vendor';
    final lName = _registrationData?['legal_name']?.toString() ?? '';
    final bType =
        _registrationData?['business_type']?.toString() ?? 'Individual';
    final phone = _registrationData?['contact_phone']?.toString() ?? '';
    final email = _registrationData?['contact_email']?.toString() ?? '';

    // Extract address and OpenStreetMap coordinates
    final addrObj =
        _registrationData?['business_address'] as Map<String, dynamic>? ?? {};
    final lat = (addrObj['latitude'] as num?)?.toDouble() ?? 17.4401;
    final lng = (addrObj['longitude'] as num?)?.toDouble() ?? 78.3489;
    final radiusKm = (addrObj['coverage_radius_km'] as num?)?.toDouble() ?? 5.0;

    final formattedAddr = [
      if (addrObj['shop_building']?.toString().isNotEmpty == true)
        addrObj['shop_building'],
      if (addrObj['street']?.toString().isNotEmpty == true) addrObj['street'],
      if (addrObj['street_area']?.toString().isNotEmpty == true &&
          addrObj['street_area'] != addrObj['street'])
        addrObj['street_area'],
      if (addrObj['city']?.toString().isNotEmpty == true) addrObj['city'],
      if (addrObj['state']?.toString().isNotEmpty == true)
        '${addrObj['state']} - ${addrObj['pin_code'] ?? ''}',
      if (addrObj['country']?.toString().isNotEmpty == true) addrObj['country'],
    ].where((e) => e != null && e.toString().trim().isNotEmpty).join(', ');

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: const Text('Vendor Portal — Registration Status',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Status',
            onPressed: _checkStatus,
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: ResponsiveContainer(
          maxWidth: 840,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Submission Confirmation Banner
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: AppTheme.primaryGreenLight,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: AppTheme.primaryGreen.withValues(alpha: 0.3)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: const BoxDecoration(
                        color: AppTheme.primaryGreen,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.check,
                          color: Colors.white, size: 24),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Stage 1 Global Registration Submitted',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.primaryGreenDark,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Your business identity, legal credentials, and service coverage location on OpenStreetMap have been saved. Your application is currently under Admin review.',
                            style: TextStyle(
                                fontSize: 13,
                                color: AppTheme.textPrimary,
                                height: 1.4),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade100,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: Colors.amber.shade800),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.hourglass_top,
                                    size: 14, color: Colors.amber.shade900),
                                const SizedBox(width: 6),
                                Text(
                                  'PENDING ADMIN APPROVAL',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.amber.shade900,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // 2. Submitted Business Information Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.storefront_outlined,
                            color: AppTheme.primaryGreen, size: 20),
                        SizedBox(width: 8),
                        Text('Submitted Business Profile',
                            style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                                color: AppTheme.textPrimary)),
                      ],
                    ),
                    const Divider(height: 24),
                    _detailRow('Business Brand Name', bName),
                    if (lName.isNotEmpty)
                      _detailRow('Legal Entity Name', lName),
                    _detailRow('Business Constitution', bType.toUpperCase()),
                    if (phone.isNotEmpty) _detailRow('Contact Phone', phone),
                    if (email.isNotEmpty) _detailRow('Contact Email', email),
                    if (formattedAddr.isNotEmpty)
                      _detailRow('Confirmed Address', formattedAddr),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // 3. Selected Business Location & Coverage Radius on Real OpenStreetMap
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.map_outlined,
                                color: AppTheme.primaryGreen, size: 20),
                            SizedBox(width: 8),
                            Text('Operating Location & Service Coverage',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                    color: AppTheme.textPrimary)),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color:
                                const Color(0xFF1565C0).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFF1565C0)),
                          ),
                          child: Text(
                            'Serving ${radiusKm.toStringAsFixed(1)} KM Radius',
                            style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1565C0)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Live OpenStreetMap view showing your verified store location marker and geographic delivery/service radius boundary.',
                      style: TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 14),

                    // Embedded Real OpenStreetMap Display
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        height: 260,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          border: Border.all(color: AppTheme.borderSubtle),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Stack(
                          children: [
                            FlutterMap(
                              options: MapOptions(
                                initialCenter: LatLng(lat, lng),
                                initialZoom: 14.0,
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
                                CircleLayer(
                                  circles: [
                                    CircleMarker(
                                      point: LatLng(lat, lng),
                                      radius: radiusKm * 1000.0,
                                      useRadiusInMeter: true,
                                      color: const Color(0x2E1E88E5),
                                      borderColor: const Color(0xFF1565C0),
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
                                        color: Colors.redAccent,
                                        size: 40,
                                        shadows: [
                                          Shadow(
                                              color: Colors.black45,
                                              blurRadius: 6,
                                              offset: Offset(0, 3)),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SimpleAttributionWidget(
                                  source: Text(
                                    '© OpenStreetMap contributors',
                                    style: TextStyle(
                                        fontSize: 10, color: Colors.black87),
                                  ),
                                  alignment: Alignment.bottomRight,
                                ),
                              ],
                            ),
                            Positioned(
                              top: 10,
                              left: 10,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.75),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'GPS: ${lat.toStringAsFixed(4)}° N, ${lng.toStringAsFixed(4)}° E',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontFamily: 'monospace'),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // 4. Main Services Section Access Status (Gated)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.lock_outline,
                            color: Colors.orange, size: 20),
                        SizedBox(width: 8),
                        Text(
                          'Stage 2: Main Services Access (Locked)',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: AppTheme.textPrimary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Access to Main Services, service qualifications, nested categories, and product listing creation unlocks automatically once the DODO Universe administration team reviews and approves your Stage 1 registration.',
                      style: TextStyle(
                          fontSize: 13,
                          color: AppTheme.textSecondary,
                          height: 1.4),
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.primaryGreen,
                        side: const BorderSide(color: AppTheme.primaryGreen),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                      ),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Check Approval Status',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      onPressed: _checkStatus,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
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

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 160,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                    fontWeight: FontWeight.w500)),
          ),
          Expanded(
            child: Text(value,
                style: const TextStyle(
                    fontSize: 13,
                    color: AppTheme.textPrimary,
                    fontWeight: FontWeight.w600)),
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

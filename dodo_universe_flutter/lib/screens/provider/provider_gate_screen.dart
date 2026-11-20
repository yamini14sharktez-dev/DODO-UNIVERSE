import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/theme/app_theme.dart';
import 'global_registration_screen.dart';
import 'service_selection_screen.dart';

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
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(color: AppTheme.primaryGreen));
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
              const Text('Failed to check status', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey, fontSize: 13)),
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

    // If global vendor registration is fully approved, transition to Stage 2 Main Services!
    if (status == 'approved') {
      return ServiceSelectionScreen(
        globalRegistration: _registrationData!,
        onStatusChanged: _checkStatus,
      );
    }

    // Otherwise, render the appropriate Stage 1 Gate Screen
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: const Text('Vendor Portal — Verification', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        actions: [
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
            constraints: const BoxConstraints(maxWidth: 500),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(height: 20),
                _buildStatusIcon(status),
                const SizedBox(height: 20),
                Text(
                  _getStatusTitle(status),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
                ),
                const SizedBox(height: 12),
                Text(
                  _getStatusDescription(status),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14, color: AppTheme.textSecondary, height: 1.4),
                ),
                const SizedBox(height: 24),

                // Review notes / rejection reason callout
                if (_registrationData?['rejection_reason'] != null &&
                    _registrationData!['rejection_reason'].toString().isNotEmpty)
                  _buildCallout(
                    'Rejection Reason from Admin',
                    _registrationData!['rejection_reason'].toString(),
                    Colors.red.shade50,
                    Colors.red.shade700,
                  ),

                if (_registrationData?['review_notes'] != null &&
                    _registrationData!['review_notes'].toString().isNotEmpty)
                  _buildCallout(
                    'Admin Instructions / Missing Info',
                    _registrationData!['review_notes'].toString(),
                    Colors.orange.shade50,
                    Colors.orange.shade800,
                  ),

                const SizedBox(height: 32),
                _buildActionButtons(status),
                const SizedBox(height: 40),
                _buildWorkflowTimeline(status),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusIcon(String status) {
    switch (status) {
      case 'pending_review':
      case 'legacy_pending_review':
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.amber.shade100,
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.hourglass_top_rounded, size: 54, color: Colors.amber.shade800),
        );
      case 'additional_info_required':
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.orange.shade100,
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.help_outline, size: 54, color: Colors.orange.shade800),
        );
      case 'rejected':
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.red.shade100,
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.cancel_outlined, size: 54, color: Colors.red.shade800),
        );
      case 'suspended':
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.grey.shade300,
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.block, size: 54, color: Colors.grey),
        );
      case 'draft':
      case 'not_started':
      default:
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: const BoxDecoration(
            color: AppTheme.primaryGreenLight,
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.storefront_outlined, size: 54, color: AppTheme.primaryGreen),
        );
    }
  }

  String _getStatusTitle(String status) {
    switch (status) {
      case 'pending_review':
        return 'Stage 1 Verification Pending';
      case 'legacy_pending_review':
        return 'Legacy Registration Under Review';
      case 'additional_info_required':
        return 'Additional Information Required';
      case 'rejected':
        return 'Application Needs Resubmission';
      case 'suspended':
        return 'Vendor Account Suspended';
      case 'draft':
        return 'Registration Draft in Progress';
      case 'not_started':
      default:
        return 'Become a Verified Vendor';
    }
  }

  String _getStatusDescription(String status) {
    switch (status) {
      case 'pending_review':
      case 'legacy_pending_review':
        return 'Your Stage 1 legal business details and documents have been submitted and are currently awaiting review by the DODO Universe administration team. Access to Main Services will be unlocked once approved.';
      case 'additional_info_required':
        return 'The administrative team reviewed your registration and requested corrections or updated documents. Please update the requested fields and resubmit.';
      case 'rejected':
        return 'Your registration could not be verified with the information provided. Please review the reason below, update your details, and resubmit for approval.';
      case 'suspended':
        return 'Your vendor account has been temporarily suspended by the platform administrator. Please contact operations support.';
      case 'draft':
        return 'You have a saved registration draft. Complete all required identity and address details to submit your application for review.';
      case 'not_started':
      default:
        return 'To offer products and bookable services on DODO Universe, you must first complete Stage 1 Global Vendor verification with your legal business name, tax identifiers, and address.';
    }
  }

  Widget _buildCallout(String title, String message, Color bg, Color textColor) {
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
          Text(title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: textColor)),
          const SizedBox(height: 6),
          Text(message, style: TextStyle(fontSize: 13, color: textColor)),
        ],
      ),
    );
  }

  Widget _buildActionButtons(String status) {
    switch (status) {
      case 'pending_review':
      case 'legacy_pending_review':
        return SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
            icon: const Icon(Icons.refresh),
            label: const Text('Check Approval Status'),
            onPressed: _checkStatus,
          ),
        );
      case 'additional_info_required':
      case 'rejected':
      case 'draft':
        return SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGreen,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.edit_note, color: Colors.white),
            label: Text(
              status == 'draft' ? 'Continue Registration Draft' : 'Update & Resubmit',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            ),
            onPressed: _openRegistrationScreen,
          ),
        );
      case 'not_started':
      default:
        return SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGreen,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.arrow_forward, color: Colors.white),
            label: const Text('Start Stage 1 Registration', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            onPressed: _openRegistrationScreen,
          ),
        );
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
          const Text('Two-Stage Onboarding Process', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textPrimary)),
          const SizedBox(height: 12),
          _timelineItem(
            'Stage 1: Global Identity Verification',
            'Business legal name, PAN, tax identifiers, and registered operating address.',
            isStage1Done ? Icons.check_circle : Icons.circle_outlined,
            isStage1Done ? AppTheme.primaryGreen : Colors.orange,
          ),
          const Divider(height: 20),
          _timelineItem(
            'Stage 2: Main Service Applications',
            'Select approved service lines (e.g. Home Cleaning, Construction), fill dynamic compliance forms, and publish listings.',
            Icons.lock_outline,
            Colors.grey,
          ),
        ],
      ),
    );
  }

  Widget _timelineItem(String title, String desc, IconData icon, Color iconColor) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: iconColor),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 2),
              Text(desc, style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
            ],
          ),
        ),
      ],
    );
  }
}

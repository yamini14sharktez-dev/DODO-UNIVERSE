import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/theme/app_theme.dart';
import 'dynamic_form_screen.dart';

class ServiceSelectionScreen extends StatefulWidget {
  final Map<String, dynamic> globalRegistration;
  final VoidCallback onStatusChanged;

  const ServiceSelectionScreen({
    super.key,
    required this.globalRegistration,
    required this.onStatusChanged,
  });

  @override
  State<ServiceSelectionScreen> createState() => _ServiceSelectionScreenState();
}

class _ServiceSelectionScreenState extends State<ServiceSelectionScreen> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  List<dynamic> _availableServices = [];
  Map<String, dynamic> _applicationsByService = {};
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final results = await Future.wait([
        _api.getAvailableMainServices(),
        _api.listServiceApplications(),
      ]);

      if (mounted) {
        final services = results[0] is List ? results[0] as List : [];
        final apps = results[1] is List ? results[1] as List : [];

        final appMap = <String, dynamic>{};
        for (final a in apps) {
          if (a is Map && a['category_id'] != null) {
            appMap[a['category_id'].toString()] = a;
          }
        }

        setState(() {
          _availableServices = services;
          _applicationsByService = appMap;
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

  void _openApplicationForm(Map<String, dynamic> service) {
    final serviceId = service['id']?.toString() ?? '';
    final existingApp = _applicationsByService[serviceId];

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DynamicFormScreen(
          service: service,
          existingApplication: existingApp,
          onSubmitted: _loadData,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final legalName = widget.globalRegistration['legal_name'] ?? 'Verified Vendor';

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: const Text('Stage 2: Main Services', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadData,
          ),
        ],
      ),
      body: ResponsiveContainer(
        maxWidth: 1100,
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Stage 1 Verified Banner
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.primaryGreenLight,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.primaryGreen.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.verified, color: AppTheme.primaryGreen, size: 28),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$legalName (Global Vendor Approved)',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.primaryGreenDark),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'You are authorized to apply for specific Main Services below.',
                            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              const Text(
                'Select Main Services to Offer:',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
              ),
              const SizedBox(height: 4),
              const Text(
                'Each service line operates independently. Approval in one service qualifies you to create listings only under that taxonomy.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 16),

              if (_isLoading)
                const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator(color: AppTheme.primaryGreen)))
              else if (_error != null)
                Center(child: Text('Error: $_error', style: const TextStyle(color: Colors.red)))
              else if (_availableServices.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('No active Main Services currently configured by the platform.'),
                  ),
                )
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isWide = constraints.maxWidth >= 700;
                    if (isWide) {
                      return GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 440,
                          mainAxisExtent: 180,
                          crossAxisSpacing: 14,
                          mainAxisSpacing: 14,
                        ),
                        itemCount: _availableServices.length,
                        itemBuilder: (ctx, i) => _buildServiceCard(_availableServices[i] as Map<String, dynamic>),
                      );
                    }
                    return ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _availableServices.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (ctx, i) => _buildServiceCard(_availableServices[i] as Map<String, dynamic>),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildServiceCard(Map<String, dynamic> service) {
    final serviceId = service['id']?.toString() ?? '';
    final app = _applicationsByService[serviceId];
    final status = app?['status']?.toString() ?? 'not_applied';

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: status == 'approved' ? AppTheme.primaryGreen : Colors.grey.shade300,
          width: status == 'approved' ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreenLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.handyman_outlined, color: AppTheme.primaryGreen, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        service['name']?.toString() ?? 'Service',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (service['description'] != null && service['description'].toString().isNotEmpty)
                        Text(
                          service['description'].toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                        ),
                    ],
                  ),
                ),
                _buildStatusBadge(status),
              ],
            ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Type: ${(service['category_type'] ?? 'service').toString().replaceAll('_', ' ').toUpperCase()}',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: status == 'approved' ? AppTheme.primaryGreen : Colors.grey.shade800,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  ),
                  onPressed: () => _openApplicationForm(service),
                  child: Text(
                    status == 'approved'
                        ? 'Manage Listings'
                        : (status == 'not_applied' ? 'Apply Now' : 'View Application'),
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusBadge(String status) {
    Color bg;
    Color fg;
    String label;

    switch (status) {
      case 'approved':
        bg = Colors.green.shade100;
        fg = Colors.green.shade800;
        label = 'QUALIFIED';
        break;
      case 'pending':
      case 'under_review':
        bg = Colors.amber.shade100;
        fg = Colors.amber.shade800;
        label = 'UNDER REVIEW';
        break;
      case 'info_requested':
        bg = Colors.orange.shade100;
        fg = Colors.orange.shade800;
        label = 'INFO REQUESTED';
        break;
      case 'rejected':
        bg = Colors.red.shade100;
        fg = Colors.red.shade800;
        label = 'REJECTED';
        break;
      case 'not_applied':
      default:
        bg = Colors.grey.shade200;
        fg = Colors.grey.shade700;
        label = 'NOT APPLIED';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.bold, fontSize: 10)),
    );
  }
}

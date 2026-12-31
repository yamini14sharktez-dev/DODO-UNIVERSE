import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/responsive.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import 'configure_addon_services_view.dart';

class ServiceComponentsScreen extends StatefulWidget {
  const ServiceComponentsScreen({super.key});

  @override
  State<ServiceComponentsScreen> createState() =>
      _ServiceComponentsScreenState();
}

class _ServiceComponentsScreenState extends State<ServiceComponentsScreen>
    with AdminAutoRefreshMixin {
  final _client = AdminApiClient();

  @override
  Set<AdminSyncTopic> get syncTopics => const {
        AdminSyncTopic.serviceComponents,
        AdminSyncTopic.servicesCategories,
      };

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadData(silent: silent);

  List<ServiceCategoryItem> _services = [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData({bool silent = false}) async {
    if (!silent && _services.isEmpty) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final cats = await _client.getCategories();
      if (mounted) {
        setState(() {
          _services = cats;
          _error = null;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_services.isEmpty) {
            _error = e.toString();
          }
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminResponsiveBuilder(
      mobile: (context, _) => _buildView(isMobile: true),
      tablet: (context, _) => _buildView(isMobile: false),
      desktop: (context, _) => _buildView(isMobile: false),
    );
  }

  Widget _buildView({required bool isMobile}) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Padding(
        padding: EdgeInsets.all(isMobile ? 16.0 : 24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Configure Add-on Services',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: AdminTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Link existing Main Services as Add-on Services for any service, and optionally define Self-Arrange fields when customers arrange an add-on themselves.',
              style: TextStyle(
                fontSize: 13,
                color: AdminTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: _isLoading && _services.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null && _services.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('Error: $_error',
                                  style:
                                      const TextStyle(color: AdminTheme.black)),
                              const SizedBox(height: 12),
                              ElevatedButton(
                                  onPressed: _loadData,
                                  child: const Text('Retry')),
                            ],
                          ),
                        )
                      : ConfigureAddonServicesView(
                          allServices: _services,
                          onSaved: () => _loadData(silent: true),
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

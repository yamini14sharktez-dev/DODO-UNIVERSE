import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/auth_state.dart';
import '../core/models.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/admin_header.dart';
import '../widgets/admin_sidebar.dart';
import 'admin_management_screen.dart';
import 'audit_logs_screen.dart';
import 'dashboard_screen.dart';
import 'form_builder_screen.dart';
import 'home_sections_screen.dart';
import 'inventory_monitor_screen.dart';
import 'listings_screen.dart';
import 'notifications_screen.dart';
import 'orders_screen.dart';
import 'payments_screen.dart';
import 'people_screen.dart';
import 'promotional_banners_screen.dart';
import 'requests_quotes_screen.dart';
import 'reviews_reports_screen.dart';
import 'service_components_screen.dart';
import 'services_categories_screen.dart';
import 'settings_screen.dart';
import 'vendor_applications_screen.dart';

class AdminShellScreen extends StatefulWidget {
  final AdminAuthState authState;

  const AdminShellScreen({super.key, required this.authState});

  @override
  State<AdminShellScreen> createState() => _AdminShellScreenState();
}

class _AdminShellScreenState extends State<AdminShellScreen>
    with AdminAutoRefreshMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final AdminApiClient _api = AdminApiClient();
  AdminModule _currentModule = AdminModule.dashboard;
  DashboardMetrics? _metrics;

  @override
  Set<AdminSyncTopic> get syncTopics => const {
        AdminSyncTopic.dashboardMetrics,
        AdminSyncTopic.notifications,
      };

  @override
  Duration? get autoRefreshInterval => const Duration(seconds: 30);

  @override
  void initState() {
    super.initState();
    _metrics = AdminSyncService.instance.cachedMetrics;
    AdminSyncService.instance.addListener(_onSyncMetricsUpdated);
    _refreshShellMetrics();
  }

  @override
  void dispose() {
    AdminSyncService.instance.removeListener(_onSyncMetricsUpdated);
    super.dispose();
  }

  void _onSyncMetricsUpdated() {
    if (!mounted) return;
    final latest = AdminSyncService.instance.cachedMetrics;
    if (latest != _metrics) {
      setState(() => _metrics = latest);
    }
  }

  Future<void> _refreshShellMetrics({bool force = false}) async {
    try {
      final m = await AdminSyncService.instance.fetchDashboardMetrics(
        _api,
        force: force,
      );
      if (mounted && _metrics != m) {
        setState(() => _metrics = m);
      }
    } catch (_) {
      // Non-fatal: keep last known badge counts.
    }
  }

  @override
  Future<void> onAutoRefresh({required bool silent}) async {
    await _refreshShellMetrics(force: true);
  }

  String _getModuleTitle(AdminModule m) {
    switch (m) {
      case AdminModule.dashboard:
        return 'Executive Dashboard';
      case AdminModule.people:
        return 'People & Accounts Management';
      case AdminModule.vendorApplications:
        return 'Vendor Verification & Applications';
      case AdminModule.services:
        return 'Services Management';
      case AdminModule.promotionalBanners:
        return 'Promotional Banners';
      case AdminModule.homeSections:
        return 'Customer Home Service Sections';
      case AdminModule.serviceComponents:
        return 'Reusable Service Components';
      case AdminModule.formBuilder:
        return 'Dynamic Service Form Builder';
      case AdminModule.listings:
        return 'Catalog Products & Listings';
      case AdminModule.inventory:
        return 'Inventory Health & Stock Ledger Monitoring';
      case AdminModule.orders:
        return 'Platform Orders & Bookings';
      case AdminModule.requestsQuotes:
        return 'Customer Quotation Requests';
      case AdminModule.paymentsCommission:
        return 'Finance & Commission Control';
      case AdminModule.notifications:
        return 'Platform Announcements & Alerts';
      case AdminModule.reviewsReports:
        return 'Reviews, Moderation & Reports';
      case AdminModule.adminManagement:
        return 'Administrator Personnel Management';
      case AdminModule.auditLogs:
        return 'System Audit Trail & Logs';
      case AdminModule.settings:
        return 'Platform & Security Settings';
    }
  }

  Widget _buildModuleBody(AdminModule m) {
    switch (m) {
      case AdminModule.dashboard:
        return const DashboardScreen();
      case AdminModule.people:
        return const PeopleScreen();
      case AdminModule.vendorApplications:
        return const VendorApplicationsScreen();
      case AdminModule.services:
        return const ServicesHubScreen();
      case AdminModule.promotionalBanners:
        return const PromotionalBannersScreen();
      case AdminModule.homeSections:
        return const HomeSectionsScreen();
      case AdminModule.serviceComponents:
        return const ServiceComponentsScreen();
      case AdminModule.formBuilder:
        return const FormBuilderScreen();
      case AdminModule.listings:
        return const ListingsScreen();
      case AdminModule.inventory:
        return const InventoryMonitorScreen();
      case AdminModule.orders:
        return const OrdersScreen();
      case AdminModule.requestsQuotes:
        return const RequestsQuotesScreen();
      case AdminModule.paymentsCommission:
        return const PaymentsScreen();
      case AdminModule.notifications:
        return NotificationsScreen(
          onNavigateToModule: (mod) {
            setState(() => _currentModule = mod);
          },
        );
      case AdminModule.reviewsReports:
        return const ReviewsReportsScreen();
      case AdminModule.adminManagement:
        return const AdminManagementScreen();
      case AdminModule.auditLogs:
        return const AuditLogsScreen();
      case AdminModule.settings:
        return const SettingsScreen();
    }
  }

  Future<void> _logout() async {
    AdminSyncService.instance.clearSessionCache();
    await widget.authState.logout();
  }

  @override
  Widget build(BuildContext context) {
    final currentAdmin =
        widget.authState.currentAdmin ?? AdminApiClient().currentAdmin;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 992;

        final sidebar = AdminSidebar(
          currentModule: _currentModule,
          userRole: currentAdmin?.role,
          metrics: _metrics,
          onSelectModule: (m) {
            setState(() => _currentModule = m);
            if (!isWide && (_scaffoldKey.currentState?.isDrawerOpen ?? false)) {
              Navigator.of(context).pop();
            }
          },
        );

        return Scaffold(
          key: _scaffoldKey,
          backgroundColor: AdminTheme.background,
          drawer: isWide ? null : Drawer(child: sidebar),
          body: Row(
            children: [
              if (isWide) sidebar,
              Expanded(
                child: Column(
                  children: [
                    AdminHeader(
                      title: _getModuleTitle(_currentModule),
                      admin: currentAdmin,
                      onLogout: _logout,
                      showMenuButton: !isWide,
                      onMenuPressed: () =>
                          _scaffoldKey.currentState?.openDrawer(),
                      unreadNotifications: _metrics?.unreadNotifications ?? 0,
                      onOpenNotifications: () {
                        setState(
                            () => _currentModule = AdminModule.notifications);
                      },
                    ),
                    Expanded(
                      child: Container(
                        color: AdminTheme.background,
                        child: _buildModuleBody(_currentModule),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

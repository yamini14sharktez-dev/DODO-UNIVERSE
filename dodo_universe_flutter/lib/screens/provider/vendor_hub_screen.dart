import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/theme/app_theme.dart';
import 'service_selection_screen.dart';
import 'vendor_listings_screen.dart';
import 'vendor_orders_screen.dart';

class VendorHubScreen extends StatefulWidget {
  final Map<String, dynamic> globalRegistration;
  final VoidCallback onStatusChanged;
  final ApiClient? apiClient;

  const VendorHubScreen({
    super.key,
    required this.globalRegistration,
    required this.onStatusChanged,
    this.apiClient,
  });

  @override
  State<VendorHubScreen> createState() => _VendorHubScreenState();
}

class _VendorHubScreenState extends State<VendorHubScreen> {
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  int _selectedIndex = 0; // 0: Overview, 1: Trade Access, 2: My Offerings
  bool _isLoading = true;
  String? _error;

  List<Map<String, dynamic>> _applications = [];
  List<Map<String, dynamic>> _listings = [];
  List<Map<String, dynamic>> _notifications = [];

  @override
  void initState() {
    super.initState();
    _loadOverview();
  }

  Future<void> _loadOverview() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        _api.listServiceApplications(),
        _api.listVendorListings(),
        _api.getVendorNotifications(),
      ]);
      if (!mounted) return;
      setState(() {
        _applications = results[0] is List
            ? List<Map<String, dynamic>>.from(
                (results[0] as List)
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e)),
              )
            : [];
        _listings = results[1] is List
            ? List<Map<String, dynamic>>.from(
                (results[1] as List)
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e)),
              )
            : [];
        _notifications = results[2] is List
            ? List<Map<String, dynamic>>.from(
                (results[2] as List)
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e)),
              )
            : [];
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  int get _approvedTradesCount =>
      _applications.where((a) => a['status']?.toString() == 'approved').length;

  int get _pendingTradesCount =>
      _applications.where((a) => a['status']?.toString() == 'pending').length;

  int get _liveListingsCount => _listings
      .where((l) => l['approval_status']?.toString() == 'approved')
      .length;

  int get _pendingListingsCount => _listings
      .where((l) => l['approval_status']?.toString() == 'pending')
      .length;

  int get _needsActionListingsCount => _listings.where((l) {
        final s = l['approval_status']?.toString() ?? '';
        return s == 'changes_requested' || s == 'rejected';
      }).length;

  int get _draftListingsCount => _listings
      .where((l) => l['approval_status']?.toString() == 'draft')
      .length;

  @override
  Widget build(BuildContext context) {
    final legalName =
        widget.globalRegistration['business_name']?.toString().isNotEmpty ==
                true
            ? widget.globalRegistration['business_name'].toString()
            : (widget.globalRegistration['legal_name']?.toString() ??
                'Vendor Partner');

    return ResponsiveBuilder(
      mobile: (ctx, _) => _buildCompactShell(legalName),
      tablet: (ctx, _) => _buildCompactShell(legalName),
      desktop: (ctx, _) => _buildDesktopShell(legalName),
    );
  }

  Widget _buildDesktopShell(String legalName) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppTheme.primaryGreen,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          'Vendor Hub • $legalName',
          style: const TextStyle(
              fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.receipt_long, color: Colors.white, size: 18),
            label: const Text('Orders Received',
                style: TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold)),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const VendorOrdersScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white),
            tooltip: 'Refresh',
            onPressed: _loadOverview,
          ),
        ],
      ),
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _selectedIndex,
            onDestinationSelected: (idx) {
              setState(() => _selectedIndex = idx);
              if (idx == 0) _loadOverview();
            },
            backgroundColor: Colors.white,
            indicatorColor: AppTheme.primaryGreenLight,
            selectedIconTheme:
                const IconThemeData(color: AppTheme.primaryGreenDark),
            selectedLabelTextStyle: const TextStyle(
              color: AppTheme.primaryGreenDark,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
            extended: true,
            destinations: const [
              NavigationRailDestination(
                icon: Icon(Icons.dashboard_outlined),
                selectedIcon: Icon(Icons.dashboard),
                label: Text('Overview'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.verified_user_outlined),
                selectedIcon: Icon(Icons.verified_user),
                label: Text('Trade Access'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.inventory_2_outlined),
                selectedIcon: Icon(Icons.inventory_2),
                label: Text('My Offerings'),
              ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: _buildActiveBody(legalName)),
        ],
      ),
    );
  }

  Widget _buildCompactShell(String legalName) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppTheme.primaryGreen,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          'Vendor Hub • $legalName',
          style: const TextStyle(
              fontWeight: FontWeight.bold, fontSize: 15, color: Colors.white),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.receipt_long, color: Colors.white),
            tooltip: 'Orders Received',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const VendorOrdersScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white),
            onPressed: _loadOverview,
          ),
        ],
      ),
      body: _buildActiveBody(legalName),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _selectedIndex,
        selectedItemColor: AppTheme.primaryGreenDark,
        onTap: (idx) {
          setState(() => _selectedIndex = idx);
          if (idx == 0) _loadOverview();
        },
        items: const [
          BottomNavigationBarItem(
              icon: Icon(Icons.dashboard_outlined), label: 'Overview'),
          BottomNavigationBarItem(
              icon: Icon(Icons.verified_user_outlined), label: 'Trade Access'),
          BottomNavigationBarItem(
              icon: Icon(Icons.inventory_2_outlined), label: 'My Offerings'),
        ],
      ),
    );
  }

  Widget _buildActiveBody(String legalName) {
    if (_selectedIndex == 1) {
      return ServiceSelectionScreen(
        globalRegistration: widget.globalRegistration,
        onStatusChanged: () {
          widget.onStatusChanged();
          _loadOverview();
        },
        isEmbedded: true,
        apiClient: _api,
      );
    }
    if (_selectedIndex == 2) {
      return VendorListingsScreen(
        isEmbedded: true,
        apiClient: _api,
      );
    }
    return _buildOverviewTab(legalName);
  }

  Widget _buildOverviewTab(String legalName) {
    if (_isLoading) {
      return const Center(
          child: CircularProgressIndicator(color: AppTheme.primaryGreen));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Error: $_error', style: const TextStyle(color: Colors.red)),
              const SizedBox(height: 12),
              ElevatedButton(
                  onPressed: _loadOverview, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    // Contextual Next-Step guidance
    String bannerTitle;
    String bannerSubtitle;
    String ctaLabel;
    int ctaTab;
    Color bannerColor = AppTheme.primaryGreenLight;
    Color bannerAccent = AppTheme.primaryGreenDark;

    if (_approvedTradesCount == 0 && _pendingTradesCount == 0) {
      bannerTitle = 'Step 1: Unlock Your Trade Access';
      bannerSubtitle =
          'Apply for a Main Service (e.g. Construction Materials or Home Services) and select your categories.';
      ctaLabel = 'Browse Main Services';
      ctaTab = 1;
    } else if (_needsActionListingsCount > 0) {
      bannerTitle = '$_needsActionListingsCount Listing(s) Need Your Attention';
      bannerSubtitle =
          'Admin requested changes or rejected a listing. Review notes and resubmit in My Offerings.';
      ctaLabel = 'Review My Offerings';
      ctaTab = 2;
      bannerColor = Colors.orange.shade50;
      bannerAccent = Colors.orange.shade900;
    } else if (_approvedTradesCount > 0 && _listings.isEmpty) {
      bannerTitle = 'Step 2: Create Your First Offering';
      bannerSubtitle =
          'Your trade access is approved! Create products or services under your approved categories.';
      ctaLabel = 'Go to My Offerings';
      ctaTab = 2;
    } else if (_pendingTradesCount > 0 && _approvedTradesCount == 0) {
      bannerTitle = 'Main Service Application Under Review';
      bannerSubtitle =
          'You have $_pendingTradesCount Main Service application(s) pending Admin approval.';
      ctaLabel = 'View Trade Access';
      ctaTab = 1;
    } else {
      bannerTitle = 'Welcome back, $legalName';
      bannerSubtitle =
          'Manage your approved trades under Trade Access and your products/services under My Offerings.';
      ctaLabel = 'Manage Offerings';
      ctaTab = 2;
    }

    return ResponsiveContainer(
      maxWidth: 1050,
      padding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: bannerColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: bannerAccent.withValues(alpha: 0.3)),
              ),
              child: Wrap(
                spacing: 16,
                runSpacing: 12,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(bannerTitle,
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: bannerAccent)),
                      const SizedBox(height: 4),
                      Text(bannerSubtitle,
                          style: const TextStyle(
                              fontSize: 13, color: AppTheme.textSecondary)),
                    ],
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        foregroundColor: Colors.white),
                    onPressed: () => setState(() => _selectedIndex = ctaTab),
                    child: Text(ctaLabel),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // KPI Summary Cards
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _kpiCard(
                    'Approved Trades',
                    '$_approvedTradesCount',
                    Icons.verified_outlined,
                    AppTheme.primaryGreen,
                    () => setState(() => _selectedIndex = 1)),
                _kpiCard(
                    'Live Offerings',
                    '$_liveListingsCount',
                    Icons.check_circle_outline,
                    Colors.green.shade700,
                    () => setState(() => _selectedIndex = 2)),
                _kpiCard(
                    'Pending Review',
                    '$_pendingListingsCount',
                    Icons.hourglass_top,
                    Colors.amber.shade800,
                    () => setState(() => _selectedIndex = 2)),
                _kpiCard(
                    'Needs Action',
                    '$_needsActionListingsCount',
                    Icons.edit_note,
                    Colors.orange.shade800,
                    () => setState(() => _selectedIndex = 2)),
                _kpiCard(
                    'Drafts',
                    '$_draftListingsCount',
                    Icons.drafts_outlined,
                    Colors.blueGrey,
                    () => setState(() => _selectedIndex = 2)),
              ],
            ),
            const SizedBox(height: 24),

            const Text('Recent Updates & Notifications',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 10),
            if (_notifications.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: const Text('No notifications yet.',
                    style: TextStyle(color: Colors.grey, fontSize: 13)),
              )
            else
              ..._notifications.take(5).map((n) {
                final isRead = n['is_read'] == true;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                        color: isRead
                            ? Colors.grey.shade200
                            : AppTheme.primaryGreen.withValues(alpha: 0.4)),
                  ),
                  child: ListTile(
                    leading: Icon(
                      isRead
                          ? Icons.notifications_none
                          : Icons.notifications_active,
                      color: isRead ? Colors.grey : AppTheme.primaryGreen,
                    ),
                    title: Text(n['title']?.toString() ?? 'Notification',
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13.5)),
                    subtitle: Text(n['message']?.toString() ?? '',
                        style: const TextStyle(fontSize: 12)),
                    onTap: () async {
                      final id = n['id']?.toString() ?? '';
                      if (!isRead && id.isNotEmpty) {
                        try {
                          await _api.markVendorNotificationRead(id);
                          _loadOverview();
                        } catch (_) {}
                      }
                    },
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _kpiCard(String label, String value, IconData icon, Color color,
      VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 185,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 18)),
                  Text(label,
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.textSecondary)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

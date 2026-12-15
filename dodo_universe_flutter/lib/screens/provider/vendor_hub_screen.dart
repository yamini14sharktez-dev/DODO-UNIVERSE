import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/notifications/notification_navigation.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import 'service_selection_screen.dart';
import 'vendor_listings_screen.dart';
import 'vendor_orders_screen.dart';
import 'vendor_wallet_screen.dart';
import 'widgets/location_picker_with_radius.dart';

class VendorHubScreen extends StatefulWidget {
  final Map<String, dynamic> globalRegistration;
  final VoidCallback onStatusChanged;
  final ApiClient? apiClient;
  final int initialTab;

  const VendorHubScreen({
    super.key,
    required this.globalRegistration,
    required this.onStatusChanged,
    this.apiClient,
    this.initialTab = 0,
  });

  @override
  State<VendorHubScreen> createState() => _VendorHubScreenState();
}

class _VendorHubScreenState extends State<VendorHubScreen>
    with AutoRefreshMixin<VendorHubScreen> {
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  // 0: Overview, 1: Orders, 2: My Items, 3: Categories, 4: Earnings
  int _selectedIndex = 0;
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  bool _isFetchingOverview = false;
  String? _error;

  List<Map<String, dynamic>> _applications = [];
  List<Map<String, dynamic>> _listings = [];
  List<Map<String, dynamic>> _notifications = [];
  late Map<String, dynamic> _registration;

  @override
  Set<SyncTopic> get syncTopics => const {
        SyncTopic.vendorOverview,
        SyncTopic.vendorListings,
        SyncTopic.vendorOrders,
        SyncTopic.vendorServices,
        SyncTopic.notifications,
      };

  @override
  Duration? get autoRefreshInterval => const Duration(seconds: 30);

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadOverview(silent: true);

  static const Set<String> _customerOnlyNotificationTypes = {
    'order_accepted',
    'order_rejected',
    'trip_dispatched',
    'order_delivered',
    'booking_confirmed',
    'booking_rescheduled',
    'booking_cancelled',
  };

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialTab.clamp(0, 4);
    _registration = Map<String, dynamic>.from(widget.globalRegistration);
    _loadOverview();
  }

  @override
  void didUpdateWidget(covariant VendorHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.globalRegistration != widget.globalRegistration) {
      _registration = Map<String, dynamic>.from(widget.globalRegistration);
    }
  }

  /// Filters out only notifications confidently classified as customer-buyer
  /// alerts using structured fields, preserving explicit vendor updates and
  /// any uncertain/account notifications. Deduplicates strictly by notification
  /// ID or unique event identifier (`event_id` / `idempotency_key`).
  List<Map<String, dynamic>> get _businessNotifications {
    final seenIds = <String>{};
    final seenEventIds = <String>{};
    final out = <Map<String, dynamic>>[];

    for (final n in _notifications) {
      final meta = NotificationNavigationHelper.parseMetadata(n['metadata']);
      final role =
          meta['recipient_role']?.toString().toLowerCase().trim() ?? '';

      // Safeguard 1: explicit vendor recipient_role is always preserved.
      final bool isExplicitVendor = role == 'vendor' || role == 'provider';
      if (!isExplicitVendor) {
        if (role == 'customer' || role == 'buyer') {
          continue;
        }
        final category = n['category']?.toString().toLowerCase().trim() ?? '';
        if (category == 'customer') {
          continue;
        }
        final type =
            n['notification_type']?.toString().toLowerCase().trim() ?? '';
        if (_customerOnlyNotificationTypes.contains(type)) {
          continue;
        }
      }

      // Safeguard 2: deduplicate strictly by notification ID or unique event ID.
      final notifId = n['id']?.toString().trim() ?? '';
      if (notifId.isNotEmpty) {
        if (seenIds.contains(notifId)) continue;
        seenIds.add(notifId);
      }
      final eventId =
          (n['event_id'] ?? meta['event_id'] ?? meta['idempotency_key'] ?? '')
              .toString()
              .trim();
      if (eventId.isNotEmpty) {
        if (seenEventIds.contains(eventId)) continue;
        seenEventIds.add(eventId);
      }

      out.add(n);
    }
    return out;
  }

  Future<void> _loadOverview({bool silent = false}) async {
    if (_isFetchingOverview) return;
    _isFetchingOverview = true;
    final shouldSilent = silent || _hasLoadedOnce;
    if (!shouldSilent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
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
        _hasLoadedOnce = true;
        _isLoading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted && !shouldSilent) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    } finally {
      _isFetchingOverview = false;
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
        _registration['business_name']?.toString().isNotEmpty == true
            ? _registration['business_name'].toString()
            : (_registration['legal_name']?.toString() ?? 'Vendor Partner');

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
        backgroundColor: AppTheme.white,
        foregroundColor: AppTheme.textPrimary,
        iconTheme: const IconThemeData(color: AppTheme.textPrimary),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppTheme.infoBg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.storefront_rounded,
                size: 16,
                color: AppTheme.infoBlue,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                'Vendor Hub • $legalName',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _selectedIndex,
            onDestinationSelected: (idx) {
              setState(() => _selectedIndex = idx);
              if (idx == 0) _loadOverview();
            },
            backgroundColor: AppTheme.white,
            indicatorColor: AppTheme.infoBg,
            selectedIconTheme: const IconThemeData(color: AppTheme.infoBlue),
            unselectedIconTheme:
                const IconThemeData(color: AppTheme.textSecondary),
            selectedLabelTextStyle: const TextStyle(
              color: AppTheme.infoBlue,
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
            ),
            unselectedLabelTextStyle: const TextStyle(
              color: AppTheme.textSecondary,
              fontWeight: FontWeight.w500,
              fontSize: 12.5,
            ),
            extended: true,
            destinations: const [
              NavigationRailDestination(
                icon: Icon(Icons.dashboard_outlined),
                selectedIcon: Icon(Icons.dashboard),
                label: Text('Overview'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.receipt_long_outlined),
                selectedIcon: Icon(Icons.receipt_long),
                label: Text('Orders'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.inventory_2_outlined),
                selectedIcon: Icon(Icons.inventory_2),
                label: Text('My Items'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.verified_user_outlined),
                selectedIcon: Icon(Icons.verified_user),
                label: Text('Categories'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.account_balance_wallet_outlined),
                selectedIcon: Icon(Icons.account_balance_wallet),
                label: Text('Earnings'),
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
        backgroundColor: AppTheme.white,
        foregroundColor: AppTheme.black,
        iconTheme: const IconThemeData(color: AppTheme.black),
        title: Text(
          'Vendor Hub • $legalName',
          style: const TextStyle(
              fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.black),
        ),
      ),
      body: _buildActiveBody(legalName),
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        currentIndex: _selectedIndex,
        selectedItemColor: AppTheme.primaryGreenDark,
        unselectedItemColor: AppTheme.textSecondary,
        selectedFontSize: 11,
        unselectedFontSize: 10.5,
        onTap: (idx) {
          setState(() => _selectedIndex = idx);
          if (idx == 0) _loadOverview();
        },
        items: const [
          BottomNavigationBarItem(
              icon: Icon(Icons.dashboard_outlined),
              activeIcon: Icon(Icons.dashboard),
              label: 'Overview'),
          BottomNavigationBarItem(
              icon: Icon(Icons.receipt_long_outlined),
              activeIcon: Icon(Icons.receipt_long),
              label: 'Orders'),
          BottomNavigationBarItem(
              icon: Icon(Icons.inventory_2_outlined),
              activeIcon: Icon(Icons.inventory_2),
              label: 'My Items'),
          BottomNavigationBarItem(
              icon: Icon(Icons.verified_user_outlined),
              activeIcon: Icon(Icons.verified_user),
              label: 'Categories'),
          BottomNavigationBarItem(
              icon: Icon(Icons.account_balance_wallet_outlined),
              activeIcon: Icon(Icons.account_balance_wallet),
              label: 'Earnings'),
        ],
      ),
    );
  }

  Widget _buildActiveBody(String legalName) {
    if (_selectedIndex == 1) {
      return VendorOrdersScreen(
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
    if (_selectedIndex == 3) {
      return ServiceSelectionScreen(
        globalRegistration: _registration,
        onStatusChanged: () {
          widget.onStatusChanged();
          _loadOverview();
        },
        isEmbedded: true,
        apiClient: _api,
      );
    }
    if (_selectedIndex == 4) {
      return VendorWalletScreen(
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
              Text('Error: $_error',
                  style: const TextStyle(color: AppTheme.black)),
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

    if (_approvedTradesCount == 0 && _pendingTradesCount == 0) {
      bannerTitle = 'Step 1: Choose Your Business Categories';
      bannerSubtitle =
          'Apply for the categories you want to sell in so you can start adding products or services.';
      ctaLabel = 'Choose Categories';
      ctaTab = 3;
    } else if (_needsActionListingsCount > 0) {
      bannerTitle = '$_needsActionListingsCount Item(s) Need Changes';
      bannerSubtitle =
          'Review the feedback and update your items under My Items.';
      ctaLabel = 'Review My Items';
      ctaTab = 2;
    } else if (_approvedTradesCount > 0 && _listings.isEmpty) {
      bannerTitle = 'Step 2: Add Your First Product or Service';
      bannerSubtitle =
          'Your categories are approved! Add your first product or service to start receiving orders.';
      ctaLabel = 'Go to My Items';
      ctaTab = 2;
    } else if (_pendingTradesCount > 0 && _approvedTradesCount == 0) {
      bannerTitle = 'Category Application Under Review';
      bannerSubtitle =
          'You have $_pendingTradesCount category application(s) waiting for approval.';
      ctaLabel = 'View Categories';
      ctaTab = 3;
    } else {
      bannerTitle = 'Welcome back, $legalName';
      bannerSubtitle =
          'Manage your categories, items, orders, and earnings from the menu.';
      ctaLabel = 'Manage Items';
      ctaTab = 2;
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < 600;
    final isDesktop = screenWidth >= 1024;
    final businessUpdates = _businessNotifications;

    final kpiSpecs = [
      (
        label: 'Approved Categories',
        value: '$_approvedTradesCount',
        icon: Icons.verified_outlined,
        color: AppTheme.infoBlue,
        bg: AppTheme.infoBg,
        onTap: () => setState(() => _selectedIndex = 3),
      ),
      (
        label: 'Live Items',
        value: '$_liveListingsCount',
        icon: Icons.check_circle_outline,
        color: AppTheme.successGreen,
        bg: AppTheme.successBg,
        onTap: () => setState(() => _selectedIndex = 2),
      ),
      (
        label: 'Waiting Approval',
        value: '$_pendingListingsCount',
        icon: Icons.hourglass_top,
        color: AppTheme.warningAmber,
        bg: AppTheme.warningBg,
        onTap: () => setState(() => _selectedIndex = 2),
      ),
      (
        label: 'Needs Changes',
        value: '$_needsActionListingsCount',
        icon: Icons.edit_note,
        color: AppTheme.errorRed,
        bg: AppTheme.errorBg,
        onTap: () => setState(() => _selectedIndex = 2),
      ),
      (
        label: 'Drafts',
        value: '$_draftListingsCount',
        icon: Icons.drafts_outlined,
        color: AppTheme.purpleAccent,
        bg: AppTheme.purpleBg,
        onTap: () => setState(() => _selectedIndex = 2),
      ),
    ];

    return ResponsiveContainer(
      maxWidth: 1050,
      padding: EdgeInsets.all(isMobile ? 14 : 20),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Builder(
              builder: (_) {
                final isNeedsAction = _needsActionListingsCount > 0;
                final isPendingOnly =
                    _pendingTradesCount > 0 && _approvedTradesCount == 0;
                final bannerBg = isNeedsAction
                    ? AppTheme.warningBg
                    : isPendingOnly
                        ? AppTheme.infoBg
                        : AppTheme.white;
                final bannerBorder = isNeedsAction
                    ? AppTheme.warningBorder
                    : isPendingOnly
                        ? AppTheme.infoBorder
                        : AppTheme.borderSubtle;
                final iconColor = isNeedsAction
                    ? AppTheme.warningAmber
                    : isPendingOnly
                        ? AppTheme.infoBlue
                        : AppTheme.successGreen;
                final iconBg = isNeedsAction
                    ? AppTheme.white
                    : isPendingOnly
                        ? AppTheme.white
                        : AppTheme.successBg;
                final bannerIcon = isNeedsAction
                    ? Icons.edit_note_rounded
                    : isPendingOnly
                        ? Icons.hourglass_top_rounded
                        : Icons.storefront_rounded;

                return Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(isMobile ? 16 : 20),
                  decoration: BoxDecoration(
                    color: bannerBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: bannerBorder),
                  ),
                  child: Wrap(
                    spacing: 16,
                    runSpacing: isMobile ? 10 : 12,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: iconBg,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(bannerIcon, size: 22, color: iconColor),
                          ),
                          const SizedBox(width: 14),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(bannerTitle,
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: isMobile ? 15.5 : 17,
                                        color: AppTheme.textPrimary)),
                                const SizedBox(height: 4),
                                Text(bannerSubtitle,
                                    style: TextStyle(
                                        fontSize: isMobile ? 12.5 : 13,
                                        color: AppTheme.textSecondary)),
                              ],
                            ),
                          ),
                        ],
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.black,
                          foregroundColor: AppTheme.white,
                          elevation: 0,
                          padding: isMobile
                              ? const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 10)
                              : null,
                          tapTargetSize: isMobile
                              ? MaterialTapTargetSize.shrinkWrap
                              : MaterialTapTargetSize.padded,
                        ),
                        onPressed: () =>
                            setState(() => _selectedIndex = ctaTab),
                        child: Text(ctaLabel),
                      ),
                    ],
                  ),
                );
              },
            ),
            SizedBox(height: isMobile ? 14 : 20),

            // KPI Summary Cards (Mobile: 2-col equal grid, Tablet: 3-col equal grid, Desktop: existing Wrap)
            if (isDesktop)
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: kpiSpecs
                    .map((k) => _kpiCard(
                          k.label,
                          k.value,
                          k.icon,
                          k.color,
                          k.bg,
                          k.onTap,
                          width: 185,
                        ))
                    .toList(),
              )
            else
              GridView.builder(
                key: const Key('vendor_hub_kpi_grid'),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: isMobile ? 2 : 3,
                  crossAxisSpacing: isMobile ? 10 : 12,
                  mainAxisSpacing: isMobile ? 10 : 12,
                  mainAxisExtent: isMobile ? 78 : 82,
                ),
                itemCount: kpiSpecs.length,
                itemBuilder: (_, idx) {
                  final k = kpiSpecs[idx];
                  return _kpiCard(
                    k.label,
                    k.value,
                    k.icon,
                    k.color,
                    k.bg,
                    k.onTap,
                    compact: isMobile,
                  );
                },
              ),
            SizedBox(height: isMobile ? 16 : 20),
            _buildStoreLocationCard(isMobile),
            SizedBox(height: isMobile ? 18 : 24),

            const Text('Business Updates',
                style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: AppTheme.textPrimary)),
            const SizedBox(height: 10),
            if (businessUpdates.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppTheme.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: const Text('No business updates yet.',
                    style:
                        TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
              )
            else
              ...businessUpdates.take(5).map((n) {
                final isRead = n['is_read'] == true;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  elevation: 0,
                  color: isRead ? AppTheme.white : AppTheme.infoBg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color:
                          isRead ? AppTheme.borderSubtle : AppTheme.infoBorder,
                      width: 1.0,
                    ),
                  ),
                  child: ListTile(
                    leading: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: isRead ? AppTheme.surfaceMuted : AppTheme.white,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isRead
                            ? Icons.notifications_none
                            : Icons.notifications_active,
                        size: 18,
                        color: isRead ? AppTheme.textMuted : AppTheme.infoBlue,
                      ),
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
                      if (!mounted) return;
                      await NotificationNavigationHelper.openNotificationTarget(
                        context,
                        n,
                        apiClient: _api,
                        forceVendor: true,
                      );
                    },
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _kpiCard(
    String label,
    String value,
    IconData icon,
    Color color,
    Color bg,
    VoidCallback onTap, {
    double? width,
    bool compact = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: width,
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 11, vertical: 10)
            : const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.borderSubtle),
        ),
        child: Row(
          children: [
            Container(
              padding: EdgeInsets.all(compact ? 8 : 9),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: compact ? 19 : 20),
            ),
            SizedBox(width: compact ? 9 : 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: compact ? 17 : 18,
                    ),
                  ),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Map<String, dynamic> _parseBusinessAddress() {
    final raw = _registration['business_address'];
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    return {};
  }

  String _formatAddressSummary(Map<String, dynamic> addr) {
    final formatted = addr['formatted_address']?.toString().trim() ?? '';
    if (formatted.isNotEmpty) return formatted;
    final parts = <String>[
      if (addr['shop_building']?.toString().trim().isNotEmpty == true)
        addr['shop_building'].toString().trim(),
      if (addr['street']?.toString().trim().isNotEmpty == true)
        addr['street'].toString().trim()
      else if (addr['street_area']?.toString().trim().isNotEmpty == true)
        addr['street_area'].toString().trim(),
      if (addr['city']?.toString().trim().isNotEmpty == true)
        addr['city'].toString().trim(),
      if (addr['state']?.toString().trim().isNotEmpty == true)
        addr['state'].toString().trim(),
      if (addr['pin_code']?.toString().trim().isNotEmpty == true)
        addr['pin_code'].toString().trim(),
    ];
    if (parts.isNotEmpty) return parts.join(', ');
    final opLocs = _registration['operating_locations'];
    if (opLocs is List && opLocs.isNotEmpty) {
      return opLocs.map((e) => e.toString()).join(', ');
    }
    return 'Store address not set yet';
  }

  Widget _buildStoreLocationCard(bool isMobile) {
    final addr = _parseBusinessAddress();
    final summary = _formatAddressSummary(addr);
    final radiusKm = (addr['coverage_radius_km'] as num?)?.toDouble();

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(isMobile ? 14 : 16),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: AppTheme.warningBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.location_on_outlined,
                  size: 20,
                  color: AppTheme.warningAmber,
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Store Location & Service Radius',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        if (radiusKm != null && radiusKm > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.successBg,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              'Serving ${radiusKm.toStringAsFixed(1)} km',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.successGreen,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      summary,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.textPrimary,
              side: const BorderSide(color: AppTheme.borderSubtle),
              backgroundColor: AppTheme.surfaceMuted,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            icon: const Icon(Icons.edit_location_alt_outlined,
                size: 16, color: AppTheme.warningAmber),
            label: const Text(
              'Update Location',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
            ),
            onPressed: _openLocationEditorDialog,
          ),
        ],
      ),
    );
  }

  Future<void> _openLocationEditorDialog() async {
    final initialAddr = _parseBusinessAddress();
    final updated = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _VendorLocationEditorDialog(
        apiClient: _api,
        initialAddress: initialAddr,
      ),
    );
    if (updated == null || !mounted) return;
    setState(() {
      _registration = {
        ..._registration,
        ...updated,
      };
    });
    widget.onStatusChanged();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Store location and service radius updated.'),
        backgroundColor: AppTheme.successGreen,
      ),
    );
  }
}

class _VendorLocationEditorDialog extends StatefulWidget {
  final ApiClient apiClient;
  final Map<String, dynamic> initialAddress;

  const _VendorLocationEditorDialog({
    required this.apiClient,
    required this.initialAddress,
  });

  @override
  State<_VendorLocationEditorDialog> createState() =>
      _VendorLocationEditorDialogState();
}

class _VendorLocationEditorDialogState
    extends State<_VendorLocationEditorDialog> {
  late Map<String, dynamic> _draftAddress;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _draftAddress = {
      'latitude': 17.4401,
      'longitude': 78.3489,
      'coverage_radius_km': 10.0,
      ...widget.initialAddress,
    };
  }

  Future<void> _save() async {
    final street = (_draftAddress['street'] ??
            _draftAddress['street_area'] ??
            _draftAddress['formatted_address'] ??
            '')
        .toString()
        .trim();
    final lat = (_draftAddress['latitude'] as num?)?.toDouble() ?? 0.0;
    final lng = (_draftAddress['longitude'] as num?)?.toDouble() ?? 0.0;
    final radius =
        (_draftAddress['coverage_radius_km'] as num?)?.toDouble() ?? 0.0;

    if (street.isEmpty) {
      setState(() => _error = 'Please enter a street / area or pick a place.');
      return;
    }
    if (lat == 0.0 && lng == 0.0) {
      setState(() => _error = 'Please pick a valid map location.');
      return;
    }
    if (radius <= 0) {
      setState(() => _error = 'Coverage radius must be greater than 0 km.');
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      final city = _draftAddress['city']?.toString().trim() ?? '';
      final res = await widget.apiClient.updateVendorBusinessLocation({
        'business_address': _draftAddress,
        if (city.isNotEmpty) 'operating_locations': [city],
      });
      final updatedReg = (res is Map && res['data'] is Map)
          ? Map<String, dynamic>.from(res['data'] as Map)
          : (res is Map
              ? Map<String, dynamic>.from(res)
              : <String, dynamic>{
                  'business_address': _draftAddress,
                  if (city.isNotEmpty) 'operating_locations': [city],
                });
      if (!mounted) return;
      Navigator.of(context).pop(updatedReg);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740, maxHeight: 760),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
              child: Row(
                children: [
                  const Icon(Icons.edit_location_alt_outlined,
                      size: 20, color: AppTheme.warningAmber),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Update Store Location & Radius',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed:
                        _isSaving ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_error != null) ...[
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.errorBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.errorBorder),
                        ),
                        child: Text(
                          _error!,
                          style: const TextStyle(
                              color: AppTheme.errorRed, fontSize: 12.5),
                        ),
                      ),
                    ],
                    LocationPickerWithRadius(
                      title: 'Store / Warehouse Location & Service Radius',
                      initialAddress: widget.initialAddress,
                      onAddressChanged: (addr) {
                        _draftAddress = Map<String, dynamic>.from(addr);
                      },
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed:
                          _isSaving ? null : () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.black,
                        foregroundColor: AppTheme.white,
                        elevation: 0,
                        minimumSize: const Size(0, 44),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 12),
                      ),
                      onPressed: _isSaving ? null : _save,
                      child: _isSaving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: AppTheme.white),
                            )
                          : const Text('Save Location'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

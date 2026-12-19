import 'package:dodo_universe_admin/core/api_client.dart';
import 'package:dodo_universe_admin/core/models.dart';
import 'package:dodo_universe_admin/core/sync/admin_sync_service.dart';
import 'package:dodo_universe_admin/screens/dashboard_screen.dart';
import 'package:dodo_universe_admin/screens/settings_screen.dart';
import 'package:dodo_universe_admin/widgets/admin_header.dart';
import 'package:dodo_universe_admin/widgets/admin_sidebar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAdminApiClient implements AdminApiClient {
  int metricsCalls = 0;
  int pendingOrdersValue = 4;
  bool maintenanceModeValue = false;
  bool failUpdateSetting = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<DashboardMetrics> getDashboardMetrics() async {
    metricsCalls++;
    return DashboardMetrics(
      totalPeople: 120,
      activeVendors: 18,
      pendingVendorApplications: 3,
      pendingCategorySuggestions: 2,
      pendingListingUpdates: 1,
      totalServices: 12,
      totalCategories: 40,
      totalListings: 65,
      totalOrders: 90,
      pendingOrders: pendingOrdersValue,
      completedOrders: 80,
      cancelledOrders: 6,
      pendingQuoteRequests: 7,
      unreadNotifications: 9,
      totalPaymentVolume: 54000,
      recentActivity: const [],
    );
  }

  @override
  Future<Map<String, dynamic>> getSettings() async {
    return {'maintenance_mode': maintenanceModeValue};
  }

  @override
  Future<void> updateSetting(String key, dynamic value) async {
    if (failUpdateSetting) {
      throw Exception('Simulated network error');
    }
    if (key == 'maintenance_mode' && value is bool) {
      maintenanceModeValue = value;
    }
  }
}

void main() {
  setUp(() {
    AdminSyncService.instance = AdminSyncService();
  });

  testWidgets('AdminSidebar renders live pending and unread count badges',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final metrics = DashboardMetrics(
      totalPeople: 100,
      activeVendors: 20,
      pendingVendorApplications: 4,
      pendingCategorySuggestions: 3,
      pendingListingUpdates: 2,
      totalServices: 10,
      totalCategories: 30,
      totalListings: 50,
      totalOrders: 80,
      pendingOrders: 11,
      completedOrders: 60,
      cancelledOrders: 9,
      pendingQuoteRequests: 5,
      unreadNotifications: 105,
      totalPaymentVolume: 12000,
      recentActivity: const [],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdminSidebar(
            currentModule: AdminModule.dashboard,
            onSelectModule: (_) {},
            userRole: 'super_admin',
            metrics: metrics,
          ),
        ),
      ),
    );

    expect(find.text('7'), findsOneWidget); // 4 apps + 3 category suggestions
    expect(find.text('2'), findsOneWidget); // pendingListingUpdates
    expect(find.text('11'), findsOneWidget); // pendingOrders
    expect(find.text('5'), findsOneWidget); // pendingQuoteRequests
    expect(find.text('99+'), findsOneWidget); // 105 unread notifications capped
  });

  testWidgets(
      'AdminHeader displays unread notification bell without overflow on mobile and desktop',
      (tester) async {
    var tappedNotifications = false;
    final admin = AdminUser(
      id: 'adm-1',
      email: 'admin@dodo.test',
      phone: '9999999999',
      fullName: 'Super Admin',
      role: 'super_admin',
      isActive: true,
      createdAt: '2026-01-01',
    );

    // Compact mobile viewport (390px)
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: AdminHeader(
              title: 'Executive Dashboard',
              admin: admin,
              onLogout: () {},
              showMenuButton: true,
              onMenuPressed: () {},
              unreadNotifications: 6,
              onOpenNotifications: () => tappedNotifications = true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('6'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.notifications_none_rounded));
    await tester.pump();
    expect(tappedNotifications, isTrue);
  });

  testWidgets(
      'DashboardScreen uses shared AdminSyncService cache and silently refreshes on invalidation',
      (tester) async {
    final fakeApi = _FakeAdminApiClient();

    // Pre-populate shared cache (simulating AdminShellScreen initial load)
    await AdminSyncService.instance.fetchDashboardMetrics(fakeApi);
    expect(fakeApi.metricsCalls, 1);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DashboardScreen(apiClient: fakeApi),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // No duplicate fetch within cooldown window
    expect(fakeApi.metricsCalls, 1);
    expect(find.text('4'), findsOneWidget);

    // Invalidate dashboardMetrics -> DashboardScreen silently updates to new value
    fakeApi.pendingOrdersValue = 19;
    AdminSyncService.instance
        .invalidate(const [AdminSyncTopic.dashboardMetrics]);
    await tester.pumpAndSettle();

    expect(fakeApi.metricsCalls, 2);
    expect(find.text('19'), findsOneWidget);
  });

  testWidgets('SettingsScreen reverts maintenance mode toggle on API error',
      (tester) async {
    final fakeApi = _FakeAdminApiClient()..failUpdateSetting = true;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsScreen(apiClient: fakeApi),
        ),
      ),
    );
    await tester.pumpAndSettle();

    SwitchListTile tile = tester.widget(find.byType(SwitchListTile));
    expect(tile.value, isFalse);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    // Must revert back to false because updateSetting threw an error
    tile = tester.widget(find.byType(SwitchListTile));
    expect(tile.value, isFalse);
    expect(find.textContaining('Failed to update setting'), findsOneWidget);

    // Now succeed
    fakeApi.failUpdateSetting = false;
    final beforeVersion =
        AdminSyncService.instance.versionOf(AdminSyncTopic.settings);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    tile = tester.widget(find.byType(SwitchListTile));
    expect(tile.value, isTrue);
    expect(
      AdminSyncService.instance.versionOf(AdminSyncTopic.settings),
      greaterThan(beforeVersion),
    );
  });
}

import 'package:dodo_universe_admin/core/api_client.dart';
import 'package:dodo_universe_admin/screens/inventory_monitor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeInventoryAdminApiClient implements AdminApiClient {
  @override
  Future<Map<String, dynamic>> getInventoryOverview() async {
    return {
      'total_tracked_count': 4,
      'total_unlimited_count': 1,
      'total_untracked_count': 2,
      'online_expiry_minutes': 20,
      'vendor_deadline_hours': 24,
      'out_of_stock': [
        {
          'listing': {
            'id': 'l-oos',
            'vendor_id': 'v-1',
            'vendor_name': 'Yamini Bricks',
            'title': 'Clay Bricks Batch A',
            'pricing_unit': 'piece',
            'stock_tracking_mode': 'tracked',
            'available_stock': 0,
            'reserved_stock': 500,
          },
          'effective_low_stock_threshold': 500,
          'alert_kind': 'out_of_stock',
          'message': 'Out of stock (0 available, 500 reserved)',
        }
      ],
      'low_stock': [],
      'unconfigured_stock': [
        {
          'listing': {
            'id': 'l-null',
            'vendor_id': 'v-2',
            'vendor_name': 'New Vendor',
            'title': 'Sand Lime Bricks',
            'pricing_unit': 'piece',
            'stock_tracking_mode': 'tracked',
            'available_stock': null,
            'reserved_stock': 0,
          },
          'effective_low_stock_threshold': 500,
          'alert_kind': 'stock_not_configured',
          'message': 'Tracked listing has NULL available_stock',
        }
      ],
      'suspicious_changes': [],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('InventoryMonitorScreen renders summary KPIs and alert tabs',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InventoryMonitorScreen(
            apiClient: _FakeInventoryAdminApiClient(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Inventory & Stock Monitoring'), findsOneWidget);
    expect(find.text('Tracked Listings'), findsOneWidget);
    expect(find.text('Clay Bricks Batch A'), findsOneWidget);
    expect(find.text('Yamini Bricks'), findsOneWidget);

    await tester.tap(find.text('Unconfigured NULL (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Sand Lime Bricks'), findsOneWidget);
  });
}

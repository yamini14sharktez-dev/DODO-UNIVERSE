import 'dart:io';
import 'package:dodo_universe/core/notifications/notification_navigation.dart';
import 'package:dodo_universe/core/widgets/shared_location_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NotificationNavigationHelper', () {
    test('extractOrderId supports Map and JSON String metadata', () {
      expect(
        NotificationNavigationHelper.extractOrderId({
          'metadata': {'order_id': 'ord-123', 'recipient_role': 'customer'},
        }),
        'ord-123',
      );
      expect(
        NotificationNavigationHelper.extractOrderId({
          'metadata': '{"order_id":"ord-456","recipient_role":"vendor"}',
        }),
        'ord-456',
      );
      expect(
        NotificationNavigationHelper.extractOrderId({
          'metadata': {'status': 'info'},
        }),
        isNull,
      );
    });

    test('isVendorNotification distinguishes vendor vs customer notifications',
        () {
      expect(
        NotificationNavigationHelper.isVendorNotification({
          'notification_type': 'incoming_order',
          'category': 'vendor',
          'metadata': {'order_id': 'o1', 'recipient_role': 'vendor'},
        }),
        isTrue,
      );
      expect(
        NotificationNavigationHelper.isVendorNotification({
          'notification_type': 'order_accepted',
          'category': 'customer',
          'metadata': {'order_id': 'o1', 'recipient_role': 'customer'},
        }),
        isFalse,
      );
    });

    testWidgets('navigates to customer order screen when order exists',
        (tester) async {
      String? openedOrderId;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  NotificationNavigationHelper.openNotificationTarget(
                    context,
                    {
                      'notification_type': 'order_accepted',
                      'category': 'customer',
                      'metadata': {
                        'order_id': 'ord-cust-1',
                        'recipient_role': 'customer',
                      },
                    },
                    fetchOrder: (id) async => {
                      'id': id,
                      'listing_title': 'Cement Delivery',
                      'status': 'confirmed',
                    },
                    customerOrderBuilder: (order) => Scaffold(
                      body: Text('CustomerOrder:${order['id']}'),
                    ),
                  );
                },
                child: const Text('Open Customer Notification'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Customer Notification'));
      await tester.pumpAndSettle();

      expect(find.text('CustomerOrder:ord-cust-1'), findsOneWidget);
      openedOrderId = 'ord-cust-1';
      expect(openedOrderId, 'ord-cust-1');
    });

    testWidgets('navigates to vendor order screen for vendor notifications',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  NotificationNavigationHelper.openNotificationTarget(
                    context,
                    {
                      'notification_type': 'incoming_order',
                      'category': 'vendor',
                      'metadata': {
                        'order_id': 'ord-vend-9',
                        'recipient_role': 'vendor',
                      },
                    },
                    vendorOrdersBuilder: (id) => Scaffold(
                      body: Text('VendorOrder:$id'),
                    ),
                  );
                },
                child: const Text('Open Vendor Notification'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Vendor Notification'));
      await tester.pumpAndSettle();

      expect(find.text('VendorOrder:ord-vend-9'), findsOneWidget);
    });

    testWidgets('shows SnackBar when order is missing or inaccessible',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  NotificationNavigationHelper.openNotificationTarget(
                    context,
                    {
                      'notification_type': 'order_accepted',
                      'category': 'customer',
                      'metadata': {
                        'order_id': 'ord-missing',
                        'recipient_role': 'customer',
                      },
                    },
                    fetchOrder: (_) async => throw Exception('403 Forbidden'),
                  );
                },
                child: const Text('Open Missing Order'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Missing Order'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Unable to open order: it may have been removed or belongs to another account.',
        ),
        findsOneWidget,
      );
    });
  });

  group('SharedLocationPicker', () {
    testWidgets('renders search bar, map preview, and optional radius slider',
        (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => Directory.systemTemp.path,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SharedLocationPicker(
                  showRadiusControl: true,
                  onLocationChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(find.text('Service / Delivery Radius:'), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);
    });
  });
}

import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/screens/orders/order_details_screen.dart';
import 'package:dodo_universe/screens/orders/orders_bookings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ApiClient buildMockOrdersClient() {
    final orders = [
      {
        'id': '4c8d8367-1111-2222-3333-444455556666',
        'order_type': 'product_order',
        'status': 'confirmed',
        'vendor_id': 'v-1',
        'vendor_name': 'Yamini Traders',
        'vendor_business_name': 'Yamini Traders',
        'vendor_phone': '6302803606',
        'customer_name': 'Ravi Kumar',
        'customer_phone': '9876543210',
        'listing_id': 'l-1',
        'listing_title': 'Red Clay Bricks',
        'total_amount': 1870.0,
        'payment_method': 'UPI',
        'payment_status': 'not_recorded',
        'payment_verified': false,
        'paid_amount': 0.0,
        'created_at': '2026-12-01T10:30:00Z',
        'order_details': {
          'customer_notes': 'Unload near site gate',
          'item_count': 2,
          'payment_method': 'UPI',
        },
        'configuration_snapshot': {
          'payment_method': 'UPI',
          'delivery_address': {
            'full_address': 'Plot 42, Madhapur, Hyderabad - 500081',
          },
          'items': [
            {
              'listing_id': 'l-1',
              'listing_title': 'Red Clay Bricks',
              'quantity': 100,
              'pricing_unit': 'piece',
              'unit_price': 12.0,
              'base_material_price': 1200.0,
              'platform_fee': 60.0,
              'tax_amount': 60.0,
              'grand_total': 1320.0,
            },
            {
              'listing_id': 'l-2',
              'listing_title': 'Fly Ash Bricks',
              'quantity': 50,
              'pricing_unit': 'piece',
              'unit_price': 10.0,
              'base_material_price': 500.0,
              'platform_fee': 25.0,
              'tax_amount': 25.0,
              'grand_total': 550.0,
            },
          ],
        },
      },
      {
        'id': '9999aaaa-1111-2222-3333-444455556666',
        'order_type': 'product_order',
        'status': 'pending',
        'vendor_id': 'v-2',
        'vendor_name': 'Apex Builders Supply',
        'vendor_business_name': 'Apex Builders Supply',
        'listing_id': 'l-3',
        'listing_title': 'OPC Cement Bags',
        'total_amount': 3800.0,
        'payment_method': '',
        'payment_status': 'paid',
        'payment_verified': true,
        'paid_amount': 3800.0,
        'created_at': '2026-12-02T08:00:00Z',
        'order_details': {
          'quantity': 10,
          'pricing_unit': 'bag',
          'unit_price': 380.0,
          'subtotal': 3800.0,
          'delivery_address': {
            'full_address': 'Road 12, Banjara Hills, Hyderabad',
          },
        },
      },
      {
        'id': 'bbbb7777-1111-2222-3333-444455556666',
        'order_type': 'service_booking',
        'status': 'confirmed',
        'vendor_id': 'v-3',
        'vendor_name': 'Triveni Tradors',
        'vendor_business_name': 'Triveni Tradors',
        'customer_name': 'Ravi Kumar',
        'listing_id': 'l-4',
        'listing_title': 'Electrical Panel Inspection',
        'total_amount': 750.0,
        'payment_method': '',
        'payment_status': 'not_recorded',
        'payment_verified': false,
        'paid_amount': 0.0,
        'created_at': '2026-12-03T09:00:00Z',
        'order_details': {
          'unit_price': 750.0,
          'pricing_unit': 'visit',
        },
        'booking': {
          'id': 'bk-1',
          'order_id': 'bbbb7777-1111-2222-3333-444455556666',
          'service_date': '2026-12-09',
          'timezone': 'Asia/Kolkata',
          'start_at': '2026-12-09T05:30:00Z',
          'end_at': '2026-12-09T06:30:00Z',
          'duration_minutes': 60,
          'booking_status': 'confirmed',
          'reschedule_count': 1,
          'special_instructions': 'Call security at main gate',
          'service_address': {
            'full_address': 'Flat 202, KPHB Phase 3, Hyderabad',
          },
        },
      },
    ];

    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/v1/orders/buying') {
        return http.Response(
          jsonEncode({'success': true, 'data': orders}),
          200,
        );
      }
      if (path.startsWith('/api/v1/orders/') &&
          !path.endsWith('/history') &&
          !path.endsWith('/stages') &&
          !path.endsWith('/trips') &&
          !path.endsWith('/additional-requests')) {
        final id = path.split('/').last;
        final match = orders.firstWhere(
          (o) => o['id'] == id,
          orElse: () => orders.first,
        );
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'order': match,
              if (match['booking'] != null) 'booking': match['booking'],
              'components': [],
              'stages': [],
              'history': [
                {
                  'previous_status': 'pending',
                  'new_status': match['status'],
                  'actor_type': 'vendor',
                  'reason': 'Accepted by vendor',
                  'created_at': '2026-12-01T11:00:00Z',
                },
              ],
            },
          }),
          200,
        );
      }
      if (path.endsWith('/history')) {
        return http.Response(jsonEncode({'success': true, 'data': []}), 200);
      }
      if (path.endsWith('/stages') ||
          path.endsWith('/trips') ||
          path.endsWith('/additional-requests')) {
        return http.Response(jsonEncode({'success': true, 'data': []}), 200);
      }
      return http.Response(jsonEncode({'success': true, 'data': []}), 200);
    });

    return ApiClient(
      baseUrl: 'http://localhost:8080',
      tokenStorage: InMemoryTokenStorage(),
      httpClient: mockHttp,
    );
  }

  void setViewport(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
  }

  void resetViewport(WidgetTester tester) {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  }

  testWidgets(
      'OrdersBookingsScreen renders product orders & service bookings accurately across viewports without hardcoded payment fallbacks',
      (tester) async {
    GoAuthService.instance = GoAuthService(apiClient: buildMockOrdersClient());

    for (final size in const [
      Size(1440, 900),
      Size(768, 1024),
      Size(375, 812),
    ]) {
      setViewport(tester, size);
      addTearDown(() => resetViewport(tester));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: OrdersBookingsScreen(key: ValueKey('orders-${size.width}')),
        ),
      );
      await tester.pumpAndSettle();

      // Business names, multi-item summary, qty/unit, honest payment pills.
      expect(find.text('Yamini Traders'), findsOneWidget);
      expect(find.text('Red Clay Bricks + 1 more item'), findsOneWidget);
      expect(find.text('2 products in this order'), findsOneWidget);
      expect(find.text('UPI • Payment Not Recorded'), findsOneWidget);
      expect(find.text('Apex Builders Supply'), findsOneWidget);
      expect(find.text('Qty: 10 bag • ₹380.00/bag'), findsOneWidget);
      expect(find.text('Payment method not recorded • Paid'), findsOneWidget);
      expect(find.textContaining('Instant UPI'), findsNothing);
      expect(tester.takeException(), isNull);
    }

    // Search filters by business name.
    await tester.enterText(find.byType(TextField), 'Apex');
    await tester.pumpAndSettle();
    expect(find.text('Apex Builders Supply'), findsOneWidget);
    expect(find.text('Yamini Traders'), findsNothing);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    // Switch to Service Bookings tab.
    await tester.tap(find.text('Service Bookings (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Electrical Panel Inspection'), findsOneWidget);
    expect(find.text('Triveni Tradors'), findsOneWidget);
    expect(find.text('Flat 202, KPHB Phase 3, Hyderabad'), findsOneWidget);
    expect(find.text('Reschedule'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'OrderDetailScreen shows multi-item snapshot, honest payment info, and booking service_address without Instant UPI fallback',
      (tester) async {
    final client = buildMockOrdersClient();
    GoAuthService.instance = GoAuthService(apiClient: client);
    setViewport(tester, const Size(1200, 900));
    addTearDown(() => resetViewport(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const OrderDetailScreen(
          initialOrder: {'id': '4c8d8367-1111-2222-3333-444455556666'},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Items Ordered (2)'), findsOneWidget);
    expect(find.text('Red Clay Bricks'), findsOneWidget);
    expect(find.text('Fly Ash Bricks'), findsOneWidget);
    expect(find.text('Yamini Traders'), findsOneWidget);
    expect(find.text('Plot 42, Madhapur, Hyderabad - 500081'), findsOneWidget);
    expect(find.text('Unload near site gate'), findsOneWidget);
    expect(find.text('Order Total'), findsOneWidget);
    expect(find.text('Total Paid'), findsNothing);
    expect(find.text('UPI'), findsOneWidget);
    expect(find.text('Payment Not Recorded'), findsOneWidget);
    expect(find.textContaining('Instant UPI'), findsNothing);

    // Service Booking Details shows booking schedule, service_address, and instructions.
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const OrderDetailScreen(
          key: ValueKey('booking-detail-test'),
          initialOrder: {
            'id': 'bbbb7777-1111-2222-3333-444455556666',
            'order_type': 'service_booking',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Scheduled Appointment'), findsOneWidget);
    expect(find.text('Electrical Panel Inspection'), findsOneWidget);
    expect(find.text('Flat 202, KPHB Phase 3, Hyderabad'), findsOneWidget);
    expect(find.text('Call security at main gate'), findsOneWidget);
    expect(find.text('Payment method not recorded'), findsOneWidget);
  });
}

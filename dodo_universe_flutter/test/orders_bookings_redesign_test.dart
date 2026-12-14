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

  testWidgets(
      'Status-driven actions on OrdersBookingsScreen never show Cancel on outer cards and gate Track/Rate/Reschedule strictly by backend status',
      (tester) async {
    final allStatusOrders = [
      {
        'id': 'ord-pending-0001',
        'order_type': 'product_order',
        'status': 'pending',
        'vendor_business_name': 'Pending Vendor',
        'listing_title': 'Pending Cement',
        'total_amount': 1200.0,
        'created_at': '2026-12-01T10:00:00Z',
        'order_details': {
          'quantity': 2,
          'pricing_unit': 'bag',
          'unit_price': 600.0
        },
      },
      {
        'id': 'ord-confirmed-0002',
        'order_type': 'product_order',
        'status': 'confirmed',
        'vendor_business_name': 'Confirmed Vendor',
        'listing_title': 'Confirmed Bricks',
        'total_amount': 2400.0,
        'created_at': '2026-12-02T10:00:00Z',
        'order_details': {
          'quantity': 200,
          'pricing_unit': 'piece',
          'unit_price': 12.0
        },
      },
      {
        'id': 'ord-dispatched-0003',
        'order_type': 'product_order',
        'status': 'dispatched',
        'vendor_business_name': 'Dispatched Vendor',
        'listing_title': 'Dispatched Steel',
        'total_amount': 5000.0,
        'created_at': '2026-12-03T10:00:00Z',
        'order_details': {
          'quantity': 5,
          'pricing_unit': 'ton',
          'unit_price': 1000.0
        },
      },
      {
        'id': 'ord-completed-0004',
        'order_type': 'product_order',
        'status': 'completed',
        'vendor_business_name': 'Completed Vendor',
        'listing_title': 'Completed Sand',
        'total_amount': 3100.0,
        'created_at': '2026-12-04T10:00:00Z',
        'order_details': {
          'quantity': 1,
          'pricing_unit': 'load',
          'unit_price': 3100.0
        },
      },
      {
        'id': 'ord-rejected-0005',
        'order_type': 'product_order',
        'status': 'rejected',
        'vendor_business_name': 'Rejected Vendor',
        'listing_title': 'Rejected Tiles',
        'total_amount': 1800.0,
        'created_at': '2026-12-05T10:00:00Z',
        'order_details': {
          'quantity': 10,
          'pricing_unit': 'box',
          'unit_price': 180.0
        },
      },
    ];

    GoAuthService.instance = GoAuthService(
      apiClient: ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/orders/buying') {
            return http.Response(
              jsonEncode({'success': true, 'data': allStatusOrders}),
              200,
            );
          }
          return http.Response(jsonEncode({'success': true, 'data': []}), 200);
        }),
      ),
    );

    setViewport(tester, const Size(1280, 1200));
    addTearDown(() => resetViewport(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const OrdersBookingsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    // Never show Cancel on outer order list cards
    expect(find.text('Cancel'), findsNothing);
    // All 5 cards show View Details
    expect(find.text('View Details'), findsNWidgets(5));
    // Only confirmed shows Track Order (1); only dispatched shows Track Live (1);
    // only completed shows Rate & Review (1); pending & rejected show View Details only.
    expect(find.text('Track Order'), findsOneWidget);
    expect(find.text('Track Live'), findsOneWidget);
    expect(find.text('Rate & Review'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'OrderDetailScreen enforces status-driven tracking, cancel confirmation, disabled cancel on dispatched, and rejection reason',
      (tester) async {
    int cancelCalls = 0;
    final detailMap = <String, Map<String, dynamic>>{
      'ord-pend': {
        'order': {
          'id': 'ord-pend',
          'order_type': 'product_order',
          'status': 'pending',
          'vendor_business_name': 'Yamini Traders',
          'listing_title': 'Red Bricks',
          'total_amount': 1200.0,
          'created_at': '2026-12-01T10:00:00Z',
        },
        'components': [],
        'stages': [],
        'history': [],
      },
      'ord-disp': {
        'order': {
          'id': 'ord-disp',
          'order_type': 'product_order',
          'status': 'dispatched',
          'vendor_business_name': 'Yamini Traders',
          'listing_title': 'Red Bricks',
          'total_amount': 1200.0,
          'created_at': '2026-12-01T10:00:00Z',
        },
        'components': [],
        'stages': [],
        'history': [],
      },
      'ord-rej': {
        'order': {
          'id': 'ord-rej',
          'order_type': 'product_order',
          'status': 'rejected',
          'vendor_business_name': 'Yamini Traders',
          'listing_title': 'Red Bricks',
          'total_amount': 1200.0,
          'created_at': '2026-12-01T10:00:00Z',
        },
        'components': [],
        'stages': [],
        'history': [
          {
            'previous_status': 'pending',
            'new_status': 'rejected',
            'actor_type': 'vendor',
            'reason': 'Out of stock for selected grade',
            'created_at': '2026-12-01T11:00:00Z',
          },
        ],
      },
    };

    GoAuthService.instance = GoAuthService(
      apiClient: ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          final p = req.url.path;
          if (req.method == 'POST' && p.endsWith('/status')) {
            cancelCalls++;
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            expect(body['to_status'], 'cancelled');
            detailMap['ord-pend']!['order']['status'] = 'cancelled';
            detailMap['ord-pend']!['history'] = [
              {
                'previous_status': 'pending',
                'new_status': 'cancelled',
                'actor_type': 'customer',
                'reason': body['reason'],
                'created_at': '2026-12-01T12:00:00Z',
              }
            ];
            return http.Response(
                jsonEncode({'success': true, 'data': {}}), 200);
          }
          for (final id in detailMap.keys) {
            if (p == '/api/v1/orders/$id') {
              return http.Response(
                jsonEncode({'success': true, 'data': detailMap[id]}),
                200,
              );
            }
          }
          return http.Response(jsonEncode({'success': true, 'data': []}), 200);
        }),
      ),
    );

    setViewport(tester, const Size(1200, 900));
    addTearDown(() => resetViewport(tester));

    // 1. Pending: NO Track, YES Cancel Order with confirmation dialog
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const OrderDetailScreen(
          key: ValueKey('det-pend'),
          initialOrder: {'id': 'ord-pend', 'status': 'pending'},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Track Order'), findsNothing);
    expect(find.text('Track Live'), findsNothing);
    expect(find.text('Cancel Order'), findsOneWidget);

    await tester.ensureVisible(find.text('Cancel Order'));
    await tester.tap(find.text('Cancel Order'));
    await tester.pumpAndSettle();
    expect(find.text('Are you sure you want to cancel this order?'),
        findsOneWidget);
    await tester.tap(find.text('Yes, Cancel'));
    await tester.pumpAndSettle();
    expect(cancelCalls, 1);

    // 2. Dispatched: Track Live + disabled Cancel Order + explanation
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const OrderDetailScreen(
          key: ValueKey('det-disp'),
          initialOrder: {'id': 'ord-disp', 'status': 'dispatched'},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Track Live'), findsOneWidget);
    expect(find.text('Cancel Order'), findsOneWidget);
    expect(
      find.textContaining(
          'Cancellation is disabled because this order is already in progress or dispatched.'),
      findsOneWidget,
    );
    final disabledCancelBtn = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Cancel Order'),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(disabledCancelBtn.onPressed, isNull);

    // 3. Rejected: shows actual rejection reason; hides Track & Cancel
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const OrderDetailScreen(
          key: ValueKey('det-rej'),
          initialOrder: {'id': 'ord-rej', 'status': 'rejected'},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
        find.text('Reason: Out of stock for selected grade'), findsOneWidget);
    expect(find.text('Track Order'), findsNothing);
    expect(find.text('Track Live'), findsNothing);
    expect(find.text('Cancel Order'), findsNothing);
  });
}

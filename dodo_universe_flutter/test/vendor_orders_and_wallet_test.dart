import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/screens/provider/vendor_orders_screen.dart';
import 'package:dodo_universe/screens/provider/vendor_wallet_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  ApiClient buildOrdersMockApi({
    void Function(String orderId, Map<String, dynamic> body)? onTransition,
  }) {
    final orders = [
      {
        'id': '03026634-aaaa-bbbb-cccc-000000000001',
        'status': 'pending',
        'total_amount': 1320.0,
        'listing_title': 'Premium Red Bricks',
        'customer_name': 'Yamini',
        'customer_phone': '+916302803606',
        'created_at': '2026-12-01 19:20:16',
        'quantity': 100,
        'pricing_unit': 'piece',
        'payment_status': 'not_recorded',
        'payment_method': '',
      },
      {
        'id': '4c8d8367-aaaa-bbbb-cccc-000000000002',
        'status': 'confirmed',
        'total_amount': 2400.0,
        'listing_title': 'OPC Cement Bags',
        'customer_name': 'Ravi Kumar',
        'customer_phone': '+919876543210',
        'created_at': '2026-12-02 09:05:00',
        'quantity': 10,
        'pricing_unit': 'bag',
        'payment_verified': true,
        'payment_status': 'paid',
        'payment_method': 'UPI',
      },
      {
        'id': '5b49402d-aaaa-bbbb-cccc-000000000003',
        'status': 'completed',
        'total_amount': 5000.0,
        'listing_title': 'River Sand Load',
        'customer_name': 'Thriveni',
        'customer_phone': '+919392518488',
        'created_at': '2026-12-03 14:30:00',
        'quantity': 1,
        'pricing_unit': 'load',
        'payment_verified': true,
        'payment_status': 'paid',
        'payment_method': 'UPI',
      },
      {
        'id': '9e112233-aaaa-bbbb-cccc-000000000004',
        'status': 'rejected',
        'total_amount': 900.0,
        'listing_title': 'Fly Ash Bricks',
        'customer_name': 'Suresh',
        'customer_phone': '+919000011111',
        'created_at': '2026-12-04 11:15:00',
        'quantity': 50,
        'pricing_unit': 'piece',
        'payment_status': 'not_recorded',
        'payment_method': '',
      },
    ];

    final mockHttp = MockClient((request) async {
      if (request.url.path.endsWith('/api/v1/orders/providing') &&
          request.method == 'GET') {
        return http.Response(
          jsonEncode({'success': true, 'data': orders}),
          200,
        );
      }
      if (request.url.path.contains('/status') &&
          (request.method == 'PUT' || request.method == 'POST')) {
        final segments = request.url.pathSegments;
        final orderId =
            segments.length >= 2 ? segments[segments.length - 2] : '';
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        onTransition?.call(orderId, decoded);
        return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });

    return ApiClient(
      baseUrl: 'http://localhost:8080',
      httpClient: mockHttp,
      tokenStorage: InMemoryTokenStorage(),
    );
  }

  ApiClient buildWalletMockApi({
    required double available,
    double pending = 1320.0,
    void Function(double amount, String notes)? onPayout,
  }) {
    final mockHttp = MockClient((request) async {
      if (request.url.path.endsWith('/transactions') &&
          request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'wallet': {
                'available': available,
                'pending': pending,
                'total_earned': 6500.0,
                'commission_deducted': 325.0,
                'total_withdrawn': 4000.0,
              },
              'payouts': [],
              'ledger': [],
            },
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/payouts/request') &&
          request.method == 'POST') {
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        onPayout?.call(
          (decoded['amount'] as num).toDouble(),
          decoded['notes']?.toString() ?? '',
        );
        return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });

    return ApiClient(
      baseUrl: 'http://localhost:8080',
      httpClient: mockHttp,
      tokenStorage: InMemoryTokenStorage(),
    );
  }

  group('Phase 2 — Orders Received', () {
    testWidgets(
        'renders 5 simplified tabs, readable dates, clean payment labels, Details on pending & Accept/Reject flows',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      String? transitionedId;
      Map<String, dynamic>? transitionBody;

      final api = buildOrdersMockApi(
        onTransition: (id, body) {
          transitionedId = id;
          transitionBody = body;
        },
      );

      await tester.pumpWidget(
        MaterialApp(home: VendorOrdersScreen(apiClient: api)),
      );
      await tester.pumpAndSettle();

      // 5 simplified tabs
      expect(find.text('All'), findsOneWidget);
      expect(find.text('New (1)'), findsOneWidget);
      expect(find.text('In Progress'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Cancelled'), findsOneWidget);

      // Readable date & clean payment line (no duplicate 'Payment method not recorded')
      expect(find.textContaining('1 Dec, 7:20 PM'), findsOneWidget);
      expect(find.textContaining('2026-12-01 19:20:16'), findsNothing);
      expect(find.text('Payment: Not Paid Yet'), findsWidgets);
      expect(find.textContaining('Payment method not recorded'), findsNothing);
      expect(find.text('UPI • Paid'), findsWidgets);

      // Pending order shows Details, Reject, and Accept
      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Reject'), findsOneWidget);
      expect(find.text('Accept'), findsOneWidget);

      // Filter to In Progress -> shows confirmed order only
      await tester.tap(find.text('In Progress'));
      await tester.pumpAndSettle();
      expect(find.text('OPC Cement Bags'), findsOneWidget);
      expect(find.text('Premium Red Bricks'), findsNothing);

      // Filter to New (1) -> tap Reject to verify friendlier decline options
      await tester.tap(find.text('New (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reject'));
      await tester.pumpAndSettle();
      expect(find.text('Out of Stock'), findsOneWidget);
      expect(find.text('Busy / No Delivery Available'), findsOneWidget);
      expect(find.text('Outside My Delivery Area'), findsOneWidget);
      expect(find.text('Other Reason'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Tap Accept -> triggers exact backend status transition
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();
      expect(transitionedId, '03026634-aaaa-bbbb-cccc-000000000001');
      expect(transitionBody?['to_status'], 'confirmed');
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders cleanly at 400px mobile width without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final api = buildOrdersMockApi();
      await tester.pumpWidget(
        MaterialApp(home: VendorOrdersScreen(apiClient: api)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Premium Red Bricks'), findsOneWidget);
      expect(find.text('Details'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Phase 2 — Earnings & Payouts', () {
    testWidgets(
        'shows plain labels, black AppBar title on white AppBar, and disabled Withdraw explanation when balance is 0',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final api = buildWalletMockApi(available: 0.0, pending: 1320.0);
      await tester.pumpWidget(
        MaterialApp(home: VendorWalletScreen(apiClient: api)),
      );
      await tester.pumpAndSettle();

      final titleText = tester.widget<Text>(find.text('Earnings & Payouts'));
      expect(titleText.style?.color, Colors.black);

      expect(find.text('Ready to Withdraw'), findsOneWidget);
      expect(find.text('On the Way'), findsOneWidget);
      expect(find.text('Moves to Ready to Withdraw after delivery'),
          findsOneWidget);
      expect(find.text('Total Sales'), findsOneWidget);
      expect(find.text('Platform Fee'), findsOneWidget);
      expect(find.text('Paid to Bank'), findsOneWidget);
      expect(find.text('Withdraw to Bank'), findsOneWidget);
      expect(
        find.text(
            'No balance ready to withdraw yet. Completed order earnings move here automatically.'),
        findsOneWidget,
      );
      expect(find.text('Withdrawal Requests'), findsOneWidget);
      expect(find.text('Payment History'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'enables Withdraw to Bank when balance > 0 and submits withdrawal request',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      double? requestedAmount;
      String? requestedNotes;

      final api = buildWalletMockApi(
        available: 2500.0,
        onPayout: (amt, notes) {
          requestedAmount = amt;
          requestedNotes = notes;
        },
      );

      await tester.pumpWidget(
        MaterialApp(home: VendorWalletScreen(apiClient: api)),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
            'No balance ready to withdraw yet. Completed order earnings move here automatically.'),
        findsNothing,
      );

      await tester.tap(find.text('Withdraw to Bank'));
      await tester.pumpAndSettle();

      expect(find.text('Ready to Withdraw: ₹2500.00'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, 'Note or Bank Reference (Optional)'),
          'HDFC ending 4321');
      await tester.tap(find.text('Request Withdrawal'));
      await tester.pumpAndSettle();

      expect(requestedAmount, 2500.0);
      expect(requestedNotes, 'HDFC ending 4321');
      expect(tester.takeException(), isNull);
    });
  });
}

import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/cart/cart_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/screens/cart/multi_vendor_cart_screen.dart';
import 'package:dodo_universe/screens/cart/order_success_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void setSize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
  }

  void resetSize(WidgetTester tester) {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  }

  CartItem sampleCartItem() => CartItem(
        id: 'ci-1',
        listingId: 'l-bricks',
        listingTitle: 'Premium Red Clay Bricks',
        vendorId: 'v-yamini',
        vendorName: 'Yamini Traders',
        quantity: 100,
        unitPrice: 12,
        moq: 100,
        pricingUnit: 'piece',
        selectedComponentIds: const {'c-trans', 'c-load'},
        selectedComponents: const [
          {
            'component_id': 'c-load',
            'provision_mode': 'CUSTOMER_ARRANGED',
            'component': {
              'id': 'c-load',
              'component_key': 'loading',
              'display_name': 'Loading Services',
            },
          },
        ],
        customerInputs: const {},
        deliveryDistanceKm: 8,
        latestQuote: const {
          'base_material_price': 1200,
          'component_costs': {'transportation': 300},
          'grand_total': 1500,
        },
      );

  group('Phase 4 – MultiVendorCartScreen & OrderSuccessScreen', () {
    testWidgets(
        'MultiVendorCartScreen renders cleanly on 360x780 mobile without bottom bar covering body, uses single saved address, and navigates to OrderSuccessScreen with real backend status',
        (tester) async {
      CartService.instance.clearCart();
      CartService.instance.addItem(sampleCartItem());

      Map<String, dynamic>? capturedCheckout;

      final client = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/auth/me') {
            return http.Response(
              jsonEncode({
                'id': '11111111-1111-4111-8111-111111111111',
                'phone': '+919876543210',
                'email': 'tester@dodo.edu',
                'full_name': 'Test User',
                'is_registration_complete': true,
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/customer/addresses') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'items': [
                    {
                      'id': 'addr-site',
                      'label': 'Site A',
                      'full_address': 'Plot 21, Madhapur, Hyderabad, 500081',
                      'address_line1': 'Plot 21, Madhapur',
                      'city': 'Hyderabad',
                      'state': 'Telangana',
                      'postal_code': '500081',
                      'latitude': 17.4483,
                      'longitude': 78.3915,
                      'is_default': true,
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/cart/revalidate') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'is_valid': true,
                  'issues': const [],
                  'quotes': [
                    {
                      'base_material_price': 1200,
                      'component_costs': {'transportation': 300},
                      'grand_total': 1500,
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/orders/checkout' &&
              req.method == 'POST') {
            capturedCheckout = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'master_order_id': 'MO-2026-001',
                  'grand_total': 1500,
                  'status': 'pending',
                  'payment_status': 'pending',
                  'sub_orders': [
                    {
                      'id': 'SO-1',
                      'listing_title': 'Premium Red Clay Bricks',
                      'total_amount': 1500,
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('{"success":true,"data":{}}', 200);
        }),
      );

      await client.tokenStorage.saveTokens(
        accessToken: 'test-access-token',
        refreshToken: 'test-refresh-token',
      );
      GoAuthService.instance = GoAuthService(apiClient: client);
      await GoAuthService.instance.restoreSession();
      setSize(tester, const Size(360, 780));
      addTearDown(() => resetSize(tester));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const MultiVendorCartScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Cart body is NOT covered by bottomNavigationBar
      expect(find.text('Deliver to · Site A'), findsOneWidget);
      expect(find.text('Premium Red Clay Bricks'), findsOneWidget);
      expect(
          find.text('• Loading Services: Self-Arranged (₹0)'), findsOneWidget);
      expect(find.text('• Service: Self-Arranged (₹0)'), findsNothing);
      // Duplicate Delivery Address TextField is gone
      expect(
          find.widgetWithText(TextField, 'Delivery Address *'), findsNothing);
      // Sticky Confirm Order CTA is visible & enabled
      expect(find.text('Confirm Order'), findsOneWidget);

      // Tap Confirm Order
      await tester.tap(find.text('Confirm Order'));
      await tester.pumpAndSettle();

      expect(capturedCheckout, isNotNull);
      final deliveryAddr =
          capturedCheckout!['delivery_address'] as Map<String, dynamic>;
      expect(deliveryAddr['address_id'], 'addr-site');
      expect(deliveryAddr['latitude'], 17.4483);
      expect(deliveryAddr['longitude'], 78.3915);

      // Navigated to OrderSuccessScreen with real backend statuses
      expect(find.byType(OrderSuccessScreen), findsOneWidget);
      expect(find.text('Order Placed'), findsOneWidget);
      expect(find.text('Order #MO-2026-001'), findsOneWidget);
      expect(find.text('Status: Pending'), findsOneWidget);
      expect(find.text('Payment: Pending'), findsOneWidget);
    });

    testWidgets(
        'MultiVendorCartScreen disables checkout button and shows error banner when blocking revalidation issues exist',
        (tester) async {
      CartService.instance.clearCart();
      CartService.instance.addItem(sampleCartItem());

      final client = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/auth/me') {
            return http.Response(
              jsonEncode({
                'id': '11111111-1111-4111-8111-111111111111',
                'phone': '+919876543210',
                'email': 'tester@dodo.edu',
                'full_name': 'Test User',
                'is_registration_complete': true,
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/customer/addresses') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'items': [
                    {
                      'id': 'addr-site',
                      'label': 'Site A',
                      'full_address': 'Plot 21, Madhapur, Hyderabad',
                      'is_default': true,
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/cart/revalidate') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'is_valid': false,
                  'issues': [
                    {
                      'blocking': true,
                      'severity': 'error',
                      'message':
                          'Insufficient stock for Premium Red Clay Bricks',
                    },
                  ],
                  'quotes': const [],
                },
              }),
              200,
            );
          }
          return http.Response('{"success":true,"data":{}}', 200);
        }),
      );

      await client.tokenStorage.saveTokens(
        accessToken: 'test-access-token',
        refreshToken: 'test-refresh-token',
      );
      GoAuthService.instance = GoAuthService(apiClient: client);
      await GoAuthService.instance.restoreSession();
      setSize(tester, const Size(1280, 800));
      addTearDown(() => resetSize(tester));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const MultiVendorCartScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Action Required Before Checkout'), findsOneWidget);
      expect(find.textContaining('Insufficient stock'), findsOneWidget);

      final btn = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
      expect(btn.onPressed, isNull);
    });
  });
}

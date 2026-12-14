import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/cart/cart_service.dart';
import 'package:dodo_universe/core/sync/auto_refresh_mixin.dart';
import 'package:dodo_universe/core/sync/data_sync_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/screens/cart/multi_vendor_cart_screen.dart';
import 'package:dodo_universe/screens/catalog/vendor_catalog_screen.dart';
import 'package:dodo_universe/screens/orders/orders_bookings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    DataSyncService.instance = DataSyncService();
    CartService.instance.clearCart();
  });

  group('Phase 2 – Customer App Auto-Refresh & Deduplication', () {
    testWidgets(
        'MultiVendorCartScreen calls cart/revalidate once on open and invalidates orders/notifications on checkout',
        (tester) async {
      var revalidateCalls = 0;
      var addressCalls = 0;

      CartService.instance.addItem(
        CartItem(
          id: 'ci-1',
          listingId: 'l-1',
          listingTitle: 'Red Clay Bricks',
          vendorId: 'v-1',
          vendorName: 'Yamini Traders',
          quantity: 100,
          unitPrice: 12,
          moq: 100,
          pricingUnit: 'piece',
          selectedComponentIds: const {},
          selectedComponents: const [],
          customerInputs: const {},
        ),
      );

      final api = ApiClient(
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
            addressCalls++;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'items': [
                    {
                      'id': 'addr-1',
                      'label': 'Home',
                      'full_address': 'Plot 10, Madhapur, Hyderabad',
                      'is_default': true,
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/cart/revalidate') {
            revalidateCalls++;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'is_valid': true,
                  'issues': const [],
                  'quotes': [
                    {'base_material_price': 1200, 'grand_total': 1200},
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/orders/checkout') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'master_order_id': 'MO-100',
                  'grand_total': 1200,
                  'status': 'pending',
                  'payment_status': 'pending',
                  'sub_orders': const [],
                },
              }),
              200,
            );
          }
          return http.Response('{"success":true,"data":{}}', 200);
        }),
      );

      await api.tokenStorage.saveTokens(
        accessToken: 'test-access-token',
        refreshToken: 'test-refresh-token',
      );
      GoAuthService.instance = GoAuthService(apiClient: api);
      await GoAuthService.instance.restoreSession();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final ordersBefore = DataSyncService.instance.versionOf(SyncTopic.orders);
      final notifsBefore =
          DataSyncService.instance.versionOf(SyncTopic.notifications);

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [appRouteObserver],
          theme: AppTheme.lightTheme,
          home: const MultiVendorCartScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Exactly 1 address fetch & 1 cart revalidate on open (no duplicate!)
      expect(addressCalls, 1);
      expect(revalidateCalls, 1);

      await tester.tap(find.text('Confirm Order'));
      await tester.pumpAndSettle();

      // Checkout invalidates orders & notifications topics for immediate cross-screen sync
      expect(DataSyncService.instance.versionOf(SyncTopic.orders),
          greaterThan(ordersBefore));
      expect(DataSyncService.instance.versionOf(SyncTopic.notifications),
          greaterThan(notifsBefore));
    });

    testWidgets(
        'OrdersBookingsScreen pauses polling while off-tab and silently refreshes when tab becomes active after invalidation',
        (tester) async {
      var orderFetchCalls = 0;

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/orders/buying') {
            orderFetchCalls++;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': [
                  {
                    'id': 'ord-1',
                    'order_type': 'product_order',
                    'listing_title': 'Red Clay Bricks',
                    'status': orderFetchCalls > 1 ? 'confirmed' : 'pending',
                    'total_amount': 1200,
                    'created_at': '2026-12-07T08:00:00Z',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{"success":true,"data":{}}', 200);
        }),
      );

      await api.tokenStorage.saveTokens(
        accessToken: 'test-access-token',
        refreshToken: 'test-refresh-token',
      );
      GoAuthService.instance = GoAuthService(apiClient: api);
      await GoAuthService.instance.restoreSession();

      final isActive = ValueNotifier<bool>(false);
      addTearDown(isActive.dispose);

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [appRouteObserver],
          theme: AppTheme.lightTheme,
          home: ValueListenableBuilder<bool>(
            valueListenable: isActive,
            builder: (_, active, __) =>
                OrdersBookingsScreen(isTabActive: active),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(orderFetchCalls, 1);

      // While off-tab: 30 seconds pass + invalidation fires -> 0 background polls!
      await tester.pump(const Duration(seconds: 30));
      DataSyncService.instance.invalidate(const [SyncTopic.orders]);
      await tester.pump();
      expect(orderFetchCalls, 1);

      // Tab becomes active -> immediate silent refresh updates status without wiping list
      isActive.value = true;
      await tester.pumpAndSettle();
      expect(orderFetchCalls, 2);
      expect(find.text('Red Clay Bricks'), findsOneWidget);
    });

    testWidgets(
        'VendorCatalogScreen caches categories across filter changes instead of re-fetching them',
        (tester) async {
      var categoryCalls = 0;
      var vendorCalls = 0;

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/catalog/categories') {
            categoryCalls++;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': [
                  {'id': 'cat-1', 'name': 'Bricks', 'is_active': true},
                ],
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/catalog/vendors') {
            vendorCalls++;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'location_verified': true,
                  'vendors': [
                    {
                      'vendor_id': 'v-1',
                      'business_name': 'Yamini Traders',
                      'city': 'Hyderabad',
                      'listing_count': 2,
                    },
                  ],
                  'category_vendor_counts': {'cat-1': 1},
                },
              }),
              200,
            );
          }
          return http.Response('{"success":true,"data":{}}', 200);
        }),
      );

      await api.tokenStorage.saveTokens(
        accessToken: 'test-access-token',
        refreshToken: 'test-refresh-token',
      );
      GoAuthService.instance = GoAuthService(apiClient: api);
      await GoAuthService.instance.restoreSession();
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [appRouteObserver],
          theme: AppTheme.lightTheme,
          home: VendorCatalogScreen(onOrderPlaced: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(categoryCalls, 1);
      expect(vendorCalls, 1);

      // Tap price filter chip -> only vendors reload, categories are NOT re-fetched!
      await tester.tap(find.text('< ₹300'));
      await tester.pumpAndSettle();

      expect(categoryCalls, 1);
      expect(vendorCalls, 2);
    });
  });
}

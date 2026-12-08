import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/sync/auto_refresh_mixin.dart';
import 'package:dodo_universe/core/sync/data_sync_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/screens/provider/vendor_hub_screen.dart';
import 'package:dodo_universe/screens/provider/vendor_listings_screen.dart';
import 'package:dodo_universe/screens/provider/vendor_orders_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    DataSyncService.instance = DataSyncService();
  });

  group('Phase 3 – Vendor Portal Auto-Refresh & Mutation Sync', () {
    testWidgets(
        'VendorHubScreen silently refreshes KPIs when SyncTopic.vendorListings is invalidated without wiping existing UI',
        (tester) async {
      var listingsCalls = 0;

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/vendor/services/applications') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': [
                  {'id': 'app-1', 'category_id': 'cat-1', 'status': 'approved'},
                ],
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/vendor/listings') {
            listingsCalls++;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': [
                  {
                    'id': 'l-1',
                    'title': 'Red Bricks',
                    'approval_status': 'approved',
                  },
                  if (listingsCalls > 1)
                    {
                      'id': 'l-2',
                      'title': 'Fly Ash Bricks',
                      'approval_status': 'approved',
                    },
                ],
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/vendor/notifications') {
            return http.Response(
                jsonEncode({'success': true, 'data': []}), 200);
          }
          return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
        }),
      );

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
          home: VendorHubScreen(
            globalRegistration: const {
              'business_name': 'Yamini Traders',
              'status': 'approved',
            },
            onStatusChanged: () {},
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(listingsCalls, 1);
      expect(find.text('Live Offerings'), findsOneWidget);

      // Invalidate vendorListings -> VendorHubScreen silently reloads without wiping Overview
      DataSyncService.instance.invalidate(const [SyncTopic.vendorListings]);
      await tester.pumpAndSettle();
      expect(listingsCalls, 2);
      expect(find.text('Live Offerings'), findsOneWidget);
    });

    testWidgets(
        'VendorListingsScreen silently refreshes on SyncTopic.vendorListings invalidation and preserves active status filter',
        (tester) async {
      var listingsCalls = 0;

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/vendor/listings') {
            listingsCalls++;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': [
                  {
                    'id': 'l-1',
                    'title': 'Red Clay Bricks',
                    'listing_type': 'direct_order',
                    'final_price': 12.0,
                    'pricing_unit': 'piece',
                    'approval_status': 'approved',
                  },
                  {
                    'id': 'l-2',
                    'title': 'Draft Sand',
                    'listing_type': 'direct_order',
                    'final_price': 500.0,
                    'pricing_unit': 'ton',
                    'approval_status': 'draft',
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/vendor/listing-update-requests' ||
              req.url.path == '/api/v1/vendor/services/available' ||
              req.url.path == '/api/v1/vendor/services/applications' ||
              req.url.path == '/api/v1/vendor/categories') {
            return http.Response(
                jsonEncode({'success': true, 'data': []}), 200);
          }
          return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
        }),
      );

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
          home: VendorListingsScreen(apiClient: api),
        ),
      );
      await tester.pumpAndSettle();
      expect(listingsCalls, 1);

      // Select Live (1) filter
      await tester.tap(find.text('Live (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Red Clay Bricks'), findsOneWidget);
      expect(find.text('Draft Sand'), findsNothing);

      // Trigger silent auto-refresh -> reloads data while preserving Live filter!
      DataSyncService.instance.invalidate(const [SyncTopic.vendorListings]);
      await tester.pumpAndSettle();
      expect(listingsCalls, 2);
      expect(find.text('Red Clay Bricks'), findsOneWidget);
      expect(find.text('Draft Sand'), findsNothing);
    });

    testWidgets(
        'VendorOrdersScreen pauses polling when backgrounded and resumes cleanly',
        (tester) async {
      var orderCalls = 0;

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/orders/providing') {
            orderCalls++;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': const [],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
        }),
      );

      GoAuthService.instance = GoAuthService(apiClient: api);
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
          home: const VendorOrdersScreen(),
        ),
      );
      await tester.pumpAndSettle();
      expect(orderCalls, 1);

      // Pause app -> 30s passes -> 0 polls while backgrounded
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 30));
      expect(orderCalls, 1);

      // Invalidate while backgrounded then resume -> immediate silent refresh
      DataSyncService.instance.invalidate(const [SyncTopic.vendorOrders]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(orderCalls, 2);
    });
  });
}

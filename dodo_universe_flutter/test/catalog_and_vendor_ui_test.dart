import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/core/widgets/marketplace_footer.dart';
import 'package:dodo_universe/screens/catalog/catalog_browse_screen.dart';
import 'package:dodo_universe/screens/catalog/vendor_catalog_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ApiClient buildMockClient() {
    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/v1/admin/categories' ||
          path == '/api/v1/catalog/categories') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {
                'id': 'cat-elec',
                'name': 'Electrician Services',
                'is_active': true,
              },
              {
                'id': 'cat-elec-wire',
                'parent_id': 'cat-elec',
                'name': 'Wiring',
                'is_active': true,
              },
              {
                'id': 'cat-ev',
                'name': 'EV Bike Services',
                'is_active': true,
              },
            ],
          }),
          200,
        );
      }
      if (path == '/api/v1/admin/listings') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'items': [
                {
                  'id': 'l-1',
                  'vendor_id': 'v-1',
                  'vendor_name': 'Mandula Electricals',
                  'category_id': 'cat-elec-wire',
                  'title': 'Switchboard Wiring',
                  'unit_price': 699,
                  'pricing_unit': 'point',
                  'min_order_quantity': 2,
                  'is_active': true,
                  'approval_status': 'approved',
                },
                {
                  'id': 'l-2',
                  'vendor_id': 'v-2',
                  'vendor_name': 'EV Moto Care',
                  'category_id': 'cat-ev',
                  'title': 'Motor Winding Repair',
                  'unit_price': 1300,
                  'pricing_unit': 'service',
                  'is_active': true,
                  'approval_status': 'approved',
                },
              ],
            },
          }),
          200,
        );
      }
      if (path == '/api/v1/catalog/vendors') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'vendors': [
                {
                  'vendor_id': 'v-1',
                  'business_name': 'Mandula Electricals',
                  'city': 'Hyderabad',
                  'listing_count': 1,
                },
              ],
              'total': 1,
              'category_vendor_counts': {
                'cat-elec': 1,
                'cat-ev': 1,
              },
            },
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });

    return ApiClient(
      baseUrl: 'http://localhost:8080',
      tokenStorage: InMemoryTokenStorage(),
      httpClient: mockHttp,
    );
  }

  void setSize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
  }

  void resetSize(WidgetTester tester) {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  }

  testWidgets(
      'CatalogBrowseScreen renders two-column sidebar + horizontal service cards on desktop and hides vendor/MOQ/fake badges',
      (tester) async {
    GoAuthService.instance = GoAuthService(apiClient: buildMockClient());
    setSize(tester, const Size(1440, 900));
    addTearDown(() => resetSize(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: CatalogBrowseScreen(
          onOrderPlaced: () {},
          footer: MarketplaceFooter(
            onExploreCategories: () {},
            onExploreMaterials: () {},
            onExploreServices: () {},
            onMyOrders: () {},
            onMyAccount: () {},
            onBecomeProvider: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Left sidebar
    expect(find.text('Categories'), findsAtLeastNWidgets(1));
    expect(find.text('Electrician Services'), findsAtLeastNWidgets(1));
    expect(find.text('EV Bike Services'), findsAtLeastNWidgets(1));

    // Horizontal service card fields & actions
    expect(find.text('Switchboard Wiring'), findsOneWidget);
    expect(find.text('₹699 / point'), findsOneWidget);
    expect(find.text('View Details'), findsNWidgets(2));
    expect(find.text('Add to Cart'), findsNWidgets(2));

    // Must NOT show vendor name or MOQ on catalog cards
    expect(find.text('Mandula Electricals'), findsNothing);
    expect(find.textContaining('MOQ'), findsNothing);

    // Desktop footer visible
    expect(find.byType(MarketplaceFooter), findsOneWidget);

    // Clicking Electrician Services shows subcategory card + Back navigation
    await tester.tap(find.text('Electrician Services').first);
    await tester.pumpAndSettle();
    expect(find.text('Wiring'), findsAtLeastNWidgets(1));
    expect(find.text('Browse'), findsOneWidget);
    expect(find.text('Back'), findsOneWidget);
  });

  testWidgets(
      'CatalogBrowseScreen renders cleanly at 768x1024 and 375x812 without sidebar or footer',
      (tester) async {
    GoAuthService.instance = GoAuthService(apiClient: buildMockClient());
    for (final size in const [Size(768, 1024), Size(375, 812)]) {
      setSize(tester, size);
      addTearDown(() => resetSize(tester));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: CatalogBrowseScreen(onOrderPlaced: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Categories'), findsNothing);
      expect(find.byType(MarketplaceFooter), findsNothing);
      expect(find.text('Switchboard Wiring'), findsOneWidget);
    }
  });

  testWidgets(
      'VendorCatalogScreen displays real approved vendors and filter sidebar without fake ratings or online badges',
      (tester) async {
    GoAuthService.instance = GoAuthService(apiClient: buildMockClient());
    setSize(tester, const Size(1440, 900));
    addTearDown(() => resetSize(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: VendorCatalogScreen(
          initialCategory: const {
            'id': 'cat-elec',
            'name': 'Electrician Services',
          },
          onOrderPlaced: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Electrician Services'), findsWidgets);
    expect(find.text('Vendor Catalog  ›  Electrician Services'), findsNothing);
    expect(find.text('1 vendor available'), findsOneWidget);
    expect(find.text('Mandula Electricals'), findsOneWidget);
    expect(find.text('Hyderabad'), findsOneWidget);
    expect(find.text('1 service'), findsOneWidget);
    expect(find.text('Filter'), findsOneWidget);
    expect(find.text('Price Range'), findsOneWidget);

    // Must NOT display fake online status or fake ratings
    expect(find.textContaining('Online'), findsNothing);
    expect(find.text('0.0'), findsNothing);
  });

  testWidgets(
      'CatalogBrowseScreen scopeToInitialRoot locks sidebar and All chip strictly inside chosen Main Service',
      (tester) async {
    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/v1/admin/categories') ||
          path.endsWith('/api/v1/catalog/categories')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {
                'id': 'svc-bricks',
                'parent_id': null,
                'name': 'Bricks',
                'is_active': true,
              },
              {
                'id': 'sub-red',
                'parent_id': 'svc-bricks',
                'name': 'Red Clay Bricks',
                'is_active': true,
              },
              {
                'id': 'svc-plumb',
                'parent_id': null,
                'name': 'Plumbing',
                'is_active': true,
              },
              {
                'id': 'sub-pipe',
                'parent_id': 'svc-plumb',
                'name': 'Pipe Fitting',
                'is_active': true,
              },
            ],
          }),
          200,
        );
      }
      if (path.endsWith('/api/v1/admin/listings') ||
          path.endsWith('/api/v1/catalog/listings')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'items': [
                {
                  'id': 'l-brick-1',
                  'category_id': 'sub-red',
                  'title': 'Kiln Fired Red Bricks',
                  'listing_type': 'direct_order',
                  'unit_price': 10,
                  'pricing_unit': 'piece',
                  'is_active': true,
                  'approval_status': 'approved',
                },
                {
                  'id': 'l-plumb-1',
                  'category_id': 'sub-pipe',
                  'title': 'Bathroom Pipe Fix',
                  'listing_type': 'bookable_service',
                  'unit_price': 499,
                  'pricing_unit': 'visit',
                  'is_active': true,
                  'approval_status': 'approved',
                },
              ],
            },
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });

    GoAuthService.instance = GoAuthService(
      apiClient: ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: mockHttp,
      ),
    );
    setSize(tester, const Size(1280, 900));
    addTearDown(() => resetSize(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: CatalogBrowseScreen(
          initialCategory: const {'id': 'svc-bricks', 'name': 'Bricks'},
          scopeToInitialRoot: true,
          onOrderPlaced: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('All in Bricks'), findsOneWidget);
    expect(find.text('Kiln Fired Red Bricks'), findsOneWidget);
    expect(find.text('Bathroom Pipe Fix'), findsNothing);
    expect(find.text('Plumbing'), findsNothing);

    // Drill into Red Clay Bricks then tap All -> stays strictly inside Bricks
    await tester.tap(find.text('Red Clay Bricks').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();

    expect(find.text('Kiln Fired Red Bricks'), findsOneWidget);
    expect(find.text('Bathroom Pipe Fix'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

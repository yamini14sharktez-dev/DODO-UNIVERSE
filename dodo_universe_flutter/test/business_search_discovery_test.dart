import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/core/widgets/header_location_and_search.dart';
import 'package:dodo_universe/screens/catalog/vendor_catalog_screen.dart';
import 'package:dodo_universe/screens/catalog/vendor_listings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Business-First Search & Vendor Catalogue Flow', () {
    testWidgets(
        'CatalogSearchResultsSheet filters by coordinates, handles unverified location, and refreshes on address change',
        (tester) async {
      final recordedQueries = <Uri>[];
      final savedAddr = {
        'id': 'addr-1',
        'label': 'Home',
        'full_address': 'Plot 10, Madhapur, Hyderabad, 500081',
        'city': 'Hyderabad',
        'postal_code': '500081',
        'latitude': 17.4483,
        'longitude': 78.3915,
        'is_default': true,
      };

      final client = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/customer/addresses' &&
              req.method == 'GET') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'items': [savedAddr]
                },
              }),
              200,
            );
          }
          if (req.url.path.endsWith('/default') && req.method == 'PUT') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {'updated': true}
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/catalog/search') {
            recordedQueries.add(req.url);
            final hasCoords = req.url.queryParameters.containsKey('lat') &&
                req.url.queryParameters.containsKey('lng');
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'query': req.url.queryParameters['q'] ?? '',
                  'location_verified': hasCoords,
                  'location_notice': hasCoords ? '' : 'address_required',
                  'vendors': [
                    {
                      'vendor_id': 'v-yamini',
                      'business_name': 'Yamini Traders',
                      'city': 'Hyderabad',
                      'listing_count': 2,
                      'min_price': 12,
                      if (hasCoords) 'distance_km': 2.4,
                      if (hasCoords) 'within_radius': true,
                    },
                    if (!hasCoords)
                      {
                        'vendor_id': 'v-far',
                        'business_name': 'Far Bricks Co',
                        'city': 'Medchal',
                        'listing_count': 1,
                        'min_price': 14,
                      },
                  ],
                  'categories': [
                    {'id': 'cat-bricks', 'name': 'Bricks'},
                  ],
                  'listings': [
                    {
                      'id': 'l-1',
                      'vendor_id': 'v-yamini',
                      'vendor_name': 'Yamini Traders',
                      'title': 'Kiln Fired Bricks',
                      'unit_price': 12,
                      'pricing_unit': 'piece',
                    }
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('{"success":true,"data":{}}', 200);
        }),
      );

      Map<String, dynamic>? tappedVendor;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: CatalogSearchResultsSheet(
              apiClient: client,
              initialQuery: 'Bricks',
              selectedAddress: null,
              onSelectCategory: (_) {},
              onSelectListing: (_) {},
              onSelectVendor: (v) => tappedVendor = v,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unverified state shows unverified notice and both approved vendors.
      expect(find.textContaining('No delivery coordinates selected'),
          findsOneWidget);
      expect(find.text('Yamini Traders'), findsOneWidget);
      expect(find.text('Far Bricks Co'), findsOneWidget);
      expect(recordedQueries.last.queryParameters.containsKey('lat'), isFalse);

      // Select saved address with coordinates -> re-queries with lat/lng and excludes Far Bricks Co.
      await tester.tap(find.text('Select Address'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();

      expect(recordedQueries.last.queryParameters['lat'], '17.4483');
      expect(recordedQueries.last.queryParameters['lng'], '78.3915');
      expect(find.textContaining('Delivering to Home • Plot 10, Hyderabad'),
          findsOneWidget);
      expect(find.text('Yamini Traders'), findsOneWidget);
      expect(find.text('Far Bricks Co'), findsNothing);
      expect(find.textContaining('2.4 km • Delivers'), findsOneWidget);

      await tester.tap(find.text('Yamini Traders'));
      await tester.pumpAndSettle();
      expect(tappedVendor?['vendor_id'], 'v-yamini');
    });

    testWidgets(
        'VendorListingsScreen gates ordering when unverified or out-of-radius, and shows complete catalogue when in radius',
        (tester) async {
      final client = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/catalog/vendors/v-yamini/listings') {
            final lat = req.url.queryParameters['lat'];
            final verified = lat != null;
            final inRadius = lat == '17.45';
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'location_verified': verified,
                  'location_notice': verified ? '' : 'address_required',
                  'vendor': {
                    'vendor_id': 'v-yamini',
                    'business_name': 'Yamini Traders',
                    'business_type': 'individual',
                    'city': 'Hyderabad',
                    'coverage_radius_km': 10.0,
                    'listing_count': 2,
                    if (verified) 'distance_km': inRadius ? 2.5 : 28.0,
                    if (verified) 'within_radius': inRadius,
                  },
                  'categories': [
                    {'id': 'cat-bricks', 'name': 'Red Clay Bricks'},
                    {'id': 'cat-cement', 'name': 'Cement'},
                  ],
                  'matched_listing_ids': ['l-bricks'],
                  'listings': [
                    {
                      'id': 'l-bricks',
                      'vendor_id': 'v-yamini',
                      'vendor_name': 'Yamini Traders',
                      'category_id': 'cat-bricks',
                      'category_name': 'Red Clay Bricks',
                      'title': 'Premium Clay Bricks',
                      'listing_type': 'direct_order',
                      'unit_price': 12,
                      'final_price': 12,
                      'pricing_unit': 'piece',
                      'min_order_quantity': 100,
                      'available_stock': 1500,
                      'has_transportation': true,
                      'transportation_fee': 500,
                      if (verified) 'within_radius': inRadius,
                    },
                    {
                      'id': 'l-cement',
                      'vendor_id': 'v-yamini',
                      'vendor_name': 'Yamini Traders',
                      'category_id': 'cat-cement',
                      'category_name': 'Cement',
                      'title': 'OPC 53 Cement',
                      'listing_type': 'direct_order',
                      'unit_price': 380,
                      'final_price': 380,
                      'pricing_unit': 'bag',
                      'min_order_quantity': 10,
                      'available_stock': 200,
                      if (verified) 'within_radius': inRadius,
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

      // 1. No address -> unverified banner, "Verify Address" on action buttons, no ordering allowed.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: VendorListingsScreen(
            apiClient: client,
            vendorId: 'v-yamini',
            initialQuery: 'Bricks',
            selectedAddress: null,
            onOrderPlaced: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Delivery availability unverified'),
          findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Verify Address'),
          findsOneWidget);

      // Open Filter and switch to All Offerings (2) -> displays other category items from same business.
      await tester.tap(find.textContaining('Filter'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All Offerings (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Premium Clay Bricks'), findsOneWidget);
      expect(find.text('OPC 53 Cement'), findsOneWidget);

      // 2. Out-of-radius address -> shows complete catalogue with disabled "Unavailable for Address" button.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: VendorListingsScreen(
            apiClient: client,
            vendorId: 'v-yamini',
            initialQuery: 'Bricks',
            selectedAddress: const {
              'id': 'addr-far',
              'label': 'Site Far',
              'city': 'Medchal',
              'latitude': 17.75,
              'longitude': 78.39,
            },
            onOrderPlaced: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Ordering & booking unavailable'),
          findsOneWidget);
      final disabledBtns = tester
          .widgetList<ElevatedButton>(
              find.widgetWithText(ElevatedButton, 'Unavailable for Address'))
          .toList();
      expect(disabledBtns, isNotEmpty);
      for (final btn in disabledBtns) {
        expect(btn.onPressed, isNull);
      }

      // 3. In-radius address -> verified banner + enabled Order button + toggleable Bricks highlight.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: VendorListingsScreen(
            apiClient: client,
            vendorId: 'v-yamini',
            initialQuery: 'Bricks',
            selectedAddress: const {
              'id': 'addr-near',
              'label': 'Site Near',
              'city': 'Hyderabad',
              'latitude': 17.45,
              'longitude': 78.39,
            },
            onOrderPlaced: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Clean in-radius store header (no green delivery banner clutter) with enabled Add CTAs
      expect(find.textContaining('km away'), findsOneWidget);
      expect(
          find.textContaining('Ordering & booking unavailable'), findsNothing);
      final enabledBtns = tester
          .widgetList<ElevatedButton>(
              find.widgetWithText(ElevatedButton, 'Add'))
          .toList();
      expect(enabledBtns, isNotEmpty);
      for (final btn in enabledBtns) {
        expect(btn.onPressed, isNotNull);
      }
    });

    testWidgets(
        'VendorCatalogScreen pushes VendorListingsScreen and preserves Back navigation cleanly across viewports',
        (tester) async {
      final client = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/catalog/categories') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': [
                  {'id': 'cat-bricks', 'name': 'Bricks', 'is_active': true},
                ],
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/catalog/vendors') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'location_verified': true,
                  'vendors': [
                    {
                      'vendor_id': 'v-yamini',
                      'business_name': 'Yamini Traders',
                      'city': 'Hyderabad',
                      'listing_count': 2,
                      'distance_km': 2.0,
                      'within_radius': true,
                    },
                  ],
                  'total': 1,
                  'category_vendor_counts': {'cat-bricks': 1},
                },
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/catalog/vendors/v-yamini/listings') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'location_verified': true,
                  'vendor': {
                    'vendor_id': 'v-yamini',
                    'business_name': 'Yamini Traders',
                    'city': 'Hyderabad',
                    'coverage_radius_km': 10.0,
                    'distance_km': 2.0,
                    'within_radius': true,
                  },
                  'categories': [],
                  'matched_listing_ids': ['l-1'],
                  'listings': [
                    const {
                      'id': 'l-1',
                      'vendor_id': 'v-yamini',
                      'title': 'Premium Bricks',
                      'listing_type': 'direct_order',
                      'unit_price': 12,
                      'pricing_unit': 'piece',
                      'available_stock': 5000,
                      'within_radius': true,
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

      GoAuthService.instance = GoAuthService(apiClient: client);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: VendorCatalogScreen(
            initialQuery: 'Bricks',
            selectedAddress: const {
              'id': 'addr-1',
              'label': 'Home',
              'city': 'Hyderabad',
              'latitude': 17.45,
              'longitude': 78.39,
            },
            onOrderPlaced: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Yamini Traders'), findsOneWidget);
      await tester.tap(find.text('Yamini Traders'));
      await tester.pumpAndSettle();

      // Now on VendorListingsScreen
      expect(find.text('Premium Bricks'), findsOneWidget);

      // Navigate back -> back on VendorCatalogScreen
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Search: "Bricks"'), findsOneWidget);
    });

    testWidgets(
        'VendorCatalogScreen supports unlimited nested Admin subcategories, drill-down chips, and passes category context to VendorListingsScreen',
        (tester) async {
      final requestedCategoryIds = <String?>[];
      final client = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/catalog/categories') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': [
                  {
                    'id': 'cat-const',
                    'name': 'Construction Materials',
                    'is_active': true,
                  },
                  {
                    'id': 'cat-bricks',
                    'parent_id': 'cat-const',
                    'name': 'Bricks',
                    'is_active': true,
                  },
                  {
                    'id': 'cat-red-bricks',
                    'parent_id': 'cat-bricks',
                    'name': 'Red Clay Bricks',
                    'is_active': true,
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/catalog/vendors') {
            final catId = req.url.queryParameters['category_id'];
            requestedCategoryIds.add(catId);
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'location_verified': true,
                  'vendors': [
                    {
                      'vendor_id': 'v-yamini',
                      'business_name': 'Yamini Traders',
                      'city': 'Hyderabad',
                      'listing_count': 2,
                      'distance_km': 2.0,
                      'within_radius': true,
                    },
                    if (catId != 'cat-red-bricks')
                      {
                        'vendor_id': 'v-abc',
                        'business_name': 'ABC Blocks',
                        'city': 'Hyderabad',
                        'listing_count': 1,
                        'distance_km': 3.5,
                        'within_radius': true,
                      },
                  ],
                  'total': catId == 'cat-red-bricks' ? 1 : 2,
                  'category_vendor_counts': {
                    'cat-const': 2,
                    'cat-bricks': 2,
                    'cat-red-bricks': 1,
                  },
                },
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/catalog/vendors/v-yamini/listings') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'location_verified': true,
                  'vendor': {
                    'vendor_id': 'v-yamini',
                    'business_name': 'Yamini Traders',
                    'city': 'Hyderabad',
                    'coverage_radius_km': 15.0,
                    'distance_km': 2.0,
                    'within_radius': true,
                  },
                  'categories': [
                    {'id': 'cat-red-bricks', 'name': 'Red Clay Bricks'},
                  ],
                  'matched_listing_ids': ['l-1', 'l-2'],
                  'listings': [
                    {
                      'id': 'l-1',
                      'vendor_id': 'v-yamini',
                      'category_id': 'cat-red-bricks',
                      'category_name': 'Red Clay Bricks',
                      'title': 'First Class Red Bricks',
                      'listing_type': 'direct_order',
                      'unit_price': 12,
                      'pricing_unit': 'piece',
                      'available_stock': 5000,
                      'within_radius': true,
                    },
                    {
                      'id': 'l-2',
                      'vendor_id': 'v-yamini',
                      'category_id': 'cat-red-bricks',
                      'category_name': 'Red Clay Bricks',
                      'title': 'Brickwork Consultation',
                      'listing_type': 'bookable_service',
                      'unit_price': 499,
                      'pricing_unit': 'visit',
                      'within_radius': true,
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

      GoAuthService.instance = GoAuthService(apiClient: client);
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: VendorCatalogScreen(
            initialCategory: const {
              'id': 'cat-bricks',
              'parent_id': 'cat-const',
              'name': 'Bricks',
            },
            selectedAddress: const {
              'id': 'addr-1',
              'label': 'Home',
              'city': 'Hyderabad',
              'latitude': 17.45,
              'longitude': 78.39,
            },
            onOrderPlaced: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Vendors render cleanly on compact 360px mobile; subcategories live under Filter
      expect(find.textContaining('Filter'), findsOneWidget);
      expect(find.text('Yamini Traders'), findsOneWidget);
      expect(find.text('ABC Blocks'), findsOneWidget);
      expect(find.text('Open Store'), findsNWidgets(2));

      // Open Filter sheet -> nested subcategories are available inside Filter
      await tester.tap(find.textContaining('Filter'));
      await tester.pumpAndSettle();
      expect(find.text('Construction Materials'), findsOneWidget);
      expect(find.text('Red Clay Bricks'), findsOneWidget);

      // Tap nested child subcategory -> narrows vendors via backend query
      await tester.tap(find.text('Red Clay Bricks'));
      await tester.pumpAndSettle();

      expect(requestedCategoryIds.last, 'cat-red-bricks');
      expect(find.text('Yamini Traders'), findsOneWidget);
      expect(find.text('ABC Blocks'), findsNothing);

      // Open Store -> VendorListingsScreen carries category context and Add/Book CTAs
      await tester.tap(find.text('Yamini Traders'));
      await tester.pumpAndSettle();

      expect(find.text('Yamini Traders – Red Clay Bricks'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Add'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Book'), findsOneWidget);
    });

    testWidgets(
        'VendorCatalogScreen scopeToInitialCategory locks filters & Clear All strictly within chosen Main Service',
        (tester) async {
      final requestedCategoryIds = <String?>[];
      final storage = InMemoryTokenStorage();
      await storage.saveTokens(
        accessToken: 'cust-token',
        refreshToken: 'cust-refresh',
      );
      final mockHttp = MockClient((request) async {
        if (request.url.path.endsWith('/api/v1/catalog/categories')) {
          return http.Response(
            jsonEncode([
              {'id': 'svc-bricks', 'parent_id': null, 'name': 'Bricks'},
              {
                'id': 'sub-red',
                'parent_id': 'svc-bricks',
                'name': 'Red Clay Bricks',
              },
              {'id': 'svc-plumbing', 'parent_id': null, 'name': 'Plumbing'},
              {
                'id': 'sub-pipe',
                'parent_id': 'svc-plumbing',
                'name': 'Pipe Repair',
              },
            ]),
            200,
          );
        }
        if (request.url.path.endsWith('/api/v1/catalog/vendors')) {
          final catId = request.url.queryParameters['category_id'];
          requestedCategoryIds.add(catId);
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'vendors': [
                  {
                    'vendor_id': 'v-bricks',
                    'business_name': 'Sri Sai Bricks',
                    'city': 'Hyderabad',
                    'matching_listings_count': 2,
                    'services': ['Red Clay Bricks'],
                  },
                ],
                'location_verified': true,
                'category_vendor_counts': {
                  'svc-bricks': 1,
                  'sub-red': 1,
                  'svc-plumbing': 3,
                },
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
          tokenStorage: storage,
          httpClient: mockHttp,
        ),
      );
      await GoAuthService.instance.restoreSession();

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: VendorCatalogScreen(
            initialCategory: const {'id': 'svc-bricks', 'name': 'Bricks'},
            scopeToInitialCategory: true,
            onOrderPlaced: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Sidebar shows Bricks Categories & child subcategories, NOT Plumbing
      expect(find.text('Bricks Categories'), findsOneWidget);
      expect(find.text('Red Clay Bricks'), findsWidgets);
      expect(find.text('Plumbing'), findsNothing);
      expect(find.text('Pipe Repair'), findsNothing);
      expect(find.text('All Services'), findsNothing);

      // Select child Red Clay Bricks then Clear All -> returns to svc-bricks, never null
      await tester.tap(find.text('Red Clay Bricks').first);
      await tester.pumpAndSettle();
      expect(requestedCategoryIds.last, 'sub-red');

      await tester.tap(find.text('Clear All'));
      await tester.pumpAndSettle();
      expect(requestedCategoryIds.last, 'svc-bricks');
      expect(find.text('Bricks'), findsWidgets);
      expect(find.text('Vendor Catalog  ›  Bricks'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

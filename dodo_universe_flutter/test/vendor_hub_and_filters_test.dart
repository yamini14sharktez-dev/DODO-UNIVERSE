import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/screens/provider/vendor_hub_screen.dart';
import 'package:dodo_universe/screens/provider/vendor_listings_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  ApiClient buildMockApi() {
    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/v1/vendor/services/applications')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {
                'id': 'app-1',
                'category_id': 'cat-bricks',
                'status': 'approved'
              },
            ],
          }),
          200,
        );
      }
      if (path.endsWith('/api/v1/vendor/services/available')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {
                'id': 'cat-bricks',
                'name': 'Bricks',
                'category_type': 'container',
                'is_active': true,
                'children': [],
              },
            ],
          }),
          200,
        );
      }
      if (path.endsWith('/api/v1/vendor/listings')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {
                'id': 'l-live',
                'category_id': 'cat-bricks',
                'title': 'Red Clay Bricks Live',
                'listing_type': 'direct_order',
                'unit_price': 12.0,
                'final_price': 12.0,
                'pricing_unit': 'piece',
                'min_order_quantity': 100,
                'approval_status': 'approved',
                'is_active': true,
              },
              {
                'id': 'l-changes',
                'category_id': 'cat-bricks',
                'title': 'Fly Ash Bricks Needs Fix',
                'listing_type': 'direct_order',
                'unit_price': 10.0,
                'final_price': 10.0,
                'pricing_unit': 'piece',
                'min_order_quantity': 200,
                'approval_status': 'changes_requested',
                'review_notes': 'Upload clearer product photos',
                'is_active': false,
              },
              {
                'id': 'l-draft',
                'category_id': 'cat-bricks',
                'title': 'Draft Cement Listing',
                'listing_type': 'direct_order',
                'unit_price': 400.0,
                'final_price': 400.0,
                'pricing_unit': 'bag',
                'min_order_quantity': 10,
                'approval_status': 'draft',
                'is_active': false,
              },
            ],
          }),
          200,
        );
      }
      if (path.endsWith('/api/v1/vendor/listings/update-requests')) {
        return http.Response(jsonEncode({'success': true, 'data': []}), 200);
      }
      if (path.endsWith('/api/v1/vendor/notifications')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {
                'id': 'n-1',
                'title': 'Changes Requested: Fly Ash Bricks Needs Fix',
                'message':
                    'Admin requested changes. Notes: Upload clearer product photos',
                'is_read': false,
              },
            ],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });

    return ApiClient(
      baseUrl: 'http://localhost:8080',
      httpClient: mockHttp,
      tokenStorage: InMemoryTokenStorage(),
    );
  }

  group('Phase 1 Vendor Hub & Listings Filters', () {
    testWidgets(
        'VendorHubScreen renders overview KPIs, notifications, and navigates to Trade Access & My Offerings',
        (tester) async {
      final api = buildMockApi();

      await tester.pumpWidget(
        MaterialApp(
          home: VendorHubScreen(
            globalRegistration: const {
              'business_name': 'Sri Sai Builders',
              'status': 'approved'
            },
            onStatusChanged: () {},
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 Item(s) Need Changes'), findsOneWidget);
      expect(find.text('Approved Categories'), findsOneWidget);
      expect(find.text('Live Items'), findsOneWidget);
      expect(find.text('Changes Requested: Fly Ash Bricks Needs Fix'),
          findsOneWidget);

      // Navigate to Categories tab
      await tester.tap(find.text('Categories'));
      await tester.pumpAndSettle();
      expect(
          find.text('Choose Categories You Want to Sell In'), findsOneWidget);

      // Navigate to My Items tab
      await tester.tap(find.text('My Items'));
      await tester.pumpAndSettle();
      expect(find.text('My Products & Services'), findsOneWidget);

      // Navigate to Orders tab (embedded, no duplicate AppBar)
      await tester.tap(find.text('Orders'));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);

      // Navigate to Earnings tab (embedded, no duplicate AppBar)
      await tester.tap(find.text('Earnings'));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.text('Ready to Withdraw'), findsOneWidget);
    });

    testWidgets(
        'VendorListingsScreen filters by status and displays Admin review_notes',
        (tester) async {
      final api = buildMockApi();

      await tester.pumpWidget(
        MaterialApp(
          home: VendorListingsScreen(apiClient: api),
        ),
      );
      await tester.pumpAndSettle();

      // All 3 visible initially + review_notes banner shown
      expect(find.text('Red Clay Bricks Live'), findsOneWidget);
      expect(find.text('Fly Ash Bricks Needs Fix'), findsOneWidget);
      expect(find.text('Draft Cement Listing'), findsOneWidget);
      expect(find.text('Admin Review Notes: Upload clearer product photos'),
          findsOneWidget);

      // Filter to Live (1)
      await tester.tap(find.text('Live (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Red Clay Bricks Live'), findsOneWidget);
      expect(find.text('Fly Ash Bricks Needs Fix'), findsNothing);
      expect(find.text('Draft Cement Listing'), findsNothing);

      // Filter to Needs Changes (1)
      await tester.tap(find.text('Needs Changes (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Fly Ash Bricks Needs Fix'), findsOneWidget);
      expect(find.text('Red Clay Bricks Live'), findsNothing);

      // Filter to Drafts (1)
      await tester.tap(find.text('Drafts (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Draft Cement Listing'), findsOneWidget);
      expect(find.text('Fly Ash Bricks Needs Fix'), findsNothing);
    });

    testWidgets(
        'VendorHubScreen Overview renders equal-width 2-col mobile, 3-col tablet, and preserved desktop KPI layout without overflow',
        (tester) async {
      final api = buildMockApi();

      // Mobile widths: 360, 375, 400, 430
      for (final width in const [360.0, 375.0, 400.0, 430.0]) {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: VendorHubScreen(
              key: ValueKey('vh-mobile-$width'),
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

        expect(tester.takeException(), isNull);
        final gridFinder = find.byKey(const Key('vendor_hub_kpi_grid'));
        expect(gridFinder, findsOneWidget);
        final grid = tester.widget<GridView>(gridFinder);
        final delegate =
            grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
        expect(delegate.crossAxisCount, 2);
        expect(delegate.mainAxisExtent, inInclusiveRange(76, 82));

        // All 5 KPI cards present
        expect(find.text('Approved Categories'), findsOneWidget);
        expect(find.text('Live Items'), findsOneWidget);
        expect(find.text('Waiting Approval'), findsOneWidget);
        expect(find.text('Needs Changes'), findsOneWidget);
        expect(find.text('Drafts'), findsOneWidget);

        // All 5 mobile bottom nav tabs readable and tappable without overflow
        final navBar = tester
            .widget<BottomNavigationBar>(find.byType(BottomNavigationBar));
        expect(
          navBar.items.map((i) => i.label).toList(),
          equals(['Overview', 'Categories', 'My Items', 'Orders', 'Earnings']),
        );

        // Card 1 and Card 2 are side by side with equal widths; Drafts aligns with column 1
        final card1 = tester.getRect(
          find
              .ancestor(
                of: find.text('Approved Categories'),
                matching: find.byType(InkWell),
              )
              .first,
        );
        final card2 = tester.getRect(
          find
              .ancestor(
                of: find.text('Live Items'),
                matching: find.byType(InkWell),
              )
              .first,
        );
        final card5 = tester.getRect(
          find
              .ancestor(
                of: find.text('Drafts'),
                matching: find.byType(InkWell),
              )
              .first,
        );
        expect((card1.top - card2.top).abs(), lessThan(1));
        expect((card1.width - card2.width).abs(), lessThan(1));
        expect((card1.left - card5.left).abs(), lessThan(1));
        // Grid uses full inner width (width - 28px horizontal padding)
        expect(card2.right, closeTo(width - 14.0, 1.5));
      }

      // Tablet width: 768px -> 3-column equal-width grid
      tester.view.physicalSize = const Size(768, 1024);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        MaterialApp(
          home: VendorHubScreen(
            key: const ValueKey('vh-tablet-768'),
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

      expect(tester.takeException(), isNull);
      final tabletGrid = tester.widget<GridView>(
        find.byKey(const Key('vendor_hub_kpi_grid')),
      );
      final tabletDelegate =
          tabletGrid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(tabletDelegate.crossAxisCount, 3);
      expect(tabletDelegate.mainAxisExtent, inInclusiveRange(76, 84));

      // Desktop widths: 1280px and 1440px -> preserved Wrap layout + NavigationRail
      for (final width in const [1280.0, 1440.0]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          MaterialApp(
            home: VendorHubScreen(
              key: ValueKey('vh-desktop-$width'),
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

        expect(tester.takeException(), isNull);
        expect(find.byType(NavigationRail), findsOneWidget);
        expect(find.byKey(const Key('vendor_hub_kpi_grid')), findsNothing);
        expect(find.text('Approved Categories'), findsOneWidget);
        expect(find.text('Drafts'), findsOneWidget);
      }
    });

    testWidgets(
        'Phase 3: Business Updates respects vendor recipient_role, excludes customer-only alerts, preserves uncertain alerts, and deduplicates strictly by ID/event_id',
        (tester) async {
      final mockHttp = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/vendor/notifications')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': [
                // 1. Explicit vendor recipient_role MUST be preserved even if category conflicts
                {
                  'id': 'n-vendor-override',
                  'category': 'customer',
                  'notification_type': 'order_accepted',
                  'metadata': {'recipient_role': 'vendor', 'order_id': 'o-1'},
                  'title': 'Vendor Role Override Kept',
                  'message': 'Explicit vendor alert',
                  'is_read': false,
                },
                // 2. Customer buyer alert -> excluded
                {
                  'id': 'n-cust-1',
                  'category': 'customer',
                  'notification_type': 'order_rejected',
                  'metadata': {'recipient_role': 'customer', 'order_id': 'o-2'},
                  'title': 'Personal Customer Order Rejected',
                  'message': 'Should not show in Vendor Hub',
                  'is_read': false,
                },
                // 3. Uncertain / unclassified alert -> preserved
                {
                  'id': 'n-uncertain',
                  'notification_type': 'custom_platform_notice',
                  'title': 'Platform Policy Update',
                  'message': 'Uncertain type is preserved',
                  'is_read': true,
                },
                // 4a & 4b. Two separate updates on SAME order & SAME type, different IDs -> BOTH kept
                {
                  'id': 'n-ord-update-1',
                  'category': 'vendor',
                  'notification_type': 'incoming_order',
                  'metadata': {'order_id': 'o-99'},
                  'title': 'Order #99 Update A',
                  'message': 'First update on order 99',
                  'is_read': false,
                },
                {
                  'id': 'n-ord-update-2',
                  'category': 'vendor',
                  'notification_type': 'incoming_order',
                  'metadata': {'order_id': 'o-99'},
                  'title': 'Order #99 Update B',
                  'message': 'Second update on order 99',
                  'is_read': false,
                },
                // 5a & 5b. Duplicate event_id -> deduplicated to 1
                {
                  'id': 'n-evt-dup-1',
                  'category': 'vendor',
                  'notification_type': 'listing_approved',
                  'metadata': {'event_id': 'evt-unique-77'},
                  'title': 'Listing Approved Once',
                  'message': 'First copy',
                  'is_read': false,
                },
                {
                  'id': 'n-evt-dup-2',
                  'category': 'vendor',
                  'notification_type': 'listing_approved',
                  'metadata': {'event_id': 'evt-unique-77'},
                  'title': 'Listing Approved Duplicate',
                  'message': 'Second copy with same event_id',
                  'is_read': false,
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true, 'data': []}), 200);
      });

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        httpClient: mockHttp,
        tokenStorage: InMemoryTokenStorage(),
      );

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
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

      expect(find.text('Business Updates'), findsOneWidget);
      expect(find.text('Vendor Role Override Kept'), findsOneWidget);
      expect(find.text('Personal Customer Order Rejected'), findsNothing);
      expect(find.text('Platform Policy Update'), findsOneWidget);
      expect(find.text('Order #99 Update A'), findsOneWidget);
      expect(find.text('Order #99 Update B'), findsOneWidget);
      expect(find.text('Listing Approved Duplicate'), findsNothing);
    });

    testWidgets(
        'Phase 3: My Items empty state hides empty status filter tabs and shows single Add First Item button',
        (tester) async {
      final mockHttp = MockClient((request) async {
        return http.Response(jsonEncode({'success': true, 'data': []}), 200);
      });
      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        httpClient: mockHttp,
        tokenStorage: InMemoryTokenStorage(),
      );

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VendorListingsScreen(isEmbedded: true, apiClient: api),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('My Products & Services'), findsOneWidget);
      expect(find.text('No products or services yet'), findsOneWidget);
      expect(find.text('Add First Item'), findsOneWidget);
      // Duplicate header Add Item button & empty filter pills must be hidden when 0 items
      expect(find.text('Add Item'), findsNothing);
      expect(find.text('All (0)'), findsNothing);
      expect(find.text('Live (0)'), findsNothing);
      expect(find.text('Waiting Approval (0)'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Approved vendor can view and update Store Location & Service Radius from VendorHub Overview',
        (tester) async {
      Map<String, dynamic>? sentPayload;
      bool statusCallbackFired = false;

      final mockHttp = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/api/v1/vendor/business-location') &&
            request.method == 'PUT') {
          sentPayload = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'business_name': 'Apex Bricks',
                'status': 'approved',
                'business_address': sentPayload!['business_address'],
                'operating_locations': sentPayload!['operating_locations'],
              },
            }),
            200,
          );
        }
        if (path.endsWith('/api/v1/vendor/services/applications')) {
          return http.Response(jsonEncode({'success': true, 'data': []}), 200);
        }
        if (path.endsWith('/api/v1/vendor/listings')) {
          return http.Response(jsonEncode({'success': true, 'data': []}), 200);
        }
        if (path.endsWith('/api/v1/vendor/notifications')) {
          return http.Response(jsonEncode({'success': true, 'data': []}), 200);
        }
        return http.Response(jsonEncode({'success': true, 'data': []}), 200);
      });

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        httpClient: mockHttp,
        tokenStorage: InMemoryTokenStorage(),
      );

      tester.view.physicalSize = const Size(400, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: VendorHubScreen(
            globalRegistration: const {
              'business_name': 'Apex Bricks',
              'status': 'approved',
              'business_address': {
                'shop_building': 'Plot 12',
                'street': 'Old Timber Yard',
                'city': 'Hyderabad',
                'state': 'Telangana',
                'pin_code': '500032',
                'latitude': 17.4401,
                'longitude': 78.3489,
                'coverage_radius_km': 10.0,
              },
              'operating_locations': ['Hyderabad'],
            },
            onStatusChanged: () => statusCallbackFired = true,
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Store Location & Service Radius'), findsOneWidget);
      expect(find.text('Serving 10.0 km'), findsOneWidget);
      expect(find.textContaining('Old Timber Yard'), findsOneWidget);

      await tester.ensureVisible(find.text('Update Location'));
      await tester.tap(find.text('Update Location'));
      await tester.pumpAndSettle();

      expect(find.text('Update Store Location & Radius'), findsOneWidget);
      await tester
          .ensureVisible(find.widgetWithText(TextField, 'Old Timber Yard'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Old Timber Yard'),
        'KPHB Colony Phase 3',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Hyderabad'),
        'Kukatpally',
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Save Location'));
      await tester.tap(find.text('Save Location'));
      await tester.pumpAndSettle();

      expect(sentPayload, isNotNull);
      expect(
        sentPayload!['business_address']['street'],
        'KPHB Colony Phase 3',
      );
      expect(sentPayload!['operating_locations'], ['Kukatpally']);
      expect(statusCallbackFired, isTrue);
      expect(find.textContaining('KPHB Colony Phase 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'VendorListingsScreen supports quick Stock update and Stock/Max Order in Edit dialog preserving transport fee',
        (tester) async {
      final List<Map<String, dynamic>> putBodies = [];
      final List<Map<String, dynamic>> stockAdjustBodies = [];
      double currentStock = 1000;

      final mockHttp = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/api/v1/vendor/services/applications')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': [
                {
                  'id': 'app-1',
                  'category_id': 'cat-bricks',
                  'status': 'approved'
                }
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/api/v1/vendor/services/available')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': [
                {
                  'id': 'cat-bricks',
                  'name': 'Bricks',
                  'category_type': 'container',
                  'is_active': true,
                  'children': [],
                }
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/api/v1/vendor/listings') &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': [
                {
                  'id': 'l-live',
                  'category_id': 'cat-bricks',
                  'title': 'Red Clay Bricks Live',
                  'listing_type': 'direct_order',
                  'unit_price': 12.0,
                  'final_price': 12.0,
                  'pricing_unit': 'piece',
                  'min_order_quantity': 100,
                  'max_order_quantity': 2000,
                  'available_stock': currentStock,
                  'has_transportation': true,
                  'transportation_fee': 450.0,
                  'approval_status': 'approved',
                  'is_active': true,
                }
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/api/v1/vendor/listings/l-live/stock-adjust') &&
            request.method == 'POST') {
          final decoded = jsonDecode(request.body) as Map<String, dynamic>;
          stockAdjustBodies.add(decoded);
          if (decoded['available_stock'] != null) {
            currentStock = (decoded['available_stock'] as num).toDouble();
          }
          return http.Response(
              jsonEncode({
                'success': true,
                'data': {'id': 'l-live', 'available_stock': currentStock}
              }),
              200);
        }
        if (path.endsWith('/api/v1/vendor/listings/l-live') &&
            request.method == 'PUT') {
          final decoded = jsonDecode(request.body) as Map<String, dynamic>;
          putBodies.add(decoded);
          if (decoded['available_stock'] != null) {
            currentStock = (decoded['available_stock'] as num).toDouble();
          }
          return http.Response(
              jsonEncode({
                'success': true,
                'data': {'id': 'l-live'}
              }),
              200);
        }
        if (path.endsWith('/api/v1/vendor/listings/update-requests') ||
            path.endsWith('/api/v1/vendor/categories')) {
          return http.Response(jsonEncode({'success': true, 'data': []}), 200);
        }
        return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
      });

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        httpClient: mockHttp,
        tokenStorage: InMemoryTokenStorage(),
      );

      tester.view.physicalSize = const Size(360, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: VendorListingsScreen(apiClient: api),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Red Clay Bricks Live'), findsOneWidget);
      expect(find.text('Stock'), findsOneWidget);
      expect(find.text('Add Item'), findsOneWidget);
      expect(find.text('Add Listing'), findsNothing);

      // 1. Open quick Stock popup
      await tester.ensureVisible(find.text('Stock'));
      await tester.tap(find.text('Stock'));
      await tester.pumpAndSettle();
      expect(find.text('Manage Stock: Red Clay Bricks Live'), findsOneWidget);
      expect(find.text('Available: 1000 piece'), findsOneWidget);
      expect(find.text('Reserved in Orders: 0 piece'), findsOneWidget);

      await tester.tap(find.text('Set Exact'));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextField, 'New Available Stock (piece)'),
          '3500');
      await tester.ensureVisible(find.text('Save Inventory'));
      await tester.tap(find.text('Save Inventory'));
      await tester.pumpAndSettle();

      expect(stockAdjustBodies.length, 1);
      expect(stockAdjustBodies.first['mode'], 'set_available');
      expect(stockAdjustBodies.first['available_stock'], 3500.0);

      // 2. Open Edit dialog on narrow 360px viewport and verify Stock & Max Order fields
      await tester.ensureVisible(find.text('Edit'));
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit: Red Clay Bricks Live'), findsOneWidget);
      expect(find.text('Available Stock'), findsOneWidget);
      expect(find.text('Max Order (Optional)'), findsOneWidget);

      await tester.enterText(
          find.widgetWithText(TextField, 'Available Stock'), '4200');
      await tester.ensureVisible(find.text('Save Changes'));
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();

      expect(putBodies.length, 1);
      expect(putBodies.first['available_stock'], 4200.0);
      expect(putBodies.first['max_order_quantity'], 2000.0);
      expect(putBodies.first['has_transportation'], isTrue);
      expect(putBodies.first['transportation_fee'], 450.0);
      expect(tester.takeException(), isNull);
    });
  });
}

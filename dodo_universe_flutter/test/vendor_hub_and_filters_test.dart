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

      expect(find.text('1 Listing(s) Need Your Attention'), findsOneWidget);
      expect(find.text('Approved Trades'), findsOneWidget);
      expect(find.text('Live Offerings'), findsOneWidget);
      expect(find.text('Changes Requested: Fly Ash Bricks Needs Fix'),
          findsOneWidget);

      // Navigate to Trade Access tab
      await tester.tap(find.text('Trade Access'));
      await tester.pumpAndSettle();
      expect(find.text('Select Main Services to Offer:'), findsOneWidget);

      // Navigate to My Offerings tab
      await tester.tap(find.text('My Offerings'));
      await tester.pumpAndSettle();
      expect(find.text('Manage Products & Pricing'), findsOneWidget);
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

      // Filter to Needs Action (1)
      await tester.tap(find.text('Needs Action (1)'));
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
        expect(find.text('Approved Trades'), findsOneWidget);
        expect(find.text('Live Offerings'), findsOneWidget);
        expect(find.text('Pending Review'), findsOneWidget);
        expect(find.text('Needs Action'), findsOneWidget);
        expect(find.text('Drafts'), findsOneWidget);

        // Card 1 and Card 2 are side by side with equal widths; Drafts aligns with column 1
        final card1 = tester.getRect(
          find
              .ancestor(
                of: find.text('Approved Trades'),
                matching: find.byType(InkWell),
              )
              .first,
        );
        final card2 = tester.getRect(
          find
              .ancestor(
                of: find.text('Live Offerings'),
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
        expect(find.text('Approved Trades'), findsOneWidget);
        expect(find.text('Drafts'), findsOneWidget);
      }
    });
  });
}

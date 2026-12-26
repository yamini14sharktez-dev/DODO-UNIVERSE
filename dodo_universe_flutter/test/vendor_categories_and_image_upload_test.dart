import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/screens/catalog/vendor_listings_screen.dart'
    as customer_catalog;
import 'package:dodo_universe/screens/provider/create_listing_screen.dart';
import 'package:dodo_universe/screens/provider/vendor_listings_screen.dart'
    as vendor_portal;
import 'package:dodo_universe/screens/provider/widgets/vendor_category_manager_dialog.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  final bricksService = <String, dynamic>{
    'id': 'svc-bricks',
    'name': 'Bricks',
    'category_type': 'container',
    'is_active': true,
    'children': [
      {
        'id': 'cat-clay',
        'name': 'Clay Bricks',
        'category_type': 'direct_order',
        'permitted_listing_types': ['direct_order'],
        'is_active': true,
        'children': [],
      },
    ],
  };

  ApiClient buildVendorMockClient({
    List<Map<String, dynamic>>? initialCategories,
    List<Map<String, dynamic>>? initialListings,
  }) {
    final cats = List<Map<String, dynamic>>.from(initialCategories ??
        [
          {
            'id': 'vc-red',
            'vendor_id': 'v-1',
            'main_service_id': 'svc-bricks',
            'name': 'Red Bricks',
            'sort_order': 0,
            'is_active': true,
          },
          {
            'id': 'vc-std',
            'vendor_id': 'v-1',
            'main_service_id': 'svc-bricks',
            'parent_id': 'vc-red',
            'name': 'Standard Bricks',
            'sort_order': 0,
            'is_active': true,
          },
        ]);

    final listings = List<Map<String, dynamic>>.from(initialListings ??
        [
          {
            'id': 'l-1',
            'vendor_id': 'v-1',
            'category_id': 'cat-clay',
            'category_name': 'Clay Bricks',
            'vendor_category_id': 'vc-std',
            'vendor_category_name': 'Standard Bricks',
            'vendor_category_path': 'Red Bricks › Standard Bricks',
            'title': 'Kiln Fired Clay Brick',
            'listing_type': 'direct_order',
            'unit_price': 12.0,
            'final_price': 12.0,
            'pricing_unit': 'piece',
            'min_order_quantity': 100,
            'available_stock': 5000,
            'approval_status': 'approved',
            'is_active': true,
          },
        ]);

    http.Response jsonOk(dynamic data) => http.Response.bytes(
          utf8.encode(jsonEncode({'success': true, 'data': data})),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );

    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/v1/vendor/services/applications')) {
        return jsonOk([
          {
            'id': 'app-1',
            'category_id': 'svc-bricks',
            'status': 'approved',
          },
        ]);
      }
      if (path.endsWith('/api/v1/vendor/services/available')) {
        return jsonOk([bricksService]);
      }
      if (path.endsWith('/api/v1/vendor/listings')) {
        return jsonOk(listings);
      }
      if (path.endsWith('/api/v1/vendor/listings/update-requests')) {
        return jsonOk([]);
      }
      if (path.contains('/permitted-components')) {
        return jsonOk({'items': []});
      }
      if (path.endsWith('/api/v1/vendor/categories')) {
        if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final created = {
            'id': 'vc-new-${cats.length + 1}',
            'vendor_id': 'v-1',
            'main_service_id': body['main_service_id'],
            if (body['parent_id'] != null) 'parent_id': body['parent_id'],
            'name': body['name'],
            'sort_order': cats.length,
            'is_active': true,
          };
          cats.add(created);
          return jsonOk(created);
        }
        return jsonOk(cats);
      }
      if (path.contains('/api/v1/vendor/categories/') &&
          request.method == 'PUT') {
        final id = path.split('/').last;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        for (final c in cats) {
          if (c['id'] == id) {
            if (body['name'] != null) c['name'] = body['name'];
            if (body['is_active'] != null) c['is_active'] = body['is_active'];
            return jsonOk(c);
          }
        }
      }
      return jsonOk({});
    });

    return ApiClient(
      baseUrl: 'http://localhost:8080',
      httpClient: mockHttp,
      tokenStorage: InMemoryTokenStorage(),
    );
  }

  ApiClient buildCustomerCatalogClient({
    required bool withVendorCategories,
  }) {
    final mockHttp = MockClient((request) async {
      if (request.url.path == '/api/v1/catalog/vendors/v-1/listings') {
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'success': true,
            'data': {
              'vendor': {
                'vendor_id': 'v-1',
                'business_name': 'Yamini Traders',
                'city': 'Hyderabad',
                'within_radius': true,
                'coverage_radius_km': 25,
              },
              'location_verified': true,
              'categories': [
                {'id': 'cat-clay', 'name': 'Clay Bricks'},
              ],
              'vendor_categories': withVendorCategories
                  ? [
                      {
                        'id': 'vc-red',
                        'vendor_id': 'v-1',
                        'main_service_id': 'svc-bricks',
                        'name': 'Red Bricks',
                        'sort_order': 0,
                        'listing_count': 1,
                      },
                      {
                        'id': 'vc-std',
                        'vendor_id': 'v-1',
                        'main_service_id': 'svc-bricks',
                        'parent_id': 'vc-red',
                        'name': 'Standard Bricks',
                        'sort_order': 0,
                        'listing_count': 1,
                      },
                    ]
                  : [],
              'listings': [
                {
                  'id': 'l-1',
                  'vendor_id': 'v-1',
                  'vendor_name': 'Yamini Traders',
                  'category_id': 'cat-clay',
                  'category_name': 'Clay Bricks',
                  if (withVendorCategories) 'vendor_category_id': 'vc-std',
                  if (withVendorCategories)
                    'vendor_category_name': 'Standard Bricks',
                  if (withVendorCategories)
                    'vendor_category_path': 'Red Bricks › Standard Bricks',
                  'title': 'Kiln Fired Unit',
                  'listing_type': 'direct_order',
                  'final_price': 12.0,
                  'pricing_unit': 'piece',
                  'min_order_quantity': 100,
                  'available_stock': 5000,
                },
                {
                  'id': 'l-2',
                  'vendor_id': 'v-1',
                  'vendor_name': 'Yamini Traders',
                  'category_id': 'cat-clay',
                  'category_name': 'Clay Bricks',
                  'title': 'Loose Wire Cut Brick',
                  'listing_type': 'direct_order',
                  'final_price': 9.0,
                  'pricing_unit': 'piece',
                  'min_order_quantity': 50,
                  'available_stock': 5000,
                },
              ],
            },
          })),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response.bytes(
        utf8.encode(jsonEncode({'success': true, 'data': {}})),
        200,
        headers: const {'content-type': 'application/json; charset=utf-8'},
      );
    });

    return ApiClient(
      baseUrl: 'http://localhost:8080',
      httpClient: mockHttp,
      tokenStorage: InMemoryTokenStorage(),
    );
  }

  testWidgets(
      'CreateListingScreen uses Gallery/Camera uploader (no URL input) and shows My Catalogue Group selector',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = buildVendorMockClient();
    await tester.pumpWidget(
      MaterialApp(
        home: CreateListingScreen(
          approvedMainServices: [bricksService],
          lockedMainService: bricksService,
          apiClient: api,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Choose from Gallery'), findsOneWidget);
    expect(find.text('Take Photo'), findsOneWidget);
    expect(find.text('Add Image URL'), findsNothing);
    expect(find.text('Store Folder (Optional)'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'VendorCategoryManagerDialog renders nested tree, adds group, and blocks parent delete cleanly',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = buildVendorMockClient();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VendorCategoryManagerDialog(
            apiClient: api,
            approvedMainServices: [bricksService],
            lockedMainService: bricksService,
            listings: const [],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Red Bricks'), findsOneWidget);
    expect(find.text('Standard Bricks'), findsOneWidget);

    // Attempting to delete Red Bricks (which has child Standard Bricks) shows protection alert
    await tester.tap(find.byTooltip('Delete Folder').first);
    await tester.pumpAndSettle();
    expect(find.text('Cannot Delete Parent Folder'), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();

    // Create a new Folder
    await tester.tap(find.text('New Folder'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Folder Name *'),
      'Fly Ash Bricks',
    );
    await tester.tap(find.text('Create Folder'));
    await tester.pumpAndSettle();

    expect(find.text('Fly Ash Bricks'), findsOneWidget);
  });

  testWidgets(
      'Provider VendorListingsScreen displays My Categories button and group badge',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = buildVendorMockClient();
    await tester.pumpWidget(
      MaterialApp(
        home: vendor_portal.VendorListingsScreen(
          service: bricksService,
          apiClient: api,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('My Folders'), findsOneWidget);
    expect(find.text('Red Bricks › Standard Bricks'), findsAtLeastNWidgets(1));
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    expect(find.text('Assign Group'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Customer VendorListingsScreen renders nested vendor category navigation and subgroup search',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = buildCustomerCatalogClient(withVendorCategories: true);
    await tester.pumpWidget(
      MaterialApp(
        home: customer_catalog.VendorListingsScreen(
          vendorId: 'v-1',
          apiClient: api,
          onOrderPlaced: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Browse Seller Categories'), findsOneWidget);
    expect(find.text('Red Bricks (1)'), findsOneWidget);
    expect(find.text('Other Offerings'), findsOneWidget);
    expect(find.text('Red Bricks › Standard Bricks'), findsOneWidget);

    // Drill into Red Bricks -> shows Standard Bricks child chip and excludes Loose Wire Cut Brick
    await tester.tap(find.text('Red Bricks (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Standard Bricks (1)'), findsOneWidget);
    expect(find.text('Kiln Fired Unit'), findsOneWidget);
    expect(find.text('Loose Wire Cut Brick'), findsNothing);

    // Open Filter and clear back to All Offerings, then search by vendor subgroup name "Standard"
    await tester.tap(find.textContaining('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All Offerings (2)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Standard');
    await tester.pumpAndSettle();
    expect(find.text('Kiln Fired Unit'), findsOneWidget);
    expect(find.text('Loose Wire Cut Brick'), findsNothing);
  });

  testWidgets(
      'Customer VendorListingsScreen preserves direct display when vendor has no custom groups',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = buildCustomerCatalogClient(withVendorCategories: false);
    await tester.pumpWidget(
      MaterialApp(
        home: customer_catalog.VendorListingsScreen(
          vendorId: 'v-1',
          apiClient: api,
          onOrderPlaced: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Browse Seller Categories'), findsNothing);
    expect(find.text('Kiln Fired Unit'), findsOneWidget);
    expect(find.text('Loose Wire Cut Brick'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'VendorCategoryManagerDialog warns on parent archive, filters Archived, restores, and triggers Add Listing',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final api = buildVendorMockClient();
    VendorCategoryOption? addListingTarget;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VendorCategoryManagerDialog(
            apiClient: api,
            approvedMainServices: [bricksService],
            lockedMainService: bricksService,
            listings: const [
              {'id': 'l-1', 'vendor_category_id': 'vc-std'},
            ],
            onAddListingInCategory: (cat) => addListingTarget = cat,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Archive parent Red Bricks -> must show parent archive warning with child + listing counts
    await tester.tap(find.byTooltip('Archive Folder').first);
    await tester.pumpAndSettle();
    expect(find.text('Archive "Red Bricks"?'), findsOneWidget);
    expect(find.textContaining('1 sub-folder'), findsOneWidget);
    expect(find.textContaining('1 item'), findsOneWidget);
    expect(
      find.textContaining('No folders, items, or past orders will be deleted'),
      findsOneWidget,
    );

    await tester.tap(find.text('Archive Folder'));
    await tester.pumpAndSettle();

    // Switch to Archived filter -> Red Bricks appears with Restore button
    await tester.tap(find.text('Archived (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Red Bricks'), findsOneWidget);
    expect(find.text('Restore'), findsOneWidget);

    // Restore Red Bricks -> returns to Active
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Active (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Red Bricks'), findsOneWidget);

    // Tap Add Item on a folder node -> fires callback with that folder
    await tester.tap(find.text('Add Item').first);
    await tester.pumpAndSettle();
    expect(addListingTarget?.id, 'vc-red');
  });

  testWidgets(
      'CreateListingScreen preselects deeply nested initialVendorCategoryId and rejects mismatched lockedMainService',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final cementService = <String, dynamic>{
      'id': 'svc-cement',
      'name': 'Cement',
      'category_type': 'direct_order',
      'permitted_listing_types': ['direct_order'],
      'is_active': true,
      'children': [],
    };

    final api = buildVendorMockClient(
      initialCategories: [
        {
          'id': 'vc-red',
          'vendor_id': 'v-1',
          'main_service_id': 'svc-bricks',
          'name': 'Red Bricks',
          'sort_order': 0,
          'is_active': true,
        },
        {
          'id': 'vc-std',
          'vendor_id': 'v-1',
          'main_service_id': 'svc-bricks',
          'parent_id': 'vc-red',
          'name': 'Standard Bricks',
          'sort_order': 0,
          'is_active': true,
        },
        {
          'id': 'vc-deep',
          'vendor_id': 'v-1',
          'main_service_id': 'svc-bricks',
          'parent_id': 'vc-std',
          'name': 'Grade A 9-inch',
          'sort_order': 0,
          'is_active': true,
        },
      ],
    );

    // 1. Unlocked Main Service with deeply nested Bricks category auto-selects Bricks & deep category
    await tester.pumpWidget(
      MaterialApp(
        home: CreateListingScreen(
          approvedMainServices: [cementService, bricksService],
          initialVendorCategoryId: 'vc-deep',
          apiClient: api,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Store Folder (Optional)'), findsNothing);
    expect(find.text('Bricks'), findsWidgets);
    expect(find.text('Clay Bricks'), findsWidgets);

    // 2. Locked to Cement with Bricks initialVendorCategoryId keeps Cement selected
    await tester.pumpWidget(
      MaterialApp(
        home: CreateListingScreen(
          key: const ValueKey('locked-cement'),
          approvedMainServices: [cementService, bricksService],
          lockedMainService: cementService,
          initialVendorCategoryId: 'vc-deep',
          apiClient: api,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Cement'), findsWidgets);
    expect(find.text('Bricks'), findsNothing);
  });
}

import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/cart/cart_service.dart';
import 'package:dodo_universe/core/sync/data_sync_service.dart';
import 'package:dodo_universe/screens/cart/multi_vendor_cart_screen.dart';
import 'package:dodo_universe/screens/catalog/product_order_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CartService.instance.clearCart();
    DataSyncService.instance.invalidate(const [SyncTopic.addresses]);
  });

  ApiClient buildMockApi({
    bool failRevalidate = false,
    List<Map<String, dynamic>>? revalidateIssues,
  }) {
    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/v1/auth/me') {
        return http.Response(
          jsonEncode({
            'id': '11111111-1111-4111-8111-111111111111',
            'full_name': 'Ravi Kumar',
            'phone': '+919900112233',
            'is_registration_complete': true,
          }),
          200,
        );
      }
      if (path.endsWith('/components') && request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {'components': []}
          }),
          200,
        );
      }
      if (path == '/api/v1/orders/quote' || path == '/api/v1/cart/quote') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'base_material_price': 2000.0,
              'component_costs': {},
              'surcharges': {},
              'platform_fee': 100.0,
              'tax_amount': 100.0,
              'grand_total': 2200.0,
            }
          }),
          200,
        );
      }
      if (path == '/api/v1/catalog/alternative-vendors') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'full_fulfillment_vendors': [
                {
                  'listing': {
                    'id': 'lst-alt-1',
                    'vendor_id': 'vnd-2',
                    'title': 'Premium Burnt Clay Bricks',
                    'unit_price': 10.0,
                    'pricing_unit': 'piece',
                    'min_order_quantity': 100,
                    'available_stock': 5000,
                    'stock_tracking_mode': 'tracked',
                    'distance_km': 4.2,
                  },
                  'vendor_business_name': 'Surya Brick Kiln',
                  'exact_product_match': true,
                  'can_fulfill_full_order': true,
                  'available_qty': 5000,
                  'unit_price': 10.0,
                  'estimated_grand_total': 12500.0,
                  'components': [],
                }
              ],
              'partial_stock_vendors': [],
            }
          }),
          200,
        );
      }
      if (path == '/api/v1/cart/revalidate' ||
          path == '/api/v1/orders/revalidate') {
        if (failRevalidate) {
          return http.Response(
            jsonEncode({
              'success': false,
              'error': {'code': 'UNAVAILABLE', 'message': 'Backend timeout'}
            }),
            503,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'is_valid': revalidateIssues == null || revalidateIssues.isEmpty,
              'issues': revalidateIssues ?? [],
              'quotes': [
                {'base_material_price': 2000.0, 'grand_total': 2200.0}
              ],
            }
          }),
          200,
        );
      }
      if (path == '/api/v1/customer/addresses') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'addresses': [
                {
                  'id': 'addr-1',
                  'label': 'Site',
                  'full_address': 'Plot 12, Hyderabad',
                  'is_default': true,
                }
              ]
            }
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

  group('Phase 5 – Stock Validation & Alternative Vendor UI', () {
    testWidgets(
        'Tracked listing with 0 stock disables ordering and shows Out of Stock',
        (tester) async {
      final api = buildMockApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductOrderSheet(
              apiClient: api,
              listing: const {
                'id': 'lst-zero',
                'vendor_id': 'vnd-1',
                'vendor_name': 'Alpha Bricks',
                'title': 'Red Clay Bricks',
                'unit_price': 10,
                'pricing_unit': 'piece',
                'min_order_quantity': 100,
                'available_stock': 0,
                'stock_tracking_mode': 'tracked',
              },
              onOrderPlaced: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Out of Stock'), findsOneWidget);
      expect(find.text('Find Alternative Vendors with Stock'), findsOneWidget);
      final addBtn = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Add to Cart'),
      );
      expect(addBtn.onPressed, isNull);
    });

    testWidgets(
        'Tracked listing with NULL stock blocks ordering (never treated as unlimited)',
        (tester) async {
      final api = buildMockApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductOrderSheet(
              apiClient: api,
              listing: const {
                'id': 'lst-null',
                'vendor_id': 'vnd-1',
                'vendor_name': 'Beta Bricks',
                'title': 'Fly Ash Bricks',
                'unit_price': 12,
                'pricing_unit': 'piece',
                'min_order_quantity': 100,
                'available_stock': null,
                'stock_tracking_mode': 'tracked',
              },
              onOrderPlaced: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Stock Not Updated'), findsOneWidget);
      final addBtn = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Add to Cart'),
      );
      expect(addBtn.onPressed, isNull);
    });

    testWidgets(
        'Custom quantity exceeding stock shows explicit message & alt vendor CTA',
        (tester) async {
      final api = buildMockApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductOrderSheet(
              apiClient: api,
              listing: const {
                'id': 'lst-10',
                'vendor_id': 'vnd-1',
                'vendor_name': 'Gamma Bricks',
                'title': 'AAC Blocks',
                'unit_price': 50,
                'pricing_unit': 'piece',
                'min_order_quantity': 1,
                'available_stock': 10,
                'stock_tracking_mode': 'tracked',
              },
              onOrderPlaced: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      if (find.text('Custom').evaluate().isNotEmpty) {
        await tester.ensureVisible(find.text('Custom'));
        await tester.tap(find.text('Custom'));
        await tester.pumpAndSettle();
      }

      await tester.enterText(find.byType(TextField).last, '12');
      await tester.pumpAndSettle();

      expect(
        find.text('Only 10 piece are available. Please reduce your quantity.'),
        findsOneWidget,
      );
      expect(find.text('Find Alternative Vendors with Stock'), findsOneWidget);

      await tester
          .ensureVisible(find.text('Find Alternative Vendors with Stock'));
      await tester.tap(find.text('Find Alternative Vendors with Stock'));
      await tester.pumpAndSettle();

      expect(find.text('Alternative Eligible Vendors'), findsOneWidget);
      expect(find.text('Surya Brick Kiln'), findsOneWidget);
      expect(find.text('Switch to This Vendor'), findsOneWidget);
    });

    testWidgets('Unlimited listing allows ordering without stock count',
        (tester) async {
      final api = buildMockApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductOrderSheet(
              apiClient: api,
              listing: const {
                'id': 'lst-unlim',
                'vendor_id': 'vnd-1',
                'vendor_name': 'Custom Masonry',
                'title': 'Made to Order Bricks',
                'unit_price': 15,
                'pricing_unit': 'piece',
                'min_order_quantity': 100,
                'available_stock': null,
                'stock_tracking_mode': 'unlimited',
              },
              onOrderPlaced: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Available (Made to Order)'), findsOneWidget);
      final addBtn = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Add to Cart'),
      );
      expect(addBtn.onPressed, isNotNull);
    });

    testWidgets('MultiVendorCartScreen blocks checkout when revalidation fails',
        (tester) async {
      CartService.instance.addItem(
        CartItem(
          id: 'c1',
          listingId: 'lst-1',
          listingTitle: 'Bricks',
          vendorId: 'vnd-1',
          vendorName: 'Alpha Bricks',
          quantity: 100,
          unitPrice: 10,
          moq: 100,
          availableStock: 200,
          pricingUnit: 'piece',
          selectedComponentIds: const {},
          selectedComponents: const [],
          customerInputs: const {},
        ),
      );

      final api = buildMockApi(failRevalidate: true);
      await api.tokenStorage.saveTokens(
        accessToken: 'tok-1',
        refreshToken: 'ref-1',
      );
      GoAuthService.instance = GoAuthService(apiClient: api);
      await GoAuthService.instance.restoreSession();

      await tester.pumpWidget(
        MaterialApp(
          home: MultiVendorCartScreen(apiClient: api),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Unable to verify cart stock'), findsWidgets);
      expect(find.text('Resolve Issues'), findsOneWidget);
    });
  });
}

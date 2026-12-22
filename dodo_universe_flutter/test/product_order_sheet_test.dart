import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/cart/cart_service.dart';
import 'package:dodo_universe/screens/cart/multi_vendor_cart_screen.dart';
import 'package:dodo_universe/screens/catalog/product_order_sheet.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  ApiClient buildMockOrderApi({
    void Function(Map<String, dynamic> quoteReq)? onQuote,
  }) {
    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/components') && request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'components': [
                {
                  'id': 'vlc-trans',
                  'component_id': 'c-trans',
                  'offering_mode': 'OPTIONAL_ADDON',
                  'is_mandatory': false,
                  'pricing_config': {'base_fee': 200.0, 'per_km_rate': 20.0},
                  'service_radius_km': 30.0,
                  'component': {
                    'id': 'c-trans',
                    'component_key': 'transport',
                    'display_name': 'Transport',
                    'pricing_type': 'distance_matrix',
                  },
                  'requirement_fields': [
                    {
                      'field_key': 'road_width',
                      'field_label': 'Road Width (ft)',
                      'field_type': 'text',
                      'is_required': true,
                      'applies_to': 'WHEN_VENDOR_PROVIDES',
                    },
                  ],
                },
                {
                  'id': 'vlc-unload',
                  'component_id': 'c-unload',
                  'offering_mode': 'OPTIONAL_ADDON',
                  'is_mandatory': false,
                  'pricing_config': {'base_fee': 0.0, 'unit_rate': 1.0},
                  'component': {
                    'id': 'c-unload',
                    'component_key': 'unloading',
                    'display_name': 'Unloading',
                    'pricing_type': 'unit_multiplier',
                  },
                  'requirement_fields': [
                    {
                      'field_key': 'floor_number',
                      'field_label': 'Delivery Floor',
                      'field_type': 'text',
                      'is_required': true,
                      'applies_to': 'WHEN_VENDOR_PROVIDES',
                    },
                  ],
                },
              ],
            },
          }),
          200,
        );
      }

      if (path.endsWith('/api/v1/cart/quote') && request.method == 'POST') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        onQuote?.call(body);
        final qty = (body['quantity'] as num?)?.toDouble() ?? 500.0;
        final dist = (body['delivery_distance_km'] as num?)?.toDouble() ?? 10.0;
        final sel =
            (body['selected_component_ids'] as List? ?? []).cast<String>();

        final base = qty * 10.0;
        double extras = 0.0;
        final compCosts = <String, double>{};
        if (sel.contains('c-trans')) {
          final c = 200.0 + dist * 20.0;
          compCosts['transport'] = c;
          extras += c;
        }
        if (sel.contains('c-unload')) {
          final c = qty * 1.0;
          compCosts['unloading'] = c;
          extras += c;
        }
        final sub = base + extras;
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'base_material_price': base,
              'component_costs': compCosts,
              'surcharges': {},
              'sub_total': sub,
              'platform_fee': 0.0,
              'tax_amount': 0.0,
              'grand_total': sub,
              'total_amount': sub,
            },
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

  testWidgets(
      'Customer 2-step ProductOrderSheet: Lot presets in Step 1 -> ON/OFF toggles & conditional fields in Step 2 on mobile & desktop',
      (tester) async {
    Map<String, dynamic>? lastQuoteReq;
    final api = buildMockOrderApi(onQuote: (r) => lastQuoteReq = r);

    final listing = <String, dynamic>{
      'id': 'list-bricks-1',
      'title': 'Red Clay Bricks',
      'vendor_id': 'v-1',
      'vendor_name': 'Sri Sai Bricks',
      'unit_price': 10.0,
      'final_price': 10.0,
      'min_order_quantity': 500,
      'available_stock': 10000,
      'pricing_unit': 'piece',
      'service_rules': {
        'quantity_presets': [500, 1000, 2000],
      },
    };

    Future<void> pumpAtSize(Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductOrderSheet(
              key: ValueKey(size),
              listing: listing,
              onOrderPlaced: () {},
              apiClient: api,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    // Check mobile 400px 2-step flow
    await pumpAtSize(const Size(400, 820));

    // Step 1 shows Lot presets + Custom button (service components hidden until Step 2)
    expect(find.text('1. Quantity / Lot'), findsOneWidget);
    expect(find.text('2. Delivery & Extras'), findsOneWidget);
    expect(find.text('1000 piece'), findsOneWidget);
    expect(find.text('2000 piece'), findsOneWidget);
    expect(find.text('Custom'), findsOneWidget);
    expect(find.text('Custom Quantity'), findsNothing);
    expect(find.text('Transport'), findsNothing);

    // Tap Custom to reveal manual stepper/input, enter 750, then pick 1000 piece preset
    await tester.ensureVisible(find.text('Custom'));
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    expect(find.text('Custom Quantity'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '750');
    await tester.pumpAndSettle();
    expect(
      find.text('Continue to Delivery & Extras • ₹7500'),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('1000 piece'));
    await tester.tap(find.text('1000 piece'));
    await tester.pumpAndSettle();

    expect(
      find.text('Continue to Delivery & Extras • ₹10000'),
      findsOneWidget,
    );

    await tester.tap(find.text('Continue to Delivery & Extras • ₹10000'));
    await tester.pumpAndSettle();

    // Step 2 shows Transport & Unloading OFF initially -> required fields hidden
    expect(find.text('Quantity: 1000 piece • ₹10000'), findsOneWidget);
    expect(find.text('Transport'), findsOneWidget);
    expect(find.text('Unloading'), findsOneWidget);
    expect(find.text('Road Width (ft) *'), findsNothing);
    expect(find.text('Delivery Floor *'), findsNothing);

    // Toggle Unloading ON -> Delivery Floor appears & quote adds ₹1000
    await tester.tap(find.text('Unloading'));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();

    expect(find.text('Delivery Floor *'), findsOneWidget);
    expect(lastQuoteReq?['quantity'], 1000.0);
    expect(lastQuoteReq?['selected_component_ids'], contains('c-unload'));
    expect(find.text('Buy Now • ₹11000'), findsOneWidget);

    // Toggle Transport ON -> Road Width & Delivery Distance appear & quote updates
    await tester.ensureVisible(find.text('Transport'));
    await tester.tap(find.text('Transport'));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();

    expect(find.text('Delivery Distance'), findsOneWidget);
    expect(find.text('10 km (auto)'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    expect(find.text('Road Width (ft) *'), findsOneWidget);
    expect(find.text('Buy Now • ₹11400'), findsOneWidget);

    // Verify required validation blocks empty required field
    await tester.tap(find.text('Add to Cart'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Please fill required field'), findsOneWidget);

    // Toggle Unloading OFF -> Delivery Floor disappears & fee drops
    await tester.ensureVisible(find.text('Unloading'));
    await tester.tap(find.text('Unloading'));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();

    expect(find.text('Delivery Floor *'), findsNothing);
    expect(find.text('Buy Now • ₹10400'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Desktop 1280px smoke check
    await pumpAtSize(const Size(1280, 900));
    expect(find.text('1000 piece'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Step 2 clean toggle-only UI, Add to Cart snackbar View Cart action & clean Cart labels',
      (tester) async {
    CartService.instance.clearCart();
    Map<String, dynamic>? lastQuoteReq;

    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/components') && request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'components': [
                {
                  'id': 'vlc-trans',
                  'component_id': 'c-trans',
                  'offering_mode': 'OPTIONAL_ADDON',
                  'is_mandatory': false,
                  'allow_customer_arranged': true,
                  'allow_exclusion': true,
                  'pricing_config': {'base_fee': 200.0, 'per_km_rate': 10.0},
                  'component': {
                    'id': 'c-trans',
                    'component_key': 'transport_component',
                    'display_name': 'Transportation',
                    'pricing_type': 'distance_matrix',
                  },
                  'requirement_fields': [
                    {
                      'field_key': 'site_address',
                      'field_label': 'Site Address',
                      'field_type': 'text',
                      'is_required': true,
                      'applies_to': 'WHEN_VENDOR_PROVIDES',
                    },
                  ],
                },
                {
                  'id': 'vlc-load',
                  'component_id': 'c-load',
                  'offering_mode': 'OPTIONAL_ADDON',
                  'is_mandatory': false,
                  'allow_customer_arranged': true,
                  'allow_exclusion': true,
                  'pricing_config': {'base_fee': 350.0},
                  'component': {
                    'id': 'c-load',
                    'component_key': 'loading_component',
                    'display_name': 'Loading Services',
                    'pricing_type': 'fixed_flat',
                  },
                },
              ],
            },
          }),
          200,
        );
      }
      if (path.endsWith('/api/v1/cart/quote') && request.method == 'POST') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        lastQuoteReq = body;
        final qty = (body['quantity'] as num?)?.toDouble() ?? 100.0;
        final sel =
            (body['selected_component_ids'] as List? ?? []).cast<String>();

        final base = qty * 20.0;
        final compCosts = <String, double>{};
        final displayNames = <String, String>{};
        double extras = 0.0;

        if (sel.contains('c-trans')) {
          compCosts['transport_component'] = 300.0;
          displayNames['transport_component'] = 'Transportation';
          extras += 300.0;
        }
        if (sel.contains('c-load')) {
          compCosts['loading_component'] = 350.0;
          displayNames['loading_component'] = 'Loading Services';
          extras += 350.0;
        }

        final sub = base + extras;
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'base_material_price': base,
              'component_costs': compCosts,
              'component_display_names': displayNames,
              'surcharges': {},
              'sub_total': sub,
              'platform_fee': 0.0,
              'tax_amount': 0.0,
              'grand_total': sub,
              'total_amount': sub,
            },
          }),
          200,
        );
      }
      if (path == '/api/v1/cart/revalidate') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'is_valid': true,
              'issues': const [],
              'quotes': [
                {
                  'base_material_price': 2000.0,
                  'component_costs': {
                    'transport_component': 300.0,
                  },
                  'component_display_names': {
                    'transport_component': 'Transportation',
                  },
                  'grand_total': 2300.0,
                }
              ],
            },
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });

    final api = ApiClient(
      baseUrl: 'http://localhost:8080',
      httpClient: mockHttp,
      tokenStorage: InMemoryTokenStorage(),
    );

    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () {
                showDialog<void>(
                  context: ctx,
                  builder: (_) => Dialog(
                    child: ProductOrderSheet(
                      listing: const {
                        'id': 'list-aac',
                        'title': 'Premium AAC Block Bricks',
                        'vendor_id': 'v-1',
                        'vendor_name': 'Yamini Traders',
                        'unit_price': 20.0,
                        'final_price': 20.0,
                        'min_order_quantity': 100,
                        'available_stock': 5000,
                        'pricing_unit': 'piece',
                      },
                      onOrderPlaced: () {},
                      apiClient: api,
                    ),
                  ),
                );
              },
              child: const Text('Open Sheet'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Sheet'));
    await tester.pumpAndSettle();

    // Go to Step 2
    await tester.tap(find.text('Continue to Delivery & Extras • ₹2000'));
    await tester.pumpAndSettle();

    // Verify clutter pills & redundant subtitles are removed
    expect(find.text('Vendor Provides'), findsNothing);
    expect(find.text('Self-Arranged (₹0)'), findsNothing);
    expect(find.text('Not Needed'), findsNothing);
    expect(find.text('Your Service Selection Summary'), findsNothing);

    // Toggle Transportation ON -> reveals Site Address field
    await tester.tap(find.text('Transportation'));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();

    expect(find.text('Site Address *'), findsOneWidget);
    expect(lastQuoteReq?['selected_component_ids'], contains('c-trans'));

    await tester.enterText(
        find.widgetWithText(TextFormField, 'Site Address *'), 'Plot 12');
    await tester.pumpAndSettle();

    // Add to Cart and tap View Cart on SnackBar without unmounted context crash
    await tester.tap(find.text('Add to Cart'));
    await tester.pumpAndSettle();

    expect(CartService.instance.items.length, 1);
    final cartItem = CartService.instance.items.first;
    expect(cartItem.selectedComponentIds, contains('c-trans'));
    expect(cartItem.excludedComponents.map((e) => e['display_name']),
        contains('Loading Services'));

    await tester.tap(find.text('View Cart'));
    await tester.pumpAndSettle();

    expect(find.byType(MultiVendorCartScreen), findsOneWidget);
    expect(find.text('• Loading Services: Not Needed'), findsOneWidget);
    expect(find.textContaining('loading_component'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

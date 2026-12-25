import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/cart/cart_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/screens/catalog/product_order_sheet.dart';
import 'package:dodo_universe/screens/catalog/service_booking_sheet.dart';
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

  group('Phase 3 – ProductOrderSheet & ServiceBookingSheet', () {
    testWidgets(
        'ProductOrderSheet renders all component modes without overflow at 360x780 and enforces required fields',
        (tester) async {
      CartService.instance.clearCart();

      final client = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/listings/l-bricks/components') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'components': [
                    {
                      'component_id': 'c-trans',
                      'code': 'transportation',
                      'name': 'Transportation',
                      'offering_mode': 'INCLUDED_IN_BASE',
                      'service_radius_km': 15,
                      'requirement_fields': const [],
                    },
                    {
                      'component_id': 'c-unload',
                      'code': 'unloading',
                      'name': 'Unloading',
                      'offering_mode': 'CUSTOMER_ARRANGED',
                      'requirement_fields': [
                        {
                          'field_key': 'site_contact',
                          'field_label': 'Site Contact',
                          'field_type': 'text',
                          'applies_to': 'WHEN_CUSTOMER_ARRANGES',
                          'is_required': true,
                        },
                      ],
                    },
                    {
                      'component_id': 'c-load',
                      'code': 'loading',
                      'name': 'Loading Crew',
                      'offering_mode': 'OPTIONAL_ADDON',
                      'pricing_type': 'fixed_flat',
                      'pricing_config': {'base_fee': 350},
                      'requirement_fields': const [],
                    },
                    {
                      'component_id': 'c-hidden',
                      'code': 'crane',
                      'name': 'Crane Hoist',
                      'offering_mode': 'NOT_OFFERED',
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/cart/quote') {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final selected = (body['selected_component_ids'] as List? ?? [])
                .map((e) => e.toString())
                .toSet();
            final qty = (body['quantity'] as num?)?.toDouble() ?? 100;
            final base = qty * 12;
            final loadFee = selected.contains('c-load') ? 350.0 : 0.0;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'base_material_price': base,
                  'component_costs': {
                    if (loadFee > 0) 'loading': loadFee,
                  },
                  'grand_total': base + loadFee,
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
          home: Scaffold(
            body: ProductOrderSheet(
              listing: const {
                'id': 'l-bricks',
                'vendor_id': 'v-yamini',
                'vendor_name': 'Yamini Traders',
                'title': 'Premium Red Clay Bricks',
                'unit_price': 12,
                'pricing_unit': 'piece',
                'min_order_quantity': 100,
                'available_stock': 5000,
              },
              onOrderPlaced: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 500));

      // Advance from Step 1 (Quantity / Lot) to Step 2 (Delivery & Extras)
      await tester.tap(find.text('Continue to Delivery & Extras • ₹1200'));
      await tester.pumpAndSettle(const Duration(milliseconds: 500));

      // Verify modes rendered cleanly without overflow
      expect(find.text('Transportation'), findsOneWidget);
      expect(find.text('Included in Price'), findsOneWidget);
      expect(find.text('Unloading'), findsOneWidget);
      expect(find.text('Self-arranged'), findsOneWidget);
      expect(find.text('Loading Crew'), findsOneWidget);
      expect(find.text('Crane Hoist'), findsNothing); // NOT_OFFERED hidden

      // Vendor-offered optional add-on is selected by default -> quote = 1550
      expect(find.text('₹1550.00'), findsAtLeastNWidgets(1));

      // Toggle optional add-on OFF -> quote updates to 1200, then toggle back ON -> 1550
      await tester.ensureVisible(find.text('Loading Crew'));
      await tester.tap(find.text('Loading Crew'));
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(find.text('₹1200.00'), findsAtLeastNWidgets(1));

      await tester.tap(find.text('Loading Crew'));
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(find.text('₹1550.00'), findsAtLeastNWidgets(1));

      // Trying to Add to Cart without filling required Site Contact is blocked
      await tester.tap(find.text('Add to Cart'));
      await tester.pumpAndSettle();
      expect(CartService.instance.items, isEmpty);
      expect(find.textContaining('Please fill required field: Site Contact'),
          findsOneWidget);

      // Fill required Site Contact and Add to Cart succeeds
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Site Contact *'), 'Ramesh');
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      await tester.tap(find.text('Add to Cart'));
      await tester.pumpAndSettle();

      expect(CartService.instance.items.length, 1);
      expect(CartService.instance.items.first.selectedComponentIds,
          containsAll(['c-trans', 'c-unload', 'c-load']));
    });

    testWidgets(
        'ServiceBookingSheet converts IST to UTC accurately, avoids fake ₹500 fallback, supports Option A components, and shows honest backend status',
        (tester) async {
      Map<String, dynamic>? capturedBookingPayload;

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
                      'id': 'addr-home',
                      'label': 'Home',
                      'full_address': 'Flat 402, Madhapur, Hyderabad',
                      'city': 'Hyderabad',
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
          if (req.url.path == '/api/v1/listings/l-ac/components') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'components': [
                    {
                      'component_id': 'c-install',
                      'code': 'installation',
                      'name': 'Wall Mount Installation',
                      'offering_mode': 'OPTIONAL_ADDON',
                      'pricing_type': 'fixed_flat',
                      'pricing_config': {'base_fee': 250},
                      'requirement_fields': [
                        {
                          'field_key': 'wall_type',
                          'field_label': 'Wall Type',
                          'field_type': 'text',
                          'applies_to': 'WHEN_VENDOR_PROVIDES',
                          'is_required': true,
                        },
                      ],
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (req.url.path == '/api/v1/orders/booking' &&
              req.method == 'POST') {
            capturedBookingPayload =
                jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'order': {'id': 'ord-1', 'status': 'pending'},
                  'booking': {'id': 'bk-1', 'booking_status': 'requested'},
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
      setSize(tester, const Size(390, 844));
      addTearDown(() => resetSize(tester));

      var bookedCalled = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => ServiceBookingSheet(
                      listing: const {
                        'id': 'l-ac',
                        'vendor_id': 'v-cool',
                        'title': 'AC Inspection',
                        // Intentionally omit unit_price to verify no fake ₹500 fallback
                        'pricing_unit': 'visit',
                      },
                      onBooked: () => bookedCalled = true,
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // No fake ₹500 fallback
      expect(find.textContaining('500'), findsNothing);
      expect(find.textContaining('Price on request'), findsAtLeastNWidgets(1));

      // Default slot is 09:00 – 11:00 IST
      final slotChip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, '09:00 – 11:00'),
      );
      expect(slotChip.selected, isTrue);

      // Select optional add-on and fill required field
      await tester.ensureVisible(find.text('Wall Mount Installation'));
      await tester.tap(find.text('Wall Mount Installation'));
      await tester.pumpAndSettle();

      await tester
          .ensureVisible(find.widgetWithText(TextFormField, 'Wall Type *'));
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Wall Type *'), 'Concrete');
      await tester.pumpAndSettle();

      // Confirm Booking button is always visible in sticky footer
      await tester.tap(find.text('Confirm Booking • ₹250'));
      await tester.pumpAndSettle();

      expect(bookedCalled, isTrue);
      expect(capturedBookingPayload, isNotNull);

      // Verify IST (09:00–11:00 IST) -> UTC (03:30Z–05:30Z)
      expect(capturedBookingPayload!['timezone'], 'Asia/Kolkata');
      expect(capturedBookingPayload!['start_at'].toString(),
          endsWith('T03:30:00.000Z'));
      expect(capturedBookingPayload!['end_at'].toString(),
          endsWith('T05:30:00.000Z'));

      // Verify saved address coordinates included
      final svcAddr =
          capturedBookingPayload!['service_address'] as Map<String, dynamic>;
      expect(svcAddr['address_id'], 'addr-home');
      expect(svcAddr['latitude'], 17.4483);
      expect(svcAddr['longitude'], 78.3915);

      // Verify Option A components & inputs sent
      expect(capturedBookingPayload!['selected_component_ids'], ['c-install']);
      expect(capturedBookingPayload!['customer_inputs'],
          {'c-install_wall_type': 'Concrete'});

      // Honest confirmation message (pending/requested -> not falsely "confirmed")
      expect(find.textContaining('Booking request submitted'), findsOneWidget);
    });
  });
}

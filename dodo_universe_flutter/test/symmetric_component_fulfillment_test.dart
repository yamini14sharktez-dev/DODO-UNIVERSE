import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/screens/catalog/product_order_sheet.dart';
import 'package:dodo_universe/screens/orders/widgets/order_component_fulfillment_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'RESPONSIBLE_PARTY fields hide from customer when Vendor Provides, and render dynamically for Vendor to notify Customer',
      (tester) async {
    Map<String, dynamic>? submittedPayload;

    final mockHttp = MockClient((req) async {
      if (req.url.path.endsWith('/components') && req.method == 'GET') {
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
                  'pricing_config': {'base_fee': 250},
                  'component': {
                    'id': 'c-trans',
                    'component_key': 'transportation',
                    'display_name': 'Transportation',
                    'pricing_type': 'fixed_flat',
                  },
                  'requirement_fields': [
                    {
                      'field_key': 'driver_name',
                      'field_label': 'Driver Name',
                      'field_type': 'text',
                      'is_required': true,
                      'applies_to': 'RESPONSIBLE_PARTY',
                    },
                    {
                      'field_key': 'vehicle_number',
                      'field_label': 'Truck Number',
                      'field_type': 'text',
                      'is_required': true,
                      'applies_to': 'RESPONSIBLE_PARTY',
                    },
                  ],
                },
              ],
            }
          }),
          200,
        );
      }
      if (req.url.path ==
              '/api/v1/orders/ord-1/components/c-trans/fulfillment' &&
          req.method == 'POST') {
        submittedPayload = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {'id': 'osc-1'}
            }),
            200);
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });

    final api = ApiClient(
      baseUrl: 'http://localhost:8080',
      tokenStorage: InMemoryTokenStorage(),
      httpClient: mockHttp,
    );

    // 1. Customer ordering with Vendor-Provided Transportation -> does NOT ask Customer for Driver Name / Truck Number
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProductOrderSheet(
            apiClient: api,
            listing: const {
              'id': 'l-bricks',
              'vendor_id': 'v-1',
              'vendor_name': 'Alpha Bricks',
              'title': 'Red Bricks',
              'unit_price': 10,
              'pricing_unit': 'piece',
              'min_order_quantity': 100,
              'available_stock': 5000,
              'stock_tracking_mode': 'tracked',
            },
            onOrderPlaced: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Continue to Delivery & Extras'));
    await tester.pumpAndSettle();

    // Vendor-offered Transportation starts toggled ON (Vendor Provides) by default,
    // so RESPONSIBLE_PARTY fields are hidden from the customer.
    expect(find.text('Driver Name *'), findsNothing);
    expect(find.text('Truck Number *'), findsNothing);

    // Toggling Transportation OFF switches to Customer Self-Arranged and reveals those fields.
    await tester.tap(find.text('Transportation'));
    await tester.pumpAndSettle();
    expect(find.text('Driver Name *'), findsOneWidget);
    expect(find.text('Truck Number *'), findsOneWidget);

    // 2. Vendor fulfillment card shows those exact Admin fields & notifies Customer
    var updated = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OrderComponentFulfillmentSection(
            orderId: 'ord-1',
            isVendorView: true,
            apiClient: api,
            onUpdated: () => updated = true,
            components: const [
              {
                'component_id': 'c-trans',
                'component_key': 'transportation',
                'display_name': 'Transportation',
                'provision_mode': 'VENDOR_PROVIDED',
                'total_price': 250,
                'requirement_fields': [
                  {
                    'field_key': 'driver_name',
                    'field_label': 'Driver Name',
                    'field_type': 'text',
                    'is_required': true,
                    'applies_to': 'RESPONSIBLE_PARTY',
                  },
                  {
                    'field_key': 'vehicle_number',
                    'field_label': 'Truck Number',
                    'field_type': 'text',
                    'is_required': true,
                    'applies_to': 'RESPONSIBLE_PARTY',
                  },
                ],
                'vendor_fulfillment_details': {},
              },
              {
                'component_id': 'c-load',
                'component_key': 'loading',
                'display_name': 'Loading Services',
                'provision_mode': 'VENDOR_PROVIDED',
                'total_price': 150,
                'requirement_fields': [],
                'vendor_fulfillment_details': {
                  'assigned_person_name': 'Raju Team',
                  'contact_phone': '9876543210',
                },
              },
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Raju Team'), findsOneWidget);
    await tester.tap(find.text('Share Details & Notify Customer'));
    await tester.pumpAndSettle();

    await tester.enterText(
        find.widgetWithText(TextField, 'Driver Name *'), 'Ramesh Singh');
    await tester.enterText(
        find.widgetWithText(TextField, 'Truck Number *'), 'TS09-AB-1234');
    await tester.tap(find.text('Save & Notify Customer'));
    await tester.pumpAndSettle();

    expect(updated, isTrue);
    expect(submittedPayload?['details']?['driver_name'], 'Ramesh Singh');
    expect(submittedPayload?['details']?['vehicle_number'], 'TS09-AB-1234');
  });
}

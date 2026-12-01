import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/screens/provider/create_listing_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  List<Map<String, dynamic>> sampleApprovedServices() {
    return [
      {
        'id': 'main-const',
        'name': 'Construction Materials',
        'category_type': 'container',
        'allow_listings': false,
        'is_active': true,
        'children': [
          {
            'id': 'sub-bricks',
            'name': 'Red Clay Bricks',
            'category_type': 'product_category',
            'permitted_listing_types': ['direct_order'],
            'allow_listings': true,
            'is_active': true,
            'children': [],
          },
        ],
      },
      {
        'id': 'main-home',
        'name': 'Home Services',
        'category_type': 'container',
        'allow_listings': false,
        'is_active': true,
        'children': [
          {
            'id': 'sub-clean',
            'name': 'Cleaning',
            'category_type': 'bookable_service',
            'permitted_listing_types': [
              'appointment_booking',
              'direct_enquiry'
            ],
            'allow_listings': true,
            'is_active': true,
            'children': [],
          },
          {
            'id': 'sub-equip',
            'name': 'Equipment Rental',
            'category_type': 'rental',
            'permitted_listing_types': ['rental'],
            'allow_listings': true,
            'is_active': true,
            'children': [],
          },
        ],
      },
    ];
  }

  ApiClient buildMockApi({
    required void Function(Map<String, dynamic> payload) onCreateListing,
    required void Function(String listingId, List<dynamic> components)
        onSaveComponents,
  }) {
    final mockHttp = MockClient((request) async {
      if (request.url.path.endsWith('/permitted-components')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'items': [
                {
                  'id': 'map-1',
                  'component_id': 'comp-trans',
                  'is_mandatory': false,
                  'price_control': 'VENDOR_CONFIGURED',
                  'allow_vendor_inclusion': true,
                  'allow_vendor_optional': true,
                  'allow_customer_arranged': true,
                  'allow_exclusion': true,
                  'component': {
                    'id': 'comp-trans',
                    'component_key': 'transportation',
                    'display_name': 'Transportation & Freight',
                    'requirement_fields': [
                      {
                        'id': 'rf-1',
                        'field_key': 'driver_name',
                        'field_label': 'Driver Name',
                        'field_type': 'text',
                        'is_required': true,
                        'applies_to': 'WHEN_CUSTOMER_ARRANGES',
                      },
                      {
                        'id': 'rf-2',
                        'field_key': 'delivery_notes',
                        'field_label': 'Delivery Instructions',
                        'field_type': 'text',
                        'is_required': false,
                        'applies_to': 'WHEN_VENDOR_PROVIDES',
                      },
                    ],
                  },
                },
              ],
            },
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/api/v1/vendor/listings') &&
          request.method == 'POST') {
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        onCreateListing(decoded);
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {'id': 'listing-new-1', ...decoded},
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/components') && request.method == 'PUT') {
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        onSaveComponents(
            'listing-new-1', decoded['components'] as List<dynamic>);
        return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });

    return ApiClient(
      baseUrl: 'http://localhost:8080',
      httpClient: mockHttp,
      tokenStorage: InMemoryTokenStorage(),
    );
  }

  group('CreateListingScreen Wizard Tests', () {
    testWidgets(
        'Product flow: permitted types, live preview, save draft & submit',
        (tester) async {
      Map<String, dynamic>? lastPayload;
      List<dynamic>? savedComponents;
      final api = buildMockApi(
        onCreateListing: (p) => lastPayload = p,
        onSaveComponents: (_, c) => savedComponents = c,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CreateListingScreen(
            approvedMainServices: sampleApprovedServices(),
            apiClient: api,
          ),
        ),
      );
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      // Step 1: Enter Listing Name
      await tester.enterText(find.widgetWithText(TextField, 'Listing Name *'),
          'Red Bricks Premium');
      await tester.pump();
      expect(find.text('Red Bricks Premium'), findsWidgets);

      // Step 2: Product details
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Selling Price (₹) *'), findsOneWidget);

      // Step 3: Mapped Service Components appear for Product too
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(find.text('Transportation & Freight'), findsOneWidget);

      // Save as Draft
      await tester.ensureVisible(find.text('Save as Draft'));
      await tester.tap(find.text('Save as Draft'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      expect(lastPayload, isNotNull);
      expect(lastPayload!['action'], 'save_draft');
      expect(lastPayload!['title'], 'Red Bricks Premium');
      expect(lastPayload!['listing_type'], 'direct_order');
      expect(savedComponents, isNotNull);
    });

    testWidgets(
        'Bookable & Rental type switching renders type-specific fields and component requirement fields',
        (tester) async {
      Map<String, dynamic>? lastPayload;
      final api = buildMockApi(
        onCreateListing: (p) => lastPayload = p,
        onSaveComponents: (_, __) {},
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CreateListingScreen(
            approvedMainServices: sampleApprovedServices(),
            lockedMainService: sampleApprovedServices()[1], // Home Services
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Listing Name *'),
          'Home Cleaning Service');
      await tester.pump();

      // Cleaning permits Bookable Service & Enquiry
      expect(find.text('Bookable Service'), findsWidgets);
      expect(find.text('Enquiry'), findsWidgets);
      expect(find.text('Rental'), findsNothing);

      // Step 2: Bookable Service Details
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(find.text('Booking Price (₹) *'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, 'Booking Price (₹) *'), '999');

      // Step 3: Components & dynamic requirement fields
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(find.text('Transportation & Freight'), findsOneWidget);
      // Default mode for non-mandatory component is CUSTOMER_ARRANGED -> WHEN_CUSTOMER_ARRANGES field shown
      expect(find.text('Driver Name *'), findsOneWidget);
      expect(find.text('Delivery Instructions'), findsNothing);

      // Switch to Optional Add-on -> WHEN_VENDOR_PROVIDES field shown
      await tester.ensureVisible(find.text('Optional Add-on').first);
      await tester.tap(find.text('Optional Add-on').first);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(find.text('Delivery Instructions'), findsOneWidget);
      expect(find.text('Driver Name *'), findsNothing);

      // Step 4: Review & Submit
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Submit for Approval'));
      await tester.tap(find.text('Submit for Approval'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      expect(lastPayload, isNotNull);
      expect(lastPayload!['action'], 'submit');
      expect(lastPayload!['listing_type'], 'appointment_booking');
      expect(lastPayload!['title'], 'Home Cleaning Service');
    });
  });
}

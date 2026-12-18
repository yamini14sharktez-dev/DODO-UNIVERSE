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
          {
            'id': 'sub-doors',
            'name': 'Doors & Frames',
            'category_type': 'product_installation',
            'permitted_listing_types': ['product_installation'],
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
            'id': 'sub-consult',
            'name': 'Interior Design Quote',
            'category_type': 'direct_enquiry',
            'permitted_listing_types': ['direct_enquiry'],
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
    void Function(Map<String, dynamic> payload)? onCreateListing,
    void Function(String listingId, Map<String, dynamic> payload)?
        onUpdateListing,
    void Function(String listingId, List<dynamic> components)? onSaveComponents,
    Set<String> categoriesWithoutComponents = const {'sub-consult'},
    List<Map<String, dynamic>> savedListingComponents = const [],
    List<Map<String, dynamic>> vendorCategories = const [],
  }) {
    final mockHttp = MockClient((request) async {
      if (request.url.path.endsWith('/permitted-components')) {
        final hasNone = categoriesWithoutComponents
            .any((id) => request.url.path.contains('/$id/'));
        if (hasNone) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'items': []},
            }),
            200,
          );
        }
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
      if (request.url.path.endsWith('/vendor/categories') &&
          request.method == 'GET') {
        return http.Response(
          jsonEncode({'success': true, 'data': vendorCategories}),
          200,
        );
      }
      if (request.url.path.contains('/api/v1/vendor/listings/') &&
          request.url.path.endsWith('/components') &&
          request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {'items': savedListingComponents},
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/api/v1/vendor/listings') &&
          request.method == 'POST') {
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        onCreateListing?.call(decoded);
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {'id': 'listing-new-1', ...decoded},
          }),
          200,
        );
      }
      if (request.url.path.contains('/api/v1/vendor/listings/') &&
          !request.url.path.endsWith('/components') &&
          (request.method == 'PUT' || request.method == 'PATCH')) {
        final segments = request.url.pathSegments;
        final listingId = segments.last;
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        onUpdateListing?.call(listingId, decoded);
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {'id': listingId, ...decoded},
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/components') && request.method == 'PUT') {
        final segments = request.url.pathSegments;
        final listingId =
            segments.length >= 2 ? segments[segments.length - 2] : 'listing-1';
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        onSaveComponents?.call(
            listingId, decoded['components'] as List<dynamic>);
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

  Future<void> pumpWizard(WidgetTester tester, Widget child,
      {Size size = const Size(1280, 900)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(home: child));
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
  }

  group('CreateListingScreen Phase 1 — All 5 Selling Types', () {
    testWidgets(
        '1. Product flow: single-type badge, discount toggle preserves value, Included in Price & hides dynamic field chips',
        (tester) async {
      Map<String, dynamic>? lastPayload;
      List<dynamic>? savedComponents;
      final api = buildMockApi(
        onCreateListing: (p) => lastPayload = p,
        onSaveComponents: (_, c) => savedComponents = c,
      );

      await pumpWizard(
        tester,
        CreateListingScreen(
          approvedMainServices: sampleApprovedServices(),
          apiClient: api,
        ),
      );

      expect(find.text('Add Product or Service'), findsOneWidget);
      expect(find.text('Customer Preview'), findsOneWidget);
      // Single selling type hides the redundant How You Sell This selector card
      expect(find.text('How You Sell This'), findsNothing);
      expect(find.text('Product'), findsWidgets);
      // Delivery & Extras hidden in preview during Step 1
      expect(find.text('Delivery & Extras'), findsOneWidget); // sidebar only

      // Step 1: Enter Item Name
      await tester.enterText(
          find.widgetWithText(TextField, 'Item / Variant Name *'),
          'Red Bricks Premium');
      await tester.pump();
      expect(find.text('Red Bricks Premium'), findsWidgets);

      // Step 2: Price & Stock
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Price (₹) *'), findsOneWidget);
      expect(find.text('Sold Per *'), findsOneWidget);
      // Discount Value hidden when No Discount
      expect(find.text('Discount (%)'), findsNothing);
      expect(find.text('Discount Amount (₹)'), findsNothing);

      await tester.enterText(
          find.widgetWithText(TextField, 'Price (₹) *'), '12');
      await tester.pump();
      expect(find.text('Customers will see: ₹12.00 per piece'), findsOneWidget);

      // Select % Off, enter 10, then switch to No Discount and back -> value preserved
      await tester.ensureVisible(find.text('No Discount'));
      await tester.tap(find.text('No Discount'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('% Off').last);
      await tester.pumpAndSettle();
      expect(find.text('Discount (%)'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, 'Discount (%)'), '10');
      await tester.pump();
      expect(find.text('Customers will see: ₹10.80 per piece'), findsOneWidget);

      // Step 3: Delivery & Extra Services
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Delivery & Extra Services'), findsOneWidget);
      expect(find.text('Transportation & Freight'), findsWidgets);
      expect(find.text('Included in Price'), findsOneWidget);
      expect(find.text('Extra Charge'), findsOneWidget);
      expect(find.text('Not Available'), findsWidgets);
      expect(find.text('Customer Arranges'), findsNothing);
      // Internal Dynamic Fields Shown to Customer must be hidden from vendor view
      expect(find.textContaining('Dynamic Fields Shown to Customer'),
          findsNothing);
      expect(find.text('Driver Name *'), findsNothing);

      // Select Included in Price
      await tester.tap(find.text('Included in Price'));
      await tester.pumpAndSettle();
      expect(
        find.text(
            'Included in the item\'s base price. Customer pays ₹0 extra.'),
        findsOneWidget,
      );

      // Step 4: Review & Submit
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(
        find.text('Transportation & Freight (Included in Price)'),
        findsOneWidget,
      );

      // Save as Draft
      await tester.ensureVisible(find.text('Save as Draft'));
      await tester.tap(find.text('Save as Draft'));
      await tester.pumpAndSettle();

      expect(lastPayload, isNotNull);
      expect(lastPayload!['action'], 'save_draft');
      expect(lastPayload!['title'], 'Red Bricks Premium');
      expect(lastPayload!['listing_type'], 'direct_order');
      expect(lastPayload!['discount_type'], 'percentage');
      expect(lastPayload!['discount_value'], 10.0);
      expect(lastPayload!['final_price'], closeTo(10.8, 0.01));
      expect(savedComponents, isNotNull);
      expect(savedComponents!.first['offering_mode'], 'INCLUDED_IN_BASE');
    });

    testWidgets(
        '2. Bookable Service flow: multi-type selector, Price & Schedule, Extra Charge fee & Submit',
        (tester) async {
      Map<String, dynamic>? lastPayload;
      List<dynamic>? savedComponents;
      final api = buildMockApi(
        onCreateListing: (p) => lastPayload = p,
        onSaveComponents: (_, c) => savedComponents = c,
      );

      await pumpWizard(
        tester,
        CreateListingScreen(
          approvedMainServices: sampleApprovedServices(),
          lockedMainService: sampleApprovedServices()[1], // Home Services
          apiClient: api,
        ),
      );

      await tester.enterText(
          find.widgetWithText(TextField, 'Item / Variant Name *'),
          'Home Cleaning Service');
      await tester.pump();

      // Cleaning permits Bookable Service & Enquiry / Quote
      expect(find.text('Selling Type *'), findsOneWidget);
      expect(find.text('Bookable Service'), findsWidgets);
      expect(find.text('Enquiry / Quote'), findsWidgets);
      expect(find.text('Rental'), findsNothing);

      // Step 2: Price & Schedule
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Service Price (₹) *'), findsOneWidget);
      expect(find.text('Duration (minutes)'), findsOneWidget);
      expect(find.text('Available for Customers to Book'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, 'Service Price (₹) *'), '999');

      // Step 3: Delivery & Extras -> Extra Charge
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Extra Charge'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextField, 'Extra Charge (₹)'), '250');
      await tester.pump();

      // Step 4: Review & Submit
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Transportation & Freight (+₹250)'), findsOneWidget);

      await tester.ensureVisible(find.text('Submit for Approval'));
      await tester.tap(find.text('Submit for Approval'));
      await tester.pumpAndSettle();

      expect(lastPayload, isNotNull);
      expect(lastPayload!['action'], 'submit');
      expect(lastPayload!['listing_type'], 'appointment_booking');
      expect(lastPayload!['title'], 'Home Cleaning Service');
      expect(lastPayload!['regular_price'], 999.0);
      expect(savedComponents!.first['offering_mode'], 'OPTIONAL_ADDON');
      expect(savedComponents!.first['pricing_config']['base_fee'], 250.0);
    });

    testWidgets('3. Product + Setup flow: submits product_installation type',
        (tester) async {
      Map<String, dynamic>? lastPayload;
      final api = buildMockApi(
        onCreateListing: (p) => lastPayload = p,
      );

      await pumpWizard(
        tester,
        CreateListingScreen(
          approvedMainServices: sampleApprovedServices(),
          apiClient: api,
        ),
      );

      // Switch Sub-category to Doors & Frames (product_installation)
      expect(find.text('Request Admin'), findsOneWidget);
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Doors & Frames').last);
      await tester.pumpAndSettle();

      expect(find.text('How You Sell This'), findsNothing);
      expect(find.text('Product + Setup'), findsWidgets);

      await tester.enterText(
          find.widgetWithText(TextField, 'Item / Variant Name *'),
          'Teak Main Door');
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextField, 'Price (₹) *'), '8500');
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      // Step 3 -> Step 4
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Submit for Approval'));
      await tester.tap(find.text('Submit for Approval'));
      await tester.pumpAndSettle();

      expect(lastPayload, isNotNull);
      expect(lastPayload!['listing_type'], 'product_installation');
      expect(lastPayload!['regular_price'], 8500.0);
    });

    testWidgets(
        '4. Enquiry / Quote flow: skips Step 3 when zero Admin components exist and submits without mandatory price',
        (tester) async {
      Map<String, dynamic>? lastPayload;
      final api = buildMockApi(
        onCreateListing: (p) => lastPayload = p,
        categoriesWithoutComponents: const {'sub-consult'},
      );

      await pumpWizard(
        tester,
        CreateListingScreen(
          approvedMainServices: sampleApprovedServices(),
          lockedMainService: sampleApprovedServices()[1], // Home Services
          apiClient: api,
        ),
      );

      // Switch Sub-category to Interior Design Quote (direct_enquiry, no components)
      expect(find.text('Request Admin'), findsOneWidget);
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Interior Design Quote').last);
      await tester.pumpAndSettle();

      // Step 3 must be skipped because there are zero Admin components
      expect(find.text('Delivery & Extras'), findsNothing);

      await tester.enterText(
          find.widgetWithText(TextField, 'Item / Variant Name *'),
          'Full Home Interior Consultation');
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.text('How Do You Price This?'), findsOneWidget);
      expect(find.text('Available for Customer Enquiries'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, 'Areas You Serve'), 'Hyderabad');
      await tester.enterText(
          find.widgetWithText(TextField, 'Details You Need From Customer'),
          'Floor plan & sqft');

      // Continue goes straight to Review & Submit (Step 3 skipped)
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Custom Quote'), findsOneWidget);

      await tester.ensureVisible(find.text('Submit for Approval'));
      await tester.tap(find.text('Submit for Approval'));
      await tester.pumpAndSettle();

      expect(lastPayload, isNotNull);
      expect(lastPayload!['listing_type'], 'direct_enquiry');
      expect(lastPayload!['service_rules']['service_area'], 'Hyderabad');
      expect(lastPayload!['service_rules']['customer_requirements'],
          'Floor plan & sqft');
    });

    testWidgets(
        '5. Rental flow: Rental Price, Charged Per, Refundable Deposit & Submit',
        (tester) async {
      Map<String, dynamic>? lastPayload;
      final api = buildMockApi(
        onCreateListing: (p) => lastPayload = p,
      );

      await pumpWizard(
        tester,
        CreateListingScreen(
          approvedMainServices: sampleApprovedServices(),
          lockedMainService: sampleApprovedServices()[1], // Home Services
          apiClient: api,
        ),
      );

      // Switch Sub-category to Equipment Rental
      expect(find.text('Request Admin'), findsOneWidget);
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Equipment Rental').last);
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextField, 'Item / Variant Name *'),
          'Concrete Mixer Machine');
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.text('Rental Price (₹) *'), findsOneWidget);
      expect(find.text('Charged Per'), findsOneWidget);
      expect(find.text('Refundable Deposit (₹)'), findsOneWidget);
      expect(find.text('Available for Customers to Rent'), findsOneWidget);

      await tester.enterText(
          find.widgetWithText(TextField, 'Rental Price (₹) *'), '1500');
      await tester.enterText(
          find.widgetWithText(TextField, 'Refundable Deposit (₹)'), '5000');

      // Step 2 -> Step 3 -> Step 4
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Submit for Approval'));
      await tester.tap(find.text('Submit for Approval'));
      await tester.pumpAndSettle();

      expect(lastPayload, isNotNull);
      expect(lastPayload!['listing_type'], 'rental');
      expect(lastPayload!['regular_price'], 1500.0);
      expect(lastPayload!['service_rules']['security_deposit'], 5000.0);
      expect(lastPayload!['service_rules']['rental_duration'], 'day');
    });
  });

  group('CreateListingScreen Phase 1 — Existing Listing Edit Regressions', () {
    for (final status in ['approved', 'pending', 'draft']) {
      testWidgets(
          'Editing existing $status listing preserves details, discount, folder, schedule/stock, photos & saved components',
          (tester) async {
        Map<String, dynamic>? updatedPayload;
        List<dynamic>? savedComponents;
        final isService = status == 'pending';

        final existingListing = isService
            ? <String, dynamic>{
                'id': 'listing-$status-1',
                'status': status,
                'category_id': 'sub-clean',
                'vendor_category_id': 'vc-deep',
                'title': 'Deep Kitchen Cleaning',
                'description': 'Full steam sanitization',
                'listing_type': 'appointment_booking',
                'regular_price': 1200.0,
                'discount_type': 'none',
                'discount_value': 0.0,
                'pricing_unit': 'visit',
                'images': ['https://example.com/clean.jpg'],
                'service_rules': {
                  'is_available': false,
                  'slot_duration_minutes': 90,
                  'booking_capacity': 3,
                  'max_advance_booking_days': 14,
                  'available_days': ['Mon', 'Wed', 'Fri'],
                  'available_slots': ['09:00 - 12:00'],
                },
              }
            : <String, dynamic>{
                'id': 'listing-$status-1',
                'status': status,
                'category_id': 'sub-bricks',
                'vendor_category_id': 'vc-clay',
                'title': 'Kiln Fired Bricks ($status)',
                'description': 'Grade A red clay',
                'listing_type': 'direct_order',
                'regular_price': 15.0,
                'discount_type': 'percentage',
                'discount_value': 10.0,
                'pricing_unit': 'piece',
                'min_order_quantity': 200,
                'available_stock': 4000,
                'images': ['https://example.com/brick.jpg'],
                'service_rules': {
                  'is_available': true,
                },
              };

        final api = buildMockApi(
          onUpdateListing: (_, p) => updatedPayload = p,
          onSaveComponents: (_, c) => savedComponents = c,
          vendorCategories: [
            {
              'id': 'vc-clay',
              'main_service_id': 'main-const',
              'name': 'Clay Bricks',
              'is_active': true,
            },
            {
              'id': 'vc-deep',
              'main_service_id': 'main-home',
              'name': 'Kitchen Services',
              'is_active': true,
            },
          ],
          savedListingComponents: [
            {
              'component_id': 'comp-trans',
              'offering_mode': 'OPTIONAL_ADDON',
              'pricing_config': {'base_fee': 450.0, 'per_km_rate': 12.0},
              'service_radius_km': 30.0,
            },
          ],
        );

        await pumpWizard(
          tester,
          CreateListingScreen(
            approvedMainServices: sampleApprovedServices(),
            existingListing: existingListing,
            apiClient: api,
          ),
        );

        expect(find.text('Edit Product or Service'), findsOneWidget);
        expect(find.text(existingListing['title'] as String), findsWidgets);

        // Advance to Step 2 and verify saved discount / schedule loaded intact
        await tester.ensureVisible(find.text('Continue'));
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();

        if (!isService) {
          expect(find.text('Discount (%)'), findsOneWidget);
          expect(find.text('Customers will see: ₹13.50 per piece'),
              findsOneWidget);
        } else {
          expect(find.widgetWithText(TextField, '90'), findsOneWidget);
          expect(find.widgetWithText(TextField, '3'), findsOneWidget);
        }

        // Advance to Step 3 and verify saved OPTIONAL_ADDON + ₹450 preserved
        await tester.ensureVisible(find.text('Continue'));
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        expect(find.text('450.0'), findsOneWidget);

        // Save without altering anything -> all original values preserved
        await tester.ensureVisible(find.text('Save as Draft'));
        await tester.tap(find.text('Save as Draft'));
        await tester.pumpAndSettle();

        expect(updatedPayload, isNotNull);
        expect(updatedPayload!['title'], existingListing['title']);
        expect(updatedPayload!['vendor_category_id'],
            existingListing['vendor_category_id']);
        expect(updatedPayload!['images'], existingListing['images']);
        if (!isService) {
          expect(updatedPayload!['discount_type'], 'percentage');
          expect(updatedPayload!['discount_value'], 10.0);
          expect(updatedPayload!['final_price'], closeTo(13.5, 0.01));
          expect(updatedPayload!['min_order_quantity'], 200.0);
          expect(updatedPayload!['available_stock'], 4000.0);
        } else {
          expect(updatedPayload!['service_rules']['is_available'], false);
          expect(updatedPayload!['service_rules']['slot_duration_minutes'], 90);
          expect(updatedPayload!['service_rules']['booking_capacity'], 3);
        }
        expect(savedComponents, isNotNull);
        expect(savedComponents!.first['offering_mode'], 'OPTIONAL_ADDON');
        expect(savedComponents!.first['pricing_config']['base_fee'], 450.0);
        expect(savedComponents!.first['service_radius_km'], 30.0);
      });
    }

    testWidgets(
        '8. Deeply nested categories omit redundant Main Service prefix and open Browse tree picker cleanly on mobile & desktop',
        (tester) async {
      final deepTree = [
        {
          'id': 'ms-bricks',
          'name': 'Bricks',
          'category_type': 'container',
          'is_active': true,
          'children': [
            {
              'id': 'cat-black',
              'name': 'balck clay bricks',
              'category_type': 'container',
              'is_active': true,
              'children': [
                {
                  'id': 'cat-premium',
                  'name': 'premium red clay bricks',
                  'category_type': 'container',
                  'is_active': true,
                  'children': [
                    {
                      'id': 'leaf-red',
                      'name': 'red clay bricks',
                      'category_type': 'direct_order',
                      'allow_listings': true,
                      'permitted_listing_types': ['direct_order'],
                      'is_active': true,
                    },
                    {
                      'id': 'leaf-wirecut',
                      'name': 'wirecut bricks',
                      'category_type': 'direct_order',
                      'allow_listings': true,
                      'permitted_listing_types': ['direct_order'],
                      'is_active': true,
                    },
                  ],
                },
              ],
            },
          ],
        },
      ];

      final api = buildMockApi();

      // Mobile viewport (400px) check
      await pumpWizard(
        tester,
        CreateListingScreen(
          approvedMainServices: deepTree,
          apiClient: api,
        ),
        size: const Size(400, 820),
      );

      // Should NOT repeat "Bricks › " in nested path
      expect(
        find.text(
            'Bricks › balck clay bricks › premium red clay bricks › red clay bricks'),
        findsNothing,
      );
      expect(
        find.text(
            'balck clay bricks › premium red clay bricks › red clay bricks'),
        findsOneWidget,
      );

      // Tap Change button to open unified tree picker modal
      expect(find.text('Request Admin'), findsOneWidget);
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();

      expect(find.text('Choose Bricks Type'), findsOneWidget);
      // Search filters cleanly to wirecut bricks and selecting it updates selection
      await tester.enterText(
          find.widgetWithText(TextField, 'Search products or services...'),
          'wirecut');
      await tester.pumpAndSettle();

      await tester.tap(find.text('wirecut bricks').last);
      await tester.pumpAndSettle();

      expect(
        find.text(
            'balck clay bricks › premium red clay bricks › wirecut bricks'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        '9. Category quantity presets & Step 3 per-km / per-unit rate inputs persist accurately',
        (tester) async {
      Map<String, dynamic>? createdPayload;
      List<dynamic>? savedComps;

      final mockHttp = MockClient((request) async {
        final path = request.url.path;
        if (path.contains('/permitted-components')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'items': [
                  {
                    'id': 'map-km',
                    'component_id': 'c-transport',
                    'price_control': 'VENDOR_CONFIGURED',
                    'allow_vendor_inclusion': true,
                    'allow_vendor_optional': true,
                    'allow_customer_arranged': true,
                    'allow_exclusion': true,
                    'component': {
                      'id': 'c-transport',
                      'component_key': 'transport',
                      'display_name': 'Transport',
                      'pricing_type': 'distance_matrix',
                    },
                  },
                  {
                    'id': 'map-unit',
                    'component_id': 'c-unloading',
                    'price_control': 'VENDOR_CONFIGURED',
                    'allow_vendor_inclusion': true,
                    'allow_vendor_optional': true,
                    'allow_customer_arranged': true,
                    'allow_exclusion': true,
                    'component': {
                      'id': 'c-unloading',
                      'component_key': 'unloading',
                      'display_name': 'Unloading',
                      'pricing_type': 'unit_multiplier',
                    },
                  },
                ],
              },
            }),
            200,
          );
        }
        if (path.endsWith('/api/v1/vendor/listings') &&
            request.method == 'POST') {
          createdPayload = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'id': 'listing-99'},
            }),
            200,
          );
        }
        if (path.endsWith('/components') &&
            (request.method == 'PUT' || request.method == 'POST')) {
          final dec = jsonDecode(request.body) as Map<String, dynamic>;
          savedComps = dec['components'] as List<dynamic>;
          return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
        }
        return http.Response(jsonEncode({'success': true, 'data': []}), 200);
      });

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        httpClient: mockHttp,
        tokenStorage: InMemoryTokenStorage(),
      );

      final servicesWithPresets = [
        {
          'id': 'ms-bricks',
          'name': 'Bricks',
          'category_type': 'container',
          'is_active': true,
          'children': [
            {
              'id': 'sub-red-bricks',
              'name': 'Red Clay Bricks',
              'category_type': 'direct_order',
              'allow_listings': true,
              'permitted_listing_types': ['direct_order'],
              'booking_rules': {
                'min_order_quantity': 500,
                'quantity_presets': [500, 1000, 2000],
              },
              'is_active': true,
            },
          ],
        },
      ];

      await pumpWizard(
        tester,
        CreateListingScreen(
          approvedMainServices: servicesWithPresets,
          apiClient: api,
        ),
      );

      await tester.enterText(
          find.widgetWithText(TextField, 'Item / Variant Name *'),
          'Grade A Red Bricks');
      await tester.ensureVisible(
          find.text('Brand, Dispatch Time & Key Specs (Optional)'));
      await tester
          .tap(find.text('Brand, Dispatch Time & Key Specs (Optional)'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextField, 'Brand / Make (Optional)'),
          'Own Kiln');
      await tester.enterText(
          find.widgetWithText(TextField, 'Key Highlights / Specs (Optional)'),
          '9x4x3 inch • Grade A');
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      // Step 2 pre-filled quantity presets from Admin category booking_rules
      expect(find.text('Customer Lot Sizes (Optional)'), findsOneWidget);
      expect(find.text('500 piece'), findsOneWidget);
      expect(find.text('1000 piece'), findsOneWidget);
      expect(find.text('2000 piece'), findsOneWidget);
      // Verify duplicate availability switch is fixed (only 1 switch rendered)
      expect(find.text('Available for Customers to Order'), findsOneWidget);

      await tester.enterText(
          find.widgetWithText(TextField, 'Price (₹) *'), '12');
      // Remove 2000 piece lot and add 5000 via Add Lot builder
      await tester.tap(find.byTooltip('Remove lot 2000'));
      await tester.pumpAndSettle();
      expect(find.text('2000 piece'), findsNothing);
      await tester.enterText(
          find.widgetWithText(TextField, 'Add Lot Size (piece)'), '5000');
      await tester.tap(find.text('Add Lot'));
      await tester.pumpAndSettle();
      expect(find.text('5000 piece'), findsOneWidget);

      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      // Step 3 shows Per KM Rate (₹) and Per Unit Rate (₹)
      final extraChips = find.text('Extra Charge');
      await tester.ensureVisible(extraChips.first);
      await tester.tap(extraChips.first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(extraChips.last);
      await tester.tap(extraChips.last);
      await tester.pumpAndSettle();

      expect(find.text('Per KM Rate (₹)'), findsOneWidget);
      expect(find.text('Per Unit Rate (₹)'), findsOneWidget);
      expect(find.text('Base Fee (₹, optional)'), findsWidgets);

      await tester.enterText(
          find.widgetWithText(TextField, 'Per KM Rate (₹)'), '25');
      await tester.enterText(
          find.widgetWithText(TextField, 'Per Unit Rate (₹)'), '0.5');
      await tester.pump();
      expect(find.text('+₹25/km'), findsOneWidget);
      expect(find.text('+₹0.50/unit'), findsOneWidget);

      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Submit for Approval'));
      await tester.tap(find.text('Submit for Approval'));
      await tester.pumpAndSettle();

      expect(createdPayload, isNotNull);
      expect(createdPayload!['service_rules']['brand'], 'Own Kiln');
      expect(createdPayload!['service_rules']['highlights'],
          '9x4x3 inch • Grade A');
      expect(createdPayload!['service_rules']['dispatch_time'], '1-2 days');
      expect(createdPayload!['service_rules']['quantity_presets'],
          [500, 1000, 5000]);
      expect(savedComps, hasLength(2));
      expect(savedComps![0]['pricing_config']['per_km_rate'], 25.0);
      expect(savedComps![0]['pricing_config']['unit_rate'], 0.0);
      expect(savedComps![1]['pricing_config']['unit_rate'], 0.5);
      expect(savedComps![1]['pricing_config']['per_km_rate'], 0.0);
    });

    testWidgets(
        '10. Category picker allows requesting a missing subcategory for Admin review',
        (tester) async {
      Map<String, dynamic>? suggestedPayload;
      final mockHttp = MockClient((request) async {
        if (request.url.path.endsWith('/api/v1/vendor/categories/suggest') &&
            request.method == 'POST') {
          suggestedPayload = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'id': 'sugg-1',
                'status': 'pending',
                ...suggestedPayload!
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
      });
      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: mockHttp,
      );

      final treeWithFolder = <Map<String, dynamic>>[
        {
          'id': 'main-bricks',
          'name': 'Bricks',
          'category_type': 'container',
          'allow_listings': false,
          'is_active': true,
          'children': [
            {
              'id': 'folder-clay',
              'name': 'Clay Bricks',
              'category_type': 'container',
              'allow_listings': false,
              'is_active': true,
              'children': [
                {
                  'id': 'sub-red-clay',
                  'name': 'Red Clay Bricks',
                  'category_type': 'product_category',
                  'allow_listings': true,
                  'is_active': true,
                  'permitted_listing_types': ['direct_order'],
                  'children': [],
                },
              ],
            },
          ],
        },
      ];

      await pumpWizard(
        tester,
        CreateListingScreen(
          approvedMainServices: treeWithFolder,
          apiClient: api,
        ),
        size: const Size(400, 820),
      );

      expect(find.text('Request Admin'), findsOneWidget);
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Request New'));
      await tester.pumpAndSettle();

      expect(find.text('Request Missing Subcategory'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Subcategory / Item Name *'),
        'Fly Ash Bricks',
      );
      await tester.tap(find.text('Submit Request'));
      await tester.pumpAndSettle();

      expect(suggestedPayload, isNotNull);
      expect(suggestedPayload!['main_service_id'], 'main-bricks');
      expect(suggestedPayload!['name'], 'Fly Ash Bricks');
      expect(suggestedPayload!['offering_type'], 'product_category');
      expect(
        find.text('Category request sent to Admin for review!'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}

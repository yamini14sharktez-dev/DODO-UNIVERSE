import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/screens/provider/dynamic_form_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  final sampleHierarchy = [
    {
      'id': 'cat-bricks',
      'name': 'Bricks',
      'category_type': 'container',
      'children': [
        {
          'id': 'leaf-red-bricks',
          'name': 'Red Bricks',
          'category_type': 'direct_order',
          'booking_rules': {'regular_price': 10, 'pricing_unit': 'piece'},
        },
        {
          'id': 'leaf-flyash-bricks',
          'name': 'Fly Ash Bricks',
          'category_type': 'direct_order',
          'booking_rules': {'regular_price': 8, 'pricing_unit': 'piece'},
        },
      ],
    },
  ];

  ApiClient buildMockApi({
    void Function(Map<String, dynamic> payload)? onApply,
  }) {
    final mockHttp = MockClient((request) async {
      if (request.url.path.endsWith('/form')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'title': 'Construction Materials Qualification',
              'description': 'Verify business & select categories',
              'version': 2,
              'schema': {
                'fields': [
                  {
                    'id': 'years_exp',
                    'type': 'text',
                    'label': 'Years of Experience',
                    'required': true,
                  },
                ],
                'subcategories': sampleHierarchy,
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (request.url.path.endsWith('/permitted-components')) {
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {'items': []}
            }),
            200);
      }
      if (request.url.path == '/api/v1/vendor/services/apply') {
        if (onApply != null) {
          onApply(jsonDecode(request.body) as Map<String, dynamic>);
        }
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {'status': 'pending'}
            }),
            200);
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });

    return ApiClient(
      baseUrl: 'http://localhost:8080',
      httpClient: mockHttp,
      tokenStorage: InMemoryTokenStorage(),
    );
  }

  group('DynamicFormScreen Phase 2.2 Two-Step & Tri-State Selection', () {
    testWidgets(
        'Step 1 validation blocks Step 2; valid Step 1 advances to Step 2 without listing customization',
        (tester) async {
      final api = buildMockApi();
      await tester.pumpWidget(
        MaterialApp(
          home: DynamicFormScreen(
            service: {
              'id': 'svc-const',
              'name': 'Construction Materials',
              'children': sampleHierarchy,
            },
            onSubmitted: () {},
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Starts on Step 1
      expect(find.text('Step 1: Service Verification & Documents'),
          findsOneWidget);
      expect(
          find.text('Want to see services predefined by DODO?'), findsNothing);

      // Attempt to advance without filling required field
      await tester.ensureVisible(find.text('Continue to Categories'));
      await tester.tap(find.text('Continue to Categories'));
      await tester.pumpAndSettle();

      expect(find.text('Years of Experience is required'), findsOneWidget);
      expect(find.text('Step 1: Service Verification & Documents'),
          findsOneWidget);

      // Fill required Step 1 field and advance to Step 2
      await tester.enterText(find.byType(TextFormField).first, '8');
      await tester.ensureVisible(find.text('Continue to Categories'));
      await tester.tap(find.text('Continue to Categories'));
      await tester.pumpAndSettle();

      expect(find.text('Step 2: Select Categories & Subcategories'),
          findsOneWidget);
      expect(find.text('Bricks'), findsOneWidget);
      expect(find.text('Red Bricks'), findsOneWidget);
      expect(find.text('Fly Ash Bricks'), findsOneWidget);
      expect(find.text('Customize Price & MOQ'), findsNothing);
      expect(find.text('Customize Listing Terms'), findsNothing);
    });

    testWidgets(
        'Parent-child tri-state selection toggles descendants and preserves state across Back/Continue',
        (tester) async {
      Map<String, dynamic>? submittedPayload;
      final api = buildMockApi(onApply: (p) => submittedPayload = p);

      await tester.pumpWidget(
        MaterialApp(
          home: DynamicFormScreen(
            service: {
              'id': 'svc-const',
              'name': 'Construction Materials',
              'children': sampleHierarchy,
            },
            onSubmitted: () {},
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, '5');
      await tester.ensureVisible(find.text('Continue to Categories'));
      await tester.tap(find.text('Continue to Categories'));
      await tester.pumpAndSettle();

      // Checkboxes in tree: [0]=Bricks (parent), [1]=Red Bricks, [2]=Fly Ash Bricks
      final checkboxes = find.byType(Checkbox);
      expect(checkboxes, findsNWidgets(3));

      // 1. Tap parent 'Bricks' -> checks both children
      await tester.ensureVisible(checkboxes.at(0));
      await tester.tap(checkboxes.at(0));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(checkboxes.at(0)).value, true);
      expect(tester.widget<Checkbox>(checkboxes.at(1)).value, true);
      expect(tester.widget<Checkbox>(checkboxes.at(2)).value, true);

      // 2. Uncheck 'Fly Ash Bricks' -> parent 'Bricks' becomes indeterminate (null)
      await tester.ensureVisible(checkboxes.at(2));
      await tester.tap(checkboxes.at(2));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(checkboxes.at(0)).value, isNull);
      expect(tester.widget<Checkbox>(checkboxes.at(1)).value, true);
      expect(tester.widget<Checkbox>(checkboxes.at(2)).value, false);
      expect(find.text('Partially selected'), findsWidgets);

      // 3. Go back to Step 1 and return to Step 2 -> state preserved
      await tester.ensureVisible(find.text('Back to Step 1'));
      await tester.tap(find.text('Back to Step 1'));
      await tester.pumpAndSettle();
      expect(find.text('5'), findsOneWidget);

      await tester.ensureVisible(find.text('Continue to Categories'));
      await tester.tap(find.text('Continue to Categories'));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(checkboxes.at(0)).value, isNull);
      expect(tester.widget<Checkbox>(checkboxes.at(1)).value, true);

      // 4. Submit -> sends selected_subcategories without customized_listings
      await tester.ensureVisible(find.text('Submit Service Qualification'));
      await tester.tap(find.text('Submit Service Qualification'));
      await tester.pumpAndSettle();

      expect(submittedPayload, isNotNull);
      expect(submittedPayload!['status'], 'pending');
      final sData = submittedPayload!['submitted_data'] as Map<String, dynamic>;
      expect(sData['years_exp'], '5');
      expect(sData['selected_subcategories'], ['leaf-red-bricks']);
      expect(sData.containsKey('customized_listings'), isFalse);
    });

    testWidgets(
        'Restores saved Step 1 values and Step 2 selected_subcategories from existing draft',
        (tester) async {
      final api = buildMockApi();
      await tester.pumpWidget(
        MaterialApp(
          home: DynamicFormScreen(
            service: {
              'id': 'svc-const',
              'name': 'Construction Materials',
              'children': sampleHierarchy,
            },
            existingApplication: const {
              'status': 'draft',
              'submitted_data': {
                'years_exp': '12',
                'selected_subcategories': ['leaf-flyash-bricks'],
              },
              'documents': [],
            },
            onSubmitted: () {},
            apiClient: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1 restored
      expect(find.text('12'), findsOneWidget);
      expect(find.text('Step 2: Categories (1)'), findsOneWidget);

      // Advance to Step 2 -> Fly Ash Bricks restored & parent Bricks indeterminate
      await tester.ensureVisible(find.text('Continue to Categories'));
      await tester.tap(find.text('Continue to Categories'));
      await tester.pumpAndSettle();

      final checkboxes = find.byType(Checkbox);
      expect(tester.widget<Checkbox>(checkboxes.at(0)).value, isNull);
      expect(tester.widget<Checkbox>(checkboxes.at(1)).value, false);
      expect(tester.widget<Checkbox>(checkboxes.at(2)).value, true);
    });
  });
}

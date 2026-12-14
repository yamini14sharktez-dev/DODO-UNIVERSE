import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/screens/provider/global_registration_screen.dart';

void main() {
  group('GlobalRegistrationScreen - Dynamic Form Loading & Rendering Tests',
      () {
    testWidgets('Loads published Admin form and renders all fields dynamically',
        (tester) async {
      // Mock published global form with custom fields
      final mockResponse = {
        'success': true,
        'data': {
          'id': 'f5c4dda1-17ef-474f-b681-079b82a303e8',
          'form_type': 'global_vendor_registration',
          'title': 'Vendor Registration Form',
          'status': 'published',
          'version': 2,
          'schema': {
            'fields': [
              {
                'id': 'legal_name',
                'type': 'text',
                'label': ' Person Name',
                'required': true,
                'placeholder': 'e.g. Acme Tech Solutions LLP',
              },
              {
                'id': 'business_name',
                'type': 'text',
                'label': 'Brand / Trade Display Name',
                'required': true,
                'placeholder': 'e.g. Acme Express',
              },
              {
                'id': 'business_type',
                'type': 'dropdown',
                'label': 'Business Constitution',
                'options': [
                  'Individual / Freelancer',
                  'Proprietorship',
                  'Partnership Firm',
                  'LLP',
                  'Private Limited',
                ],
                'required': true,
              },
              {
                'id': 'operating_address',
                'type': 'textarea',
                'label': 'Operating Headquarters / Street Address',
                'required': true,
              },
              {
                'id': 'kyc_document',
                'type': 'file_upload',
                'label': 'Business Registration / KYC Document',
                'required': false,
              },
              {
                'id': 'field_1795164471913',
                'type': 'text',
                'label': 'Custom Field 11',
                'required': false,
              },
            ],
          },
        },
      };

      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/vendor/global-form') {
          return http.Response(
            jsonEncode(mockResponse),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{"success": false}', 404);
      });

      SharedPreferences.setMockInitialValues({});

      final apiClient = ApiClient(
        baseUrl: 'http://localhost:8080',
        httpClient: mockClient,
        tokenStorage: InMemoryTokenStorage(),
      );
      GoAuthService.instance = GoAuthService(apiClient: apiClient);

      await tester.pumpWidget(
        MaterialApp(
          home: GlobalRegistrationScreen(
            onSaved: () {},
          ),
        ),
      );

      // Await form load
      await tester.pump();
      await tester.pumpAndSettle();

      // Verify dynamic title
      expect(find.text('Vendor Registration Form'), findsWidgets);

      // Verify dynamic fields from Admin Form Builder appear
      expect(find.textContaining('Person Name'), findsWidgets);
      expect(find.textContaining('Brand / Trade Display Name'), findsWidgets);
      expect(find.textContaining('Business Constitution'), findsWidgets);
      expect(
          find.textContaining('Shop Location & Delivery Area'), findsWidgets);
      expect(find.textContaining('Custom Field 11'), findsWidgets);
      expect(find.textContaining('KYC Document'), findsWidgets);

      // Verify Save Draft and Submit buttons exist
      expect(find.text('Save Incomplete Draft'), findsOneWidget);
      expect(find.text('Submit Application'), findsOneWidget);
    });
  });
}

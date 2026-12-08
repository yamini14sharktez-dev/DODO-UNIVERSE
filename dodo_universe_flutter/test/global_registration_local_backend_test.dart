import 'dart:convert';
import 'dart:io';

import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/screens/provider/global_registration_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const backendUrl = String.fromEnvironment('DODO_LOCAL_BACKEND_URL');

  testWidgets(
    'GlobalRegistrationScreen saves draft and submits registration against local Go backend',
    (tester) async {
      if (backendUrl.isEmpty) {
        return;
      }

      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() {
        HttpOverrides.global = previousOverrides;
      });

      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final tokenStorage = InMemoryTokenStorage();
      final apiClient = ApiClient(
        baseUrl: backendUrl,
        tokenStorage: tokenStorage,
      );

      // Setup test data in the local Go backend using real HTTP requests
      await tester.runAsync(() async {
        final rawClient = http.Client();
        try {
          // 1. Login as default dev admin and publish the Global Vendor Registration Form
          final adminLoginRes = await rawClient.post(
            Uri.parse('$backendUrl/api/v1/admin/auth/login'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'identifier': 'admin@dodouniverse.com',
              'password': 'Admin@123456!',
            }),
          );
          expect(adminLoginRes.statusCode, 200,
              reason: 'Admin login failed: ${adminLoginRes.body}');
          final adminLoginJson =
              jsonDecode(adminLoginRes.body) as Map<String, dynamic>;
          final adminToken =
              (adminLoginJson['data'] as Map<String, dynamic>)['access_token']
                  as String;

          final publishFormRes = await rawClient.post(
            Uri.parse('$backendUrl/api/v1/admin/forms/global'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $adminToken',
            },
            body: jsonEncode({
              'title': 'Global Vendor Registration Form',
              'status': 'published',
              'version': 2,
              'schema': {
                'fields': [
                  {
                    'id': 'legal_name',
                    'type': 'text',
                    'label': 'Legal Name',
                    'required': true,
                    'placeholder': 'Enter legal name',
                  },
                  {
                    'id': 'business_name',
                    'type': 'text',
                    'label': 'Business Name',
                    'required': true,
                    'placeholder': 'Enter business name',
                  },
                  {
                    'id': 'business_type',
                    'type': 'dropdown',
                    'label': 'Business Type',
                    'options': [
                      'Individual / Freelancer',
                      'Proprietorship',
                      'Private Limited',
                    ],
                    'required': true,
                  },
                  {
                    'id': 'contact_phone',
                    'type': 'text',
                    'label': 'Contact Phone',
                    'required': true,
                    'placeholder': 'Enter contact phone',
                  },
                  {
                    'id': 'contact_email',
                    'type': 'text',
                    'label': 'Contact Email',
                    'required': false,
                    'placeholder': 'Enter contact email',
                  },
                  {
                    'id': 'pan_number',
                    'type': 'text',
                    'label': 'PAN Number',
                    'required': false,
                    'placeholder': 'Enter PAN number',
                  },
                ],
              },
            }),
          );
          expect(publishFormRes.statusCode, 200,
              reason: 'Form publish failed: ${publishFormRes.body}');

          // 2. Register a fresh vendor user via auth OTP flow
          final uniqueSuffix =
              DateTime.now().millisecondsSinceEpoch % 10000000;
          final mobile =
              '98${uniqueSuffix.toString().padLeft(8, '0')}';
          final email = 'vendor_$uniqueSuffix@example.com';

          final sendOtpRes = await rawClient.post(
            Uri.parse('$backendUrl/api/v1/auth/register/send-otp'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'full_name': 'Local Test Vendor',
              'mobile_number': mobile,
              'email': email,
            }),
          );
          expect(sendOtpRes.statusCode, 200,
              reason: 'send-otp failed: ${sendOtpRes.body}');

          final verifyMobileRes = await rawClient.post(
            Uri.parse('$backendUrl/api/v1/auth/register/verify-mobile'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'mobile_number': mobile,
              'otp': '123456',
              'full_name': 'Local Test Vendor',
              'email': email,
            }),
          );
          expect(verifyMobileRes.statusCode, 200,
              reason: 'verify-mobile failed: ${verifyMobileRes.body}');
          final verifyMobileJson =
              jsonDecode(verifyMobileRes.body) as Map<String, dynamic>;
          final regToken = (verifyMobileJson['data']
              as Map<String, dynamic>)['registration_token'] as String;

          final verifyEmailRes = await rawClient.post(
            Uri.parse('$backendUrl/api/v1/auth/register/verify-email'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'registration_token': regToken,
              'email': email,
              'otp': '123456',
            }),
          );
          expect(verifyEmailRes.statusCode, 200,
              reason: 'verify-email failed: ${verifyEmailRes.body}');
          final verifyEmailJson =
              jsonDecode(verifyEmailRes.body) as Map<String, dynamic>;
          final authData = verifyEmailJson['data'] as Map<String, dynamic>;
          final tokens = authData['tokens'] as Map<String, dynamic>;
          await tokenStorage.saveTokens(
            accessToken: tokens['access_token'] as String,
            refreshToken: tokens['refresh_token'] as String,
          );
        } finally {
          rawClient.close();
        }
      });

      var savedCallbackCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: GlobalRegistrationScreen(
            apiClient: apiClient,
            onSaved: () => savedCallbackCount++,
          ),
        ),
      );

      // Allow real HTTP GET /api/v1/vendor/global-form to complete
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Global Vendor Registration Form'), findsWidgets);

      // Fill dynamic form fields via Flutter TextFormFields
      Future<void> enterByHint(String hint, String value) async {
        final finder = find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.decoration?.hintText == hint,
        );
        expect(finder, findsOneWidget, reason: 'Field with hint "$hint" not found');
        await tester.ensureVisible(finder);
        await tester.enterText(finder, value);
        await tester.pump();
      }

      await enterByHint('Enter legal name', 'Sri Sai Enterprises');
      await enterByHint('Enter business name', 'Sri Sai Builders');
      await enterByHint('Enter contact phone', '+919876543210');
      await enterByHint('Enter contact email', 'srisai@example.com');
      await enterByHint('Enter PAN number', 'ABCDE1234F');

      // 3. Tap "Save Incomplete Draft" and verify backend draft persistence
      final draftBtn = find.text('Save Incomplete Draft');
      await tester.ensureVisible(draftBtn);
      await tester.tap(draftBtn);
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();

      expect(find.text('Registration draft saved successfully!'), findsOneWidget);
      expect(savedCallbackCount, 1);

      final draftStatus = await tester.runAsync(() async {
        return await apiClient.getGlobalVendorStatus() as Map<String, dynamic>;
      });
      expect(draftStatus?['status'], 'draft');
      expect(draftStatus?['legal_name'], 'Sri Sai Enterprises');
      expect(draftStatus?['business_name'], 'Sri Sai Builders');

      // 4. Tap "Submit Application" and verify final submission + retrieval
      final submitBtn = find.text('Submit Application');
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();

      expect(
        find.text('Global Vendor Registration submitted for admin approval!'),
        findsOneWidget,
      );
      expect(savedCallbackCount, 2);

      final submittedStatus = await tester.runAsync(() async {
        return await apiClient.getGlobalVendorStatus() as Map<String, dynamic>;
      });
      expect(submittedStatus?['legal_name'], 'Sri Sai Enterprises');
      expect(submittedStatus?['business_name'], 'Sri Sai Builders');
      expect(submittedStatus?['contact_phone'], '+919876543210');
      expect(submittedStatus?['contact_email'], 'srisai@example.com');
      expect(submittedStatus?['pan_number'], 'ABCDE1234F');
      expect(submittedStatus?['status'], isNot('draft'));
    },
  );
}

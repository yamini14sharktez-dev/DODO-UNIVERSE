import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/screens/provider/global_registration_screen.dart';
import 'package:dodo_universe/screens/provider/provider_gate_screen.dart';
import 'package:dodo_universe/screens/provider/vendor_hub_screen.dart';
import 'package:dodo_universe/screens/provider/widgets/location_picker_with_radius.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<ApiClient> buildMockVendorStatusClient({
    required Map<String, dynamic> Function() currentRegistration,
  }) async {
    final tokenStorage = InMemoryTokenStorage();
    await tokenStorage.saveTokens(
      accessToken: 'test-access-token',
      refreshToken: 'test-refresh-token',
    );

    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/v1/vendor/global-status')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': currentRegistration(),
          }),
          200,
        );
      }
      if (path.endsWith('/api/v1/vendor/services/applications') ||
          path.endsWith('/api/v1/vendor/services/available') ||
          path.endsWith('/api/v1/vendor/listings') ||
          path.endsWith('/api/v1/vendor/listings/update-requests') ||
          path.endsWith('/api/v1/notifications') ||
          path.endsWith('/api/v1/notifications/unread-count') ||
          path.endsWith('/api/v1/vendor/orders/incoming')) {
        return http.Response(jsonEncode({'success': true, 'data': []}), 200);
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });

    return ApiClient(
      baseUrl: 'http://localhost:8080',
      tokenStorage: tokenStorage,
      httpClient: mockHttp,
    );
  }

  void setViewport(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
  }

  void resetViewport(WidgetTester tester) {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  }

  testWidgets(
      'ProviderGateScreen renders refined Stage 1, 2-col desktop & stacked mobile layout with real profile & OpenStreetMap data',
      (tester) async {
    final registration = <String, dynamic>{
      'id': 'reg-1',
      'status': 'pending_review',
      'business_name': 'Sri Sai Infra Materials',
      'legal_name': 'Sri Sai Infra Materials Pvt Ltd',
      'business_type': 'pvt_ltd',
      'contact_phone': '9876543210',
      'contact_email': 'contact@srisaiinfra.in',
      'business_address': {
        'shop_building': 'Plot 18, Timber Yard',
        'street': 'Madhapur Main Road',
        'city': 'Hyderabad',
        'state': 'Telangana',
        'pin_code': '500081',
        'country': 'India',
        'latitude': 17.4486,
        'longitude': 78.3908,
        'coverage_radius_km': 20.0,
      },
    };

    final client = await buildMockVendorStatusClient(
      currentRegistration: () => registration,
    );
    GoAuthService.instance = GoAuthService(apiClient: client);

    for (final size in const [
      Size(1440, 900),
      Size(768, 1024),
      Size(375, 812),
    ]) {
      setViewport(tester, size);
      addTearDown(() => resetViewport(tester));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ProviderGateScreen(key: ValueKey('gate-${size.width}')),
        ),
      );
      await tester.pumpAndSettle();

      // Stage 1 banner + concise badge without old descriptive paragraph
      expect(find.text('Business Registration Submitted'), findsOneWidget);
      expect(find.text('Pending Admin Approval'), findsOneWidget);
      expect(
        find.textContaining('Your business identity, legal credentials'),
        findsNothing,
      );

      // Profile details
      expect(find.text('Your Business Details'), findsOneWidget);
      expect(find.text('Business Name'), findsOneWidget);
      expect(find.text('Owner / Legal Name'), findsOneWidget);
      expect(find.text('Business Type'), findsOneWidget);
      expect(find.text('Shop Address'), findsOneWidget);
      expect(find.text('Sri Sai Infra Materials'), findsOneWidget);
      expect(find.text('Sri Sai Infra Materials Pvt Ltd'), findsOneWidget);
      expect(find.text('PVT LTD'), findsOneWidget);
      expect(find.text('9876543210'), findsOneWidget);
      expect(find.text('contact@srisaiinfra.in'), findsOneWidget);
      expect(
        find.text(
          'Plot 18, Timber Yard, Madhapur Main Road, Hyderabad, Telangana - 500081, India',
        ),
        findsOneWidget,
      );

      // Map card + real radius + real GPS + OSM attribution without old subtitle
      expect(
          find.text('Operating Location & Service Coverage'), findsOneWidget);
      expect(find.text('Serving 20.0 KM Radius'), findsOneWidget);
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
      expect(find.text('GPS: 17.4486° N, 78.3908° E'), findsOneWidget);
      expect(
        find.textContaining('Live OpenStreetMap view showing'),
        findsNothing,
      );

      // Layout check: side-by-side on desktop (1440), stacked vertically on tablet (768) & mobile (375)
      final profileRect = tester.getRect(find.text('Your Business Details'));
      final mapRect =
          tester.getRect(find.text('Operating Location & Service Coverage'));
      if (size.width >= 1024) {
        expect(profileRect.left < mapRect.left, isTrue);
        expect((profileRect.top - mapRect.top).abs() < 10, isTrue);
      } else {
        expect(profileRect.top < mapRect.top, isTrue);
      }

      // Stage 2 card without old descriptive paragraph
      expect(
          find.text('Stage 2: Main Services Access (Locked)'), findsOneWidget);
      expect(find.text('Check Approval Status'), findsOneWidget);
      expect(
        find.textContaining('Access to Main Services, service qualifications'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    }

    // Check Approval Status unlocks Stage 2 once Admin approves backend status
    registration['status'] = 'approved';
    await tester.ensureVisible(find.text('Check Approval Status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check Approval Status'));
    await tester.pumpAndSettle();
    expect(find.byType(VendorHubScreen), findsOneWidget);
  });

  testWidgets(
      'ProviderGateScreen does not fabricate GPS coordinates or coverage radius when missing',
      (tester) async {
    final registration = <String, dynamic>{
      'id': 'reg-2',
      'status': 'submitted',
      'business_name': 'Deccan Bricks Co',
      'business_type': 'proprietorship',
      'business_address': {
        'city': 'Secunderabad',
      },
    };

    final client = await buildMockVendorStatusClient(
      currentRegistration: () => registration,
    );
    GoAuthService.instance = GoAuthService(apiClient: client);
    setViewport(tester, const Size(1280, 900));
    addTearDown(() => resetViewport(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const ProviderGateScreen(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Deccan Bricks Co'), findsOneWidget);
    expect(find.text('Registered coordinates unavailable'), findsOneWidget);
    expect(find.textContaining('17.4401'), findsNothing);
    expect(find.textContaining('5.0 KM Radius'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Phase 4: GlobalRegistrationScreen preserves draft/rejected/correction data with single unified header',
      (tester) async {
    final mockHttp = MockClient((request) async {
      if (request.url.path.endsWith('/vendor/global-form')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'title': 'Register Your Business',
              'version': 2,
              'schema': {
                'fields': [
                  {
                    'id': 'business_name',
                    'label': 'Business Name',
                    'type': 'text',
                    'required': true,
                  },
                  {
                    'id': 'contact_phone',
                    'label': 'Contact Phone',
                    'type': 'text',
                    'required': true,
                  },
                ],
              },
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

    setViewport(tester, const Size(1280, 900));
    addTearDown(() => resetViewport(tester));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GlobalRegistrationScreen(
            isEmbedded: true,
            apiClient: api,
            onSaved: () {},
            initialData: const {
              'status': 'rejected',
              'business_name': 'Yamini Brick Works',
              'contact_phone': '9876543210',
              'rejection_reason': 'PAN image is blurry',
              'correction_notes': 'Re-upload clear PAN scan',
              'documents': [
                {
                  'doc_type': 'pan_card',
                  'url': 'https://example.com/pan.pdf',
                  'filename': 'pan.pdf',
                },
              ],
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Single unified header (no duplicate _formTitle and no "Published Version v2")
    expect(find.text('Register Your Business'), findsOneWidget);
    expect(find.textContaining('Published Version'), findsNothing);
    expect(find.text('Save Draft'), findsOneWidget);

    // Rejection & correction banners preserved
    expect(find.text('Registration Needs Correction'), findsOneWidget);
    expect(find.text('Reason: PAN image is blurry'), findsOneWidget);
    expect(find.text('Changes Requested'), findsOneWidget);
    expect(find.text('Notes: Re-upload clear PAN scan'), findsOneWidget);

    // Existing entered business details preserved
    expect(find.text('Yamini Brick Works'), findsOneWidget);
    expect(find.text('9876543210'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Phase 4: LocationPickerWithRadius renders cleanly at 360px, 400px, and 1280px and preserves address payload',
      (tester) async {
    Map<String, dynamic>? latestPayload;

    for (final width in const [360.0, 400.0, 1280.0]) {
      setViewport(tester, Size(width, 900));
      addTearDown(() => resetViewport(tester));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LocationPickerWithRadius(
                key: ValueKey('loc-$width'),
                initialAddress: const {
                  'street': 'Madhapur Main Road',
                  'city': 'Hyderabad',
                  'state': 'Telangana',
                  'pin_code': '500081',
                  'latitude': 17.4486,
                  'longitude': 78.3908,
                  'coverage_radius_km': 15.0,
                },
                onAddressChanged: (val) => latestPayload = val,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Shop Location & Delivery Area'), findsOneWidget);
      expect(
        find.text(
            'Search your address or move the pin to set where you operate.'),
        findsOneWidget,
      );
      expect(find.text('Current Location'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final searchRect = tester.getRect(find.byType(TextField).first);
      final btnRect = tester.getRect(find.text('Current Location'));
      if (width < 460) {
        expect(btnRect.top >= searchRect.bottom - 2, isTrue);
      } else {
        expect(btnRect.left > searchRect.right - 2, isTrue);
      }
    }

    await tester.tap(find.text('Current Location'));
    await tester.pumpAndSettle();
    expect(latestPayload, isNotNull);
    expect(latestPayload!['latitude'], closeTo(17.4401, 0.001));
    expect(latestPayload!['longitude'], closeTo(78.3489, 0.001));
    expect(latestPayload!['coverage_radius_km'], 15.0);
  });
}

import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/screens/provider/dynamic_form_screen.dart';
import 'package:dodo_universe/screens/provider/service_selection_screen.dart';
import 'package:dodo_universe/screens/provider/vendor_hub_screen.dart';
import 'package:dodo_universe/screens/provider/vendor_listings_screen.dart';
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

  Future<ApiClient> buildMockTradeAccessClient() async {
    final tokenStorage = InMemoryTokenStorage();
    await tokenStorage.saveTokens(
      accessToken: 'vendor-token',
      refreshToken: 'vendor-refresh',
    );

    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/v1/vendor/services/available')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {
                'id': 'svc-bricks',
                'name': 'Bricks',
                'icon_url':
                    'https://swivkawtnqymvymjxlpl.supabase.co/storage/v1/object/public/marketplace-images/admin/categories/bricks.webp',
                'booking_rules': {
                  'image_url':
                      'https://swivkawtnqymvymjxlpl.supabase.co/storage/v1/object/public/marketplace-images/admin/categories/bricks.webp',
                },
                'category_type': 'container',
                'is_active': true,
              },
              {
                'id': 'svc-cement',
                'name': 'Cement',
                'icon_url': '',
                'booking_rules': {
                  'image_url':
                      'https://swivkawtnqymvymjxlpl.supabase.co/storage/v1/object/public/marketplace-images/admin/categories/cement.jpg',
                },
                'category_type': 'container',
                'is_active': true,
              },
              {
                'id': 'svc-labour',
                'name': 'Labour',
                'icon_url': '',
                'booking_rules': {},
                'category_type': 'container',
                'is_active': true,
              },
            ],
          }),
          200,
        );
      }
      if (path.endsWith('/api/v1/vendor/services/applications')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {
                'id': 'app-bricks',
                'category_id': 'svc-bricks',
                'status': 'approved',
              },
              {
                'id': 'app-cement',
                'category_id': 'svc-cement',
                'status': 'pending',
              },
            ],
          }),
          200,
        );
      }
      if (path.contains('/api/v1/vendor/services/') && path.endsWith('/form')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {'fields': []},
          }),
          200,
        );
      }
      if (path.endsWith('/api/v1/vendor/listings') ||
          path.endsWith('/api/v1/vendor/listings/update-requests') ||
          path.endsWith('/api/v1/notifications')) {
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
      'Trade Access renders real Main Service images, fallback, statuses, and compact responsive layouts',
      (tester) async {
    final client = await buildMockTradeAccessClient();
    GoAuthService.instance = GoAuthService(apiClient: client);

    final registration = <String, dynamic>{
      'id': 'reg-1',
      'status': 'approved',
      'business_name': 'Yamini Traders',
      'legal_name': 'Yamini Building Materials Pvt Ltd',
    };

    for (final size in const [
      Size(1440, 900),
      Size(768, 1024),
      Size(400, 844),
      Size(375, 812),
    ]) {
      setViewport(tester, size);
      addTearDown(() => resetViewport(tester));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceSelectionScreen(
            key: ValueKey('trade-access-${size.width}'),
            globalRegistration: registration,
            onStatusChanged: () {},
            isEmbedded: true,
            apiClient: client,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Compact Global Vendor Approved banner (no explanatory clutter)
      expect(find.text('Yamini Traders'), findsOneWidget);
      expect(find.text('Verified Seller'), findsOneWidget);
      expect(
        find.textContaining('You are authorized to apply'),
        findsNothing,
      );

      // 2 network images (icon_url & booking_rules.image_url) + fallback icon for Labour
      expect(find.byType(Image), findsNWidgets(2));
      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      final urls =
          images.map((img) => (img.image as NetworkImage).url).toList();
      expect(
        urls.any((u) => u.endsWith('/bricks.webp')),
        isTrue,
      );
      expect(
        urls.any((u) => u.endsWith('/cement.jpg')),
        isTrue,
      );
      // Labour has no URL -> neutral CategoryVisuals.iconForName('Labour') placeholder;
      // Bricks/Cement fail HTTP 400 in widget tests -> verify errorBuilder fallback icons too.
      expect(find.byIcon(Icons.category_rounded), findsOneWidget);
      expect(find.byIcon(Icons.view_module_rounded), findsOneWidget);
      expect(find.byIcon(Icons.inventory_2_rounded), findsOneWidget);

      final isMobile = size.width < 600;

      // Status badges & actions without internal dividers
      expect(find.text('Bricks'), findsOneWidget);
      expect(find.text('Approved'), findsOneWidget);
      expect(
        find.text(isMobile ? 'Manage' : 'Manage Items'),
        findsOneWidget,
      );

      expect(find.text('Cement'), findsOneWidget);
      expect(find.text('Waiting Approval'), findsOneWidget);
      expect(
        find.text(isMobile ? 'View' : 'View Status'),
        findsOneWidget,
      );

      expect(find.text('Labour'), findsOneWidget);
      expect(find.text('Not Joined'), findsOneWidget);
      expect(find.text('Apply'), findsOneWidget);

      expect(find.byType(Divider), findsNothing);

      final bricksRect = tester.getRect(find.text('Bricks'));
      final cementRect = tester.getRect(find.text('Cement'));
      final labourRect = tester.getRect(find.text('Labour'));

      if (isMobile) {
        // Compact horizontal row cards on mobile (<600px)
        expect(find.byType(GridView), findsNothing);
        expect(find.byType(ListView), findsOneWidget);
        expect(bricksRect.top < cementRect.top, isTrue);
        expect(cementRect.top < labourRect.top, isTrue);
        // Compact card height (~88-90px) + ~10px spacing => vertical delta <= 115px
        expect(cementRect.top - bricksRect.top, lessThan(115));
      } else {
        // Compact grid on tablet (2-3 cols) and desktop (4 cols)
        final grid = tester.widget<GridView>(find.byType(GridView));
        final delegate =
            grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
        if (size.width >= 1024) {
          expect(delegate.crossAxisCount, 4);
          expect(delegate.mainAxisExtent, inInclusiveRange(225, 240));
          expect((bricksRect.top - cementRect.top).abs() < 1, isTrue);
          expect((cementRect.top - labourRect.top).abs() < 1, isTrue);
        } else {
          expect(delegate.crossAxisCount, 2);
          expect(delegate.mainAxisExtent, inInclusiveRange(225, 240));
          expect((bricksRect.top - cementRect.top).abs() < 1, isTrue);
          expect(labourRect.top > bricksRect.top, isTrue);
        }
      }

      expect(tester.takeException(), isNull);
    }

    // Verify navigation on desktop viewport: Apply Now -> DynamicFormScreen,
    // Manage Products & Pricing -> VendorListingsScreen
    setViewport(tester, const Size(1280, 900));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: ServiceSelectionScreen(
          key: const ValueKey('trade-access-nav'),
          globalRegistration: registration,
          onStatusChanged: () {},
          isEmbedded: true,
          apiClient: client,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Apply'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.byType(DynamicFormScreen), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Manage Items'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage Items'));
    await tester.pumpAndSettle();
    expect(find.byType(VendorListingsScreen), findsOneWidget);
  });

  testWidgets('VendorHubScreen Trade Access tab displays 4-column desktop grid',
      (tester) async {
    final client = await buildMockTradeAccessClient();
    GoAuthService.instance = GoAuthService(apiClient: client);
    setViewport(tester, const Size(1440, 900));
    addTearDown(() => resetViewport(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: VendorHubScreen(
          globalRegistration: const {
            'business_name': 'Yamini Traders',
            'status': 'approved',
          },
          onStatusChanged: () {},
          apiClient: client,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Categories'));
    await tester.pumpAndSettle();

    final grid = tester.widget<GridView>(find.byType(GridView));
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 4);
    expect(delegate.mainAxisExtent, inInclusiveRange(225, 240));
    expect(find.text('Bricks'), findsOneWidget);
    expect(find.text('Cement'), findsOneWidget);
    expect(find.text('Labour'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Approved vendor can view and submit Request Subcategory from Categories screen on mobile',
      (tester) async {
    Map<String, dynamic>? submittedPayload;
    final suggestions = <Map<String, dynamic>>[
      {
        'id': 'sugg-existing',
        'name': 'Hollow Concrete Blocks',
        'main_service_name': 'Bricks',
        'offering_type': 'product_category',
        'status': 'pending',
      },
    ];
    final tokenStorage = InMemoryTokenStorage();
    await tokenStorage.saveTokens(
      accessToken: 'vendor-token',
      refreshToken: 'vendor-refresh',
    );
    final client = ApiClient(
      baseUrl: 'http://localhost:8080',
      tokenStorage: tokenStorage,
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/api/v1/vendor/services/available')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': [
                {
                  'id': 'svc-bricks',
                  'name': 'Bricks',
                  'category_type': 'container',
                  'is_active': true,
                  'children': [],
                },
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/api/v1/vendor/services/applications')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': [
                {
                  'id': 'app-bricks',
                  'category_id': 'svc-bricks',
                  'status': 'approved',
                },
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/api/v1/vendor/categories/suggestions')) {
          return http.Response(
            jsonEncode({'success': true, 'data': suggestions}),
            200,
          );
        }
        if (path.endsWith('/api/v1/vendor/categories/suggest') &&
            request.method == 'POST') {
          submittedPayload = jsonDecode(request.body) as Map<String, dynamic>;
          suggestions.insert(0, {
            'id': 'sugg-new',
            'main_service_name': 'Bricks',
            'status': 'pending',
            ...submittedPayload!,
          });
          return http.Response(
            jsonEncode({'success': true, 'data': suggestions.first}),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
      }),
    );

    setViewport(tester, const Size(400, 820));
    addTearDown(() => resetViewport(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ServiceSelectionScreen(
            globalRegistration: const {
              'business_name': 'Yamini Traders',
              'status': 'approved',
            },
            onStatusChanged: () {},
            isEmbedded: true,
            apiClient: client,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Request Subcategory'), findsOneWidget);
    await tester.tap(find.text('Request Subcategory'));
    await tester.pumpAndSettle();

    expect(find.text('Subcategory Requests'), findsOneWidget);
    expect(find.text('Hollow Concrete Blocks'), findsOneWidget);

    await tester.tap(find.text('Request New'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Subcategory / Item Name *'),
      'Wirecut Clay Bricks',
    );
    await tester.tap(find.text('Submit Request'));
    await tester.pumpAndSettle();

    expect(submittedPayload, isNotNull);
    expect(submittedPayload!['main_service_id'], 'svc-bricks');
    expect(submittedPayload!['name'], 'Wirecut Clay Bricks');
    expect(submittedPayload!['offering_type'], 'product_category');
    expect(find.text('Wirecut Clay Bricks'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

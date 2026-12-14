import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/auth_service.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/core/widgets/marketplace_footer.dart';
import 'package:dodo_universe/screens/home_screen.dart';
import 'package:dodo_universe/screens/orders/order_details_screen.dart';
import 'package:dodo_universe/screens/orders/order_dynamic_tracking_screen.dart';

class _TestAuthService implements IAuthService {
  final User _user = const User(
    id: 'test-uid',
    appMetadata: {},
    userMetadata: {'full_name': 'Test User'},
    aud: 'authenticated',
    createdAt: '2026-01-01T00:00:00Z',
    phone: '+919999999999',
    email: 'test@example.com',
  );
  final StreamController<AuthState> _controller =
      StreamController<AuthState>.broadcast();

  @override
  User? get currentUser => _user;

  @override
  Session? get currentSession => null;

  @override
  Stream<AuthState> get onAuthStateChange => _controller.stream;

  @override
  Future<void> signOut() async {}

  @override
  bool isRegistrationComplete([User? user]) => true;

  @override
  Future<bool> getTrustedRegistrationStatus([User? user]) async => true;

  @override
  Future<AuthResult> sendRegistrationMobileOtp({
    required String fullName,
    required String mobileNumber,
    String? email,
  }) async =>
      const AuthResult.success();

  @override
  Future<AuthResult> verifyRegistrationMobileOtp({
    required String mobileNumber,
    required String otp,
  }) async =>
      const AuthResult.success();

  @override
  Future<AuthResult> attachEmail({required String email}) async =>
      const AuthResult.success();

  @override
  Future<AuthResult> verifyEmailOtp({
    required String email,
    required String otp,
  }) async =>
      const AuthResult.success();

  @override
  Future<AuthResult> sendLoginOtp({required String mobileNumber}) async =>
      const AuthResult.success();

  @override
  Future<AuthResult> verifyLoginOtp({
    required String mobileNumber,
    required String otp,
  }) async =>
      const AuthResult.success();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GoAuthService.instance = GoAuthService(
      apiClient: ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((request) async {
          final path = request.url.path;
          if (path.contains('/notifications/summary')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'total_unread': 0,
                  'customer_unread': 0,
                  'vendor_unread': 0,
                  'account_unread': 0,
                },
              }),
              200,
            );
          }
          if (path.contains('/catalog/categories')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': [
                  {
                    'id': 'cat-1',
                    'name': 'Bricks',
                    'description': 'Clay bricks'
                  },
                ],
              }),
              200,
            );
          }
          if (path.contains('/catalog/listings')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'items': [
                    {
                      'id': 'list-1',
                      'title': 'Red Clay Bricks',
                      'category_id': 'cat-1',
                      'listing_type': 'product',
                      'unit_price': 11.5,
                      'pricing_unit': 'piece',
                      'is_active': true,
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'success': true, 'data': []}), 200);
        }),
      ),
    );
  });

  Widget buildApp(Widget child) {
    return MaterialApp(
      theme: AppTheme.lightTheme,
      home: child,
    );
  }

  void setLogicalSize(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
  }

  void resetLogicalSize(WidgetTester tester) {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  }

  testWidgets(
      'Desktop 1440px shows desktop header + footer and hides bottom nav',
      (tester) async {
    setLogicalSize(tester, const Size(1440, 900));
    addTearDown(() => resetLogicalSize(tester));

    await tester.pumpWidget(
      buildApp(HomeScreen(authService: _TestAuthService())),
    );
    await tester.pumpAndSettle();

    expect(find.byType(BottomNavigationBar), findsNothing);
    expect(find.text('Provider Portal'), findsOneWidget);
    expect(find.byType(MarketplaceFooter), findsOneWidget);
    expect(find.byKey(const Key('header_location_selector')), findsOneWidget);
    expect(find.text('Set location'), findsOneWidget);
    expect(find.byKey(const Key('desktop_header_search')), findsOneWidget);
    expect(
        find.byKey(const Key('header_notifications_button')), findsOneWidget);
    expect(find.byKey(const Key('header_cart_button')), findsOneWidget);
    expect(find.byKey(const Key('header_profile_menu_button')), findsOneWidget);
    // Logout must be inside Profile dropdown, not standalone in header
    expect(find.byKey(const Key('home_logout_button')), findsNothing);
    await tester.tap(find.byKey(const Key('header_profile_menu_button')));
    await tester.pumpAndSettle();
    expect(find.text('My Account'), findsAtLeastNWidgets(1));
    expect(find.byKey(const Key('home_logout_button')), findsOneWidget);
  });

  testWidgets('Tablet 768px hides footer and shows mobile bottom nav',
      (tester) async {
    setLogicalSize(tester, const Size(768, 1024));
    addTearDown(() => resetLogicalSize(tester));

    await tester.pumpWidget(
      buildApp(HomeScreen(authService: _TestAuthService())),
    );
    await tester.pumpAndSettle();

    expect(find.byType(BottomNavigationBar), findsOneWidget);
    expect(find.text('Provider Portal'), findsNothing);
    expect(find.byType(MarketplaceFooter), findsNothing);
  });

  testWidgets('Mobile 375px hides footer and shows mobile bottom nav',
      (tester) async {
    setLogicalSize(tester, const Size(375, 812));
    addTearDown(() => resetLogicalSize(tester));

    await tester.pumpWidget(
      buildApp(HomeScreen(authService: _TestAuthService())),
    );
    await tester.pumpAndSettle();

    expect(find.byType(BottomNavigationBar), findsOneWidget);
    expect(find.text('Provider Portal'), findsNothing);
    expect(find.byType(MarketplaceFooter), findsNothing);
  });

  testWidgets('Resizing from 1440px desktop to 375px mobile switches layout',
      (tester) async {
    setLogicalSize(tester, const Size(1440, 900));
    addTearDown(() => resetLogicalSize(tester));

    await tester.pumpWidget(
      buildApp(HomeScreen(authService: _TestAuthService())),
    );
    await tester.pumpAndSettle();

    expect(find.byType(MarketplaceFooter), findsOneWidget);
    expect(find.byType(BottomNavigationBar), findsNothing);

    setLogicalSize(tester, const Size(375, 812));
    await tester.pumpAndSettle();

    expect(find.byType(MarketplaceFooter), findsNothing);
    expect(find.byType(BottomNavigationBar), findsOneWidget);
  });

  testWidgets(
      'OrderDetailScreen and OrderDynamicTrackingScreen render cleanly across widths',
      (tester) async {
    addTearDown(() => resetLogicalSize(tester));
    final sampleOrder = <String, dynamic>{
      'id': '12345678-1234-1234-1234-1234567890ab',
      'status': 'confirmed',
      'total_amount': 1200.0,
      'quantity': 100,
      'pricing_unit': 'piece',
      'listing_title': 'Premium Bricks',
      'vendor_name': 'Yamini Traders',
      'created_at': '2026-12-01T10:00:00Z',
    };

    for (final size in const [
      Size(1440, 900),
      Size(768, 1024),
      Size(375, 812),
    ]) {
      setLogicalSize(tester, size);
      await tester.pumpWidget(
        buildApp(OrderDetailScreen(initialOrder: sampleOrder)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(OrderDetailScreen), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        buildApp(OrderDynamicTrackingScreen(order: sampleOrder)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(OrderDynamicTrackingScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      'MarketplaceFooter renders redesigned desktop sections at 1280px and stays hidden on tablet/mobile widths',
      (tester) async {
    addTearDown(() => resetLogicalSize(tester));
    var providerTapped = false;
    var materialsTapped = false;

    Widget buildFooter() => buildApp(
          Scaffold(
            body: SingleChildScrollView(
              child: MarketplaceFooter(
                onExploreCategories: () {},
                onExploreMaterials: () => materialsTapped = true,
                onExploreServices: () {},
                onMyOrders: () {},
                onMyAccount: () {},
                onBecomeProvider: () => providerTapped = true,
              ),
            ),
          ),
        );

    // Desktop 1280px: footer visible with all sections and working actions
    setLogicalSize(tester, const Size(1280, 800));
    await tester.pumpWidget(buildFooter());
    await tester.pumpAndSettle();

    expect(find.text('DODO Universe'), findsOneWidget);
    expect(find.text('EXPLORE'), findsOneWidget);
    expect(find.text('ACCOUNT'), findsOneWidget);
    expect(find.text('PARTNER WITH US'), findsOneWidget);
    expect(find.text('HELP & SUPPORT'), findsOneWidget);
    expect(find.text('LEGAL'), findsOneWidget);
    expect(find.text('Sell on DODO'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Materials'));
    await tester.pump();
    expect(materialsTapped, isTrue);

    await tester.tap(find.text('Become a Provider'));
    await tester.pump();
    expect(providerTapped, isTrue);

    await tester.tap(find.text('Contact Us'));
    await tester.pumpAndSettle();
    expect(find.text('Close'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Tablet 768px & Mobile 375px: footer strictly hidden
    for (final narrow in const [Size(768, 1024), Size(375, 812)]) {
      setLogicalSize(tester, narrow);
      await tester.pumpWidget(buildFooter());
      await tester.pumpAndSettle();

      expect(find.text('EXPLORE'), findsNothing);
      expect(find.text('DODO Universe'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });
}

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
import 'package:dodo_universe/core/sync/data_sync_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/screens/auth/auth_gate.dart';
import 'package:dodo_universe/screens/catalog/catalog_browse_screen.dart';
import 'package:dodo_universe/screens/home_screen.dart';
import 'package:dodo_universe/screens/provider/global_registration_screen.dart';
import 'package:dodo_universe/screens/provider/provider_gate_screen.dart';
import 'package:dodo_universe/screens/provider/vendor_hub_screen.dart';

class MockHomeScreenAuth implements IAuthService {
  User? _user;
  Session? _session;
  bool signOutCalled = false;
  final StreamController<AuthState> _controller =
      StreamController<AuthState>.broadcast();

  MockHomeScreenAuth({User? user, Session? session})
      : _user = user,
        _session = session;

  @override
  User? get currentUser => _user;

  @override
  Session? get currentSession => _session;

  @override
  Stream<AuthState> get onAuthStateChange => _controller.stream;

  @override
  Future<void> signOut() async {
    signOutCalled = true;
    _user = null;
    _session = null;
    _controller.add(const AuthState(AuthChangeEvent.signedOut, null));
  }

  @override
  bool isRegistrationComplete([User? user]) => true;

  @override
  Future<bool> getTrustedRegistrationStatus([User? user]) async => true;

  @override
  Future<AuthResult> sendRegistrationMobileOtp(
          {required String fullName,
          required String mobileNumber,
          String? email}) async =>
      const AuthResult.success();

  @override
  Future<AuthResult> verifyRegistrationMobileOtp(
          {required String mobileNumber, required String otp}) async =>
      const AuthResult.success();

  @override
  Future<AuthResult> attachEmail({required String email}) async =>
      const AuthResult.success();

  @override
  Future<AuthResult> verifyEmailOtp(
          {required String email, required String otp}) async =>
      const AuthResult.success();

  @override
  Future<AuthResult> sendLoginOtp({required String mobileNumber}) async =>
      const AuthResult.success();

  @override
  Future<AuthResult> verifyLoginOtp(
          {required String mobileNumber, required String otp}) async =>
      const AuthResult.success();
}

User createTestUser({
  String id = 'e9b3a042-491a-4c28-986f-3df15e19f18a',
  String? fullName = 'Yamini Sharma',
  String? phone = '+919876543210',
  String? email = 'yamini@example.com',
}) {
  return User.fromJson(<String, dynamic>{
    'id': id,
    'app_metadata': <String, dynamic>{},
    'user_metadata': <String, dynamic>{
      if (fullName != null) 'full_name': fullName,
      if (email != null) 'email': email,
    },
    'aud': 'authenticated',
    'phone': phone,
    'email': email,
    'created_at': '2026-11-12T10:00:00Z',
  })!;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DataSyncService.instance = DataSyncService();
    GoAuthService.instance = GoAuthService(
      apiClient: ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/notifications/summary') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {'total_unread': 0}
              }),
              200,
            );
          }
          if (request.url.path.contains('/catalog/listings')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {'items': []}
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({'success': true, 'data': []}),
            200,
          );
        }),
      ),
    );
  });

  group('HomeScreen - Authenticated Dashboard Tests', () {
    testWidgets('1. Displays authenticated user full name, phone, and email',
        (tester) async {
      final user = createTestUser(
        fullName: 'Yamini Sharma',
        phone: '+919876543210',
        email: 'yamini@example.com',
      );
      final auth = MockHomeScreenAuth(user: user);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: HomeScreen(authService: auth, initialIndex: 3),
        ),
      );
      await tester.pumpAndSettle();

      // Brand Title
      expect(find.text('DODO Universe'), findsOneWidget);

      // User details
      expect(find.text('Yamini Sharma'),
          findsNWidgets(2)); // Card header & Account details
      expect(find.text('+919876543210'), findsOneWidget);
      expect(find.text('yamini@example.com'), findsOneWidget);

      // Verified badge
      expect(find.text('Verified University Account'), findsOneWidget);
    });

    testWidgets('2. Displays fallbacks when user details are not provided',
        (tester) async {
      final user = createTestUser(
        fullName: null,
        phone: null,
        email: null,
      );
      final auth = MockHomeScreenAuth(user: user);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: HomeScreen(authService: auth, initialIndex: 3),
        ),
      );
      await tester.pumpAndSettle();

      // Default fallback name
      expect(find.text('University Member'), findsNWidgets(2));
      // Default fallback phone and email
      expect(find.text('Not provided'), findsNWidgets(2));
    });

    testWidgets(
        '3. Tapping AppBar logout button invokes signOut and redirects to AuthGate',
        (tester) async {
      final user = createTestUser();
      final auth = MockHomeScreenAuth(user: user);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: AuthGate(authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HomeScreen), findsOneWidget);

      // Open Profile dropdown then tap Logout
      final profileMenu = find.byKey(const Key('header_profile_menu_button'));
      expect(profileMenu, findsOneWidget);
      await tester.tap(profileMenu);
      await tester.pumpAndSettle();

      final logoutBtn = find.byKey(const Key('home_logout_button'));
      expect(logoutBtn, findsOneWidget);
      await tester.tap(logoutBtn);
      await tester.pumpAndSettle();

      expect(auth.signOutCalled, isTrue);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byKey(const Key('header_profile_menu_button')), findsNothing);
      expect(find.text('Login'), findsOneWidget);
    });

    testWidgets(
        '4. Tapping body logout button invokes signOut and redirects to Guest HomeScreen',
        (tester) async {
      final user = createTestUser();
      final auth = MockHomeScreenAuth(user: user);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: AuthGate(authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HomeScreen), findsOneWidget);

      // Switch to Account tab to view account body actions
      final accountTab = find.text('Account');
      await tester.tap(accountTab);
      await tester.pumpAndSettle();

      // Tap body logout button
      final bodyLogoutBtn =
          find.byKey(const Key('home_logout_outlined_button'));
      expect(bodyLogoutBtn, findsOneWidget);
      await tester.ensureVisible(bodyLogoutBtn);
      await tester.tap(bodyLogoutBtn);
      await tester.pumpAndSettle();

      expect(auth.signOutCalled, isTrue);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byKey(const Key('header_profile_menu_button')), findsNothing);
      expect(find.text('Login'), findsOneWidget);
    });
  });

  group('HomeScreen - Mobile Provide Navigation & Desktop Preservation', () {
    Future<void> configureMockVendorStatus(String status) async {
      final storage = InMemoryTokenStorage();
      await storage.saveTokens(
        accessToken: 'test-access-token',
        refreshToken: 'test-refresh-token',
      );
      GoAuthService.instance = GoAuthService(
        apiClient: ApiClient(
          baseUrl: 'http://localhost:8080',
          tokenStorage: storage,
          httpClient: MockClient((request) async {
            final path = request.url.path;
            if (path == '/api/v1/notifications/summary') {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'data': {'total_unread': 0},
                }),
                200,
              );
            }
            if (path == '/api/v1/vendor/global-status') {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'data': {
                    'id': 'reg-1',
                    'status': status,
                    'business_name': 'Yamini Traders',
                    'legal_name': 'Yamini Building Materials',
                    'business_type': 'proprietorship',
                    'contact_phone': '+919876543210',
                    'contact_email': 'yamini@example.com',
                    'business_address': {'city': 'Hyderabad'},
                  },
                }),
                200,
              );
            }
            if (path == '/api/v1/vendor/global-form') {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'data': {'fields': []},
                }),
                200,
              );
            }
            if (path.contains('/catalog/listings')) {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'data': {'items': []},
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({'success': true, 'data': []}),
              200,
            );
          }),
        ),
      );
    }

    testWidgets(
        '5. Mobile bottom navigation shows Home, Provide, Orders, Account; tapping Provide opens full-screen approved VendorHub with single bottom nav and Back restores previous tab',
        (tester) async {
      await configureMockVendorStatus('approved');
      final auth = MockHomeScreenAuth(user: createTestUser());

      tester.view.physicalSize = const Size(400, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: HomeScreen(authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Mobile bottom nav displays Home, Provide, Orders, Account (no Explore)
      final navBar =
          tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar));
      expect(
        navBar.items.map((i) => i.label).toList(),
        equals(['Home', 'Provide', 'Orders', 'Account']),
      );
      expect(find.text('Explore'), findsNothing);

      // Switch to Orders tab first to verify returning from Provide restores Orders
      await tester.tap(find.text('Orders'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
            .currentIndex,
        2,
      );

      // 2. Tapping Provide pushes ProviderGateScreen as a full-screen route
      await tester.tap(find.text('Provide'));
      await tester.pumpAndSettle();

      expect(find.byType(ProviderGateScreen), findsOneWidget);
      expect(find.byType(VendorHubScreen), findsOneWidget);
      // 4. Approved provider sees ONLY one BottomNavigationBar (Vendor Hub's own)
      expect(find.byType(BottomNavigationBar), findsOneWidget);
      final vendorNavBar =
          tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar));
      expect(
        vendorNavBar.items.map((i) => i.label).toList(),
        equals(['Overview', 'Orders', 'My Items', 'Categories', 'Earnings']),
      );

      // 3. Returning via Back restores previous Customer App tab (Orders)
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(ProviderGateScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(
        tester
            .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
            .currentIndex,
        2,
      );
    });

    testWidgets(
        '6. Mobile Provide opens GlobalRegistrationScreen for unregistered user and Submitted status for pending user with back button',
        (tester) async {
      final auth = MockHomeScreenAuth(user: createTestUser());
      tester.view.physicalSize = const Size(720, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Unregistered (not_started)
      await configureMockVendorStatus('not_started');
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: HomeScreen(authService: auth),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Provide'));
      await tester.pumpAndSettle();
      expect(find.byType(GlobalRegistrationScreen), findsOneWidget);
      expect(find.text('Provider Registration'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(GlobalRegistrationScreen), findsNothing);

      // Pending (submitted)
      await configureMockVendorStatus('submitted');
      await tester.tap(find.text('Provide'));
      await tester.pumpAndSettle();
      expect(
        find.text('Business Registration Submitted'),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.text('Business Registration Submitted'),
        findsNothing,
      );
    });

    testWidgets(
        '7. Account -> Explore Catalog still works on mobile and Desktop Provider Portal remains unchanged',
        (tester) async {
      await configureMockVendorStatus('approved');
      final auth = MockHomeScreenAuth(user: createTestUser());

      // Mobile: Account -> Explore Catalog pushes CatalogBrowseScreen
      tester.view.physicalSize = const Size(720, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: HomeScreen(authService: auth, initialIndex: 3),
        ),
      );
      await tester.pumpAndSettle();

      final exploreChip = find.text('Explore Catalog');
      await tester.ensureVisible(exploreChip);
      await tester.tap(exploreChip);
      await tester.pumpAndSettle();

      expect(find.byType(CatalogBrowseScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(CatalogBrowseScreen), findsNothing);

      // Desktop (1280px): Provider Portal button in top header remains unchanged
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: HomeScreen(
            key: const ValueKey('desktop-home'),
            authService: auth,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BottomNavigationBar), findsNothing);
      expect(find.text('Provider Portal'), findsOneWidget);

      await tester.tap(find.text('Provider Portal'));
      await tester.pumpAndSettle();

      expect(find.byType(ProviderGateScreen), findsOneWidget);
      expect(find.byType(VendorHubScreen), findsOneWidget);
      expect(find.byType(NavigationRail), findsOneWidget);
    });

    testWidgets(
        '8. Address update callback after HomeScreen disposal does not throw setState after dispose',
        (tester) async {
      final auth = MockHomeScreenAuth(user: createTestUser());
      GoAuthService.instance = GoAuthService(
        apiClient: ApiClient(
          baseUrl: 'http://localhost:8080',
          tokenStorage: InMemoryTokenStorage(),
          httpClient: MockClient((req) async {
            if (req.url.path == '/api/v1/customer/addresses' &&
                req.method == 'GET') {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'data': {
                    'items': [
                      {
                        'id': 'addr-1',
                        'label': 'Home',
                        'full_address': 'Begumpet, Hyderabad, 500016',
                        'city': 'Hyderabad',
                        'is_default': true,
                      },
                      {
                        'id': 'addr-2',
                        'label': 'Site',
                        'full_address': 'JNTU College, Hyderabad, 500085',
                        'city': 'Hyderabad',
                        'is_default': false,
                      },
                    ],
                  },
                }),
                200,
              );
            }
            if (req.url.path.endsWith('/default') && req.method == 'PUT') {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'data': {'updated': true}
                }),
                200,
              );
            }
            return http.Response(
                jsonEncode({'success': true, 'data': {}}), 200);
          }),
        ),
      );

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var showHome = true;
      late StateSetter outerSetState;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: StatefulBuilder(
            builder: (ctx, setOuter) {
              outerSetState = setOuter;
              return showHome
                  ? HomeScreen(
                      key: const ValueKey('home-first'),
                      authService: auth,
                    )
                  : const Scaffold(body: Text('Replaced Home'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open location dialog from first HomeScreen instance
      await tester.tap(find.byKey(const Key('header_location_selector')));
      await tester.pumpAndSettle();
      expect(find.text('Select Delivery / Service Location'), findsOneWidget);

      // Unmount first HomeScreen while the root-navigator dialog remains open
      outerSetState(() => showHome = false);
      await tester.pumpAndSettle();

      // Selecting another address triggers onAddressesUpdated on the disposed HomeScreen state;
      // must complete without throwing "setState() called after dispose()".
      await tester.tap(find.text('Site'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Select Delivery / Service Location'), findsNothing);
    });

    testWidgets(
        '9. Tapping Browse Catalogue in empty Cart from Orders redirects to Home / Our Services',
        (tester) async {
      final auth = MockHomeScreenAuth(user: createTestUser());
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: HomeScreen(authService: auth, initialIndex: 2),
        ),
      );
      await tester.pumpAndSettle();

      // Currently on Orders tab; open Cart
      await tester.tap(find.byTooltip('My Cart'));
      await tester.pumpAndSettle();
      expect(find.text('Your cart is empty'), findsOneWidget);
      expect(find.text('Browse Catalogue'), findsOneWidget);

      // Tap Browse Catalogue -> must switch to Home / Our Services (tab 0)
      await tester.tap(find.text('Browse Catalogue'));
      await tester.pumpAndSettle();

      expect(find.text('Your cart is empty'), findsNothing);
      expect(find.text('Our Services'), findsOneWidget);
    });
  });
}

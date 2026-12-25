import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/auth/go_auth_service.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/core/widgets/header_location_and_search.dart';
import 'package:dodo_universe/core/widgets/marketplace_footer.dart';
import 'package:dodo_universe/screens/catalog/catalog_browse_screen.dart';
import 'package:dodo_universe/screens/home/marketplace_home_screen.dart';
import 'package:dodo_universe/widgets/promotional_banner_carousel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ApiClient buildMockCatalogClient({
    List<Map<String, dynamic>> banners = const [],
    Map<String, dynamic> carouselConfig = const {
      'auto_rotate_enabled': true,
      'rotation_interval_seconds': 5,
      'manual_navigation_enabled': true,
    },
    List<Map<String, dynamic>>? ourServices,
    List<Map<String, dynamic>>? popularServices,
    String popularSource = '',
    bool locationVerified = true,
    String locationNotice = '',
  }) {
    final defaultOurServices = ourServices ??
        const [
          {
            'id': 'sec-our-1',
            'section_type': 'our_services',
            'category_id': 'cat-elec',
            'display_order': 0,
            'is_active': true,
            'name': 'Electrician Services',
            'slug': 'electrician-services',
            'option_count': 2,
            'vendor_count': 3,
          },
          {
            'id': 'sec-our-2',
            'section_type': 'our_services',
            'category_id': 'cat-clean',
            'display_order': 1,
            'is_active': true,
            'name': 'Cleaning Services',
            'slug': 'cleaning-services',
            'option_count': 1,
            'vendor_count': 2,
          },
          {
            'id': 'sec-our-3',
            'section_type': 'our_services',
            'category_id': 'cat-paint',
            'display_order': 2,
            'is_active': true,
            'name': 'Painting Services',
            'slug': 'painting-services',
            'option_count': 0,
            'vendor_count': 0,
          },
          {
            'id': 'sec-our-4',
            'section_type': 'our_services',
            'category_id': 'cat-plumb',
            'display_order': 3,
            'is_active': true,
            'name': 'Plumbing Services',
            'slug': 'plumbing-services',
            'option_count': 0,
            'vendor_count': 0,
          },
        ];
    final defaultPopularServices =
        popularServices ?? const <Map<String, dynamic>>[];

    final mockHttp = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/v1/catalog/home-sections') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'our_services': defaultOurServices,
              'popular_services': defaultPopularServices,
              if (popularSource.isNotEmpty) 'popular_source': popularSource,
              'location_verified': locationVerified,
              'location_notice': locationNotice,
            },
          }),
          200,
        );
      }
      if (path == '/api/v1/catalog/banners') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'banners': banners,
              'carousel_config': carouselConfig,
            },
          }),
          200,
        );
      }
      if (path == '/api/v1/admin/categories') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {
                'id': 'cat-elec',
                'name': 'Electrician Services',
                'is_active': true,
              },
              {
                'id': 'cat-elec-wire',
                'parent_id': 'cat-elec',
                'name': 'Wiring',
                'is_active': true,
              },
              {
                'id': 'cat-clean',
                'name': 'Cleaning Services',
                'is_active': true,
              },
              {
                'id': 'cat-paint',
                'name': 'Painting Services',
                'is_active': true,
              },
              {
                'id': 'cat-plumb',
                'name': 'Plumbing Services',
                'is_active': true,
              },
            ],
          }),
          200,
        );
      }
      if (path == '/api/v1/admin/listings') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'items': [
                {
                  'id': 'l-1',
                  'category_id': 'cat-elec',
                  'title': 'MCB Check',
                  'unit_price': 399,
                  'is_active': true,
                  'approval_status': 'approved',
                },
                {
                  'id': 'l-2',
                  'category_id': 'cat-elec-wire',
                  'title': 'Switchboard Wiring',
                  'unit_price': 699,
                  'is_active': true,
                  'approval_status': 'approved',
                },
                {
                  'id': 'l-3',
                  'category_id': 'cat-clean',
                  'title': 'Deep Home Cleaning',
                  'unit_price': 1499,
                  'is_active': true,
                  'approval_status': 'approved',
                },
              ],
            },
          }),
          200,
        );
      }
      if (path == '/api/v1/catalog/vendors') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'vendors': [],
              'total': 3,
              'category_vendor_counts': {
                'cat-elec': 3,
                'cat-clean': 2,
              },
            },
          }),
          200,
        );
      }
      if (path == '/api/v1/catalog/search') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'query': request.url.queryParameters['q'] ?? '',
              'categories': [
                {
                  'id': 'cat-elec',
                  'name': 'Electrician Services',
                  'is_active': true,
                },
              ],
              'listings': [
                {
                  'id': 'l-1',
                  'category_id': 'cat-elec',
                  'title': 'MCB Check',
                  'unit_price': 399,
                  'pricing_unit': 'visit',
                  'is_active': true,
                },
              ],
              'vendors': [
                {
                  'vendor_id': 'v-1',
                  'business_name': 'Mandula Electricals',
                  'city': 'Hyderabad',
                  'listing_count': 2,
                },
              ],
            },
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });
    return ApiClient(
      baseUrl: 'http://localhost:8080',
      tokenStorage: InMemoryTokenStorage(),
      httpClient: mockHttp,
    );
  }

  void setSize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
  }

  void resetSize(WidgetTester tester) {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  }

  testWidgets(
      'MarketplaceHomeScreen omits Vendor Services, hides empty carousel, and renders Our Services across 1440x900, 768x1024, and 375x812',
      (tester) async {
    GoAuthService.instance = GoAuthService(apiClient: buildMockCatalogClient());
    Map<String, dynamic>? tappedServiceCat;

    for (final size in const [
      Size(1440, 900),
      Size(768, 1024),
      Size(375, 812),
    ]) {
      setSize(tester, size);
      addTearDown(() => resetSize(tester));

      final isDesktop = size.width >= 1024;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: MarketplaceHomeScreen(
              onSelectCategory: (cat) => tappedServiceCat = cat,
              onNavigateToExplore: () {},
              onOrderPlaced: () {},
              footer: isDesktop
                  ? MarketplaceFooter(
                      onExploreCategories: () {},
                      onExploreMaterials: () {},
                      onExploreServices: () {},
                      onMyOrders: () {},
                      onMyAccount: () {},
                      onBecomeProvider: () {},
                    )
                  : null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Vendor Services'), findsNothing);
      expect(find.byType(PromotionalBannerCarousel), findsNothing);
      expect(find.text('Our Services'), findsOneWidget);
      expect(find.text('Electrician Services'), findsAtLeastNWidgets(1));
      expect(find.text('Cleaning Services'), findsAtLeastNWidgets(1));
      expect(find.textContaining('option'), findsNothing);

      if (isDesktop) {
        expect(
            find.byKey(const Key('our_services_scroll_right')), findsOneWidget);
        expect(find.byType(MarketplaceFooter), findsOneWidget);
      } else {
        expect(
            find.byKey(const Key('our_services_scroll_right')), findsNothing);
        expect(find.byType(MarketplaceFooter), findsNothing);
      }
    }

    // Tap Electrician Services under Our Services
    await tester.tap(find.text('Electrician Services').last);
    await tester.pumpAndSettle();
    expect(tappedServiceCat?['id'], 'cat-elec');
  });

  testWidgets(
      'MarketplaceHomeScreen renders Admin banners carousel, navigates manually, auto-rotates, and routes taps',
      (tester) async {
    GoAuthService.instance = GoAuthService(
      apiClient: buildMockCatalogClient(
        banners: [
          {
            'id': 'ban-1',
            'name': 'Monsoon Electrical Check',
            'image_url': 'mock://banner-1',
            'title': 'Electrical Safety Week',
            'subtitle': 'Book verified professionals',
            'button_text': 'Explore',
            'destination_type': 'category',
            'destination_category_id': 'cat-elec-wire',
            'destination_category_name': 'Wiring',
            'display_order': 1,
          },
          {
            'id': 'ban-2',
            'name': 'Clean Home',
            'image_url': 'mock://banner-2',
            'title': 'Deep Home Cleaning',
            'destination_type': 'main_service',
            'destination_category_id': 'cat-clean',
            'destination_category_name': 'Cleaning Services',
            'display_order': 2,
          },
          {
            'id': 'ban-3',
            'name': 'Paint Offers',
            'image_url': 'mock://banner-3',
            'title': 'Monsoon Paint Offers',
            'destination_type': 'main_service',
            'destination_category_id': 'cat-paint',
            'destination_category_name': 'Painting Services',
            'display_order': 3,
          },
        ],
        carouselConfig: const {
          'auto_rotate_enabled': true,
          'rotation_interval_seconds': 3,
          'manual_navigation_enabled': true,
        },
      ),
    );

    Map<String, dynamic>? navigatedCategory;
    setSize(tester, const Size(1440, 900));
    addTearDown(() => resetSize(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: MarketplaceHomeScreen(
            onSelectCategory: (cat) => navigatedCategory = cat,
            onNavigateToExplore: () {},
            onOrderPlaced: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PromotionalBannerCarousel), findsOneWidget);
    expect(find.text('Vendor Services'), findsNothing);
    expect(find.text('Electrical Safety Week'), findsOneWidget);
    expect(find.byKey(const Key('banner_carousel_next')), findsOneWidget);
    expect(find.byKey(const Key('banner_indicator_0')), findsOneWidget);
    expect(find.byKey(const Key('banner_indicator_1')), findsOneWidget);
    expect(find.byKey(const Key('banner_indicator_2')), findsOneWidget);

    // Advance manually to second slide using arrow -> shows Deep Home Cleaning.
    await tester.tap(find.byKey(const Key('banner_carousel_next')));
    await tester.pumpAndSettle();
    expect(find.text('Deep Home Cleaning'), findsOneWidget);

    // Tap slide 1 -> navigates to cat-clean Main Service.
    await tester.tap(find.text('Deep Home Cleaning'));
    await tester.pumpAndSettle();
    expect(navigatedCategory?['id'], 'cat-clean');

    // Auto-rotation advances to slide 2 after 3 seconds -> shows Monsoon Paint Offers.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Monsoon Paint Offers'), findsOneWidget);

    // Tap slide 2 -> navigates to cat-paint Main Service.
    await tester.tap(find.text('Monsoon Paint Offers'));
    await tester.pumpAndSettle();
    expect(navigatedCategory?['id'], 'cat-paint');

    // Auto-rotation wraps back to slide 0 after 3 seconds.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Electrical Safety Week'), findsOneWidget);

    // Tap slide 0 -> navigates to nested subcategory cat-elec-wire
    await tester.tap(find.text('Electrical Safety Week'));
    await tester.pumpAndSettle();
    expect(navigatedCategory?['id'], 'cat-elec-wire');

    // Verify tablet (768x1024) and mobile (375x812) layouts render without overflow
    for (final vp in const [Size(768, 1024), Size(375, 812)]) {
      setSize(tester, vp);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: MarketplaceHomeScreen(
              key: ValueKey(vp),
              onSelectCategory: (cat) => navigatedCategory = cat,
              onNavigateToExplore: () {},
              onOrderPlaced: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PromotionalBannerCarousel), findsOneWidget);
      expect(find.text('Electrical Safety Week'), findsOneWidget);
      if (vp.width < 600) {
        expect(find.byKey(const Key('banner_carousel_next')), findsNothing);
      } else {
        expect(find.byKey(const Key('banner_carousel_next')), findsOneWidget);
      }
    }
  });

  testWidgets(
      'CatalogBrowseScreen resolves ancestor breadcrumbs for nested category banner destinations',
      (tester) async {
    GoAuthService.instance = GoAuthService(apiClient: buildMockCatalogClient());
    setSize(tester, const Size(1440, 900));
    addTearDown(() => resetSize(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: CatalogBrowseScreen(
          initialCategory: const {'id': 'cat-elec-wire', 'name': 'Wiring'},
          onOrderPlaced: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Wiring (1 result)'), findsOneWidget);
    expect(find.text('Switchboard Wiring'), findsOneWidget);

    // Tapping Back traverses up to ancestor Main Service (Electrician Services)
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Electrician Services (2 results)'), findsOneWidget);
  });

  testWidgets(
      'CatalogSearchResultsSheet displays grouped Categories, Services & Products, and Approved Vendors',
      (tester) async {
    final client = buildMockCatalogClient();
    Map<String, dynamic>? selectedCat;
    Map<String, dynamic>? selectedListing;
    Map<String, dynamic>? selectedVendor;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: CatalogSearchResultsSheet(
            apiClient: client,
            initialQuery: 'Elec',
            onSelectCategory: (c) => selectedCat = c,
            onSelectListing: (l) => selectedListing = l,
            onSelectVendor: (v) => selectedVendor = v,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Categories'), findsOneWidget);
    expect(find.text('Services & Products'), findsOneWidget);
    expect(find.text('Approved Vendors'), findsOneWidget);
    expect(find.text('Electrician Services'), findsOneWidget);
    expect(find.text('MCB Check'), findsOneWidget);
    expect(find.text('Mandula Electricals'), findsOneWidget);

    await tester.tap(find.text('Mandula Electricals'));
    await tester.pumpAndSettle();
    expect(selectedVendor?['business_name'], 'Mandula Electricals');
    expect(selectedCat, isNull);
    expect(selectedListing, isNull);
  });

  testWidgets(
      'MarketplaceHomeScreen renders Our Services and Popular Services in exact order, hides subcategories, and routes Popular Services',
      (tester) async {
    GoAuthService.instance = GoAuthService(
      apiClient: buildMockCatalogClient(
        banners: [
          {
            'id': 'ban-1',
            'name': 'Festive Promo',
            'image_url': 'mock://banner-1',
            'title': 'Monsoon Offer',
            'destination_type': 'main_service',
            'destination_category_id': 'cat-elec',
            'destination_category_name': 'Electrician Services',
            'display_order': 1,
          },
        ],
        ourServices: [
          {
            'id': 'our-1',
            'section_type': 'our_services',
            'category_id': 'cat-labour',
            'display_order': 0,
            'is_active': true,
            'name': 'Labour',
            'slug': 'labour',
            'option_count': 0,
            'vendor_count': 0,
          },
          {
            'id': 'our-2',
            'section_type': 'our_services',
            'category_id': 'cat-bricks',
            'display_order': 1,
            'is_active': true,
            'name': 'Bricks',
            'slug': 'bricks',
            'option_count': 3,
            'vendor_count': 1,
          },
        ],
        popularServices: [
          {
            'id': 'pop-1',
            'section_type': 'popular_services',
            'category_id': 'cat-bricks',
            'display_order': 0,
            'is_active': true,
            'name': 'Bricks',
            'slug': 'bricks',
            'option_count': 3,
            'vendor_count': 1,
          },
          {
            'id': 'pop-2',
            'section_type': 'popular_services',
            'category_id': 'cat-auto',
            'display_order': 1,
            'is_active': true,
            'name': 'Auto Mobile',
            'slug': 'auto-mobile',
            'option_count': 0,
            'vendor_count': 0,
          },
        ],
      ),
    );

    Map<String, dynamic>? tappedPopular;
    Map<String, dynamic>? tappedCategory;
    for (final size in const [
      Size(1440, 900),
      Size(768, 1024),
      Size(375, 812),
    ]) {
      setSize(tester, size);
      addTearDown(() => resetSize(tester));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: MarketplaceHomeScreen(
              key: ValueKey('home-${size.width}'),
              selectedAddress: const {
                'id': 'addr-1',
                'label': 'Site A',
                'lat': 17.44,
                'lng': 78.38,
              },
              onSelectCategory: (cat) => tappedCategory = cat,
              onSelectPopularService: (cat) => tappedPopular = cat,
              onNavigateToExplore: () {},
              onOrderPlaced: () {},
              footer: MarketplaceFooter(
                onExploreCategories: () {},
                onExploreMaterials: () {},
                onExploreServices: () {},
                onMyOrders: () {},
                onMyAccount: () {},
                onBecomeProvider: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Exact section vertical ordering: Filter Strip -> Our Services -> Popular Services -> Banners -> Footer.
      final filterDy = tester
          .getTopLeft(find.byKey(const Key('home_service_filter_strip')))
          .dy;
      final ourDy = tester.getTopLeft(find.text('Our Services')).dy;
      final popDy = tester.getTopLeft(find.text('Popular Services')).dy;
      final bannerDy =
          tester.getTopLeft(find.byType(PromotionalBannerCarousel)).dy;
      final howDy = tester
          .getTopLeft(find.byKey(const Key('home_how_it_works_section')))
          .dy;
      final footerDy = tester.getTopLeft(find.byType(MarketplaceFooter)).dy;
      expect(filterDy < ourDy, isTrue);
      expect(ourDy < popDy, isTrue);
      expect(popDy < bannerDy, isTrue);
      expect(bannerDy < howDy, isTrue);
      expect(howDy < footerDy, isTrue);
      expect(find.text('How DODO Universe Works'), findsOneWidget);

      expect(find.byKey(const Key('home_filter_all')), findsOneWidget);
      expect(find.byKey(const Key('home_filter_cat-bricks')), findsOneWidget);
      expect(
          find.text('Labour'), findsNWidgets(2)); // Filter strip + Our Services
      expect(find.text('Auto Mobile'),
          findsNWidgets(2)); // Filter strip + Popular Services
      // Same Main Service (Bricks) appears in Filter strip, Our Services, and Popular Services.
      expect(find.text('Bricks'), findsNWidgets(3));
      // Subcategories and Predefined Services never appear on Customer Home.
      expect(find.text('Wiring'), findsNothing);
      expect(find.text('Red Bricks'), findsNothing);
    }

    // Tapping a service in the top strip opens that service directly without leaving empty Popular Services boxes.
    await tester.tap(find.byKey(const Key('home_filter_cat-bricks')));
    await tester.pumpAndSettle();
    expect(tappedCategory?['id'], 'cat-bricks');
    expect(tappedCategory?['name'], 'Bricks');

    // Tapping Popular Services card invokes onSelectPopularService.
    await tester.tap(find.text('Bricks').last);
    await tester.pumpAndSettle();
    expect(tappedPopular?['id'], 'cat-bricks');
    expect(tappedPopular?['name'], 'Bricks');
  });

  testWidgets(
      'MarketplaceHomeScreen renders Popular Services regardless of unverified or null location',
      (tester) async {
    GoAuthService.instance = GoAuthService(
      apiClient: buildMockCatalogClient(
        locationVerified: false,
        locationNotice: 'address_required',
        ourServices: [
          {
            'id': 'our-1',
            'section_type': 'our_services',
            'category_id': 'cat-bricks',
            'display_order': 0,
            'is_active': true,
            'name': 'Bricks',
            'slug': 'bricks',
            'option_count': 0,
            'vendor_count': 0,
          },
        ],
        popularServices: [
          {
            'id': 'pop-1',
            'section_type': 'popular_services',
            'category_id': 'cat-bricks',
            'display_order': 0,
            'is_active': true,
            'name': 'Bricks',
            'slug': 'bricks',
            'option_count': 0,
            'vendor_count': 0,
          },
          {
            'id': 'pop-2',
            'section_type': 'popular_services',
            'category_id': 'cat-transport',
            'display_order': 1,
            'is_active': true,
            'name': 'Transportation',
            'slug': 'transportation',
            'option_count': 0,
            'vendor_count': 0,
          },
        ],
      ),
    );

    Map<String, dynamic>? tappedPopular;
    setSize(tester, const Size(1280, 800));
    addTearDown(() => resetSize(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: MarketplaceHomeScreen(
            selectedAddress: null,
            onSelectPopularService: (cat) => tappedPopular = cat,
            onNavigateToExplore: () {},
            onOrderPlaced: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Popular Services'), findsOneWidget);
    expect(find.text('Transportation'), findsNWidgets(2));
    expect(find.text('Bricks'), findsNWidgets(3));
    expect(find.text('Verify Address'), findsNothing);

    await tester.tap(find.text('Transportation').last);
    await tester.pumpAndSettle();
    expect(tappedPopular?['id'], 'cat-transport');
  });

  testWidgets(
      'MarketplaceHomeScreen shows Popular near city pill and booking counts when location_bookings active',
      (tester) async {
    GoAuthService.instance = GoAuthService(
      apiClient: buildMockCatalogClient(
        popularSource: 'location_bookings',
        ourServices: [
          {
            'id': 'our-1',
            'section_type': 'our_services',
            'category_id': 'cat-cement',
            'display_order': 0,
            'is_active': true,
            'name': 'Cement',
            'slug': 'cement',
            'option_count': 2,
            'vendor_count': 1,
          },
        ],
        popularServices: [
          {
            'id': 'cat-cement',
            'section_type': 'popular_services',
            'category_id': 'cat-cement',
            'display_order': 0,
            'is_active': true,
            'name': 'Cement',
            'slug': 'cement',
            'option_count': 2,
            'vendor_count': 1,
            'booking_count': 7,
          },
        ],
      ),
    );

    setSize(tester, const Size(1280, 800));
    addTearDown(() => resetSize(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: MarketplaceHomeScreen(
            selectedAddress: const {
              'id': 'addr-hyd',
              'city': 'Hyderabad',
              'latitude': 17.44,
              'longitude': 78.39,
            },
            onNavigateToExplore: () {},
            onOrderPlaced: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Popular near Hyderabad'), findsOneWidget);
    expect(find.textContaining('option'), findsNothing);
    expect(find.textContaining('booked'), findsNothing);
  });

  testWidgets(
      'MarketplaceHomeScreen renders clean Popular Services without Available near pill or fake counts for nearby_platform_popular',
      (tester) async {
    GoAuthService.instance = GoAuthService(
      apiClient: buildMockCatalogClient(
        popularSource: 'nearby_platform_popular',
        ourServices: const [],
        popularServices: const [
          {
            'id': 'cat-plumbing',
            'section_type': 'popular_services',
            'category_id': 'cat-plumbing',
            'display_order': 0,
            'is_active': true,
            'name': 'Plumbing',
            'slug': 'plumbing',
            'option_count': 3,
            'vendor_count': 2,
            'booking_count': 0,
          },
        ],
      ),
    );

    setSize(tester, const Size(1280, 800));
    addTearDown(() => resetSize(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: MarketplaceHomeScreen(
            selectedAddress: const {
              'id': 'addr-blr',
              'city': 'Bangalore',
              'latitude': 12.97,
              'longitude': 77.59,
            },
            onNavigateToExplore: () {},
            onOrderPlaced: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Popular Services'), findsOneWidget);
    expect(find.textContaining('Available near'), findsNothing);
    expect(find.text('Plumbing'), findsAtLeastNWidgets(1));
    expect(find.textContaining('option'), findsNothing);
    expect(find.textContaining('booked'), findsNothing);
  });

  testWidgets(
      'MarketplaceHomeScreen shows more than 3 service cards visible simultaneously on 400px and 360px mobile viewports',
      (tester) async {
    GoAuthService.instance = GoAuthService(
      apiClient: buildMockCatalogClient(
        ourServices: const [
          {
            'id': 's1',
            'section_type': 'our_services',
            'category_id': 's1',
            'display_order': 0,
            'is_active': true,
            'name': 'Auto Mobile',
            'option_count': 0,
          },
          {
            'id': 's2',
            'section_type': 'our_services',
            'category_id': 's2',
            'display_order': 1,
            'is_active': true,
            'name': 'Bricks',
            'option_count': 2,
          },
          {
            'id': 's3',
            'section_type': 'our_services',
            'category_id': 's3',
            'display_order': 2,
            'is_active': true,
            'name': 'Cement',
            'option_count': 1,
          },
          {
            'id': 's4',
            'section_type': 'our_services',
            'category_id': 's4',
            'display_order': 3,
            'is_active': true,
            'name': 'Labour',
            'option_count': 0,
          },
        ],
        popularServices: const [],
      ),
    );

    for (final width in const [400.0, 360.0]) {
      setSize(tester, Size(width, 740));
      addTearDown(() => resetSize(tester));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: MarketplaceHomeScreen(
              key: ValueKey('mobile-$width'),
              onNavigateToExplore: () {},
              onOrderPlaced: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // First 3 full cards + 4th card peeking inside the viewport width
      expect(find.text('Auto Mobile'), findsNWidgets(2));
      expect(find.text('Bricks'), findsNWidgets(2));
      expect(find.text('Cement'), findsNWidgets(2));
      final fourthRect = tester.getRect(find.text('Labour').last);
      expect(fourthRect.left < width, isTrue);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      'MarketplaceHomeScreen shows See all button when section overflows and opens responsive grid page',
      (tester) async {
    GoAuthService.instance = GoAuthService(
      apiClient: buildMockCatalogClient(
        ourServices: const [
          {
            'id': 's1',
            'section_type': 'our_services',
            'category_id': 's1',
            'display_order': 0,
            'is_active': true,
            'name': 'Auto Mobile',
            'option_count': 0,
          },
          {
            'id': 's2',
            'section_type': 'our_services',
            'category_id': 's2',
            'display_order': 1,
            'is_active': true,
            'name': 'Bricks',
            'option_count': 2,
          },
          {
            'id': 's3',
            'section_type': 'our_services',
            'category_id': 's3',
            'display_order': 2,
            'is_active': true,
            'name': 'Cement',
            'option_count': 1,
          },
          {
            'id': 's4',
            'section_type': 'our_services',
            'category_id': 's4',
            'display_order': 3,
            'is_active': true,
            'name': 'Labour',
            'option_count': 0,
          },
          {
            'id': 's5',
            'section_type': 'our_services',
            'category_id': 's5',
            'display_order': 4,
            'is_active': true,
            'name': 'Painting',
            'option_count': 3,
          },
        ],
        popularServices: const [
          {
            'id': 's2',
            'section_type': 'popular_services',
            'category_id': 's2',
            'display_order': 0,
            'is_active': true,
            'name': 'Bricks',
            'option_count': 2,
          },
        ],
      ),
    );

    Map<String, dynamic>? selected;
    setSize(tester, const Size(400, 800));
    addTearDown(() => resetSize(tester));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: MarketplaceHomeScreen(
            onSelectCategory: (cat) => selected = cat,
            onNavigateToExplore: () {},
            onOrderPlaced: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('see_all_our_services')), findsOneWidget);
    expect(find.byKey(const Key('see_all_popular_services')), findsNothing);

    await tester.tap(find.byKey(const Key('see_all_our_services')));
    await tester.pumpAndSettle();

    expect(find.byType(GridView), findsOneWidget);
    expect(find.text('Painting'), findsOneWidget);

    await tester.tap(find.text('Painting'));
    await tester.pumpAndSettle();
    expect(selected?['id'], 's5');
    expect(tester.takeException(), isNull);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodo_universe_admin/core/models.dart';
import 'package:dodo_universe_admin/widgets/admin_badge.dart';
import 'package:dodo_universe_admin/widgets/empty_state_view.dart';
import 'package:dodo_universe_admin/widgets/admin_sidebar.dart';
import 'package:dodo_universe_admin/core/api_client.dart';
import 'package:dodo_universe_admin/core/auth_state.dart';
import 'package:dodo_universe_admin/screens/login_screen.dart';
import 'package:dodo_universe_admin/screens/promotional_banners_screen.dart';
import 'package:dodo_universe_admin/screens/services_categories_screen.dart';

class _FakeBannerApiClient implements AdminApiClient {
  final List<PromotionalBannerItem> banners;
  final BannerCarouselConfigModel config;
  final List<ServiceCategoryItem> categories;

  _FakeBannerApiClient({
    required this.banners,
    required this.config,
    required this.categories,
  });

  @override
  Future<List<PromotionalBannerItem>> getPromotionalBanners() async => banners;

  @override
  Future<BannerCarouselConfigModel> getBannerCarouselConfig() async => config;

  @override
  Future<List<ServiceCategoryItem>> getCategories() async => categories;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('Admin Models & Deserialization Tests', () {
    test('AdminUser deserializes correctly', () {
      final json = {
        'id': 'adm_123',
        'email': 'admin@dodouniverse.com',
        'phone': '9876543210',
        'full_name': 'Super Admin',
        'role': 'super_admin',
        'is_active': true,
        'created_at': '2026-11-17T00:00:00Z',
      };
      final admin = AdminUser.fromJson(json);
      expect(admin.id, 'adm_123');
      expect(admin.email, 'admin@dodouniverse.com');
      expect(admin.role, 'super_admin');
      expect(admin.isActive, true);
    });

    test('DashboardMetrics enforces zero fake data defaults', () {
      final json = <String, dynamic>{};
      final metrics = DashboardMetrics.fromJson(json);
      expect(metrics.totalPeople, 0);
      expect(metrics.activeVendors, 0);
      expect(metrics.pendingVendorApplications, 0);
      expect(metrics.totalServices, 0);
      expect(metrics.totalListings, 0);
      expect(metrics.totalOrders, 0);
      expect(metrics.pendingOrders, 0);
      expect(metrics.totalPaymentVolume, 0.0);
      expect(metrics.recentActivity, isEmpty);
    });

    test('ServiceCategoryItem recursive tree parsing', () {
      final json = {
        'id': 'cat_root',
        'name': 'Events & Weddings',
        'slug': 'events-weddings',
        'category_type': 'container',
        'allow_listings': false,
        'is_active': true,
        'children': [
          {
            'id': 'cat_sub',
            'parent_id': 'cat_root',
            'name': 'Photography',
            'slug': 'photography',
            'category_type': 'bookable_service',
            'allow_listings': true,
            'is_active': true,
          }
        ]
      };
      final cat = ServiceCategoryItem.fromJson(json);
      expect(cat.id, 'cat_root');
      expect(cat.children.length, 1);
      expect(cat.children.first.name, 'Photography');
      expect(cat.children.first.allowListings, true);
      expect(cat.children.first.categoryType, 'bookable_service');
    });
  });

  group('Admin Widgets Tests', () {
    testWidgets('AdminBadge renders semantic status text and color', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AdminBadge(label: 'ACTIVE', status: 'active'),
          ),
        ),
      );
      expect(find.text('ACTIVE'), findsOneWidget);
    });

    testWidgets('EmptyStateView renders title, message, and icon', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: EmptyStateView(
              title: 'No records found',
              message: 'Database is currently empty for this filter.',
              icon: Icons.inbox,
            ),
          ),
        ),
      );
      expect(find.text('No records found'), findsOneWidget);
      expect(find.text('Database is currently empty for this filter.'), findsOneWidget);
      expect(find.byIcon(Icons.inbox), findsOneWidget);
    });

    testWidgets('AdminSidebar renders navigation items in web viewport', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      AdminModule selected = AdminModule.dashboard;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminSidebar(
              currentModule: selected,
              userRole: 'super_admin',
              onSelectModule: (m) => selected = m,
            ),
          ),
        ),
      );
      expect(find.text('Dashboard'), findsOneWidget);
      expect(find.text('People Management'), findsOneWidget);
      expect(find.text('Vendor Applications'), findsOneWidget);
      expect(find.text('Services'), findsOneWidget);
      expect(find.text('Dynamic Form Builder'), findsOneWidget);
      expect(find.text('Products & Listings'), findsOneWidget);
      expect(find.text('Bookings & Orders'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Settings'),
        150.0,
        scrollable: find.descendant(
          of: find.byType(AdminSidebar),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Settings'), findsOneWidget);
    });

    testWidgets('LoginScreen renders identifier and password inputs', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final authState = AdminAuthState();
      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(authState: authState),
        ),
      );
      expect(find.text('DODO Universe'), findsOneWidget);
      expect(find.text('ADMINISTRATIVE ACCESS PORTAL'), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(2));
      expect(find.byType(ElevatedButton), findsOneWidget);
    });

    testWidgets('ServicesHubScreen renders Main Services and Predefined Services tabs without subcategory actions on Main Services', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ServicesHubScreen(),
          ),
        ),
      );

      expect(find.text('Main Services'), findsWidgets);
      expect(find.text('Predefined Services'), findsOneWidget);
      expect(find.text('New Main Service'), findsOneWidget);
      expect(find.text('Active Main Services (0)'), findsOneWidget);
      expect(find.text('Archived Main Services (0)'), findsOneWidget);
      expect(find.text('Expand All'), findsNothing);
      expect(find.text('Collapse All'), findsNothing);
      expect(find.text('Add Subcategory'), findsNothing);
      expect(find.text('Add Predefined Service'), findsNothing);
    });

    test('ServiceCategoryItem archivedAt and CategoryDeleteImpact deserialize correctly', () {
      final archivedCat = ServiceCategoryItem.fromJson({
        'id': 'cat_1',
        'name': 'Construction',
        'slug': 'construction',
        'is_active': true,
        'archived_at': '2026-12-04T12:00:00Z',
      });
      expect(archivedCat.isArchived, isTrue);

      final impact = CategoryDeleteImpact.fromJson({
        'category_id': 'cat_1',
        'category_name': 'Construction',
        'subcategories_count': 2,
        'predefined_services_count': 4,
        'vendor_listings_count': 3,
        'orders_count': 5,
        'has_business_records': true,
        'deletion_mode': 'soft_delete',
      });
      expect(impact.subcategoriesCount, 2);
      expect(impact.predefinedServicesCount, 4);
      expect(impact.hasBusinessRecords, isTrue);
      expect(impact.deletionMode, 'soft_delete');
    });

    test('PromotionalBannerItem & BannerCarouselConfigModel deserialize and classify lifecycle states', () {
      final live = PromotionalBannerItem.fromJson({
        'id': 'ban_1',
        'name': 'Monsoon Roof Repair',
        'image_url': 'https://example.com/admin/banners/hero.png',
        'title': 'Monsoon Check',
        'destination_type': 'main_service',
        'destination_category_id': 'cat_1',
        'destination_available': true,
        'display_order': 1,
        'is_active': true,
        'is_published': true,
      });
      expect(live.lifecycleLabel, 'Live');

      final draft = PromotionalBannerItem.fromJson({
        'id': 'ban_2',
        'name': 'Draft Banner',
        'image_url': 'https://example.com/admin/banners/draft.png',
        'destination_type': 'none',
        'is_active': true,
        'is_published': false,
      });
      expect(draft.lifecycleLabel, 'Draft');

      final unavailable = PromotionalBannerItem.fromJson({
        'id': 'ban_3',
        'name': 'Archived Target Banner',
        'image_url': 'https://example.com/admin/banners/arch.png',
        'destination_type': 'category',
        'destination_category_id': 'cat_arch',
        'destination_available': false,
        'is_active': true,
        'is_published': true,
      });
      expect(unavailable.lifecycleLabel, 'Target Unavailable');

      final cfg = BannerCarouselConfigModel.fromJson({
        'auto_rotate_enabled': false,
        'rotation_interval_seconds': 15,
        'manual_navigation_enabled': true,
      });
      expect(cfg.autoRotateEnabled, isFalse);
      expect(cfg.rotationIntervalSeconds, 15);
      expect(cfg.manualNavigationEnabled, isTrue);
    });

    testWidgets('AdminSidebar shows Promotional Banners module', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      AdminModule selected = AdminModule.dashboard;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminSidebar(
              currentModule: selected,
              userRole: 'super_admin',
              onSelectModule: (m) => selected = m,
            ),
          ),
        ),
      );

      expect(find.text('Promotional Banners'), findsOneWidget);
      await tester.tap(find.text('Promotional Banners'));
      expect(selected, AdminModule.promotionalBanners);
    });

    testWidgets('PromotionalBannersScreen renders settings, banners, and Create dialog cleanly across desktop & mobile', (tester) async {
      final fakeClient = _FakeBannerApiClient(
        config: const BannerCarouselConfigModel(
          autoRotateEnabled: true,
          rotationIntervalSeconds: 7,
          manualNavigationEnabled: true,
        ),
        categories: [
          ServiceCategoryItem.fromJson({
            'id': 'main_1',
            'name': 'Home Services',
            'slug': 'home-services',
            'is_active': true,
            'category_type': 'container',
            'allow_listings': false,
            'children': [
              {
                'id': 'sub_1',
                'parent_id': 'main_1',
                'name': 'Plumbing',
                'slug': 'plumbing',
                'is_active': true,
                'category_type': 'container',
                'allow_listings': false,
                'children': [
                  {
                    'id': 'predef_1',
                    'parent_id': 'sub_1',
                    'name': 'Tap Repair',
                    'slug': 'tap-repair',
                    'is_active': true,
                    'category_type': 'bookable_service',
                    'allow_listings': true,
                  }
                ],
              }
            ],
          }),
        ],
        banners: [
          PromotionalBannerItem(
            id: 'ban_live',
            name: 'Home Care Offer',
            imageUrl: '',
            title: 'Trusted Plumbers',
            destinationType: 'main_service',
            destinationCategoryId: 'main_1',
            destinationCategoryName: 'Home Services',
            destinationAvailable: true,
            displayOrder: 1,
            isActive: true,
            isPublished: true,
          ),
        ],
      );

      // Mobile viewport first
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PromotionalBannersScreen(client: fakeClient),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Carousel Playback Settings'), findsOneWidget);
      expect(find.text('Home Care Offer'), findsOneWidget);
      expect(find.text('New Banner'), findsOneWidget);

      // Open Create dialog and verify fields & destination options without overflow on mobile
      await tester.tap(find.text('New Banner'));
      await tester.pumpAndSettle();

      expect(find.text('Create Promotional Banner'), findsOneWidget);
      expect(find.text('Banner Name (Internal Reference) *'), findsOneWidget);
      expect(find.text('Destination Type'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Desktop viewport verification
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      expect(find.text('Carousel Playback Settings'), findsOneWidget);
      expect(find.text('Home Care Offer'), findsOneWidget);
    });
  });
}

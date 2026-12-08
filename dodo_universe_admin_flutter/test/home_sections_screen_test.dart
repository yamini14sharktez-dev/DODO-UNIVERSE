import 'package:dodo_universe_admin/core/api_client.dart';
import 'package:dodo_universe_admin/core/models.dart';
import 'package:dodo_universe_admin/screens/home_sections_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeHomeSectionsApiClient implements AdminApiClient {
  final List<ServiceCategoryItem> categories;
  HomeServiceSectionsData sectionsData;
  final Map<String, List<HomeServiceSectionEntry>> savedPayloads = {};

  _FakeHomeSectionsApiClient({
    required this.categories,
    required this.sectionsData,
  });

  @override
  Future<List<ServiceCategoryItem>> getCategories() async => categories;

  @override
  Future<HomeServiceSectionsData> getHomeServiceSections() async =>
      sectionsData;

  @override
  Future<List<HomeServiceSectionEntry>> saveHomeServiceSection(
    String sectionType,
    List<HomeServiceSectionEntry> items,
  ) async {
    final normalized = [
      for (int i = 0; i < items.length; i++) items[i].copyWith(displayOrder: i),
    ];
    savedPayloads[sectionType] = normalized;
    if (sectionType == 'our_services') {
      sectionsData = HomeServiceSectionsData(
        ourServices: normalized,
        popularServices: sectionsData.popularServices,
      );
    } else {
      sectionsData = HomeServiceSectionsData(
        ourServices: sectionsData.ourServices,
        popularServices: normalized,
      );
    }
    return normalized;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  List<ServiceCategoryItem> buildCategories() => [
        ServiceCategoryItem(
          id: 'cat-bricks',
          name: 'Bricks',
          slug: 'bricks',
          sortOrder: 1,
          isActive: true,
          categoryType: 'product',
          allowListings: true,
        ),
        ServiceCategoryItem(
          id: 'cat-red-bricks',
          parentId: 'cat-bricks',
          name: 'Red Bricks',
          slug: 'red-bricks',
          sortOrder: 1,
          isActive: true,
          categoryType: 'product',
          allowListings: true,
        ),
        ServiceCategoryItem(
          id: 'cat-labour',
          name: 'Labour',
          slug: 'labour',
          sortOrder: 2,
          isActive: true,
          categoryType: 'service',
          allowListings: true,
        ),
      ];

  void setViewport(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
  }

  void resetViewport(WidgetTester tester) {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  }

  testWidgets(
      'HomeSectionsScreen browses Main Services only, configures both sections, reorders, toggles, removes, and saves',
      (tester) async {
    final fakeClient = _FakeHomeSectionsApiClient(
      categories: buildCategories(),
      sectionsData: const HomeServiceSectionsData(
        ourServices: [],
        popularServices: [],
      ),
    );

    setViewport(tester, const Size(1280, 900));
    addTearDown(() => resetViewport(tester));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeSectionsScreen(client: fakeClient),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Only root Main Services appear in browser (subcategories excluded).
    expect(find.text('Bricks'), findsOneWidget);
    expect(find.text('Labour'), findsOneWidget);
    expect(find.text('Red Bricks'), findsNothing);
    expect(find.text('Customer Home Preview — Our Services (0 active)'),
        findsOneWidget);

    // Add Bricks then Labour to Our Services.
    await tester.tap(find.text('Add').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add').first);
    await tester.pumpAndSettle();

    expect(find.text('Customer Home Preview — Our Services (2 active)'),
        findsOneWidget);

    // Reorder Labour (index 1) up before Bricks.
    final moveUpButtons = find.byTooltip('Move Up');
    await tester.tap(moveUpButtons.at(1));
    await tester.pumpAndSettle();

    // Toggle first switch inactive -> preview active count drops to 1.
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(find.text('Customer Home Preview — Our Services (1 active)'),
        findsOneWidget);

    // Remove first item (Labour).
    await tester.tap(find.byTooltip('Remove from section').first);
    await tester.pumpAndSettle();
    expect(find.text('Customer Home Preview — Our Services (1 active)'),
        findsOneWidget);

    // Save Our Services.
    await tester.tap(find.text('Save Configuration'));
    await tester.pumpAndSettle();

    expect(fakeClient.savedPayloads['our_services']?.length, 1);
    expect(
        fakeClient.savedPayloads['our_services']?.first.categoryId, 'cat-bricks');

    // Switch to Popular Services tab and add the same Bricks Main Service.
    await tester.tap(find.text('Popular Services'));
    await tester.pumpAndSettle();

    expect(find.text('Popular Services Configuration'), findsOneWidget);
    await tester.tap(find.text('Add').first);
    await tester.pumpAndSettle();
    expect(find.text('Customer Home Preview — Popular Services (1 active)'),
        findsOneWidget);

    await tester.tap(find.text('Save Configuration'));
    await tester.pumpAndSettle();

    expect(fakeClient.savedPayloads['popular_services']?.length, 1);
    expect(fakeClient.savedPayloads['popular_services']?.first.categoryId,
        'cat-bricks');
  });

  testWidgets('HomeSectionsScreen adapts cleanly on mobile viewport (400x800)',
      (tester) async {
    final fakeClient = _FakeHomeSectionsApiClient(
      categories: buildCategories(),
      sectionsData: const HomeServiceSectionsData(
        ourServices: [
          HomeServiceSectionEntry(
            sectionType: 'our_services',
            categoryId: 'cat-bricks',
            displayOrder: 0,
            isActive: true,
            name: 'Bricks',
          ),
        ],
        popularServices: [],
      ),
    );

    setViewport(tester, const Size(400, 800));
    addTearDown(() => resetViewport(tester));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeSectionsScreen(client: fakeClient),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Our Services Configuration'), findsOneWidget);
    expect(find.text('Existing Main Services'), findsOneWidget);
  });
}

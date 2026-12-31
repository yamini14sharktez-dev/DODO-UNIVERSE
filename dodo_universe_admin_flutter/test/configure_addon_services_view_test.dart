import 'package:dodo_universe_admin/core/models.dart';
import 'package:dodo_universe_admin/screens/configure_addon_services_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final services = [
    ServiceCategoryItem(
      id: 'svc-bricks',
      name: 'Bricks',
      slug: 'bricks',
      isActive: true,
      sortOrder: 1,
      categoryType: 'container',
      allowListings: false,
    ),
    ServiceCategoryItem(
      id: 'svc-transport',
      name: 'Transportation',
      slug: 'transportation',
      isActive: true,
      sortOrder: 2,
      categoryType: 'container',
      allowListings: false,
    ),
    ServiceCategoryItem(
      id: 'svc-loading',
      name: 'Loading',
      slug: 'loading',
      isActive: true,
      sortOrder: 3,
      categoryType: 'container',
      allowListings: false,
    ),
  ];

  testWidgets(
      'ConfigureAddonServicesView hides selected main service from add-ons and saves payload',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    String? savedMainId;
    List<Map<String, dynamic>>? savedPayload;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConfigureAddonServicesView(
            allServices: services,
            loadMappingsOverride: (_) async => const [],
            saveAddonsOverride: (mainId, addons) async {
              savedMainId = mainId;
              savedPayload = addons;
              return const [];
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Bricks is selected first alphabetically; Transportation and Loading should appear as add-on cards
    expect(find.text('Select Main Service'), findsOneWidget);
    expect(find.text('Choose Add-on Services'), findsOneWidget);
    expect(find.text('Customer View Preview'), findsOneWidget);
    expect(find.text('Transportation'), findsWidgets);
    expect(find.text('Loading'), findsWidgets);

    // Select Transportation as an add-on
    await tester.tap(find.text('Transportation').first);
    await tester.pumpAndSettle();

    // Matrix columns should appear now that 1 add-on is selected
    expect(find.text('Partner Vendor'), findsOneWidget);
    expect(find.text('Customer Self-Arrange'), findsOneWidget);

    // Save Configuration
    await tester.ensureVisible(find.text('Save Configuration'));
    await tester.tap(find.text('Save Configuration'));
    await tester.pumpAndSettle();

    expect(savedMainId, 'svc-bricks');
    expect(savedPayload, isNotNull);
    expect(savedPayload!.length, 1);
    expect(savedPayload!.first['addon_service_id'], 'svc-transport');
    expect(savedPayload!.first['allow_partner_vendor'], true);
  });

  testWidgets('ConfigureAddonServicesView renders cleanly on mobile viewport',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConfigureAddonServicesView(
            allServices: services,
            loadMappingsOverride: (_) async => const [],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Select Main Service'), findsOneWidget);
    expect(find.text('Customer View Preview'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

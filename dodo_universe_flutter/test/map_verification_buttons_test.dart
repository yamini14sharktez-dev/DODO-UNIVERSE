import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/location/external_map_launcher.dart';
import 'package:dodo_universe/core/theme/app_theme.dart';
import 'package:dodo_universe/screens/account/account_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('Builds official free Google Maps and Street View URLs cleanly', () {
    expect(
      buildGoogleMapsUrl(16.0395598, 79.3050712),
      'https://www.google.com/maps/search/?api=1&query=16.039560,79.305071',
    );
    expect(
      buildGoogleStreetViewUrl(16.0395598, 79.3050712),
      'https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=16.039560,79.305071',
    );
  });

  test('Extracts coordinates from nested delivery_address and direct keys', () {
    final fromDirect = extractCoordinatesFromAny({
      'latitude': 17.44,
      'longitude': 78.39,
    });
    expect(fromDirect, isNotNull);
    expect(fromDirect!.lat, 17.44);
    expect(fromDirect.lng, 78.39);

    final fromOrderDetails = extractCoordinatesFromAny({
      'delivery_address': {
        'delivery_lat': '16.03956',
        'delivery_lng': '79.30507',
      },
    });
    expect(fromOrderDetails, isNotNull);
    expect(fromOrderDetails!.lat, closeTo(16.03956, 0.0001));
    expect(fromOrderDetails.lng, closeTo(79.30507, 0.0001));

    expect(extractCoordinatesFromAny({'city': 'Hyderabad'}), isNull);
  });

  test(
      'formatCompactPlaceLabel includes neighborhood/area before city when present',
      () {
    expect(
      formatCompactPlaceLabel({
        'label': 'Home',
        'address_line1': 'Begumpet',
        'address_line2': 'Begumpet',
        'city': 'Hyderabad',
      }),
      'Begumpet, Hyderabad',
    );
    expect(
      formatCompactPlaceLabel({
        'address_line1': 'JNTU College, Nizampet Road',
        'city': 'Hyderabad',
      }),
      'JNTU College, Hyderabad',
    );
    expect(
      formatCompactPlaceLabel({
        'landmark': 'Nizampet - Miyapur Road Mumbai Highway',
        'full_address':
            'JNTU College, Nizampet - Miyapur Road Mumbai Highway, Hyderabad, Telangana, 500085',
        'city': 'Hyderabad',
      }),
      'JNTU College, Hyderabad',
    );
    expect(
      formatCompactPlaceLabel({
        'full_address': 'KPHB, Hyderabad, Telangana, 500072',
        'city': 'Hyderabad',
      }),
      'KPHB, Hyderabad',
    );
    expect(
      formatCompactPlaceLabel({
        'address_line1': 'Panthangi',
        'city': 'Panthangi',
      }),
      'Panthangi',
    );
    expect(
      formatCompactPlaceLabel({'city': 'Hyderabad'}),
      'Hyderabad',
    );
  });

  testWidgets(
      'MapVerificationButtons renders both free inspection buttons cleanly at 360px',
      (tester) async {
    tester.view.physicalSize = const Size(360, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(12),
            child: MapVerificationButtons(
              lat: 16.03956,
              lng: 79.30507,
              helperLabel: 'Verify your shop, brand or warehouse pin:',
            ),
          ),
        ),
      ),
    );

    expect(
        find.text('Verify your shop, brand or warehouse pin:'), findsOneWidget);
    expect(find.text('View on Google Maps'), findsOneWidget);
    expect(find.text('Open Street View'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'SavedAddressesCard shows only default address initially and expands on tap',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final client = ApiClient(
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
                    'id': 'a1',
                    'label': 'Site',
                    'full_address': 'JNTU College, Hyderabad, 500085',
                    'city': 'Hyderabad',
                    'is_default': true,
                  },
                  {
                    'id': 'a2',
                    'label': 'Home',
                    'full_address': 'Begumpet, Hyderabad, 500016',
                    'city': 'Hyderabad',
                    'is_default': false,
                  },
                  {
                    'id': 'a3',
                    'label': 'Home',
                    'full_address': 'Panthangi, Telangana, 508252',
                    'city': 'Panthangi',
                    'is_default': false,
                  },
                ],
              },
            }),
            200,
          );
        }
        return http.Response('{"success":true,"data":{}}', 200);
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SavedAddressesCard(apiClient: client),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Only default address shown initially + clean toggle button for remaining 2
    expect(find.text('JNTU College, Hyderabad, 500085'), findsOneWidget);
    expect(find.text('Begumpet, Hyderabad, 500016'), findsNothing);
    expect(find.text('Panthangi, Telangana, 508252'), findsNothing);
    expect(find.text('View 2 more saved addresses'), findsOneWidget);

    await tester.tap(find.byKey(const Key('toggle_all_addresses_button')));
    await tester.pumpAndSettle();

    expect(find.text('Begumpet, Hyderabad, 500016'), findsOneWidget);
    expect(find.text('Panthangi, Telangana, 508252'), findsOneWidget);
    expect(find.text('Show only default address'), findsOneWidget);
  });
}

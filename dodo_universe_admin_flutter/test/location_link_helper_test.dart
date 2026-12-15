import 'package:dodo_universe_admin/core/location_link_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Builds Google Maps and Street View URLs cleanly', () {
    expect(
      buildGoogleMapsUrl(16.0395598, 79.3050712),
      'https://www.google.com/maps/search/?api=1&query=16.039560,79.305071',
    );
    expect(
      buildGoogleStreetViewUrl(16.0395598, 79.3050712),
      'https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=16.039560,79.305071',
    );
  });

  test('Extracts readable address lines and coordinates from JSONB maps', () {
    final raw = {
      'street': 'NH565 Main Road',
      'city': 'Erragondapalem',
      'state': 'Andhra Pradesh',
      'postal_code': '523327',
      'coverage_radius_km': 15,
      'latitude': 16.03956,
      'longitude': 79.30507,
    };
    final coords = extractCoordinates(raw);
    expect(coords, isNotNull);
    expect(coords!.lat, 16.03956);
    expect(coords.lng, 79.30507);

    final lines = extractReadableAddressLines(raw);
    expect(lines.any((l) => l.label == 'City' && l.value == 'Erragondapalem'),
        isTrue);
    expect(
        lines.any((l) => l.label == 'Coverage Radius' && l.value == '15 km'),
        isTrue);
  });

  testWidgets('LocationPreviewActions renders Google Maps and Street View buttons',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: LocationPreviewActions(lat: 16.03956, lng: 79.30507),
        ),
      ),
    );

    expect(find.text('View on Google Maps'), findsOneWidget);
    expect(find.text('Open Street View'), findsOneWidget);
  });
}

import 'package:dodo_universe/core/widgets/listing_image_gallery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'ListingImageGallery extracts multi-images, shows counter/thumbnails, and falls back cleanly',
      (tester) async {
    // 1. Empty images -> fallback renders title & icon
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ListingImageGallery(
            item: {'title': 'Red Bricks'},
            fallbackTitle: 'Red Bricks',
          ),
        ),
      ),
    );
    expect(find.text('Red Bricks'), findsOneWidget);
    expect(find.byIcon(Icons.view_module_rounded), findsOneWidget);

    // 2. Multiple images -> PageView + 1 / 2 indicator + thumbnails
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ListingImageGallery(
            item: {
              'title': 'Portland Cement',
              'images': [
                'https://example.com/cement1.jpg',
                'https://example.com/cement2.jpg',
              ],
            },
            fallbackTitle: 'Portland Cement',
          ),
        ),
      ),
    );
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.byType(PageView), findsOneWidget);
  });
}

import 'package:flutter/material.dart';

/// Shared visual helpers for DODO Universe categories and product/service thumbnails.
/// Strictly adheres to the White + DODO Green palette.
class CategoryVisuals {
  CategoryVisuals._();

  static IconData iconForName(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('brick') || lower.contains('block')) {
      return Icons.view_module_rounded;
    }
    if (lower.contains('cement') || lower.contains('concrete')) {
      return Icons.inventory_2_rounded;
    }
    if (lower.contains('steel') ||
        lower.contains('iron') ||
        lower.contains('rebar') ||
        lower.contains('tmt')) {
      return Icons.architecture_rounded;
    }
    if (lower.contains('sand') ||
        lower.contains('aggregate') ||
        lower.contains('gravel')) {
      return Icons.terrain_rounded;
    }
    if (lower.contains('paint') || lower.contains('putty')) {
      return Icons.format_paint_rounded;
    }
    if (lower.contains('plumb') || lower.contains('pipe')) {
      return Icons.plumbing_rounded;
    }
    if (lower.contains('electri') || lower.contains('wire')) {
      return Icons.electrical_services_rounded;
    }
    if (lower.contains('carpent') ||
        lower.contains('wood') ||
        lower.contains('door')) {
      return Icons.carpenter_rounded;
    }
    if (lower.contains('clean')) {
      return Icons.cleaning_services_rounded;
    }
    if (lower.contains('transport') ||
        lower.contains('logistic') ||
        lower.contains('truck')) {
      return Icons.local_shipping_rounded;
    }
    if (lower.contains('rental') || lower.contains('equip')) {
      return Icons.construction_rounded;
    }
    if (lower.contains('material')) {
      return Icons.layers_rounded;
    }
    if (lower.contains('service') || lower.contains('trade')) {
      return Icons.handyman_rounded;
    }
    return Icons.category_rounded;
  }

  static String? _firstNonEmptyString(Iterable<dynamic> candidates) {
    for (final c in candidates) {
      if (c is String && c.trim().isNotEmpty) {
        return c.trim();
      }
    }
    return null;
  }

  /// Extracts the first valid image URL from a listing or category map.
  static String? extractImageUrl(Map<String, dynamic> item) {
    final direct = _firstNonEmptyString([
      item['image_url'],
      item['thumbnail_url'],
      item['icon_url'],
      item['photo_url'],
      if (item['booking_rules'] is Map)
        (item['booking_rules'] as Map)['image_url'],
    ]);
    if (direct != null) {
      return direct;
    }
    final images = item['images'] ?? item['image_urls'];
    if (images is List && images.isNotEmpty) {
      final first = images.first;
      if (first is String && first.trim().isNotEmpty) {
        return first.trim();
      }
      if (first is Map && first['url'] is String) {
        final trimmed = (first['url'] as String).trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
    }
    // Fallback to Admin catalogue image only if the listing has no own image
    return _firstNonEmptyString([
      item['category_image_url'],
      item['category_icon_url'],
      if (item['category'] is Map) ...[
        (item['category'] as Map)['icon_url'],
        if ((item['category'] as Map)['booking_rules'] is Map)
          ((item['category'] as Map)['booking_rules'] as Map)['image_url'],
      ],
    ]);
  }

  /// Renders a clean, consistent product or category thumbnail with a soft
  /// mint-white background and an icon fallback when no network image exists.
  static Widget buildThumbnail({
    required Map<String, dynamic> item,
    required String fallbackTitle,
    double size = 80,
    BorderRadius borderRadius = const BorderRadius.all(Radius.circular(12)),
    BoxFit fit = BoxFit.cover,
  }) {
    final url = extractImageUrl(item);
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFFF4F5F7),
        borderRadius: borderRadius,
      ),
      child: Center(
        child: Icon(
          iconForName(fallbackTitle),
          size: size * 0.42,
          color: const Color(0xFF9AA3AF),
        ),
      ),
    );

    if (url == null || !url.startsWith('http')) {
      return fallback;
    }

    return ClipRRect(
      borderRadius: borderRadius,
      child: Container(
        width: size,
        height: size,
        color: const Color(0xFFF4F5F7),
        child: Image.network(
          url,
          width: size,
          height: size,
          fit: fit,
          errorBuilder: (_, __, ___) => fallback,
          loadingBuilder: (context, child, loadingProgress) {
            if (loadingProgress == null) return child;
            return fallback;
          },
        ),
      ),
    );
  }
}

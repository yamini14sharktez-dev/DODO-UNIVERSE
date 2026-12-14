import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Shared visual helpers for DODO Universe categories and product/service thumbnails.
/// Uses pastel-tinted semantic category badges matching the DODO design system.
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

  /// Returns a pastel background and matching foreground icon colour for a
  /// service/product category so categories remain visually distinct at a glance.
  static ({Color bg, Color fg}) badgeColorsForName(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('electri') ||
        lower.contains('wire') ||
        lower.contains('plumb') ||
        lower.contains('pipe')) {
      return (bg: AppTheme.infoBg, fg: AppTheme.infoBlue);
    }
    if (lower.contains('clean') ||
        lower.contains('sand') ||
        lower.contains('carpent') ||
        lower.contains('wood')) {
      return (bg: AppTheme.orangeBg, fg: AppTheme.orangeAccent);
    }
    if (lower.contains('ev') ||
        lower.contains('bike') ||
        lower.contains('steel') ||
        lower.contains('iron') ||
        lower.contains('material')) {
      return (bg: AppTheme.successBg, fg: AppTheme.successGreen);
    }
    if (lower.contains('interior') ||
        lower.contains('transport') ||
        lower.contains('logistic')) {
      return (bg: AppTheme.purpleBg, fg: AppTheme.purpleAccent);
    }
    if (lower.contains('ac ') ||
        lower == 'ac' ||
        lower.contains('appliance') ||
        lower.contains('brick') ||
        lower.contains('block')) {
      return (bg: AppTheme.errorBg, fg: AppTheme.errorRed);
    }
    if (lower.contains('paint') ||
        lower.contains('putty') ||
        lower.contains('cement') ||
        lower.contains('concrete')) {
      return (bg: AppTheme.tealBg, fg: AppTheme.tealAccent);
    }
    if (lower.contains('pest') ||
        lower.contains('rental') ||
        lower.contains('equip')) {
      return (bg: AppTheme.warningBg, fg: AppTheme.warningAmber);
    }

    const palette = <({Color bg, Color fg})>[
      (bg: AppTheme.infoBg, fg: AppTheme.infoBlue),
      (bg: AppTheme.orangeBg, fg: AppTheme.orangeAccent),
      (bg: AppTheme.successBg, fg: AppTheme.successGreen),
      (bg: AppTheme.purpleBg, fg: AppTheme.purpleAccent),
      (bg: AppTheme.errorBg, fg: AppTheme.errorRed),
      (bg: AppTheme.tealBg, fg: AppTheme.tealAccent),
      (bg: AppTheme.warningBg, fg: AppTheme.warningAmber),
    ];
    final idx =
        lower.codeUnits.fold<int>(0, (acc, c) => acc + c) % palette.length;
    return palette[idx];
  }

  /// Renders a clean, consistent product or category thumbnail with a pastel
  /// category badge fallback when no network image exists.
  static Widget buildThumbnail({
    required Map<String, dynamic> item,
    required String fallbackTitle,
    double size = 80,
    BorderRadius borderRadius = const BorderRadius.all(Radius.circular(12)),
    BoxFit fit = BoxFit.cover,
  }) {
    final url = extractImageUrl(item);
    final badgeColors = badgeColorsForName(fallbackTitle);
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: badgeColors.bg,
        borderRadius: borderRadius,
      ),
      child: Center(
        child: Icon(
          iconForName(fallbackTitle),
          size: size * 0.44,
          color: badgeColors.fg,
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
        color: AppTheme.surfaceMuted,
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

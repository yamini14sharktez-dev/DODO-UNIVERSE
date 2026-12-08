import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'category_visuals.dart';

/// Multi-image gallery for product and service detail views with thumbnail strip
/// and graceful CategoryVisuals fallback when no image URLs are present.
class ListingImageGallery extends StatefulWidget {
  final Map<String, dynamic> item;
  final String fallbackTitle;
  final double height;

  const ListingImageGallery({
    super.key,
    required this.item,
    required this.fallbackTitle,
    this.height = 190,
  });

  static List<String> extractUrls(Map<String, dynamic> item) {
    final seen = <String>{};
    final urls = <String>[];

    void addUrl(dynamic raw) {
      if (raw is String) {
        final trimmed = raw.trim();
        if (trimmed.startsWith('http') && seen.add(trimmed)) {
          urls.add(trimmed);
        }
      } else if (raw is Map && raw['url'] is String) {
        final trimmed = (raw['url'] as String).trim();
        if (trimmed.startsWith('http') && seen.add(trimmed)) {
          urls.add(trimmed);
        }
      }
    }

    final list = item['images'] ?? item['image_urls'];
    if (list is List) {
      for (final entry in list) {
        addUrl(entry);
      }
    }
    addUrl(item['image_url']);
    addUrl(item['thumbnail_url']);
    addUrl(item['photo_url']);

    // Fallback to Admin catalogue image only when the vendor listing has no own images
    if (urls.isEmpty) {
      addUrl(item['category_image_url']);
      addUrl(item['category_icon_url']);
      if (item['category'] is Map) {
        final cat = item['category'] as Map;
        addUrl(cat['icon_url']);
        if (cat['booking_rules'] is Map) {
          addUrl((cat['booking_rules'] as Map)['image_url']);
        }
      }
    }
    return urls;
  }

  @override
  State<ListingImageGallery> createState() => _ListingImageGalleryState();
}

class _ListingImageGalleryState extends State<ListingImageGallery> {
  late final PageController _pageController;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Widget _buildFallback() {
    return Container(
      height: widget.height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFF4F5F7),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            CategoryVisuals.iconForName(widget.fallbackTitle),
            size: 48,
            color: const Color(0xFF9AA3AF),
          ),
          const SizedBox(height: 8),
          Text(
            widget.fallbackTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.grey.shade700,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final urls = ListingImageGallery.extractUrls(widget.item);
    if (urls.isEmpty) {
      return _buildFallback();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Container(
                height: widget.height,
                width: double.infinity,
                color: const Color(0xFFF3FBF7),
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: urls.length,
                  onPageChanged: (index) {
                    setState(() => _currentIndex = index);
                  },
                  itemBuilder: (context, index) {
                    return Image.network(
                      urls[index],
                      width: double.infinity,
                      height: widget.height,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _buildFallback(),
                      loadingBuilder: (context, child, loadingProgress) {
                        if (loadingProgress == null) return child;
                        return const Center(
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppTheme.primaryGreen,
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ),
            if (urls.length > 1)
              Positioned(
                right: 10,
                bottom: 10,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${_currentIndex + 1} / ${urls.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (urls.length > 1) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 54,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: urls.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final selected = index == _currentIndex;
                return GestureDetector(
                  onTap: () {
                    _pageController.animateToPage(
                      index,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                    );
                  },
                  child: Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: selected
                            ? AppTheme.primaryGreen
                            : Colors.grey.shade300,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        urls[index],
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Icon(
                          CategoryVisuals.iconForName(widget.fallbackTitle),
                          color: AppTheme.primaryGreen,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

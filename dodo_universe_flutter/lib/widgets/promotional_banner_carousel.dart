import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';

class PromotionalBannerModel {
  final String id;
  final String name;
  final String imageUrl;
  final String? title;
  final String? subtitle;
  final String? buttonText;
  final String destinationType;
  final String? destinationCategoryId;
  final String? destinationCategoryName;
  final int displayOrder;

  const PromotionalBannerModel({
    required this.id,
    required this.name,
    required this.imageUrl,
    this.title,
    this.subtitle,
    this.buttonText,
    required this.destinationType,
    this.destinationCategoryId,
    this.destinationCategoryName,
    this.displayOrder = 0,
  });

  bool get hasDestination =>
      destinationType != 'none' &&
      destinationCategoryId != null &&
      destinationCategoryId!.trim().isNotEmpty;

  factory PromotionalBannerModel.fromJson(Map<String, dynamic> json) {
    return PromotionalBannerModel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      imageUrl: json['image_url']?.toString() ?? '',
      title: json['title']?.toString().trim(),
      subtitle: json['subtitle']?.toString().trim(),
      buttonText: json['button_text']?.toString().trim(),
      destinationType: json['destination_type']?.toString().trim() ?? 'none',
      destinationCategoryId:
          json['destination_category_id']?.toString().trim(),
      destinationCategoryName:
          json['destination_category_name']?.toString().trim(),
      displayOrder: (json['display_order'] as num?)?.toInt() ?? 0,
    );
  }
}

class BannerCarouselConfigModel {
  final bool autoRotateEnabled;
  final int rotationIntervalSeconds;
  final bool manualNavigationEnabled;

  const BannerCarouselConfigModel({
    this.autoRotateEnabled = true,
    this.rotationIntervalSeconds = 5,
    this.manualNavigationEnabled = true,
  });

  factory BannerCarouselConfigModel.fromJson(Map<String, dynamic> json) {
    final secs = (json['rotation_interval_seconds'] as num?)?.toInt() ?? 5;
    return BannerCarouselConfigModel(
      autoRotateEnabled: json['auto_rotate_enabled'] as bool? ?? true,
      rotationIntervalSeconds: secs.clamp(2, 60),
      manualNavigationEnabled:
          json['manual_navigation_enabled'] as bool? ?? true,
    );
  }
}

/// Admin-driven horizontal promotional banner carousel for Customer Home.
/// Collapses cleanly to zero height when [banners] is empty.
class PromotionalBannerCarousel extends StatefulWidget {
  final List<PromotionalBannerModel> banners;
  final BannerCarouselConfigModel config;
  final ValueChanged<PromotionalBannerModel> onBannerTap;

  const PromotionalBannerCarousel({
    super.key,
    required this.banners,
    required this.config,
    required this.onBannerTap,
  });

  @override
  State<PromotionalBannerCarousel> createState() =>
      _PromotionalBannerCarouselState();
}

class _PromotionalBannerCarouselState extends State<PromotionalBannerCarousel> {
  late final PageController _pageController = PageController();
  Timer? _autoRotateTimer;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _syncAutoRotateTimer();
  }

  @override
  void didUpdateWidget(covariant PromotionalBannerCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.banners.isEmpty) {
      _currentIndex = 0;
    } else if (_currentIndex >= widget.banners.length) {
      _currentIndex = 0;
      if (_pageController.hasClients) {
        _pageController.jumpToPage(0);
      }
    }
    if (oldWidget.banners.length != widget.banners.length ||
        oldWidget.config.autoRotateEnabled != widget.config.autoRotateEnabled ||
        oldWidget.config.rotationIntervalSeconds !=
            widget.config.rotationIntervalSeconds) {
      _syncAutoRotateTimer();
    }
  }

  @override
  void dispose() {
    _autoRotateTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  void _syncAutoRotateTimer() {
    _autoRotateTimer?.cancel();
    _autoRotateTimer = null;
    if (!widget.config.autoRotateEnabled || widget.banners.length <= 1) {
      return;
    }
    final seconds = widget.config.rotationIntervalSeconds.clamp(2, 60);
    _autoRotateTimer = Timer.periodic(Duration(seconds: seconds), (_) {
      if (!mounted || widget.banners.length <= 1 || !_pageController.hasClients) {
        return;
      }
      final next = (_currentIndex + 1) % widget.banners.length;
      _animateToPage(next);
    });
  }

  void _animateToPage(int index) {
    if (!_pageController.hasClients || widget.banners.isEmpty) return;
    final target = index.clamp(0, widget.banners.length - 1);
    _pageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
  }

  void _goToManualPage(int delta) {
    if (widget.banners.length <= 1) return;
    final next = (_currentIndex + delta + widget.banners.length) %
        widget.banners.length;
    _animateToPage(next);
    _syncAutoRotateTimer();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.banners.isEmpty) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final isDesktop = maxW >= 1024;
        final isTablet = maxW >= 600 && maxW < 1024;

        final bannerHeight = isDesktop
            ? math.min(350.0, math.max(250.0, maxW * 0.25))
            : (isTablet
                ? math.min(250.0, math.max(196.0, maxW * 0.30))
                : math.min(200.0, math.max(164.0, maxW * 0.46)));

        final showArrows = widget.config.manualNavigationEnabled &&
            widget.banners.length > 1 &&
            maxW >= 600;
        final showIndicators =
            widget.config.manualNavigationEnabled && widget.banners.length > 1;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: bannerHeight,
              decoration: BoxDecoration(
                color: AppTheme.surfaceWhite,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppTheme.borderSubtle),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.06),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n is ScrollStartNotification &&
                          n.dragDetails != null) {
                        _syncAutoRotateTimer();
                      }
                      return false;
                    },
                    child: PageView.builder(
                      controller: _pageController,
                      itemCount: widget.banners.length,
                      onPageChanged: (idx) {
                        if (mounted) {
                          setState(() => _currentIndex = idx);
                        }
                      },
                      itemBuilder: (context, index) => _BannerSlide(
                        banner: widget.banners[index],
                        isDesktop: isDesktop,
                        isTablet: isTablet,
                        onTap: () => widget.onBannerTap(widget.banners[index]),
                      ),
                    ),
                  ),
                  if (showArrows) ...[
                    Positioned(
                      left: 14,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: _CarouselArrowButton(
                          key: const Key('banner_carousel_prev'),
                          icon: Icons.chevron_left_rounded,
                          tooltip: 'Previous banner',
                          onPressed: () => _goToManualPage(-1),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 14,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: _CarouselArrowButton(
                          key: const Key('banner_carousel_next'),
                          icon: Icons.chevron_right_rounded,
                          tooltip: 'Next banner',
                          onPressed: () => _goToManualPage(1),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (showIndicators) ...[
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(widget.banners.length, (i) {
                  final active = i == _currentIndex;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: InkWell(
                      key: Key('banner_indicator_$i'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: () {
                        _animateToPage(i);
                        _syncAutoRotateTimer();
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        width: active ? 22 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: active
                              ? AppTheme.primaryGreen
                              : AppTheme.borderSubtle,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _BannerSlide extends StatelessWidget {
  final PromotionalBannerModel banner;
  final bool isDesktop;
  final bool isTablet;
  final VoidCallback onTap;

  const _BannerSlide({
    required this.banner,
    required this.isDesktop,
    required this.isTablet,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final title = banner.title ?? '';
    final subtitle = banner.subtitle ?? '';
    final buttonText = banner.buttonText ?? '';
    final hasOverlay =
        title.isNotEmpty || subtitle.isNotEmpty || buttonText.isNotEmpty;

    final fallback = Container(
      color: AppTheme.surfaceMuted,
      child: const Center(
        child: Icon(
          Icons.image_outlined,
          size: 42,
          color: AppTheme.textMuted,
        ),
      ),
    );

    final imageWidget = banner.imageUrl.startsWith('http')
        ? Image.network(
            banner.imageUrl,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            loadingBuilder: (context, child, progress) {
              if (progress == null) return child;
              return Container(
                color: AppTheme.surfaceMuted,
                child: const Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: AppTheme.primaryGreen,
                    ),
                  ),
                ),
              );
            },
            errorBuilder: (_, __, ___) => fallback,
          )
        : fallback;

    return MouseRegion(
      cursor: banner.hasDestination
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: banner.hasDestination ? onTap : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              imageWidget,
              if (hasOverlay)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isDesktop ? 28 : (isTablet ? 22 : 14),
                      vertical: isDesktop ? 20 : 12,
                    ),
                    color: const Color(0xFF0F172A).withValues(alpha: 0.56),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (title.isNotEmpty)
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: isDesktop
                                        ? 22
                                        : (isTablet ? 18 : 15),
                                    height: 1.2,
                                  ),
                                ),
                              if (subtitle.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.92),
                                    fontSize: isDesktop ? 14 : 12,
                                    height: 1.3,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (buttonText.isNotEmpty) ...[
                          const SizedBox(width: 12),
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: isDesktop ? 18 : 12,
                              vertical: isDesktop ? 10 : 7,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryGreen,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              buttonText,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: isDesktop ? 13.5 : 12,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CarouselArrowButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  const _CarouselArrowButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surfaceWhite.withValues(alpha: 0.94),
      shape: const CircleBorder(),
      elevation: 2,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: Tooltip(
          message: tooltip,
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Icon(icon, color: AppTheme.primaryGreen, size: 22),
          ),
        ),
      ),
    );
  }
}

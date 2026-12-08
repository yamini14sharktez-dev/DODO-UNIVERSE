import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/category_visuals.dart';
import '../../widgets/promotional_banner_carousel.dart';

/// MarketplaceHomeScreen: DODO Green & White customer landing screen with
/// Promotional Banner Carousel, Admin-configured Our Services carousel,
/// Admin-configured Popular Services carousel (filtered by vendor/address eligibility),
/// and desktop-only footer.
class MarketplaceHomeScreen extends StatefulWidget {
  final ValueChanged<Map<String, dynamic>>? onSelectCategory;
  final ValueChanged<Map<String, dynamic>>? onSelectPopularService;
  final VoidCallback onNavigateToExplore;
  final VoidCallback onOrderPlaced;
  final Map<String, dynamic>? selectedAddress;
  final VoidCallback? onOpenLocationSelector;
  final Widget? footer;
  final bool isTabActive;

  const MarketplaceHomeScreen({
    super.key,
    this.onSelectCategory,
    this.onSelectPopularService,
    required this.onNavigateToExplore,
    required this.onOrderPlaced,
    this.selectedAddress,
    this.onOpenLocationSelector,
    this.footer,
    this.isTabActive = true,
  });

  @override
  State<MarketplaceHomeScreen> createState() => _MarketplaceHomeScreenState();
}

class _MarketplaceHomeScreenState extends State<MarketplaceHomeScreen>
    with AutoRefreshMixin<MarketplaceHomeScreen> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  final ScrollController _ourServicesCtrl = ScrollController();
  final ScrollController _popularServicesCtrl = ScrollController();

  List<Map<String, dynamic>> _ourServices = [];
  List<Map<String, dynamic>> _popularServices = [];
  List<PromotionalBannerModel> _banners = [];
  BannerCarouselConfigModel _carouselConfig = const BannerCarouselConfigModel();
  bool _bannersLoaded = false;
  bool _isLoading = false;
  String? _error;

  @override
  Set<SyncTopic> get syncTopics =>
      const {SyncTopic.home, SyncTopic.addresses};

  @override
  Duration get passiveRefreshCooldown => const Duration(seconds: 60);

  @override
  bool get initialTabVisible => widget.isTabActive;

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadMarketplaceData(silent: silent);

  @override
  void initState() {
    super.initState();
    _loadMarketplaceData();
  }

  @override
  void didUpdateWidget(covariant MarketplaceHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isTabActive != oldWidget.isTabActive) {
      setTabVisible(widget.isTabActive);
    }
    final oldCoords =
        ApiClient.extractAddressCoordinates(oldWidget.selectedAddress);
    final newCoords =
        ApiClient.extractAddressCoordinates(widget.selectedAddress);
    if (oldCoords != newCoords ||
        oldWidget.selectedAddress?['id'] != widget.selectedAddress?['id']) {
      _loadMarketplaceData(silent: true, reloadBanners: !_bannersLoaded);
    }
  }

  @override
  void dispose() {
    _ourServicesCtrl.dispose();
    _popularServicesCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic> _normalizeHomeServiceNode(Map<String, dynamic> raw) {
    return {
      ...raw,
      'id': raw['category_id']?.toString() ?? raw['id']?.toString() ?? '',
    };
  }

  Future<void> _loadMarketplaceData({
    bool silent = false,
    bool reloadBanners = true,
  }) async {
    if (!silent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final (lat, lng) =
          ApiClient.extractAddressCoordinates(widget.selectedAddress);
      final futures = <Future<dynamic>>[
        _api.getCatalogHomeSections(lat: lat, lng: lng),
        if (reloadBanners) _api.getCatalogBanners().catchError((_) => null),
      ];
      final results = await Future.wait(futures);

      if (!mounted) return;

      final sectionsRes =
          results[0] is Map ? Map<String, dynamic>.from(results[0] as Map) : {};
      final rawOur = (sectionsRes['our_services'] as List? ?? [])
          .whereType<Map>()
          .map((e) => _normalizeHomeServiceNode(Map<String, dynamic>.from(e)))
          .where((e) => (e['id']?.toString() ?? '').isNotEmpty)
          .toList();
      final rawPop = (sectionsRes['popular_services'] as List? ?? [])
          .whereType<Map>()
          .map((e) => _normalizeHomeServiceNode(Map<String, dynamic>.from(e)))
          .where((e) => (e['id']?.toString() ?? '').isNotEmpty)
          .toList();

      List<PromotionalBannerModel> parsedBanners = _banners;
      var parsedCfg = _carouselConfig;
      if (reloadBanners && results.length > 1) {
        final bannerRes = results[1];
        if (bannerRes is Map) {
          parsedBanners = <PromotionalBannerModel>[];
          final rawList = bannerRes['banners'];
          if (rawList is List) {
            for (final item in rawList) {
              if (item is Map) {
                parsedBanners.add(PromotionalBannerModel.fromJson(
                    Map<String, dynamic>.from(item)));
              }
            }
          }
          final rawCfg = bannerRes['carousel_config'];
          if (rawCfg is Map) {
            parsedCfg = BannerCarouselConfigModel.fromJson(
                Map<String, dynamic>.from(rawCfg));
          }
          _bannersLoaded = true;
        }
      }

      setState(() {
        _ourServices = rawOur;
        _popularServices = rawPop;
        _banners = parsedBanners;
        _carouselConfig = parsedCfg;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceAll('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  void _handleBannerTap(PromotionalBannerModel banner) {
    final destId = banner.destinationCategoryId;
    if (!banner.hasDestination || destId == null || destId.isEmpty) return;

    Map<String, dynamic>? matched;
    for (final item in [..._ourServices, ..._popularServices]) {
      if (item['id']?.toString() == destId) {
        matched = item;
        break;
      }
    }
    final target = matched ??
        <String, dynamic>{
          'id': destId,
          'name': banner.destinationCategoryName ?? '',
        };
    widget.onSelectCategory?.call(target);
  }

  void _scrollCarouselRight(ScrollController ctrl) {
    if (!ctrl.hasClients) return;
    final max = ctrl.position.maxScrollExtent;
    final target = (ctrl.offset + 320).clamp(0.0, max);
    ctrl.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOut,
    );
  }

  Widget _buildCategoryPhoto(
    Map<String, dynamic> cat, {
    required double height,
    BorderRadius borderRadius = const BorderRadius.vertical(
      top: Radius.circular(16),
    ),
  }) {
    final title = cat['name']?.toString() ?? 'Service';
    final url = CategoryVisuals.extractImageUrl(cat);
    final fallback = Container(
      height: height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFF4F5F7),
        borderRadius: borderRadius,
      ),
      child: Center(
        child: Icon(
          CategoryVisuals.iconForName(title),
          size: 40,
          color: const Color(0xFF9AA3AF),
        ),
      ),
    );

    if (url == null || !url.startsWith('http')) {
      return fallback;
    }

    return ClipRRect(
      borderRadius: borderRadius,
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: Image.network(
          url,
          height: height,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => fallback,
        ),
      ),
    );
  }

  Widget _buildServiceSection({
    required String title,
    required List<Map<String, dynamic>> items,
    required ScrollController scrollController,
    required Key scrollButtonKey,
    required bool isDesktop,
    required bool isTablet,
    required ValueChanged<Map<String, dynamic>> onTapItem,
    Widget? headerTrailing,
    String? subtitleBanner,
    String emptyMessage = 'No services configured for this section yet.',
  }) {
    final cardWidth = isDesktop ? 226.0 : (isTablet ? 192.0 : 162.0);
    final imageHeight = isDesktop ? 150.0 : (isTablet ? 128.0 : 108.0);
    final cardHeight = isDesktop ? 262.0 : (isTablet ? 236.0 : 214.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 6,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 21,
                letterSpacing: -0.3,
                color: AppTheme.textPrimary,
              ),
            ),
            if (headerTrailing != null) headerTrailing,
          ],
        ),
        if (subtitleBanner != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFFD54F)),
            ),
            child: Row(
              children: [
                const Icon(Icons.location_searching_rounded,
                    size: 16, color: Color(0xFF92400E)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    subtitleBanner,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF92400E),
                    ),
                  ),
                ),
                if (widget.onOpenLocationSelector != null)
                  TextButton(
                    onPressed: widget.onOpenLocationSelector,
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'Verify Address',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryGreenDark,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (items.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            decoration: BoxDecoration(
              color: AppTheme.surfaceWhite,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Text(
              emptyMessage,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 13.5,
              ),
            ),
          )
        else
          SizedBox(
            height: cardHeight,
            child: Stack(
              children: [
                ListView.separated(
                  controller: scrollController,
                  scrollDirection: Axis.horizontal,
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (context, index) {
                    final cat = items[index];
                    final name = cat['name']?.toString() ?? 'Service';
                    final options =
                        (cat['option_count'] as num?)?.toInt() ?? 0;

                    return SizedBox(
                      width: cardWidth,
                      height: cardHeight,
                      child: _HomeServiceCard(
                        name: name,
                        options: options,
                        imageHeight: imageHeight,
                        photo: _buildCategoryPhoto(
                          cat,
                          height: imageHeight,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(16),
                          ),
                        ),
                        onTap: () => onTapItem(cat),
                      ),
                    );
                  },
                ),
                if (isDesktop && items.length > 3)
                  Positioned(
                    right: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: Material(
                        color: AppTheme.surfaceWhite,
                        shape: const CircleBorder(),
                        elevation: 4,
                        child: InkWell(
                          key: scrollButtonKey,
                          onTap: () => _scrollCarouselRight(scrollController),
                          customBorder: const CircleBorder(),
                          child: const Padding(
                            padding: EdgeInsets.all(10),
                            child: Icon(
                              Icons.chevron_right_rounded,
                              color: AppTheme.primaryGreenDark,
                              size: 24,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading && _ourServices.isEmpty && _popularServices.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.primaryGreen),
      );
    }

    if (_error != null && _ourServices.isEmpty && _popularServices.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.wifi_off_rounded,
                  size: 48, color: AppTheme.primaryGreen),
              const SizedBox(height: 12),
              const Text(
                'Could not load marketplace',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppTheme.textSecondary, fontSize: 12),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
                onPressed: _loadMarketplaceData,
              ),
            ],
          ),
        ),
      );
    }

    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 1024;
    final isTablet = width >= 768 && width < 1024;
    final hPad = isDesktop ? 28.0 : (isTablet ? 20.0 : 14.0);

    return RefreshIndicator(
      color: AppTheme.primaryGreen,
      onRefresh: _loadMarketplaceData,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Column(
          children: [
            ResponsiveContainer(
              maxWidth: 1380,
              padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_banners.isNotEmpty) ...[
                    PromotionalBannerCarousel(
                      banners: _banners,
                      config: _carouselConfig,
                      onBannerTap: _handleBannerTap,
                    ),
                    const SizedBox(height: 22),
                  ],
                  _buildServiceSection(
                    title: 'Our Services',
                    items: _ourServices,
                    scrollController: _ourServicesCtrl,
                    scrollButtonKey: const Key('our_services_scroll_right'),
                    isDesktop: isDesktop,
                    isTablet: isTablet,
                    onTapItem: (cat) {
                      if (widget.onSelectCategory != null) {
                        widget.onSelectCategory!(cat);
                      } else {
                        widget.onNavigateToExplore();
                      }
                    },
                    emptyMessage: 'No Our Services configured yet.',
                  ),
                  const SizedBox(height: 28),
                  _buildServiceSection(
                    title: 'Popular Services',
                    items: _popularServices,
                    scrollController: _popularServicesCtrl,
                    scrollButtonKey:
                        const Key('popular_services_scroll_right'),
                    isDesktop: isDesktop,
                    isTablet: isTablet,
                    onTapItem: (cat) {
                      if (widget.onSelectPopularService != null) {
                        widget.onSelectPopularService!(cat);
                      } else if (widget.onSelectCategory != null) {
                        widget.onSelectCategory!(cat);
                      } else {
                        widget.onNavigateToExplore();
                      }
                    },
                    emptyMessage: 'No Popular Services configured yet.',
                  ),
                ],
              ),
            ),
            if (widget.footer != null) widget.footer!,
          ],
        ),
      ),
    );
  }
}

/// Clean, neutral Home service card: white surface, subtle border,
/// Main Service photo on top, name + option count below, subtle green accent.
class _HomeServiceCard extends StatefulWidget {
  final String name;
  final int options;
  final double imageHeight;
  final Widget photo;
  final VoidCallback onTap;

  const _HomeServiceCard({
    required this.name,
    required this.options,
    required this.imageHeight,
    required this.photo,
    required this.onTap,
  });

  @override
  State<_HomeServiceCard> createState() => _HomeServiceCardState();
}

class _HomeServiceCardState extends State<_HomeServiceCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final options = widget.options;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        transform: Matrix4.translationValues(0, _hovered ? -3 : 0, 0),
        decoration: BoxDecoration(
          color: AppTheme.surfaceWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: _hovered
                ? AppTheme.primaryGreen.withValues(alpha: 0.35)
                : AppTheme.borderSubtle,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF0F172A)
                  .withValues(alpha: _hovered ? 0.08 : 0.04),
              blurRadius: _hovered ? 14 : 8,
              offset: Offset(0, _hovered ? 6 : 3),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(height: widget.imageHeight, child: widget.photo),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            height: 1.25,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$options ${options == 1 ? 'option' : 'options'}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'View',
                              style: TextStyle(
                                color: AppTheme.primaryGreen,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            SizedBox(width: 4),
                            Icon(
                              Icons.arrow_forward_rounded,
                              size: 15,
                              color: AppTheme.primaryGreen,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

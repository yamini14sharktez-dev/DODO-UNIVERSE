import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/location/external_map_launcher.dart';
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
  String _popularSource = '';
  List<PromotionalBannerModel> _banners = [];
  BannerCarouselConfigModel _carouselConfig = const BannerCarouselConfigModel();
  bool _bannersLoaded = false;
  bool _isLoading = false;
  String? _error;

  @override
  Set<SyncTopic> get syncTopics => const {SyncTopic.home, SyncTopic.addresses};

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
        _popularSource = sectionsRes['popular_source']?.toString() ?? '';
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

  Widget? _buildPopularSourcePill() {
    String? label;
    IconData? icon;
    final place = formatCompactPlaceLabel(widget.selectedAddress);
    if (_popularSource == 'location_bookings') {
      label = place.isNotEmpty ? 'Popular near $place' : 'Popular near you';
      icon = Icons.location_on_outlined;
    } else if (_popularSource == 'platform_bookings') {
      label = 'Most booked';
      icon = Icons.trending_up_rounded;
    }
    if (label == null || icon == null) return null;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppTheme.textSecondary),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> get _serviceFilterItems {
    final seen = <String>{};
    final combined = <Map<String, dynamic>>[];
    for (final item in [..._ourServices, ..._popularServices]) {
      final id = item['id']?.toString() ?? '';
      final name = item['name']?.toString().trim() ?? '';
      if (id.isNotEmpty && name.isNotEmpty && seen.add(id)) {
        combined.add(item);
      }
    }
    return combined;
  }

  Widget _buildServiceFilterStrip(double hPad) {
    final items = _serviceFilterItems;
    if (items.isEmpty) return const SizedBox.shrink();

    Widget buildTab({
      required String label,
      required IconData icon,
      required bool selected,
      required VoidCallback onTap,
      Key? key,
    }) {
      return InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? AppTheme.black : Colors.transparent,
                width: 2.5,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? AppTheme.black : AppTheme.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? AppTheme.black : AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      key: const Key('home_service_filter_strip'),
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppTheme.surfaceWhite,
        border: Border(bottom: BorderSide(color: AppTheme.borderSubtle)),
      ),
      child: ResponsiveContainer(
        maxWidth: 1380,
        padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 2),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              buildTab(
                key: const Key('home_filter_all'),
                label: 'All',
                icon: Icons.grid_view_rounded,
                selected: true,
                onTap: () {},
              ),
              const SizedBox(width: 4),
              for (final cat in items) ...[
                buildTab(
                  key: Key('home_filter_${cat['id']}'),
                  label: cat['name']?.toString() ?? 'Service',
                  icon: CategoryVisuals.iconForName(
                    cat['name']?.toString() ?? 'Service',
                  ),
                  selected: false,
                  onTap: () {
                    if (widget.onSelectCategory != null) {
                      widget.onSelectCategory!(cat);
                    } else {
                      widget.onNavigateToExplore();
                    }
                  },
                ),
                const SizedBox(width: 4),
              ],
            ],
          ),
        ),
      ),
    );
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

  Widget _buildHowItWorksSection({required bool isDesktop}) {
    const steps = [
      (
        num: '01',
        title: 'Choose Service',
        desc: 'Browse materials & services',
        icon: Icons.search_rounded,
        color: AppTheme.infoBlue,
        bg: AppTheme.infoBg,
      ),
      (
        num: '02',
        title: 'Pick Vendor',
        desc: 'Compare nearby verified vendors',
        icon: Icons.storefront_outlined,
        color: AppTheme.tealAccent,
        bg: AppTheme.tealBg,
      ),
      (
        num: '03',
        title: 'Place Order',
        desc: 'Review pricing & confirm',
        icon: Icons.verified_outlined,
        color: AppTheme.purpleAccent,
        bg: AppTheme.purpleBg,
      ),
      (
        num: '04',
        title: 'Track & Complete',
        desc: 'Follow live order updates',
        icon: Icons.check_circle_outline_rounded,
        color: AppTheme.successGreen,
        bg: AppTheme.successBg,
      ),
    ];

    Widget buildStepTile(
        ({
          String num,
          String title,
          String desc,
          IconData icon,
          Color color,
          Color bg,
        }) step) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            step.num,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: step.color,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: step.bg,
              shape: BoxShape.circle,
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Icon(step.icon, size: 22, color: step.color),
          ),
          const SizedBox(height: 10),
          Text(
            step.title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            step.desc,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              height: 1.35,
              color: AppTheme.textSecondary,
            ),
          ),
        ],
      );
    }

    return Container(
      key: const Key('home_how_it_works_section'),
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 28 : 18,
        vertical: isDesktop ? 24 : 20,
      ),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        children: [
          const Text(
            'How DODO Universe Works',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.0,
              wordSpacing: 1.8,
              color: AppTheme.textPrimary,
            ),
          ),
          SizedBox(height: isDesktop ? 22 : 18),
          if (isDesktop)
            Stack(
              alignment: Alignment.topCenter,
              children: [
                // Subtle connecting line across the 4 icon circles
                const Positioned(
                  top: 52,
                  left: 90,
                  right: 90,
                  child: Divider(
                    height: 1,
                    thickness: 1.5,
                    color: AppTheme.borderSubtle,
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (int i = 0; i < steps.length; i++) ...[
                      if (i > 0) const SizedBox(width: 20),
                      Expanded(child: buildStepTile(steps[i])),
                    ],
                  ],
                ),
              ],
            )
          else
            Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: buildStepTile(steps[0])),
                    const SizedBox(width: 16),
                    Expanded(child: buildStepTile(steps[1])),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: buildStepTile(steps[2])),
                    const SizedBox(width: 16),
                    Expanded(child: buildStepTile(steps[3])),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }

  void _openAllServicesGrid({
    required String title,
    required List<Map<String, dynamic>> items,
    required ValueChanged<Map<String, dynamic>> onTapItem,
    Widget? badge,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _AllServicesGridScreen(
          title: title,
          items: items,
          badge: badge,
          onTapItem: onTapItem,
        ),
      ),
    );
  }

  Widget _buildServiceSection({
    required String title,
    required List<Map<String, dynamic>> items,
    required ScrollController scrollController,
    required Key scrollButtonKey,
    Key? seeAllButtonKey,
    required bool isDesktop,
    required bool isTablet,
    required ValueChanged<Map<String, dynamic>> onTapItem,
    Widget? headerTrailing,
    String? subtitleBanner,
    String emptyMessage = 'No services configured for this section yet.',
  }) {
    final isCompactMobile = !isDesktop && !isTablet;
    final cardGap = isCompactMobile ? 8.0 : 14.0;
    final screenW = MediaQuery.sizeOf(context).width;
    final cardWidth = isDesktop
        ? 226.0
        : (isTablet
            ? 192.0
            : ((screenW - 28.0 - (cardGap * 3)) / 3.25).clamp(92.0, 128.0));
    final imageHeight = isDesktop ? 150.0 : (isTablet ? 128.0 : 74.0);
    final cardHeight = isDesktop ? 262.0 : (isTablet ? 236.0 : 162.0);
    final showSeeAll = items.length > (isDesktop ? 4 : 3);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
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
            ),
            if (showSeeAll)
              TextButton(
                key: seeAllButtonKey,
                onPressed: () => _openAllServicesGrid(
                  title: title,
                  items: items,
                  badge: headerTrailing,
                  onTapItem: onTapItem,
                ),
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.textPrimary,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'See all',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    SizedBox(width: 3),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 15,
                      color: AppTheme.textSecondary,
                    ),
                  ],
                ),
              ),
          ],
        ),
        if (subtitleBanner != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.warningBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.warningBorder),
            ),
            child: Row(
              children: [
                const Icon(Icons.location_searching_rounded,
                    size: 16, color: AppTheme.warningAmber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    subtitleBanner,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.warningAmber,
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
                  separatorBuilder: (_, __) => SizedBox(width: cardGap),
                  itemBuilder: (context, index) {
                    final cat = items[index];
                    final name = cat['name']?.toString() ?? 'Service';
                    final options = (cat['option_count'] as num?)?.toInt() ?? 0;

                    final bookingCount =
                        (cat['booking_count'] as num?)?.toInt() ?? 0;

                    return SizedBox(
                      width: cardWidth,
                      height: cardHeight,
                      child: _HomeServiceCard(
                        name: name,
                        options: options,
                        bookingCount: bookingCount,
                        imageHeight: imageHeight,
                        isCompact: isCompactMobile,
                        photo: _buildHomeCategoryPhoto(
                          cat,
                          height: imageHeight,
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(isCompactMobile ? 12 : 16),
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
            _buildServiceFilterStrip(hPad),
            ResponsiveContainer(
              maxWidth: 1380,
              padding: EdgeInsets.fromLTRB(hPad, 16, hPad, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildServiceSection(
                    title: 'Our Services',
                    items: _ourServices,
                    scrollController: _ourServicesCtrl,
                    scrollButtonKey: const Key('our_services_scroll_right'),
                    seeAllButtonKey: const Key('see_all_our_services'),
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
                    headerTrailing: _buildPopularSourcePill(),
                    items: _popularServices,
                    scrollController: _popularServicesCtrl,
                    scrollButtonKey: const Key('popular_services_scroll_right'),
                    seeAllButtonKey: const Key('see_all_popular_services'),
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
                  if (_banners.isNotEmpty) ...[
                    const SizedBox(height: 28),
                    PromotionalBannerCarousel(
                      banners: _banners,
                      config: _carouselConfig,
                      onBannerTap: _handleBannerTap,
                    ),
                  ],
                  const SizedBox(height: 32),
                  _buildHowItWorksSection(isDesktop: isDesktop),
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

Widget _buildHomeCategoryPhoto(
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
      color: AppTheme.white,
      borderRadius: borderRadius,
      border: const Border(bottom: BorderSide(color: AppTheme.borderSubtle)),
    ),
    child: Center(
      child: Icon(
        CategoryVisuals.iconForName(title),
        size: 40,
        color: AppTheme.black,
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

class _AllServicesGridScreen extends StatelessWidget {
  final String title;
  final List<Map<String, dynamic>> items;
  final Widget? badge;
  final ValueChanged<Map<String, dynamic>> onTapItem;

  const _AllServicesGridScreen({
    required this.title,
    required this.items,
    this.badge,
    required this.onTapItem,
  });

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 1024;
    final isTablet = width >= 600 && width < 1024;
    final cols = isDesktop ? 5 : (isTablet ? 4 : 3);
    final gap = isDesktop ? 16.0 : (isTablet ? 14.0 : 8.0);
    final isCompact = !isDesktop && !isTablet;
    final imageHeight = isDesktop ? 150.0 : (isTablet ? 128.0 : 74.0);
    final cardExtent = isDesktop ? 262.0 : (isTablet ? 236.0 : 162.0);

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppTheme.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppTheme.textPrimary,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: AppTheme.borderSubtle),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 10),
              badge!,
            ],
          ],
        ),
      ),
      body: ResponsiveContainer(
        maxWidth: 1280,
        padding: EdgeInsets.all(isDesktop ? 24 : (isTablet ? 18 : 14)),
        child: GridView.builder(
          itemCount: items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: gap,
            mainAxisSpacing: gap,
            mainAxisExtent: cardExtent,
          ),
          itemBuilder: (_, index) {
            final cat = items[index];
            final name = cat['name']?.toString() ?? 'Service';
            final options = (cat['option_count'] as num?)?.toInt() ?? 0;
            final bookingCount = (cat['booking_count'] as num?)?.toInt() ?? 0;

            return _HomeServiceCard(
              name: name,
              options: options,
              bookingCount: bookingCount,
              imageHeight: imageHeight,
              isCompact: isCompact,
              photo: _buildHomeCategoryPhoto(
                cat,
                height: imageHeight,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(isCompact ? 12 : 16),
                ),
              ),
              onTap: () => onTapItem(cat),
            );
          },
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
  final int bookingCount;
  final double imageHeight;
  final bool isCompact;
  final Widget photo;
  final VoidCallback onTap;

  const _HomeServiceCard({
    required this.name,
    required this.options,
    this.bookingCount = 0,
    required this.imageHeight,
    this.isCompact = false,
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
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(widget.isCompact ? 12 : 16),
          border: Border.all(
            color: _hovered ? AppTheme.borderFocused : AppTheme.borderSubtle,
            width: _hovered ? 1.5 : 1.0,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(widget.isCompact ? 12 : 16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(height: widget.imageHeight, child: widget.photo),
                Expanded(
                  child: Padding(
                    padding: widget.isCompact
                        ? const EdgeInsets.fromLTRB(9, 8, 9, 8)
                        : const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: widget.isCompact ? 12.5 : 15,
                            height: 1.25,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        SizedBox(height: widget.isCompact ? 2 : 3),
                        Text(
                          widget.bookingCount > 0
                              ? '$options ${options == 1 ? 'option' : 'options'} • ${widget.bookingCount} booked'
                              : '$options ${options == 1 ? 'option' : 'options'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: widget.isCompact ? 11 : 12.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'View',
                              style: TextStyle(
                                color: AppTheme.textSecondary,
                                fontWeight: FontWeight.w700,
                                fontSize: widget.isCompact ? 11 : 13,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.arrow_forward_rounded,
                              size: widget.isCompact ? 13 : 15,
                              color: AppTheme.textSecondary,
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

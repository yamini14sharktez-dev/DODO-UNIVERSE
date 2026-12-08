import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/category_visuals.dart';
import 'dynamic_form_screen.dart';
import 'vendor_listings_screen.dart';
import 'vendor_orders_screen.dart';

class ServiceSelectionScreen extends StatefulWidget {
  final Map<String, dynamic> globalRegistration;
  final VoidCallback onStatusChanged;
  final bool isEmbedded;
  final ApiClient? apiClient;

  const ServiceSelectionScreen({
    super.key,
    required this.globalRegistration,
    required this.onStatusChanged,
    this.isEmbedded = false,
    this.apiClient,
  });

  @override
  State<ServiceSelectionScreen> createState() => _ServiceSelectionScreenState();
}

class _ServiceSelectionScreenState extends State<ServiceSelectionScreen>
    with AutoRefreshMixin<ServiceSelectionScreen> {
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  List<dynamic> _availableServices = [];
  Map<String, dynamic> _applicationsByService = {};
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  bool _isFetching = false;
  String? _error;

  @override
  Set<SyncTopic> get syncTopics => const {SyncTopic.vendorServices};

  @override
  Future<void> onAutoRefresh({required bool silent}) => _loadData(silent: true);

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData({bool silent = false}) async {
    if (_isFetching) return;
    _isFetching = true;
    final shouldSilent = silent || _hasLoadedOnce;
    if (!shouldSilent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final results = await Future.wait([
        _api.getAvailableMainServices(),
        _api.listServiceApplications(),
      ]);

      if (mounted) {
        final services = results[0] is List ? results[0] as List : [];
        final apps = results[1] is List ? results[1] as List : [];

        final appMap = <String, dynamic>{};
        for (final a in apps) {
          if (a is Map && a['category_id'] != null) {
            appMap[a['category_id'].toString()] = a;
          }
        }

        setState(() {
          _availableServices = services;
          _applicationsByService = appMap;
          _hasLoadedOnce = true;
          _isLoading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && !shouldSilent) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    } finally {
      _isFetching = false;
    }
  }

  void _openApplicationForm(Map<String, dynamic> service) {
    final serviceId = service['id']?.toString() ?? '';
    final existingApp = _applicationsByService[serviceId];
    final status = existingApp?['status']?.toString();

    if (status == 'approved') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => VendorListingsScreen(
            service: service,
            application: existingApp,
            apiClient: widget.apiClient,
          ),
        ),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DynamicFormScreen(
          service: service,
          existingApplication: existingApp,
          onSubmitted: () {
            _loadData(silent: true);
            DataSyncService.instance.invalidate(const [
              SyncTopic.vendorServices,
              SyncTopic.vendorOverview,
            ]);
          },
          apiClient: widget.apiClient,
        ),
      ),
    );
  }

  String _resolveVendorDisplayName() {
    final business =
        widget.globalRegistration['business_name']?.toString().trim() ?? '';
    if (business.isNotEmpty) return business;
    final legal =
        widget.globalRegistration['legal_name']?.toString().trim() ?? '';
    if (legal.isNotEmpty) return legal;
    return 'Verified Vendor';
  }

  @override
  Widget build(BuildContext context) {
    final vendorName = _resolveVendorDisplayName();
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobileViewport = screenWidth < 600;

    final bodyContent = Container(
      color: AppTheme.surfaceWhite,
      child: SingleChildScrollView(
        child: ResponsiveContainer(
          maxWidth: 1160,
          padding: EdgeInsets.symmetric(
            horizontal: isMobileViewport ? 12 : 20,
            vertical: isMobileViewport ? 12 : 18,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Compact Global Vendor Approved Banner
              _buildApprovalBanner(vendorName,
                  isCompactViewport: isMobileViewport),
              SizedBox(height: isMobileViewport ? 14 : 18),

              Text(
                'Select Main Services to Offer:',
                style: TextStyle(
                  fontSize: isMobileViewport ? 14.5 : 16,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
              SizedBox(height: isMobileViewport ? 10 : 14),

              if (_isLoading)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: CircularProgressIndicator(
                      color: AppTheme.primaryGreen,
                    ),
                  ),
                )
              else if (_error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Error: $_error',
                      style: const TextStyle(color: AppTheme.errorRed),
                    ),
                  ),
                )
              else if (_availableServices.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'No active Main Services currently configured by the platform.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  ),
                )
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    if (isMobileViewport) {
                      return ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: _availableServices.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (ctx, i) {
                          final raw = _availableServices[i];
                          final serviceMap = raw is Map<String, dynamic>
                              ? raw
                              : Map<String, dynamic>.from(raw as Map);
                          return _buildCompactMobileServiceCard(serviceMap);
                        },
                      );
                    }

                    final availableWidth = constraints.maxWidth;
                    final crossAxisCount =
                        screenWidth >= 1024 && availableWidth >= 920
                            ? 4
                            : (availableWidth >= 780 ? 3 : 2);
                    const spacing = 14.0;
                    final imageHeight = crossAxisCount >= 4 ? 118.0 : 116.0;
                    const contentHeight = 114.0;

                    return GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: crossAxisCount,
                        mainAxisExtent: imageHeight + contentHeight,
                        crossAxisSpacing: spacing,
                        mainAxisSpacing: spacing,
                      ),
                      itemCount: _availableServices.length,
                      itemBuilder: (ctx, i) {
                        final raw = _availableServices[i];
                        final serviceMap = raw is Map<String, dynamic>
                            ? raw
                            : Map<String, dynamic>.from(raw as Map);
                        return _buildServiceCard(
                          serviceMap,
                          imageHeight: imageHeight,
                        );
                      },
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );

    if (widget.isEmbedded) {
      return bodyContent;
    }

    return Scaffold(
      backgroundColor: AppTheme.surfaceWhite,
      appBar: AppBar(
        backgroundColor: AppTheme.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: AppTheme.borderSubtle),
        ),
        title: const Text(
          'Stage 2: Main Services',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 16,
            color: AppTheme.textPrimary,
          ),
        ),
        actions: [
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGreen,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              elevation: 0,
            ),
            icon: const Icon(Icons.receipt_long, size: 16),
            label: const Text(
              'Orders Received',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const VendorOrdersScreen(),
                ),
              );
            },
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.primaryGreenDark,
            ),
            icon: const Icon(Icons.inventory_2_outlined, size: 18),
            label: const Text(
              'My Products & Services',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => VendorListingsScreen(
                    apiClient: widget.apiClient,
                  ),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh, color: AppTheme.textPrimary),
            onPressed: _loadData,
          ),
        ],
      ),
      body: bodyContent,
    );
  }

  Widget _buildApprovalBanner(
    String vendorName, {
    bool isCompactViewport = false,
  }) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: isCompactViewport ? 12 : 16,
        vertical: isCompactViewport ? 9 : 11,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFF1FBF6),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: AppTheme.primaryGreen.withValues(alpha: 0.28),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 460;
          final badge = Container(
            padding: EdgeInsets.symmetric(
              horizontal: isCompactViewport ? 8 : 10,
              vertical: isCompactViewport ? 3 : 4,
            ),
            decoration: BoxDecoration(
              color: AppTheme.primaryGreenLight,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: AppTheme.primaryGreen.withValues(alpha: 0.35),
              ),
            ),
            child: Text(
              'Global Vendor Approved',
              style: TextStyle(
                fontSize: isCompactViewport ? 10.5 : 11.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.primaryGreenDark,
              ),
            ),
          );

          final nameWidget = Text(
            vendorName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: isCompactViewport ? 13.5 : 14.5,
              color: AppTheme.textPrimary,
            ),
          );

          if (isCompact) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const Icon(
                  Icons.verified_rounded,
                  color: AppTheme.primaryGreen,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      nameWidget,
                      const SizedBox(height: 4),
                      badge,
                    ],
                  ),
                ),
              ],
            );
          }

          return Row(
            children: [
              const Icon(
                Icons.verified_rounded,
                color: AppTheme.primaryGreen,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(child: nameWidget),
              const SizedBox(width: 12),
              badge,
            ],
          );
        },
      ),
    );
  }

  Widget _buildCompactMobileServiceCard(Map<String, dynamic> service) {
    final serviceId = service['id']?.toString() ?? '';
    final serviceName = service['name']?.toString().trim().isNotEmpty == true
        ? service['name'].toString().trim()
        : 'Service';
    final app = _applicationsByService[serviceId];
    final status = app?['status']?.toString() ?? 'not_applied';
    final isQualified = status == 'approved';

    return Container(
      constraints: const BoxConstraints(minHeight: 88),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isQualified ? AppTheme.primaryGreen : AppTheme.borderSubtle,
          width: isQualified ? 1.5 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.025),
            blurRadius: 6,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _buildServiceThumbnail(
            service: service,
            serviceName: serviceName,
            size: 66,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  serviceName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 5),
                _buildStatusBadge(status, compact: true),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _buildActionButton(
            status,
            () => _openApplicationForm(service),
            compact: true,
          ),
        ],
      ),
    );
  }

  Widget _buildServiceThumbnail({
    required Map<String, dynamic> service,
    required String serviceName,
    required double size,
  }) {
    final url = CategoryVisuals.extractImageUrl(service);
    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppTheme.surfaceMuted,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Center(
        child: Icon(
          CategoryVisuals.iconForName(serviceName),
          color: const Color(0xFF7A869A),
          size: 26,
        ),
      ),
    );

    if (url == null || !url.startsWith('http')) {
      return placeholder;
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: size,
        height: size,
        child: ColoredBox(
          color: AppTheme.surfaceMuted,
          child: Image.network(
            url,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => placeholder,
            loadingBuilder: (context, child, loadingProgress) {
              if (loadingProgress == null) return child;
              return placeholder;
            },
          ),
        ),
      ),
    );
  }

  Widget _buildServiceCard(
    Map<String, dynamic> service, {
    required double imageHeight,
  }) {
    final serviceId = service['id']?.toString() ?? '';
    final serviceName = service['name']?.toString().trim().isNotEmpty == true
        ? service['name'].toString().trim()
        : 'Service';
    final app = _applicationsByService[serviceId];
    final status = app?['status']?.toString() ?? 'not_applied';
    final isQualified = status == 'approved';

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isQualified ? AppTheme.primaryGreen : AppTheme.borderSubtle,
          width: isQualified ? 1.5 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.025),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Proportional Service Image at the top
          _buildServiceHeroImage(
            service: service,
            serviceName: serviceName,
            height: imageHeight,
          ),

          // 2–4. Compact Service Name, Status Badge, and Action Button
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        serviceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 5),
                      _buildStatusBadge(status, compact: true),
                    ],
                  ),
                  _buildActionButton(
                    status,
                    () => _openApplicationForm(service),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildServiceHeroImage({
    required Map<String, dynamic> service,
    required String serviceName,
    required double height,
  }) {
    final url = CategoryVisuals.extractImageUrl(service);
    final placeholder = Container(
      height: height,
      width: double.infinity,
      color: AppTheme.surfaceMuted,
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: AppTheme.surfaceWhite,
            shape: BoxShape.circle,
            border: Border.all(color: AppTheme.borderSubtle),
          ),
          child: Icon(
            CategoryVisuals.iconForName(serviceName),
            color: const Color(0xFF7A869A),
            size: 26,
          ),
        ),
      ),
    );

    if (url == null || !url.startsWith('http')) {
      return placeholder;
    }

    return SizedBox(
      height: height,
      width: double.infinity,
      child: ColoredBox(
        color: AppTheme.surfaceMuted,
        child: Image.network(
          url,
          height: height,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => placeholder,
          loadingBuilder: (context, child, loadingProgress) {
            if (loadingProgress == null) return child;
            return placeholder;
          },
        ),
      ),
    );
  }

  Widget _buildActionButton(
    String status,
    VoidCallback onPressed, {
    bool compact = false,
  }) {
    final minHeight = compact ? 34.0 : 36.0;
    final horizontalPad = compact ? 11.0 : 10.0;
    final textStyle = TextStyle(
      fontSize: compact ? 12 : 12.2,
      fontWeight: FontWeight.w700,
    );

    Widget wrap(Widget button) {
      if (compact) {
        return ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 78, maxWidth: 112),
          child: button,
        );
      }
      return SizedBox(width: double.infinity, height: minHeight, child: button);
    }

    if (status == 'approved') {
      return wrap(
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryGreen,
            foregroundColor: Colors.white,
            elevation: 0,
            minimumSize: Size(0, minHeight),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding:
                EdgeInsets.symmetric(horizontal: horizontalPad, vertical: 0),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          onPressed: onPressed,
          child: Text(
            compact ? 'Manage' : 'Manage Products & Pricing',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textStyle,
          ),
        ),
      );
    }

    if (status == 'not_applied' || status == 'draft') {
      final label = status == 'draft'
          ? (compact ? 'Continue' : 'Continue Application')
          : 'Apply Now';
      return wrap(
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            backgroundColor: const Color(0xFFF1FBF6),
            foregroundColor: AppTheme.primaryGreenDark,
            side: const BorderSide(color: AppTheme.primaryGreen),
            minimumSize: Size(0, minHeight),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding:
                EdgeInsets.symmetric(horizontal: horizontalPad, vertical: 0),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          onPressed: onPressed,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textStyle,
          ),
        ),
      );
    }

    return wrap(
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          backgroundColor: AppTheme.surfaceWhite,
          foregroundColor: AppTheme.textPrimary,
          side: const BorderSide(color: AppTheme.borderSubtle),
          minimumSize: Size(0, minHeight),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: EdgeInsets.symmetric(horizontal: horizontalPad, vertical: 0),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
        onPressed: onPressed,
        child: Text(
          compact ? 'View' : 'View Application',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textStyle,
        ),
      ),
    );
  }

  Widget _buildStatusBadge(String status, {bool compact = false}) {
    Color bg;
    Color border;
    Color fg;
    String label;

    switch (status) {
      case 'draft':
        bg = const Color(0xFFEFF6FF);
        border = const Color(0xFFBFDBFE);
        fg = const Color(0xFF1D4ED8);
        label = 'Draft Incomplete';
        break;
      case 'approved':
        bg = AppTheme.primaryGreenLight;
        border = AppTheme.primaryGreen.withValues(alpha: 0.35);
        fg = AppTheme.primaryGreenDark;
        label = 'Qualified';
        break;
      case 'pending':
        bg = const Color(0xFFFFFBEB);
        border = const Color(0xFFFCD34D);
        fg = const Color(0xFF92400E);
        label = 'Pending';
        break;
      case 'under_review':
        bg = const Color(0xFFFFFBEB);
        border = const Color(0xFFFCD34D);
        fg = const Color(0xFF92400E);
        label = 'Under Review';
        break;
      case 'info_requested':
        bg = const Color(0xFFFFF7ED);
        border = const Color(0xFFFDBA74);
        fg = const Color(0xFF9A3412);
        label = 'Info Requested';
        break;
      case 'rejected':
        bg = const Color(0xFFFEF2F2);
        border = const Color(0xFFFCA5A5);
        fg = const Color(0xFFB91C1C);
        label = 'Rejected';
        break;
      case 'not_applied':
      default:
        bg = AppTheme.surfaceMuted;
        border = AppTheme.borderSubtle;
        fg = AppTheme.textSecondary;
        label = 'Not Applied';
        break;
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 2.5 : 4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: fg,
          fontWeight: FontWeight.w700,
          fontSize: compact ? 10.5 : 11.5,
        ),
      ),
    );
  }
}

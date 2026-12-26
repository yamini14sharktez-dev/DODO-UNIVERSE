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
import 'widgets/suggest_category_dialog.dart';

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

    if (status == 'pending' || status == 'under_review') {
      _showPendingApplicationStatusDialog(
        serviceName: service['name']?.toString().trim().isNotEmpty == true
            ? service['name'].toString().trim()
            : 'Service',
        application: existingApp!,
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

  void _showPendingApplicationStatusDialog({
    required String serviceName,
    required Map<String, dynamic> application,
  }) {
    final status = application['status']?.toString() ?? 'pending';
    final submittedAtRaw =
        (application['updated_at'] ?? application['created_at'] ?? '')
            .toString()
            .trim();
    final submittedAt = _formatStatusDate(submittedAtRaw);
    final submittedData = application['submitted_data'] is Map
        ? Map<String, dynamic>.from(application['submitted_data'] as Map)
        : const <String, dynamic>{};
    final selectedSubs = submittedData['selected_subcategories'] is List
        ? (submittedData['selected_subcategories'] as List).length
        : 0;

    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: AppTheme.surfaceWhite,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: status == 'under_review'
                            ? AppTheme.infoBg
                            : AppTheme.warningBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.hourglass_top_rounded,
                        size: 20,
                        color: status == 'under_review'
                            ? AppTheme.infoBlue
                            : AppTheme.warningAmber,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            serviceName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          _buildStatusBadge(status, compact: true),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  status == 'under_review'
                      ? 'Your application for $serviceName is currently being reviewed by our team. You will be notified as soon as it is approved.'
                      : 'Your application for $serviceName has been submitted and is waiting for Admin approval. You will be notified once it is approved.',
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    color: AppTheme.textSecondary,
                  ),
                ),
                if (submittedAt.isNotEmpty || selectedSubs > 0) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceMuted,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (submittedAt.isNotEmpty)
                          Row(
                            children: [
                              const Icon(Icons.schedule_rounded,
                                  size: 14, color: AppTheme.textSecondary),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Submitted on $submittedAt',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: AppTheme.textPrimary,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        if (submittedAt.isNotEmpty && selectedSubs > 0)
                          const SizedBox(height: 6),
                        if (selectedSubs > 0)
                          Row(
                            children: [
                              const Icon(Icons.category_outlined,
                                  size: 14, color: AppTheme.textSecondary),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '$selectedSubs ${selectedSubs == 1 ? 'subcategory' : 'subcategories'} requested',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: AppTheme.textPrimary,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.black,
                      foregroundColor: AppTheme.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text(
                      'Got It',
                      style: TextStyle(fontWeight: FontWeight.w700),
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

  static String _formatStatusDate(String raw) {
    if (raw.isEmpty) return '';
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return '';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final h12 = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final min = dt.minute.toString().padLeft(2, '0');
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}, $h12:$min $period';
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

  List<Map<String, dynamic>> _approvedServicesList() {
    final approved = <Map<String, dynamic>>[];
    for (final raw in _availableServices) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final id = map['id']?.toString() ?? '';
      if (_applicationsByService[id]?['status']?.toString() == 'approved') {
        approved.add(map);
      }
    }
    return approved;
  }

  Future<void> _openCategoryRequests() async {
    final approved = _approvedServicesList();
    if (approved.isEmpty) return;
    await showCategoryProposalsDialog(
      context: context,
      apiClient: _api,
      approvedMainServices: approved,
    );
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

              Builder(
                builder: (context) {
                  final approvedCount = _approvedServicesList().length;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Text(
                        'Choose Categories You Want to Sell In',
                        style: TextStyle(
                          fontSize: isMobileViewport ? 14.5 : 16,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      if (approvedCount > 0)
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.infoBlue,
                            side: const BorderSide(color: AppTheme.infoBorder),
                            backgroundColor: AppTheme.infoBg,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(
                            Icons.lightbulb_outline_rounded,
                            size: 15,
                          ),
                          label: const Text(
                            'Request Subcategory',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: _openCategoryRequests,
                        ),
                    ],
                  );
                },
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
                      'No active business categories are available right now.',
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
          'Business Categories',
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
        color: AppTheme.successBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.successBorder),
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
              color: AppTheme.successGreen,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              'Verified Seller',
              style: TextStyle(
                fontSize: isCompactViewport ? 10.5 : 11.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.white,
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
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isQualified ? AppTheme.successBorder : AppTheme.borderSubtle,
          width: isQualified ? 1.5 : 1.0,
        ),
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
          color: AppTheme.black,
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
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isQualified ? AppTheme.successBorder : AppTheme.borderSubtle,
          width: isQualified ? 1.5 : 1.0,
        ),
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
            color: AppTheme.black,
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
            compact ? 'Manage' : 'Manage Items',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textStyle,
          ),
        ),
      );
    }

    if (status == 'not_applied' || status == 'draft') {
      final label = status == 'draft' ? 'Continue' : 'Apply';
      return wrap(
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            backgroundColor: AppTheme.white,
            foregroundColor: AppTheme.black,
            side: const BorderSide(color: AppTheme.black, width: 1.5),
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
          compact ? 'View' : 'View Status',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textStyle,
        ),
      ),
    );
  }

  Widget _buildStatusBadge(String status, {bool compact = false}) {
    Color bg;
    Color fg;
    Color borderCol;
    String label;

    switch (status) {
      case 'draft':
        bg = AppTheme.purpleBg;
        fg = AppTheme.purpleAccent;
        borderCol = AppTheme.borderSubtle;
        label = 'Draft';
        break;
      case 'approved':
        bg = AppTheme.successBg;
        fg = AppTheme.successGreen;
        borderCol = AppTheme.successBorder;
        label = 'Approved';
        break;
      case 'pending':
        bg = AppTheme.warningBg;
        fg = AppTheme.warningAmber;
        borderCol = AppTheme.warningBorder;
        label = 'Waiting Approval';
        break;
      case 'under_review':
        bg = AppTheme.infoBg;
        fg = AppTheme.infoBlue;
        borderCol = AppTheme.infoBorder;
        label = 'Under Review';
        break;
      case 'info_requested':
        bg = AppTheme.warningBg;
        fg = AppTheme.warningAmber;
        borderCol = AppTheme.warningBorder;
        label = 'Details Needed';
        break;
      case 'rejected':
        bg = AppTheme.errorBg;
        fg = AppTheme.errorRed;
        borderCol = AppTheme.errorBorder;
        label = 'Rejected';
        break;
      case 'not_applied':
      default:
        bg = AppTheme.surfaceMuted;
        fg = AppTheme.textSecondary;
        borderCol = AppTheme.borderSubtle;
        label = 'Not Joined';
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
        border: Border.all(color: borderCol, width: 1.0),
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

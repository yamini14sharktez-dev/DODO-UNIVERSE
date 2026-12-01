import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/theme/app_theme.dart';
import '../catalog/product_order_sheet.dart';
import '../catalog/service_booking_sheet.dart';

/// MarketplaceHomeScreen: The primary discovery and catalog landing screen for DODO Universe.
/// Displays dynamic sector categories, direct products, services, trust badges, and how-it-works workflow.
class MarketplaceHomeScreen extends StatefulWidget {
  final ValueChanged<Map<String, dynamic>>? onSelectCategory;
  final VoidCallback onNavigateToExplore;
  final VoidCallback onOrderPlaced;

  const MarketplaceHomeScreen({
    super.key,
    this.onSelectCategory,
    required this.onNavigateToExplore,
    required this.onOrderPlaced,
  });

  @override
  State<MarketplaceHomeScreen> createState() => _MarketplaceHomeScreenState();
}

class _MarketplaceHomeScreenState extends State<MarketplaceHomeScreen> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  static final List<Map<String, dynamic>> defaultSectors = [
    {
      'id': 'cat-materials',
      'name': 'Building Materials',
      'description': 'Cement, Sand, Aggregates, Bricks & Steel',
    },
    {
      'id': 'cat-construction',
      'name': 'Construction & Civil Works',
      'description': 'Masonry, Foundation, RCC Casting & Site Work',
    },
    {
      'id': 'cat-trade',
      'name': 'Trade & Maintenance',
      'description': 'Plumbing, Electrical, Carpentry & Painting',
    },
    {
      'id': 'cat-logistics',
      'name': 'Logistics & Transportation',
      'description': 'Tippers, Flatbed Trucks & Material Moving',
    },
    {
      'id': 'cat-rentals',
      'name': 'Equipment Rentals',
      'description': 'Concrete Mixers, Vibrators, Scaffolding',
    },
  ];

  List<dynamic> _categories = List.from(defaultSectors);
  List<dynamic> _listings = [];
  bool _isLoading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadMarketplaceData();
  }

  Future<void> _loadMarketplaceData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final results = await Future.wait([
        _api.getCatalogCategories(),
        _api.getCatalogListings(),
      ]);

      if (!mounted) return;

      final cats = results[0] is List ? results[0] as List : [];
      final list = (results[1] is Map && results[1]['items'] is List)
          ? results[1]['items'] as List
          : (results[1] is List ? results[1] as List : []);

      setState(() {
        if (cats.isNotEmpty) {
          _categories = cats;
        }
        _listings = list;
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

  void _openOrderSheet(Map<String, dynamic> listing) {
    final type = listing['listing_type']?.toString().toLowerCase() ?? 'service';
    final isService = type.contains('service') || type == 'bookable_service';
    final isWide = MediaQuery.sizeOf(context).width >= 700;

    final sheetContent = isService
        ? ServiceBookingSheet(
            listing: listing,
            onBooked: () {
              Navigator.pop(context);
              widget.onOrderPlaced();
            },
          )
        : ProductOrderSheet(
            listing: listing,
            onOrderPlaced: () {
              Navigator.pop(context);
              widget.onOrderPlaced();
            },
          );

    if (isWide) {
      showDialog(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: Colors.transparent,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Material(
                color: Colors.white,
                child: sheetContent,
              ),
            ),
          ),
        ),
      );
    } else {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => sheetContent,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading && _categories.isEmpty) {
      return const Center(
          child: CircularProgressIndicator(color: AppTheme.primaryGreen));
    }

    if (_error != null && _categories.isEmpty && _listings.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.wifi_off_rounded,
                  size: 48, color: Colors.orange),
              const SizedBox(height: 12),
              const Text('Could not load marketplace',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.grey, fontSize: 12)),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryGreen),
                icon: const Icon(Icons.refresh, color: Colors.white),
                label:
                    const Text('Retry', style: TextStyle(color: Colors.white)),
                onPressed: _loadMarketplaceData,
              ),
            ],
          ),
        ),
      );
    }

    // Filter root / top-level categories
    final rootCategories = _categories.where((c) {
      if (c is! Map) return false;
      final parentId = c['parent_id']?.toString();
      return parentId == null || parentId.isEmpty;
    }).toList();

    // Active listings
    final activeListings =
        _listings.where((l) => l is Map && l['is_active'] == true).toList();

    return RefreshIndicator(
      color: AppTheme.primaryGreen,
      onRefresh: _loadMarketplaceData,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ResponsiveContainer(
          maxWidth: 1240,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Quick Location & Search Header Bar
              _buildTopLocationAndSearchBar(),
              const SizedBox(height: 20),

              // 2. Main Sectors Grid (Categories from Database)
              _buildSectorsHeader(),
              const SizedBox(height: 12),
              _buildSectorsGrid(rootCategories),
              const SizedBox(height: 28),

              // 3. Featured Products & Supplies (Direct Order)
              _buildProductsSection(activeListings),
              const SizedBox(height: 28),

              // 4. Contractor & Trade Services (Enquiry & Bookings)
              _buildServicesSection(activeListings),
              const SizedBox(height: 32),

              // 5. Why DODO Universe Trust Badges
              _buildTrustBadgesSection(),
              const SizedBox(height: 28),

              // 6. How DODO Universe Works (4-Step Indicator)
              _buildHowItWorksSection(),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopLocationAndSearchBar() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
        boxShadow: const [
          BoxShadow(
              color: Color(0x08000000), blurRadius: 8, offset: Offset(0, 2)),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 650;
          final locationBadge = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppTheme.primaryGreen.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(Icons.location_on,
                    color: AppTheme.primaryGreen, size: 18),
              ),
              const SizedBox(width: 8),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('DELIVERING TO',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textSecondary)),
                  Text('Gachibowli & Surrounding Hubs',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textPrimary)),
                ],
              ),
            ],
          );

          final searchTrigger = InkWell(
            onTap: widget.onNavigateToExplore,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.backgroundLight,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: const Row(
                children: [
                  Icon(Icons.search, size: 18, color: AppTheme.textSecondary),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Search building materials (bricks, cement), services, or rentals...',
                      style: TextStyle(fontSize: 13, color: AppTheme.textMuted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          );

          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                locationBadge,
                const SizedBox(height: 10),
                searchTrigger,
              ],
            );
          }

          return Row(
            children: [
              locationBadge,
              const SizedBox(width: 14),
              Expanded(child: searchTrigger),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSectorsHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Browse Marketplace Sectors',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textPrimary),
              ),
              Text(
                'Physical materials, contractor quotes, and verified trade services',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        TextButton.icon(
          onPressed: widget.onNavigateToExplore,
          icon: const Icon(Icons.arrow_forward,
              size: 16, color: AppTheme.primaryGreen),
          label: const Text('View All',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.primaryGreen)),
        ),
      ],
    );
  }

  Widget _buildSectorsGrid(List<dynamic> rootCategories) {
    if (rootCategories.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTheme.borderSubtle),
        ),
        child: const Center(
          child: Text('Categories will appear here once published by admin.',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
        ),
      );
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    int crossAxisCount = 2;
    if (screenWidth >= 1024) {
      crossAxisCount = 5;
    } else if (screenWidth >= 650) {
      crossAxisCount = 3;
    }

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: rootCategories.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        mainAxisExtent: 110,
      ),
      itemBuilder: (context, idx) {
        final cat = rootCategories[idx] as Map<String, dynamic>;
        final name = cat['name']?.toString() ?? 'Category';
        final type = cat['type']?.toString().toUpperCase() ?? 'PRODUCT';
        final iconData = _getSectorIcon(name, type);

        return Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: () {
              if (widget.onSelectCategory != null) {
                widget.onSelectCategory!(cat);
              } else {
                widget.onNavigateToExplore();
              }
            },
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryGreen.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(iconData,
                            color: AppTheme.primaryGreen, size: 20),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.backgroundLight,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        child: Text(
                          type == 'BOOKABLE_SERVICE' ? 'BOOKABLE' : type,
                          style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.textSecondary),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textPrimary),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildProductsSection(List<dynamic> activeListings) {
    final products = activeListings.where((l) {
      final type = l['listing_type']?.toString().toLowerCase() ?? '';
      return type == 'direct_order_product' || type == 'product';
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Row(
                children: [
                  Icon(Icons.inventory_2_outlined,
                      color: AppTheme.primaryGreen, size: 20),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Building Materials & Supplies (Direct Order)',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textPrimary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: widget.onNavigateToExplore,
              child: const Text('Explore Supplies',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryGreen)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (products.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            width: double.infinity,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: const Center(
              child: Text(
                'Direct-order products will appear here as approved vendors publish inventory.',
                style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          _buildListingsGrid(products, isProduct: true),
      ],
    );
  }

  Widget _buildServicesSection(List<dynamic> activeListings) {
    final services = activeListings.where((l) {
      final type = l['listing_type']?.toString().toLowerCase() ?? '';
      return type != 'direct_order_product' && type != 'product';
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Row(
                children: [
                  Icon(Icons.handyman_outlined,
                      color: AppTheme.primaryGreen, size: 20),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Contractor Quotes & Appointment Services',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textPrimary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: widget.onNavigateToExplore,
              child: const Text('Explore Services',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryGreen)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (services.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            width: double.infinity,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: const Center(
              child: Text(
                'Services will appear here as approved contractors and technicians publish availability.',
                style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          _buildListingsGrid(services, isProduct: false),
      ],
    );
  }

  Widget _buildListingsGrid(List<dynamic> items, {required bool isProduct}) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    int crossAxisCount = 1;
    if (screenWidth >= 1024) {
      crossAxisCount = 3;
    } else if (screenWidth >= 650) {
      crossAxisCount = 2;
    }

    final displayItems = items.take(6).toList();

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: displayItems.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        mainAxisExtent: 175,
      ),
      itemBuilder: (context, idx) {
        final item = displayItems[idx] as Map<String, dynamic>;
        final title = item['title']?.toString() ?? 'Listing';
        final desc = item['description']?.toString() ?? '';
        final price = (item['final_price'] as num?)?.toDouble() ??
            (item['regular_price'] as num?)?.toDouble() ??
            (item['unit_price'] as num?)?.toDouble() ??
            0.0;
        final unit =
            item['pricing_unit']?.toString() ?? (isProduct ? 'piece' : 'job');
        final moq = (item['min_order_quantity'] as num?)?.toDouble() ?? 1.0;
        final lType = item['listing_type']?.toString().toLowerCase() ?? '';
        final isEnquiry =
            lType == 'enquiry' || lType == 'direct_enquiry_service';

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.borderSubtle),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x06000000),
                  blurRadius: 6,
                  offset: Offset(0, 2)),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: AppTheme.textPrimary),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: isProduct
                              ? Colors.blue.shade50
                              : (isEnquiry
                                  ? Colors.orange.shade50
                                  : AppTheme.primaryGreenLight),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          isProduct
                              ? 'PRODUCT'
                              : (isEnquiry ? 'ENQUIRY' : 'BOOKABLE'),
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                            color: isProduct
                                ? Colors.blue.shade800
                                : (isEnquiry
                                    ? Colors.orange.shade800
                                    : AppTheme.primaryGreenDark),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (desc.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      desc,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.textSecondary),
                    ),
                  ],
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isEnquiry && price <= 0
                            ? 'Custom Quote'
                            : '₹${price.toStringAsFixed(0)} / $unit',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: AppTheme.primaryGreen),
                      ),
                      if (isProduct && moq > 1)
                        Text(
                          'MOQ: ${moq.toInt()} $unit',
                          style: const TextStyle(
                              fontSize: 10, color: AppTheme.textMuted),
                        ),
                    ],
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryGreen,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      minimumSize: const Size(0, 32),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6)),
                    ),
                    onPressed: () => _openOrderSheet(item),
                    child: Text(
                      isProduct
                          ? 'Order Now'
                          : (isEnquiry ? 'Request Quote' : 'Book'),
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Colors.white),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTrustBadgesSection() {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isDesktop = screenWidth >= 900;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Why Source & Book on DODO Universe?',
            style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: AppTheme.textPrimary),
          ),
          const SizedBox(height: 14),
          GridView.count(
            crossAxisCount: isDesktop ? 4 : (screenWidth >= 550 ? 2 : 1),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 16,
            mainAxisSpacing: 14,
            childAspectRatio: isDesktop ? 2.8 : 3.2,
            children: const [
              _TrustBadgeItem(
                icon: Icons.verified_user_outlined,
                title: 'Verified Local Vendors',
                subtitle: 'Stage 1 KYC, GST & business registration confirmed.',
              ),
              _TrustBadgeItem(
                icon: Icons.price_check_outlined,
                title: 'Transparent Pricing',
                subtitle:
                    'Fair wholesale unit rates and itemized service bills.',
              ),
              _TrustBadgeItem(
                icon: Icons.map_outlined,
                title: 'Radius-Verified Delivery',
                subtitle:
                    'OpenStreetMap service boundaries confirm direct delivery.',
              ),
              _TrustBadgeItem(
                icon: Icons.handshake_outlined,
                title: 'Direct Contractor Access',
                subtitle: 'Direct quotes without middlemen commissions.',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHowItWorksSection() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.backgroundLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'How DODO Universe Works',
            style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: AppTheme.textPrimary),
          ),
          SizedBox(height: 14),
          ResponsiveRowColumn(
            breakpoint: 850,
            spacing: 12,
            children: [
              Expanded(
                child: _StepCard(
                  number: '01',
                  title: 'Select Category',
                  description:
                      'Choose building supplies, contracting works, or maintenance.',
                ),
              ),
              Expanded(
                child: _StepCard(
                  number: '02',
                  title: 'Check Delivery Zone',
                  description:
                      'Confirm vendor coverage to your construction site or home.',
                ),
              ),
              Expanded(
                child: _StepCard(
                  number: '03',
                  title: 'Order or Request Quote',
                  description:
                      'Order physical units or book instant service slots.',
                ),
              ),
              Expanded(
                child: _StepCard(
                  number: '04',
                  title: 'Direct Fulfillment',
                  description:
                      'Receive verified delivery, materials, and skilled services.',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  IconData _getSectorIcon(String name, String type) {
    final lower = name.toLowerCase();
    if (lower.contains('brick')) return Icons.foundation;
    if (lower.contains('cement') ||
        lower.contains('sand') ||
        lower.contains('material')) {
      return Icons.architecture;
    }
    if (lower.contains('construct') || lower.contains('civil')) {
      return Icons.home_work_outlined;
    }
    if (lower.contains('plumb')) return Icons.plumbing;
    if (lower.contains('electr')) return Icons.electrical_services;
    if (lower.contains('paint')) return Icons.format_paint_outlined;
    if (lower.contains('clean')) return Icons.cleaning_services_outlined;
    if (lower.contains('transport') || lower.contains('logistics')) {
      return Icons.local_shipping_outlined;
    }
    if (lower.contains('rent')) return Icons.car_rental;
    return type == 'PRODUCT' ? Icons.category : Icons.handyman;
  }
}

class _TrustBadgeItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _TrustBadgeItem(
      {required this.icon, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppTheme.primaryGreen.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 20, color: AppTheme.primaryGreen),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: AppTheme.textPrimary)),
              const SizedBox(height: 2),
              Text(subtitle,
                  style: const TextStyle(
                      fontSize: 10,
                      color: AppTheme.textSecondary,
                      height: 1.3)),
            ],
          ),
        ),
      ],
    );
  }
}

class _StepCard extends StatelessWidget {
  final String number;
  final String title;
  final String description;

  const _StepCard(
      {required this.number, required this.title, required this.description});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(number,
              style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: AppTheme.primaryGreen)),
          const SizedBox(height: 6),
          Text(title,
              style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: AppTheme.textPrimary)),
          const SizedBox(height: 4),
          Text(description,
              style: const TextStyle(
                  fontSize: 11, color: AppTheme.textSecondary, height: 1.3)),
        ],
      ),
    );
  }
}

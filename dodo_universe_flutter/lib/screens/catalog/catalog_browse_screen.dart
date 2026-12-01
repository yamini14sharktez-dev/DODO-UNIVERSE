import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/cart/cart_service.dart';
import '../../core/theme/app_theme.dart';
import '../cart/multi_vendor_cart_screen.dart';
import 'product_order_sheet.dart';
import 'service_booking_sheet.dart';

class CatalogBrowseScreen extends StatefulWidget {
  final VoidCallback onOrderPlaced;
  final Map<String, dynamic>? initialCategory;

  const CatalogBrowseScreen(
      {super.key, required this.onOrderPlaced, this.initialCategory});

  @override
  State<CatalogBrowseScreen> createState() => _CatalogBrowseScreenState();
}

class _CatalogBrowseScreenState extends State<CatalogBrowseScreen> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  List<dynamic> _allCategories = [];
  List<dynamic> _allListings = [];
  bool _isLoading = true;
  String? _error;

  // Breadcrumb navigation stack: each entry is a category map
  final List<Map<String, dynamic>> _navStack = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialCategory != null) {
      _navStack.add(widget.initialCategory!);
    }
    _loadCatalog();
  }

  @override
  void didUpdateWidget(covariant CatalogBrowseScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCategory != null &&
        widget.initialCategory != oldWidget.initialCategory) {
      setState(() {
        _navStack.clear();
        _navStack.add(widget.initialCategory!);
      });
    }
  }

  Future<void> _loadCatalog() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final results = await Future.wait([
        _api.getCatalogCategories(),
        _api.getCatalogListings(),
      ]);

      if (mounted) {
        final cats = results[0] is List ? results[0] as List : [];
        final list = (results[1] is Map && results[1]['items'] is List)
            ? results[1]['items'] as List
            : (results[1] is List ? results[1] as List : []);

        setState(() {
          _allCategories = cats;
          _allListings = list;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  Map<String, dynamic>? get _currentCategory =>
      _navStack.isNotEmpty ? _navStack.last : null;

  List<dynamic> get _displayedSubcategories {
    final currentId = _currentCategory?['id']?.toString();
    return _allCategories.where((c) {
      if (c is! Map) return false;
      final parentId = c['parent_id']?.toString();
      if (currentId == null) {
        return parentId == null || parentId.isEmpty;
      }
      return parentId == currentId;
    }).toList();
  }

  List<dynamic> get _displayedListings {
    final currentId = _currentCategory?['id']?.toString();
    if (currentId == null) {
      // At root, show all active listings
      return _allListings
          .where((l) => l is Map && l['is_active'] == true)
          .toList();
    }
    return _allListings.where((l) {
      if (l is! Map) return false;
      return l['category_id']?.toString() == currentId &&
          l['is_active'] == true;
    }).toList();
  }

  void _openOrderSheet(Map<String, dynamic> listing) {
    final type = listing['listing_type']?.toString().toLowerCase() ?? 'service';
    final isService = type.contains('service') || type == 'bookable_service';
    final isWide = MediaQuery.sizeOf(context).width >= 700;

    final sheetContent = isService
        ? ServiceBookingSheet(listing: listing, onBooked: widget.onOrderPlaced)
        : ProductOrderSheet(
            listing: listing, onOrderPlaced: widget.onOrderPlaced);

    if (isWide) {
      showDialog(
        context: context,
        builder: (_) => Dialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: sheetContent,
            ),
          ),
        ),
      );
    } else {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => sheetContent,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: const Text('Explore Catalog & Services',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadCatalog,
          ),
          ListenableBuilder(
            listenable: CartService.instance,
            builder: (context, _) {
              final count = CartService.instance.itemCount;
              return Stack(
                alignment: Alignment.center,
                children: [
                  IconButton(
                    icon: const Icon(Icons.shopping_cart_outlined),
                    tooltip: 'View Multi-Vendor Cart',
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const MultiVendorCartScreen()),
                      );
                    },
                  ),
                  if (count > 0)
                    Positioned(
                      right: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: AppTheme.accentOrange,
                          shape: BoxShape.circle,
                        ),
                        constraints:
                            const BoxConstraints(minWidth: 18, minHeight: 18),
                        child: Text(
                          '$count',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.primaryGreen))
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline,
                            size: 48, color: Colors.red),
                        const SizedBox(height: 12),
                        Text('Error loading catalog: $_error',
                            textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton(
                            onPressed: _loadCatalog,
                            child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Breadcrumb Trail
                      if (_navStack.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.grey.shade300),
                          ),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                InkWell(
                                  onTap: () =>
                                      setState(() => _navStack.clear()),
                                  child: const Text('All Categories',
                                      style: TextStyle(
                                          color: AppTheme.primaryGreen,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13)),
                                ),
                                ..._navStack.asMap().entries.map((entry) {
                                  final idx = entry.key;
                                  final cat = entry.value;
                                  final isLast = idx == _navStack.length - 1;
                                  return Row(
                                    children: [
                                      const Icon(Icons.chevron_right,
                                          size: 16, color: Colors.grey),
                                      InkWell(
                                        onTap: isLast
                                            ? null
                                            : () => setState(() {
                                                  _navStack.removeRange(idx + 1,
                                                      _navStack.length);
                                                }),
                                        child: Text(
                                          cat['name']?.toString() ?? 'Category',
                                          style: TextStyle(
                                            color: isLast
                                                ? AppTheme.textPrimary
                                                : AppTheme.primaryGreen,
                                            fontWeight: isLast
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                }),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Subcategories Section
                      if (_displayedSubcategories.isNotEmpty) ...[
                        Text(
                          _currentCategory == null
                              ? 'Browse Service Lines & Categories'
                              : 'Subcategories',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: AppTheme.textPrimary),
                        ),
                        const SizedBox(height: 12),
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 260,
                            mainAxisExtent: 68,
                            crossAxisSpacing: 10,
                            mainAxisSpacing: 10,
                          ),
                          itemCount: _displayedSubcategories.length,
                          itemBuilder: (ctx, i) {
                            final cat = _displayedSubcategories[i]
                                as Map<String, dynamic>;
                            final catType =
                                (cat['category_type'] ?? 'container')
                                    .toString();

                            return InkWell(
                              onTap: () => setState(() => _navStack.add(cat)),
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border:
                                      Border.all(color: Colors.grey.shade300),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      catType == 'bookable_service'
                                          ? Icons.build_circle_outlined
                                          : (catType == 'product_category'
                                              ? Icons.inventory_2_outlined
                                              : (catType == 'hybrid'
                                                  ? Icons.layers_outlined
                                                  : Icons.folder_outlined)),
                                      color: AppTheme.primaryGreen,
                                      size: 24,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            cat['name']?.toString() ??
                                                'Category',
                                            style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          Text(
                                            catType
                                                .replaceAll('_', ' ')
                                                .toUpperCase(),
                                            style: const TextStyle(
                                                fontSize: 9,
                                                color: AppTheme.textSecondary,
                                                fontWeight: FontWeight.bold),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right,
                                        size: 16, color: Colors.grey),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 24),
                      ],

                      // Listings Section
                      Text(
                        _currentCategory == null
                            ? 'Available Products & Services'
                            : 'Listings under "${_currentCategory!['name']}"',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            color: AppTheme.textPrimary),
                      ),
                      const SizedBox(height: 12),

                      if (_displayedListings.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(32),
                          decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10)),
                          child: const Column(
                            children: [
                              Icon(Icons.inventory_2_outlined,
                                  size: 36, color: Colors.grey),
                              SizedBox(height: 8),
                              Text(
                                  'No approved listings available in this category yet.',
                                  style: TextStyle(
                                      color: Colors.grey, fontSize: 13)),
                            ],
                          ),
                        )
                      else
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final isWide = constraints.maxWidth >= 680;
                            if (isWide) {
                              return GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                gridDelegate:
                                    const SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 440,
                                  mainAxisExtent: 330,
                                  crossAxisSpacing: 14,
                                  mainAxisSpacing: 14,
                                ),
                                itemCount: _displayedListings.length,
                                itemBuilder: (ctx, i) => _buildListingCard(
                                    _displayedListings[i]
                                        as Map<String, dynamic>),
                              );
                            }
                            return ListView.separated(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: _displayedListings.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 12),
                              itemBuilder: (ctx, i) => _buildListingCard(
                                  _displayedListings[i]
                                      as Map<String, dynamic>),
                            );
                          },
                        ),
                    ],
                  ),
                ),
    );
  }

  Widget _buildListingCard(Map<String, dynamic> listing) {
    final title = listing['title']?.toString() ?? 'Listing';
    final desc = listing['description']?.toString() ?? '';
    final finP = (listing['final_price'] as num?)?.toDouble();
    final regP = (listing['regular_price'] as num?)?.toDouble();
    final uPrice = (listing['unit_price'] as num?)?.toDouble() ?? 0.0;
    final unitPrice = finP ?? (regP ?? uPrice);
    final pricingUnit = listing['pricing_unit']?.toString() ?? 'unit';
    final type = listing['listing_type']?.toString().toLowerCase() ?? 'service';
    final isService = type.contains('service') || type == 'bookable_service';
    final moq = (listing['min_order_quantity'] as num?)?.toDouble() ?? 1.0;
    final vendorName = listing['vendor_name']?.toString() ??
        listing['vendor_business_name']?.toString() ??
        'Verified Vendor';
    final deliveryInfo = listing['delivery_info']?.toString() ??
        (listing['metadata'] is Map
            ? (listing['metadata'] as Map)['delivery_info']?.toString()
            : null);

    final discountPercent = (regP != null && regP > unitPrice && regP > 0)
        ? (((regP - unitPrice) / regP) * 100).round()
        : 0;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: Colors.grey.shade300),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: isService
                            ? AppTheme.primaryGreenLight
                            : Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(
                        isService
                            ? Icons.event_available
                            : Icons.local_shipping_outlined,
                        color: isService
                            ? AppTheme.primaryGreen
                            : Colors.blue.shade700,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 14),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              const Icon(Icons.storefront_outlined,
                                  size: 12, color: AppTheme.textSecondary),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  vendorName,
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.textSecondary),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '₹${unitPrice.toStringAsFixed(2)} / $pricingUnit',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: AppTheme.primaryGreen),
                        ),
                        if (regP != null && regP > unitPrice)
                          Text(
                            '₹${regP.toStringAsFixed(2)}',
                            style: const TextStyle(
                                fontSize: 10,
                                decoration: TextDecoration.lineThrough,
                                color: Colors.grey),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: isService
                            ? AppTheme.primaryGreenLight
                            : Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        isService
                            ? 'SERVICE APPOINTMENT'
                            : 'PHYSICAL MATERIAL (MOQ: $moq $pricingUnit)',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: isService
                              ? AppTheme.primaryGreenDark
                              : Colors.blue.shade700,
                        ),
                      ),
                    ),
                    if (discountPercent > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: Colors.red.shade100,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '$discountPercent% OFF',
                          style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                              color: Colors.red.shade800),
                        ),
                      ),
                  ],
                ),
                if (desc.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    desc,
                    style: const TextStyle(
                        fontSize: 11, color: AppTheme.textSecondary),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (deliveryInfo != null && deliveryInfo.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.local_shipping,
                          size: 12, color: Colors.blueGrey),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          deliveryInfo,
                          style: const TextStyle(
                              fontSize: 10, color: Colors.blueGrey),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      isService ? AppTheme.primaryGreen : Colors.blue.shade700,
                  padding: const EdgeInsets.symmetric(vertical: 9),
                ),
                onPressed: () => _openOrderSheet(listing),
                child: Text(
                  isService ? 'Book Appointment' : 'Place Order',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

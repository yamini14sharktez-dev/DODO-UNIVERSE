import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'category_visuals.dart';

/// Clean product/service catalogue card following the approved DODO Universe UI.
///
/// Displays ONLY:
/// - Attractive product/service image with verified shield badge
/// - Product/service name
/// - Price and unit
/// - Quantity selector (− / +)
/// - Add to Cart button
///
/// Intentionally omits vendor/brand names, MOQ labels, and service components.
class CatalogListingCard extends StatefulWidget {
  final Map<String, dynamic> listing;
  final VoidCallback onTap;
  final ValueChanged<int> onAddToCart;
  final bool isGridCard;

  const CatalogListingCard({
    super.key,
    required this.listing,
    required this.onTap,
    required this.onAddToCart,
    this.isGridCard = false,
  });

  @override
  State<CatalogListingCard> createState() => _CatalogListingCardState();
}

class _CatalogListingCardState extends State<CatalogListingCard> {
  int _quantity = 1;

  double get _displayPrice {
    final finP = (widget.listing['final_price'] as num?)?.toDouble();
    final regP = (widget.listing['regular_price'] as num?)?.toDouble();
    final uPrice = (widget.listing['unit_price'] as num?)?.toDouble() ?? 0.0;
    return finP ?? regP ?? uPrice;
  }

  String get _pricingUnit =>
      widget.listing['pricing_unit']?.toString() ?? 'unit';

  String get _title => widget.listing['title']?.toString() ?? 'Listing';

  bool get _isService {
    final type =
        widget.listing['listing_type']?.toString().toLowerCase() ?? 'service';
    return type.contains('service') || type == 'bookable_service';
  }

  String _formatPrice(double price) {
    return price == price.roundToDouble()
        ? price.toStringAsFixed(2)
        : price.toStringAsFixed(2);
  }

  void _decrement() {
    if (_quantity > 1) {
      setState(() => _quantity--);
    }
  }

  void _increment() {
    setState(() => _quantity++);
  }

  Widget _buildStepper({bool compact = false}) {
    final btnSize = compact ? 26.0 : 30.0;
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceMuted,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: _decrement,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: btnSize,
              height: btnSize,
              decoration: const BoxDecoration(
                color: AppTheme.primaryGreenLight,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.remove_rounded,
                size: compact ? 15 : 16,
                color: AppTheme.primaryGreenDark,
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
            child: Text(
              '$_quantity',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: compact ? 13 : 14,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          InkWell(
            onTap: _increment,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: btnSize,
              height: btnSize,
              decoration: const BoxDecoration(
                color: AppTheme.primaryGreenLight,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.add_rounded,
                size: compact ? 15 : 16,
                color: AppTheme.primaryGreenDark,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVerifiedBadge() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: const BoxDecoration(
        color: AppTheme.primaryGreen,
        shape: BoxShape.circle,
      ),
      child: const Icon(
        Icons.verified_user_rounded,
        size: 12,
        color: Colors.white,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return widget.isGridCard ? _buildGridCard() : _buildHorizontalCard();
  }

  Widget _buildGridCard() {
    return Material(
      color: AppTheme.surfaceWhite,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppTheme.borderSubtle),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A000000),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Clean product/service image with verified shield badge
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          return CategoryVisuals.buildThumbnail(
                            item: widget.listing,
                            fallbackTitle: _title,
                            size: constraints.maxHeight,
                            borderRadius: BorderRadius.circular(12),
                          );
                        },
                      ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: _buildVerifiedBadge(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // Product Name
              Text(
                _title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              // Price & Unit
              RichText(
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                text: TextSpan(
                  children: [
                    TextSpan(
                      text: '₹${_formatPrice(_displayPrice)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        color: AppTheme.primaryGreen,
                      ),
                    ),
                    TextSpan(
                      text: ' / $_pricingUnit',
                      style: const TextStyle(
                        fontWeight: FontWeight.w500,
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // Quantity Stepper + Add to Cart Icon Button
              Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: _buildStepper(compact: true),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Material(
                    color: AppTheme.primaryGreen,
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      onTap: () => _isService
                          ? widget.onTap()
                          : widget.onAddToCart(_quantity),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 38,
                        height: 32,
                        alignment: Alignment.center,
                        child: Icon(
                          _isService
                              ? Icons.calendar_today_rounded
                              : Icons.shopping_cart_outlined,
                          size: 17,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHorizontalCard() {
    return Material(
      color: AppTheme.surfaceWhite,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppTheme.borderSubtle),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A000000),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          padding: const EdgeInsets.all(12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 360;
              final imageSize = isNarrow ? 72.0 : 88.0;

              final controls = Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!_isService) ...[
                    _buildStepper(compact: isNarrow),
                    const SizedBox(height: 8),
                  ],
                  SizedBox(
                    height: 36,
                    child: ElevatedButton.icon(
                      onPressed: () => _isService
                          ? widget.onTap()
                          : widget.onAddToCart(_quantity),
                      icon: Icon(
                        _isService
                            ? Icons.calendar_today_rounded
                            : Icons.shopping_cart_outlined,
                        size: 15,
                      ),
                      label: Text(
                        _isService ? 'Book Now' : 'Add to Cart',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Stack(
                        children: [
                          CategoryVisuals.buildThumbnail(
                            item: widget.listing,
                            fallbackTitle: _title,
                            size: imageSize,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: _buildVerifiedBadge(),
                          ),
                        ],
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            RichText(
                              text: TextSpan(
                                children: [
                                  TextSpan(
                                    text: '₹${_formatPrice(_displayPrice)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 17,
                                      color: AppTheme.primaryGreen,
                                    ),
                                  ),
                                  TextSpan(
                                    text: ' / $_pricingUnit',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w500,
                                      fontSize: 12,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!isNarrow) ...[
                        const SizedBox(width: 10),
                        controls,
                      ],
                    ],
                  ),
                  if (isNarrow) ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (!_isService) _buildStepper(compact: true),
                          SizedBox(
                            height: 36,
                            child: ElevatedButton.icon(
                              onPressed: () => _isService
                                  ? widget.onTap()
                                  : widget.onAddToCart(_quantity),
                              icon: Icon(
                                _isService
                                    ? Icons.calendar_today_rounded
                                    : Icons.shopping_cart_outlined,
                                size: 15,
                              ),
                              label: Text(
                                _isService ? 'Book Now' : 'Add to Cart',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryGreen,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

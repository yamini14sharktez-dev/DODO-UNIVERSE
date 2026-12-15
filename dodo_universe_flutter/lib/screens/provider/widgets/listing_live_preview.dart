import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';

class ListingLivePreviewPanel extends StatelessWidget {
  final String title;
  final String categoryName;
  final String subcategoryName;
  final String serviceTypeLabel;
  final Color serviceTypeColor;
  final String description;
  final List<String> images;
  final double regularPrice;
  final String discountType;
  final double discountValue;
  final double finalPrice;
  final String pricingUnit;
  final bool isAvailable;
  final List<Map<String, dynamic>> configuredComponents;
  final bool showComponents;

  const ListingLivePreviewPanel({
    super.key,
    required this.title,
    required this.categoryName,
    required this.subcategoryName,
    required this.serviceTypeLabel,
    required this.serviceTypeColor,
    required this.description,
    required this.images,
    required this.regularPrice,
    required this.discountType,
    required this.discountValue,
    required this.finalPrice,
    required this.pricingUnit,
    required this.isAvailable,
    required this.configuredComponents,
    this.showComponents = true,
  });

  @override
  Widget build(BuildContext context) {
    final displayTitle = title.trim().isEmpty ? 'Your Item Name' : title.trim();
    final path = subcategoryName.isNotEmpty
        ? (subcategoryName.startsWith(categoryName) || categoryName.isEmpty
            ? subcategoryName
            : '$categoryName › $subcategoryName')
        : (categoryName.isNotEmpty ? categoryName : 'Select Category');

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: const BoxDecoration(
              color: AppTheme.infoBg,
              borderRadius: BorderRadius.vertical(top: Radius.circular(13)),
              border: Border(bottom: BorderSide(color: AppTheme.infoBorder)),
            ),
            child: const Row(
              children: [
                Icon(Icons.visibility_outlined,
                    color: AppTheme.infoBlue, size: 16),
                SizedBox(width: 8),
                Text(
                  'Customer Preview',
                  style: TextStyle(
                      color: AppTheme.infoBlue,
                      fontWeight: FontWeight.bold,
                      fontSize: 13),
                ),
              ],
            ),
          ),
          if (images.isNotEmpty)
            SizedBox(
              height: 140,
              width: double.infinity,
              child: Image.network(
                images.first,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                  color: AppTheme.surfaceMuted,
                  child: const Center(
                      child: Icon(Icons.image_not_supported_outlined,
                          color: AppTheme.textMuted)),
                ),
              ),
            )
          else
            Container(
              height: 110,
              width: double.infinity,
              decoration: const BoxDecoration(
                color: AppTheme.surfaceMuted,
                border:
                    Border(bottom: BorderSide(color: AppTheme.borderSubtle)),
              ),
              child: const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_photo_alternate_outlined,
                      size: 30, color: AppTheme.infoBlue),
                  SizedBox(height: 4),
                  Text('No photo added yet',
                      style: TextStyle(
                          fontSize: 11, color: AppTheme.textSecondary)),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: serviceTypeColor.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: serviceTypeColor.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        serviceTypeLabel,
                        style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                            color: serviceTypeColor),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color:
                            isAvailable ? AppTheme.successBg : AppTheme.errorBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isAvailable
                              ? AppTheme.successBorder
                              : AppTheme.errorBorder,
                        ),
                      ),
                      child: Text(
                        isAvailable ? 'Available' : 'Unavailable',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: isAvailable
                              ? AppTheme.successGreen
                              : AppTheme.errorRed,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  displayTitle,
                  style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textPrimary),
                ),
                const SizedBox(height: 4),
                Text(path,
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary)),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '₹${finalPrice.toStringAsFixed(2)}',
                      style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textPrimary),
                    ),
                    const SizedBox(width: 4),
                    Text('/ $pricingUnit',
                        style: const TextStyle(
                            fontSize: 12, color: AppTheme.textSecondary)),
                    if (discountType != 'none' &&
                        discountValue > 0 &&
                        regularPrice > finalPrice) ...[
                      const SizedBox(width: 8),
                      Text(
                        '₹${regularPrice.toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textMuted,
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                    ],
                  ],
                ),
                if (description.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    description.trim(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12.5, color: AppTheme.textSecondary),
                  ),
                ],
                if (showComponents && configuredComponents.isNotEmpty) ...[
                  const Divider(height: 22),
                  const Text(
                    'Delivery & Extras',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textPrimary),
                  ),
                  const SizedBox(height: 6),
                  ...configuredComponents.map((c) {
                    final mode =
                        c['offering_mode']?.toString() ?? 'NOT_OFFERED';
                    final name = c['name']?.toString() ?? 'Component';
                    final fee = (c['fee'] as num?)?.toDouble() ?? 0.0;
                    String badge;
                    Color badgeColor;
                    if (mode == 'INCLUDED_IN_BASE') {
                      badge = 'Included in Price';
                      badgeColor = AppTheme.successGreen;
                    } else if (mode == 'OPTIONAL_ADDON') {
                      badge = fee > 0
                          ? '+₹${fee.toStringAsFixed(0)}'
                          : 'Extra Charge (₹0)';
                      badgeColor = AppTheme.infoBlue;
                    } else if (mode == 'CUSTOMER_ARRANGED') {
                      badge = 'Customer Arranges';
                      badgeColor = AppTheme.warningAmber;
                    } else {
                      badge = 'Not Available';
                      badgeColor = AppTheme.textSecondary;
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: Text(
                              name,
                              style: const TextStyle(
                                  fontSize: 12, color: AppTheme.textPrimary),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            flex: 2,
                            child: Text(
                              badge,
                              textAlign: TextAlign.right,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 2,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: badgeColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

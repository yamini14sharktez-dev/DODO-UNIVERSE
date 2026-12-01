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
  });

  @override
  Widget build(BuildContext context) {
    final displayTitle =
        title.trim().isEmpty ? 'Untitled Listing' : title.trim();
    final path = subcategoryName.isNotEmpty
        ? (subcategoryName.startsWith(categoryName) || categoryName.isEmpty
            ? subcategoryName
            : '$categoryName › $subcategoryName')
        : (categoryName.isNotEmpty ? categoryName : 'Select Category');

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: const BoxDecoration(
              color: AppTheme.primaryGreen,
              borderRadius: BorderRadius.vertical(top: Radius.circular(13)),
            ),
            child: const Row(
              children: [
                Icon(Icons.visibility_outlined, color: Colors.white, size: 16),
                SizedBox(width: 8),
                Text(
                  'Live Listing Preview',
                  style: TextStyle(
                      color: Colors.white,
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
                  color: Colors.grey.shade100,
                  child: const Center(
                      child: Icon(Icons.image_not_supported_outlined,
                          color: Colors.grey)),
                ),
              ),
            )
          else
            Container(
              height: 110,
              width: double.infinity,
              color: Colors.grey.shade100,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_photo_alternate_outlined,
                      size: 30, color: Colors.grey.shade400),
                  const SizedBox(height: 4),
                  Text('No listing image added',
                      style:
                          TextStyle(fontSize: 11, color: Colors.grey.shade500)),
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
                        color: serviceTypeColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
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
                        color: isAvailable
                            ? Colors.green.shade50
                            : Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        isAvailable ? 'Available' : 'Unavailable',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: isAvailable
                              ? Colors.green.shade800
                              : Colors.grey.shade700,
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
                      color: Color(0xFF111827)),
                ),
                const SizedBox(height: 4),
                Text(path,
                    style:
                        TextStyle(fontSize: 12, color: Colors.grey.shade600)),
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
                          color: AppTheme.primaryGreenDark),
                    ),
                    const SizedBox(width: 4),
                    Text('/ $pricingUnit',
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey.shade600)),
                    if (discountType != 'none' &&
                        discountValue > 0 &&
                        regularPrice > finalPrice) ...[
                      const SizedBox(width: 8),
                      Text(
                        '₹${regularPrice.toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade500,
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
                    style:
                        TextStyle(fontSize: 12.5, color: Colors.grey.shade700),
                  ),
                ],
                if (configuredComponents.isNotEmpty) ...[
                  const Divider(height: 22),
                  const Text(
                    'Service Components',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF111827)),
                  ),
                  const SizedBox(height: 6),
                  ...configuredComponents.map((c) {
                    final mode =
                        c['offering_mode']?.toString() ?? 'NOT_OFFERED';
                    final name = c['name']?.toString() ?? 'Component';
                    final fee = (c['fee'] as num?)?.toDouble() ?? 0.0;
                    String badge;
                    if (mode == 'INCLUDED_IN_BASE') {
                      badge = 'Included';
                    } else if (mode == 'OPTIONAL_ADDON') {
                      badge = fee > 0
                          ? '+₹${fee.toStringAsFixed(0)}'
                          : 'Optional (Free)';
                    } else if (mode == 'CUSTOMER_ARRANGED') {
                      badge = 'Customer Arranged';
                    } else {
                      badge = 'Not Offered';
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(name,
                                style: TextStyle(
                                    fontSize: 12, color: Colors.grey.shade800)),
                          ),
                          Text(
                            badge,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: mode == 'NOT_OFFERED'
                                  ? Colors.grey
                                  : AppTheme.primaryGreenDark,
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

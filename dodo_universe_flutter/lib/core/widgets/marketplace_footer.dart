import 'package:flutter/material.dart';
import '../responsive/responsive_layout.dart';
import '../theme/app_theme.dart';

/// Full-width, responsive marketplace footer for DODO Universe web & desktop.
/// Appears naturally at the end of scrollable page content (not fixed/floating).
class MarketplaceFooter extends StatelessWidget {
  final VoidCallback onExploreCategories;
  final VoidCallback onExploreMaterials;
  final VoidCallback onExploreServices;
  final VoidCallback onMyOrders;
  final VoidCallback onMyAccount;
  final VoidCallback onBecomeProvider;
  final Map<String, String> socialLinks;

  const MarketplaceFooter({
    super.key,
    required this.onExploreCategories,
    required this.onExploreMaterials,
    required this.onExploreServices,
    required this.onMyOrders,
    required this.onMyAccount,
    required this.onBecomeProvider,
    this.socialLinks = const {},
  });

  void _showInfoDialog(
    BuildContext context, {
    required String title,
    required IconData icon,
    required List<String> paragraphs,
  }) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: AppTheme.surfaceWhite,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryGreenLight,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(icon, color: AppTheme.primaryGreen, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded,
                          color: AppTheme.textSecondary),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(color: AppTheme.borderSubtle, height: 1),
                const SizedBox(height: 14),
                ...paragraphs.map(
                  (p) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      p,
                      style: const TextStyle(
                        fontSize: 13.5,
                        height: 1.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(ctx),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryGreen,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Text('Close'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final configuredSocials =
        socialLinks.entries.where((e) => e.value.trim().isNotEmpty).toList();

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Color(0xFFF7FCFA),
        border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
      ),
      child: ResponsiveContainer(
        maxWidth: 1240,
        padding: const EdgeInsets.fromLTRB(24, 36, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 820;

                final brandBlock = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryGreenLight,
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusSmall),
                          ),
                          child: const Icon(
                            Icons.home_work_rounded,
                            size: 20,
                            color: AppTheme.primaryGreen,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Text(
                          'DODO Universe',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 18,
                            letterSpacing: -0.3,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 290),
                      child: const Text(
                        'Trusted marketplace for construction materials, site supplies, and verified local trade services.',
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                    if (configuredSocials.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        children: configuredSocials.map((entry) {
                          return Tooltip(
                            message: '${entry.key}: ${entry.value}',
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: AppTheme.surfaceWhite,
                                shape: BoxShape.circle,
                                border:
                                    Border.all(color: AppTheme.borderSubtle),
                              ),
                              child: Icon(
                                _socialIconFor(entry.key),
                                size: 16,
                                color: AppTheme.primaryGreen,
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                );

                final exploreCol = _FooterLinkColumn(
                  title: 'Explore',
                  links: [
                    _FooterLinkItem('Materials', onExploreMaterials),
                    _FooterLinkItem('Home Services', onExploreServices),
                    _FooterLinkItem('Categories', onExploreCategories),
                  ],
                );

                final quickLinksCol = _FooterLinkColumn(
                  title: 'Quick Links',
                  links: [
                    _FooterLinkItem('My Orders', onMyOrders),
                    _FooterLinkItem('My Account', onMyAccount),
                    _FooterLinkItem('Become a Provider', onBecomeProvider),
                  ],
                );

                final supportCol = _FooterLinkColumn(
                  title: 'Help & Support',
                  links: [
                    _FooterLinkItem(
                      'Contact Us',
                      () => _showInfoDialog(
                        context,
                        title: 'Contact Us',
                        icon: Icons.support_agent_rounded,
                        paragraphs: const [
                          'Need help with an order, delivery, or service booking? Open My Orders and select your order to view live status and incident support options.',
                          'For vendor onboarding and verification inquiries, visit the Provider Portal from your account or header.',
                        ],
                      ),
                    ),
                    _FooterLinkItem(
                      'FAQs',
                      () => _showInfoDialog(
                        context,
                        title: 'Frequently Asked Questions',
                        icon: Icons.help_outline_rounded,
                        paragraphs: const [
                          'How does multi-vendor checkout work? Items from multiple vendors are grouped into a single checkout and split into trackable vendor orders.',
                          'How are service components priced? Transportation, loading, unloading, and installation options are configured per listing and calculated transparently at checkout.',
                        ],
                      ),
                    ),
                  ],
                );

                final legalCol = _FooterLinkColumn(
                  title: 'Legal',
                  links: [
                    _FooterLinkItem(
                      'Privacy Policy',
                      () => _showInfoDialog(
                        context,
                        title: 'Privacy Policy',
                        icon: Icons.privacy_tip_outlined,
                        paragraphs: const [
                          'DODO Universe collects only the account, delivery address, and order details required to fulfill your material orders and service bookings.',
                          'Location data is used solely to match nearby verified providers and display delivery coverage.',
                        ],
                      ),
                    ),
                    _FooterLinkItem(
                      'Terms & Conditions',
                      () => _showInfoDialog(
                        context,
                        title: 'Terms & Conditions',
                        icon: Icons.description_outlined,
                        paragraphs: const [
                          'All orders placed on DODO Universe are subject to vendor confirmation, listed minimum order quantities, and applicable service terms.',
                          'Platform escrow and incident support apply to eligible orders processed through DODO Universe checkout.',
                        ],
                      ),
                    ),
                  ],
                );

                if (isCompact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      brandBlock,
                      const SizedBox(height: 24),
                      Wrap(
                        spacing: 32,
                        runSpacing: 24,
                        children: [
                          exploreCol,
                          quickLinksCol,
                          supportCol,
                          legalCol,
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: brandBlock),
                    const SizedBox(width: 24),
                    Expanded(flex: 2, child: exploreCol),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: quickLinksCol),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: supportCol),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: legalCol),
                  ],
                );
              },
            ),
            const SizedBox(height: 28),
            const Divider(color: AppTheme.borderSubtle, height: 1),
            const SizedBox(height: 16),
            const SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 24,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '© 2026 DODO Universe Marketplace. All rights reserved.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  Text(
                    'Map data © OpenStreetMap contributors',
                    style: TextStyle(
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
    );
  }

  IconData _socialIconFor(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('web') || lower.contains('site')) {
      return Icons.language_rounded;
    }
    if (lower.contains('mail')) return Icons.email_outlined;
    return Icons.share_rounded;
  }
}

class _FooterLinkItem {
  final String label;
  final VoidCallback onTap;

  const _FooterLinkItem(this.label, this.onTap);
}

class _FooterLinkColumn extends StatelessWidget {
  final String title;
  final List<_FooterLinkItem> links;

  const _FooterLinkColumn({
    required this.title,
    required this.links,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 14,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        ...links.map(
          (item) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              onTap: item.onTap,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  item.label,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.primaryGreen,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

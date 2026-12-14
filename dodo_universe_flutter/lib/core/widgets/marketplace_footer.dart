import 'package:flutter/material.dart';
import '../responsive/responsive_layout.dart';
import '../theme/app_theme.dart';

/// Full-width, desktop/web-only marketplace footer for DODO Universe.
///
/// Inspired by clean modern e-commerce footers (District, Flipkart, Swiggy,
/// Amazon): deep charcoal surface, generous spacing, clear heading-to-link
/// hierarchy, and a minimal bottom utility bar.
///
/// Strictly hidden on viewports narrower than 1024px so mobile and tablet
/// layouts remain completely untouched.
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

  static const Color _bgSurface = Color(0xFF141518);
  static const Color _bgSubtle = Color(0xFF1D1F24);
  static const Color _borderColor = Color(0xFF272A30);
  static const Color _headingColor = Color(0xFF8E939E);
  static const Color _linkColor = Color(0xFFE4E4E7);
  static const Color _mutedColor = Color(0xFF9CA3AF);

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
                        color: AppTheme.infoBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(icon, color: AppTheme.infoBlue, size: 22),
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
                      icon: const Icon(
                        Icons.close_rounded,
                        color: AppTheme.textSecondary,
                      ),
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
                        height: 1.55,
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
                      backgroundColor: AppTheme.black,
                      foregroundColor: AppTheme.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 10,
                      ),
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
    // Web / Desktop only: never display in mobile or tablet presentation.
    if (MediaQuery.sizeOf(context).width < 1024) {
      return const SizedBox.shrink();
    }

    final configuredSocials =
        socialLinks.entries.where((e) => e.value.trim().isNotEmpty).toList();

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: _bgSurface,
        border: Border(top: BorderSide(color: _borderColor)),
      ),
      child: ResponsiveContainer(
        maxWidth: 1240,
        padding: const EdgeInsets.fromLTRB(32, 48, 32, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Main 5-column e-commerce footer grid
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Column 1: Brand Identity
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: AppTheme.white,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: const Icon(
                              Icons.home_work_rounded,
                              size: 19,
                              color: _bgSurface,
                            ),
                          ),
                          const SizedBox(width: 10),
                          const Text(
                            'DODO Universe',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 19,
                              letterSpacing: -0.35,
                              color: AppTheme.white,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 280),
                        child: const Text(
                          'Trusted marketplace for construction materials, site supplies, and verified local trade services.',
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.6,
                            color: _mutedColor,
                          ),
                        ),
                      ),
                      if (configuredSocials.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: configuredSocials.map((entry) {
                            return Tooltip(
                              message: '${entry.key}: ${entry.value}',
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: _bgSubtle,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: _borderColor),
                                ),
                                child: Icon(
                                  _socialIconFor(entry.key),
                                  size: 16,
                                  color: _linkColor,
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 32),

                // Column 2: Explore
                Expanded(
                  flex: 2,
                  child: _FooterLinkColumn(
                    title: 'EXPLORE',
                    links: [
                      _FooterLinkItem('Materials', onExploreMaterials),
                      _FooterLinkItem('Home Services', onExploreServices),
                      _FooterLinkItem('Categories', onExploreCategories),
                    ],
                  ),
                ),
                const SizedBox(width: 24),

                // Column 3: Customer Account + Partner with Us
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _FooterLinkColumn(
                        title: 'ACCOUNT',
                        links: [
                          _FooterLinkItem('My Orders', onMyOrders),
                          _FooterLinkItem('My Account', onMyAccount),
                        ],
                      ),
                      const SizedBox(height: 22),
                      _FooterLinkColumn(
                        title: 'PARTNER WITH US',
                        links: [
                          _FooterLinkItem(
                            'Become a Provider',
                            onBecomeProvider,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 24),

                // Column 4: Help & Support
                Expanded(
                  flex: 2,
                  child: _FooterLinkColumn(
                    title: 'HELP & SUPPORT',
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
                  ),
                ),
                const SizedBox(width: 24),

                // Column 5: Legal
                Expanded(
                  flex: 2,
                  child: _FooterLinkColumn(
                    title: 'LEGAL',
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
                  ),
                ),
              ],
            ),

            const SizedBox(height: 36),
            const Divider(color: _borderColor, height: 1),
            const SizedBox(height: 20),

            // Bottom Utility & Copyright Bar
            SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 24,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '© 2026 DODO Universe Marketplace. All rights reserved.',
                    style: TextStyle(
                      fontSize: 12,
                      color: _headingColor,
                    ),
                  ),
                  Wrap(
                    spacing: 18,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      InkWell(
                        onTap: onBecomeProvider,
                        borderRadius: BorderRadius.circular(6),
                        child: const Padding(
                          padding:
                              EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.storefront_rounded,
                                size: 14,
                                color: _mutedColor,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'Sell on DODO',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: _linkColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Text(
                        '•',
                        style: TextStyle(fontSize: 12, color: _borderColor),
                      ),
                      const Text(
                        'Map data © OpenStreetMap contributors',
                        style: TextStyle(
                          fontSize: 12,
                          color: _headingColor,
                        ),
                      ),
                    ],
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
            fontSize: 11.5,
            letterSpacing: 0.9,
            color: MarketplaceFooter._headingColor,
          ),
        ),
        const SizedBox(height: 14),
        ...links.map(
          (item) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _FooterHoverLink(
              label: item.label,
              onTap: item.onTap,
            ),
          ),
        ),
      ],
    );
  }
}

class _FooterHoverLink extends StatefulWidget {
  final String label;
  final VoidCallback onTap;

  const _FooterHoverLink({
    required this.label,
    required this.onTap,
  });

  @override
  State<_FooterHoverLink> createState() => _FooterHoverLinkState();
}

class _FooterHoverLinkState extends State<_FooterHoverLink> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: Text(
            widget.label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: _hovered ? AppTheme.white : MarketplaceFooter._linkColor,
              decoration:
                  _hovered ? TextDecoration.underline : TextDecoration.none,
              decorationColor: MarketplaceFooter._mutedColor,
            ),
          ),
        ),
      ),
    );
  }
}

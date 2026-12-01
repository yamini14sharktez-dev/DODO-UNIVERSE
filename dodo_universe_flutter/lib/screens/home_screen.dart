import 'package:flutter/material.dart';
import '../core/auth/auth_service.dart';
import '../core/auth/go_auth_service.dart';
import '../core/cart/cart_service.dart';
import '../core/theme/app_theme.dart';
import 'account/account_screen.dart';
import 'auth/auth_gate.dart';
import 'cart/multi_vendor_cart_screen.dart';
import 'catalog/catalog_browse_screen.dart';
import 'home/marketplace_home_screen.dart';
import 'notifications/notifications_screen.dart';
import 'orders/orders_bookings_screen.dart';
import 'provider/provider_gate_screen.dart';

/// HomeScreen: Adaptive shell for DODO Universe.
/// Provides a sleek top navigation header and footer on desktop/web view (>=768px),
/// and a native bottom navigation bar on mobile view (<768px).
class HomeScreen extends StatefulWidget {
  final IAuthService? authService;
  final int initialIndex;

  const HomeScreen({super.key, this.authService, this.initialIndex = 0});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentIndex = 0;
  bool _isLoggingOut = false;
  final Set<int> _loadedTabs = {};
  Map<String, dynamic>? _selectedCategory;
  int _unreadNotifications = 0;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _loadedTabs.add(widget.initialIndex);
    _loadNotificationSummary();
  }

  Future<void> _loadNotificationSummary() async {
    try {
      final summary =
          await GoAuthService.instance.apiClient.getNotificationSummary();
      if (mounted && summary is Map<String, dynamic>) {
        setState(() {
          _unreadNotifications =
              (summary['total_unread'] as num?)?.toInt() ?? 0;
        });
      }
    } catch (_) {}
  }

  void _selectTab(int idx) {
    setState(() {
      _currentIndex = idx;
      _loadedTabs.add(idx);
    });
    _loadNotificationSummary();
  }

  IAuthService get _auth => widget.authService ?? AuthService.instance;

  Future<void> _handleLogout() async {
    if (_isLoggingOut) return;
    setState(() {
      _isLoggingOut = true;
    });

    try {
      await _auth.signOut();
    } catch (e) {
      debugPrint('HomeScreen logout error: $e');
    }

    if (mounted) {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (context) => AuthGate(authService: widget.authService),
        ),
        (route) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 1024;

    final contentStack = IndexedStack(
      index: _currentIndex,
      children: [
        // Tab 0: Home / Marketplace
        _loadedTabs.contains(0)
            ? MarketplaceHomeScreen(
                onSelectCategory: (cat) {
                  setState(() {
                    _selectedCategory = cat;
                    _currentIndex = 1;
                    _loadedTabs.add(1);
                  });
                },
                onNavigateToExplore: () => _selectTab(1),
                onOrderPlaced: () => _selectTab(2),
              )
            : const SizedBox.shrink(),

        // Tab 1: Catalog Browse (Explore)
        _loadedTabs.contains(1)
            ? CatalogBrowseScreen(
                initialCategory: _selectedCategory,
                onOrderPlaced: () => _selectTab(2),
              )
            : const SizedBox.shrink(),

        // Tab 2: Orders (Dual Perspective: My Orders & My Service Orders)
        _loadedTabs.contains(2)
            ? const OrdersBookingsScreen()
            : const SizedBox.shrink(),

        // Tab 3: Account & Business (Profile, verification, and provider portal gate)
        AccountScreen(
          authService: widget.authService,
          onNavigateToExplore: () => _selectTab(1),
          onNavigateToOrders: () => _selectTab(2),
          onNavigateToProvider: () => _selectTab(4),
          onLogout: _handleLogout,
          isLoggingOut: _isLoggingOut,
        ),

        // Screen 4: Provider Gate (Business Management & Service Application)
        _loadedTabs.contains(4)
            ? const ProviderGateScreen()
            : const SizedBox.shrink(),
      ],
    );

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: isWide
          ? PreferredSize(
              preferredSize: const Size.fromHeight(68),
              child: _buildDesktopTopHeader(),
            )
          : (_currentIndex < 2 ? _buildMobileAppBar() : null),
      body: isWide
          ? Column(
              children: [
                Expanded(child: contentStack),
                _buildDesktopFooter(),
              ],
            )
          : contentStack,
      bottomNavigationBar: isWide
          ? null
          : BottomNavigationBar(
              currentIndex: _currentIndex < 4 ? _currentIndex : 0,
              onTap: (idx) {
                _selectTab(idx);
              },
              selectedItemColor: AppTheme.primaryGreen,
              unselectedItemColor: Colors.grey.shade600,
              type: BottomNavigationBarType.fixed,
              backgroundColor: Colors.white,
              selectedLabelStyle:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
              unselectedLabelStyle: const TextStyle(fontSize: 10),
              items: const [
                BottomNavigationBarItem(
                  icon: Icon(Icons.home_outlined),
                  activeIcon: Icon(Icons.home_rounded),
                  label: 'Home',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.explore_outlined),
                  activeIcon: Icon(Icons.explore_rounded),
                  label: 'Explore',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.receipt_long_outlined),
                  activeIcon: Icon(Icons.receipt_long_rounded),
                  label: 'Orders',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.person_outline_rounded),
                  activeIcon: Icon(Icons.person_rounded),
                  label: 'Account',
                ),
              ],
            ),
    );
  }

  Future<void> _showNotificationsSheet() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const NotificationsScreen()),
    );
    _loadNotificationSummary();
  }

  PreferredSizeWidget _buildMobileAppBar() {
    return AppBar(
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: AppTheme.primaryGreenLight,
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            ),
            child: const Icon(
              Icons.school_rounded,
              size: 20,
              color: AppTheme.primaryGreen,
            ),
          ),
          const SizedBox(width: 8),
          const Text(
            'DODO Universe',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 17,
              letterSpacing: -0.3,
            ),
          ),
        ],
      ),
      centerTitle: false,
      actions: [
        ListenableBuilder(
          listenable: CartService.instance,
          builder: (context, _) {
            final count = CartService.instance.itemCount;
            return IconButton(
              icon: Badge(
                isLabelVisible: count > 0,
                label: Text('$count',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 10)),
                backgroundColor: Colors.amber.shade800,
                child: const Icon(Icons.shopping_cart_outlined),
              ),
              tooltip: 'My Cart',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => const MultiVendorCartScreen()),
                );
              },
            );
          },
        ),
        IconButton(
          icon: Badge(
            isLabelVisible: _unreadNotifications > 0,
            label: Text('$_unreadNotifications',
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 10)),
            backgroundColor: Colors.red.shade600,
            child: const Icon(Icons.notifications_none_rounded),
          ),
          tooltip: 'Notifications',
          onPressed: _showNotificationsSheet,
        ),
        IconButton(
          key: const Key('home_logout_button'),
          icon: _isLoggingOut
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(
                  Icons.logout_rounded,
                  key: Key('phase0_logout_button'),
                ),
          tooltip: 'Logout',
          onPressed: _isLoggingOut ? null : _handleLogout,
        ),
        const SizedBox(width: 6),
      ],
    );
  }

  Widget _buildDesktopTopHeader() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppTheme.borderSubtle)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        children: [
          // Left: Brand Logo
          InkWell(
            onTap: () => _selectTab(0),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreenLight,
                    borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  ),
                  child: const Icon(
                    Icons.school_rounded,
                    size: 22,
                    color: AppTheme.primaryGreen,
                  ),
                ),
                const SizedBox(width: 10),
                const Text(
                  'DODO Universe',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 19,
                    letterSpacing: -0.3,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          // Location Badge (visible when wide enough)
          if (MediaQuery.sizeOf(context).width >= 1200) ...[
            const SizedBox(width: 20),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.surfaceMuted,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.location_on_rounded,
                      size: 14, color: AppTheme.primaryGreen),
                  SizedBox(width: 6),
                  Text(
                    'Gachibowli Hub, Hyderabad',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(width: 16),
          // Desktop Navigation Items (scrolls horizontally if viewport is 1024-1350px)
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildDesktopNavItem(
                        title: 'Home', icon: Icons.home_rounded, index: 0),
                    const SizedBox(width: 4),
                    _buildDesktopNavItem(
                        title: 'Explore',
                        icon: Icons.explore_rounded,
                        index: 1),
                    const SizedBox(width: 4),
                    _buildDesktopNavItem(
                        title: 'Orders',
                        icon: Icons.receipt_long_rounded,
                        index: 2),
                    const SizedBox(width: 4),
                    _buildDesktopNavItem(
                        title: 'Account', icon: Icons.person_rounded, index: 3),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: Badge(
                        isLabelVisible: _unreadNotifications > 0,
                        label: Text('$_unreadNotifications',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 10)),
                        backgroundColor: Colors.red.shade600,
                        child: const Icon(Icons.notifications_none_rounded,
                            color: AppTheme.textSecondary),
                      ),
                      tooltip: 'Notifications',
                      onPressed: _showNotificationsSheet,
                    ),
                    const SizedBox(width: 8),
                    // Cart Navigation Action with live count badge
                    ListenableBuilder(
                      listenable: CartService.instance,
                      builder: (context, _) {
                        final count = CartService.instance.itemCount;
                        return TextButton.icon(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) =>
                                      const MultiVendorCartScreen()),
                            );
                          },
                          icon: Badge(
                            isLabelVisible: count > 0,
                            label: Text('$count',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 10)),
                            backgroundColor: Colors.amber.shade800,
                            child: const Icon(Icons.shopping_cart_outlined,
                                size: 18, color: AppTheme.textSecondary),
                          ),
                          label: Text(
                            'Cart${count > 0 ? ' ($count)' : ''}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusSmall),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 8),
                    // Provider Portal CTA Button
                    ElevatedButton.icon(
                      onPressed: () => _selectTab(4),
                      icon: const Icon(Icons.storefront_rounded, size: 16),
                      label: const Text('Provider Portal',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _currentIndex == 4
                            ? AppTheme.primaryGreenDark
                            : AppTheme.primaryGreen,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusSmall),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    // Logout Button
                    IconButton(
                      key: const Key('home_logout_button'),
                      icon: _isLoggingOut
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(
                              Icons.logout_rounded,
                              key: Key('phase0_logout_button'),
                              color: AppTheme.textSecondary,
                            ),
                      tooltip: 'Logout',
                      onPressed: _isLoggingOut ? null : _handleLogout,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopNavItem({
    required String title,
    required IconData icon,
    required int index,
    int badgeCount = 0,
  }) {
    final isSelected = _currentIndex == index;
    final iconWidget = badgeCount > 0
        ? Badge(
            label: Text('$badgeCount',
                style:
                    const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
            backgroundColor: Colors.red.shade600,
            child: Icon(
              icon,
              size: 16,
              color:
                  isSelected ? AppTheme.primaryGreen : AppTheme.textSecondary,
            ),
          )
        : Icon(
            icon,
            size: 16,
            color: isSelected ? AppTheme.primaryGreen : AppTheme.textSecondary,
          );

    return TextButton.icon(
      onPressed: () => _selectTab(index),
      icon: iconWidget,
      label: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          color: isSelected ? AppTheme.primaryGreen : AppTheme.textSecondary,
        ),
      ),
      style: TextButton.styleFrom(
        backgroundColor:
            isSelected ? AppTheme.primaryGreenLight : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        ),
      ),
    );
  }

  Widget _buildDesktopFooter() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 750) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '© 2026 DODO Universe Marketplace. All rights reserved.',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Map data © OpenStreetMap contributors',
                      style: TextStyle(
                          fontSize: 11, color: AppTheme.textSecondary),
                    ),
                    InkWell(
                      onTap: () => _selectTab(4),
                      child: const Text(
                        'Become a Verified Provider',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryGreen,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            );
          }
          return SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 24,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  '© 2026 DODO Universe Marketplace. All rights reserved.',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
                const Text(
                  'Map data © OpenStreetMap contributors',
                  style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                ),
                InkWell(
                  onTap: () => _selectTab(4),
                  child: const Text(
                    'Become a Verified Provider',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryGreen,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

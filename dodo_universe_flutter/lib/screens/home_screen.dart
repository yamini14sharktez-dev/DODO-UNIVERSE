import 'package:flutter/material.dart';
import '../core/api/api_client.dart';
import '../core/auth/auth_service.dart';
import '../core/auth/go_auth_service.dart';
import '../core/auth/guest_auth_guard.dart';
import '../core/cart/cart_service.dart';
import '../core/location/current_location_service.dart';
import '../core/location/external_map_launcher.dart';
import '../core/sync/auto_refresh_mixin.dart';
import '../core/sync/data_sync_service.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/header_location_and_search.dart';
import '../core/widgets/marketplace_footer.dart';
import '../core/widgets/shared_location_picker.dart';
import 'account/account_screen.dart';
import 'auth/auth_gate.dart';
import 'auth/login_screen.dart';
import 'cart/multi_vendor_cart_screen.dart';
import 'catalog/catalog_browse_screen.dart';
import 'catalog/product_order_sheet.dart';
import 'catalog/service_booking_sheet.dart';
import 'catalog/vendor_catalog_screen.dart';
import 'catalog/vendor_listings_screen.dart';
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

class _HomeScreenState extends State<HomeScreen>
    with AutoRefreshMixin<HomeScreen> {
  int _currentIndex = 0;
  bool _isLoggingOut = false;
  final Set<int> _loadedTabs = {};
  Map<String, dynamic>? _selectedCategory;
  String? _exploreFilter;
  int _unreadNotifications = 0;
  int _addressSyncVersion = 0;
  List<Map<String, dynamic>> _savedAddresses = [];
  Map<String, dynamic>? _selectedAddress;
  bool _preferCurrentLocation = false;
  bool _isDetectingLocation = false;
  final TextEditingController _headerSearchCtrl = TextEditingController();

  @override
  Set<SyncTopic> get syncTopics =>
      const {SyncTopic.notifications, SyncTopic.addresses};

  @override
  Duration? get autoRefreshInterval => const Duration(seconds: 30);

  @override
  Future<void> onAutoRefresh({required bool silent}) async {
    if (!_isAuthenticated) return;
    await Future.wait([
      _loadNotificationSummary(force: true),
      _loadSavedAddresses(),
    ]);
  }

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _loadedTabs.add(widget.initialIndex);
    if (_isAuthenticated) {
      _loadNotificationSummary();
      _loadSavedAddresses();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _detectCurrentLocationIfNeeded();
    });
  }

  Future<void> _detectCurrentLocationIfNeeded() async {
    if (_isDetectingLocation) return;
    if (mounted) {
      setState(() => _isDetectingLocation = true);
    }
    final outcome = await CurrentLocationService.instance
        .detectCurrentLocation(silent: true);
    if (!mounted) return;
    if (!outcome.isSuccess) {
      setState(() => _isDetectingLocation = false);
      return;
    }

    final detected = outcome.result!;
    // Like Zomato/Swiggy: if a saved address is right at the user's current
    // position (<= 300 m), select that saved address; otherwise use the live
    // GPS location automatically.
    Map<String, dynamic>? nearbySaved;
    double bestDist = 0.3;
    for (final a in _savedAddresses) {
      final lat = (a['latitude'] as num?)?.toDouble();
      final lng = (a['longitude'] as num?)?.toDouble();
      if (lat == null || lng == null || (lat == 0 && lng == 0)) continue;
      final d =
          haversineDistanceKm(detected.latitude, detected.longitude, lat, lng);
      if (d <= bestDist) {
        bestDist = d;
        nearbySaved = a;
      }
    }

    setState(() {
      _isDetectingLocation = false;
      if (nearbySaved != null) {
        _preferCurrentLocation = false;
        _selectedAddress = nearbySaved;
      } else {
        _preferCurrentLocation = true;
        _selectedAddress = detected.toAddressMap();
      }
      _addressSyncVersion++;
    });
  }

  @override
  void dispose() {
    _headerSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSavedAddresses({bool force = false}) async {
    if (!_isAuthenticated) return;
    try {
      final parsed = await DataSyncService.instance.fetchAddresses(
        GoAuthService.instance.apiClient,
        force: force,
      );
      if (!mounted) return;
      _applyAddresses(parsed, updateSyncCache: false, bumpSyncVersion: false);
    } catch (_) {}
  }

  void _applyAddresses(
    List<Map<String, dynamic>> parsed, {
    bool bumpSyncVersion = true,
    bool updateSyncCache = true,
  }) {
    final def = parsed.cast<Map<String, dynamic>?>().firstWhere(
          (a) => a?['is_default'] == true,
          orElse: () => parsed.isNotEmpty ? parsed.first : null,
        );
    if (updateSyncCache) {
      DataSyncService.instance.updateAddressesCache(parsed);
    }
    if (!mounted) return;
    final currentFallback = _selectedAddress?['is_current_location'] == true
        ? _selectedAddress
        : null;
    final nextSelected = (_preferCurrentLocation && currentFallback != null)
        ? currentFallback
        : (def ?? currentFallback);
    setState(() {
      _savedAddresses = parsed;
      _selectedAddress = nextSelected;
      if (bumpSyncVersion) {
        _addressSyncVersion++;
      }
    });
    if (nextSelected == null) {
      _detectCurrentLocationIfNeeded();
    }
  }

  String get _locationLabel {
    final addr = _selectedAddress;
    if (addr == null) return 'Set location';
    final isCurrent = addr['is_current_location'] == true;
    final label = addr['label']?.toString().trim() ?? '';
    final place = formatCompactPlaceLabel(addr);
    if (isCurrent) {
      if (place.isNotEmpty) return place;
      if (label.isNotEmpty) return label;
      final full = addr['full_address']?.toString().trim() ?? '';
      return full.isNotEmpty ? full : 'Current Location';
    }
    if (label.isNotEmpty && place.isNotEmpty) return '$label • $place';
    if (place.isNotEmpty) return place;
    if (label.isNotEmpty) return label;
    final full = addr['full_address']?.toString().trim() ?? '';
    return full.isNotEmpty ? full : 'Set location';
  }

  String get _contextualSearchHint {
    if (_currentIndex == 1 && _selectedCategory != null) {
      final catName = _selectedCategory!['name']?.toString() ?? 'category';
      return 'Search in $catName...';
    }
    if (_currentIndex == 2) {
      return 'Search services, products & orders...';
    }
    return 'Search services, products, categories & vendors...';
  }

  Future<void> _loadNotificationSummary({bool force = false}) async {
    if (!_isAuthenticated) return;
    try {
      final summary = await DataSyncService.instance.fetchNotificationSummary(
        GoAuthService.instance.apiClient,
        force: force,
      );
      if (mounted) {
        setState(() {
          _unreadNotifications =
              (summary['total_unread'] as num?)?.toInt() ?? 0;
        });
      }
    } catch (_) {}
  }

  Future<void> _selectTab(int idx) async {
    if (!_isAuthenticated && (idx == 2 || idx == 3 || idx == 4)) {
      final desc = idx == 2
          ? 'view your orders and bookings'
          : idx == 3
              ? 'access your account and saved addresses'
              : 'access the Provider Portal';
      final ok = await GuestAuthGuard.requireAuth(
        context,
        authService: _auth,
        actionDescription: desc,
      );
      if (!ok || !mounted) return;
    }
    if (!mounted) return;
    setState(() {
      _currentIndex = idx;
      _loadedTabs.add(idx);
    });
    _loadNotificationSummary();
    if (idx == 0 || idx == 3) {
      _loadSavedAddresses();
    }
  }

  void _navigateToExplore({Map<String, dynamic>? category, String? filter}) {
    if (!mounted) return;
    final isWide = MediaQuery.sizeOf(context).width >= 1024;
    if (!isWide) {
      _openExploreCatalogScreen(category: category, filter: filter);
      return;
    }
    setState(() {
      _selectedCategory = category;
      _exploreFilter = filter;
      _currentIndex = 1;
      _loadedTabs.add(1);
    });
    _loadNotificationSummary();
  }

  Future<void> _openExploreCatalogScreen({
    Map<String, dynamic>? category,
    String? filter,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (routeCtx) => Scaffold(
          backgroundColor: AppTheme.backgroundLight,
          appBar: AppBar(
            backgroundColor: AppTheme.surfaceWhite,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Container(height: 1, color: AppTheme.borderSubtle),
            ),
            title: Text(
              category?['name']?.toString() ?? 'Explore Catalog',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 16,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          body: CatalogBrowseScreen(
            isTabActive: true,
            initialCategory: category,
            scopeToInitialRoot: category != null,
            initialFilter: filter,
            onOrderPlaced: () {
              if (Navigator.of(routeCtx).canPop()) {
                Navigator.of(routeCtx).pop();
              }
              _selectTab(2);
            },
          ),
        ),
      ),
    );
    _loadNotificationSummary();
  }

  Future<void> _openProviderPortal() async {
    if (!_isAuthenticated) {
      final ok = await GuestAuthGuard.requireAuth(
        context,
        authService: _auth,
        actionDescription: 'register or manage your Provider Portal',
      );
      if (!ok || !mounted) return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const ProviderGateScreen(),
      ),
    );
    _loadNotificationSummary();
  }

  IAuthService get _auth => widget.authService ?? AuthService.instance;

  bool get _isAuthenticated => _auth.currentUser != null;

  void _openLoginScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LoginScreen(authService: _auth),
      ),
    );
  }

  Future<void> _handleLogout() async {
    if (_isLoggingOut) return;
    setState(() {
      _isLoggingOut = true;
    });

    try {
      DataSyncService.instance.clearSessionCache();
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
                isTabActive: _currentIndex == 0,
                onSelectCategory: (cat) => _openVendorDiscovery(category: cat),
                onSelectPopularService: (cat) =>
                    _openVendorDiscovery(category: cat),
                onNavigateToExplore: () => _navigateToExplore(),
                onOrderPlaced: () => _selectTab(2),
                selectedAddress: _selectedAddress,
                onOpenLocationSelector: _openLocationSelector,
                footer: isWide ? _buildDesktopFooter() : null,
              )
            : const SizedBox.shrink(),

        // Tab 1: Catalog Browse (Explore)
        _loadedTabs.contains(1)
            ? CatalogBrowseScreen(
                isTabActive: _currentIndex == 1,
                initialCategory: _selectedCategory,
                scopeToInitialRoot: _selectedCategory != null,
                initialFilter: _exploreFilter,
                onOrderPlaced: () => _selectTab(2),
                footer: isWide ? _buildDesktopFooter() : null,
              )
            : const SizedBox.shrink(),

        // Tab 2: Orders (Dual Perspective: My Orders & My Service Orders)
        _loadedTabs.contains(2)
            ? OrdersBookingsScreen(isTabActive: _currentIndex == 2)
            : const SizedBox.shrink(),

        // Tab 3: Account & Business (Profile, verification, and provider portal gate)
        _loadedTabs.contains(3)
            ? AccountScreen(
                isTabActive: _currentIndex == 3,
                authService: widget.authService,
                onNavigateToExplore: () => _navigateToExplore(),
                onNavigateToOrders: () => _selectTab(2),
                onNavigateToProvider: () =>
                    isWide ? _selectTab(4) : _openProviderPortal(),
                onLogout: _handleLogout,
                isLoggingOut: _isLoggingOut,
                addressSyncVersion: _addressSyncVersion,
                onAddressesUpdated: (parsed) => _applyAddresses(
                  parsed,
                  bumpSyncVersion: false,
                  updateSyncCache: false,
                ),
              )
            : const SizedBox.shrink(),

        // Screen 4: Provider Gate (Desktop embedded tab; mobile pushes full-screen route)
        isWide && _loadedTabs.contains(4)
            ? const ProviderGateScreen()
            : const SizedBox.shrink(),
      ],
    );

    final mobileNavIndex =
        (_currentIndex == 0 || _currentIndex == 2 || _currentIndex == 3)
            ? _currentIndex
            : 0;

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: isWide
          ? PreferredSize(
              preferredSize: const Size.fromHeight(68),
              child: _buildDesktopTopHeader(),
            )
          : (_currentIndex == 0 ? _buildMobileAppBar() : null),
      body: contentStack,
      bottomNavigationBar: isWide
          ? null
          : BottomNavigationBar(
              currentIndex: mobileNavIndex,
              onTap: (idx) {
                if (idx == 1) {
                  _openProviderPortal();
                  return;
                }
                _selectTab(idx);
              },
              selectedItemColor: AppTheme.black,
              unselectedItemColor: AppTheme.textSecondary,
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
                  icon: Icon(Icons.storefront_outlined),
                  activeIcon: Icon(Icons.storefront_rounded),
                  label: 'Provide',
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
    if (!_isAuthenticated) {
      final ok = await GuestAuthGuard.requireAuth(
        context,
        authService: _auth,
        actionDescription: 'view your notifications',
      );
      if (!ok || !mounted) return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const NotificationsScreen()),
    );
    _loadNotificationSummary();
  }

  Future<void> _openLocationSelector() async {
    if (!_isAuthenticated) {
      final chosen = await showGuestLocationPicker(
        context,
        initialAddress: _selectedAddress,
      );
      if (chosen != null && mounted) {
        setState(() {
          _selectedAddress = chosen;
          _addressSyncVersion++;
        });
      }
      return;
    }
    final isWide = MediaQuery.sizeOf(context).width >= 700;
    final sheet = SavedAddressSelectorSheet(
      apiClient: GoAuthService.instance.apiClient,
      initialAddresses: _savedAddresses,
      selectedAddressId: _selectedAddress?['id']?.toString(),
      onAddressesUpdated: (updated) {
        _preferCurrentLocation = false;
        _applyAddresses(updated);
      },
      onCurrentLocationSelected: (loc) {
        if (!mounted) return;
        setState(() {
          _preferCurrentLocation = true;
          _selectedAddress = loc;
          _addressSyncVersion++;
        });
      },
    );
    if (isWide) {
      showDialog(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          child: sheet,
        ),
      );
    } else {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: sheet,
        ),
      );
    }
  }

  void _openCartScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MultiVendorCartScreen(
          onBrowseCatalog: () => _selectTab(0),
        ),
      ),
    );
  }

  void _openVendorDiscovery({Map<String, dynamic>? category, String? query}) {
    final trimmedQuery = query?.trim();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VendorCatalogScreen(
          initialCategory: category,
          scopeToInitialCategory: category != null,
          initialQuery: (trimmedQuery != null && trimmedQuery.isNotEmpty)
              ? trimmedQuery
              : null,
          selectedAddress: _selectedAddress,
          savedAddresses: _savedAddresses,
          onAddressesUpdated: _applyAddresses,
          onOrderPlaced: () => _selectTab(2),
        ),
      ),
    );
  }

  void _openSearchModal([String? query]) {
    final q = (query ?? _headerSearchCtrl.text).trim();
    final isWide = MediaQuery.sizeOf(context).width >= 700;
    Map<String, dynamic>? selectedCat;
    String? selectedCatId;
    if (_currentIndex == 1 && _selectedCategory != null) {
      selectedCat = _selectedCategory;
      selectedCatId = _selectedCategory!['id']?.toString();
    }
    String latestQuery = q;
    final modal = CatalogSearchResultsSheet(
      apiClient: GoAuthService.instance.apiClient,
      initialQuery: q,
      categoryId: selectedCatId,
      selectedAddress: _selectedAddress,
      savedAddresses: _savedAddresses,
      onAddressesUpdated: _applyAddresses,
      onQueryChanged: (updatedQ) => latestQuery = updatedQ,
      onSelectCategory: (cat) => _openVendorDiscovery(category: cat),
      onSelectListing: _openListingDetailSheet,
      onSelectVendor: (vendor) {
        final vendorId = vendor['vendor_id']?.toString() ?? '';
        if (vendorId.isEmpty) return;
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => VendorListingsScreen(
              vendorId: vendorId,
              initialVendor: vendor,
              initialCategoryId: selectedCatId,
              initialCategoryName: selectedCat?['name']?.toString(),
              initialQuery: latestQuery.isNotEmpty ? latestQuery : null,
              selectedAddress: _selectedAddress,
              savedAddresses: _savedAddresses,
              onAddressesUpdated: _applyAddresses,
              onOrderPlaced: () => _selectTab(2),
            ),
          ),
        );
      },
      onViewAllVendors: (searchQ, _) => _openVendorDiscovery(
        category: selectedCat,
        query: searchQ,
      ),
    );
    if (isWide) {
      showDialog(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          child: modal,
        ),
      );
    } else {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => modal,
      );
    }
  }

  void _openListingDetailSheet(Map<String, dynamic> listing) {
    final (lat, lng) = ApiClient.extractAddressCoordinates(_selectedAddress);
    if (_isAuthenticated && (lat == null || lng == null)) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a saved delivery address first.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      _openLocationSelector();
      return;
    }
    if (listing['within_radius'] == false) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This offering is outside the vendor\'s delivery radius for your selected address.',
          ),
          backgroundColor: AppTheme.errorRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final type = listing['listing_type']?.toString().toLowerCase() ?? 'service';
    final isService = type.contains('service') || type == 'bookable_service';
    final isWide = MediaQuery.sizeOf(context).width >= 700;
    final sheetContent = isService
        ? ServiceBookingSheet(
            listing: listing,
            onBooked: () => _selectTab(2),
          )
        : ProductOrderSheet(
            listing: listing,
            onOrderPlaced: () {
              Navigator.pop(context);
              _selectTab(2);
            },
          );
    if (isWide) {
      showDialog(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 740),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Material(color: Colors.white, child: sheetContent),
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

  Widget _buildLocationPill({double? maxLabelWidth}) {
    return InkWell(
      key: const Key('header_location_selector'),
      onTap: _openLocationSelector,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        constraints: maxLabelWidth != null
            ? BoxConstraints(maxWidth: maxLabelWidth + 46)
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: AppTheme.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.location_on_rounded,
                size: 14, color: AppTheme.textSecondary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                _locationLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryGreenDark,
                ),
              ),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.keyboard_arrow_down_rounded,
                size: 15, color: AppTheme.primaryGreenDark),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileDropdown() {
    return PopupMenuButton<String>(
      key: const Key('header_profile_menu_button'),
      tooltip: 'Profile & Account',
      offset: const Offset(0, 44),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onSelected: (value) {
        if (value == 'account') {
          _selectTab(3);
        } else if (value == 'logout') {
          _handleLogout();
        }
      },
      itemBuilder: (context) => [
        const PopupMenuItem<String>(
          value: 'account',
          child: Row(
            children: [
              Icon(Icons.person_outline_rounded,
                  size: 18, color: AppTheme.primaryGreenDark),
              SizedBox(width: 10),
              Text('My Account', style: TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          key: const Key('home_logout_button'),
          value: 'logout',
          enabled: !_isLoggingOut,
          child: Row(
            children: [
              const Icon(Icons.logout_rounded,
                  key: Key('phase0_logout_button'),
                  size: 18,
                  color: AppTheme.errorRed),
              const SizedBox(width: 10),
              Text(
                _isLoggingOut ? 'Logging out...' : 'Logout',
                style: const TextStyle(
                  color: AppTheme.errorRed,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: _currentIndex == 3
              ? AppTheme.primaryGreen
              : AppTheme.primaryGreenLight,
          shape: BoxShape.circle,
          border: Border.all(
            color: AppTheme.borderSubtle,
          ),
        ),
        child: Icon(
          Icons.person_rounded,
          size: 20,
          color: _currentIndex == 3 ? Colors.white : AppTheme.primaryGreenDark,
        ),
      ),
    );
  }

  PreferredSizeWidget _buildMobileAppBar() {
    return AppBar(
      backgroundColor: AppTheme.surfaceWhite,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleSpacing: 12,
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: AppTheme.primaryGreenLight,
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            ),
            child: const Icon(
              Icons.home_work_rounded,
              size: 18,
              color: AppTheme.primaryGreen,
            ),
          ),
          const SizedBox(width: 6),
          const Text(
            'DODO',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 15,
              color: AppTheme.primaryGreen,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(child: _buildLocationPill()),
        ],
      ),
      centerTitle: false,
      actions: [
        ListenableBuilder(
          listenable: CartService.instance,
          builder: (context, _) {
            final count = CartService.instance.itemCount;
            return IconButton(
              visualDensity: VisualDensity.compact,
              icon: Badge(
                isLabelVisible: count > 0,
                label: Text('$count',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 10)),
                backgroundColor: AppTheme.primaryGreen,
                child: const Icon(Icons.shopping_cart_outlined,
                    color: AppTheme.primaryGreenDark),
              ),
              tooltip: 'My Cart',
              onPressed: _openCartScreen,
            );
          },
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          icon: Badge(
            isLabelVisible: _unreadNotifications > 0,
            label: Text('$_unreadNotifications',
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 10)),
            backgroundColor: AppTheme.errorRed,
            child: const Icon(Icons.notifications_none_rounded,
                color: AppTheme.primaryGreenDark),
          ),
          tooltip: 'Notifications',
          onPressed: _showNotificationsSheet,
        ),
        Padding(
          padding: const EdgeInsets.only(right: 10),
          child: _isAuthenticated
              ? _buildProfileDropdown()
              : TextButton.icon(
                  key: const Key('mobile_header_login_button'),
                  onPressed: _openLoginScreen,
                  icon: const Icon(Icons.person_outline_rounded, size: 16),
                  label: const Text(
                    'Login',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.black,
                    backgroundColor: AppTheme.surfaceMuted,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
        ),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(50),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: SizedBox(
            height: 40,
            child: TextField(
              controller: _headerSearchCtrl,
              textInputAction: TextInputAction.search,
              onSubmitted: _openSearchModal,
              decoration: InputDecoration(
                hintText: _contextualSearchHint,
                hintStyle:
                    const TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
                prefixIcon: const Icon(Icons.search_rounded,
                    size: 18, color: AppTheme.primaryGreen),
                filled: true,
                fillColor: AppTheme.backgroundLight,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: const BorderSide(color: AppTheme.borderSubtle),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: const BorderSide(color: AppTheme.borderSubtle),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: const BorderSide(color: AppTheme.primaryGreen),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopTopHeader() {
    return Container(
      height: 68,
      decoration: const BoxDecoration(
        color: AppTheme.surfaceWhite,
        border: Border(bottom: BorderSide(color: AppTheme.borderSubtle)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        children: [
          // Left: Brand Logo + Saved Location Selector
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
                    Icons.home_work_rounded,
                    size: 22,
                    color: AppTheme.primaryGreen,
                  ),
                ),
                const SizedBox(width: 10),
                const Text(
                  'DODO Universe',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    letterSpacing: -0.3,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          _buildLocationPill(maxLabelWidth: 230),
          const SizedBox(width: 20),

          // Center: Contextual Pill Search Bar
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: SizedBox(
                  height: 42,
                  child: TextField(
                    key: const Key('desktop_header_search'),
                    controller: _headerSearchCtrl,
                    textInputAction: TextInputAction.search,
                    onSubmitted: _openSearchModal,
                    decoration: InputDecoration(
                      hintText: _contextualSearchHint,
                      hintStyle: const TextStyle(
                          fontSize: 13, color: AppTheme.textMuted),
                      prefixIcon: const Icon(Icons.search_rounded,
                          size: 20, color: AppTheme.primaryGreen),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.arrow_forward_rounded,
                            size: 18, color: AppTheme.primaryGreenDark),
                        tooltip: 'Search Catalog',
                        onPressed: () => _openSearchModal(),
                      ),
                      filled: true,
                      fillColor: AppTheme.backgroundLight,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 0),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide:
                            const BorderSide(color: AppTheme.borderSubtle),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide:
                            const BorderSide(color: AppTheme.borderSubtle),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(
                            color: AppTheme.primaryGreen, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),

          // Right: Orders, Provider Portal CTA, Notifications, Cart, Profile Dropdown
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildDesktopNavItem(
                  title: 'Orders', icon: Icons.receipt_long_rounded, index: 2),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: () => _selectTab(4),
                icon: const Icon(Icons.storefront_rounded, size: 16),
                label: const Text('Provider Portal',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _currentIndex == 4
                      ? AppTheme.primaryGreenDark
                      : AppTheme.primaryGreen,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                key: const Key('header_notifications_button'),
                icon: Badge(
                  isLabelVisible: _unreadNotifications > 0,
                  label: Text('$_unreadNotifications',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 10)),
                  backgroundColor: AppTheme.errorRed,
                  child: const Icon(Icons.notifications_none_rounded,
                      color: AppTheme.textSecondary),
                ),
                tooltip: 'Notifications',
                onPressed: _showNotificationsSheet,
              ),
              ListenableBuilder(
                listenable: CartService.instance,
                builder: (context, _) {
                  final count = CartService.instance.itemCount;
                  return IconButton(
                    key: const Key('header_cart_button'),
                    onPressed: _openCartScreen,
                    tooltip: 'My Cart',
                    icon: Badge(
                      isLabelVisible: count > 0,
                      label: Text('$count',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 10)),
                      backgroundColor: AppTheme.primaryGreen,
                      child: const Icon(Icons.shopping_cart_outlined,
                          color: AppTheme.textSecondary),
                    ),
                  );
                },
              ),
              const SizedBox(width: 6),
              if (_isAuthenticated)
                _buildProfileDropdown()
              else
                OutlinedButton.icon(
                  key: const Key('header_login_button'),
                  onPressed: _openLoginScreen,
                  icon: const Icon(Icons.person_outline_rounded, size: 16),
                  label: const Text(
                    'Login',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.black,
                    side: const BorderSide(color: AppTheme.borderFocused),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
            ],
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
    final fgColor = isSelected ? AppTheme.white : AppTheme.black;
    final iconWidget = badgeCount > 0
        ? Badge(
            label: Text(
              '$badgeCount',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: isSelected ? AppTheme.black : AppTheme.white,
              ),
            ),
            backgroundColor: isSelected ? AppTheme.white : AppTheme.black,
            child: Icon(
              icon,
              size: 16,
              color: fgColor,
            ),
          )
        : Icon(
            icon,
            size: 16,
            color: fgColor,
          );

    return TextButton.icon(
      onPressed: () => _selectTab(index),
      icon: iconWidget,
      label: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          color: fgColor,
        ),
      ),
      style: TextButton.styleFrom(
        backgroundColor: isSelected ? AppTheme.black : AppTheme.white,
        foregroundColor: fgColor,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
        ),
      ),
    );
  }

  Widget _buildDesktopFooter() {
    return MarketplaceFooter(
      onExploreMaterials: () => _navigateToExplore(filter: 'product'),
      onExploreServices: () => _navigateToExplore(filter: 'service'),
      onExploreCategories: () => _navigateToExplore(filter: 'all'),
      onMyOrders: () => _selectTab(2),
      onMyAccount: () => _selectTab(3),
      onBecomeProvider: () => _selectTab(4),
    );
  }
}

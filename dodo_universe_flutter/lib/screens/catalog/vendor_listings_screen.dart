import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/auth/guest_auth_guard.dart';
import '../../core/catalog/vendor_category_tree.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/category_visuals.dart';
import '../../core/widgets/header_location_and_search.dart';
import 'product_order_sheet.dart';
import 'service_booking_sheet.dart';

/// Displays the selected business profile and its COMPLETE active, approved,
/// available catalogue (backend-enforced by vendor_id), preserving any initial
/// search term or category as a toggleable filter and gating ordering/booking
/// strictly by saved-address verification & approved delivery radius.
class VendorListingsScreen extends StatefulWidget {
  final ApiClient? apiClient;
  final String vendorId;
  final Map<String, dynamic>? initialVendor;
  final String? initialCategoryId;
  final String? initialCategoryName;
  final String? initialQuery;
  final Map<String, dynamic>? selectedAddress;
  final List<Map<String, dynamic>> savedAddresses;
  final ValueChanged<List<Map<String, dynamic>>>? onAddressesUpdated;
  final VoidCallback onOrderPlaced;

  const VendorListingsScreen({
    super.key,
    this.apiClient,
    required this.vendorId,
    this.initialVendor,
    this.initialCategoryId,
    this.initialCategoryName,
    this.initialQuery,
    this.selectedAddress,
    this.savedAddresses = const [],
    this.onAddressesUpdated,
    required this.onOrderPlaced,
  });

  @override
  State<VendorListingsScreen> createState() => _VendorListingsScreenState();
}

class _VendorListingsScreenState extends State<VendorListingsScreen>
    with AutoRefreshMixin<VendorListingsScreen> {
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  bool _hasLoadedOnce = false;
  String? _error;

  @override
  Set<SyncTopic> get syncTopics =>
      const {SyncTopic.catalog, SyncTopic.addresses};

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadCatalogue(silent: silent);

  Map<String, dynamic>? _activeAddress;
  late List<Map<String, dynamic>> _savedAddresses;

  Map<String, dynamic> _vendor = {};
  bool _locationVerified = false;
  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _vendorCategories = [];
  List<Map<String, dynamic>> _listings = [];
  Set<String> _matchedListingIds = {};
  Set<String> _matchedVendorCategoryIds = {};

  bool _onlyMatched = false;
  String? _selectedCategoryId;
  String? _selectedVendorCategoryId;
  String _localQuery = '';

  @override
  void initState() {
    super.initState();
    _vendor = Map<String, dynamic>.from(widget.initialVendor ?? const {});
    _activeAddress = widget.selectedAddress;
    _savedAddresses = List<Map<String, dynamic>>.from(widget.savedAddresses);
    _loadCatalogue(isInitial: true);
  }

  @override
  void didUpdateWidget(covariant VendorListingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.vendorId != oldWidget.vendorId ||
        widget.selectedAddress != oldWidget.selectedAddress) {
      _activeAddress = widget.selectedAddress;
      _loadCatalogue(isInitial: widget.vendorId != oldWidget.vendorId);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCatalogue({
    bool isInitial = false,
    bool silent = false,
  }) async {
    if (!silent && !_hasLoadedOnce) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final (lat, lng) = ApiClient.extractAddressCoordinates(_activeAddress);
      final raw = await _api.getVendorPublicCatalogue(
        widget.vendorId,
        categoryId: widget.initialCategoryId,
        query: widget.initialQuery,
        lat: lat,
        lng: lng,
      );
      if (!mounted) return;

      final data = raw is Map<String, dynamic> ? raw : <String, dynamic>{};
      final vendorMap = data['vendor'] is Map
          ? Map<String, dynamic>.from(data['vendor'] as Map)
          : Map<String, dynamic>.from(_vendor);
      final cats = (data['categories'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final vendorCats = (data['vendor_categories'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final listings = (data['listings'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((l) => l['vendor_id']?.toString() == widget.vendorId)
          .toList();
      final matchedIds = (data['matched_listing_ids'] as List? ?? [])
          .map((e) => e.toString())
          .toSet();
      final matchedVendorCatIds =
          (data['matched_vendor_category_ids'] as List? ?? [])
              .map((e) => e.toString())
              .toSet();

      setState(() {
        _vendor = vendorMap;
        _locationVerified = data['location_verified'] == true;
        _categories = cats;
        _vendorCategories = vendorCats;
        _listings = listings;
        _matchedListingIds = matchedIds;
        _matchedVendorCategoryIds = matchedVendorCatIds;
        if (isInitial &&
            matchedIds.isNotEmpty &&
            ((widget.initialQuery?.trim().isNotEmpty ?? false) ||
                (widget.initialCategoryId?.trim().isNotEmpty ?? false))) {
          _onlyMatched = true;
        }
        _hasLoadedOnce = true;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (!silent || !_hasLoadedOnce) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  Future<void> _openAddressPicker() async {
    if (!GuestAuthGuard.isAuthenticated()) {
      final ok = await GuestAuthGuard.requireAuth(
        context,
        actionDescription: 'select a saved delivery address',
      );
      if (!ok || !mounted) return;
    }
    final isWide = MediaQuery.sizeOf(context).width >= 700;
    final sheet = SavedAddressSelectorSheet(
      apiClient: _api,
      initialAddresses: _savedAddresses,
      selectedAddressId: _activeAddress?['id']?.toString(),
      onAddressesUpdated: (updated) {
        final def = updated.cast<Map<String, dynamic>?>().firstWhere(
              (a) => a?['is_default'] == true,
              orElse: () => updated.isNotEmpty ? updated.first : null,
            );
        if (mounted) {
          setState(() {
            _savedAddresses = updated;
            _activeAddress = def;
          });
        }
        widget.onAddressesUpdated?.call(updated);
        _loadCatalogue();
      },
    );
    if (isWide) {
      await showDialog(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          child: sheet,
        ),
      );
    } else {
      await showModalBottomSheet(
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

  bool get _vendorWithinRadius =>
      _locationVerified && _vendor['within_radius'] == true;

  bool _isListingOutOfStock(Map<String, dynamic> item) {
    final type =
        item['listing_type']?.toString().toLowerCase() ?? 'direct_order';
    final isService = type.contains('service') || type == 'bookable_service';
    if (isService) return false;
    final mode = (item['stock_tracking_mode']?.toString().trim() ?? '');
    final effMode = mode.isNotEmpty
        ? mode
        : ((type == 'appointment_booking' || type == 'direct_enquiry')
            ? 'untracked'
            : 'tracked');
    if (effMode != 'tracked') return false;
    final stock = (item['available_stock'] as num?)?.toDouble();
    return stock == null || stock <= 0;
  }

  bool _canOrderListing(Map<String, dynamic> item) {
    if (!_locationVerified) return false;
    if (_vendor['within_radius'] == false) return false;
    if (item['within_radius'] == false) return false;
    if (_isListingOutOfStock(item)) return false;
    return true;
  }

  void _openListingSheet(Map<String, dynamic> listing) {
    final isAuth = GuestAuthGuard.isAuthenticated();
    if (isAuth && !_locationVerified) {
      _openAddressPicker();
      return;
    }
    if (isAuth && !_canOrderListing(listing)) return;

    final type = listing['listing_type']?.toString().toLowerCase() ?? 'service';
    final isService = type.contains('service') || type == 'bookable_service';
    final isWide = MediaQuery.sizeOf(context).width >= 700;

    final vendorDist = (_vendor['distance_km'] as num?)?.toDouble();
    final sheetListing =
        (vendorDist != null && vendorDist > 0 && listing['distance_km'] == null)
            ? <String, dynamic>{...listing, 'distance_km': vendorDist}
            : listing;

    final sheetContent = isService
        ? ServiceBookingSheet(
            listing: sheetListing,
            onBooked: widget.onOrderPlaced,
          )
        : ProductOrderSheet(
            listing: sheetListing,
            onOrderPlaced: () {
              Navigator.pop(context);
              widget.onOrderPlaced();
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

  List<Map<String, dynamic>> get _visibleListings {
    final q = _localQuery.toLowerCase();
    Set<String>? allowedVendorCatIds;
    if (_selectedVendorCategoryId != null &&
        _selectedVendorCategoryId != '__ungrouped__') {
      allowedVendorCatIds = collectVendorCategorySubtreeIds(
          _vendorCategories, _selectedVendorCategoryId!);
    }

    return _listings.where((item) {
      final id = item['id']?.toString() ?? '';
      if (_onlyMatched && !_matchedListingIds.contains(id)) {
        return false;
      }
      if (_selectedCategoryId != null &&
          item['category_id']?.toString() != _selectedCategoryId) {
        return false;
      }
      if (_selectedVendorCategoryId == '__ungrouped__') {
        final vcid = item['vendor_category_id']?.toString() ?? '';
        if (vcid.isNotEmpty) return false;
      } else if (allowedVendorCatIds != null) {
        final vcid = item['vendor_category_id']?.toString() ?? '';
        if (!allowedVendorCatIds.contains(vcid)) return false;
      }
      if (q.isNotEmpty) {
        final title = item['title']?.toString().toLowerCase() ?? '';
        final cat = item['category_name']?.toString().toLowerCase() ?? '';
        final vCatPath =
            item['vendor_category_path']?.toString().toLowerCase() ?? '';
        final vCatName =
            item['vendor_category_name']?.toString().toLowerCase() ?? '';
        final desc = item['description']?.toString().toLowerCase() ?? '';
        if (!title.contains(q) &&
            !cat.contains(q) &&
            !vCatPath.contains(q) &&
            !vCatName.contains(q) &&
            !desc.contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  Widget _buildVendorProfileHeader() {
    final name = _vendor['business_name']?.toString() ?? 'Approved Business';
    final type = _vendor['business_type']?.toString().trim() ?? '';
    final city = _vendor['city']?.toString().trim() ?? '';
    final logoUrl = _vendor['logo_url']?.toString().trim() ?? '';
    final covRad = (_vendor['coverage_radius_km'] as num?)?.toDouble();
    final dist = (_vendor['distance_km'] as num?)?.toDouble();

    final addrLabel = _activeAddress?['label']?.toString().trim() ?? '';
    final addrCity = _activeAddress?['city']?.toString().trim() ?? '';
    final addrSummary = [
      if (addrLabel.isNotEmpty) addrLabel,
      if (addrCity.isNotEmpty) addrCity
    ].join(' • ');

    final Color bannerBg;
    final Color bannerBorder;
    final Color bannerText;
    final IconData bannerIcon;
    final String bannerMsg;

    if (!_locationVerified) {
      bannerBg = AppTheme.warningBg;
      bannerBorder = AppTheme.warningBorder;
      bannerText = AppTheme.warningAmber;
      bannerIcon = Icons.location_searching_rounded;
      bannerMsg =
          'Delivery availability unverified. Select a saved address with map location to order or book.';
    } else if (_vendorWithinRadius) {
      bannerBg = AppTheme.successBg;
      bannerBorder = AppTheme.successBorder;
      bannerText = AppTheme.successGreen;
      bannerIcon = Icons.verified_rounded;
      final distPart = dist != null ? '${dist.toStringAsFixed(1)} km away' : '';
      final radPart = covRad != null
          ? 'within ${covRad.toStringAsFixed(0)} km delivery radius'
          : 'within approved radius';
      bannerMsg = [
        'Delivers to ${addrSummary.isNotEmpty ? addrSummary : "selected address"}',
        if (distPart.isNotEmpty) distPart,
        radPart,
      ].join(' • ');
    } else {
      bannerBg = AppTheme.errorBg;
      bannerBorder = AppTheme.errorBorder;
      bannerText = AppTheme.errorRed;
      bannerIcon = Icons.block_rounded;
      final distPart = dist != null ? '${dist.toStringAsFixed(1)} km away' : '';
      final radPart = covRad != null
          ? 'exceeds approved ${covRad.toStringAsFixed(0)} km radius'
          : 'outside approved radius';
      bannerMsg = [
        'Ordering & booking unavailable for ${addrSummary.isNotEmpty ? addrSummary : "selected address"}',
        if (distPart.isNotEmpty) distPart,
        radPart,
      ].join(' • ');
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              logoUrl.startsWith('http')
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.network(
                        logoUrl,
                        width: 60,
                        height: 60,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            color: AppTheme.primaryGreenLight,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(Icons.storefront_rounded,
                              size: 30, color: AppTheme.primaryGreenDark),
                        ),
                      ),
                    )
                  : Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: AppTheme.primaryGreenLight,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(Icons.storefront_rounded,
                          size: 30, color: AppTheme.primaryGreenDark),
                    ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (city.isNotEmpty) city,
                        if (type.isNotEmpty) type.replaceAll('_', ' '),
                        '${_listings.length} ${_listings.length == 1 ? "offering" : "offerings"}',
                        if (covRad != null && covRad > 0)
                          'Up to ${covRad.toStringAsFixed(0)} km radius',
                      ].join(' • '),
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: bannerBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: bannerBorder),
            ),
            child: Row(
              children: [
                Icon(bannerIcon, size: 18, color: bannerText),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    bannerMsg,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: bannerText,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _openAddressPicker,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.primaryGreenDark,
                    side: const BorderSide(color: AppTheme.primaryGreen),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    _locationVerified ? 'Change' : 'Verify Address',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openStoreFilterSheet(String matchLabel) {
    final isWide = MediaQuery.sizeOf(context).width >= 700;

    Widget buildBody(
      BuildContext sheetCtx,
      void Function(void Function()) modalSetState,
    ) {
      return Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Filter Offerings',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                if (_onlyMatched ||
                    _selectedCategoryId != null ||
                    _selectedVendorCategoryId != null)
                  TextButton(
                    onPressed: () {
                      setState(() {
                        _onlyMatched = false;
                        _selectedCategoryId = null;
                        _selectedVendorCategoryId = null;
                      });
                      modalSetState(() {});
                      Navigator.of(sheetCtx).pop();
                    },
                    child: const Text('Reset'),
                  ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => Navigator.of(sheetCtx).pop(),
                ),
              ],
            ),
            const Divider(color: AppTheme.borderSubtle),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_matchedListingIds.isNotEmpty)
                  ChoiceChip(
                    label: Text(matchLabel),
                    selected: _onlyMatched,
                    selectedColor: AppTheme.primaryGreen,
                    backgroundColor: AppTheme.surfaceWhite,
                    labelStyle: TextStyle(
                      color: _onlyMatched ? Colors.white : AppTheme.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                    ),
                    onSelected: (_) {
                      setState(() {
                        _onlyMatched = true;
                        _selectedCategoryId = null;
                        _selectedVendorCategoryId = null;
                      });
                      modalSetState(() {});
                      Navigator.of(sheetCtx).pop();
                    },
                  ),
                ChoiceChip(
                  label: Text('All Offerings (${_listings.length})'),
                  selected: !_onlyMatched &&
                      _selectedCategoryId == null &&
                      _selectedVendorCategoryId == null,
                  selectedColor: AppTheme.primaryGreen,
                  backgroundColor: AppTheme.surfaceWhite,
                  labelStyle: TextStyle(
                    color: (!_onlyMatched &&
                            _selectedCategoryId == null &&
                            _selectedVendorCategoryId == null)
                        ? Colors.white
                        : AppTheme.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                  onSelected: (_) {
                    setState(() {
                      _onlyMatched = false;
                      _selectedCategoryId = null;
                      _selectedVendorCategoryId = null;
                    });
                    modalSetState(() {});
                    Navigator.of(sheetCtx).pop();
                  },
                ),
                ..._categories.map((cat) {
                  final cid = cat['id']?.toString() ?? '';
                  final cname = cat['name']?.toString() ?? 'Category';
                  final selected = !_onlyMatched && _selectedCategoryId == cid;
                  return ChoiceChip(
                    label: Text(cname),
                    selected: selected,
                    selectedColor: AppTheme.primaryGreen,
                    backgroundColor: AppTheme.surfaceWhite,
                    labelStyle: TextStyle(
                      color: selected ? Colors.white : AppTheme.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                    ),
                    onSelected: (_) {
                      setState(() {
                        _onlyMatched = false;
                        _selectedCategoryId = selected ? null : cid;
                      });
                      modalSetState(() {});
                      Navigator.of(sheetCtx).pop();
                    },
                  );
                }),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    }

    if (isWide) {
      showDialog<void>(
        context: context,
        builder: (dialogCtx) => Dialog(
          backgroundColor: AppTheme.surfaceWhite,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: StatefulBuilder(
              builder: (ctx, modalSetState) => SingleChildScrollView(
                child: buildBody(ctx, modalSetState),
              ),
            ),
          ),
        ),
      );
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => StatefulBuilder(
        builder: (ctx, modalSetState) => SafeArea(
          child: SingleChildScrollView(
            child: buildBody(ctx, modalSetState),
          ),
        ),
      ),
    );
  }

  Widget _buildFiltersRow() {
    final initQuery = widget.initialQuery?.trim() ?? '';
    final initCatName = widget.initialCategoryName?.trim() ?? '';
    final matchLabel = initQuery.isNotEmpty
        ? 'Matching "$initQuery" (${_matchedListingIds.length})'
        : (initCatName.isNotEmpty
            ? '$initCatName (${_matchedListingIds.length})'
            : 'Matched (${_matchedListingIds.length})');

    final hasActiveFilter = _onlyMatched || _selectedCategoryId != null;
    String? activeFilterLabel;
    if (_selectedCategoryId != null) {
      final matchedCat = _categories.cast<Map<String, dynamic>?>().firstWhere(
            (c) => c?['id']?.toString() == _selectedCategoryId,
            orElse: () => null,
          );
      activeFilterLabel = matchedCat?['name']?.toString();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _localQuery = v.trim()),
                decoration: InputDecoration(
                  hintText:
                      'Search inside ${_vendor['business_name'] ?? "this business"}...',
                  prefixIcon: const Icon(Icons.search_rounded,
                      color: AppTheme.primaryGreen),
                  suffixIcon: _localQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _localQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: AppTheme.surfaceWhite,
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: AppTheme.borderSubtle),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: AppTheme.borderSubtle),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.filter_list_rounded, size: 17),
              label: Text(
                hasActiveFilter ? 'Filter (1)' : 'Filter',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.textPrimary,
                backgroundColor: hasActiveFilter
                    ? AppTheme.primaryGreenLight
                    : AppTheme.surfaceWhite,
                side: BorderSide(
                  color: hasActiveFilter
                      ? AppTheme.primaryGreen
                      : AppTheme.borderSubtle,
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => _openStoreFilterSheet(matchLabel),
            ),
          ],
        ),
        if (activeFilterLabel != null && activeFilterLabel.isNotEmpty) ...[
          const SizedBox(height: 8),
          InputChip(
            label: Text(
              activeFilterLabel,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.primaryGreenDark,
              ),
            ),
            backgroundColor: AppTheme.primaryGreenLight,
            deleteIconColor: AppTheme.primaryGreenDark,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            side: BorderSide.none,
            onDeleted: () => setState(() => _selectedCategoryId = null),
          ),
        ],
        if (_vendorCategories.isNotEmpty) ...[
          const SizedBox(height: 10),
          _buildVendorCategoryNavigator(),
        ],
      ],
    );
  }

  Widget _buildVendorCategoryNavigator() {
    final options = buildVendorCategoryOptions(_vendorCategories);
    final byId = {for (final o in options) o.id: o};
    final selectedNode = (_selectedVendorCategoryId != null &&
            _selectedVendorCategoryId != '__ungrouped__')
        ? byId[_selectedVendorCategoryId]
        : null;

    // Breadcrumb trail from root down to selected vendor category
    final breadcrumbs = <VendorCategoryOption>[];
    var curr = selectedNode;
    final seen = <String>{};
    while (curr != null && seen.add(curr.id)) {
      breadcrumbs.insert(0, curr);
      final pid = curr.parentId;
      curr = (pid != null && pid.isNotEmpty) ? byId[pid] : null;
    }

    // Immediate children to show at current drill-down depth (or root groups)
    final currentParentId = selectedNode?.id;
    final childLevelNodes = options.where((o) {
      if (currentParentId == null) {
        return o.parentId == null ||
            o.parentId!.isEmpty ||
            !byId.containsKey(o.parentId);
      }
      return o.parentId == currentParentId;
    }).toList();

    final hasUngrouped = _listings.any(
      (l) => (l['vendor_category_id']?.toString() ?? '').isEmpty,
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.account_tree_outlined,
                  size: 16, color: AppTheme.primaryGreenDark),
              const SizedBox(width: 6),
              const Text(
                'Browse Seller Categories',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
              if (breadcrumbs.isNotEmpty) ...[
                const Spacer(),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () =>
                      setState(() => _selectedVendorCategoryId = null),
                  child:
                      const Text('All Groups', style: TextStyle(fontSize: 12)),
                ),
              ],
            ],
          ),
          if (breadcrumbs.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                InkWell(
                  onTap: () => setState(() => _selectedVendorCategoryId = null),
                  child: const Text(
                    'All',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.primaryGreenDark,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                for (var i = 0; i < breadcrumbs.length; i++) ...[
                  const Icon(Icons.chevron_right_rounded,
                      size: 15, color: AppTheme.textSecondary),
                  InkWell(
                    onTap: () => setState(
                        () => _selectedVendorCategoryId = breadcrumbs[i].id),
                    child: Text(
                      breadcrumbs[i].name,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: i == breadcrumbs.length - 1
                            ? FontWeight.w700
                            : FontWeight.w600,
                        color: i == breadcrumbs.length - 1
                            ? AppTheme.textPrimary
                            : AppTheme.primaryGreenDark,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
          if (childLevelNodes.isNotEmpty ||
              (currentParentId == null && hasUngrouped)) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ...childLevelNodes.map((node) {
                  final subtreeIds = collectVendorCategorySubtreeIds(
                      _vendorCategories, node.id);
                  final count = _listings
                      .where((l) => subtreeIds
                          .contains(l['vendor_category_id']?.toString() ?? ''))
                      .length;
                  final isMatchedNode =
                      _matchedVendorCategoryIds.contains(node.id);
                  final selected = _selectedVendorCategoryId == node.id;
                  return ChoiceChip(
                    label:
                        Text(count > 0 ? '${node.name} ($count)' : node.name),
                    selected: selected,
                    selectedColor: AppTheme.primaryGreen,
                    backgroundColor: isMatchedNode
                        ? AppTheme.primaryGreenLight
                        : AppTheme.backgroundLight,
                    labelStyle: TextStyle(
                      color: selected ? Colors.white : AppTheme.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                    onSelected: (_) => setState(() {
                      _onlyMatched = false;
                      _selectedVendorCategoryId = node.id;
                    }),
                  );
                }),
                if (currentParentId == null && hasUngrouped)
                  ChoiceChip(
                    label: const Text('Other Offerings'),
                    selected: _selectedVendorCategoryId == '__ungrouped__',
                    selectedColor: AppTheme.primaryGreen,
                    backgroundColor: AppTheme.backgroundLight,
                    labelStyle: TextStyle(
                      color: _selectedVendorCategoryId == '__ungrouped__'
                          ? Colors.white
                          : AppTheme.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                    onSelected: (_) => setState(() {
                      _onlyMatched = false;
                      _selectedVendorCategoryId =
                          _selectedVendorCategoryId == '__ungrouped__'
                              ? null
                              : '__ungrouped__';
                    }),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildListingCard(Map<String, dynamic> item) {
    final title = item['title']?.toString() ?? 'Listing';
    final catName = item['category_name']?.toString() ?? '';
    final type =
        item['listing_type']?.toString().toLowerCase() ?? 'direct_order';
    final isService = type.contains('service') || type == 'bookable_service';
    final finP = (item['final_price'] as num?)?.toDouble();
    final regP = (item['regular_price'] as num?)?.toDouble();
    final uPrice = (item['unit_price'] as num?)?.toDouble() ?? 0;
    final price = finP ?? regP ?? uPrice;
    final unit = item['pricing_unit']?.toString().trim() ?? 'unit';
    final moq = (item['min_order_quantity'] as num?)?.toDouble() ?? 0;
    final stock = (item['available_stock'] as num?)?.toDouble();
    final stockMode = (item['stock_tracking_mode']?.toString().trim() ?? '');
    final effMode = stockMode.isNotEmpty
        ? stockMode
        : ((type == 'appointment_booking' ||
                type == 'direct_enquiry' ||
                isService)
            ? 'untracked'
            : 'tracked');
    final availStatus =
        item['availability_status']?.toString().toLowerCase() ?? '';
    final availLabel = item['availability_label']?.toString().trim() ?? '';
    final hasTrans = item['has_transportation'] == true;
    final transFee = (item['transportation_fee'] as num?)?.toDouble() ?? 0;
    final effRad = (item['effective_radius_km'] as num?)?.toDouble();
    final isMatched = _matchedListingIds.contains(item['id']?.toString() ?? '');
    final isOutOfStock = _isListingOutOfStock(item);

    final canOrder = _canOrderListing(item);
    final String buttonLabel;
    if (!_locationVerified) {
      buttonLabel = 'Verify Address';
    } else if (isOutOfStock) {
      buttonLabel = stock == null ? 'Stock Not Updated' : 'Out of Stock';
    } else if (!canOrder) {
      buttonLabel = 'Unavailable for Address';
    } else {
      buttonLabel = isService ? 'Book' : 'Add';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppTheme.black,
          width: isMatched ? 2.0 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CategoryVisuals.buildThumbnail(
                item: item,
                fallbackTitle: title,
                size: 76,
                borderRadius: BorderRadius.circular(10),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        if (isMatched)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryGreenLight,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'Match',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryGreenDark,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (catName.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        catName,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                    if ((item['vendor_category_path'] ??
                                item['vendor_category_name'])
                            ?.toString()
                            .trim()
                            .isNotEmpty ==
                        true) ...[
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryGreenLight,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          (item['vendor_category_path'] ??
                                  item['vendor_category_name'])
                              .toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.primaryGreenDark,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      price > 0
                          ? '₹${price.toStringAsFixed(0)} / $unit'
                          : 'Price on request',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15.5,
                        color: AppTheme.primaryGreenDark,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (moq > 0)
                _metaChip('Min Qty: ${moq.toStringAsFixed(0)} $unit'),
              if (availLabel.isNotEmpty)
                _metaChip(availLabel)
              else if (!isService && effMode == 'unlimited')
                _metaChip('Available (Made to Order)')
              else if (!isService && effMode == 'tracked' && stock == null)
                _metaChip('Stock Not Updated')
              else if (!isService && effMode == 'tracked' && stock! <= 0)
                _metaChip('Out of Stock')
              else if (!isService && effMode == 'tracked' && stock != null)
                _metaChip(availStatus == 'low_stock'
                    ? 'Only ${stock.toStringAsFixed(0)} left'
                    : 'In Stock – ${stock.toStringAsFixed(0)} $unit'),
              if (hasTrans)
                _metaChip(transFee > 0
                    ? 'Delivery Fee: ₹${transFee.toStringAsFixed(0)}'
                    : 'Delivery Available'),
              if (effRad != null && effRad > 0)
                _metaChip('Radius: ${effRad.toStringAsFixed(0)} km'),
            ],
          ),
          const Spacer(),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: (!_locationVerified || canOrder)
                  ? () => _openListingSheet(item)
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    (!_locationVerified) ? AppTheme.white : AppTheme.black,
                foregroundColor:
                    (!_locationVerified) ? AppTheme.black : AppTheme.white,
                disabledBackgroundColor: AppTheme.white,
                disabledForegroundColor: AppTheme.black,
                elevation: 0,
                side: const BorderSide(color: AppTheme.black),
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                buttonLabel,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _metaChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppTheme.backgroundLight,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: AppTheme.textSecondary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visibleListings;

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppTheme.surfaceWhite,
        foregroundColor: AppTheme.textPrimary,
        elevation: 0,
        title: Text(
          (widget.initialCategoryName?.trim().isNotEmpty ?? false)
              ? '${_vendor['business_name']?.toString() ?? 'Business Catalogue'} – ${widget.initialCategoryName!.trim()}'
              : (_vendor['business_name']?.toString() ?? 'Business Catalogue'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppTheme.borderSubtle),
        ),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.primaryGreen),
            )
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppTheme.errorRed),
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: _loadCatalogue,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryGreen,
                            foregroundColor: Colors.white,
                          ),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  color: AppTheme.primaryGreen,
                  onRefresh: () => _loadCatalogue(silent: true),
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: ResponsiveContainer(
                      maxWidth: 1240,
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildVendorProfileHeader(),
                          const SizedBox(height: 16),
                          _buildFiltersRow(),
                          const SizedBox(height: 16),
                          if (visible.isEmpty)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(28),
                              decoration: BoxDecoration(
                                color: AppTheme.surfaceWhite,
                                borderRadius: BorderRadius.circular(14),
                                border:
                                    Border.all(color: AppTheme.borderSubtle),
                              ),
                              child: Center(
                                child: Column(
                                  children: [
                                    const Text(
                                      'No matching offerings found for this filter.',
                                      style: TextStyle(
                                          color: AppTheme.textSecondary),
                                    ),
                                    if (_onlyMatched ||
                                        _selectedCategoryId != null ||
                                        _selectedVendorCategoryId != null ||
                                        _localQuery.isNotEmpty) ...[
                                      const SizedBox(height: 10),
                                      TextButton(
                                        onPressed: () {
                                          _searchCtrl.clear();
                                          setState(() {
                                            _onlyMatched = false;
                                            _selectedCategoryId = null;
                                            _selectedVendorCategoryId = null;
                                            _localQuery = '';
                                          });
                                        },
                                        child: const Text('Show All Offerings'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            )
                          else
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final cols =
                                    constraints.maxWidth >= 900 ? 2 : 1;
                                return GridView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: visible.length,
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: cols,
                                    crossAxisSpacing: 14,
                                    mainAxisSpacing: 14,
                                    mainAxisExtent: 258,
                                  ),
                                  itemBuilder: (_, i) =>
                                      _buildListingCard(visible[i]),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
    );
  }
}

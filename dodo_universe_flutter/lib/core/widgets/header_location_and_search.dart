import 'package:flutter/material.dart';
import '../api/api_client.dart';
import '../location/current_location_service.dart';
import '../location/external_map_launcher.dart';
import '../sync/data_sync_service.dart';
import '../theme/app_theme.dart';
import 'category_visuals.dart';
import 'empty_state_view.dart';
import 'shared_location_picker.dart';

/// Displays the customer's real saved addresses from the Go backend, allows
/// switching the default delivery/service address, and supports adding a new
/// address via POST /api/v1/customer/addresses.
class SavedAddressSelectorSheet extends StatefulWidget {
  final ApiClient apiClient;
  final List<Map<String, dynamic>> initialAddresses;
  final String? selectedAddressId;
  final ValueChanged<List<Map<String, dynamic>>> onAddressesUpdated;
  final ValueChanged<Map<String, dynamic>>? onCurrentLocationSelected;

  const SavedAddressSelectorSheet({
    super.key,
    required this.apiClient,
    required this.initialAddresses,
    required this.selectedAddressId,
    required this.onAddressesUpdated,
    this.onCurrentLocationSelected,
  });

  @override
  State<SavedAddressSelectorSheet> createState() =>
      _SavedAddressSelectorSheetState();
}

class _SavedAddressSelectorSheetState extends State<SavedAddressSelectorSheet> {
  late List<Map<String, dynamic>> _addresses;
  String? _activeId;
  bool _busy = false;
  bool _locatingCurrent = false;
  bool _loadingList = false;
  bool _showAddForm = false;
  String? _error;

  final _labelCtrl = TextEditingController(text: 'Home');
  final _line1Ctrl = TextEditingController();
  final _line2Ctrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _postalCtrl = TextEditingController();
  double? _selectedLat;
  double? _selectedLng;

  static const List<String> _presetLabels = ['Home', 'Work', 'Other'];

  @override
  void initState() {
    super.initState();
    _addresses = List<Map<String, dynamic>>.from(widget.initialAddresses);
    _activeId = widget.selectedAddressId;
    _refreshOnOpen();
  }

  Future<void> _useCurrentLocation() async {
    if (_busy || _locatingCurrent) return;
    setState(() {
      _locatingCurrent = true;
      _error = null;
    });
    final outcome = await CurrentLocationService.instance
        .detectCurrentLocation(forceRefresh: true);
    if (!mounted) return;
    if (!outcome.isSuccess) {
      setState(() {
        _locatingCurrent = false;
        _error = outcome.errorMessage ??
            'Unable to detect current location. Please allow location access.';
      });
      return;
    }
    final detected = outcome.result!;
    setState(() => _locatingCurrent = false);

    if (widget.onCurrentLocationSelected != null) {
      widget.onCurrentLocationSelected!(detected.toAddressMap());
      Navigator.of(context).pop();
      return;
    }

    setState(() {
      _showAddForm = true;
      _selectedLat = detected.latitude;
      _selectedLng = detected.longitude;
      _line1Ctrl.text = detected.addressLine1.isNotEmpty
          ? detected.addressLine1
          : detected.addressLine2;
      _line2Ctrl.text = detected.addressLine2;
      _cityCtrl.text = detected.city;
      _stateCtrl.text = detected.state;
      _postalCtrl.text = detected.postalCode;
    });
  }

  Future<void> _refreshOnOpen() async {
    setState(() => _loadingList = true);
    try {
      await _reloadAddresses(
        notifyParent: true,
        updateSharedCache: false,
        force: false,
      );
    } catch (_) {
      // Keep initialAddresses on transient fetch failure.
    } finally {
      if (mounted) {
        setState(() => _loadingList = false);
      }
    }
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _line1Ctrl.dispose();
    _line2Ctrl.dispose();
    _cityCtrl.dispose();
    _stateCtrl.dispose();
    _postalCtrl.dispose();
    super.dispose();
  }

  Future<void> _reloadAddresses({
    bool notifyParent = true,
    bool updateSharedCache = true,
    bool force = true,
  }) async {
    final parsed = await DataSyncService.instance
        .fetchAddresses(widget.apiClient, force: force);
    if (!mounted) return;
    setState(() {
      _addresses = parsed;
      final def = parsed.cast<Map<String, dynamic>?>().firstWhere(
            (a) => a?['is_default'] == true,
            orElse: () => parsed.isNotEmpty ? parsed.first : null,
          );
      _activeId = def?['id']?.toString();
    });
    if (updateSharedCache) {
      DataSyncService.instance.updateAddressesCache(parsed);
    }
    if (notifyParent) {
      try {
        widget.onAddressesUpdated(parsed);
      } catch (e) {
        debugPrint('Ignored parent address callback error: $e');
      }
    }
  }

  Future<void> _selectDefault(String id) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.apiClient.setDefaultCustomerAddress(id);
      await _reloadAddresses();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  Future<void> _createAddress() async {
    if (_busy) return;
    final Map<String, dynamic> payload;
    try {
      payload = ApiClient.buildCustomerAddressPayload(
        label: _labelCtrl.text,
        line1: _line1Ctrl.text,
        line2: _line2Ctrl.text,
        city: _cityCtrl.text,
        state: _stateCtrl.text,
        postalCode: _postalCtrl.text,
        latitude: _selectedLat,
        longitude: _selectedLng,
        isDefault: true,
      );
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await widget.apiClient.createCustomerAddress(payload);
      if (created is! Map || created['id'] == null) {
        throw Exception('Unexpected server response while saving address.');
      }
      await _reloadAddresses();
      if (mounted) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        setState(() {
          _busy = false;
          _showAddForm = false;
        });
        messenger?.showSnackBar(
          const SnackBar(
            content: Text('Address saved!'),
            backgroundColor: AppTheme.successGreen,
          ),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surfaceWhite,
      borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceMuted,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.location_on_rounded,
                      color: AppTheme.textSecondary, size: 20),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Select Delivery / Service Location',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const Divider(height: 20, color: AppTheme.borderSubtle),
            if (_error != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.errorBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.errorBorder),
                ),
                child: Text(
                  _error!,
                  style:
                      const TextStyle(color: AppTheme.errorRed, fontSize: 12),
                ),
              ),
            Flexible(
              child: SingleChildScrollView(
                child: _showAddForm
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SharedLocationPicker(
                            initialLat: _selectedLat,
                            initialLng: _selectedLng,
                            showRadiusControl: false,
                            onLocationChanged: (loc) {
                              setState(() {
                                _selectedLat = loc.latitude;
                                _selectedLng = loc.longitude;
                                if (loc.addressLine1.isNotEmpty) {
                                  _line1Ctrl.text = loc.addressLine1;
                                }
                                if (loc.addressLine2.isNotEmpty) {
                                  _line2Ctrl.text = loc.addressLine2;
                                }
                                if (loc.city.isNotEmpty) {
                                  _cityCtrl.text = loc.city;
                                }
                                if (loc.state.isNotEmpty) {
                                  _stateCtrl.text = loc.state;
                                }
                                if (loc.postalCode.isNotEmpty) {
                                  _postalCtrl.text = loc.postalCode;
                                }
                              });
                            },
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: _presetLabels.map((preset) {
                              final selected =
                                  _labelCtrl.text.trim().toLowerCase() ==
                                      preset.toLowerCase();
                              return ChoiceChip(
                                label: Text(preset),
                                selected: selected,
                                onSelected: _busy
                                    ? null
                                    : (_) => setState(() {
                                          _labelCtrl.text = preset;
                                        }),
                                backgroundColor: AppTheme.white,
                                selectedColor: AppTheme.black,
                                checkmarkColor: AppTheme.white,
                                side: const BorderSide(color: AppTheme.black),
                                labelStyle: TextStyle(
                                  color: selected
                                      ? AppTheme.white
                                      : AppTheme.black,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  fontSize: 12,
                                ),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _labelCtrl,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Label (e.g. Home, Work, Other)',
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _line1Ctrl,
                            decoration: const InputDecoration(
                              labelText: 'Address Line 1 *',
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _line2Ctrl,
                            decoration: const InputDecoration(
                              labelText: 'Address Line 2 (Optional)',
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _cityCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'City *',
                                    isDense: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _stateCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'State (Optional)',
                                    isDense: true,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _postalCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Postal Code *',
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () =>
                                        setState(() => _showAddForm = false),
                                child: const Text('Cancel'),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: _busy ? null : _createAddress,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primaryGreen,
                                  foregroundColor: Colors.white,
                                ),
                                child: _busy
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Text('Save & Use Address'),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Material(
                              color: AppTheme.surfaceMuted,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                  color: _activeId == 'current_location'
                                      ? AppTheme.primaryGreen
                                      : AppTheme.borderSubtle,
                                  width: _activeId == 'current_location'
                                      ? 1.8
                                      : 1.0,
                                ),
                              ),
                              child: ListTile(
                                key: const Key(
                                    'selector_use_current_location_tile'),
                                dense: true,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                leading: _locatingCurrent
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: AppTheme.primaryGreen,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.my_location_rounded,
                                        color: AppTheme.primaryGreen,
                                      ),
                                title: Text(
                                  _locatingCurrent
                                      ? 'Detecting current location...'
                                      : 'Use Current Location',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                                subtitle: const Text(
                                  'Auto-detect using GPS & OpenStreetMap',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: AppTheme.textSecondary,
                                ),
                                onTap: _busy || _locatingCurrent
                                    ? null
                                    : _useCurrentLocation,
                              ),
                            ),
                          ),
                          if (_loadingList && _addresses.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 20),
                              child: Center(
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                ),
                              ),
                            )
                          else if (_addresses.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 16),
                              child: Center(
                                child: Text(
                                  'No saved addresses yet. Add one below.',
                                  style: TextStyle(
                                    color: AppTheme.textSecondary,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            )
                          else
                            ..._addresses.map((addr) {
                              final id = addr['id']?.toString() ?? '';
                              final label =
                                  addr['label']?.toString().trim() ?? 'Address';
                              final full = addr['full_address']
                                      ?.toString()
                                      .trim() ??
                                  '${addr['address_line1'] ?? ''}, ${addr['city'] ?? ''}';
                              final isSelected =
                                  _activeId != null && _activeId!.isNotEmpty
                                      ? id == _activeId
                                      : addr['is_default'] == true;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Material(
                                  color: AppTheme.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: BorderSide(
                                      color: AppTheme.black,
                                      width: isSelected ? 2.0 : 1.0,
                                    ),
                                  ),
                                  child: ListTile(
                                    dense: true,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    leading: Icon(
                                      isSelected
                                          ? Icons.radio_button_checked
                                          : Icons.radio_button_off,
                                      color: isSelected
                                          ? AppTheme.primaryGreenDark
                                          : AppTheme.textMuted,
                                    ),
                                    title: Text(
                                      label,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.5,
                                        color: AppTheme.textPrimary,
                                      ),
                                    ),
                                    subtitle: Text(
                                      full,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                    onTap: _busy || id.isEmpty
                                        ? null
                                        : () => _selectDefault(id),
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
              ),
            ),
            if (!_showAddForm) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _showAddForm = true;
                            _error = null;
                          }),
                  icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                  label: const Text('Add New Address'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.primaryGreen,
                    side: const BorderSide(color: AppTheme.primaryGreen),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Live catalog search modal querying GET /api/v1/catalog/search for genuine
/// business-first discovery (Approved Vendors -> Categories -> Listings).
class CatalogSearchResultsSheet extends StatefulWidget {
  final ApiClient apiClient;
  final String initialQuery;
  final String? categoryId;
  final Map<String, dynamic>? selectedAddress;
  final List<Map<String, dynamic>> savedAddresses;
  final ValueChanged<List<Map<String, dynamic>>>? onAddressesUpdated;
  final ValueChanged<Map<String, dynamic>> onSelectCategory;
  final ValueChanged<Map<String, dynamic>> onSelectListing;
  final ValueChanged<Map<String, dynamic>>? onSelectVendor;
  final void Function(String query, bool locationVerified)? onViewAllVendors;
  final ValueChanged<String>? onQueryChanged;

  const CatalogSearchResultsSheet({
    super.key,
    required this.apiClient,
    required this.initialQuery,
    this.categoryId,
    this.selectedAddress,
    this.savedAddresses = const [],
    this.onAddressesUpdated,
    required this.onSelectCategory,
    required this.onSelectListing,
    this.onSelectVendor,
    this.onViewAllVendors,
    this.onQueryChanged,
  });

  @override
  State<CatalogSearchResultsSheet> createState() =>
      _CatalogSearchResultsSheetState();
}

class _CatalogSearchResultsSheetState extends State<CatalogSearchResultsSheet> {
  late final TextEditingController _ctrl;
  bool _loading = false;
  String? _error;
  bool _locationVerified = false;
  String _locationNotice = '';
  Map<String, dynamic>? _activeAddress;
  late List<Map<String, dynamic>> _savedAddresses;
  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _listings = [];
  List<Map<String, dynamic>> _vendors = [];

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialQuery);
    _activeAddress = widget.selectedAddress;
    _savedAddresses = List<Map<String, dynamic>>.from(widget.savedAddresses);
    _runSearch(widget.initialQuery);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _openAddressPicker() async {
    final isWide = MediaQuery.sizeOf(context).width >= 700;
    final sheet = SavedAddressSelectorSheet(
      apiClient: widget.apiClient,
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
        _runSearch(_ctrl.text);
      },
      onCurrentLocationSelected: (loc) {
        if (mounted) {
          setState(() => _activeAddress = loc);
        }
        _runSearch(_ctrl.text);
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

  Future<void> _runSearch(String query) async {
    widget.onQueryChanged?.call(query.trim());
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final (lat, lng) = ApiClient.extractAddressCoordinates(_activeAddress);
      final res = await widget.apiClient.searchCatalog(
        query,
        categoryId: widget.categoryId,
        lat: lat,
        lng: lng,
      );
      if (!mounted) return;
      final data = res is Map<String, dynamic> ? res : <String, dynamic>{};
      setState(() {
        _locationVerified = data['location_verified'] == true;
        _locationNotice = data['location_notice']?.toString() ?? '';
        _categories = (data['categories'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();
        _listings = (data['listings'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();
        _vendors = (data['vendors'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  Widget _buildLocationBanner() {
    final (lat, lng) = ApiClient.extractAddressCoordinates(_activeAddress);
    final hasCoords = lat != null && lng != null;
    final label = _activeAddress?['label']?.toString().trim() ?? '';
    final place = formatCompactPlaceLabel(_activeAddress);
    final addrSummary =
        [if (label.isNotEmpty) label, if (place.isNotEmpty) place].join(' • ');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: hasCoords ? AppTheme.successBg : AppTheme.warningBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasCoords ? AppTheme.successBorder : AppTheme.warningBorder,
          width: 1.0,
        ),
      ),
      child: Row(
        children: [
          Icon(
            hasCoords
                ? Icons.location_on_rounded
                : Icons.location_searching_rounded,
            size: 17,
            color: hasCoords ? AppTheme.successGreen : AppTheme.warningAmber,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hasCoords
                  ? 'Delivering to ${addrSummary.isNotEmpty ? addrSummary : "selected address"} (radius filtered)'
                  : 'No delivery coordinates selected — showing businesses as unverified',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color:
                    hasCoords ? AppTheme.successGreen : AppTheme.warningAmber,
              ),
            ),
          ),
          TextButton(
            onPressed: _openAddressPicker,
            style: TextButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              hasCoords ? 'Change' : 'Select Address',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 12,
                color: AppTheme.primaryGreenDark,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasResults =
        _categories.isNotEmpty || _listings.isNotEmpty || _vendors.isNotEmpty;

    return Material(
      color: AppTheme.surfaceWhite,
      borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 600),
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onSubmitted: _runSearch,
                    decoration: InputDecoration(
                      hintText:
                          'Search services, products, categories & vendors...',
                      prefixIcon: const Icon(Icons.search_rounded,
                          color: AppTheme.primaryGreen),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.arrow_forward_rounded,
                            color: AppTheme.primaryGreen),
                        onPressed: () => _runSearch(_ctrl.text),
                      ),
                      filled: true,
                      fillColor: AppTheme.backgroundLight,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                        borderSide:
                            const BorderSide(color: AppTheme.borderSubtle),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _buildLocationBanner(),
            const SizedBox(height: 12),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: AppTheme.primaryGreen,
                      ),
                    )
                  : _error != null
                      ? Center(
                          child: Text(
                            'Search failed: $_error',
                            style: const TextStyle(color: AppTheme.errorRed),
                          ),
                        )
                      : !hasResults
                          ? EmptyStateView(
                              icon: Icons.search_off_rounded,
                              title: 'No results found',
                              subtitle: _locationVerified
                                  ? 'No eligible businesses or offerings found within delivery radius of your selected address.'
                                  : 'No matching businesses, categories, or offerings found.',
                              actionLabel: _ctrl.text.trim().isNotEmpty
                                  ? 'Clear Search'
                                  : null,
                              onAction: _ctrl.text.trim().isNotEmpty
                                  ? () {
                                      _ctrl.clear();
                                      _runSearch('');
                                    }
                                  : null,
                            )
                          : ListView(
                              children: [
                                if (_vendors.isNotEmpty) ...[
                                  Row(
                                    children: [
                                      Expanded(
                                          child: _sectionLabel(
                                              'Approved Vendors')),
                                      if (widget.onViewAllVendors != null)
                                        TextButton(
                                          onPressed: () {
                                            final q = _ctrl.text.trim();
                                            Navigator.pop(context);
                                            widget.onViewAllVendors!(
                                                q, _locationVerified);
                                          },
                                          style: TextButton.styleFrom(
                                            minimumSize: Size.zero,
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                          ),
                                          child: const Text(
                                            'Browse Businesses →',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.primaryGreenDark,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  ..._vendors.map((v) {
                                    final name =
                                        v['business_name']?.toString() ??
                                            'Vendor';
                                    final city = v['city']?.toString() ?? '';
                                    final count =
                                        (v['listing_count'] as num?)?.toInt() ??
                                            0;
                                    final dist =
                                        (v['distance_km'] as num?)?.toDouble();
                                    final withinRadius =
                                        v['within_radius'] == true;
                                    final minP =
                                        (v['min_price'] as num?)?.toDouble() ??
                                            0;
                                    final logoUrl =
                                        v['logo_url']?.toString() ?? '';
                                    final deliveryTag = _locationVerified &&
                                            withinRadius &&
                                            dist != null
                                        ? '${dist.toStringAsFixed(1)} km • Delivers'
                                        : (_locationNotice.isNotEmpty
                                            ? 'Address unverified'
                                            : null);

                                    return ListTile(
                                      dense: true,
                                      leading: logoUrl.startsWith('http')
                                          ? ClipOval(
                                              child: Image.network(
                                                logoUrl,
                                                width: 40,
                                                height: 40,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, __, ___) =>
                                                    const CircleAvatar(
                                                  backgroundColor: AppTheme
                                                      .primaryGreenLight,
                                                  child: Icon(
                                                    Icons.storefront_rounded,
                                                    size: 18,
                                                    color: AppTheme
                                                        .primaryGreenDark,
                                                  ),
                                                ),
                                              ),
                                            )
                                          : const CircleAvatar(
                                              backgroundColor:
                                                  AppTheme.primaryGreenLight,
                                              child: Icon(
                                                Icons.storefront_rounded,
                                                size: 18,
                                                color:
                                                    AppTheme.primaryGreenDark,
                                              ),
                                            ),
                                      title: Text(
                                        name,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700),
                                      ),
                                      subtitle: Text(
                                        [
                                          if (city.isNotEmpty) city,
                                          '$count offerings',
                                          if (minP > 0)
                                            'From ₹${minP.toStringAsFixed(0)}',
                                          if (deliveryTag != null) deliveryTag,
                                        ].join(' • '),
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                      trailing: widget.onSelectVendor != null
                                          ? const Icon(
                                              Icons.chevron_right_rounded)
                                          : null,
                                      onTap: widget.onSelectVendor != null
                                          ? () {
                                              Navigator.pop(context);
                                              widget.onSelectVendor!(v);
                                            }
                                          : null,
                                    );
                                  }),
                                  const Divider(color: AppTheme.borderSubtle),
                                ],
                                if (_categories.isNotEmpty) ...[
                                  _sectionLabel('Categories'),
                                  ..._categories.map(
                                    (cat) => ListTile(
                                      dense: true,
                                      leading: CategoryVisuals.buildThumbnail(
                                        item: cat,
                                        fallbackTitle:
                                            cat['name']?.toString() ??
                                                'Category',
                                        size: 36,
                                      ),
                                      title: Text(
                                        cat['name']?.toString() ?? 'Category',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600),
                                      ),
                                      trailing: const Icon(
                                          Icons.chevron_right_rounded),
                                      onTap: () {
                                        Navigator.pop(context);
                                        widget.onSelectCategory(cat);
                                      },
                                    ),
                                  ),
                                  const Divider(color: AppTheme.borderSubtle),
                                ],
                                if (_listings.isNotEmpty) ...[
                                  _sectionLabel('Services & Products'),
                                  ..._listings.map((item) {
                                    final price = (item['final_price'] ??
                                            item['regular_price'] ??
                                            item['unit_price']) as num? ??
                                        0;
                                    final unit =
                                        item['pricing_unit']?.toString() ??
                                            'unit';
                                    final vendorName =
                                        item['vendor_name']?.toString() ?? '';
                                    final vendorCatPath = (item[
                                                    'vendor_category_path'] ??
                                                item['vendor_category_name'])
                                            ?.toString()
                                            .trim() ??
                                        '';
                                    return ListTile(
                                      dense: true,
                                      leading: CategoryVisuals.buildThumbnail(
                                        item: item,
                                        fallbackTitle:
                                            item['title']?.toString() ??
                                                'Listing',
                                        size: 40,
                                      ),
                                      title: Text(
                                        item['title']?.toString() ?? 'Listing',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600),
                                      ),
                                      subtitle: Text(
                                        [
                                          '₹${price.toStringAsFixed(0)} / $unit',
                                          if (vendorName.isNotEmpty) vendorName,
                                          if (vendorCatPath.isNotEmpty)
                                            vendorCatPath,
                                        ].join(' • '),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            color: AppTheme.primaryGreenDark,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12),
                                      ),
                                      trailing: const Icon(
                                          Icons.chevron_right_rounded),
                                      onTap: () {
                                        Navigator.pop(context);
                                        widget.onSelectListing(item);
                                      },
                                    );
                                  }),
                                ],
                              ],
                            ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Text(
        text,
        style: const TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: 12,
          color: AppTheme.textSecondary,
        ),
      ),
    );
  }
}

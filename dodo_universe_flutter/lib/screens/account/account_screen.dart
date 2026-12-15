import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/auth_service.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/sync/auto_refresh_mixin.dart';
import '../../core/sync/data_sync_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/shared_location_picker.dart';
import '../orders/custom_requests_screen.dart';

/// AccountScreen: Displays customer profile, saved delivery address,
/// shortcuts to Orders/Explore/Provider, support, and logout.
class AccountScreen extends StatefulWidget {
  final IAuthService? authService;
  final VoidCallback onNavigateToExplore;
  final VoidCallback onNavigateToOrders;
  final VoidCallback onNavigateToProvider;
  final VoidCallback onLogout;
  final bool isLoggingOut;
  final ValueChanged<List<Map<String, dynamic>>>? onAddressesUpdated;
  final int addressSyncVersion;
  final bool isTabActive;

  const AccountScreen({
    super.key,
    this.authService,
    required this.onNavigateToExplore,
    required this.onNavigateToOrders,
    required this.onNavigateToProvider,
    required this.onLogout,
    this.isLoggingOut = false,
    this.onAddressesUpdated,
    this.addressSyncVersion = 0,
    this.isTabActive = true,
  });

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen>
    with AutoRefreshMixin<AccountScreen> {
  IAuthService get _auth => widget.authService ?? AuthService.instance;
  ApiClient get _api => GoAuthService.instance.apiClient;

  String? _profileFullName;
  String? _profilePhone;
  String? _profileEmail;

  @override
  Set<SyncTopic> get syncTopics => const {SyncTopic.profile};

  @override
  bool get initialTabVisible => widget.isTabActive;

  @override
  Future<void> onAutoRefresh({required bool silent}) => _loadProfile();

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void didUpdateWidget(covariant AccountScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isTabActive != oldWidget.isTabActive) {
      setTabVisible(widget.isTabActive);
    }
  }

  Future<void> _loadProfile() async {
    try {
      final res = await _api.getUserProfile();
      if (!mounted) return;
      if (res is Map) {
        setState(() {
          final fn = res['full_name']?.toString().trim();
          final ph = res['phone']?.toString().trim();
          final em = res['email']?.toString().trim();
          if (fn != null && fn.isNotEmpty) _profileFullName = fn;
          if (ph != null && ph.isNotEmpty) _profilePhone = ph;
          if (em != null && em.isNotEmpty) _profileEmail = em;
        });
      }
    } catch (_) {
      // Fallback gracefully to currentUser metadata when offline or in widget tests
    }
  }

  Future<void> _showEditProfileDialog(String currentName) async {
    final nameCtrl = TextEditingController(
      text: currentName == 'University Member' ? '' : currentName,
    );
    bool isSaving = false;
    String? dialogError;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: AppTheme.surfaceWhite,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text(
            'Edit Profile',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (dialogError != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.errorBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.errorBorder),
                    ),
                    child: Text(
                      dialogError!,
                      style: const TextStyle(
                          color: AppTheme.errorRed, fontSize: 12),
                    ),
                  ),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Full Name *',
                    hintText: 'Enter your full name',
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel',
                  style: TextStyle(color: AppTheme.textSecondary)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
                elevation: 0,
              ),
              onPressed: isSaving
                  ? null
                  : () async {
                      final trimmed = nameCtrl.text.trim();
                      if (trimmed.isEmpty) {
                        setDialogState(
                            () => dialogError = 'Full name is required.');
                        return;
                      }
                      setDialogState(() {
                        isSaving = true;
                        dialogError = null;
                      });
                      try {
                        final res = await _api
                            .updateUserProfile({'full_name': trimmed});
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          setState(() {
                            _profileFullName = (res is Map &&
                                    res['full_name'] != null &&
                                    res['full_name']
                                        .toString()
                                        .trim()
                                        .isNotEmpty)
                                ? res['full_name'].toString().trim()
                                : trimmed;
                          });
                          DataSyncService.instance
                              .invalidate(const [SyncTopic.profile]);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Profile updated'),
                              backgroundColor: AppTheme.successGreen,
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() {
                          isSaving = false;
                          dialogError =
                              e.toString().replaceAll('Exception: ', '');
                        });
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = _auth.currentUser;

    final fullName = _profileFullName ??
        (user?.userMetadata?['full_name'] as String?)?.trim();
    final displayName = (fullName != null && fullName.isNotEmpty)
        ? fullName
        : 'University Member';

    final mobileNumber = _profilePhone ?? user?.phone?.trim();
    final displayPhone = (mobileNumber != null && mobileNumber.isNotEmpty)
        ? mobileNumber
        : 'Not provided';

    final rawEmail = _profileEmail ??
        user?.newEmail ??
        user?.email ??
        (user?.userMetadata?['email'] as String?);
    final email = rawEmail?.trim();
    final displayEmail =
        (email != null && email.isNotEmpty) ? email : 'Not provided';

    final initial = displayName.isNotEmpty ? displayName[0].toUpperCase() : 'U';

    return Container(
      color: AppTheme.backgroundLight,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (layoutContext, constraints) {
            final isDesktop = constraints.maxWidth >= 1024;

            final headerCard = Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
                side: const BorderSide(color: AppTheme.borderSubtle),
              ),
              color: AppTheme.surfaceWhite,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Row(
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: const BoxDecoration(
                        color: AppTheme.black,
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: Text(
                          initial,
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.white,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayName,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.successBg,
                              borderRadius: BorderRadius.circular(
                                AppTheme.radiusSmall,
                              ),
                              border: Border.all(color: AppTheme.successBorder),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.verified_rounded,
                                  size: 14,
                                  color: AppTheme.successGreen,
                                ),
                                SizedBox(width: 6),
                                Text(
                                  'Verified University Account',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.successGreen,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );

            final accountDetailsCard = Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
                side: const BorderSide(color: AppTheme.borderSubtle),
              ),
              color: AppTheme.surfaceWhite,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Account Details',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: AppTheme.primaryGreen,
                          ),
                          onPressed: () => _showEditProfileDialog(displayName),
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          label: const Text(
                            'Edit Profile',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    _buildInfoTile(
                      icon: Icons.person_outline_rounded,
                      label: 'Full Name',
                      value: displayName,
                      iconColor: AppTheme.infoBlue,
                      iconBg: AppTheme.infoBg,
                    ),
                    const Divider(height: 28),
                    _buildInfoTile(
                      icon: Icons.phone_outlined,
                      label: 'Mobile Number',
                      value: displayPhone,
                      iconColor: AppTheme.tealAccent,
                      iconBg: AppTheme.tealBg,
                    ),
                    const Divider(height: 28),
                    _buildInfoTile(
                      icon: Icons.mail_outline_rounded,
                      label: 'Email Address',
                      value: displayEmail,
                      iconColor: AppTheme.purpleAccent,
                      iconBg: AppTheme.purpleBg,
                    ),
                  ],
                ),
              ),
            );

            final deliveryAddressCard = SavedAddressesCard(
              onAddressesUpdated: widget.onAddressesUpdated,
              addressSyncVersion: widget.addressSyncVersion,
            );

            final portalCard = Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
                side: const BorderSide(color: AppTheme.borderSubtle),
              ),
              color: AppTheme.surfaceWhite,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'University Portal',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Welcome to your DODO Universe campus dashboard. Authentication is active and secured via Go microservices.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: AppTheme.textSecondary,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Column(
                      children: [
                        _buildPortalMenuItem(
                          icon: Icons.explore_outlined,
                          iconColor: AppTheme.successGreen,
                          iconBg: AppTheme.successBg,
                          title: 'Explore Catalog',
                          subtitle: 'Browse products & services',
                          onTap: widget.onNavigateToExplore,
                        ),
                        const Divider(height: 1, color: AppTheme.borderSubtle),
                        _buildPortalMenuItem(
                          icon: Icons.receipt_long_outlined,
                          iconColor: AppTheme.warningAmber,
                          iconBg: AppTheme.warningBg,
                          title: 'My Orders',
                          subtitle: 'View and manage your orders & bookings',
                          onTap: widget.onNavigateToOrders,
                        ),
                        const Divider(height: 1, color: AppTheme.borderSubtle),
                        _buildPortalMenuItem(
                          icon: Icons.storefront_outlined,
                          iconColor: AppTheme.purpleAccent,
                          iconBg: AppTheme.purpleBg,
                          title: 'Provider Portal',
                          subtitle: 'Manage your vendor store & offerings',
                          onTap: widget.onNavigateToProvider,
                        ),
                        const Divider(height: 1, color: AppTheme.borderSubtle),
                        _buildPortalMenuItem(
                          icon: Icons.request_quote_outlined,
                          iconColor: AppTheme.infoBlue,
                          iconBg: AppTheme.infoBg,
                          title: 'Custom Requests',
                          subtitle: 'Track your quote & enquiry requests',
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const CustomRequestsScreen(),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    OutlinedButton.icon(
                      key: const Key('home_logout_outlined_button'),
                      onPressed: widget.isLoggingOut ? null : widget.onLogout,
                      icon: widget.isLoggingOut
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.logout_rounded, size: 18),
                      label: const Text('Log Out of Account'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.errorRed,
                        side: const BorderSide(color: AppTheme.errorRed),
                        minimumSize: const Size(double.infinity, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            AppTheme.radiusMedium,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );

            return Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: isDesktop ? 32 : 24,
                  vertical: 28,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: isDesktop ? 1080 : 640),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      headerCard,
                      const SizedBox(height: 20),
                      if (isDesktop)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                children: [
                                  accountDetailsCard,
                                  const SizedBox(height: 20),
                                  deliveryAddressCard,
                                ],
                              ),
                            ),
                            const SizedBox(width: 20),
                            Expanded(child: portalCard),
                          ],
                        )
                      else ...[
                        accountDetailsCard,
                        const SizedBox(height: 20),
                        deliveryAddressCard,
                        const SizedBox(height: 20),
                        portalCard,
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildPortalMenuItem({
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 19, color: iconColor),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: AppTheme.textMuted,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoTile({
    required IconData icon,
    required String label,
    required String value,
    Color iconColor = AppTheme.textPrimary,
    Color iconBg = AppTheme.surfaceMuted,
  }) {
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: iconBg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 19, color: iconColor),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 15,
                  color: AppTheme.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class SavedAddressesCard extends StatefulWidget {
  final ValueChanged<List<Map<String, dynamic>>>? onAddressesUpdated;
  final int addressSyncVersion;
  final ApiClient? apiClient;

  const SavedAddressesCard({
    super.key,
    this.onAddressesUpdated,
    this.addressSyncVersion = 0,
    this.apiClient,
  });

  @override
  State<SavedAddressesCard> createState() => _SavedAddressesCardState();
}

class _SavedAddressesCardState extends State<SavedAddressesCard>
    with AutoRefreshMixin<SavedAddressesCard> {
  static const List<String> _presetLabels = ['Home', 'Work', 'Other'];

  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  List<Map<String, dynamic>> _addresses = [];
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  bool _showAllAddresses = false;
  String? _error;

  @override
  Set<SyncTopic> get syncTopics => const {SyncTopic.addresses};

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadAddresses(silent: true, force: false);

  @override
  void initState() {
    super.initState();
    _loadAddresses();
  }

  @override
  void didUpdateWidget(covariant SavedAddressesCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.addressSyncVersion != oldWidget.addressSyncVersion) {
      _loadAddresses(silent: true, force: false);
    }
  }

  Future<void> _loadAddresses({bool silent = false, bool force = false}) async {
    final shouldSilent = silent || _hasLoadedOnce;
    if (!shouldSilent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      final parsed =
          await DataSyncService.instance.fetchAddresses(_api, force: force);
      if (mounted) {
        setState(() {
          _addresses = parsed;
          _hasLoadedOnce = true;
          _isLoading = false;
          _error = null;
        });
      }
      widget.onAddressesUpdated?.call(parsed);
    } catch (e) {
      if (mounted && !shouldSilent) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _showAddressFormDialog(
      {Map<String, dynamic>? existingAddress}) async {
    final messenger = ScaffoldMessenger.of(context);
    final isEditing = existingAddress != null;
    final id = existingAddress?['id']?.toString() ?? '';
    final labelCtrl = TextEditingController(
        text: existingAddress?['label']?.toString() ?? 'Home');
    final line1Ctrl = TextEditingController(
        text: existingAddress?['address_line1']?.toString() ??
            existingAddress?['full_address']?.toString() ??
            '');
    final line2Ctrl = TextEditingController(
        text: existingAddress?['address_line2']?.toString() ??
            existingAddress?['landmark']?.toString() ??
            '');
    final cityCtrl =
        TextEditingController(text: existingAddress?['city']?.toString() ?? '');
    final stateCtrl = TextEditingController(
        text: existingAddress?['state']?.toString() ?? '');
    final postalCtrl = TextEditingController(
        text: existingAddress?['postal_code']?.toString() ?? '');
    double? selectedLat = (existingAddress?['latitude'] as num?)?.toDouble();
    double? selectedLng = (existingAddress?['longitude'] as num?)?.toDouble();
    bool isDefault =
        existingAddress?['is_default'] == true || _addresses.isEmpty;
    bool isSaving = false;
    String? dialogError;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          title: Text(
              isEditing ? 'Edit Delivery Address' : 'Add Delivery Address'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (dialogError != null)
                    Container(
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.errorBg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppTheme.errorBorder),
                      ),
                      child: Text(dialogError!,
                          style: const TextStyle(
                              color: AppTheme.errorRed, fontSize: 12)),
                    ),
                  SharedLocationPicker(
                    initialLat: selectedLat,
                    initialLng: selectedLng,
                    showRadiusControl: false,
                    onLocationChanged: (loc) {
                      setDialogState(() {
                        selectedLat = loc.latitude;
                        selectedLng = loc.longitude;
                        if (loc.addressLine1.isNotEmpty) {
                          line1Ctrl.text = loc.addressLine1;
                        }
                        if (loc.addressLine2.isNotEmpty) {
                          line2Ctrl.text = loc.addressLine2;
                        }
                        if (loc.city.isNotEmpty) {
                          cityCtrl.text = loc.city;
                        }
                        if (loc.state.isNotEmpty) {
                          stateCtrl.text = loc.state;
                        }
                        if (loc.postalCode.isNotEmpty) {
                          postalCtrl.text = loc.postalCode;
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _presetLabels.map((preset) {
                      final selected = labelCtrl.text.trim().toLowerCase() ==
                          preset.toLowerCase();
                      return ChoiceChip(
                        label: Text(preset),
                        selected: selected,
                        onSelected: isSaving
                            ? null
                            : (_) => setDialogState(() {
                                  labelCtrl.text = preset;
                                }),
                        backgroundColor: AppTheme.white,
                        selectedColor: AppTheme.black,
                        checkmarkColor: AppTheme.white,
                        side: BorderSide(
                          color:
                              selected ? AppTheme.black : AppTheme.borderSubtle,
                        ),
                        labelStyle: TextStyle(
                          color: selected ? AppTheme.white : AppTheme.black,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          fontSize: 12,
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: labelCtrl,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(
                        labelText: 'Label (e.g. Home, Work, Other) *',
                        isDense: true),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: line1Ctrl,
                    decoration: const InputDecoration(
                        labelText: 'Address Line 1 (Street/Plot/Building) *',
                        isDense: true),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: line2Ctrl,
                    decoration: const InputDecoration(
                        labelText: 'Address Line 2 (Area/Landmark)',
                        isDense: true),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: cityCtrl,
                          decoration: const InputDecoration(
                              labelText: 'City *', isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: stateCtrl,
                          decoration: const InputDecoration(
                              labelText: 'State (Optional)', isDense: true),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: postalCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: 'Postal Code *', isDense: true),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: const Text('Set as Default Address',
                        style: TextStyle(fontSize: 13)),
                    value: isDefault,
                    onChanged: isSaving
                        ? null
                        : (val) => setDialogState(() => isDefault = val),
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  foregroundColor: Colors.white),
              onPressed: isSaving
                  ? null
                  : () async {
                      if (isSaving) return;
                      final Map<String, dynamic> body;
                      try {
                        body = ApiClient.buildCustomerAddressPayload(
                          label: labelCtrl.text,
                          line1: line1Ctrl.text,
                          line2: line2Ctrl.text,
                          city: cityCtrl.text,
                          state: stateCtrl.text,
                          postalCode: postalCtrl.text,
                          latitude: selectedLat,
                          longitude: selectedLng,
                          isDefault: isDefault,
                          existingFullAddress:
                              existingAddress?['full_address']?.toString(),
                        );
                      } on FormatException catch (e) {
                        setDialogState(() => dialogError = e.message);
                        return;
                      }
                      setDialogState(() {
                        isSaving = true;
                        dialogError = null;
                      });
                      try {
                        final saved = isEditing
                            ? await _api.updateCustomerAddress(id, body)
                            : await _api.createCustomerAddress(body);
                        if (saved is! Map ||
                            (saved['id']?.toString().trim().isEmpty ?? true)) {
                          throw Exception(
                              'Server returned an incomplete address response.');
                        }
                        await _loadAddresses(silent: true, force: true);
                        DataSyncService.instance
                            .updateAddressesCache(_addresses);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          messenger.showSnackBar(
                            SnackBar(
                                content: Text(isEditing
                                    ? 'Address updated!'
                                    : 'Address added!'),
                                backgroundColor: AppTheme.primaryGreen),
                          );
                        }
                      } catch (e) {
                        if (dialogCtx.mounted) {
                          setDialogState(() {
                            isSaving = false;
                            dialogError =
                                e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : Text(isEditing ? 'Save Changes' : 'Add Address'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteAddress(Map<String, dynamic> addr) async {
    final id = addr['id']?.toString() ?? '';
    final label = addr['label']?.toString() ?? 'Address';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Address?'),
        content: Text(
            'Are you sure you want to remove "$label"? Historical orders are unaffected.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.errorRed,
                foregroundColor: AppTheme.white,
                side: const BorderSide(color: AppTheme.errorRed)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await _api.deleteCustomerAddress(id);
        await _loadAddresses(silent: true, force: true);
        DataSyncService.instance.updateAddressesCache(_addresses);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Address deleted'),
                backgroundColor: AppTheme.primaryGreenDark),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Failed: $e'),
                backgroundColor: AppTheme.errorRed),
          );
        }
      }
    }
  }

  Future<void> _setDefaultAddress(Map<String, dynamic> addr) async {
    final id = addr['id']?.toString() ?? '';
    try {
      await _api.setDefaultCustomerAddress(id);
      await _loadAddresses(silent: true, force: true);
      DataSyncService.instance.updateAddressesCache(_addresses);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Default address set!'),
              backgroundColor: AppTheme.successGreen),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Failed: $e'), backgroundColor: AppTheme.errorRed),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
        side: const BorderSide(color: AppTheme.borderSubtle),
      ),
      color: AppTheme.surfaceWhite,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Delivery Addresses',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.primaryGreen,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.add_location_alt_outlined, size: 16),
                  label: const Text('+ Add New',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  onPressed: () => _showAddressFormDialog(),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_isLoading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_error != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: AppTheme.errorBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.errorBorder)),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline,
                        color: AppTheme.errorRed, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(_error!,
                            style: const TextStyle(
                                color: AppTheme.errorRed, fontSize: 12))),
                    IconButton(
                        icon: const Icon(Icons.refresh, size: 18),
                        onPressed: _loadAddresses),
                  ],
                ),
              )
            else if (_addresses.isEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceMuted,
                  borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.location_off_outlined,
                        color: AppTheme.textMuted, size: 36),
                    const SizedBox(height: 8),
                    const Text('No saved delivery addresses',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
                    const SizedBox(height: 4),
                    const Text(
                        'Add an address for quick one-click checkout and site deliveries.',
                        style: TextStyle(
                            fontSize: 12, color: AppTheme.textSecondary),
                        textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryGreen,
                          foregroundColor: Colors.white),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Add Address'),
                      onPressed: () => _showAddressFormDialog(),
                    ),
                  ],
                ),
              )
            else
              ...() {
                final defaultAddr = _addresses.firstWhere(
                  (a) => a['is_default'] == true,
                  orElse: () => _addresses.first,
                );
                final visibleAddresses =
                    _showAllAddresses ? _addresses : [defaultAddr];
                final hiddenCount = _addresses.length - 1;

                return [
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: visibleAddresses.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (ctx, i) {
                      final addr = visibleAddresses[i];
                      final label = addr['label']?.toString() ?? 'Address';
                      final fullAddr =
                          addr['full_address']?.toString().trim() ?? '';
                      final line1 = addr['address_line1']?.toString() ?? '';
                      final line2 = addr['address_line2']?.toString() ??
                          addr['landmark']?.toString() ??
                          '';
                      final city = addr['city']?.toString() ?? '';
                      final state = addr['state']?.toString() ?? '';
                      final postal = addr['postal_code']?.toString() ?? '';
                      final isDefault = addr['is_default'] == true;

                      final fullLines = fullAddr.isNotEmpty
                          ? [
                              fullAddr,
                              if (line2.isNotEmpty && !fullAddr.contains(line2))
                                line2
                            ].join('\n')
                          : [
                              line1,
                              line2,
                              '$city, $state $postal'.trim(),
                            ].where((s) => s.trim().isNotEmpty).join('\n');

                      return Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.white,
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusMedium),
                          border: Border.all(
                            color: isDefault
                                ? AppTheme.black
                                : AppTheme.borderSubtle,
                            width: isDefault ? 1.5 : 1.0,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppTheme.black,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    label.toUpperCase(),
                                    style: const TextStyle(
                                        color: AppTheme.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold),
                                  ),
                                ),
                                if (isDefault) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppTheme.successBg,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(
                                          color: AppTheme.successBorder),
                                    ),
                                    child: const Text('DEFAULT',
                                        style: TextStyle(
                                            color: AppTheme.successGreen,
                                            fontSize: 9,
                                            fontWeight: FontWeight.bold)),
                                  ),
                                ],
                                const Spacer(),
                                IconButton(
                                  icon:
                                      const Icon(Icons.edit_outlined, size: 16),
                                  tooltip: 'Edit',
                                  onPressed: () => _showAddressFormDialog(
                                      existingAddress: addr),
                                  visualDensity: VisualDensity.compact,
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      size: 16, color: AppTheme.errorRed),
                                  tooltip: 'Delete',
                                  onPressed: () => _deleteAddress(addr),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              fullLines,
                              style: const TextStyle(
                                  fontSize: 13,
                                  height: 1.4,
                                  color: AppTheme.textPrimary),
                            ),
                            if (!isDefault) ...[
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 2),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => _setDefaultAddress(addr),
                                  child: const Text('Set as Default',
                                      style: TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.primaryGreen)),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                  if (hiddenCount > 0) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        key: const Key('toggle_all_addresses_button'),
                        onPressed: () => setState(
                            () => _showAllAddresses = !_showAllAddresses),
                        icon: Icon(
                          _showAllAddresses
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 18,
                          color: AppTheme.textPrimary,
                        ),
                        label: Text(
                          _showAllAddresses
                              ? 'Show only default address'
                              : 'View $hiddenCount more saved ${hiddenCount == 1 ? 'address' : 'addresses'}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: AppTheme.borderSubtle),
                          backgroundColor: AppTheme.surfaceMuted,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                        ),
                      ),
                    ),
                  ],
                ];
              }(),
          ],
        ),
      ),
    );
  }
}

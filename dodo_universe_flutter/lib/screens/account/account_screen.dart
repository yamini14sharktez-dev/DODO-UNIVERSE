import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/auth_service.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/theme/app_theme.dart';

/// AccountScreen: Displays customer profile, saved delivery address,
/// shortcuts to Orders/Explore/Provider, support, and logout.
class AccountScreen extends StatelessWidget {
  final IAuthService? authService;
  final VoidCallback onNavigateToExplore;
  final VoidCallback onNavigateToOrders;
  final VoidCallback onNavigateToProvider;
  final VoidCallback onLogout;
  final bool isLoggingOut;

  const AccountScreen({
    super.key,
    this.authService,
    required this.onNavigateToExplore,
    required this.onNavigateToOrders,
    required this.onNavigateToProvider,
    required this.onLogout,
    this.isLoggingOut = false,
  });

  IAuthService get _auth => authService ?? AuthService.instance;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = _auth.currentUser;

    final fullName = (user?.userMetadata?['full_name'] as String?)?.trim();
    final displayName = (fullName != null && fullName.isNotEmpty)
        ? fullName
        : 'University Member';

    final mobileNumber = user?.phone?.trim();
    final displayPhone = (mobileNumber != null && mobileNumber.isNotEmpty)
        ? mobileNumber
        : 'Not provided';

    final rawEmail = user?.newEmail ??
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
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [
                            AppTheme.primaryGreen,
                            Color(0xFF00B074),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color:
                                AppTheme.primaryGreen.withValues(alpha: 0.25),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Center(
                        child: Text(
                          initial,
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.surfaceWhite,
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
                              color: AppTheme.primaryGreenLight,
                              borderRadius: BorderRadius.circular(
                                AppTheme.radiusSmall,
                              ),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.verified_rounded,
                                  size: 14,
                                  color: AppTheme.primaryGreen,
                                ),
                                SizedBox(width: 6),
                                Text(
                                  'Verified University Account',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.primaryGreenDark,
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
                    Text(
                      'Account Details',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 20),
                    _buildInfoTile(
                      icon: Icons.person_outline_rounded,
                      label: 'Full Name',
                      value: displayName,
                    ),
                    const Divider(height: 28),
                    _buildInfoTile(
                      icon: Icons.phone_outlined,
                      label: 'Mobile Number',
                      value: displayPhone,
                    ),
                    const Divider(height: 28),
                    _buildInfoTile(
                      icon: Icons.mail_outline_rounded,
                      label: 'Email Address',
                      value: displayEmail,
                    ),
                  ],
                ),
              ),
            );

            const deliveryAddressCard = SavedAddressesCard();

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
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionChip(
                          avatar: const Icon(Icons.explore_outlined,
                              size: 16, color: AppTheme.primaryGreen),
                          label: const Text('Explore Catalog',
                              style: TextStyle(fontSize: 12)),
                          onPressed: onNavigateToExplore,
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.receipt_long_outlined,
                              size: 16, color: AppTheme.primaryGreen),
                          label: const Text('My Orders',
                              style: TextStyle(fontSize: 12)),
                          onPressed: onNavigateToOrders,
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.storefront_outlined,
                              size: 16, color: AppTheme.primaryGreen),
                          label: const Text('Provider Portal',
                              style: TextStyle(fontSize: 12)),
                          onPressed: onNavigateToProvider,
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    OutlinedButton.icon(
                      key: const Key('home_logout_outlined_button'),
                      onPressed: isLoggingOut ? null : onLogout,
                      icon: isLoggingOut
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

  Widget _buildInfoTile({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppTheme.surfaceMuted,
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          ),
          child: Icon(icon, size: 20, color: AppTheme.primaryGreen),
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
  const SavedAddressesCard({super.key});

  @override
  State<SavedAddressesCard> createState() => _SavedAddressesCardState();
}

class _SavedAddressesCardState extends State<SavedAddressesCard> {
  ApiClient get _api => GoAuthService.instance.apiClient;

  List<dynamic> _addresses = [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadAddresses();
  }

  Future<void> _loadAddresses() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final res = await _api.getCustomerAddresses();
      if (mounted) {
        setState(() {
          _addresses = res is List ? res : [];
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _showAddressFormDialog(
      {Map<String, dynamic>? existingAddress}) async {
    final isEditing = existingAddress != null;
    final id = existingAddress?['id']?.toString() ?? '';
    final labelCtrl = TextEditingController(
        text: existingAddress?['label']?.toString() ?? 'Home');
    final line1Ctrl = TextEditingController(
        text: existingAddress?['address_line1']?.toString() ?? '');
    final line2Ctrl = TextEditingController(
        text: existingAddress?['address_line2']?.toString() ?? '');
    final cityCtrl = TextEditingController(
        text: existingAddress?['city']?.toString() ?? 'Hyderabad');
    final stateCtrl = TextEditingController(
        text: existingAddress?['state']?.toString() ?? 'Telangana');
    final postalCtrl = TextEditingController(
        text: existingAddress?['postal_code']?.toString() ?? '500081');
    bool isDefault =
        existingAddress?['is_default'] == true || _addresses.isEmpty;
    bool isSaving = false;
    String? dialogError;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(
              isEditing ? 'Edit Delivery Address' : 'Add Delivery Address'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (dialogError != null)
                    Container(
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(6)),
                      child: Text(dialogError!,
                          style:
                              const TextStyle(color: Colors.red, fontSize: 12)),
                    ),
                  TextField(
                    controller: labelCtrl,
                    decoration: const InputDecoration(
                        labelText:
                            'Label (e.g. Home, Office, Project Site A) *',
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
                          controller: postalCtrl,
                          decoration: const InputDecoration(
                              labelText: 'Postal Code *', isDense: true),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: const Text('Set as Default Address',
                        style: TextStyle(fontSize: 13)),
                    value: isDefault,
                    onChanged: (val) => setDialogState(() => isDefault = val),
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen,
                  foregroundColor: Colors.white),
              onPressed: isSaving
                  ? null
                  : () async {
                      if (labelCtrl.text.trim().isEmpty ||
                          line1Ctrl.text.trim().isEmpty) {
                        setDialogState(() => dialogError =
                            'Label and Address Line 1 are required.');
                        return;
                      }
                      setDialogState(() {
                        isSaving = true;
                        dialogError = null;
                      });
                      try {
                        final body = {
                          'label': labelCtrl.text.trim(),
                          'address_line1': line1Ctrl.text.trim(),
                          'address_line2': line2Ctrl.text.trim(),
                          'city': cityCtrl.text.trim(),
                          'state': stateCtrl.text.trim(),
                          'postal_code': postalCtrl.text.trim(),
                          'is_default': isDefault,
                        };
                        if (isEditing) {
                          await _api.updateCustomerAddress(id, body);
                        } else {
                          await _api.createCustomerAddress(body);
                        }
                        if (ctx.mounted) Navigator.pop(ctx);
                        _loadAddresses();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                                content: Text(isEditing
                                    ? 'Address updated!'
                                    : 'Address added!'),
                                backgroundColor: Colors.green),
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
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await _api.deleteCustomerAddress(id);
        _loadAddresses();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Address deleted'),
                backgroundColor: Colors.orange),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed: $e'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  Future<void> _setDefaultAddress(Map<String, dynamic> addr) async {
    final id = addr['id']?.toString() ?? '';
    try {
      await _api.setDefaultCustomerAddress(id);
      _loadAddresses();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Default address set!'),
              backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed: $e'), backgroundColor: Colors.red),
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
                Text(
                  'Delivery Addresses',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  style: TextButton.styleFrom(
                      foregroundColor: AppTheme.primaryGreen),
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
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(8)),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline,
                        color: Colors.red, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(_error!,
                            style: const TextStyle(
                                color: Colors.red, fontSize: 12))),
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
                        color: Colors.grey, size: 36),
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
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _addresses.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (ctx, i) {
                  final addr = _addresses[i] as Map<String, dynamic>;
                  final label = addr['label']?.toString() ?? 'Address';
                  final line1 = addr['address_line1']?.toString() ?? '';
                  final line2 = addr['address_line2']?.toString() ?? '';
                  final city = addr['city']?.toString() ?? '';
                  final state = addr['state']?.toString() ?? '';
                  final postal = addr['postal_code']?.toString() ?? '';
                  final isDefault = addr['is_default'] == true;

                  final fullLines = [
                    line1,
                    line2,
                    '$city, $state $postal'.trim()
                  ].where((s) => s.trim().isNotEmpty).join('\n');

                  return Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDefault
                          ? AppTheme.primaryGreenLight.withValues(alpha: 0.35)
                          : AppTheme.surfaceMuted,
                      borderRadius:
                          BorderRadius.circular(AppTheme.radiusMedium),
                      border: Border.all(
                        color: isDefault
                            ? AppTheme.primaryGreen.withValues(alpha: 0.5)
                            : AppTheme.borderSubtle,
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
                                color: isDefault
                                    ? AppTheme.primaryGreen
                                    : Colors.grey.shade700,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                label.toUpperCase(),
                                style: const TextStyle(
                                    color: Colors.white,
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
                                  color: Colors.green.shade100,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text('DEFAULT',
                                    style: TextStyle(
                                        color: Colors.green,
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold)),
                              ),
                            ],
                            const Spacer(),
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 16),
                              tooltip: 'Edit',
                              onPressed: () =>
                                  _showAddressFormDialog(existingAddress: addr),
                              visualDensity: VisualDensity.compact,
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline,
                                  size: 16, color: Colors.red),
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
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
          ],
        ),
      ),
    );
  }
}

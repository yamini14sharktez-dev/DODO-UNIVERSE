import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/responsive.dart';
import '../core/theme.dart';

class AddonOptionConfig {
  final ServiceCategoryItem service;
  String? componentId;
  bool isMandatory;
  bool allowVendorInclusion;
  bool allowVendorOptional;
  bool allowPartnerVendor;
  bool allowCustomerArranged;

  AddonOptionConfig({
    required this.service,
    this.componentId,
    this.isMandatory = false,
    this.allowVendorInclusion = true,
    this.allowVendorOptional = true,
    this.allowPartnerVendor = true,
    this.allowCustomerArranged = true,
  });

  Map<String, dynamic> toPayload() => {
        'addon_service_id': service.id,
        'is_mandatory': isMandatory,
        'allow_vendor_inclusion': allowVendorInclusion,
        'allow_vendor_optional': allowVendorOptional,
        'allow_partner_vendor': allowPartnerVendor,
        'allow_customer_arranged': allowCustomerArranged,
      };
}

class ConfigureAddonServicesView extends StatefulWidget {
  final List<ServiceCategoryItem> allServices;
  final Future<List<Map<String, dynamic>>> Function(String serviceId)?
      loadMappingsOverride;
  final Future<List<Map<String, dynamic>>> Function(
      String serviceId, List<Map<String, dynamic>> addons)? saveAddonsOverride;
  final VoidCallback? onSaved;

  const ConfigureAddonServicesView({
    super.key,
    required this.allServices,
    this.loadMappingsOverride,
    this.saveAddonsOverride,
    this.onSaved,
  });

  @override
  State<ConfigureAddonServicesView> createState() =>
      _ConfigureAddonServicesViewState();
}

class _ConfigureAddonServicesViewState
    extends State<ConfigureAddonServicesView> {
  final _client = AdminApiClient();
  final _searchCtrl = TextEditingController();

  String? _selectedMainServiceId;
  String _searchQuery = '';
  bool _isLoadingMappings = false;
  bool _isSaving = false;
  String? _error;

  /// Map of addonServiceId -> AddonOptionConfig
  final Map<String, AddonOptionConfig> _selectedAddons = {};

  List<ServiceCategoryItem> get _mainServices {
    return widget.allServices
        .where((c) =>
            (c.parentId == null || c.parentId!.isEmpty) &&
            c.isActive &&
            !c.isArchived)
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  ServiceCategoryItem? get _selectedMainService {
    if (_selectedMainServiceId == null) return null;
    for (final s in _mainServices) {
      if (s.id == _selectedMainServiceId) return s;
    }
    return null;
  }

  /// Candidate add-on services: all active root services EXCEPT the selected Main Service.
  List<ServiceCategoryItem> get _candidateAddons {
    final q = _searchQuery.trim().toLowerCase();
    return _mainServices.where((s) {
      if (s.id == _selectedMainServiceId) return false;
      if (q.isEmpty) return true;
      return s.name.toLowerCase().contains(q) ||
          s.slug.toLowerCase().contains(q);
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    _initSelection();
  }

  @override
  void didUpdateWidget(covariant ConfigureAddonServicesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedMainServiceId == null && _mainServices.isNotEmpty) {
      _initSelection();
    }
  }

  void _initSelection() {
    if (_mainServices.isNotEmpty) {
      _selectedMainServiceId = _mainServices.first.id;
      _loadExistingMappings(_selectedMainServiceId!);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadExistingMappings(String mainServiceId) async {
    setState(() {
      _isLoadingMappings = true;
      _error = null;
      _selectedAddons.clear();
    });

    try {
      final mappings = widget.loadMappingsOverride != null
          ? await widget.loadMappingsOverride!(mainServiceId)
          : await _client.getComponentsForService(mainServiceId);

      final serviceById = {for (final s in _mainServices) s.id: s};
      final serviceBySlug = {
        for (final s in _mainServices) s.slug.toLowerCase(): s
      };
      final serviceByName = {
        for (final s in _mainServices) s.name.toLowerCase(): s
      };

      final loaded = <String, AddonOptionConfig>{};
      for (final m in mappings) {
        final comp = m['component'] is Map
            ? Map<String, dynamic>.from(m['component'] as Map)
            : <String, dynamic>{};
        final linkedId = comp['linked_service_id']?.toString();
        final compKey =
            (comp['component_key'] ?? '').toString().toLowerCase().trim();
        final compName =
            (comp['display_name'] ?? '').toString().toLowerCase().trim();

        ServiceCategoryItem? matched;
        if (linkedId != null && linkedId.isNotEmpty) {
          matched = serviceById[linkedId];
        }
        matched ??= serviceBySlug[compKey] ??
            serviceBySlug[compKey.replaceAll('_', '-')] ??
            serviceByName[compName];

        if (matched != null && matched.id != mainServiceId) {
          final compId =
              (m['component_id'] ?? comp['id'] ?? '').toString().trim();
          loaded[matched.id] = AddonOptionConfig(
            service: matched,
            componentId: compId.isNotEmpty ? compId : null,
            isMandatory: m['is_mandatory'] == true,
            allowVendorInclusion: m['allow_vendor_inclusion'] ?? true,
            allowVendorOptional: m['allow_vendor_optional'] ?? true,
            allowPartnerVendor: m['allow_partner_vendor'] ?? true,
            allowCustomerArranged: m['allow_customer_arranged'] ?? true,
          );
        }
      }

      if (mounted) {
        setState(() {
          _selectedAddons
            ..clear()
            ..addAll(loaded);
          _isLoadingMappings = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoadingMappings = false;
        });
      }
    }
  }

  void _toggleAddon(ServiceCategoryItem service) {
    setState(() {
      if (_selectedAddons.containsKey(service.id)) {
        _selectedAddons.remove(service.id);
      } else {
        _selectedAddons[service.id] = AddonOptionConfig(service: service);
      }
    });
  }

  Future<void> _saveConfiguration() async {
    final mainId = _selectedMainServiceId;
    if (mainId == null || _isSaving) return;

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      final payload =
          _selectedAddons.values.map((cfg) => cfg.toPayload()).toList();
      if (widget.saveAddonsOverride != null) {
        await widget.saveAddonsOverride!(mainId, payload);
      } else {
        await _client.configureServiceAddons(mainId, payload);
        await _loadExistingMappings(mainId);
      }
      widget.onSaved?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Saved ${_selectedAddons.length} add-on service(s) for ${_selectedMainService?.name ?? 'service'}.',
            ),
            backgroundColor: AdminTheme.pine700,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save: $e'),
            backgroundColor: AdminTheme.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  IconData _iconForService(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('transport') ||
        lower.contains('truck') ||
        lower.contains('shifting') ||
        lower.contains('delivery')) {
      return Icons.local_shipping_outlined;
    }
    if (lower.contains('load') ||
        lower.contains('labour') ||
        lower.contains('labor') ||
        lower.contains('worker')) {
      return Icons.engineering_outlined;
    }
    if (lower.contains('driver')) return Icons.drive_eta_outlined;
    if (lower.contains('brick') || lower.contains('cement')) {
      return Icons.grid_view_rounded;
    }
    if (lower.contains('clean')) return Icons.cleaning_services_outlined;
    if (lower.contains('pack')) return Icons.inventory_2_outlined;
    if (lower.contains('storage')) return Icons.warehouse_outlined;
    return Icons.miscellaneous_services_outlined;
  }

  @override
  Widget build(BuildContext context) {
    if (_mainServices.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'No active Main Services found. Create Services first in the Services module.',
            style: TextStyle(color: AdminTheme.textSecondary),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return AdminResponsiveBuilder(
      mobile: (context, _) => _buildLayout(isDesktop: false, isMobile: true),
      tablet: (context, _) => _buildLayout(isDesktop: false, isMobile: false),
      desktop: (context, _) => _buildLayout(isDesktop: true, isMobile: false),
    );
  }

  Widget _buildLayout({required bool isDesktop, required bool isMobile}) {
    final leftContent = _buildConfigurationCard(isMobile: isMobile);
    final previewPanel = _buildCustomerPreviewPanel();

    if (isDesktop) {
      return SingleChildScrollView(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: leftContent),
            const SizedBox(width: 24),
            SizedBox(width: 340, child: previewPanel),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          leftContent,
          const SizedBox(height: 20),
          previewPanel,
        ],
      ),
    );
  }

  Widget _buildConfigurationCard({required bool isMobile}) {
    final selectedList = _selectedAddons.values.toList();

    return Container(
      padding: EdgeInsets.all(isMobile ? 16 : 24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_error != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: AdminTheme.error.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
                border:
                    Border.all(color: AdminTheme.error.withValues(alpha: 0.3)),
              ),
              child: Text(
                _error!,
                style: const TextStyle(color: AdminTheme.error, fontSize: 13),
              ),
            ),
          ],

          // STEP 1: Select Main Service
          _stepHeader(
            1,
            'Select Main Service',
            'Choose the service for which you want to link add-on services.',
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _selectedMainServiceId,
            isExpanded: true,
            decoration: InputDecoration(
              filled: true,
              fillColor: AdminTheme.background,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AdminTheme.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AdminTheme.border),
              ),
            ),
            items: _mainServices.map((s) {
              return DropdownMenuItem<String>(
                value: s.id,
                child: Row(
                  children: [
                    Icon(_iconForService(s.name),
                        size: 20, color: AdminTheme.pine700),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        s.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
            onChanged: (val) {
              if (val != null && val != _selectedMainServiceId) {
                setState(() => _selectedMainServiceId = val);
                _loadExistingMappings(val);
              }
            },
          ),

          const SizedBox(height: 24),

          // STEP 2: Choose Add-on Services
          _stepHeader(
            2,
            'Choose Add-on Services',
            'Select other existing services to be available as add-ons for ${_selectedMainService?.name ?? 'this service'}.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'Search services...',
              prefixIcon: const Icon(Icons.search, size: 20),
              filled: true,
              fillColor: AdminTheme.background,
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AdminTheme.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AdminTheme.border),
              ),
            ),
            onChanged: (v) => setState(() => _searchQuery = v),
          ),
          const SizedBox(height: 14),
          if (_isLoadingMappings)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_candidateAddons.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text(
                'No matching services available to link.',
                style: TextStyle(color: AdminTheme.textSecondary, fontSize: 13),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final cardWidth = isMobile
                    ? (constraints.maxWidth - 10) / 2
                    : (constraints.maxWidth >= 700
                        ? (constraints.maxWidth - 36) / 4
                        : (constraints.maxWidth - 24) / 3);
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: _candidateAddons.map((service) {
                    final isSelected = _selectedAddons.containsKey(service.id);
                    return InkWell(
                      onTap: () => _toggleAddon(service),
                      borderRadius: BorderRadius.circular(12),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: cardWidth.clamp(120.0, 240.0),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color:
                              isSelected ? AdminTheme.successBg : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isSelected
                                ? AdminTheme.success
                                : AdminTheme.border,
                            width: isSelected ? 1.6 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? AdminTheme.success.withValues(alpha: 0.12)
                                    : AdminTheme.background,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                _iconForService(service.name),
                                size: 18,
                                color: isSelected
                                    ? AdminTheme.success
                                    : AdminTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                service.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: AdminTheme.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              isSelected
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              size: 18,
                              color: isSelected
                                  ? AdminTheme.success
                                  : AdminTheme.border,
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),

          const SizedBox(height: 28),

          // STEP 3: Configure Options Matrix Table
          _stepHeader(
            3,
            'Configure Options',
            'Set how each linked add-on service should be offered by vendors and booked by customers.',
          ),
          const SizedBox(height: 12),
          if (selectedList.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AdminTheme.background,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AdminTheme.border),
              ),
              child: const Text(
                'No add-on services linked yet. Select services in Step 2 above to configure them here.',
                style: TextStyle(color: AdminTheme.textSecondary, fontSize: 13),
              ),
            )
          else
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AdminTheme.border),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowColor:
                      WidgetStateProperty.all(AdminTheme.background),
                  columnSpacing: 20,
                  columns: const [
                    DataColumn(
                        label: Text('Add-on Service',
                            style: TextStyle(fontWeight: FontWeight.w700))),
                    DataColumn(
                        label: Text('Mandatory',
                            style: TextStyle(fontWeight: FontWeight.w700))),
                    DataColumn(
                        label: Text('Include in Base Price',
                            style: TextStyle(fontWeight: FontWeight.w700))),
                    DataColumn(
                        label: Text('Optional Add-on',
                            style: TextStyle(fontWeight: FontWeight.w700))),
                    DataColumn(
                        label: Text('Partner Vendor',
                            style: TextStyle(fontWeight: FontWeight.w700))),
                    DataColumn(
                        label: Text('Customer Self-Arrange',
                            style: TextStyle(fontWeight: FontWeight.w700))),
                    DataColumn(
                        label: Text('Self-Arrange Fields',
                            style: TextStyle(fontWeight: FontWeight.w700))),
                  ],
                  rows: selectedList.map((cfg) {
                    return DataRow(
                      cells: [
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(_iconForService(cfg.service.name),
                                  size: 18, color: AdminTheme.pine700),
                              const SizedBox(width: 8),
                              Text(
                                cfg.service.name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                        DataCell(Switch.adaptive(
                          value: cfg.isMandatory,
                          activeTrackColor: AdminTheme.success,
                          onChanged: (v) => setState(() => cfg.isMandatory = v),
                        )),
                        DataCell(Switch.adaptive(
                          value: cfg.allowVendorInclusion,
                          activeTrackColor: AdminTheme.success,
                          onChanged: (v) =>
                              setState(() => cfg.allowVendorInclusion = v),
                        )),
                        DataCell(Switch.adaptive(
                          value: cfg.allowVendorOptional,
                          activeTrackColor: AdminTheme.success,
                          onChanged: (v) =>
                              setState(() => cfg.allowVendorOptional = v),
                        )),
                        DataCell(Switch.adaptive(
                          value: cfg.allowPartnerVendor,
                          activeTrackColor: AdminTheme.success,
                          onChanged: (v) =>
                              setState(() => cfg.allowPartnerVendor = v),
                        )),
                        DataCell(Switch.adaptive(
                          value: cfg.allowCustomerArranged,
                          activeTrackColor: AdminTheme.success,
                          onChanged: (v) =>
                              setState(() => cfg.allowCustomerArranged = v),
                        )),
                        DataCell(
                          !cfg.allowCustomerArranged
                              ? const Text('—',
                                  style: TextStyle(
                                      color: AdminTheme.textSecondary))
                              : (cfg.componentId == null ||
                                      cfg.componentId!.isEmpty)
                                  ? const Text(
                                      'Save first',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: AdminTheme.textSecondary,
                                      ),
                                    )
                                  : OutlinedButton.icon(
                                      onPressed: () =>
                                          _openSelfArrangeFieldsDialog(cfg),
                                      icon: const Icon(Icons.tune_rounded,
                                          size: 15),
                                      label: const Text('Fields'),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: AdminTheme.textPrimary,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 6),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),

          const SizedBox(height: 20),

          // Footer: How it works + Action Buttons
          Builder(builder: (context) {
            final infoBanner = Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AdminTheme.successBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AdminTheme.successBorder),
              ),
              child: const Row(
                children: [
                  Icon(Icons.lightbulb_outline,
                      size: 18, color: AdminTheme.success),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Linked services appear as Add-on Services when booking this Main Service. Unlinked services stay independent.',
                      style: TextStyle(
                          fontSize: 12, color: AdminTheme.textPrimary),
                    ),
                  ),
                ],
              ),
            );
            final actionButtons = Wrap(
              alignment: WrapAlignment.end,
              spacing: 10,
              runSpacing: 10,
              children: [
                OutlinedButton(
                  onPressed: _isSaving || _selectedMainServiceId == null
                      ? null
                      : () => _loadExistingMappings(_selectedMainServiceId!),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24)),
                  ),
                  child: const Text('Reset'),
                ),
                ElevatedButton.icon(
                  onPressed: _isSaving ? null : _saveConfiguration,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AdminTheme.black,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 22, vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24)),
                  ),
                  icon: _isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.save_outlined, size: 18),
                  label: Text(_isSaving ? 'Saving...' : 'Save Configuration'),
                ),
              ],
            );

            return AdminResponsiveRowColumn(
              isColumn: isMobile,
              crossAxisAlignment: isMobile
                  ? CrossAxisAlignment.stretch
                  : CrossAxisAlignment.center,
              children: [
                if (isMobile) infoBanner else Expanded(child: infoBanner),
                if (isMobile)
                  const SizedBox(height: 14)
                else
                  const SizedBox(width: 16),
                actionButtons,
              ],
            );
          }),
        ],
      ),
    );
  }

  Widget _stepHeader(int number, String title, String subtitle) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: const BoxDecoration(
            color: AdminTheme.black,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            '$number',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AdminTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AdminTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCustomerPreviewPanel() {
    final mainService = _selectedMainService;
    final addons = _selectedAddons.values.toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AdminTheme.successBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AdminTheme.successBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.visibility_outlined,
                  size: 18, color: AdminTheme.success),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Customer View Preview',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: AdminTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Phone mockup frame
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: AdminTheme.black, width: 3),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 48,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: AdminTheme.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AdminTheme.pine50,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        _iconForService(mainService?.name ?? ''),
                        color: AdminTheme.pine700,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            mainService?.name ?? 'Main Service',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const Text(
                            'Vendor Base Price • Live Booking',
                            style: TextStyle(
                              fontSize: 11,
                              color: AdminTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text(
                  'Add-on Services',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 8),
                if (addons.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AdminTheme.background,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Text(
                      'No add-ons linked. Customers will book this as a standalone service.',
                      style: TextStyle(
                          fontSize: 12, color: AdminTheme.textSecondary),
                    ),
                  )
                else
                  ...addons.map((cfg) {
                    final tags = <String>[];
                    if (cfg.isMandatory) tags.add('Required');
                    if (cfg.allowPartnerVendor) tags.add('Partner Vendor');
                    if (cfg.allowCustomerArranged) tags.add('Self-Arrange');

                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AdminTheme.background,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AdminTheme.border),
                      ),
                      child: Row(
                        children: [
                          Icon(_iconForService(cfg.service.name),
                              size: 18, color: AdminTheme.success),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  cfg.service.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12.5,
                                  ),
                                ),
                                if (tags.isNotEmpty)
                                  Text(
                                    tags.join(' • '),
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: AdminTheme.textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Icon(
                            cfg.isMandatory
                                ? Icons.check_circle
                                : Icons.toggle_on,
                            color: AdminTheme.success,
                            size: 22,
                          ),
                        ],
                      ),
                    );
                  }),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    color: AdminTheme.black,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    'Add to Cart',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AdminTheme.border),
            ),
            child: const Row(
              children: [
                Icon(Icons.check_circle, size: 16, color: AdminTheme.pine700),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Linked services will appear as add-on options for customers.',
                    style: TextStyle(fontSize: 11.5, color: AdminTheme.pine900),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openSelfArrangeFieldsDialog(AddonOptionConfig cfg) async {
    final compId = cfg.componentId;
    if (compId == null || compId.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _SelfArrangeFieldsDialog(
        client: _client,
        componentId: compId,
        addonServiceName: cfg.service.name,
        mainServiceName: _selectedMainService?.name ?? 'Main Service',
      ),
    );
  }
}

class _SelfArrangeFieldsDialog extends StatefulWidget {
  final AdminApiClient client;
  final String componentId;
  final String addonServiceName;
  final String mainServiceName;

  const _SelfArrangeFieldsDialog({
    required this.client,
    required this.componentId,
    required this.addonServiceName,
    required this.mainServiceName,
  });

  @override
  State<_SelfArrangeFieldsDialog> createState() =>
      _SelfArrangeFieldsDialogState();
}

class _SelfArrangeFieldsDialogState extends State<_SelfArrangeFieldsDialog> {
  final _labelCtrl = TextEditingController();
  String _fieldType = 'text';
  bool _isRequired = true;
  bool _isLoading = true;
  bool _isSubmitting = false;
  List<Map<String, dynamic>> _fields = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadFields();
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadFields() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final list = await widget.client.getRequirementFields(widget.componentId);
      if (mounted) {
        setState(() {
          _fields = list;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _addField() async {
    final label = _labelCtrl.text.trim();
    if (label.isEmpty || _isSubmitting) return;
    final key = label
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    setState(() => _isSubmitting = true);
    try {
      await widget.client.createRequirementField(widget.componentId, {
        'field_key': key.isNotEmpty
            ? key
            : 'field_${DateTime.now().millisecondsSinceEpoch}',
        'field_label': label,
        'field_type': _fieldType,
        'is_required': _isRequired,
        'applies_to': 'WHEN_CUSTOMER_ARRANGES',
        'display_order': _fields.length,
      });
      _labelCtrl.clear();
      await _loadFields();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to add field: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _deleteField(String fieldId) async {
    try {
      await widget.client.deleteRequirementField(fieldId);
      await _loadFields();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to delete field: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Self-Arrange Fields — ${widget.addonServiceName}',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AdminTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Asked ONLY if the customer selects "No, Self-Arrange" for ${widget.addonServiceName} (for ${widget.mainServiceName}). Leave empty for zero extra fields.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AdminTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AdminTheme.background,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AdminTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AdminResponsiveRowColumn(
                      spacing: 10,
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _labelCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Field Label (e.g. Driver Name)',
                              isDense: true,
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _fieldType,
                            decoration: const InputDecoration(
                              labelText: 'Type',
                              isDense: true,
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(),
                            ),
                            items: const [
                              DropdownMenuItem(
                                  value: 'text', child: Text('Text')),
                              DropdownMenuItem(
                                  value: 'phone', child: Text('Phone')),
                              DropdownMenuItem(
                                  value: 'number', child: Text('Number')),
                              DropdownMenuItem(
                                  value: 'boolean', child: Text('Yes / No')),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _fieldType = v);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Checkbox(
                          value: _isRequired,
                          onChanged: (v) =>
                              setState(() => _isRequired = v ?? true),
                        ),
                        const Text('Required', style: TextStyle(fontSize: 13)),
                        const Spacer(),
                        ElevatedButton.icon(
                          onPressed: _isSubmitting ? null : _addField,
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('Add Field'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AdminTheme.black,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                        ? Center(child: Text('Error: $_error'))
                        : _fields.isEmpty
                            ? const Center(
                                child: Text(
                                  'No self-arrange fields configured.\nCustomers can select Self-Arrange with zero extra inputs.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: AdminTheme.textSecondary,
                                  ),
                                ),
                              )
                            : ListView.separated(
                                itemCount: _fields.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (_, i) {
                                  final f = _fields[i];
                                  final id = f['id']?.toString() ?? '';
                                  final label =
                                      (f['field_label'] ?? f['field_key'] ?? '')
                                          .toString();
                                  final type =
                                      (f['field_type'] ?? 'text').toString();
                                  final req = f['is_required'] == true;
                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 10),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(10),
                                      border:
                                          Border.all(color: AdminTheme.border),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                label,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 13.5,
                                                ),
                                              ),
                                              Text(
                                                '$type • ${req ? 'Required' : 'Optional'}',
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  color:
                                                      AdminTheme.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Delete field',
                                          onPressed: id.isEmpty
                                              ? null
                                              : () => _deleteField(id),
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            color: AdminTheme.error,
                                            size: 20,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

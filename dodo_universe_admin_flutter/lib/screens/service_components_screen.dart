import 'dart:convert';
import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/responsive.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/admin_badge.dart';
import '../widgets/empty_state_view.dart';

class ServiceComponentsScreen extends StatefulWidget {
  const ServiceComponentsScreen({super.key});

  @override
  State<ServiceComponentsScreen> createState() =>
      _ServiceComponentsScreenState();
}

class _ServiceComponentsScreenState extends State<ServiceComponentsScreen>
    with AdminAutoRefreshMixin {
  final _client = AdminApiClient();

  @override
  Set<AdminSyncTopic> get syncTopics => const {
        AdminSyncTopic.serviceComponents,
        AdminSyncTopic.servicesCategories,
      };

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadData(silent: silent);
  List<Map<String, dynamic>> _components = [];
  List<ServiceCategoryItem> _services = [];
  bool _isLoading = true;
  String? _error;

  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData({bool silent = false}) async {
    if (!silent && _components.isEmpty) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final comps = await _client.getServiceComponents();
      final cats = await _client.getCategories();
      if (mounted) {
        setState(() {
          _components = comps;
          _services = cats;
          _error = null;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_components.isEmpty) {
            _error = e.toString();
          }
          _isLoading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> get _filteredComponents {
    if (_searchQuery.trim().isEmpty) return _components;
    final q = _searchQuery.toLowerCase();
    return _components.where((c) {
      final name = (c['display_name'] ?? '').toString().toLowerCase();
      final key = (c['component_key'] ?? '').toString().toLowerCase();
      final desc = (c['description'] ?? '').toString().toLowerCase();
      return name.contains(q) || key.contains(q) || desc.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return AdminResponsiveBuilder(
      mobile: (context, _) => _buildView(isMobile: true),
      tablet: (context, _) => _buildView(isMobile: false, isTablet: true),
      desktop: (context, _) => _buildView(isMobile: false),
    );
  }

  Widget _buildView({required bool isMobile, bool isTablet = false}) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(isMobile),
            const SizedBox(height: 20),
            _buildSearchAndFilters(isMobile),
            const SizedBox(height: 20),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('Error: $_error',
                                  style:
                                      const TextStyle(color: AdminTheme.black)),
                              const SizedBox(height: 12),
                              ElevatedButton(
                                  onPressed: _loadData,
                                  child: const Text('Retry')),
                            ],
                          ),
                        )
                      : _filteredComponents.isEmpty
                          ? const EmptyStateView(
                              title: 'No Service Components Found',
                              message:
                                  'Create modular service components (Material, Transport, Loading, Unloading, Installation) to link to Main Services.',
                              icon: Icons.extension_outlined,
                            )
                          : _buildComponentsTable(isMobile),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(bool isMobile) {
    return AdminResponsiveRowColumn(
      isColumn: isMobile,
      crossAxisAlignment:
          isMobile ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Reusable Service Components',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: AdminTheme.textPrimary,
                  ),
            ),
            const SizedBox(height: 4),
            Text(
              'Define modular building blocks (Material, Logistics, Labor) and attach dynamic requirement schemas for each Main Service.',
              style: TextStyle(color: AdminTheme.textSecondary, fontSize: 13),
            ),
          ],
        ),
        if (isMobile) const SizedBox(height: 16),
        ElevatedButton.icon(
          onPressed: () => _showComponentDialog(),
          style: ElevatedButton.styleFrom(
            backgroundColor: AdminTheme.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add Component',
              style: TextStyle(fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }

  Widget _buildSearchAndFilters(bool isMobile) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AdminTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'Search component by name, slug or description...',
                prefixIcon: const Icon(Icons.search, size: 20),
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                isDense: true,
              ),
              onChanged: (val) => setState(() => _searchQuery = val),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComponentsTable(bool isMobile) {
    return Container(
      decoration: BoxDecoration(
        color: AdminTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AdminTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SingleChildScrollView(
          child: DataTable(
            headingRowColor: MaterialStateProperty.all(AdminTheme.surfaceAlt),
            columns: const [
              DataColumn(
                  label: Text('Component',
                      style: TextStyle(fontWeight: FontWeight.bold))),
              DataColumn(
                  label: Text('Slug (Key)',
                      style: TextStyle(fontWeight: FontWeight.bold))),
              DataColumn(
                  label: Text('Pricing Type',
                      style: TextStyle(fontWeight: FontWeight.bold))),
              DataColumn(
                  label: Text('Status',
                      style: TextStyle(fontWeight: FontWeight.bold))),
              DataColumn(
                  label: Text('Approval Req.',
                      style: TextStyle(fontWeight: FontWeight.bold))),
              DataColumn(
                  label: Text('Sort Order',
                      style: TextStyle(fontWeight: FontWeight.bold))),
              DataColumn(
                  label: Text('Actions',
                      style: TextStyle(fontWeight: FontWeight.bold))),
            ],
            rows: _filteredComponents.map((c) {
              final id = c['id']?.toString() ?? '';
              final name = c['display_name'] ?? '';
              final key = c['component_key'] ?? '';
              final desc = c['description'] ?? '';
              final pricingType = c['pricing_type'] ?? 'unit_multiplier';
              final isActive = c['is_active'] == true;
              final reqApproval = c['requires_approval'] == true;
              final sortOrder = c['sort_order']?.toString() ?? '0';

              return DataRow(
                cells: [
                  DataCell(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(name,
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        if (desc.isNotEmpty)
                          Text(
                            desc,
                            style: TextStyle(
                                color: AdminTheme.textSecondary, fontSize: 11),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  DataCell(
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: AdminTheme.white,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(key,
                          style: const TextStyle(
                              fontFamily: 'monospace', fontSize: 12)),
                    ),
                  ),
                  DataCell(AdminBadge(
                      label: _formatPricingType(pricingType), status: 'info')),
                  DataCell(
                    AdminBadge(
                      label: isActive ? 'Active' : 'Disabled',
                      status: isActive ? 'approved' : 'rejected',
                    ),
                  ),
                  DataCell(
                    Text(reqApproval ? 'Yes (Docs Req.)' : 'No',
                        style: TextStyle(
                            fontSize: 13,
                            color: reqApproval
                                ? AdminTheme.black
                                : AdminTheme.black)),
                  ),
                  DataCell(Text(sortOrder)),
                  DataCell(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          tooltip: 'Edit Component',
                          onPressed: () => _showComponentDialog(component: c),
                        ),
                        IconButton(
                          icon: const Icon(Icons.dynamic_form_outlined,
                              size: 18, color: AdminTheme.info),
                          tooltip: 'Dynamic Requirement Fields',
                          onPressed: () => _showRequirementsDialog(c),
                        ),
                        IconButton(
                          icon: const Icon(Icons.link,
                              size: 18, color: AdminTheme.purple),
                          tooltip: 'Map to Main Services',
                          onPressed: () => _showServiceMappingDialog(c),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline,
                              size: 18, color: AdminTheme.error),
                          tooltip: 'Delete / Archive Component',
                          onPressed: () => _confirmDeleteComponent(c),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  String _formatPricingType(String type) {
    switch (type) {
      case 'unit_multiplier':
        return 'Per Unit Multiplier';
      case 'fixed_flat':
        return 'Fixed Flat Rate';
      case 'distance_matrix':
        return 'Distance / KM Rate';
      case 'tiered_slab':
        return 'Tiered Slabs';
      case 'custom_quote':
        return 'Custom Quote';
      default:
        return type;
    }
  }

  void _showComponentDialog({Map<String, dynamic>? component}) {
    final isEdit = component != null;
    final keyCtrl =
        TextEditingController(text: component?['component_key'] ?? '');
    final nameCtrl =
        TextEditingController(text: component?['display_name'] ?? '');
    final descCtrl =
        TextEditingController(text: component?['description'] ?? '');
    final iconCtrl = TextEditingController(text: component?['icon_name'] ?? '');
    final sortCtrl =
        TextEditingController(text: (component?['sort_order'] ?? 0).toString());

    String pricingType = component?['pricing_type'] ?? 'unit_multiplier';
    bool isActive = component?['is_active'] ?? true;
    bool requiresApproval = component?['requires_approval'] ?? false;
    bool isSaving = false;
    String? dialogError;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
              isEdit ? 'Edit Service Component' : 'Create Service Component'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (dialogError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(dialogError!,
                          style: const TextStyle(
                              color: AdminTheme.black, fontSize: 13)),
                    ),
                  if (!isEdit)
                    TextField(
                      controller: keyCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Component Key / Slug *',
                        hintText:
                            'e.g. transportation, unloading, crane_service',
                        isDense: true,
                      ),
                    ),
                  if (!isEdit) const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Display Name *',
                      hintText: 'e.g. Transportation / Delivery',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Description',
                      hintText:
                          'Explain what this component offers to vendors and customers',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: pricingType,
                    decoration: const InputDecoration(
                        labelText: 'Pricing Calculation Model', isDense: true),
                    items: const [
                      DropdownMenuItem(
                          value: 'unit_multiplier',
                          child: Text('Per Unit Multiplier (Qty x Rate)')),
                      DropdownMenuItem(
                          value: 'fixed_flat', child: Text('Fixed Flat Rate')),
                      DropdownMenuItem(
                          value: 'distance_matrix',
                          child: Text('Distance / KM Rate')),
                      DropdownMenuItem(
                          value: 'tiered_slab',
                          child: Text('Tiered Slabs (Volume Brackets)')),
                      DropdownMenuItem(
                          value: 'custom_quote',
                          child: Text('Custom Quote / Inspection')),
                    ],
                    onChanged: (val) {
                      if (val != null) setDialogState(() => pricingType = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: iconCtrl,
                          decoration: const InputDecoration(
                              labelText: 'Icon Name / Code',
                              hintText: 'local_shipping',
                              isDense: true),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: sortCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                              labelText: 'Sort Order', isDense: true),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    title: const Text('Active for Listings',
                        style: TextStyle(fontSize: 14)),
                    subtitle: const Text(
                        'When disabled, vendors cannot offer this component',
                        style: TextStyle(fontSize: 12)),
                    value: isActive,
                    onChanged: (val) => setDialogState(() => isActive = val),
                    contentPadding: EdgeInsets.zero,
                  ),
                  SwitchListTile(
                    title: const Text('Requires Document Approval',
                        style: TextStyle(fontSize: 14)),
                    subtitle: const Text(
                        'Vendors must upload verified licenses to offer this component',
                        style: TextStyle(fontSize: 12)),
                    value: requiresApproval,
                    onChanged: (val) =>
                        setDialogState(() => requiresApproval = val),
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSaving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AdminTheme.primary,
                  foregroundColor: Colors.white),
              onPressed: isSaving
                  ? null
                  : () async {
                      if (nameCtrl.text.trim().isEmpty ||
                          (!isEdit && keyCtrl.text.trim().isEmpty)) {
                        setDialogState(
                            () => dialogError = 'Name and key are required');
                        return;
                      }
                      setDialogState(() {
                        isSaving = true;
                        dialogError = null;
                      });
                      try {
                        final sortOrder =
                            int.tryParse(sortCtrl.text.trim()) ?? 0;
                        if (isEdit) {
                          await _client
                              .updateServiceComponent(component['id'], {
                            'display_name': nameCtrl.text.trim(),
                            'description': descCtrl.text.trim(),
                            'icon_name': iconCtrl.text.trim(),
                            'pricing_type': pricingType,
                            'is_active': isActive,
                            'requires_approval': requiresApproval,
                            'sort_order': sortOrder,
                          });
                        } else {
                          await _client.createServiceComponent({
                            'component_key': keyCtrl.text.trim(),
                            'display_name': nameCtrl.text.trim(),
                            'description': descCtrl.text.trim(),
                            'icon_name': iconCtrl.text.trim(),
                            'pricing_type': pricingType,
                            'requires_approval': requiresApproval,
                            'sort_order': sortOrder,
                          });
                        }
                        if (mounted) {
                          Navigator.pop(ctx);
                          AdminSyncService.instance.invalidate(const [
                            AdminSyncTopic.serviceComponents,
                          ]);
                        }
                      } catch (e) {
                        setDialogState(() {
                          dialogError = e.toString();
                          isSaving = false;
                        });
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : Text(isEdit ? 'Save Changes' : 'Create Component'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _applyTransportTemplate(String compId) async {
    final templateFields = [
      {
        'field_key': 'vehicle_number',
        'field_label': 'Truck / Vehicle Registration Number',
        'field_type': 'text',
        'is_required': true,
        'applies_to': 'WHEN_CUSTOMER_ARRANGES',
        'sort_order': 1,
        'options': [],
        'validation_rules': {},
      },
      {
        'field_key': 'driver_name',
        'field_label': 'Driver / Transporter Name',
        'field_type': 'text',
        'is_required': true,
        'applies_to': 'WHEN_CUSTOMER_ARRANGES',
        'sort_order': 2,
        'options': [],
        'validation_rules': {},
      },
      {
        'field_key': 'driver_phone',
        'field_label': 'Driver Contact Mobile Number',
        'field_type': 'number',
        'is_required': true,
        'applies_to': 'WHEN_CUSTOMER_ARRANGES',
        'sort_order': 3,
        'options': [],
        'validation_rules': {},
      },
      {
        'field_key': 'pickup_datetime',
        'field_label': 'Expected Pickup Date & Time',
        'field_type': 'text',
        'is_required': true,
        'applies_to': 'WHEN_CUSTOMER_ARRANGES',
        'sort_order': 4,
        'options': [],
        'validation_rules': {},
      },
      {
        'field_key': 'responsibility_agreement',
        'field_label':
            'Customer Responsibility: I agree to inspect and assume full transit liability for materials upon loading onto my arranged vehicle',
        'field_type': 'boolean',
        'is_required': true,
        'applies_to': 'WHEN_CUSTOMER_ARRANGES',
        'sort_order': 5,
        'options': [],
        'validation_rules': {},
      },
    ];

    try {
      final existing = await _client.getRequirementFields(compId);
      final existingKeys =
          existing.map((f) => f['field_key']?.toString()).toSet();

      for (final f in templateFields) {
        if (!existingKeys.contains(f['field_key'])) {
          await _client.createRequirementField(compId, f);
        }
      }
    } catch (_) {}
  }

  void _showRequirementsDialog(Map<String, dynamic> component) async {
    final compId = component['id']?.toString() ?? '';
    final compName = component['display_name'] ?? 'Component';
    List<Map<String, dynamic>> fields = [];
    bool isLoadingFields = true;
    bool hasStartedFetch = false;
    String? fieldError;

    Future<void> fetchFields(StateSetter setDialogState) async {
      try {
        final list = await _client.getRequirementFields(compId);
        setDialogState(() {
          fields = list;
          isLoadingFields = false;
        });
      } catch (e) {
        setDialogState(() {
          fieldError = e.toString();
          isLoadingFields = false;
        });
      }
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          if (!hasStartedFetch) {
            hasStartedFetch = true;
            fetchFields(setDialogState);
          }

          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          const Icon(Icons.dynamic_form_outlined,
                              color: AdminTheme.black, size: 22),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Dynamic Form & Responsibility: $compName',
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AdminTheme.pine700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                      ),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Add Field',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.bold)),
                      onPressed: () => _showAddFieldDialog(
                          compId, () => fetchFields(setDialogState)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Define dynamic fields customers must fill during checkout (e.g. when vendor does not provide transport, customer takes responsibility and enters vehicle & driver details).',
                  style: TextStyle(fontSize: 11, color: AdminTheme.black),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AdminTheme.white,
                        foregroundColor: AdminTheme.black,
                        elevation: 0,
                        side: BorderSide(color: AdminTheme.black),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                      ),
                      icon: const Icon(Icons.bolt,
                          size: 16, color: AdminTheme.black),
                      label: const Text(
                          'Apply Transport Responsibility Template (5 Fields)',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.bold)),
                      onPressed: () async {
                        setDialogState(() => isLoadingFields = true);
                        await _applyTransportTemplate(compId);
                        fetchFields(setDialogState);
                      },
                    ),
                  ],
                ),
              ],
            ),
            content: SizedBox(
              width: 680,
              height: 420,
              child: isLoadingFields
                  ? const Center(child: CircularProgressIndicator())
                  : fieldError != null
                      ? Center(
                          child: Text('Error: $fieldError',
                              style: const TextStyle(color: AdminTheme.black)))
                      : fields.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24.0),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.list_alt_outlined,
                                        size: 48, color: AdminTheme.black),
                                    const SizedBox(height: 12),
                                    const Text(
                                      'No dynamic fields defined yet for this component.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14),
                                    ),
                                    const SizedBox(height: 6),
                                    const Text(
                                      'Click "Apply Transport Responsibility Template" above to instantly generate Vehicle No, Driver Name, Mobile & Responsibility Agreement, or click "Add Field" to create custom fields.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          color: AdminTheme.black,
                                          fontSize: 12),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              itemCount: fields.length,
                              separatorBuilder: (_, __) => const Divider(),
                              itemBuilder: (ctx, idx) {
                                final f = fields[idx];
                                final fId = f['id']?.toString() ?? '';
                                final fKey = f['field_key'] ?? '';
                                final fLabel =
                                    f['field_label'] ?? f['label'] ?? '';
                                final fType = f['field_type'] ?? 'text';
                                final isReq = f['is_required'] == true;

                                final appliesTo =
                                    f['applies_to']?.toString() ?? 'ALWAYS';
                                Color badgeBg = AdminTheme.infoBg;
                                Color badgeFg = AdminTheme.info;
                                Color badgeBorder = AdminTheme.infoBorder;
                                String badgeLabel = 'ALWAYS REQUIRED';
                                if (appliesTo == 'WHEN_VENDOR_PROVIDES') {
                                  badgeBg = AdminTheme.successBg;
                                  badgeFg = AdminTheme.success;
                                  badgeBorder = AdminTheme.successBorder;
                                  badgeLabel = 'WHEN VENDOR DELIVERS';
                                } else if (appliesTo ==
                                    'WHEN_CUSTOMER_ARRANGES') {
                                  badgeBg = AdminTheme.warningBg;
                                  badgeFg = AdminTheme.warning;
                                  badgeBorder = AdminTheme.warningBorder;
                                  badgeLabel = 'WHEN CUSTOMER ARRANGES';
                                } else if (appliesTo == 'RESPONSIBLE_PARTY') {
                                  badgeBg = AdminTheme.pine50;
                                  badgeFg = AdminTheme.pine700;
                                  badgeBorder = AdminTheme.pine700;
                                  badgeLabel =
                                      'RESPONSIBLE PARTY (CUSTOMER / VENDOR)';
                                } else if (appliesTo == 'RESPONSIBLE_PARTY') {
                                  badgeBg = AdminTheme.pine50;
                                  badgeFg = AdminTheme.pine700;
                                  badgeBorder = AdminTheme.pine700;
                                  badgeLabel = 'RESPONSIBLE PARTY (CUSTOMER / VENDOR)';
                                }

                                return ListTile(
                                  dense: true,
                                  title: Row(
                                    children: [
                                      Expanded(
                                          child: Text(fLabel,
                                              style: const TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: 13))),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: badgeBg,
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          border:
                                              Border.all(color: badgeBorder),
                                        ),
                                        child: Text(badgeLabel,
                                            style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold,
                                                color: badgeFg)),
                                      ),
                                    ],
                                  ),
                                  subtitle: Text(
                                    'Key: $fKey | Type: $fType | ${isReq ? "Required" : "Optional"}${(f['placeholder']?.toString() ?? '').isNotEmpty ? " | Hint: ${f['placeholder']}" : ""}',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (idx > 0)
                                        IconButton(
                                          icon: const Icon(Icons.arrow_upward,
                                              size: 16,
                                              color: AdminTheme.black),
                                          tooltip: 'Move Up',
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(),
                                          onPressed: () async {
                                            final reordered =
                                                List<Map<String, dynamic>>.from(
                                                    fields);
                                            final moved =
                                                reordered.removeAt(idx);
                                            reordered.insert(idx - 1, moved);
                                            final ids = reordered
                                                .map((e) => e['id'].toString())
                                                .toList();
                                            await _client
                                                .reorderRequirementFields(
                                                    compId, ids);
                                            fetchFields(setDialogState);
                                          },
                                        ),
                                      if (idx < fields.length - 1) ...[
                                        const SizedBox(width: 4),
                                        IconButton(
                                          icon: const Icon(Icons.arrow_downward,
                                              size: 16,
                                              color: AdminTheme.black),
                                          tooltip: 'Move Down',
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(),
                                          onPressed: () async {
                                            final reordered =
                                                List<Map<String, dynamic>>.from(
                                                    fields);
                                            final moved =
                                                reordered.removeAt(idx);
                                            reordered.insert(idx + 1, moved);
                                            final ids = reordered
                                                .map((e) => e['id'].toString())
                                                .toList();
                                            await _client
                                                .reorderRequirementFields(
                                                    compId, ids);
                                            fetchFields(setDialogState);
                                          },
                                        ),
                                      ],
                                      const SizedBox(width: 6),
                                      IconButton(
                                        icon: const Icon(Icons.edit_outlined,
                                            size: 18,
                                            color: AdminTheme.primary),
                                        tooltip: 'Edit Field',
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                        onPressed: () => _showAddFieldDialog(
                                          compId,
                                          () => fetchFields(setDialogState),
                                          existingField: f,
                                          defaultSortOrder: idx,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline,
                                            size: 18, color: AdminTheme.black),
                                        tooltip: 'Delete Field',
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                        onPressed: () async {
                                          await _client
                                              .deleteRequirementField(fId);
                                          fetchFields(setDialogState);
                                        },
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close')),
            ],
          );
        },
      ),
    );
  }

  void _showAddFieldDialog(
    String compId,
    VoidCallback onAdded, {
    Map<String, dynamic>? existingField,
    int defaultSortOrder = 0,
  }) {
    final isEdit = existingField != null;
    final fieldId = existingField?['id']?.toString() ?? '';
    final keyCtrl = TextEditingController(
        text: existingField?['field_key']?.toString() ?? '');
    final labelCtrl = TextEditingController(
        text: existingField?['field_label']?.toString() ?? '');
    final placeholderCtrl = TextEditingController(
        text: existingField?['placeholder']?.toString() ?? '');
    final helpTextCtrl = TextEditingController(
        text: existingField?['help_text']?.toString() ?? '');
    final sortCtrl = TextEditingController(
        text: (existingField?['sort_order'] ?? defaultSortOrder).toString());

    final existingOpts = existingField?['options'] is List
        ? (existingField!['options'] as List)
            .map((e) => e.toString())
            .join(', ')
        : '';
    final optionsCtrl = TextEditingController(text: existingOpts);

    final valRules = existingField?['validation_rules'] is Map
        ? Map<String, dynamic>.from(existingField!['validation_rules'] as Map)
        : <String, dynamic>{};
    final minLenCtrl =
        TextEditingController(text: valRules['min_length']?.toString() ?? '');
    final maxLenCtrl =
        TextEditingController(text: valRules['max_length']?.toString() ?? '');
    final patternCtrl =
        TextEditingController(text: valRules['pattern']?.toString() ?? '');

    String fieldType = existingField?['field_type']?.toString() ?? 'text';
    const validTypes = [
      'text',
      'phone',
      'number',
      'date',
      'time',
      'select',
      'location',
      'image',
      'boolean'
    ];
    if (!validTypes.contains(fieldType)) fieldType = 'text';

    String appliesTo = existingField?['applies_to']?.toString() ?? 'ALWAYS';
    const validApplies = [
      'ALWAYS',
      'WHEN_VENDOR_PROVIDES',
      'WHEN_CUSTOMER_ARRANGES',
      'RESPONSIBLE_PARTY',
    ];
    if (!validApplies.contains(appliesTo)) appliesTo = 'ALWAYS';

    bool isRequired = existingField?['is_required'] == true;
    bool isSaving = false;
    String? err;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title:
              Text(isEdit ? 'Edit Requirement Field' : 'Add Requirement Field'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 560),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (err != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(err!,
                          style: const TextStyle(
                              color: AdminTheme.black, fontSize: 13)),
                    ),
                  TextField(
                    controller: labelCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Field Label (Customer Facing) *',
                      hintText: 'e.g. Driver Name, Driver Phone Number',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (val) {
                      if (!isEdit && keyCtrl.text.trim().isEmpty) {
                        // Don't force, let admin type or keep clean
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: keyCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Field Key (Slug) *',
                      hintText: 'e.g. driver_name, driver_phone',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: fieldType,
                    decoration: const InputDecoration(
                      labelText: 'Input Type *',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(value: 'text', child: Text('Text')),
                      DropdownMenuItem(
                          value: 'phone', child: Text('Phone Number')),
                      DropdownMenuItem(value: 'number', child: Text('Number')),
                      DropdownMenuItem(value: 'date', child: Text('Date')),
                      DropdownMenuItem(value: 'time', child: Text('Time')),
                      DropdownMenuItem(
                          value: 'select', child: Text('Dropdown Selection')),
                      DropdownMenuItem(
                          value: 'boolean', child: Text('Yes / No Toggle')),
                      DropdownMenuItem(
                          value: 'location', child: Text('Location & GPS')),
                      DropdownMenuItem(
                          value: 'image', child: Text('Photo Upload')),
                    ],
                    onChanged: (val) {
                      if (val != null) setDialogState(() => fieldType = val);
                    },
                  ),
                  if (fieldType == 'select') ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: optionsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Dropdown Options (comma-separated) *',
                        hintText: 'Option A, Option B, Option C',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: appliesTo,
                    decoration: const InputDecoration(
                      labelText: 'Applicability Condition *',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: 'ALWAYS',
                          child: Text('ALWAYS (Regardless of offering mode)')),
                      DropdownMenuItem(
                          value: 'WHEN_VENDOR_PROVIDES',
                          child: Text('WHEN_VENDOR_PROVIDES')),
                  DropdownMenuItem(
                      value: 'WHEN_CUSTOMER_ARRANGES',
                      child: Text('WHEN_CUSTOMER_ARRANGES')),
                  DropdownMenuItem(
                      value: 'RESPONSIBLE_PARTY',
                      child: Text(
                          'RESPONSIBLE_PARTY (Customer or Vendor fills)')),
                      DropdownMenuItem(
                          value: 'RESPONSIBLE_PARTY',
                          child: Text(
                              'RESPONSIBLE_PARTY (Customer or Vendor fills)')),
                    ],
                    onChanged: (val) {
                      if (val != null) setDialogState(() => appliesTo = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: placeholderCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Placeholder (Optional)',
                      hintText: 'e.g. Enter 10-digit mobile number',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: helpTextCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Help Text (Optional)',
                      hintText: 'Short guidance shown below the field',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: minLenCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Min Length',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: maxLenCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Max Length',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: sortCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Sort Order',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: patternCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Validation Regex Pattern (Optional)',
                      hintText: 'e.g. ^[0-9]{10}\$',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: const Text('Required Field'),
                    value: isRequired,
                    onChanged: (val) => setDialogState(() => isRequired = val),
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
                  backgroundColor: AdminTheme.primary,
                  foregroundColor: Colors.white),
              onPressed: isSaving
                  ? null
                  : () async {
                      if (keyCtrl.text.trim().isEmpty ||
                          labelCtrl.text.trim().isEmpty) {
                        setDialogState(() =>
                            err = 'Field Key and Field Label are required');
                        return;
                      }
                      final optsList = fieldType == 'select'
                          ? optionsCtrl.text
                              .split(',')
                              .map((e) => e.trim())
                              .where((e) => e.isNotEmpty)
                              .toList()
                          : <String>[];
                      final rules = <String, dynamic>{};
                      final minL = int.tryParse(minLenCtrl.text.trim());
                      final maxL = int.tryParse(maxLenCtrl.text.trim());
                      if (minL != null) rules['min_length'] = minL;
                      if (maxL != null) rules['max_length'] = maxL;
                      if (patternCtrl.text.trim().isNotEmpty)
                        rules['pattern'] = patternCtrl.text.trim();

                      final payload = {
                        'field_key': keyCtrl.text.trim(),
                        'field_label': labelCtrl.text.trim(),
                        'field_type': fieldType,
                        'is_required': isRequired,
                        'applies_to': appliesTo,
                        'placeholder': placeholderCtrl.text.trim(),
                        'help_text': helpTextCtrl.text.trim(),
                        'sort_order': int.tryParse(sortCtrl.text.trim()) ?? 0,
                        'options': optsList,
                        'validation_rules': rules,
                      };

                      setDialogState(() => isSaving = true);
                      try {
                        if (isEdit && fieldId.isNotEmpty) {
                          await _client.updateRequirementField(
                              fieldId, payload);
                        } else {
                          await _client.createRequirementField(compId, payload);
                        }
                        if (ctx.mounted) Navigator.pop(ctx);
                        onAdded();
                      } catch (e) {
                        setDialogState(() {
                          err = e.toString();
                          isSaving = false;
                        });
                      }
                    },
              child: isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : Text(isEdit ? 'Save Changes' : 'Add Field'),
            ),
          ],
        ),
      ),
    );
  }

  void _showServiceMappingDialog(Map<String, dynamic> component) async {
    final compId = component['id']?.toString() ?? '';
    final compName = component['display_name'] ?? 'Component';
    final defaultPricingType =
        component['pricing_type']?.toString() ?? 'unit_multiplier';

    List<Map<String, dynamic>> existingMappings = [];
    try {
      existingMappings = await _client.getServicesForComponent(compId);
    } catch (_) {}

    String? selectedServiceId;
    bool isMandatory = false;
    bool isDefaultSelected = false;
    bool isChargeable = true;
    String priceControl =
        'VENDOR_CONFIGURED'; // VENDOR_CONFIGURED, ADMIN_FIXED, FREE
    final adminFixedPriceCtrl = TextEditingController(text: '0.00');
    final Set<String> selectedPricingTypes = {defaultPricingType};
    bool allowVendorInclusion = true;
    bool allowVendorOptional = true;
    bool allowCustomerArranged = false;
    bool allowExclusion = true;
    bool isSaving = false;
    String? errorMsg;

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final mappedServiceIds = existingMappings
              .map((m) => m['main_service_id']?.toString())
              .toSet();

          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Map "$compName" to Main Services',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 18)),
                const SizedBox(height: 4),
                const Text(
                  'Define Admin pricing policies and vendor offering permissions for this service.',
                  style: TextStyle(fontSize: 12, color: AdminTheme.black),
                ),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600, maxHeight: 650),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (errorMsg != null)
                      Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: BoxDecoration(
                            color: AdminTheme.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AdminTheme.black)),
                        child: Text(errorMsg!,
                            style: const TextStyle(
                                color: AdminTheme.black, fontSize: 12)),
                      ),

                    if (existingMappings.isNotEmpty) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: AdminTheme.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AdminTheme.black),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.check_circle_outline,
                                    size: 16, color: AdminTheme.black),
                                const SizedBox(width: 8),
                                Text(
                                  'Already Mapped to ${existingMappings.length} Service${existingMappings.length > 1 ? "s" : ""}:',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: existingMappings.map<Widget>((m) {
                                final sName =
                                    m['main_service_name'] ?? 'Service';
                                final sId =
                                    m['main_service_id']?.toString() ?? '';
                                final isMand = m['is_mandatory'] == true;
                                return Chip(
                                  avatar: const Icon(Icons.link,
                                      size: 14, color: AdminTheme.pine700),
                                  label: Text(
                                    '$sName ${isMand ? "(Mandatory)" : "(Optional)"}',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  backgroundColor: Colors.white,
                                  deleteIcon: const Icon(Icons.close,
                                      size: 14, color: AdminTheme.black),
                                  deleteButtonTooltipMessage:
                                      'Remove mapping from $sName',
                                  onDeleted: () async {
                                    try {
                                      await _client.removeComponentFromService(
                                          sId, compId);
                                      final refreshed = await _client
                                          .getServicesForComponent(compId);
                                      setDialogState(() {
                                        existingMappings = refreshed;
                                        if (selectedServiceId == sId)
                                          selectedServiceId = null;
                                      });
                                    } catch (e) {
                                      setDialogState(() =>
                                          errorMsg = 'Failed to unlink: $e');
                                    }
                                  },
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Service Scope
                    const Text('1. Main Service Scope',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14)),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      decoration: const InputDecoration(
                          labelText: 'Select Main Service Category *',
                          isDense: true),
                      value: selectedServiceId,
                      items: _services.map((s) {
                        final isAlreadyMapped = mappedServiceIds.contains(s.id);
                        return DropdownMenuItem(
                          value: s.id,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(s.name,
                                  style: TextStyle(
                                    fontWeight: isAlreadyMapped
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                  )),
                              if (isAlreadyMapped)
                                Container(
                                  margin: const EdgeInsets.only(left: 8),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AdminTheme.white,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: AdminTheme.black),
                                  ),
                                  child: const Text(
                                    'Already Mapped',
                                    style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: AdminTheme.black),
                                  ),
                                ),
                            ],
                          ),
                        );
                      }).toList(),
                      onChanged: (val) =>
                          setDialogState(() => selectedServiceId = val),
                    ),
                    if (selectedServiceId != null &&
                        mappedServiceIds.contains(selectedServiceId)) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AdminTheme.white,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AdminTheme.black),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.info_outline,
                                size: 16, color: AdminTheme.black),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'This component is ALREADY MAPPED to this service. Saving will update its pricing and configuration.',
                                style: TextStyle(
                                    fontSize: 11, color: AdminTheme.black),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    SwitchListTile(
                      title: const Text('Mandatory Component for this Service',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                      subtitle: const Text(
                          'Every listing in this service must provide or account for this component.',
                          style: TextStyle(fontSize: 11)),
                      value: isMandatory,
                      onChanged: (val) => setDialogState(() {
                        isMandatory = val;
                        if (val) allowExclusion = false;
                      }),
                      contentPadding: EdgeInsets.zero,
                    ),
                    SwitchListTile(
                      title: const Text('Selected by Default in Customer Cart',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                      subtitle: const Text(
                          'Pre-checked when customer configures their service package.',
                          style: TextStyle(fontSize: 11)),
                      value: isDefaultSelected,
                      onChanged: (val) =>
                          setDialogState(() => isDefaultSelected = val),
                      contentPadding: EdgeInsets.zero,
                    ),
                    const Divider(height: 24),

                    // Admin Pricing Policy
                    const Text('2. Admin Pricing Policy',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14)),
                    const SizedBox(height: 6),
                    const Text(
                      'Dictates whether this component can be charged and who controls the price.',
                      style: TextStyle(fontSize: 11, color: AdminTheme.black),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      title: const Text('Chargeable Component',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                      subtitle: const Text(
                          'If turned off, this component is strictly complimentary/free for this service.',
                          style: TextStyle(fontSize: 11)),
                      value: isChargeable,
                      onChanged: (val) => setDialogState(() {
                        isChargeable = val;
                        if (!val)
                          priceControl = 'FREE';
                        else if (priceControl == 'FREE')
                          priceControl = 'VENDOR_CONFIGURED';
                      }),
                      contentPadding: EdgeInsets.zero,
                    ),
                    if (isChargeable) ...[
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        decoration: const InputDecoration(
                            labelText: 'Price Control Mode *', isDense: true),
                        value: priceControl,
                        items: const [
                          DropdownMenuItem(
                            value: 'VENDOR_CONFIGURED',
                            child: Text(
                                'Vendor-Configured (Vendor sets rate within permitted methods)',
                                style: TextStyle(fontSize: 13)),
                          ),
                          DropdownMenuItem(
                            value: 'ADMIN_FIXED',
                            child: Text(
                                'Admin-Fixed Price (Locked platform-wide; vendor cannot override)',
                                style: TextStyle(fontSize: 13)),
                          ),
                          DropdownMenuItem(
                            value: 'FREE',
                            child: Text(
                                'Free / Complimentary (Always ₹0 extra charge)',
                                style: TextStyle(fontSize: 13)),
                          ),
                        ],
                        onChanged: (val) => setDialogState(
                            () => priceControl = val ?? 'VENDOR_CONFIGURED'),
                      ),
                      if (priceControl == 'ADMIN_FIXED') ...[
                        const SizedBox(height: 10),
                        TextField(
                          controller: adminFixedPriceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Admin-Fixed Price (₹) *',
                            helperText:
                                'Mandated price added to checkout when this component is selected',
                            isDense: true,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      const Text('Permitted Pricing Methods for Vendors:',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          FilterChip(
                            label: const Text('Fixed Flat Rate',
                                style: TextStyle(fontSize: 11)),
                            selected:
                                selectedPricingTypes.contains('fixed_flat'),
                            onSelected: (sel) => setDialogState(() {
                              if (sel)
                                selectedPricingTypes.add('fixed_flat');
                              else if (selectedPricingTypes.length > 1)
                                selectedPricingTypes.remove('fixed_flat');
                            }),
                          ),
                          FilterChip(
                            label: const Text('Per-KM Distance Rate',
                                style: TextStyle(fontSize: 11)),
                            selected: selectedPricingTypes
                                .contains('distance_matrix'),
                            onSelected: (sel) => setDialogState(() {
                              if (sel)
                                selectedPricingTypes.add('distance_matrix');
                              else if (selectedPricingTypes.length > 1)
                                selectedPricingTypes.remove('distance_matrix');
                            }),
                          ),
                          FilterChip(
                            label: const Text('Per-Unit Multiplier',
                                style: TextStyle(fontSize: 11)),
                            selected: selectedPricingTypes
                                .contains('unit_multiplier'),
                            onSelected: (sel) => setDialogState(() {
                              if (sel)
                                selectedPricingTypes.add('unit_multiplier');
                              else if (selectedPricingTypes.length > 1)
                                selectedPricingTypes.remove('unit_multiplier');
                            }),
                          ),
                        ],
                      ),
                    ],
                    const Divider(height: 24),

                    // Vendor Offering Permissions
                    const Text('3. Vendor Offering Permissions',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14)),
                    const SizedBox(height: 6),
                    const Text(
                      'Define what combinations vendors are allowed to choose during listing creation.',
                      style: TextStyle(fontSize: 11, color: AdminTheme.black),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      title: const Text('Allow Vendor to Include in Base Price',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                      subtitle: const Text(
                          'Vendor can bundle this service into their base listing price at ₹0 extra at checkout.',
                          style: TextStyle(fontSize: 11)),
                      value: allowVendorInclusion,
                      onChanged: (val) =>
                          setDialogState(() => allowVendorInclusion = val),
                      contentPadding: EdgeInsets.zero,
                    ),
                    SwitchListTile(
                      title: const Text(
                          'Allow Vendor to Offer as Optional Add-on',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                      subtitle: const Text(
                          'Vendor can offer this as an extra paid option for customers to select.',
                          style: TextStyle(fontSize: 11)),
                      value: allowVendorOptional,
                      onChanged: (val) =>
                          setDialogState(() => allowVendorOptional = val),
                      contentPadding: EdgeInsets.zero,
                    ),
                    SwitchListTile(
                      title: const Text('Allow Customer Self-Arrangement',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                      subtitle: const Text(
                          'Customer can hire their own third-party transporter or crew directly (₹0 vendor charge).',
                          style: TextStyle(fontSize: 11)),
                      value: allowCustomerArranged,
                      onChanged: (val) =>
                          setDialogState(() => allowCustomerArranged = val),
                      contentPadding: EdgeInsets.zero,
                    ),
                    SwitchListTile(
                      title: const Text('Allow Vendor to Omit / Exclude',
                          style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                      subtitle: const Text(
                          'Vendor can choose not to offer this component at all.',
                          style: TextStyle(fontSize: 11)),
                      value: isMandatory ? false : allowExclusion,
                      onChanged: isMandatory
                          ? null
                          : (val) => setDialogState(() => allowExclusion = val),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AdminTheme.primary,
                    foregroundColor: Colors.white),
                onPressed: (selectedServiceId == null || isSaving)
                    ? null
                    : () async {
                        setDialogState(() {
                          isSaving = true;
                          errorMsg = null;
                        });

                        final fixedPrice =
                            double.tryParse(adminFixedPriceCtrl.text.trim()) ??
                                0.0;
                        if (priceControl == 'ADMIN_FIXED' && fixedPrice < 0) {
                          setDialogState(() {
                            isSaving = false;
                            errorMsg = 'Admin-fixed price cannot be negative';
                          });
                          return;
                        }

                        try {
                          await _client
                              .mapComponentToService(selectedServiceId!, {
                            'component_id': compId,
                            'is_mandatory': isMandatory,
                            'is_default_selected': isDefaultSelected,
                            'is_chargeable': isChargeable,
                            'price_control': priceControl,
                            'admin_fixed_price': fixedPrice,
                            'permitted_pricing_types':
                                selectedPricingTypes.toList(),
                            'allow_vendor_inclusion': allowVendorInclusion,
                            'allow_vendor_optional': allowVendorOptional,
                            'allow_customer_arranged': allowCustomerArranged,
                            'allow_exclusion':
                                isMandatory ? false : allowExclusion,
                            'dependency_rules': {},
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'Component mapped with pricing policy successfully!'),
                                backgroundColor: AdminTheme.black,
                              ),
                            );
                          }
                        } catch (e) {
                          setDialogState(() {
                            isSaving = false;
                            errorMsg = e.toString();
                          });
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Save & Link to Service'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _confirmDeleteComponent(Map<String, dynamic> c) async {
    final compId = c['id']?.toString() ?? '';
    final compName = c['display_name']?.toString() ??
        c['component_key']?.toString() ??
        'Component';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded,
                color: AdminTheme.black, size: 24),
            const SizedBox(width: 8),
            Text('Delete or Archive "$compName"'),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Are you sure you want to delete component "$compName"?',
                style:
                    const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AdminTheme.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AdminTheme.black),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Safe Two-Tier Deletion Protection:',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                          color: AdminTheme.black),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '• If this component is referenced by existing orders, listings, or mappings, it will be safely soft-archived to preserve historical data integrity.\n'
                      '• If it is a completely unused draft, it will be safely hard-deleted.\n'
                      '• Existing orders and past checkout snapshots will never be affected.',
                      style: TextStyle(fontSize: 12, color: AdminTheme.black),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AdminTheme.black,
                foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Deletion / Archive'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        final res = await _client.deleteServiceComponent(compId);
        final msg = res['message']?.toString() ?? 'Component safely updated.';
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(msg),
              backgroundColor: AdminTheme.black,
            ),
          );
        }
        AdminSyncService.instance.invalidate(const [
          AdminSyncTopic.serviceComponents,
        ]);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to delete component: $e'),
              backgroundColor: AdminTheme.black,
            ),
          );
        }
      }
    }
  }
}

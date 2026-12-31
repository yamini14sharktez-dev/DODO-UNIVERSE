import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/responsive.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/empty_state_view.dart';

class FormBuilderScreen extends StatefulWidget {
  const FormBuilderScreen({super.key});

  @override
  State<FormBuilderScreen> createState() => _FormBuilderScreenState();
}

class _FormBuilderScreenState extends State<FormBuilderScreen>
    with AdminAutoRefreshMixin {
  final _client = AdminApiClient();

  @override
  Set<AdminSyncTopic> get syncTopics => const {
        AdminSyncTopic.formBuilder,
        AdminSyncTopic.servicesCategories,
      };

  @override
  Future<void> onAutoRefresh({required bool silent}) async {
    await Future.wait([
      _loadFormsList(silent: silent),
      _loadMainServices(),
    ]);
  }

  // Mode: 'list' (Forms Management List) or 'editor' (Visual Form Editor)
  String _currentView = 'list';

  // Forms List State
  List<FormDefinitionListItem> _formsList = [];
  bool _isLoadingList = false;
  String? _listError;
  String _statusFilter = 'all';

  // Available Main Services (categories with parentId == null)
  List<ServiceCategoryItem> _mainServices = [];

  // Active Editor State
  String _selectedTarget = 'global'; // 'global' or Main Service category UUID
  String? _selectedServiceName;
  String _title = 'Global Vendor Registration Form';
  String _description =
      'Onboarding identity, statutory KYC, address and operating location verification';
  String _status = 'draft';
  int _version = 1;
  List<FormFieldItem> _fields = [];
  bool _isLoadingEditor = false;
  bool _isSavingEditor = false;
  String? _editorError;

  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();

  static const _availableTypes = [
    {'type': 'text', 'label': 'Short Text', 'icon': Icons.short_text},
    {'type': 'textarea', 'label': 'Long Text Area', 'icon': Icons.notes},
    {'type': 'number', 'label': 'Numeric Input', 'icon': Icons.pin},
    {
      'type': 'dropdown',
      'label': 'Dropdown Select',
      'icon': Icons.arrow_drop_down_circle_outlined
    },
    {
      'type': 'radio',
      'label': 'Single Choice (Radio)',
      'icon': Icons.radio_button_checked
    },
    {
      'type': 'checkbox',
      'label': 'Multiple Checkbox',
      'icon': Icons.check_box_outlined
    },
    {
      'type': 'date',
      'label': 'Date Picker',
      'icon': Icons.calendar_today_outlined
    },
    {
      'type': 'time_slot',
      'label': 'Time Slot',
      'icon': Icons.access_time_outlined
    },
    {
      'type': 'file_upload',
      'label': 'File / Document Upload',
      'icon': Icons.upload_file_outlined
    },
    {
      'type': 'repeatable_group',
      'label': 'Repeatable Group (+ Add)',
      'icon': Icons.playlist_add_rounded
    },
  ];

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    await Future.wait([
      _loadFormsList(),
      _loadMainServices(),
    ]);
  }

  Future<void> _loadMainServices() async {
    try {
      final roots = await _client.getCategories();
      if (mounted) {
        setState(() {
          // Strictly only root Main Services (parentId is null)
          _mainServices = roots.where((c) => c.parentId == null).toList();
        });
      }
    } catch (_) {
      // Graceful fallback if categories fail to load
    }
  }

  Future<void> _loadFormsList({bool silent = false}) async {
    if (!silent && _formsList.isEmpty) {
      setState(() {
        _isLoadingList = true;
        _listError = null;
      });
    }

    try {
      final items = await _client.listFormDefinitions();
      if (mounted) {
        setState(() {
          _formsList = items;
          _listError = null;
          _isLoadingList = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_formsList.isEmpty) {
            _listError = e.toString();
          }
          _isLoadingList = false;
        });
      }
    }
  }

  Future<void> _openEditorForTarget(String target,
      {String? serviceName}) async {
    setState(() {
      _currentView = 'editor';
      _selectedTarget = target;
      _selectedServiceName = serviceName;
      _isLoadingEditor = true;
      _editorError = null;
    });

    try {
      final res = await _client.getFormDefinition(target);
      final rawSchema = res['schema'];
      List<dynamic> schemaFields = [];
      if (rawSchema is Map<String, dynamic> && rawSchema['fields'] is List) {
        schemaFields = rawSchema['fields'] as List<dynamic>;
      }

      final loadedFields = schemaFields
          .map((f) => FormFieldItem.fromJson(f as Map<String, dynamic>))
          .toList();

      final formTitle = res['title']?.toString() ??
          (target == 'global'
              ? 'Global Vendor Registration Form'
              : (serviceName != null
                  ? '$serviceName Verification Form'
                  : 'Main Service Verification Form'));
      final formDesc = res['description']?.toString() ??
          (target == 'global'
              ? 'Common registration form for all vendors'
              : 'Service qualification and verification requirements');

      _titleCtrl.text = formTitle;
      _descCtrl.text = formDesc;

      if (mounted) {
        setState(() {
          _title = formTitle;
          _description = formDesc;
          _status = res['status']?.toString() ?? 'draft';
          _version = (res['version'] is int) ? res['version'] as int : 1;
          _fields = loadedFields;
          _isLoadingEditor = false;

          // Default global fields if brand new
          if (target == 'global' && _fields.isEmpty) {
            _fields = _defaultGlobalFields();
          } else if (target != 'global' && _fields.isEmpty) {
            _fields = _defaultServiceFields(serviceName ?? 'Main Service');
          }
        });
      }
    } catch (e) {
      if (mounted) {
        final formTitle = target == 'global'
            ? 'Global Vendor Registration Form'
            : (serviceName != null
                ? '$serviceName Verification Form'
                : 'Main Service Verification Form');
        final formDesc = target == 'global'
            ? 'Common registration form for all vendors'
            : 'Service qualification and verification requirements';

        _titleCtrl.text = formTitle;
        _descCtrl.text = formDesc;

        setState(() {
          _title = formTitle;
          _description = formDesc;
          _status = 'draft';
          _version = 1;
          _fields = target == 'global'
              ? _defaultGlobalFields()
              : _defaultServiceFields(serviceName ?? 'Main Service');
          _isLoadingEditor = false;
        });
      }
    }
  }

  List<FormFieldItem> _defaultGlobalFields() {
    return [
      FormFieldItem(
        id: 'legal_name',
        type: 'text',
        label: 'Legal Entity / Person Name',
        placeholder: 'e.g. Acme Tech Solutions LLP',
        required: true,
      ),
      FormFieldItem(
        id: 'business_name',
        type: 'text',
        label: 'Brand / Trade Display Name',
        placeholder: 'e.g. Acme Express',
        required: true,
      ),
      FormFieldItem(
        id: 'business_type',
        type: 'dropdown',
        label: 'Business Constitution',
        placeholder: 'Select entity type',
        required: true,
        options: [
          'Individual / Freelancer',
          'Proprietorship',
          'Partnership Firm',
          'LLP',
          'Private Limited'
        ],
      ),
      FormFieldItem(
        id: 'contact_phone',
        type: 'text',
        label: 'Primary Contact Mobile (+91)',
        placeholder: '10-digit mobile number',
        required: true,
      ),
      FormFieldItem(
        id: 'contact_email',
        type: 'text',
        label: 'Official Business Email',
        placeholder: 'contact@brand.com',
        required: false,
      ),
      FormFieldItem(
        id: 'pan_number',
        type: 'text',
        label: 'PAN Card Number',
        placeholder: 'ABCDE1234F',
        required: true,
      ),
      FormFieldItem(
        id: 'gst_number',
        type: 'text',
        label: 'GSTIN (if applicable)',
        placeholder: '22AAAAA0000A1Z5',
        required: false,
      ),
      FormFieldItem(
        id: 'operating_address',
        type: 'textarea',
        label: 'Operating Headquarters / Street Address',
        placeholder: 'Building, Road, Campus, City',
        required: true,
      ),
      FormFieldItem(
        id: 'operating_locations',
        type: 'dropdown',
        label: 'Primary Campus / City Hub',
        placeholder: 'Select operating region',
        required: true,
        options: [
          'Hyderabad',
          'Bangalore',
          'Mumbai',
          'Delhi NCR',
          'Chennai',
          'Pune',
          'Kolkata'
        ],
      ),
      FormFieldItem(
        id: 'kyc_document',
        type: 'file_upload',
        label: 'Business Registration / KYC Document',
        placeholder: 'Upload Certificate of Incorporation / Trade License',
        required: true,
      ),
    ];
  }

  List<FormFieldItem> _defaultServiceFields(String serviceName) {
    return [
      FormFieldItem(
        id: 'vendor_operating_role',
        type: 'radio',
        label: 'Operational Role in $serviceName *',
        required: true,
        options: [
          'Direct Manufacturer / Producer',
          'Authorized Distributor / Wholesaler',
          'Independent Contractor / Service Provider'
        ],
      ),
      FormFieldItem(
        id: 'factory_license_number',
        type: 'text',
        label: 'Factory License / Industrial Registration Number',
        placeholder: 'Enter factory license code',
        required: true,
        dependsOnFieldId: 'vendor_operating_role',
        dependsOnValue: 'Direct Manufacturer / Producer',
      ),
      FormFieldItem(
        id: 'years_of_experience',
        type: 'number',
        label: 'Years of Experience in this Trade *',
        placeholder: 'e.g. 5',
        required: true,
      ),
      FormFieldItem(
        id: 'trade_certification_document',
        type: 'file_upload',
        label: 'Trade License / Quality Certification Document *',
        placeholder: 'Upload trade license or ISO certificate (PDF / JPG)',
        required: true,
      ),
    ];
  }

  void _showCreateFormDialog() {
    String selectedType = 'global';
    String? selectedMainServiceId =
        _mainServices.isNotEmpty ? _mainServices.first.id : null;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              title: const Row(
                children: [
                  Icon(Icons.add_circle_outline, color: AdminTheme.pine700),
                  SizedBox(width: 10),
                  Text('Create / Configure Vendor Form',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                ],
              ),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Select the type of form to create. DODO Universe strictly maintains only two types of vendor onboarding forms:',
                      style: TextStyle(
                          fontSize: 13, color: AdminTheme.textSecondary),
                    ),
                    const SizedBox(height: 16),

                    // Choice 1: Global Registration
                    InkWell(
                      onTap: () =>
                          setDialogState(() => selectedType = 'global'),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: selectedType == 'global'
                              ? AdminTheme.pine50
                              : AdminTheme.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: selectedType == 'global'
                                ? AdminTheme.pine700
                                : AdminTheme.black,
                            width: selectedType == 'global' ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Radio<String>(
                              value: 'global',
                              groupValue: selectedType,
                              activeColor: AdminTheme.pine700,
                              onChanged: (val) =>
                                  setDialogState(() => selectedType = val!),
                            ),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '1. Global Vendor Registration Form',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14),
                                  ),
                                  SizedBox(height: 4),
                                  Text(
                                    'One common form completed by every vendor. Collects statutory identity, KYC, PAN, GST, and operating address. Not linked to any specific service.',
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: AdminTheme.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Choice 2: Main Service Verification
                    InkWell(
                      onTap: () =>
                          setDialogState(() => selectedType = 'service'),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: selectedType == 'service'
                              ? AdminTheme.pine50
                              : AdminTheme.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: selectedType == 'service'
                                ? AdminTheme.pine700
                                : AdminTheme.black,
                            width: selectedType == 'service' ? 1.5 : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Radio<String>(
                                  value: 'service',
                                  groupValue: selectedType,
                                  activeColor: AdminTheme.pine700,
                                  onChanged: (val) =>
                                      setDialogState(() => selectedType = val!),
                                ),
                                const SizedBox(width: 8),
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '2. Main Service Verification Form',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14),
                                      ),
                                      SizedBox(height: 4),
                                      Text(
                                        'Verification form linked to a root Main Service only. All subcategories under this Main Service automatically use this same verification form.',
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: AdminTheme.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),

                            // Main Service Dropdown (Shown only when Choice 2 selected)
                            if (selectedType == 'service') ...[
                              const SizedBox(height: 12),
                              const Divider(height: 1),
                              const SizedBox(height: 12),
                              const Text(
                                'Select Target Main Service: *',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12,
                                    color: AdminTheme.textPrimary),
                              ),
                              const SizedBox(height: 6),
                              if (_mainServices.isEmpty)
                                const Text(
                                  'No root Main Services found. Please create a Main Service in Services & Categories first.',
                                  style: TextStyle(
                                      color: AdminTheme.error, fontSize: 12),
                                )
                              else
                                DropdownButtonFormField<String>(
                                  value: selectedMainServiceId,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                    border: const OutlineInputBorder(),
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 10),
                                    hintText: 'Select Main Service',
                                    filled: true,
                                    fillColor: Colors.white,
                                  ),
                                  items: _mainServices.map((ms) {
                                    return DropdownMenuItem<String>(
                                      value: ms.id,
                                      child: Text(
                                        ms.name,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13),
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: (val) {
                                    setDialogState(
                                        () => selectedMainServiceId = val);
                                  },
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AdminTheme.pine700,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 10),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    if (selectedType == 'global') {
                      _openEditorForTarget('global');
                    } else {
                      if (selectedMainServiceId == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content: Text(
                                  'Please select a Main Service to configure.')),
                        );
                        return;
                      }
                      final service = _mainServices.firstWhere(
                        (s) => s.id == selectedMainServiceId,
                        orElse: () => _mainServices.first,
                      );
                      _openEditorForTarget(service.id,
                          serviceName: service.name);
                    }
                  },
                  child: const Text('Open Form Builder',
                      style: TextStyle(
                          color: Colors.white, fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _updateStatus(String formId, String status) async {
    try {
      await _client.updateFormStatus(formId, status);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AdminTheme.success,
            content: Text(
                'Form status successfully updated to ${status.toUpperCase()}!'),
          ),
        );
        AdminSyncService.instance
            .invalidate(const [AdminSyncTopic.formBuilder]);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              backgroundColor: AdminTheme.error,
              content: Text('Failed to update status: $e')),
        );
      }
    }
  }

  void _addField(String type) {
    setState(() {
      final count = _fields.length + 1;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      _fields.add(FormFieldItem(
        id: 'field_$nowMs',
        type: type,
        label: type == 'repeatable_group'
            ? 'Vehicle / Item Group $count'
            : 'New Question $count',
        placeholder: type == 'repeatable_group'
            ? 'Vendors can click + Add to enter multiple items'
            : 'Enter hint / guidance...',
        required: false,
        options: (type == 'dropdown' || type == 'radio' || type == 'checkbox')
            ? ['Option 1', 'Option 2', 'Option 3']
            : null,
        addButtonLabel: type == 'repeatable_group' ? '+ Add Item' : null,
        subFields: type == 'repeatable_group'
            ? [
                FormFieldItem(
                  id: 'sub_${nowMs}_1',
                  type: 'text',
                  label: 'Registration / ID Number',
                  placeholder: 'e.g. TS09-AB-1234',
                  required: true,
                ),
                FormFieldItem(
                  id: 'sub_${nowMs}_2',
                  type: 'file_upload',
                  label: 'License / RC Document',
                  placeholder: 'Upload PDF or photo',
                  required: true,
                ),
              ]
            : null,
      ));
    });
  }

  void _removeField(int index) {
    setState(() {
      _fields.removeAt(index);
    });
  }

  void _moveField(int from, int to) {
    if (to < 0 || to >= _fields.length) return;
    setState(() {
      final item = _fields.removeAt(from);
      _fields.insert(to, item);
    });
  }

  Future<void> _saveForm({required bool publish}) async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a Form Title.')),
      );
      return;
    }

    setState(() => _isSavingEditor = true);
    try {
      final newVersion = publish ? _version + 1 : _version;
      final payload = {
        'title': title,
        'description': _descCtrl.text.trim(),
        'status': publish ? 'published' : 'draft',
        'version': newVersion,
        'schema': {
          'fields': _fields.map((f) => f.toJson()).toList(),
        },
      };

      await _client.saveFormDefinition(_selectedTarget, payload);
      if (mounted) {
        setState(() {
          _title = title;
          _description = _descCtrl.text.trim();
          _status = publish ? 'published' : 'draft';
          if (publish) _version = newVersion;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AdminTheme.success,
            content: Text(publish
                ? 'Form published successfully as Version $_version!'
                : 'Form draft saved successfully!'),
          ),
        );
        AdminSyncService.instance
            .invalidate(const [AdminSyncTopic.formBuilder]);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AdminTheme.error,
            content: Text('Failed to save form: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingEditor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _currentView == 'list' ? _buildListView() : _buildEditorView();
  }

  // ==========================================
  // VIEW 1: FORMS MANAGEMENT LIST VIEW
  // ==========================================
  Widget _buildListView() {
    final isMobile = AdminResponsive.isMobile(context);

    final filtered = _formsList.where((f) {
      if (_statusFilter == 'all') return true;
      return f.status.toLowerCase() == _statusFilter;
    }).toList();

    return SingleChildScrollView(
      padding: EdgeInsets.all(isMobile ? 16 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Bar
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 12,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Vendor Forms Management',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: AdminTheme.textPrimary,
                        ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Manage the Global Vendor Registration Form and root Main Service verification forms.',
                    style: TextStyle(
                        color: AdminTheme.textSecondary, fontSize: 13),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AdminTheme.pine700,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 12),
                    ),
                    icon: const Icon(Icons.add, color: Colors.white, size: 18),
                    label: const Text('Create / Configure Form',
                        style: TextStyle(
                            color: Colors.white, fontWeight: FontWeight.bold)),
                    onPressed: _showCreateFormDialog,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Informational Alert Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AdminTheme.infoBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AdminTheme.infoBorder),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline, color: AdminTheme.info, size: 24),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Strict 2-Tier Architecture',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: AdminTheme.info),
                      ),
                      SizedBox(height: 2),
                      Text(
                        '1. Global Vendor Registration: Common form for all vendors upon sign-up.\n'
                        '2. Main Service Verification: One form per Main Service (e.g. Construction, Home Services). All subcategories under a Main Service automatically inherit its verification form.',
                        style: TextStyle(
                            fontSize: 12, color: AdminTheme.textPrimary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Filter bar
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildFilterChip('All Forms', 'all'),
              _buildFilterChip('Published', 'published'),
              _buildFilterChip('Drafts', 'draft'),
              _buildFilterChip('Archived', 'archived'),
            ],
          ),
          const SizedBox(height: 16),

          // Forms Table / Cards
          if (_isLoadingList)
            const Padding(
              padding: EdgeInsets.all(48),
              child: Center(
                  child: CircularProgressIndicator(color: AdminTheme.pine700)),
            )
          else if (_listError != null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Column(
                  children: [
                    Text('Error loading forms: $_listError',
                        style: const TextStyle(color: AdminTheme.error)),
                    const SizedBox(height: 12),
                    ElevatedButton(
                        onPressed: _loadFormsList, child: const Text('Retry')),
                  ],
                ),
              ),
            )
          else if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: EmptyStateView(
                title: 'No forms found',
                message:
                    'Click "Create / Configure Form" to setup a Global or Main Service form.',
                icon: Icons.assignment_outlined,
                action: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AdminTheme.pine700),
                  onPressed: _showCreateFormDialog,
                  icon: const Icon(Icons.add, color: Colors.white, size: 16),
                  label: const Text('Create Form',
                      style: TextStyle(color: Colors.white)),
                ),
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AdminTheme.border),
              ),
              child: ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: filtered.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 1, color: AdminTheme.border),
                itemBuilder: (context, index) {
                  final form = filtered[index];
                  return _buildFormListRow(form);
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, String value) {
    final isSelected = _statusFilter == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) => setState(() => _statusFilter = value),
      selectedColor: AdminTheme.black,
      checkmarkColor: AdminTheme.white,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        color: isSelected ? AdminTheme.white : AdminTheme.textSecondary,
      ),
    );
  }

  Widget _buildFormListRow(FormDefinitionListItem form) {
    final isGlobal = form.formType == 'global_vendor_registration' ||
        form.categoryId == null;
    final isPublished = form.status == 'published';
    final isArchived = form.status == 'archived';

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Icon badge
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isGlobal ? AdminTheme.tealBg : AdminTheme.purpleBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isGlobal ? Icons.public : Icons.handyman_outlined,
              color: isGlobal ? AdminTheme.teal : AdminTheme.purple,
              size: 22,
            ),
          ),
          const SizedBox(width: 14),

          // Main Info
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        form.title,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AdminTheme.surfaceAlt,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: AdminTheme.border),
                      ),
                      child: Text(
                        'v${form.version}',
                        style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: AdminTheme.textSecondary),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _buildStatusBadge(form.status),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color:
                            isGlobal ? AdminTheme.tealBg : AdminTheme.purpleBg,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        isGlobal
                            ? 'GLOBAL REGISTRATION'
                            : 'MAIN SERVICE VERIFICATION',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                          color: isGlobal ? AdminTheme.teal : AdminTheme.purple,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      isGlobal
                          ? 'Applies to all vendors'
                          : 'Service: ${form.categoryName ?? "Main Service"} (Inherited by all subcategories)',
                      style: const TextStyle(
                          fontSize: 11.5, color: AdminTheme.textSecondary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
                if (form.description != null &&
                    form.description!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    form.description!,
                    style:
                        const TextStyle(fontSize: 11, color: AdminTheme.black),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),

          // Actions
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  side: const BorderSide(color: AdminTheme.pine700),
                ),
                icon:
                    const Icon(Icons.edit, size: 14, color: AdminTheme.pine700),
                label: const Text('Edit',
                    style: TextStyle(fontSize: 12, color: AdminTheme.pine700)),
                onPressed: () {
                  _openEditorForTarget(
                    isGlobal ? 'global' : (form.categoryId ?? 'global'),
                    serviceName: form.categoryName,
                  );
                },
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
                icon: const Icon(Icons.preview_outlined, size: 14),
                label: const Text('Preview', style: TextStyle(fontSize: 12)),
                onPressed: () => _showQuickPreview(form),
              ),
              if (!isPublished)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AdminTheme.success,
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: AdminTheme.success),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  icon:
                      const Icon(Icons.publish, size: 14, color: Colors.white),
                  label: const Text('Publish',
                      style: TextStyle(fontSize: 12, color: Colors.white)),
                  onPressed: () => _updateStatus(form.id, 'published'),
                ),
              if (!isArchived)
                IconButton(
                  icon: const Icon(Icons.archive_outlined,
                      size: 18, color: AdminTheme.warning),
                  tooltip: 'Archive Form',
                  onPressed: () => _updateStatus(form.id, 'archived'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBadge(String status) {
    Color bg;
    Color fg;
    Color borderCol;
    String label = status.toUpperCase();

    switch (status) {
      case 'published':
        bg = AdminTheme.successBg;
        fg = AdminTheme.success;
        borderCol = AdminTheme.successBorder;
        break;
      case 'archived':
        bg = AdminTheme.surfaceAlt;
        fg = AdminTheme.textSecondary;
        borderCol = AdminTheme.border;
        break;
      case 'draft':
      default:
        bg = AdminTheme.warningBg;
        fg = AdminTheme.warning;
        borderCol = AdminTheme.warningBorder;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderCol),
      ),
      child: Text(label,
          style:
              TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: fg)),
    );
  }

  void _showQuickPreview(FormDefinitionListItem form) async {
    final target = (form.categoryId == null ||
            form.formType == 'global_vendor_registration')
        ? 'global'
        : form.categoryId!;
    try {
      final res = await _client.getFormDefinition(target);
      final rawSchema = res['schema'];
      List<dynamic> schemaFields = [];
      if (rawSchema is Map<String, dynamic> && rawSchema['fields'] is List) {
        schemaFields = rawSchema['fields'] as List<dynamic>;
      }
      final previewFields = schemaFields
          .map((f) => FormFieldItem.fromJson(f as Map<String, dynamic>))
          .toList();

      if (!mounted) return;
      _showLivePreviewDialog(
        title: form.title,
        description: form.description ?? '',
        fields: previewFields,
        scopeLabel: form.categoryId == null
            ? 'Global Vendor Registration Form'
            : 'Main Service: ${form.categoryName}',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not load preview: $e')));
      }
    }
  }

  // ==========================================
  // VIEW 2: VISUAL FORM BUILDER EDITOR
  // ==========================================
  Widget _buildEditorView() {
    final isNarrow = MediaQuery.of(context).size.width < 900;
    final isGlobal = _selectedTarget == 'global';

    return SingleChildScrollView(
      padding: EdgeInsets.all(isNarrow ? 16 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Navigation & Action Header
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 12,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8)),
                    icon: const Icon(Icons.arrow_back, size: 16),
                    label: const Text('Back to Forms List'),
                    onPressed: () {
                      setState(() => _currentView = 'list');
                      _loadFormsList();
                    },
                  ),
                  const SizedBox(width: 14),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: isGlobal ? AdminTheme.pine100 : AdminTheme.white,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      isGlobal
                          ? 'GLOBAL REGISTRATION'
                          : 'MAIN SERVICE: ${_selectedServiceName ?? "SERVICE"}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: isGlobal ? AdminTheme.pine900 : AdminTheme.black,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildStatusBadge(_status),
                  const SizedBox(width: 6),
                  Text('v$_version',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AdminTheme.textSecondary)),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10)),
                    icon: const Icon(Icons.preview_outlined, size: 16),
                    label: const Text('Preview'),
                    onPressed: _showCurrentFormPreview,
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      side: const BorderSide(color: AdminTheme.pine700),
                    ),
                    icon: const Icon(Icons.save_outlined,
                        size: 16, color: AdminTheme.pine700),
                    label: Text(_isSavingEditor ? 'Saving...' : 'Save Draft',
                        style: const TextStyle(
                            color: AdminTheme.pine700,
                            fontWeight: FontWeight.bold)),
                    onPressed: _isSavingEditor
                        ? null
                        : () => _saveForm(publish: false),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AdminTheme.pine700,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                    ),
                    icon: const Icon(Icons.publish,
                        size: 16, color: Colors.white),
                    label: Text(
                        _isSavingEditor ? 'Publishing...' : 'Publish Form',
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.bold)),
                    onPressed:
                        _isSavingEditor ? null : () => _saveForm(publish: true),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Form Metadata Box
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AdminTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(isGlobal ? Icons.public : Icons.handyman_outlined,
                        color: AdminTheme.pine700, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      isGlobal
                          ? 'Form Configuration: Global Vendor Registration'
                          : 'Form Configuration: Main Service Verification',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                  ],
                ),
                const Divider(height: 20),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _titleCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Form Title *',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _descCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Form Description / Guidance for Vendors',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Palette & Canvas Layout
          if (isNarrow) ...[
            _buildPaletteCard(horizontal: true),
            const SizedBox(height: 16),
            _buildCanvas(),
          ] else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                    width: 250, child: _buildPaletteCard(horizontal: false)),
                const SizedBox(width: 20),
                Expanded(child: _buildCanvas()),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPaletteCard({required bool horizontal}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Icon(Icons.palette_outlined, size: 18, color: AdminTheme.pine700),
              SizedBox(width: 8),
              Text('Field Palette (9 Types)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            ],
          ),
          const SizedBox(height: 6),
          const Text('Click any field type to append it to the form canvas:',
              style: TextStyle(fontSize: 11, color: AdminTheme.textSecondary)),
          const Divider(height: 18),
          if (horizontal)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children:
                  _availableTypes.map((t) => _buildPaletteButton(t)).toList(),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _availableTypes.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (context, i) =>
                  _buildPaletteButton(_availableTypes[i]),
            ),
        ],
      ),
    );
  }

  Widget _buildPaletteButton(Map<String, dynamic> t) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        side: const BorderSide(color: AdminTheme.border),
      ),
      icon: Icon(t['icon'] as IconData, size: 16, color: AdminTheme.pine700),
      label: Text(t['label'] as String,
          style: const TextStyle(fontSize: 12, color: AdminTheme.textPrimary)),
      onPressed: () => _addField(t['type'] as String),
    );
  }

  Widget _buildCanvas() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text('Form Canvas (${_fields.length} Questions)',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 14)),
              Text(
                'Target: ${_selectedTarget == "global" ? "Global Vendor Registration" : (_selectedServiceName ?? _selectedTarget)}',
                style: const TextStyle(
                    fontSize: 11, color: AdminTheme.textSecondary),
              ),
            ],
          ),
          const Divider(height: 24, color: AdminTheme.border),
          if (_isLoadingEditor)
            const Padding(
              padding: EdgeInsets.all(48),
              child: Center(
                  child: CircularProgressIndicator(color: AdminTheme.pine700)),
            )
          else if (_editorError != null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                  child: Text(_editorError!,
                      style: const TextStyle(color: AdminTheme.error))),
            )
          else if (_fields.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: EmptyStateView(
                title: 'Form canvas is empty',
                message:
                    'Click any field type on the palette to add questions to this form.',
                icon: Icons.dynamic_form_outlined,
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _fields.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final field = _fields[index];
                return _buildFieldCard(field, index);
              },
            ),
        ],
      ),
    );
  }

  Widget _buildFieldCard(FormFieldItem field, int index) {
    final hasOptions = field.type == 'dropdown' ||
        field.type == 'radio' ||
        field.type == 'checkbox';
    // Available fields for conditional logic: any previous field that has options or is text/radio/dropdown
    final previousFields = _fields.sublist(0, index);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AdminTheme.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header row
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AdminTheme.pine100,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(field.type.toUpperCase(),
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: AdminTheme.pine800)),
              ),
              const SizedBox(width: 8),
              Text('#${index + 1} (${field.id})',
                  style: const TextStyle(
                      fontSize: 11, color: AdminTheme.textSecondary)),
              if (field.dependsOnFieldId != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: AdminTheme.white,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    'CONDITIONAL (if ${field.dependsOnFieldId} == ${field.dependsOnValue})',
                    style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                        color: AdminTheme.black),
                  ),
                ),
              ],
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.arrow_upward, size: 16),
                tooltip: 'Move Up',
                onPressed:
                    index > 0 ? () => _moveField(index, index - 1) : null,
              ),
              IconButton(
                icon: const Icon(Icons.arrow_downward, size: 16),
                tooltip: 'Move Down',
                onPressed: index < _fields.length - 1
                    ? () => _moveField(index, index + 1)
                    : null,
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline,
                    size: 16, color: AdminTheme.error),
                tooltip: 'Remove Field',
                onPressed: () => _removeField(index),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Label, Placeholder, Required row
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextFormField(
                  initialValue: field.label,
                  onChanged: (val) {
                    _fields[index] = _fields[index].copyWith(label: val);
                  },
                  decoration: InputDecoration(
                    labelText: field.type == 'repeatable_group'
                        ? 'Group Title (e.g. Cars, Trucks) *'
                        : 'Field Label / Question *',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: TextFormField(
                  initialValue: field.type == 'repeatable_group'
                      ? (field.addButtonLabel ?? '+ Add Item')
                      : (field.placeholder ?? ''),
                  onChanged: (val) {
                    _fields[index] = field.type == 'repeatable_group'
                        ? _fields[index].copyWith(addButtonLabel: val)
                        : _fields[index].copyWith(placeholder: val);
                  },
                  decoration: InputDecoration(
                    labelText: field.type == 'repeatable_group'
                        ? 'Add Button Label (e.g. + Add Car)'
                        : 'Placeholder / Hint Guidance',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Row(
                children: [
                  Checkbox(
                    value: field.required,
                    onChanged: (val) {
                      setState(() {
                        _fields[index] =
                            _fields[index].copyWith(required: val ?? false);
                      });
                    },
                  ),
                  const Text('Mandatory *',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                ],
              ),
            ],
          ),

          // Allow Multiple Files toggle for file_upload
          if (field.type == 'file_upload') ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AdminTheme.border),
              ),
              child: Row(
                children: [
                  const Icon(Icons.library_add_outlined,
                      size: 16, color: AdminTheme.pine700),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Allow Multiple Files (+ Add File) — let vendor upload multiple images/documents',
                      style: TextStyle(fontSize: 11.5),
                    ),
                  ),
                  Switch.adaptive(
                    value: field.allowMultiple,
                    activeTrackColor: AdminTheme.success,
                    onChanged: (v) {
                      setState(() {
                        _fields[index] =
                            _fields[index].copyWith(allowMultiple: v);
                      });
                    },
                  ),
                ],
              ),
            ),
          ],

          // Sub-fields editor for repeatable_group
          if (field.type == 'repeatable_group') ...[
            const SizedBox(height: 12),
            _buildRepeatableSubFieldsEditor(index),
          ],

          // Options editor for choice types
          if (hasOptions) ...[
            const SizedBox(height: 10),
            TextFormField(
              initialValue: (field.options ?? []).join(', '),
              onChanged: (val) {
                final split = val
                    .split(',')
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList();
                _fields[index] = _fields[index].copyWith(options: split);
              },
              decoration: const InputDecoration(
                labelText: 'Choices / Options (comma-separated)',
                hintText: 'Option A, Option B, Option C',
                border: OutlineInputBorder(),
                isDense: true,
                prefixIcon: Icon(Icons.list, size: 18),
              ),
            ),
          ],

          // Conditional Display Configuration
          if (previousFields.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AdminTheme.black),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.alt_route,
                          size: 16, color: AdminTheme.pine700),
                      SizedBox(width: 6),
                      Text('Conditional Display:',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  DropdownButton<String?>(
                    value: field.dependsOnFieldId,
                    underline: const SizedBox(),
                    isDense: true,
                    hint: const Text('Always Visible (No condition)',
                        style: TextStyle(fontSize: 11)),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Always Visible (No condition)',
                            style: TextStyle(fontSize: 11)),
                      ),
                      ...previousFields.map((pf) {
                        return DropdownMenuItem<String?>(
                          value: pf.id,
                          child: Text(
                              'Only if "${pf.label.isNotEmpty ? pf.label : pf.id}"',
                              style: const TextStyle(fontSize: 11)),
                        );
                      }),
                    ],
                    onChanged: (val) {
                      setState(() {
                        _fields[index] = val == null
                            ? _fields[index].copyWith(clearDependsOn: true)
                            : _fields[index].copyWith(dependsOnFieldId: val);
                      });
                    },
                  ),
                  if (field.dependsOnFieldId != null) ...[
                    const Text('equals / includes',
                        style: TextStyle(
                            fontSize: 11, color: AdminTheme.textSecondary)),
                    SizedBox(
                      width: 160,
                      child: TextFormField(
                        initialValue: field.dependsOnValue ?? '',
                        onChanged: (v) {
                          _fields[index] =
                              _fields[index].copyWith(dependsOnValue: v.trim());
                        },
                        decoration: const InputDecoration(
                          hintText: 'e.g. Car',
                          border: OutlineInputBorder(),
                          isDense: true,
                          contentPadding:
                              EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        ),
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRepeatableSubFieldsEditor(int groupIndex) {
    final group = _fields[groupIndex];
    final subs = List<FormFieldItem>.from(group.subFields ?? const []);
    final numericPrevFields =
        _fields.take(groupIndex).where((pf) => pf.type == 'number').toList();

    void updateSubs(List<FormFieldItem> next) {
      setState(() {
        _fields[groupIndex] = _fields[groupIndex].copyWith(subFields: next);
      });
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (numericPrevFields.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'Auto-repeat count from:',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AdminTheme.textSecondary,
                  ),
                ),
                DropdownButton<String?>(
                  value:
                      numericPrevFields.any((pf) => pf.id == group.countFieldId)
                          ? group.countFieldId
                          : null,
                  underline: const SizedBox(),
                  isDense: true,
                  hint: const Text('Manual (+ Add only)',
                      style: TextStyle(fontSize: 11.5)),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Manual (+ Add only)',
                          style: TextStyle(fontSize: 11.5)),
                    ),
                    ...numericPrevFields.map((pf) => DropdownMenuItem<String?>(
                          value: pf.id,
                          child: Text(
                            pf.label.isNotEmpty ? pf.label : pf.id,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        )),
                  ],
                  onChanged: (val) {
                    setState(() {
                      _fields[groupIndex] = val == null
                          ? _fields[groupIndex].copyWith(clearCountField: true)
                          : _fields[groupIndex].copyWith(countFieldId: val);
                    });
                  },
                ),
              ],
            ),
            const Divider(height: 16),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Sub-fields inside each "${group.label.isNotEmpty ? group.label : 'Item'}" card (${subs.length})',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AdminTheme.textPrimary,
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Add Sub-field',
                onSelected: (subType) {
                  final nowMs = DateTime.now().millisecondsSinceEpoch;
                  subs.add(FormFieldItem(
                    id: 'sub_${nowMs}_${subs.length + 1}',
                    type: subType,
                    label: subType == 'file_upload'
                        ? 'Document / Photo'
                        : 'Sub-field ${subs.length + 1}',
                    placeholder: '',
                    required: false,
                    options: (subType == 'dropdown' || subType == 'radio')
                        ? ['Option 1', 'Option 2']
                        : null,
                  ));
                  updateSubs(subs);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'text', child: Text('Short Text')),
                  PopupMenuItem(value: 'number', child: Text('Numeric Input')),
                  PopupMenuItem(value: 'dropdown', child: Text('Dropdown')),
                  PopupMenuItem(value: 'date', child: Text('Date Picker')),
                  PopupMenuItem(
                      value: 'file_upload',
                      child: Text('File / Document Upload')),
                ],
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: AdminTheme.black,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add, size: 14, color: Colors.white),
                      SizedBox(width: 4),
                      Text(
                        'Add Sub-field',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (subs.isEmpty)
            const Text(
              'No sub-fields yet. Click "Add Sub-field" to define what vendors fill for each entry.',
              style: TextStyle(fontSize: 12, color: AdminTheme.textSecondary),
            )
          else
            ...subs.asMap().entries.map((entry) {
              final si = entry.key;
              final sf = entry.value;
              final hasOpts = sf.type == 'dropdown' || sf.type == 'radio';
              return Container(
                key: ValueKey(sf.id),
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AdminTheme.background,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AdminTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: AdminTheme.border),
                          ),
                          child: Text(
                            sf.type.toUpperCase(),
                            style: const TextStyle(
                                fontSize: 9.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            initialValue: sf.label,
                            onChanged: (v) {
                              subs[si] = subs[si].copyWith(label: v);
                              _fields[groupIndex] = _fields[groupIndex]
                                  .copyWith(subFields: List.from(subs));
                            },
                            decoration: const InputDecoration(
                              labelText: 'Sub-field Label',
                              isDense: true,
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(),
                            ),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Checkbox(
                          value: sf.required,
                          onChanged: (v) {
                            subs[si] = subs[si].copyWith(required: v ?? false);
                            updateSubs(subs);
                          },
                        ),
                        const Text('Req', style: TextStyle(fontSize: 11)),
                        if (sf.type == 'file_upload') ...[
                          const SizedBox(width: 6),
                          Checkbox(
                            value: sf.allowMultiple,
                            onChanged: (v) {
                              subs[si] =
                                  subs[si].copyWith(allowMultiple: v ?? false);
                              updateSubs(subs);
                            },
                          ),
                          const Text('Multi', style: TextStyle(fontSize: 11)),
                        ],
                        IconButton(
                          icon: const Icon(Icons.delete_outline,
                              size: 16, color: AdminTheme.error),
                          tooltip: 'Remove sub-field',
                          onPressed: () {
                            subs.removeAt(si);
                            updateSubs(subs);
                          },
                        ),
                      ],
                    ),
                    if (hasOpts) ...[
                      const SizedBox(height: 6),
                      TextFormField(
                        initialValue: (sf.options ?? []).join(', '),
                        onChanged: (v) {
                          final opts = v
                              .split(',')
                              .map((e) => e.trim())
                              .where((e) => e.isNotEmpty)
                              .toList();
                          subs[si] = subs[si].copyWith(options: opts);
                          _fields[groupIndex] = _fields[groupIndex]
                              .copyWith(subFields: List.from(subs));
                        },
                        decoration: const InputDecoration(
                          labelText: 'Options (comma-separated)',
                          isDense: true,
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(),
                        ),
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ],
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  void _showCurrentFormPreview() {
    _showLivePreviewDialog(
      title: _titleCtrl.text.isNotEmpty ? _titleCtrl.text : _title,
      description: _descCtrl.text.isNotEmpty ? _descCtrl.text : _description,
      fields: _fields,
      scopeLabel: _selectedTarget == 'global'
          ? 'Global Vendor Registration Form'
          : 'Main Service: ${_selectedServiceName ?? "Service"}',
    );
  }

  void _showLivePreviewDialog({
    required String title,
    required String description,
    required List<FormFieldItem> fields,
    required String scopeLabel,
  }) {
    // Local interactive preview state for conditional fields
    final Map<String, dynamic> previewValues = {};

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setPreviewState) {
            return AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.preview_outlined, color: AdminTheme.pine700),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Live Form Preview: $title',
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.bold)),
                        Text('Scope: $scopeLabel',
                            style: const TextStyle(
                                fontSize: 12, color: AdminTheme.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
              content: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: 620, maxHeight: 600),
                child: SizedBox(
                  width: double.maxFinite,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (description.isNotEmpty) ...[
                          Text(description,
                              style: const TextStyle(
                                  fontSize: 13,
                                  color: AdminTheme.textSecondary)),
                          const SizedBox(height: 16),
                        ],
                        if (fields.isEmpty)
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.all(32),
                              child: Text(
                                  'No questions configured yet. Add fields from the palette.'),
                            ),
                          )
                        else
                          ...fields.map((f) {
                            // Check conditional visibility (supports single value AND checkbox list)
                            if (f.dependsOnFieldId != null &&
                                f.dependsOnFieldId!.isNotEmpty) {
                              final parentVal =
                                  previewValues[f.dependsOnFieldId];
                              final target = f.dependsOnValue ?? '';
                              final matches = parentVal is List
                                  ? parentVal.contains(target)
                                  : parentVal?.toString() == target;
                              if (!matches) {
                                return const SizedBox.shrink();
                              }
                            }

                            return Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(f.label,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13)),
                                      if (f.required) ...[
                                        const SizedBox(width: 4),
                                        const Text('*',
                                            style: TextStyle(
                                                color: AdminTheme.black,
                                                fontWeight: FontWeight.bold)),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  if (f.type == 'textarea')
                                    TextField(
                                      maxLines: 3,
                                      decoration: InputDecoration(
                                        hintText:
                                            f.placeholder ?? 'Enter details...',
                                        border: const OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                      onChanged: (v) => setPreviewState(
                                          () => previewValues[f.id] = v),
                                    )
                                  else if (f.type == 'dropdown')
                                    DropdownButtonFormField<String>(
                                      decoration: const InputDecoration(
                                          border: OutlineInputBorder(),
                                          isDense: true),
                                      hint: Text(
                                          f.placeholder ?? 'Select option'),
                                      value: previewValues[f.id] as String?,
                                      items: (f.options ?? [])
                                          .map((o) => DropdownMenuItem(
                                              value: o, child: Text(o)))
                                          .toList(),
                                      onChanged: (val) => setPreviewState(
                                          () => previewValues[f.id] = val),
                                    )
                                  else if (f.type == 'radio')
                                    Column(
                                      children: (f.options ?? []).map((o) {
                                        return RadioListTile<String>(
                                          dense: true,
                                          title: Text(o,
                                              style: const TextStyle(
                                                  fontSize: 13)),
                                          value: o,
                                          groupValue:
                                              previewValues[f.id] as String?,
                                          onChanged: (val) => setPreviewState(
                                              () => previewValues[f.id] = val),
                                        );
                                      }).toList(),
                                    )
                                  else if (f.type == 'checkbox')
                                    Column(
                                      children: (f.options ?? []).map((o) {
                                        final selectedList = List<String>.from(
                                            (previewValues[f.id] as List?) ??
                                                const []);
                                        final checked =
                                            selectedList.contains(o);
                                        return CheckboxListTile(
                                          dense: true,
                                          title: Text(o,
                                              style: const TextStyle(
                                                  fontSize: 13)),
                                          value: checked,
                                          onChanged: (v) {
                                            setPreviewState(() {
                                              if (v == true) {
                                                if (!selectedList.contains(o)) {
                                                  selectedList.add(o);
                                                }
                                              } else {
                                                selectedList.remove(o);
                                              }
                                              previewValues[f.id] =
                                                  selectedList;
                                            });
                                          },
                                        );
                                      }).toList(),
                                    )
                                  else if (f.type == 'file_upload')
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        border:
                                            Border.all(color: AdminTheme.black),
                                        borderRadius: BorderRadius.circular(6),
                                        color: AdminTheme.white,
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.upload_file,
                                              color: AdminTheme.pine700),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                                f.placeholder ??
                                                    (f.allowMultiple
                                                        ? 'Upload multiple files (PDF, PNG, JPG)'
                                                        : 'Choose file to upload (PDF, PNG, JPG)'),
                                                style: const TextStyle(
                                                    fontSize: 12,
                                                    color: AdminTheme
                                                        .textSecondary)),
                                          ),
                                          OutlinedButton(
                                              onPressed: () {},
                                              child: Text(f.allowMultiple
                                                  ? '+ Add File'
                                                  : 'Browse')),
                                        ],
                                      ),
                                    )
                                  else if (f.type == 'repeatable_group')
                                    Builder(builder: (_) {
                                      final linkedCountRaw =
                                          (f.countFieldId != null &&
                                                  f.countFieldId!.isNotEmpty)
                                              ? int.tryParse(
                                                  previewValues[f.countFieldId]
                                                          ?.toString()
                                                          .trim() ??
                                                      '')
                                              : null;
                                      final count = (linkedCountRaw != null &&
                                              linkedCountRaw > 0)
                                          ? linkedCountRaw.clamp(1, 20)
                                          : ((previewValues['${f.id}_count']
                                                  as int?) ??
                                              1);
                                      final subs = f.subFields ?? const [];
                                      final rawBtn =
                                          f.addButtonLabel?.trim() ?? '';
                                      final cleanBtn = rawBtn.isNotEmpty
                                          ? rawBtn.replaceFirst(
                                              RegExp(r'^\+\s*'), '')
                                          : 'Add ${f.label}';
                                      return Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          for (var idx = 0;
                                              idx < count;
                                              idx++) ...[
                                            Container(
                                              margin: const EdgeInsets.only(
                                                  bottom: 8),
                                              padding: const EdgeInsets.all(10),
                                              decoration: BoxDecoration(
                                                color: AdminTheme.background,
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                border: Border.all(
                                                    color: AdminTheme.border),
                                              ),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Expanded(
                                                        child: Text(
                                                          '${f.label} #${idx + 1}',
                                                          style:
                                                              const TextStyle(
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            fontSize: 12.5,
                                                          ),
                                                        ),
                                                      ),
                                                      if (count > 1)
                                                        IconButton(
                                                          icon: const Icon(
                                                              Icons
                                                                  .delete_outline,
                                                              size: 16,
                                                              color: AdminTheme
                                                                  .error),
                                                          onPressed: () =>
                                                              setPreviewState(
                                                                  () {
                                                            final next =
                                                                count - 1;
                                                            previewValues[
                                                                    '${f.id}_count'] =
                                                                next;
                                                            if (f.countFieldId !=
                                                                    null &&
                                                                f.countFieldId!
                                                                    .isNotEmpty) {
                                                              previewValues[f
                                                                      .countFieldId!] =
                                                                  '$next';
                                                            }
                                                          }),
                                                        ),
                                                    ],
                                                  ),
                                                  ...subs.map((sf) => Padding(
                                                        padding:
                                                            const EdgeInsets
                                                                .only(top: 6),
                                                        child: Text(
                                                          '• ${sf.label}${sf.required ? ' *' : ''} (${sf.type}${sf.allowMultiple ? ', multi' : ''})',
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 12,
                                                            color: AdminTheme
                                                                .textSecondary,
                                                          ),
                                                        ),
                                                      )),
                                                ],
                                              ),
                                            ),
                                          ],
                                          OutlinedButton.icon(
                                            onPressed: () =>
                                                setPreviewState(() {
                                              final next = count + 1;
                                              previewValues['${f.id}_count'] =
                                                  next;
                                              if (f.countFieldId != null &&
                                                  f.countFieldId!.isNotEmpty) {
                                                previewValues[f.countFieldId!] =
                                                    '$next';
                                              }
                                            }),
                                            icon:
                                                const Icon(Icons.add, size: 16),
                                            label: Text(cleanBtn),
                                          ),
                                        ],
                                      );
                                    })
                                  else
                                    TextField(
                                      keyboardType: f.type == 'number'
                                          ? TextInputType.number
                                          : TextInputType.text,
                                      decoration: InputDecoration(
                                        hintText: f.placeholder ??
                                            'Enter ${f.label.toLowerCase()}...',
                                        border: const OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                      onChanged: (v) => setPreviewState(
                                          () => previewValues[f.id] = v),
                                    ),
                                ],
                              ),
                            );
                          }),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close Preview'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

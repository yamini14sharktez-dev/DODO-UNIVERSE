import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/empty_state_view.dart';

class FormBuilderScreen extends StatefulWidget {
  const FormBuilderScreen({super.key});

  @override
  State<FormBuilderScreen> createState() => _FormBuilderScreenState();
}

class _FormBuilderScreenState extends State<FormBuilderScreen> {
  final _client = AdminApiClient();

  List<ServiceCategoryItem> _flatCategories = [];
  String _selectedTarget = 'global'; // 'global' or category UUID
  String _title = 'Global Vendor Registration Form';
  String _description = 'Onboarding identity, statutory KYC, address and operating location verification';
  String _status = 'draft';
  int _version = 1;

  List<FormFieldItem> _fields = [];
  bool _isLoading = false;
  bool _isSaving = false;
  String? _error;

  static const _availableTypes = [
    {'type': 'text', 'label': 'Short Text', 'icon': Icons.short_text},
    {'type': 'textarea', 'label': 'Long Text Area', 'icon': Icons.notes},
    {'type': 'number', 'label': 'Numeric Input', 'icon': Icons.pin},
    {'type': 'dropdown', 'label': 'Dropdown Select', 'icon': Icons.arrow_drop_down_circle_outlined},
    {'type': 'radio', 'label': 'Single Choice (Radio)', 'icon': Icons.radio_button_checked},
    {'type': 'checkbox', 'label': 'Multiple Checkbox', 'icon': Icons.check_box_outlined},
    {'type': 'date', 'label': 'Date Picker', 'icon': Icons.calendar_today_outlined},
    {'type': 'time_slot', 'label': 'Time Slot', 'icon': Icons.access_time_outlined},
    {'type': 'file_upload', 'label': 'File / Document Upload', 'icon': Icons.upload_file_outlined},
  ];

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final roots = await _client.getCategories();
      final flat = <ServiceCategoryItem>[];
      void flatten(List<ServiceCategoryItem> list) {
        for (final c in list) {
          flat.add(c);
          if (c.children.isNotEmpty) flatten(c.children);
        }
      }
      flatten(roots);

      if (mounted) {
        setState(() {
          _flatCategories = flat;
        });
      }
    } catch (_) {
      // Categories may be empty initially; global form is always available
    }

    await _loadFormForTarget(_selectedTarget);
  }

  Future<void> _loadFormForTarget(String target) async {
    setState(() {
      _isLoading = true;
      _error = null;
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

      if (mounted) {
        setState(() {
          _title = res['title']?.toString() ??
              (target == 'global' ? 'Global Vendor Registration Form' : 'Service Qualification Form');
          _description = res['description']?.toString() ?? '';
          _status = res['status']?.toString() ?? 'draft';
          _version = (res['version'] is int) ? res['version'] as int : 1;
          _fields = loadedFields;
          _isLoading = false;

          // If global form has never been configured, prepopulate the standard vendor onboarding draft
          if (target == 'global' && _fields.isEmpty) {
            _fields = _defaultGlobalFields();
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _fields = target == 'global' ? _defaultGlobalFields() : [];
          _isLoading = false;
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
        options: ['Individual / Freelancer', 'Proprietorship', 'Partnership Firm', 'LLP', 'Private Limited'],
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
        options: ['Hyderabad', 'Bangalore', 'Mumbai', 'Delhi NCR', 'Chennai', 'Pune', 'Kolkata'],
      ),
      FormFieldItem(
        id: 'kyc_document',
        type: 'file_upload',
        label: 'Business Registration / KYC Document',
        placeholder: 'Upload Certificate of Incorporation / Trade License',
        required: false,
      ),
    ];
  }

  void _addField(String type) {
    setState(() {
      final count = _fields.length + 1;
      _fields.add(FormFieldItem(
        id: 'field_${DateTime.now().millisecondsSinceEpoch}',
        type: type,
        label: 'Custom Field $count',
        placeholder: 'Enter $type value...',
        required: false,
        options: (type == 'dropdown' || type == 'radio' || type == 'checkbox')
            ? ['Option 1', 'Option 2', 'Option 3']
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
    setState(() => _isSaving = true);
    try {
      final newVersion = publish ? _version + 1 : _version;
      final payload = {
        'title': _title,
        'description': _description,
        'status': publish ? 'published' : 'draft',
        'version': newVersion,
        'schema': {
          'fields': _fields.map((f) => f.toJson()).toList(),
        },
      };

      await _client.saveFormDefinition(_selectedTarget, payload);
      if (mounted) {
        setState(() {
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
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _showPreviewDialog() {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.preview_outlined, color: AdminTheme.pine700),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Live Form Preview: $_title', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    Text(
                      _selectedTarget == 'global' ? 'Scope: Global Vendor Onboarding' : 'Scope: Service Application',
                      style: const TextStyle(fontSize: 12, color: AdminTheme.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620, maxHeight: 600),
            child: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_description.isNotEmpty) ...[
                      Text(_description, style: const TextStyle(fontSize: 13, color: AdminTheme.textSecondary)),
                      const SizedBox(height: 16),
                    ],
                    if (_fields.isEmpty)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(32),
                          child: Text('No fields configured yet. Add fields from palette.'),
                        ),
                      )
                    else
                      ..._fields.map((f) => _buildPreviewField(f)),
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
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.pine700),
              onPressed: () {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Form test simulation completed successfully!')),
                );
              },
              child: const Text('Test Submit Verification', style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPreviewField(FormFieldItem f) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(f.label, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              if (f.required) ...[
                const SizedBox(width: 4),
                const Text('*', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
              ],
            ],
          ),
          const SizedBox(height: 6),
          if (f.type == 'textarea')
            TextField(
              maxLines: 3,
              decoration: InputDecoration(
                hintText: f.placeholder ?? 'Enter details...',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            )
          else if (f.type == 'dropdown')
            DropdownButtonFormField<String>(
              decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
              hint: Text(f.placeholder ?? 'Select option'),
              items: (f.options ?? []).map((o) => DropdownMenuItem(value: o, child: Text(o))).toList(),
              onChanged: (_) {},
            )
          else if (f.type == 'radio')
            Column(
              children: (f.options ?? [])
                  .map((o) => ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.radio_button_unchecked, size: 18),
                        title: Text(o, style: const TextStyle(fontSize: 13)),
                      ))
                  .toList(),
            )
          else if (f.type == 'checkbox')
            Column(
              children: (f.options ?? [])
                  .map((o) => CheckboxListTile(
                        dense: true,
                        title: Text(o, style: const TextStyle(fontSize: 13)),
                        value: false,
                        onChanged: (_) {},
                      ))
                  .toList(),
            )
          else if (f.type == 'date')
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_month, size: 18),
              label: Text(f.placeholder ?? 'Select Date'),
              onPressed: () {},
            )
          else if (f.type == 'time_slot')
            OutlinedButton.icon(
              icon: const Icon(Icons.access_time, size: 18),
              label: Text(f.placeholder ?? 'Select Time Slot'),
              onPressed: () {},
            )
          else if (f.type == 'file_upload')
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey.shade400, style: BorderStyle.solid),
                borderRadius: BorderRadius.circular(6),
                color: Colors.grey.shade50,
              ),
              child: Row(
                children: [
                  const Icon(Icons.upload_file, color: AdminTheme.pine700),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(f.placeholder ?? 'Choose file to upload (PDF, PNG, JPG)',
                        style: const TextStyle(fontSize: 12, color: AdminTheme.textSecondary)),
                  ),
                  OutlinedButton(onPressed: () {}, child: const Text('Browse')),
                ],
              ),
            )
          else
            TextField(
              keyboardType: f.type == 'number' ? TextInputType.number : TextInputType.text,
              decoration: InputDecoration(
                hintText: f.placeholder ?? 'Enter ${f.label.toLowerCase()}...',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 850;

        return SingleChildScrollView(
          padding: EdgeInsets.all(isNarrow ? 16 : 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 16,
                runSpacing: 12,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Dynamic Form Builder',
                            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: AdminTheme.textPrimary,
                                ),
                          ),
                          const SizedBox(width: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: _status == 'published' ? AdminTheme.pine100 : Colors.amber.shade100,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '$_status (v$_version)'.toUpperCase(),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: _status == 'published' ? AdminTheme.pine800 : Colors.amber.shade900,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Configure Global Vendor Registration and category-specific service qualification forms',
                        style: TextStyle(color: AdminTheme.textSecondary, fontSize: 13),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _showPreviewDialog,
                        icon: const Icon(Icons.remove_red_eye_outlined, size: 16),
                        label: const Text('Preview Form'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AdminTheme.pine700,
                          side: const BorderSide(color: AdminTheme.pine700),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _isSaving ? null : () => _saveForm(publish: false),
                        icon: const Icon(Icons.save_outlined, size: 16),
                        label: const Text('Save Draft'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.grey.shade800,
                          side: BorderSide(color: Colors.grey.shade400),
                        ),
                      ),
                      ElevatedButton.icon(
                        onPressed: _isSaving ? null : () => _saveForm(publish: true),
                        icon: _isSaving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.publish, size: 16),
                        label: Text(_isSaving ? 'Publishing...' : 'Publish Form Version'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AdminTheme.pine700,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Form Scope & Target Selector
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
                        const Icon(Icons.assignment_ind_outlined, color: AdminTheme.pine700),
                        const SizedBox(width: 12),
                        const Text('Form Scope & Target: ',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButton<String>(
                            value: _selectedTarget,
                            isExpanded: true,
                            underline: const SizedBox(),
                            items: [
                              const DropdownMenuItem(
                                value: 'global',
                                child: Row(
                                  children: [
                                    Icon(Icons.public, color: AdminTheme.pine700, size: 18),
                                    SizedBox(width: 8),
                                    Text('Global Vendor Registration Form (All Vendors)',
                                        style: TextStyle(fontWeight: FontWeight.bold)),
                                  ],
                                ),
                              ),
                              ..._flatCategories.map((c) {
                                return DropdownMenuItem(
                                  value: c.id,
                                  child: Row(
                                    children: [
                                      const Icon(Icons.handyman_outlined, size: 16, color: Colors.grey),
                                      const SizedBox(width: 8),
                                      Text('Service Qualification: ${c.name} (${c.categoryType})'),
                                    ],
                                  ),
                                );
                              }),
                            ],
                            onChanged: (val) {
                              if (val != null) {
                                setState(() => _selectedTarget = val);
                                _loadFormForTarget(val);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: TextEditingController(text: _title),
                            onChanged: (val) => _title = val,
                            decoration: const InputDecoration(
                              labelText: 'Form Title *',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: TextEditingController(text: _description),
                            onChanged: (val) => _description = val,
                            decoration: const InputDecoration(
                              labelText: 'Form Description / Guidance',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Main Layout: Palette & Canvas
              if (isNarrow) ...[
                // Field Palette (Wrap)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AdminTheme.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Field Palette (9 Types)',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _availableTypes.map((t) {
                          return OutlinedButton.icon(
                            onPressed: () => _addField(t['type'] as String),
                            icon: Icon(t['icon'] as IconData, size: 16),
                            label: Text(t['label'] as String, style: const TextStyle(fontSize: 12)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AdminTheme.textPrimary,
                              side: const BorderSide(color: AdminTheme.border),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                _buildCanvas(),
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Field Palette
                    Container(
                      width: 250,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AdminTheme.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Field Palette (9 Types)',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                          const SizedBox(height: 12),
                          ..._availableTypes.map((t) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: OutlinedButton.icon(
                                onPressed: () => _addField(t['type'] as String),
                                icon: Icon(t['icon'] as IconData, size: 16),
                                label: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(t['label'] as String, style: const TextStyle(fontSize: 12)),
                                ),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AdminTheme.textPrimary,
                                  side: const BorderSide(color: AdminTheme.border),
                                  minimumSize: const Size(double.infinity, 38),
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(child: _buildCanvas()),
                  ],
                ),
            ],
          ),
        );
      },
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
              Text('Form Canvas (${_fields.length} fields configured)',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              Text(
                'Target: ${_selectedTarget == "global" ? "Global Vendor Registration" : "Category ID: $_selectedTarget"}',
                style: const TextStyle(fontSize: 11, color: AdminTheme.textSecondary),
              ),
            ],
          ),
          const Divider(height: 24, color: AdminTheme.border),
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: CircularProgressIndicator(color: AdminTheme.pine700)),
            )
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(child: Text(_error!, style: const TextStyle(color: AdminTheme.error))),
            )
          else if (_fields.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: EmptyStateView(
                title: 'Form canvas is empty',
                message: 'Click any field type on the palette to add form inputs.',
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
    final hasOptions = field.type == 'dropdown' || field.type == 'radio' || field.type == 'checkbox';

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
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AdminTheme.pine100,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(field.type.toUpperCase(),
                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: AdminTheme.pine800)),
              ),
              const SizedBox(width: 8),
              Text('#${index + 1} (${field.id})', style: const TextStyle(fontSize: 11, color: AdminTheme.textSecondary)),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.arrow_upward, size: 16),
                tooltip: 'Move Up',
                onPressed: index > 0 ? () => _moveField(index, index - 1) : null,
              ),
              IconButton(
                icon: const Icon(Icons.arrow_downward, size: 16),
                tooltip: 'Move Down',
                onPressed: index < _fields.length - 1 ? () => _moveField(index, index + 1) : null,
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 16, color: AdminTheme.error),
                tooltip: 'Remove Field',
                onPressed: () => _removeField(index),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, cardConstraints) {
              final isStacked = cardConstraints.maxWidth < 520;

              if (isStacked) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: TextEditingController(text: field.label),
                      onChanged: (val) {
                        _fields[index] = FormFieldItem(
                          id: field.id,
                          type: field.type,
                          label: val,
                          placeholder: field.placeholder,
                          required: field.required,
                          options: field.options,
                        );
                      },
                      decoration: const InputDecoration(labelText: 'Field Label *', isDense: true),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: TextEditingController(text: field.placeholder ?? ''),
                      onChanged: (val) {
                        _fields[index] = FormFieldItem(
                          id: field.id,
                          type: field.type,
                          label: field.label,
                          placeholder: val,
                          required: field.required,
                          options: field.options,
                        );
                      },
                      decoration: const InputDecoration(labelText: 'Placeholder / Hint', isDense: true),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Checkbox(
                          value: field.required,
                          onChanged: (val) {
                            setState(() {
                              _fields[index] = FormFieldItem(
                                id: field.id,
                                type: field.type,
                                label: field.label,
                                placeholder: field.placeholder,
                                required: val ?? false,
                                options: field.options,
                              );
                            });
                          },
                        ),
                        const Text('Required Field', style: TextStyle(fontSize: 12)),
                      ],
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: TextEditingController(text: field.label),
                      onChanged: (val) {
                        _fields[index] = FormFieldItem(
                          id: field.id,
                          type: field.type,
                          label: val,
                          placeholder: field.placeholder,
                          required: field.required,
                          options: field.options,
                        );
                      },
                      decoration: const InputDecoration(labelText: 'Field Label *', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: TextEditingController(text: field.placeholder ?? ''),
                      onChanged: (val) {
                        _fields[index] = FormFieldItem(
                          id: field.id,
                          type: field.type,
                          label: field.label,
                          placeholder: val,
                          required: field.required,
                          options: field.options,
                        );
                      },
                      decoration: const InputDecoration(labelText: 'Placeholder / Hint', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Row(
                    children: [
                      Checkbox(
                        value: field.required,
                        onChanged: (val) {
                          setState(() {
                            _fields[index] = FormFieldItem(
                              id: field.id,
                              type: field.type,
                              label: field.label,
                              placeholder: field.placeholder,
                              required: val ?? false,
                              options: field.options,
                            );
                          });
                        },
                      ),
                      const Text('Required', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                ],
              );
            },
          ),
          if (hasOptions) ...[
            const SizedBox(height: 10),
            TextField(
              controller: TextEditingController(text: (field.options ?? []).join(', ')),
              onChanged: (val) {
                final split = val.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
                _fields[index] = FormFieldItem(
                  id: field.id,
                  type: field.type,
                  label: field.label,
                  placeholder: field.placeholder,
                  required: field.required,
                  options: split,
                );
              },
              decoration: const InputDecoration(
                labelText: 'Options (comma-separated)',
                hintText: 'Option 1, Option 2, Option 3',
                isDense: true,
                prefixIcon: Icon(Icons.list, size: 18),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

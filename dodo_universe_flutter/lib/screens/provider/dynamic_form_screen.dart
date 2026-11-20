import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/theme/app_theme.dart';

class DynamicFormScreen extends StatefulWidget {
  final Map<String, dynamic> service;
  final Map<String, dynamic>? existingApplication;
  final VoidCallback onSubmitted;

  const DynamicFormScreen({
    super.key,
    required this.service,
    this.existingApplication,
    required this.onSubmitted,
  });

  @override
  State<DynamicFormScreen> createState() => _DynamicFormScreenState();
}

class _DynamicFormScreenState extends State<DynamicFormScreen> {
  final _formKey = GlobalKey<FormState>();
  ApiClient get _api => GoAuthService.instance.apiClient;

  bool _isLoading = true;
  bool _isSubmitting = false;
  String? _error;
  List<dynamic> _fields = [];
  final Map<String, dynamic> _formData = {};

  // Category Suggestion Controllers
  final _suggestNameCtrl = TextEditingController();
  final _suggestDescCtrl = TextEditingController();
  String _suggestOfferingType = 'bookable_service';
  bool _isSuggestingCategory = false;

  @override
  void initState() {
    super.initState();
    _loadForm();
  }

  @override
  void dispose() {
    _suggestNameCtrl.dispose();
    _suggestDescCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadForm() async {
    final serviceId = widget.service['id']?.toString() ?? '';
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final res = await _api.getServiceForm(serviceId);
      if (mounted) {
        List<dynamic> parsedFields = [];
        if (res is Map && res['schema'] != null) {
          final schema = res['schema'];
          if (schema is Map && schema['fields'] is List) {
            parsedFields = schema['fields'] as List;
          }
        }
        // If no custom fields configured by admin, provide standard verification fields
        if (parsedFields.isEmpty) {
          parsedFields = [
            {
              'id': 'years_of_experience',
              'type': 'number',
              'label': 'Years of Experience in this Trade *',
              'required': true,
            },
            {
              'id': 'service_warranty_months',
              'type': 'number',
              'label': 'Service Guarantee / Warranty (in months)',
              'required': false,
            },
            {
              'id': 'trade_certification_number',
              'type': 'text',
              'label': 'Trade Certification / License Number',
              'required': false,
            },
            {
              'id': 'pricing_model',
              'type': 'dropdown',
              'label': 'Primary Pricing Model *',
              'options': ['Hourly Rate', 'Fixed Job Fee', 'Custom Quote Only'],
              'required': true,
            },
          ];
        }

        // Pre-fill existing submission data if available
        if (widget.existingApplication != null &&
            widget.existingApplication!['submitted_data'] is Map) {
          _formData.addAll(widget.existingApplication!['submitted_data'] as Map<String, dynamic>);
        }

        setState(() {
          _fields = parsedFields;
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

  Future<void> _submitApplication() async {
    if (!_formKey.currentState!.validate()) return;
    _formKey.currentState!.save();

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      final serviceId = widget.service['id']?.toString() ?? '';
      final payload = <String, dynamic>{
        'service_id': serviceId,
        'business_name': widget.service['name'] ?? '',
        'form_version': 1,
        'submitted_data': _formData,
        'documents': [
          {
            'doc_type': 'trade_certification',
            'vault_path': 'vault/cert_${serviceId.substring(0, 8)}.pdf',
          }
        ],
      };

      // If user suggested a category, bundle it with the application
      if (_suggestNameCtrl.text.trim().isNotEmpty) {
        payload['category_suggestions'] = [
          {
            'name': _suggestNameCtrl.text.trim(),
            'description': _suggestDescCtrl.text.trim(),
            'offering_type': _suggestOfferingType,
          }
        ];
      }

      await _api.applyService(payload);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Service qualification application submitted!'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
        widget.onSubmitted();
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isSubmitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final serviceName = widget.service['name']?.toString() ?? 'Service';

    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: Text('Apply: $serviceName', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryGreen))
          : ResponsiveContainer(
              maxWidth: 880,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: SingleChildScrollView(
                child: Form(
                  key: _formKey,
                  child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_error != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.red.shade200),
                        ),
                        child: Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 13)),
                      ),

                    Text(
                      'Service Verification Form for $serviceName',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.textPrimary),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Please provide the specific trade credentials and qualification criteria configured by the administrator for this Main Service.',
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 20),

                    // Dynamic Fields Renderer
                    ..._fields.map((f) => _buildField(f as Map<String, dynamic>)),

                    const SizedBox(height: 24),
                    const Divider(),
                    const SizedBox(height: 16),

                    // Suggest Subcategory Section
                    ExpansionTile(
                      initiallyExpanded: _isSuggestingCategory,
                      onExpansionChanged: (val) => setState(() => _isSuggestingCategory = val),
                      leading: const Icon(Icons.lightbulb_outline, color: AppTheme.primaryGreen),
                      title: const Text('Suggest a New Subcategory (Optional)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                      subtitle: const Text('Propose a specialized service or product category under this service line', style: TextStyle(fontSize: 12)),
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TextFormField(
                                controller: _suggestNameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Suggested Category Name',
                                  hintText: 'e.g. Italian Marble Polishing',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _suggestDescCtrl,
                                maxLines: 2,
                                decoration: const InputDecoration(
                                  labelText: 'Short Description',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 12),
                              DropdownButtonFormField<String>(
                                initialValue: _suggestOfferingType,
                                decoration: const InputDecoration(labelText: 'Category Offering Type', border: OutlineInputBorder()),
                                items: const [
                                  DropdownMenuItem(value: 'bookable_service', child: Text('Bookable Service (Time slots)')),
                                  DropdownMenuItem(value: 'product_category', child: Text('Product Only (Goods & MOQ)')),
                                  DropdownMenuItem(value: 'hybrid', child: Text('Hybrid (Materials + Labor)')),
                                  DropdownMenuItem(value: 'container', child: Text('Container / Sub-group')),
                                ],
                                onChanged: (val) {
                                  if (val != null) setState(() => _suggestOfferingType = val);
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 32),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryGreen,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        onPressed: _isSubmitting ? null : _submitApplication,
                        child: _isSubmitting
                            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : const Text('Submit Service Qualification', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                    ),
                    const SizedBox(height: 40),
                  ],
                ),
              ),
            ),
          ),
    );
  }

  Widget _buildField(Map<String, dynamic> field) {
    final id = field['id']?.toString() ?? '';
    final label = field['label']?.toString() ?? id;
    final type = field['type']?.toString() ?? 'text';
    final required = field['required'] == true;
    final options = (field['options'] is List) ? (field['options'] as List).map((e) => e.toString()).toList() : <String>[];

    switch (type) {
      case 'number':
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: TextFormField(
            initialValue: _formData[id]?.toString(),
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: label,
              border: const OutlineInputBorder(),
            ),
            validator: (val) {
              if (required && (val == null || val.trim().isEmpty)) return '$label is required';
              return null;
            },
            onSaved: (val) {
              if (val != null) _formData[id] = num.tryParse(val.trim()) ?? val.trim();
            },
          ),
        );

      case 'dropdown':
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: DropdownButtonFormField<String>(
            initialValue: _formData[id]?.toString() ?? (options.isNotEmpty ? options.first : null),
            decoration: InputDecoration(
              labelText: label,
              border: const OutlineInputBorder(),
            ),
            items: options.map((opt) => DropdownMenuItem(value: opt, child: Text(opt))).toList(),
            onChanged: (val) {
              if (val != null) setState(() => _formData[id] = val);
            },
            onSaved: (val) {
              if (val != null) _formData[id] = val;
            },
          ),
        );

      case 'checkbox':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: CheckboxListTile(
            title: Text(label, style: const TextStyle(fontSize: 14)),
            value: _formData[id] == true,
            onChanged: (val) => setState(() => _formData[id] = val),
            contentPadding: EdgeInsets.zero,
          ),
        );

      case 'text':
      default:
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: TextFormField(
            initialValue: _formData[id]?.toString(),
            decoration: InputDecoration(
              labelText: label,
              border: const OutlineInputBorder(),
            ),
            validator: (val) {
              if (required && (val == null || val.trim().isEmpty)) return '$label is required';
              return null;
            },
            onSaved: (val) {
              if (val != null) _formData[id] = val.trim();
            },
          ),
        );
    }
  }
}

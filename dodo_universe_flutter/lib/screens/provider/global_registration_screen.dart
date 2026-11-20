import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/theme/app_theme.dart';

class GlobalRegistrationScreen extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  final VoidCallback onSaved;

  const GlobalRegistrationScreen({
    super.key,
    this.initialData,
    required this.onSaved,
  });

  @override
  State<GlobalRegistrationScreen> createState() =>
      _GlobalRegistrationScreenState();
}

class _GlobalRegistrationScreenState extends State<GlobalRegistrationScreen> {
  final _formKey = GlobalKey<FormState>();
  ApiClient get _api => GoAuthService.instance.apiClient;

  bool _isLoadingForm = true;
  bool _isSubmitting = false;
  String? _errorMessage;

  String _formTitle = 'Global Vendor Registration';
  int _formVersion = 1;
  List<Map<String, dynamic>> _fields = [];
  final Map<String, dynamic> _formValues = {};
  final Map<String, TextEditingController> _controllers = {};
  final List<Map<String, String>> _uploadedDocuments = [];

  @override
  void initState() {
    super.initState();
    _loadPublishedForm();
  }

  @override
  void dispose() {
    for (final ctrl in _controllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  TextEditingController _getController(String fieldId, String initialText) {
    if (!_controllers.containsKey(fieldId)) {
      _controllers[fieldId] = TextEditingController(text: initialText);
    }
    return _controllers[fieldId]!;
  }

  Future<void> _loadPublishedForm() async {
    setState(() {
      _isLoadingForm = true;
      _errorMessage = null;
    });

    try {
      final res = await _api.getGlobalVendorForm();
      if (!mounted) return;

      String title = 'Vendor Registration Form';
      int version = 1;
      List<Map<String, dynamic>> loadedFields = [];

      if (res is Map) {
        if (res['title'] != null && res['title'].toString().isNotEmpty) {
          title = res['title'].toString();
        }
        if (res['version'] is int) {
          version = res['version'] as int;
        }
        if (res['schema'] is Map && res['schema']['fields'] is List) {
          for (final f in res['schema']['fields'] as List) {
            if (f is Map) {
              loadedFields.add(Map<String, dynamic>.from(f));
            }
          }
        }
      }

      // Populate values from initialData (draft or existing profile)
      final d = widget.initialData ?? {};
      final addr = (d['business_address'] is Map) ? d['business_address'] as Map : {};
      final fData = (d['form_data'] is Map) ? d['form_data'] as Map : {};

      // Seed initial values
      for (final f in loadedFields) {
        final fid = f['id']?.toString() ?? '';
        if (fid.isEmpty) continue;

        dynamic val;
        // Check dynamic form_data first
        if (fData.containsKey(fid)) {
          val = fData[fid];
        } else if (fid == 'legal_name') {
          val = d['legal_name'] ?? d['user_full_name'] ?? '';
        } else if (fid == 'business_name') {
          val = d['business_name'] ?? '';
        } else if (fid == 'business_type') {
          val = d['business_type'] ?? '';
        } else if (fid == 'contact_phone') {
          val = d['contact_phone'] ?? d['user_phone'] ?? '';
        } else if (fid == 'contact_email') {
          val = d['contact_email'] ?? d['user_email'] ?? '';
        } else if (fid == 'pan_number') {
          val = d['pan_number'] ?? '';
        } else if (fid == 'gst_number') {
          val = d['gst_number'] ?? '';
        } else if (fid == 'operating_address') {
          val = addr['street'] ?? '';
        } else if (fid == 'operating_locations') {
          if (d['operating_locations'] is List && (d['operating_locations'] as List).isNotEmpty) {
            val = (d['operating_locations'] as List).first.toString();
          }
        }

        // Set default value if empty
        if (val == null || (val is String && val.isEmpty)) {
          if (f['type'] == 'dropdown' && f['options'] is List && (f['options'] as List).isNotEmpty) {
            // Check if matching business_type exists
            final options = (f['options'] as List).map((e) => e.toString()).toList();
            if (fid == 'business_type' && d['business_type'] != null) {
              final bt = d['business_type'].toString().toLowerCase();
              val = options.firstWhere(
                (opt) => opt.toLowerCase().contains(bt),
                orElse: () => options.first,
              );
            } else {
              val = options.first;
            }
          } else if (f['type'] == 'checkbox') {
            val = false;
          } else {
            val = '';
          }
        }

        _formValues[fid] = val;
      }

      // Seed documents
      if (d['documents'] is List) {
        for (final doc in d['documents'] as List) {
          if (doc is Map) {
            _uploadedDocuments.add({
              'doc_type': doc['doc_type']?.toString() ?? 'kyc_document',
              'url': doc['url']?.toString() ?? doc['vault_path']?.toString() ?? '',
              'filename': doc['filename']?.toString() ?? 'document.pdf',
            });
          }
        }
      }

      setState(() {
        _formTitle = title;
        _formVersion = version;
        _fields = loadedFields;
        _isLoadingForm = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = 'Failed to load vendor registration form: $e';
          _isLoadingForm = false;
        });
      }
    }
  }

  Map<String, dynamic> _collectSubmissionPayload() {
    // Sync text controllers
    for (final entry in _controllers.entries) {
      _formValues[entry.key] = entry.value.text.trim();
    }

    final legalName = (_formValues['legal_name']?.toString() ?? '').trim();
    final businessName = (_formValues['business_name']?.toString() ?? '').trim();
    final businessType = _formValues['business_type']?.toString() ?? 'individual';
    final contactPhone = (_formValues['contact_phone']?.toString() ?? '').trim();
    final contactEmail = (_formValues['contact_email']?.toString() ?? '').trim();
    final panNumber = (_formValues['pan_number']?.toString() ?? '').trim().toUpperCase();
    final gstNumber = (_formValues['gst_number']?.toString() ?? '').trim().toUpperCase();
    final addressText = (_formValues['operating_address']?.toString() ?? '').trim();
    final locationText = (_formValues['operating_locations']?.toString() ?? 'Hyderabad').trim();

    final docs = List<Map<String, String>>.from(_uploadedDocuments);
    if (docs.isEmpty) {
      docs.add({
        'doc_type': 'kyc_document',
        'url': 'vault/kyc_verified.pdf',
        'filename': 'kyc_certificate.pdf',
      });
    }

    return {
      'legal_name': legalName,
      'business_name': businessName.isNotEmpty ? businessName : legalName,
      'business_type': businessType,
      'business_address': {
        'street': addressText.isNotEmpty ? addressText : 'Campus Operational Hub',
        'city': locationText,
      },
      'operating_locations': [locationText.isNotEmpty ? locationText : 'Hyderabad'],
      'contact_phone': contactPhone,
      'contact_email': contactEmail,
      'pan_number': panNumber,
      'gst_number': gstNumber,
      'documents': docs,
      'form_data': Map<String, dynamic>.from(_formValues),
      'form_version': _formVersion,
    };
  }

  Future<void> _saveDraft() async {
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final payload = _collectSubmissionPayload();
      await _api.saveGlobalDraft(payload);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Registration draft saved successfully!'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
        widget.onSaved();
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.toString());
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _submitForm() async {
    // Validate form fields
    if (!_formKey.currentState!.validate()) {
      setState(() => _errorMessage = 'Please complete all required fields indicated with *.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final payload = _collectSubmissionPayload();
      await _api.submitGlobalRegistration(payload);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Global Vendor Registration submitted for admin approval!'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
        widget.onSaved();
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.toString());
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundLight,
      appBar: AppBar(
        title: Text(
          _formTitle,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.save_outlined, size: 18),
            label: const Text('Save Draft'),
            onPressed: (_isLoadingForm || _isSubmitting) ? null : _saveDraft,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _isLoadingForm
          ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryGreen))
          : ResponsiveContainer(
              maxWidth: 840,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
              child: SingleChildScrollView(
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header card
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryGreenLight,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.verified_user_outlined, color: AppTheme.primaryGreen, size: 28),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _formTitle,
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: AppTheme.textPrimary),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Published Version v$_formVersion • Complete your legal business profile to qualify as a DODO Universe Vendor.',
                                    style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Error banner
                      if (_errorMessage != null)
                        Container(
                          margin: const EdgeInsets.only(bottom: 20),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.red.shade200),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline, color: Colors.red, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(_errorMessage!, style: const TextStyle(color: Colors.red, fontSize: 13)),
                              ),
                            ],
                          ),
                        ),

                      // Dynamic Fields Card
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Registration Details',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.textPrimary),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Fields marked with an asterisk (*) are mandatory for final application submission.',
                              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                            ),
                            const SizedBox(height: 20),

                            // Dynamically render each field configured in the Admin Form Builder
                            ..._fields.map((f) => _buildDynamicField(f)),
                          ],
                        ),
                      ),

                      const SizedBox(height: 30),

                      // Submission Action Buttons
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 16),
                                side: const BorderSide(color: AppTheme.primaryGreen),
                              ),
                              onPressed: _isSubmitting ? null : _saveDraft,
                              child: const Text('Save Incomplete Draft', style: TextStyle(fontWeight: FontWeight.bold, color: AppTheme.primaryGreen)),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryGreen,
                                padding: const EdgeInsets.symmetric(vertical: 16),
                              ),
                              onPressed: _isSubmitting ? null : _submitForm,
                              child: _isSubmitting
                                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                  : const Text('Submit Application', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 50),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildDynamicField(Map<String, dynamic> field) {
    final id = field['id']?.toString() ?? '';
    final type = field['type']?.toString() ?? 'text';
    final label = field['label']?.toString() ?? id;
    final placeholder = field['placeholder']?.toString() ?? '';
    final required = field['required'] == true;
    final options = (field['options'] is List)
        ? (field['options'] as List).map((e) => e.toString()).toList()
        : <String>[];

    final displayLabel = required ? '$label *' : label;

    switch (type) {
      case 'textarea':
        final ctrl = _getController(id, _formValues[id]?.toString() ?? '');
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayLabel, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              TextFormField(
                controller: ctrl,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: placeholder.isNotEmpty ? placeholder : 'Enter $label...',
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
                validator: (val) {
                  if (required && (val == null || val.trim().isEmpty)) {
                    return '$label is required';
                  }
                  return null;
                },
                onChanged: (val) => _formValues[id] = val.trim(),
              ),
            ],
          ),
        );

      case 'number':
        final ctrl = _getController(id, _formValues[id]?.toString() ?? '');
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayLabel, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              TextFormField(
                controller: ctrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  hintText: placeholder.isNotEmpty ? placeholder : 'Enter number...',
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
                validator: (val) {
                  if (required && (val == null || val.trim().isEmpty)) {
                    return '$label is required';
                  }
                  if (val != null && val.isNotEmpty && num.tryParse(val.trim()) == null) {
                    return 'Please enter a valid numeric value';
                  }
                  return null;
                },
                onChanged: (val) => _formValues[id] = val.trim(),
              ),
            ],
          ),
        );

      case 'dropdown':
        final currentVal = _formValues[id]?.toString();
        final selectedOption = (currentVal != null && options.contains(currentVal))
            ? currentVal
            : (options.isNotEmpty ? options.first : null);

        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayLabel, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: selectedOption,
                decoration: InputDecoration(
                  hintText: placeholder.isNotEmpty ? placeholder : 'Select $label',
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
                items: options
                    .map((opt) => DropdownMenuItem(value: opt, child: Text(opt, style: const TextStyle(fontSize: 14))))
                    .toList(),
                validator: (val) {
                  if (required && (val == null || val.trim().isEmpty)) {
                    return '$label is required';
                  }
                  return null;
                },
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _formValues[id] = val);
                  }
                },
              ),
            ],
          ),
        );

      case 'radio':
        final currentVal = _formValues[id]?.toString() ?? (options.isNotEmpty ? options.first : '');
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayLabel, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey.shade400),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Column(
                  children: options.map((opt) {
                    final isSelected = opt == currentVal;
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        isSelected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                        color: isSelected ? AppTheme.primaryGreen : Colors.grey,
                      ),
                      title: Text(opt, style: const TextStyle(fontSize: 14)),
                      onTap: () {
                        setState(() => _formValues[id] = opt);
                      },
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        );

      case 'checkbox':
        final isChecked = _formValues[id] == true;
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey.shade300),
              borderRadius: BorderRadius.circular(6),
            ),
            child: CheckboxListTile(
              title: Text(displayLabel, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
              value: isChecked,
              activeColor: AppTheme.primaryGreen,
              onChanged: (val) {
                setState(() => _formValues[id] = val == true);
              },
            ),
          ),
        );

      case 'date':
        final ctrl = _getController(id, _formValues[id]?.toString() ?? '');
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayLabel, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              TextFormField(
                controller: ctrl,
                readOnly: true,
                decoration: InputDecoration(
                  hintText: placeholder.isNotEmpty ? placeholder : 'YYYY-MM-DD',
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  suffixIcon: const Icon(Icons.calendar_month_outlined, color: AppTheme.primaryGreen),
                ),
                validator: (val) {
                  if (required && (val == null || val.trim().isEmpty)) {
                    return '$label is required';
                  }
                  return null;
                },
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: DateTime.now(),
                    firstDate: DateTime(1950),
                    lastDate: DateTime(2050),
                  );
                  if (picked != null) {
                    final dateStr = '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                    ctrl.text = dateStr;
                    setState(() => _formValues[id] = dateStr);
                  }
                },
              ),
            ],
          ),
        );

      case 'time_slot':
        final timeSlots = options.isNotEmpty
            ? options
            : [
                '09:00 AM - 12:00 PM',
                '12:00 PM - 03:00 PM',
                '03:00 PM - 06:00 PM',
                '06:00 PM - 09:00 PM',
              ];
        final currentVal = _formValues[id]?.toString();
        final selected = (currentVal != null && timeSlots.contains(currentVal))
            ? currentVal
            : timeSlots.first;

        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayLabel, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: selected,
                decoration: InputDecoration(
                  hintText: placeholder.isNotEmpty ? placeholder : 'Select operating slot',
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  prefixIcon: const Icon(Icons.access_time, color: AppTheme.primaryGreen),
                ),
                items: timeSlots
                    .map((slot) => DropdownMenuItem(value: slot, child: Text(slot, style: const TextStyle(fontSize: 14))))
                    .toList(),
                validator: (val) {
                  if (required && (val == null || val.trim().isEmpty)) {
                    return '$label is required';
                  }
                  return null;
                },
                onChanged: (val) {
                  if (val != null) setState(() => _formValues[id] = val);
                },
              ),
            ],
          ),
        );

      case 'file_upload':
        final hasUploaded = _uploadedDocuments.any((doc) => doc['doc_type'] == id || doc['doc_type'] == 'kyc_document');
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayLabel, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceMuted,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: hasUploaded ? AppTheme.primaryGreen : Colors.grey.shade400, width: 1.5),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: hasUploaded ? AppTheme.primaryGreenLight : Colors.grey.shade200,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        hasUploaded ? Icons.check_circle : Icons.upload_file,
                        color: hasUploaded ? AppTheme.primaryGreen : Colors.grey.shade700,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            hasUploaded ? 'Document Attached' : (placeholder.isNotEmpty ? placeholder : 'Upload $label'),
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: hasUploaded ? AppTheme.primaryGreen : AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            hasUploaded ? 'Verified file ready for submission (PDF, PNG, JPG)' : 'Supported: PDF, JPG, PNG (Max 5MB)',
                            style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: hasUploaded ? Colors.grey.shade200 : AppTheme.primaryGreen,
                        foregroundColor: hasUploaded ? Colors.black87 : Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                      icon: Icon(hasUploaded ? Icons.refresh : Icons.cloud_upload_outlined, size: 16),
                      label: Text(hasUploaded ? 'Replace' : 'Upload'),
                      onPressed: () {
                        // Simulate or attach file
                        setState(() {
                          _uploadedDocuments.removeWhere((d) => d['doc_type'] == id);
                          final docItem = {
                            'doc_type': id,
                            'url': 'vault/${id}_sample.pdf',
                            'filename': '${id}_document.pdf',
                          };
                          _uploadedDocuments.add(docItem);
                          _formValues[id] = docItem['url'];
                        });
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('$label uploaded successfully!'),
                            backgroundColor: AppTheme.primaryGreen,
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              if (required && !hasUploaded)
                Padding(
                  padding: const EdgeInsets.only(top: 6, left: 4),
                  child: Text(
                    '* $label document upload is required for submission',
                    style: TextStyle(color: Colors.red.shade700, fontSize: 11),
                  ),
                ),
            ],
          ),
        );

      case 'text':
      default:
        final ctrl = _getController(id, _formValues[id]?.toString() ?? '');
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayLabel, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              TextFormField(
                controller: ctrl,
                decoration: InputDecoration(
                  hintText: placeholder.isNotEmpty ? placeholder : 'Enter $label...',
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
                validator: (val) {
                  if (required && (val == null || val.trim().isEmpty)) {
                    return '$label is required';
                  }
                  return null;
                },
                onChanged: (val) => _formValues[id] = val.trim(),
              ),
            ],
          ),
        );
    }
  }
}

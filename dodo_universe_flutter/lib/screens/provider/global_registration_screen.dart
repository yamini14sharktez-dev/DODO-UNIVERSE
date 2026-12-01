import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/document_upload_field.dart';
import 'widgets/location_picker_with_radius.dart';

class GlobalRegistrationScreen extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  final VoidCallback onSaved;
  final bool isEmbedded;
  final ApiClient? apiClient;
  final DocumentFilePicker? documentPicker;

  const GlobalRegistrationScreen({
    super.key,
    this.initialData,
    required this.onSaved,
    this.isEmbedded = false,
    this.apiClient,
    this.documentPicker,
  });

  @override
  State<GlobalRegistrationScreen> createState() =>
      _GlobalRegistrationScreenState();
}

class _GlobalRegistrationScreenState extends State<GlobalRegistrationScreen> {
  final _formKey = GlobalKey<FormState>();
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  bool _isLoadingForm = true;
  bool _isSubmitting = false;
  String? _errorMessage;

  String _formTitle = 'Global Vendor Registration';
  int _formVersion = 1;
  List<Map<String, dynamic>> _fields = [];
  final Map<String, dynamic> _formValues = {};
  final Map<String, TextEditingController> _controllers = {};
  final List<Map<String, String>> _uploadedDocuments = [];
  Map<String, dynamic> _businessAddressData = {
    'shop_building': '',
    'street': 'Gachibowli Main Road',
    'street_area': 'Gachibowli Main Road',
    'city': 'Hyderabad',
    'state': 'Telangana',
    'pin_code': '500032',
    'country': 'India',
    'latitude': 17.4401,
    'longitude': 78.3489,
    'coverage_radius_km': 5.0,
  };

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
      final addr = (d['business_address'] is Map)
          ? Map<String, dynamic>.from(d['business_address'] as Map)
          : <String, dynamic>{};
      if (addr.isNotEmpty) {
        _businessAddressData = {
          'shop_building': addr['shop_building'] ?? '',
          'street':
              addr['street'] ?? addr['street_area'] ?? 'Gachibowli Main Road',
          'street_area':
              addr['street_area'] ?? addr['street'] ?? 'Gachibowli Main Road',
          'city': addr['city'] ?? 'Hyderabad',
          'state': addr['state'] ?? 'Telangana',
          'pin_code': addr['pin_code'] ?? '500032',
          'country': addr['country'] ?? 'India',
          'latitude': (addr['latitude'] as num?)?.toDouble() ?? 17.4401,
          'longitude': (addr['longitude'] as num?)?.toDouble() ?? 78.3489,
          'coverage_radius_km':
              (addr['coverage_radius_km'] as num?)?.toDouble() ?? 5.0,
        };
      }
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
          if (d['operating_locations'] is List &&
              (d['operating_locations'] as List).isNotEmpty) {
            val = (d['operating_locations'] as List).first.toString();
          }
        }

        // Set default value if empty
        if (val == null || (val is String && val.isEmpty)) {
          if (f['type'] == 'dropdown' &&
              f['options'] is List &&
              (f['options'] as List).isNotEmpty) {
            // Check if matching business_type exists
            final options =
                (f['options'] as List).map((e) => e.toString()).toList();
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
            final docType = doc['doc_type']?.toString() ?? 'kyc_document';
            final docUrl =
                doc['vault_path']?.toString() ?? doc['url']?.toString() ?? '';
            _uploadedDocuments.add({
              if (doc['document_id'] != null)
                'document_id': doc['document_id'].toString(),
              'doc_type': docType,
              'url': docUrl,
              'vault_path': docUrl,
              'filename': doc['filename']?.toString() ?? 'document.pdf',
            });
            if (docUrl.isNotEmpty &&
                (_formValues[docType] == null ||
                    _formValues[docType].toString().isEmpty)) {
              _formValues[docType] = docUrl;
            }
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
    final businessName =
        (_formValues['business_name']?.toString() ?? '').trim();
    final businessType =
        _formValues['business_type']?.toString() ?? 'individual';
    final contactPhone =
        (_formValues['contact_phone']?.toString() ?? '').trim();
    final contactEmail =
        (_formValues['contact_email']?.toString() ?? '').trim();
    final panNumber =
        (_formValues['pan_number']?.toString() ?? '').trim().toUpperCase();
    final gstNumber =
        (_formValues['gst_number']?.toString() ?? '').trim().toUpperCase();
    final addressText =
        (_formValues['operating_address']?.toString() ?? '').trim();
    final locationText =
        (_formValues['operating_locations']?.toString() ?? 'Hyderabad').trim();

    final docs = List<Map<String, String>>.from(_uploadedDocuments);

    final addressObj = Map<String, dynamic>.from(_businessAddressData);
    if (addressObj['street'] == null ||
        addressObj['street'].toString().isEmpty) {
      addressObj['street'] =
          addressText.isNotEmpty ? addressText : 'Gachibowli Main Road';
    }
    final cityVal = addressObj['city']?.toString() ??
        (locationText.isNotEmpty ? locationText : 'Hyderabad');

    return {
      'legal_name': legalName,
      'business_name': businessName.isNotEmpty ? businessName : legalName,
      'business_type': businessType,
      'business_address': addressObj,
      'operating_locations': [cityVal],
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
        if (!widget.isEmbedded && Navigator.canPop(context)) {
          Navigator.pop(context);
        }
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
    // 1. Validate form fields
    if (!_formKey.currentState!.validate()) {
      setState(() => _errorMessage =
          'Please complete all required fields indicated with *.');
      return;
    }

    // 2. Validate mandatory business location and coverage radius
    final lat = (_businessAddressData['latitude'] as num?)?.toDouble();
    final lng = (_businessAddressData['longitude'] as num?)?.toDouble();
    final radius =
        (_businessAddressData['coverage_radius_km'] as num?)?.toDouble() ?? 0.0;
    final street = (_businessAddressData['street'] ??
            _businessAddressData['street_area'] ??
            '')
        .toString()
        .trim();
    final city = (_businessAddressData['city'] ?? '').toString().trim();

    if (lat == null ||
        lng == null ||
        (lat == 0 && lng == 0) ||
        (street.isEmpty && city.isEmpty)) {
      setState(() => _errorMessage =
          'Mandatory: Please select your business store location on OpenStreetMap and confirm the address.');
      return;
    }
    if (radius <= 0) {
      setState(() => _errorMessage =
          'Mandatory: Please select a valid service/delivery coverage radius (> 0 KM) around your store.');
      return;
    }

    // 3. Validate mandatory file_upload fields
    for (final f in _fields) {
      if (f['type'] == 'file_upload' && f['required'] == true) {
        final fid = f['id']?.toString() ?? '';
        final label = f['label']?.toString() ?? fid;
        final hasDoc = _uploadedDocuments.any((d) =>
            d['doc_type'] == fid &&
            ((d['vault_path'] ?? d['url'] ?? '').trim().isNotEmpty));
        final hasVal =
            (_formValues[fid]?.toString().trim().isNotEmpty ?? false);
        if (!hasDoc && !hasVal) {
          setState(() => _errorMessage =
              'Mandatory: Please upload "$label" before submitting.');
          return;
        }
      }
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
            content: Text(
                'Global Vendor Registration submitted for admin approval!'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
        widget.onSaved();
        if (!widget.isEmbedded && Navigator.canPop(context)) {
          Navigator.pop(context);
        }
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
      appBar: widget.isEmbedded
          ? null
          : AppBar(
              title: Text(
                _formTitle,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              actions: [
                TextButton.icon(
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: const Text('Save Draft'),
                  onPressed:
                      (_isLoadingForm || _isSubmitting) ? null : _saveDraft,
                ),
                const SizedBox(width: 8),
              ],
            ),
      body: _isLoadingForm
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.primaryGreen))
          : ResponsiveContainer(
              maxWidth: 840,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
              child: SingleChildScrollView(
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.isEmbedded) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _formTitle,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 20,
                                        color: AppTheme.textPrimary),
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    'Step 1 of 2: Global Business Identity & Operating Service Area',
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 8),
                              ),
                              icon: const Icon(Icons.save_outlined, size: 16),
                              label: const Text('Save Draft',
                                  style: TextStyle(fontSize: 12)),
                              onPressed: (_isLoadingForm || _isSubmitting)
                                  ? null
                                  : _saveDraft,
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                      ],
                      // Rejection Alert Banner if previously rejected
                      if (widget.initialData?['rejection_reason'] != null &&
                          widget.initialData!['rejection_reason']
                              .toString()
                              .isNotEmpty) ...[
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 16),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.red.shade300),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.error_outline,
                                  color: Colors.red.shade800, size: 24),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Registration Needs Correction',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                          color: Colors.red.shade900),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Reason from Admin: ${widget.initialData!['rejection_reason']}',
                                      style: TextStyle(
                                          fontSize: 13,
                                          color: Colors.red.shade800,
                                          height: 1.3),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      'Please review and update the relevant details below, then click "Submit for Admin Approval" to resubmit.',
                                      style: TextStyle(
                                          fontSize: 11, color: Colors.black87),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      // Correction Request Banner
                      if (widget.initialData?['correction_notes'] != null &&
                          widget.initialData!['correction_notes']
                              .toString()
                              .isNotEmpty) ...[
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 16),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.amber.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.amber.shade400),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.rule_folder_outlined,
                                  color: Colors.amber.shade900, size: 24),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Field Corrections Requested',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                          color: Colors.amber.shade900),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Admin Notes: ${widget.initialData!['correction_notes']}',
                                      style: TextStyle(
                                          fontSize: 13,
                                          color: Colors.amber.shade900,
                                          height: 1.3),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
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
                              child: const Icon(Icons.verified_user_outlined,
                                  color: AppTheme.primaryGreen, size: 28),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _formTitle,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 18,
                                        color: AppTheme.textPrimary),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Published Version v$_formVersion • Complete your legal business profile to qualify as a DODO Universe Vendor.',
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.textSecondary),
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
                              const Icon(Icons.error_outline,
                                  color: Colors.red, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(_errorMessage!,
                                    style: const TextStyle(
                                        color: Colors.red, fontSize: 13)),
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
                              style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  color: AppTheme.textPrimary),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Fields marked with an asterisk (*) are mandatory for final application submission.',
                              style: TextStyle(
                                  fontSize: 12, color: AppTheme.textSecondary),
                            ),
                            const SizedBox(height: 20),

                            // Dynamically render each field configured in the Admin Form Builder (excluding raw text operating_address)
                            ..._fields
                                .where((f) =>
                                    f['id'] != 'operating_address' &&
                                    f['id'] != 'operating_locations')
                                .map((f) => _buildDynamicField(f)),
                          ],
                        ),
                      ),

                      const SizedBox(height: 24),

                      // Interactive Location Map & Service Coverage Radius
                      LocationPickerWithRadius(
                        initialAddress: _businessAddressData,
                        onAddressChanged: (addr) {
                          _businessAddressData = addr;
                          _formValues['operating_address'] =
                              addr['formatted_address'] ?? addr['street'];
                          _formValues['latitude'] = addr['latitude'];
                          _formValues['longitude'] = addr['longitude'];
                          _formValues['coverage_radius_km'] =
                              addr['coverage_radius_km'];
                        },
                      ),

                      const SizedBox(height: 30),

                      // Submission Action Buttons
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 16),
                                side: const BorderSide(
                                    color: AppTheme.primaryGreen),
                              ),
                              onPressed: _isSubmitting ? null : _saveDraft,
                              child: const Text('Save Incomplete Draft',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryGreen)),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryGreen,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 16),
                              ),
                              onPressed: _isSubmitting ? null : _submitForm,
                              child: _isSubmitting
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                          color: Colors.white, strokeWidth: 2))
                                  : const Text('Submit Application',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white)),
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
              Text(displayLabel,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              TextFormField(
                controller: ctrl,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText:
                      placeholder.isNotEmpty ? placeholder : 'Enter $label...',
                  border: const OutlineInputBorder(),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
              Text(displayLabel,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              TextFormField(
                controller: ctrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  hintText:
                      placeholder.isNotEmpty ? placeholder : 'Enter number...',
                  border: const OutlineInputBorder(),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
                validator: (val) {
                  if (required && (val == null || val.trim().isEmpty)) {
                    return '$label is required';
                  }
                  if (val != null &&
                      val.isNotEmpty &&
                      num.tryParse(val.trim()) == null) {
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
        final selectedOption =
            (currentVal != null && options.contains(currentVal))
                ? currentVal
                : (options.isNotEmpty ? options.first : null);

        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayLabel,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: selectedOption,
                decoration: InputDecoration(
                  hintText:
                      placeholder.isNotEmpty ? placeholder : 'Select $label',
                  border: const OutlineInputBorder(),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
                items: options
                    .map((opt) => DropdownMenuItem(
                        value: opt,
                        child: Text(opt, style: const TextStyle(fontSize: 14))))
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
        final currentVal = _formValues[id]?.toString() ??
            (options.isNotEmpty ? options.first : '');
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayLabel,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: AppTheme.textPrimary)),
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
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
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
              title: Text(displayLabel,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w500)),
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
              Text(displayLabel,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              TextFormField(
                controller: ctrl,
                readOnly: true,
                decoration: InputDecoration(
                  hintText: placeholder.isNotEmpty ? placeholder : 'YYYY-MM-DD',
                  border: const OutlineInputBorder(),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  suffixIcon: const Icon(Icons.calendar_month_outlined,
                      color: AppTheme.primaryGreen),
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
                    final dateStr =
                        '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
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
              Text(displayLabel,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: selected,
                decoration: InputDecoration(
                  hintText: placeholder.isNotEmpty
                      ? placeholder
                      : 'Select operating slot',
                  border: const OutlineInputBorder(),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  prefixIcon: const Icon(Icons.access_time,
                      color: AppTheme.primaryGreen),
                ),
                items: timeSlots
                    .map((slot) => DropdownMenuItem(
                        value: slot,
                        child:
                            Text(slot, style: const TextStyle(fontSize: 14))))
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
        final attachedDoc = _uploadedDocuments.firstWhere(
          (doc) => doc['doc_type'] == id,
          orElse: () => const <String, String>{},
        );
        final hasUploaded =
            (attachedDoc['vault_path'] ?? attachedDoc['url'] ?? '')
                    .trim()
                    .isNotEmpty ||
                (_formValues[id]?.toString().trim().isNotEmpty ?? false);
        final rawAllowed = field['allowed_extensions'];
        final allowedExts = rawAllowed is List
            ? rawAllowed
                .map((e) => e.toString())
                .where((e) => e.trim().isNotEmpty)
                .toList()
            : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DocumentUploadField(
              fieldId: id,
              label: label,
              isRequired: required,
              placeholder: placeholder,
              allowedExtensions: allowedExts,
              attachedDocument: attachedDoc,
              fallbackPath: _formValues[id]?.toString(),
              apiClient: _api,
              documentPicker: widget.documentPicker,
              onUploaded: (docRecord) {
                setState(() {
                  _uploadedDocuments.removeWhere((d) => d['doc_type'] == id);
                  _uploadedDocuments.add(docRecord);
                  _formValues[id] =
                      docRecord['vault_path'] ?? docRecord['url'] ?? '';
                });
              },
              onRemoved: () {
                setState(() {
                  _uploadedDocuments.removeWhere((d) => d['doc_type'] == id);
                  _formValues[id] = '';
                });
              },
            ),
            if (required && !hasUploaded)
              Padding(
                padding: const EdgeInsets.only(bottom: 12, left: 4),
                child: Text(
                  '* $label document upload is required for submission',
                  style: TextStyle(color: Colors.red.shade700, fontSize: 11),
                ),
              ),
          ],
        );

      case 'text':
      default:
        final ctrl = _getController(id, _formValues[id]?.toString() ?? '');
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(displayLabel,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: AppTheme.textPrimary)),
              const SizedBox(height: 8),
              TextFormField(
                controller: ctrl,
                decoration: InputDecoration(
                  hintText:
                      placeholder.isNotEmpty ? placeholder : 'Enter $label...',
                  border: const OutlineInputBorder(),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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

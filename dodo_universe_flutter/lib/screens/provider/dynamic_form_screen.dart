import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/responsive/responsive_layout.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/document_upload_field.dart';

export '../../core/widgets/document_upload_field.dart'
    show PickedDocumentFile, DocumentFilePicker;

class DynamicFormScreen extends StatefulWidget {
  final Map<String, dynamic> service;
  final Map<String, dynamic>? existingApplication;
  final VoidCallback onSubmitted;
  final ApiClient? apiClient;
  final DocumentFilePicker? documentPicker;

  const DynamicFormScreen({
    super.key,
    required this.service,
    this.existingApplication,
    required this.onSubmitted,
    this.apiClient,
    this.documentPicker,
  });

  @override
  State<DynamicFormScreen> createState() => _DynamicFormScreenState();
}

class _DynamicFormScreenState extends State<DynamicFormScreen> {
  final _formKey = GlobalKey<FormState>();
  ApiClient get _api => widget.apiClient ?? GoAuthService.instance.apiClient;

  bool _isLoading = true;
  bool _isSubmitting = false;
  String? _error;

  String _formTitle = 'Service Qualification Form';
  String _formDescription = '';
  int _formVersion = 1;
  List<dynamic> _fields = [];
  List<dynamic> _predefinedSubcategories = [];
  List<Map<String, dynamic>> _mainServiceComponents = [];
  int _currentStep = 0;
  bool _isPredefinedCardView = false;
  final Set<String> _selectedSubcategories = {};
  final Set<String> _expandedCatalogueNodes = {};
  final Map<String, Map<String, dynamic>> _customizedListings = {};
  final Map<String, dynamic> _formData = {};
  final List<Map<String, dynamic>> _uploadedDocuments = [];
  final Map<String, TextEditingController> _controllers = {};

  bool _isContainerNode(Map<String, dynamic> node) {
    final rawType = node['category_type']?.toString() ?? '';
    return rawType == 'container' || rawType == 'category_only';
  }

  bool _isBookableNode(Map<String, dynamic> node) {
    final rawType = node['category_type']?.toString() ?? '';
    final rules =
        node['booking_rules'] is Map ? (node['booking_rules'] as Map) : {};
    return rawType == 'bookable_service' ||
        rawType == 'appointment_booking' ||
        rawType == 'hybrid' ||
        rules['slot_duration_minutes'] != null;
  }

  List<String> _getDescendantActualServiceIds(Map<String, dynamic> node) {
    final List<String> ids = [];
    void walk(Map<String, dynamic> current) {
      final children =
          (current['children'] is List) ? (current['children'] as List) : [];
      if (!_isContainerNode(current)) {
        final id = current['id']?.toString() ?? '';
        if (id.isNotEmpty) ids.add(id);
      }
      for (final c in children) {
        if (c is Map) {
          walk(Map<String, dynamic>.from(c));
        }
      }
    }

    walk(node);
    return ids;
  }

  /// Returns true (all selected), false (none selected), or null (partially selected / indeterminate).
  bool? _getNodeTriState(Map<String, dynamic> node) {
    if (!_isContainerNode(node)) {
      final id = node['id']?.toString() ?? '';
      return _selectedSubcategories.contains(id);
    }
    final actualIds = _getDescendantActualServiceIds(node);
    if (actualIds.isEmpty) return false;
    final selectedCount =
        actualIds.where((id) => _selectedSubcategories.contains(id)).length;
    if (selectedCount == 0) return false;
    if (selectedCount == actualIds.length) return true;
    return null;
  }

  void _toggleNodeSelection(Map<String, dynamic> node) {
    final actualIds = _getDescendantActualServiceIds(node);
    if (actualIds.isEmpty) return;
    final currentState = _getNodeTriState(node);
    setState(() {
      if (currentState == true) {
        // Currently fully selected -> uncheck everything underneath
        _selectedSubcategories.removeAll(actualIds);
      } else {
        // Currently unchecked or partially selected -> check all descendants
        _selectedSubcategories.addAll(actualIds);
      }
    });
  }

  int _countAllActualServices() {
    int total = 0;
    for (final n in _predefinedSubcategories) {
      if (n is Map) {
        total +=
            _getDescendantActualServiceIds(Map<String, dynamic>.from(n)).length;
      }
    }
    return total;
  }

  @override
  void initState() {
    super.initState();
    _loadForm();
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _getController(String id, String initial) {
    if (!_controllers.containsKey(id)) {
      _controllers[id] = TextEditingController(text: initial);
    }
    return _controllers[id]!;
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
        String title = widget.service['name'] != null
            ? '${widget.service['name']} Verification Form'
            : 'Service Verification Form';
        String desc =
            'Complete trade credentials and verification requirements for this Main Service.';
        int ver = 1;

        if (res is Map) {
          if (res['title'] != null && res['title'].toString().isNotEmpty) {
            title = res['title'].toString();
          }
          if (res['description'] != null) {
            desc = res['description'].toString();
          }
          if (res['version'] is int) {
            ver = res['version'] as int;
          }
          if (res['schema'] is Map && res['schema']['fields'] is List) {
            parsedFields = res['schema']['fields'] as List;
          }
        }

        // Extract predefined subcategories configured by Admin under this service
        List<dynamic> subcats = [];
        if (widget.service['children'] is List) {
          subcats = List<dynamic>.from(widget.service['children'] as List);
        }

        // Fetch mapped service components for this Main Service
        List<Map<String, dynamic>> loadedComponents = [];
        try {
          final compRes =
              await _api.listPermittedComponentsForService(serviceId);
          if (compRes is Map && compRes['items'] is List) {
            loadedComponents =
                List<Map<String, dynamic>>.from(compRes['items']);
          }
        } catch (_) {}

        // Expand all categories in tree initially
        void expandNodes(List<dynamic> list) {
          for (final n in list) {
            if (n is Map) {
              final id = n['id']?.toString() ?? '';
              if (id.isNotEmpty) _expandedCatalogueNodes.add(id);
              if (n['children'] is List) {
                expandNodes(n['children'] as List);
              }
            }
          }
        }

        expandNodes(subcats);

        // Pre-fill existing submission data if available
        if (widget.existingApplication != null) {
          final existing = widget.existingApplication!;
          if (existing['submitted_data'] is Map) {
            final sData =
                Map<String, dynamic>.from(existing['submitted_data'] as Map);
            _formData.addAll(sData);
            if (sData['selected_subcategories'] is List) {
              for (final subId in sData['selected_subcategories'] as List) {
                _selectedSubcategories.add(subId.toString());
              }
            }
            if (sData['customized_listings'] is Map) {
              final cMap = Map<String, dynamic>.from(
                  sData['customized_listings'] as Map);
              cMap.forEach((k, v) {
                if (v is Map) {
                  _customizedListings[k] = Map<String, dynamic>.from(v);
                }
              });
            }
          }
          if (existing['documents'] is List) {
            for (final d in (existing['documents'] as List)) {
              if (d is Map) {
                _uploadedDocuments.add(Map<String, dynamic>.from(d));
              }
            }
          }
        }

        setState(() {
          _formTitle = title;
          _formDescription = desc;
          _formVersion = ver;
          _fields = parsedFields;
          _predefinedSubcategories = subcats;
          _mainServiceComponents = loadedComponents;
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

  bool _isFieldVisible(Map<String, dynamic> field) {
    final depId = field['depends_on_field_id']?.toString().trim() ?? '';
    if (depId.isEmpty) return true;
    final depVal = field['depends_on_value']?.toString().trim() ?? '';
    final parentVal = _formData[depId];
    if (parentVal == null) return false;
    if (parentVal is List) {
      return parentVal.map((e) => e.toString().trim()).contains(depVal);
    }
    return parentVal.toString().trim() == depVal;
  }

  bool _validateStep1() {
    final formValid = _formKey.currentState?.validate() ?? true;
    if (!formValid) {
      setState(() {
        _error = 'Please complete all required fields in Step 1.';
      });
      return false;
    }

    for (final f in _fields) {
      if (f is! Map) continue;
      final field = Map<String, dynamic>.from(f);
      if (!_isFieldVisible(field)) continue;
      final fid = field['id']?.toString() ?? '';
      final flabel = field['label']?.toString() ?? 'Field';
      final ftype = field['type']?.toString() ?? 'text';
      final isReq = field['required'] == true;

      if (ftype == 'checkbox' &&
          isReq &&
          field['options'] is List &&
          (field['options'] as List).isNotEmpty) {
        final sel = _formData[fid];
        if (sel is! List || sel.isEmpty) {
          setState(() =>
              _error = 'Please select at least one option for "$flabel".');
          return false;
        }
      } else if (ftype == 'file_upload' && isReq) {
        final val = _formData[fid];
        final hasDoc = _uploadedDocuments.any((doc) =>
                doc['doc_type'] == fid ||
                (doc['doc_type']?.toString().startsWith('${fid}_') ?? false)) ||
            (val is List && val.isNotEmpty) ||
            (val is String && val.trim().isNotEmpty);
        if (!hasDoc) {
          setState(() {
            _error = 'Please upload the mandatory document: "$flabel"';
          });
          return false;
        }
      } else if (ftype == 'repeatable_group') {
        final entries = _formData[fid] is List
            ? (_formData[fid] as List).whereType<Map>().toList()
            : <Map>[];
        if (isReq && entries.isEmpty) {
          setState(
              () => _error = 'Please add at least one entry in "$flabel".');
          return false;
        }
        final subFields = (field['sub_fields'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        for (var i = 0; i < entries.length; i++) {
          final entry = entries[i];
          for (final sf in subFields) {
            if (sf['required'] != true) continue;
            final sfId = sf['id']?.toString() ?? '';
            final sfLabel = sf['label']?.toString() ?? sfId;
            final val = entry[sfId];
            final empty = val == null ||
                (val is String && val.trim().isEmpty) ||
                (val is List && val.isEmpty);
            if (empty) {
              setState(() =>
                  _error = 'Please complete "$sfLabel" in $flabel #${i + 1}.');
              return false;
            }
          }
        }
      }
    }

    if (_error != null) {
      setState(() => _error = null);
    }
    return true;
  }

  Future<void> _saveApplication({required bool isDraft}) async {
    if (!isDraft && !_validateStep1()) {
      setState(() => _currentStep = 0);
      return;
    }
    _formKey.currentState?.save();

    // Copy any top-level controller values into _formData (skipping composite repeatable keys)
    _controllers.forEach((key, ctrl) {
      if (key.contains('::')) return;
      if (ctrl.text.isNotEmpty || !isDraft) {
        _formData[key] = ctrl.text.trim();
      }
    });

    // Save ticked predefined subcategories (and preserve legacy customized_listings if present)
    _formData['selected_subcategories'] = _selectedSubcategories.toList();
    if (_customizedListings.isNotEmpty) {
      _formData['customized_listings'] = _customizedListings;
    } else {
      _formData.remove('customized_listings');
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      final serviceId = widget.service['id']?.toString() ?? '';

      // Build document attachments
      final docs = List<Map<String, dynamic>>.from(_uploadedDocuments);
      _formData.forEach((key, val) {
        if (val is String && val.startsWith('vault/')) {
          if (!docs.any((d) => d['doc_type'] == key)) {
            docs.add({
              'doc_type': key,
              'url': val,
              'vault_path': val,
              'filename': '${key}_document.pdf',
            });
          }
        }
      });

      // Preserve existing customized_listings only for legacy drafts
      _customizedListings
          .removeWhere((k, _) => !_selectedSubcategories.contains(k));
      _formData['selected_subcategories'] = _selectedSubcategories.toList();
      if (_customizedListings.isNotEmpty) {
        _formData['customized_listings'] = _customizedListings;
      } else {
        _formData.remove('customized_listings');
      }

      final payload = <String, dynamic>{
        'service_id': serviceId,
        'business_name': widget.service['name'] ?? '',
        'form_version': _formVersion,
        'status': isDraft ? 'draft' : 'pending',
        'submitted_data': _formData,
        'documents': docs,
      };

      await _api.applyService(payload);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isDraft
                ? 'Service qualification draft saved successfully!'
                : 'Service qualification application submitted!'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
        widget.onSubmitted();
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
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
        title: Text('Apply: $serviceName',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        actions: [
          TextButton.icon(
            onPressed:
                _isSubmitting ? null : () => _saveApplication(isDraft: true),
            icon: const Icon(Icons.save_outlined,
                color: AppTheme.primaryGreen, size: 18),
            label: const Text('Save Draft',
                style: TextStyle(
                    color: AppTheme.primaryGreen, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.primaryGreen))
          : ResponsiveContainer(
              maxWidth: 880,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: SingleChildScrollView(
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header Card
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryGreenLight,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.handyman_outlined,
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
                                        fontSize: 17,
                                        color: AppTheme.textPrimary),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Published Version v$_formVersion • $_formDescription',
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
                      const SizedBox(height: 16),

                      // 2-Step Trade Access Progress Header
                      _buildStepIndicator(serviceName),
                      const SizedBox(height: 16),

                      // Error Banner
                      if (_error != null)
                        Container(
                          margin: const EdgeInsets.only(bottom: 20),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppTheme.white,
                            borderRadius: BorderRadius.circular(8),
                            border:
                                Border.all(color: AppTheme.black, width: 1.5),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline,
                                  color: AppTheme.black, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(_error!,
                                    style: const TextStyle(
                                        color: AppTheme.black, fontSize: 13)),
                              ),
                            ],
                          ),
                        ),

                      // STEP 1: Qualification Form & Documents
                      Visibility(
                        visible: _currentStep == 0,
                        maintainState: true,
                        child: Material(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppTheme.borderSubtle),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Step 1: Service Verification & Documents',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                      color: AppTheme.textPrimary),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'Fields marked with an asterisk (*) are mandatory for approval review.',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textSecondary),
                                ),
                                const SizedBox(height: 20),
                                if (_fields.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 24),
                                    child: Center(
                                      child: Text(
                                          'No specific questions configured for this service.'),
                                    ),
                                  )
                                else
                                  ..._fields.map((f) => _buildDynamicField(
                                      f as Map<String, dynamic>)),
                              ],
                            ),
                          ),
                        ),
                      ),

                      // STEP 2: Admin-Defined Category & Subcategory Selection
                      Visibility(
                        visible: _currentStep == 1,
                        maintainState: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Material(
                              color: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: const BorderSide(color: AppTheme.black),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: AppTheme.white,
                                            border: Border.all(
                                                color: AppTheme.black),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: const Icon(
                                              Icons.account_tree_outlined,
                                              color: AppTheme.primaryGreenDark,
                                              size: 22),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              const Text(
                                                'Step 2: Select Categories & Subcategories',
                                                style: TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 15,
                                                    color:
                                                        AppTheme.textPrimary),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                'Choose the Admin-defined categories under $serviceName you want to offer. Actual product/service listings are created separately in My Offerings after approval.',
                                                style: const TextStyle(
                                                    fontSize: 12,
                                                    color:
                                                        AppTheme.textSecondary),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 16),
                                    const Divider(),
                                    const SizedBox(height: 12),
                                    if (_predefinedSubcategories.isEmpty)
                                      const Padding(
                                        padding:
                                            EdgeInsets.symmetric(vertical: 16),
                                        child: Text(
                                          'No subcategories are configured under this Main Service yet. You can submit your qualification directly.',
                                          style: TextStyle(
                                              fontSize: 13,
                                              color: AppTheme.textSecondary),
                                        ),
                                      )
                                    else
                                      _buildFlattenedPredefinedServicesList(),
                                  ],
                                ),
                              ),
                            ),
                            if (_selectedSubcategories.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              _buildSelectedSummaryCard(),
                            ],
                          ],
                        ),
                      ),

                      const SizedBox(height: 24),

                      // Step Footer Actions (Responsive)
                      _buildStepActions(),
                      const SizedBox(height: 48),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildStepIndicator(String serviceName) {
    Widget stepPill({
      required int stepIndex,
      required String number,
      required String title,
      required VoidCallback onTap,
    }) {
      final isActive = _currentStep == stepIndex;
      final isCompleted = _currentStep > stepIndex;
      return InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: isActive ? AppTheme.black : AppTheme.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: AppTheme.black,
              width: (isActive || isCompleted) ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: isActive ? AppTheme.white : AppTheme.black,
                child: isCompleted
                    ? Icon(Icons.check,
                        size: 14,
                        color: isActive ? AppTheme.black : AppTheme.white)
                    : Text(
                        number,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: isActive ? AppTheme.black : AppTheme.white,
                        ),
                      ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: isActive ? FontWeight.bold : FontWeight.w600,
                    fontSize: 13,
                    color: isActive ? AppTheme.white : AppTheme.black,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          stepPill(
            stepIndex: 0,
            number: '1',
            title: 'Step 1: Qualification & Docs',
            onTap: () => setState(() => _currentStep = 0),
          ),
          stepPill(
            stepIndex: 1,
            number: '2',
            title: 'Step 2: Categories (${_selectedSubcategories.length})',
            onTap: () {
              if (_currentStep == 0 && !_validateStep1()) return;
              setState(() => _currentStep = 1);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStepActions() {
    final draftButton = OutlinedButton(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        side: const BorderSide(color: AppTheme.primaryGreen),
      ),
      onPressed: _isSubmitting ? null : () => _saveApplication(isDraft: true),
      child: const Text(
        'Save Incomplete Draft',
        style: TextStyle(
            fontWeight: FontWeight.bold, color: AppTheme.primaryGreen),
      ),
    );

    final submitButton = ElevatedButton(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppTheme.primaryGreen,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      ),
      onPressed: _isSubmitting ? null : () => _saveApplication(isDraft: false),
      child: _isSubmitting
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                  color: Colors.white, strokeWidth: 2),
            )
          : const Text(
              'Submit Service Qualification',
              style:
                  TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            ),
    );

    if (_currentStep == 0) {
      final hasCategories = _predefinedSubcategories.isNotEmpty;
      final primaryBtn = hasCategories
          ? ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                padding:
                    const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
              ),
              icon: const Icon(Icons.arrow_forward,
                  size: 18, color: Colors.white),
              label: const Text(
                'Continue to Categories',
                style:
                    TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
              onPressed: _isSubmitting
                  ? null
                  : () {
                      if (_validateStep1()) {
                        setState(() => _currentStep = 1);
                      }
                    },
            )
          : submitButton;

      return SizedBox(
        width: double.infinity,
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            draftButton,
            primaryBtn,
          ],
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              side: const BorderSide(color: AppTheme.black),
            ),
            icon: const Icon(Icons.arrow_back, size: 18),
            label: const Text('Back to Step 1',
                style: TextStyle(fontWeight: FontWeight.bold)),
            onPressed:
                _isSubmitting ? null : () => setState(() => _currentStep = 0),
          ),
          draftButton,
          submitButton,
        ],
      ),
    );
  }

  Widget _buildDynamicField(Map<String, dynamic> field) {
    if (!_isFieldVisible(field)) {
      return const SizedBox.shrink();
    }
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
        final ctrl = _getController(id, _formData[id]?.toString() ?? '');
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
                onChanged: (val) {
                  setState(() {
                    _formData[id] = val.trim();
                    final parsed = int.tryParse(val.trim());
                    if (parsed != null && parsed > 0) {
                      final clamped = parsed.clamp(1, 50);
                      for (final other in _fields) {
                        if (other is Map &&
                            other['type'] == 'repeatable_group' &&
                            other['count_field_id']?.toString() == id) {
                          final gid = other['id']?.toString() ?? '';
                          final existing = _formData[gid] is List
                              ? (_formData[gid] as List)
                                  .whereType<Map>()
                                  .map((e) => Map<String, dynamic>.from(e))
                                  .toList()
                              : <Map<String, dynamic>>[];
                          while (existing.length < clamped) {
                            existing.add(<String, dynamic>{});
                          }
                          if (existing.length > clamped) {
                            existing.removeRange(clamped, existing.length);
                          }
                          _formData[gid] = existing;
                        }
                      }
                    }
                  });
                },
              ),
            ],
          ),
        );

      case 'number':
        final ctrl = _getController(id, _formData[id]?.toString() ?? '');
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
                  hintText: placeholder.isNotEmpty
                      ? placeholder
                      : 'Enter numeric value...',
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
                onChanged: (val) {
                  setState(() {
                    _formData[id] = val.trim();
                    final parsed = int.tryParse(val.trim());
                    if (parsed != null && parsed > 0) {
                      final clamped = parsed.clamp(1, 50);
                      for (final other in _fields) {
                        if (other is Map &&
                            other['type'] == 'repeatable_group' &&
                            other['count_field_id']?.toString() == id) {
                          final gid = other['id']?.toString() ?? '';
                          final existing = _formData[gid] is List
                              ? (_formData[gid] as List)
                                  .whereType<Map>()
                                  .map((e) => Map<String, dynamic>.from(e))
                                  .toList()
                              : <Map<String, dynamic>>[];
                          while (existing.length < clamped) {
                            existing.add(<String, dynamic>{});
                          }
                          if (existing.length > clamped) {
                            existing.removeRange(clamped, existing.length);
                          }
                          _formData[gid] = existing;
                        }
                      }
                    }
                  });
                },
              ),
            ],
          ),
        );

      case 'dropdown':
        final currentVal = _formData[id]?.toString();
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
                  if (val != null) setState(() => _formData[id] = val);
                },
              ),
            ],
          ),
        );

      case 'radio':
        final currentVal = _formData[id]?.toString() ??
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
                  border: Border.all(color: AppTheme.borderSubtle),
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
                        color: AppTheme.black,
                      ),
                      title: Text(opt, style: const TextStyle(fontSize: 14)),
                      onTap: () {
                        setState(() => _formData[id] = opt);
                      },
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        );

      case 'checkbox':
        if (options.isNotEmpty) {
          final selected = _formData[id] is List
              ? (_formData[id] as List).map((e) => e.toString()).toList()
              : <String>[];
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
                    border: Border.all(color: AppTheme.borderSubtle),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: options.map((opt) {
                      final isSel = selected.contains(opt);
                      return CheckboxListTile(
                        dense: true,
                        title: Text(opt, style: const TextStyle(fontSize: 14)),
                        value: isSel,
                        activeColor: AppTheme.primaryGreen,
                        onChanged: (val) {
                          setState(() {
                            final next = List<String>.from(selected);
                            if (val == true) {
                              if (!next.contains(opt)) next.add(opt);
                            } else {
                              next.remove(opt);
                            }
                            _formData[id] = next;
                          });
                        },
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          );
        }
        final isChecked = _formData[id] == true;
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: AppTheme.borderSubtle),
              borderRadius: BorderRadius.circular(6),
            ),
            child: CheckboxListTile(
              title: Text(displayLabel,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w500)),
              value: isChecked,
              activeColor: AppTheme.primaryGreen,
              onChanged: (val) {
                setState(() => _formData[id] = val == true);
              },
            ),
          ),
        );

      case 'date':
        final ctrl = _getController(id, _formData[id]?.toString() ?? '');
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
                    setState(() => _formData[id] = dateStr);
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
        final currentVal = _formData[id]?.toString();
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
                  if (val != null) setState(() => _formData[id] = val);
                },
              ),
            ],
          ),
        );

      case 'file_upload':
        final allowMultiple = field['allow_multiple'] == true;
        final rawAllowed = field['allowed_extensions'];
        final allowedExts = rawAllowed is List
            ? rawAllowed
                .map((e) => e.toString())
                .where((e) => e.trim().isNotEmpty)
                .toList()
            : null;
        if (allowMultiple) {
          final currentPaths = _formData[id] is List
              ? (_formData[id] as List).map((e) => e.toString()).toList()
              : <String>[];
          return _buildMultiFileUploadField(
            fieldId: id,
            label: displayLabel,
            placeholder: placeholder,
            allowedExts: allowedExts,
            currentPaths: currentPaths,
            onAdded: (docRecord) {
              final path = (docRecord['vault_path'] ?? docRecord['url'] ?? '')
                  .toString();
              if (path.isEmpty) return;
              setState(() {
                final next = List<String>.from(currentPaths)..add(path);
                _formData[id] = next;
                _uploadedDocuments.add({
                  ...docRecord,
                  'doc_type': '${id}_${next.length}',
                });
              });
            },
            onRemovedAt: (idx) {
              setState(() {
                final removedPath = currentPaths[idx];
                final next = List<String>.from(currentPaths)..removeAt(idx);
                _formData[id] = next;
                _uploadedDocuments.removeWhere((d) =>
                    d['vault_path'] == removedPath || d['url'] == removedPath);
              });
            },
          );
        }
        final attachedDoc = _uploadedDocuments.firstWhere(
          (doc) => doc['doc_type'] == id,
          orElse: () => {},
        );
        return DocumentUploadField(
          fieldId: id,
          label: label,
          isRequired: required,
          placeholder: placeholder,
          allowedExtensions: allowedExts,
          attachedDocument: attachedDoc,
          fallbackPath: _formData[id]?.toString(),
          apiClient: _api,
          documentPicker: widget.documentPicker,
          onUploaded: (docRecord) {
            setState(() {
              _formData[id] = docRecord['vault_path'] ?? docRecord['url'] ?? '';
              _uploadedDocuments.removeWhere((d) => d['doc_type'] == id);
              _uploadedDocuments.add(docRecord);
            });
          },
          onRemoved: () {
            setState(() {
              _uploadedDocuments.removeWhere((d) => d['doc_type'] == id);
              _formData.remove(id);
            });
          },
        );

      case 'repeatable_group':
        return _buildRepeatableGroupField(field);

      case 'text':
      default:
        final ctrl = _getController(id, _formData[id]?.toString() ?? '');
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
                onChanged: (val) {
                  setState(() {
                    _formData[id] = val.trim();
                    final parsed = int.tryParse(val.trim());
                    if (parsed != null && parsed > 0) {
                      final clamped = parsed.clamp(1, 50);
                      for (final other in _fields) {
                        if (other is Map &&
                            other['type'] == 'repeatable_group' &&
                            other['count_field_id']?.toString() == id) {
                          final gid = other['id']?.toString() ?? '';
                          final existing = _formData[gid] is List
                              ? (_formData[gid] as List)
                                  .whereType<Map>()
                                  .map((e) => Map<String, dynamic>.from(e))
                                  .toList()
                              : <Map<String, dynamic>>[];
                          while (existing.length < clamped) {
                            existing.add(<String, dynamic>{});
                          }
                          if (existing.length > clamped) {
                            existing.removeRange(clamped, existing.length);
                          }
                          _formData[gid] = existing;
                        }
                      }
                    }
                  });
                },
              ),
            ],
          ),
        );
    }
  }

  Widget _buildMultiFileUploadField({
    required String fieldId,
    required String label,
    required String placeholder,
    required List<String>? allowedExts,
    required List<String> currentPaths,
    required ValueChanged<Map<String, dynamic>> onAdded,
    required ValueChanged<int> onRemovedAt,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 13,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          if (currentPaths.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: currentPaths.asMap().entries.map((e) {
                final idx = e.key;
                final p = e.value;
                final name = p.split('/').last;
                return Chip(
                  avatar: const Icon(Icons.insert_drive_file_outlined,
                      size: 16, color: AppTheme.primaryGreen),
                  label: Text(
                    name.length > 26 ? '${name.substring(0, 23)}...' : name,
                    style: const TextStyle(fontSize: 12),
                  ),
                  deleteIcon: const Icon(Icons.close, size: 16),
                  onDeleted: () => onRemovedAt(idx),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
          ],
          DocumentUploadField(
            key: ValueKey('${fieldId}_uploader_${currentPaths.length}'),
            fieldId: '${fieldId}_${currentPaths.length + 1}',
            label: currentPaths.isEmpty
                ? 'Add File'
                : '+ Add Another File (${currentPaths.length} uploaded)',
            isRequired: false,
            placeholder: placeholder.isNotEmpty
                ? placeholder
                : 'Upload PDF, JPG, or PNG',
            allowedExtensions: allowedExts,
            attachedDocument: const {},
            fallbackPath: null,
            apiClient: _api,
            documentPicker: widget.documentPicker,
            onUploaded: onAdded,
            onRemoved: () {},
          ),
        ],
      ),
    );
  }

  Widget _buildRepeatableGroupField(Map<String, dynamic> field) {
    final id = field['id']?.toString() ?? '';
    final label = field['label']?.toString() ?? 'Items';
    final required = field['required'] == true;
    final countFieldId = field['count_field_id']?.toString().trim() ?? '';
    final addLabel = (field['add_button_label']?.toString().trim() ?? '');
    final buttonText = addLabel.isNotEmpty
        ? addLabel.replaceFirst(RegExp(r'^\+\s*'), '')
        : 'Add $label';
    final subFields = (field['sub_fields'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    List<Map<String, dynamic>> entries;
    if (_formData[id] is List) {
      entries = (_formData[id] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } else {
      entries = [<String, dynamic>{}];
      _formData[id] = entries;
    }
    if (entries.isEmpty && required) {
      entries.add(<String, dynamic>{});
      _formData[id] = entries;
    }

    void saveEntries(List<Map<String, dynamic>> next) {
      setState(() {
        _formData[id] = next;
        if (countFieldId.isNotEmpty) {
          _formData[countFieldId] = '${next.length}';
          _controllers[countFieldId]?.text = '${next.length}';
        }
      });
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  required ? '$label *' : label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              Text(
                '${entries.length} added',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...entries.asMap().entries.map((item) {
            final idx = item.key;
            final entry = item.value;
            return Container(
              key: ValueKey('${id}_card_$idx'),
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$label #${idx + 1}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      if (entries.length > 1 || !required)
                        IconButton(
                          tooltip: 'Remove',
                          icon: const Icon(Icons.delete_outline,
                              size: 18, color: AppTheme.errorRed),
                          onPressed: () {
                            final next =
                                List<Map<String, dynamic>>.from(entries)
                                  ..removeAt(idx);
                            saveEntries(next);
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ...subFields.map((sf) {
                    final sfId = sf['id']?.toString() ?? '';
                    final sfType = sf['type']?.toString() ?? 'text';
                    final sfLabel = sf['label']?.toString() ?? sfId;
                    final sfReq = sf['required'] == true;
                    final sfDisplay = sfReq ? '$sfLabel *' : sfLabel;
                    final sfOpts = (sf['options'] is List)
                        ? (sf['options'] as List)
                            .map((e) => e.toString())
                            .toList()
                        : <String>[];
                    final compositeKey = '$id::$idx::$sfId';

                    void setSubVal(dynamic val) {
                      entry[sfId] = val;
                      entries[idx] = entry;
                      _formData[id] = entries;
                    }

                    if (sfType == 'dropdown' && sfOpts.isNotEmpty) {
                      final cur = entry[sfId]?.toString();
                      final sel = (cur != null && sfOpts.contains(cur))
                          ? cur
                          : sfOpts.first;
                      entry[sfId] = sel;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: DropdownButtonFormField<String>(
                          initialValue: sel,
                          decoration: InputDecoration(
                            labelText: sfDisplay,
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: sfOpts
                              .map((o) =>
                                  DropdownMenuItem(value: o, child: Text(o)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => setSubVal(v));
                          },
                        ),
                      );
                    }

                    if (sfType == 'date') {
                      final ctrl = _getController(
                          compositeKey, entry[sfId]?.toString() ?? '');
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextFormField(
                          controller: ctrl,
                          readOnly: true,
                          decoration: InputDecoration(
                            labelText: sfDisplay,
                            hintText: 'YYYY-MM-DD',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: const Icon(
                                Icons.calendar_month_outlined,
                                size: 18),
                          ),
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: DateTime.now(),
                              firstDate: DateTime(1950),
                              lastDate: DateTime(2050),
                            );
                            if (picked != null) {
                              final ds =
                                  '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
                              ctrl.text = ds;
                              setState(() => setSubVal(ds));
                            }
                          },
                        ),
                      );
                    }

                    if (sfType == 'file_upload') {
                      final docTypeKey = '${id}_${idx + 1}_$sfId';
                      if (sf['allow_multiple'] == true) {
                        final curList = entry[sfId] is List
                            ? (entry[sfId] as List)
                                .map((e) => e.toString())
                                .toList()
                            : <String>[];
                        return _buildMultiFileUploadField(
                          fieldId: docTypeKey,
                          label: sfDisplay,
                          placeholder: sf['placeholder']?.toString() ?? '',
                          allowedExts: null,
                          currentPaths: curList,
                          onAdded: (docRecord) {
                            final path = (docRecord['vault_path'] ??
                                    docRecord['url'] ??
                                    '')
                                .toString();
                            if (path.isEmpty) return;
                            setState(() {
                              final next = List<String>.from(curList)
                                ..add(path);
                              setSubVal(next);
                              _uploadedDocuments.add({
                                ...docRecord,
                                'doc_type': '${docTypeKey}_${next.length}',
                                'filename':
                                    '$label #${idx + 1} - $sfLabel (${next.length})',
                              });
                            });
                          },
                          onRemovedAt: (rIdx) {
                            setState(() {
                              final removed = curList[rIdx];
                              final next = List<String>.from(curList)
                                ..removeAt(rIdx);
                              setSubVal(next);
                              _uploadedDocuments.removeWhere((d) =>
                                  d['vault_path'] == removed ||
                                  d['url'] == removed);
                            });
                          },
                        );
                      }
                      final attachedDoc = _uploadedDocuments.firstWhere(
                        (d) => d['doc_type'] == docTypeKey,
                        orElse: () => {},
                      );
                      return DocumentUploadField(
                        fieldId: docTypeKey,
                        label: sfLabel,
                        isRequired: sfReq,
                        placeholder: sf['placeholder']?.toString() ?? '',
                        attachedDocument: attachedDoc,
                        fallbackPath: entry[sfId]?.toString(),
                        apiClient: _api,
                        documentPicker: widget.documentPicker,
                        onUploaded: (docRecord) {
                          setState(() {
                            final p = (docRecord['vault_path'] ??
                                    docRecord['url'] ??
                                    '')
                                .toString();
                            setSubVal(p);
                            _uploadedDocuments.removeWhere(
                                (d) => d['doc_type'] == docTypeKey);
                            _uploadedDocuments.add({
                              ...docRecord,
                              'doc_type': docTypeKey,
                            });
                          });
                        },
                        onRemoved: () {
                          setState(() {
                            _uploadedDocuments.removeWhere(
                                (d) => d['doc_type'] == docTypeKey);
                            entry.remove(sfId);
                            entries[idx] = entry;
                            _formData[id] = entries;
                          });
                        },
                      );
                    }

                    final ctrl = _getController(
                        compositeKey, entry[sfId]?.toString() ?? '');
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextFormField(
                        controller: ctrl,
                        keyboardType: sfType == 'number'
                            ? TextInputType.number
                            : TextInputType.text,
                        decoration: InputDecoration(
                          labelText: sfDisplay,
                          hintText: sf['placeholder']?.toString() ?? '',
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        validator: (v) {
                          if (sfReq && (v == null || v.trim().isEmpty)) {
                            return '$sfLabel is required';
                          }
                          return null;
                        },
                        onChanged: (v) => setSubVal(v.trim()),
                      ),
                    );
                  }),
                ],
              ),
            );
          }),
          OutlinedButton.icon(
            onPressed: () {
              final next = List<Map<String, dynamic>>.from(entries)
                ..add(<String, dynamic>{});
              saveEntries(next);
            },
            icon: const Icon(Icons.add, size: 18),
            label: Text(buttonText),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.textPrimary,
              side: const BorderSide(color: AppTheme.textPrimary),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // SECTION 2 HELPERS: CATALOGUE TREE, SUMMARY & CUSTOMIZATION MODAL
  // ===========================================================================

  // ignore: unused_element
  Widget _buildCatalogueNode(Map<String, dynamic> item, int depth) {
    final itemId = item['id']?.toString() ?? '';
    final itemName = item['name']?.toString() ?? '';
    final rawType = item['category_type']?.toString() ?? '';
    final children =
        (item['children'] is List) ? (item['children'] as List) : [];
    final isGroup = rawType == 'container' ||
        rawType == 'category_only' ||
        children.isNotEmpty;
    final isExpanded = _expandedCatalogueNodes.contains(itemId);

    if (isGroup && children.isNotEmpty) {
      return Container(
        margin: EdgeInsets.only(left: depth * 12.0, bottom: 8),
        decoration: BoxDecoration(
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.borderSubtle),
        ),
        child: Column(
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                setState(() {
                  if (isExpanded) {
                    _expandedCatalogueNodes.remove(itemId);
                  } else {
                    _expandedCatalogueNodes.add(itemId);
                  }
                });
              },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    Icon(
                      isExpanded
                          ? Icons.folder_open_outlined
                          : Icons.folder_outlined,
                      size: 20,
                      color: AppTheme.primaryGreen,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        itemName,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: AppTheme.textPrimary),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppTheme.white,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: AppTheme.borderSubtle),
                      ),
                      child: Text(
                        '${children.length} items',
                        style: const TextStyle(
                            fontSize: 10,
                            color: AppTheme.black,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      isExpanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      size: 18,
                      color: AppTheme.black,
                    ),
                  ],
                ),
              ),
            ),
            if (isExpanded) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: children
                      .map((c) => _buildCatalogueNode(
                          c as Map<String, dynamic>, depth + 1))
                      .toList(),
                ),
              ),
            ],
          ],
        ),
      );
    }

    // Leaf product or selectable service node
    String normType = rawType;
    if (rawType == 'container') normType = 'category_only';
    if (rawType == 'product_category') normType = 'direct_order';
    if (rawType == 'custom_quote') normType = 'direct_enquiry';
    if (rawType == 'bookable_service') normType = 'appointment_booking';
    if (rawType == 'hybrid') normType = 'product_installation';

    final rules =
        item['booking_rules'] is Map ? (item['booking_rules'] as Map) : {};
    final moq = rules['min_order_quantity'];
    final unit = rules['pricing_unit'] ?? 'unit';
    final slot = rules['slot_duration_minutes'];
    final regP = rules['regular_price'] ?? rules['price'];
    final finP = rules['final_price'];

    String badgeText = 'DIRECT ORDER';
    const Color badgeBg = AppTheme.white;
    const Color badgeFg = AppTheme.black;

    if (normType == 'appointment_booking') {
      badgeText = slot != null ? 'SERVICE (${slot}m slot)' : 'SERVICE';
    } else if (normType == 'direct_enquiry') {
      badgeText = 'ENQUIRY SERVICE';
    } else if (normType == 'product_installation') {
      badgeText = 'PRODUCT + SERVICE';
    }

    final isChecked = _selectedSubcategories.contains(itemId);
    final hasCustom = _customizedListings.containsKey(itemId);
    final custom = _customizedListings[itemId] ?? {};

    return Container(
      margin: EdgeInsets.only(left: depth * 12.0, bottom: 8),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: AppTheme.black,
          width: isChecked ? 2.0 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            value: isChecked,
            activeColor: AppTheme.primaryGreen,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    itemName,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                      color: badgeBg, borderRadius: BorderRadius.circular(4)),
                  child: Text(badgeText,
                      style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: badgeFg)),
                ),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (item['description'] != null &&
                    item['description'].toString().isNotEmpty)
                  Text(item['description'].toString(),
                      style: const TextStyle(fontSize: 11)),
                const SizedBox(height: 2),
                Text(
                  'Admin Reference: ₹${finP ?? regP ?? '0'}/$unit${moq != null ? " • Suggested MOQ: $moq" : ""}',
                  style: const TextStyle(fontSize: 11, color: AppTheme.black),
                ),
              ],
            ),
            onChanged: (val) {
              setState(() {
                if (val == true) {
                  _selectedSubcategories.add(itemId);
                } else {
                  _selectedSubcategories.remove(itemId);
                }
              });
            },
          ),
          if (isChecked) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hasCustom) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle,
                              color: AppTheme.primaryGreen, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'My Price: ₹${custom['final_price'] ?? custom['regular_price']}/${custom['pricing_unit'] ?? unit} (Reg: ₹${custom['regular_price'] ?? '0'}${custom['discount_value'] != null && (double.tryParse(custom['discount_value'].toString()) ?? 0) > 0 ? " -${custom['discount_value']}%" : ""})',
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.primaryGreenDark),
                                ),
                                Text(
                                  'MOQ: ${custom['min_order_quantity'] ?? 1} • Stock: ${custom['available_stock'] ?? 'Unlimited'} • Delivery: ${custom['delivery_info'] ?? 'Standard'}',
                                  style: const TextStyle(
                                      fontSize: 10,
                                      color: AppTheme.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(
                                  color: AppTheme.primaryGreen),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            icon: const Icon(Icons.edit,
                                size: 12, color: AppTheme.primaryGreen),
                            label: const Text('Edit Terms',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: AppTheme.primaryGreen)),
                            onPressed: () => _showCustomizeListingModal(item),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryGreen,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon:
                          const Icon(Icons.tune, size: 14, color: Colors.white),
                      label: const Text(
                        'Customize My Price & Details',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold),
                      ),
                      onPressed: () => _showCustomizeListingModal(item),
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

  Widget _buildFlattenedPredefinedServicesList() {
    final List<Map<String, dynamic>> flatOfferings = [];
    final rootName = widget.service['name']?.toString() ?? '';
    void traverse(dynamic item, String currentPath) {
      if (item is Map) {
        final map = Map<String, dynamic>.from(item);
        final itemName = map['name']?.toString() ?? '';
        final rawType = map['category_type']?.toString() ?? '';
        final children =
            (map['children'] is List) ? (map['children'] as List) : [];
        final isContainer =
            rawType == 'container' || rawType == 'category_only';
        if (!isContainer) {
          map['_category_path'] = currentPath;
          flatOfferings.add(map);
        }
        final nextPath =
            currentPath.isNotEmpty ? '$currentPath > $itemName' : itemName;
        for (final child in children) {
          traverse(child, nextPath);
        }
      }
    }

    for (final item in _predefinedSubcategories) {
      traverse(item, rootName);
    }

    if (_predefinedSubcategories.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.borderSubtle),
        ),
        child: const Center(
          child: Text(
            'No predefined services currently listed by DODO for this category.',
            style: TextStyle(fontSize: 13, color: AppTheme.black),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Responsive Toolbar: View Toggle (Normal vs Card) + Add My Own Service + Selected Count
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // View Mode Toggle (Normal Tree View vs Card View)
            Container(
              decoration: BoxDecoration(
                color: AppTheme.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              padding: const EdgeInsets.all(2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => setState(() => _isPredefinedCardView = false),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: !_isPredefinedCardView
                            ? AppTheme.black
                            : AppTheme.white,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.account_tree_outlined,
                            size: 14,
                            color: !_isPredefinedCardView
                                ? AppTheme.white
                                : AppTheme.black,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Normal View',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: !_isPredefinedCardView
                                  ? AppTheme.white
                                  : AppTheme.black,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => setState(() => _isPredefinedCardView = true),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: _isPredefinedCardView
                            ? AppTheme.black
                            : AppTheme.white,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.grid_view_outlined,
                            size: 14,
                            color: _isPredefinedCardView
                                ? AppTheme.white
                                : AppTheme.black,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Card View',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: _isPredefinedCardView
                                  ? AppTheme.white
                                  : AppTheme.black,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (!_isPredefinedCardView) ...[
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.unfold_more,
                        size: 15, color: AppTheme.primaryGreenDark),
                    label: const Text('Expand All',
                        style: TextStyle(
                            fontSize: 11, color: AppTheme.primaryGreenDark)),
                    onPressed: () {
                      setState(() {
                        void addAll(List<dynamic> list) {
                          for (final n in list) {
                            if (n is Map) {
                              final id = n['id']?.toString() ?? '';
                              if (id.isNotEmpty) {
                                _expandedCatalogueNodes.add(id);
                              }
                              if (n['children'] is List) {
                                addAll(n['children'] as List);
                              }
                            }
                          }
                        }

                        addAll(_predefinedSubcategories);
                      });
                    },
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.unfold_less,
                        size: 15, color: AppTheme.black),
                    label: const Text('Collapse All',
                        style: TextStyle(fontSize: 11, color: AppTheme.black)),
                    onPressed: () =>
                        setState(() => _expandedCatalogueNodes.clear()),
                  ),
                ],
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: _selectedSubcategories.isEmpty
                        ? AppTheme.white
                        : AppTheme.black,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppTheme.borderSubtle),
                  ),
                  child: Text(
                    '${_selectedSubcategories.length} / ${_countAllActualServices()} Services Selected',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: _selectedSubcategories.isEmpty
                          ? AppTheme.black
                          : AppTheme.white,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (!_isPredefinedCardView) ...[
          // NORMAL VIEW (Tree Structure like Admin Catalog)
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Column(
              children: _predefinedSubcategories
                  .map((sub) =>
                      _buildNormalTreeRow(sub as Map<String, dynamic>, 0))
                  .toList(),
            ),
          ),
        ] else ...[
          // CARD VIEW (Clean Offerings Grid/Cards)
          if (flatOfferings.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(
                child: Text(
                    'No selectable products or bookable services in this category yet.',
                    style: TextStyle(fontSize: 13, color: AppTheme.black)),
              ),
            )
          else
            ...flatOfferings.map((item) => _buildServiceCardItem(item)),
        ],
      ],
    );
  }

  Widget _buildNormalTreeRow(Map<String, dynamic> item, int depth) {
    final itemId = item['id']?.toString() ?? '';
    final itemName = item['name']?.toString() ?? '';
    final rawType = item['category_type']?.toString() ?? '';
    final children =
        (item['children'] is List) ? (item['children'] as List) : [];
    final isContainer = _isContainerNode(item);
    final isBookable = _isBookableNode(item);
    final isExpanded = _expandedCatalogueNodes.contains(itemId);
    final actualIds = _getDescendantActualServiceIds(item);
    final triState = _getNodeTriState(item);
    final isPartial = triState == null;

    final rules =
        item['booking_rules'] is Map ? (item['booking_rules'] as Map) : {};
    final unit = rules['pricing_unit'] ?? 'unit';
    final regP = rules['regular_price'] ?? rules['price'];
    final finP = rules['final_price'] ?? regP;
    final hasCustom = _customizedListings.containsKey(itemId);
    final custom = _customizedListings[itemId] ?? {};

    // Pill style matching Admin Panel
    String pillText = 'Product';
    const Color pillBg = AppTheme.white;
    const Color pillFg = AppTheme.black;
    IconData leadingIcon = Icons.inventory_2_outlined;

    if (isContainer) {
      pillText = depth == 0 ? 'Category' : 'Subcategory';
      leadingIcon =
          isExpanded ? Icons.folder_open_outlined : Icons.folder_outlined;
    } else if (isBookable) {
      pillText = 'Bookable';
      leadingIcon = Icons.handyman_outlined;
    } else if (rawType == 'custom_quote' || rawType == 'direct_enquiry') {
      pillText = 'Quote';
      leadingIcon = Icons.request_quote_outlined;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: isContainer
              ? () {
                  setState(() {
                    if (isExpanded) {
                      _expandedCatalogueNodes.remove(itemId);
                    } else {
                      _expandedCatalogueNodes.add(itemId);
                    }
                  });
                }
              : () => _toggleNodeSelection(item),
          child: Container(
            padding: EdgeInsets.fromLTRB(12.0 + (depth * 24.0), 10, 12, 10),
            decoration: const BoxDecoration(
              color: AppTheme.white,
              border: Border(bottom: BorderSide(color: AppTheme.black)),
            ),
            child: Row(
              children: [
                if (isContainer && children.isNotEmpty)
                  Icon(
                    isExpanded
                        ? Icons.keyboard_arrow_down
                        : Icons.keyboard_arrow_right,
                    size: 18,
                    color: AppTheme.black,
                  )
                else
                  const SizedBox(width: 18),
                const SizedBox(width: 6),
                Icon(leadingIcon, size: 18, color: AppTheme.black),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            itemName,
                            style: TextStyle(
                              fontWeight: isContainer
                                  ? FontWeight.w600
                                  : FontWeight.bold,
                              fontSize: 13,
                              color: AppTheme.black,
                            ),
                          ),
                          if (isContainer && actualIds.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: AppTheme.white,
                                borderRadius: BorderRadius.circular(10),
                                border:
                                    Border.all(color: AppTheme.borderSubtle),
                              ),
                              child: Text(
                                '${actualIds.where((id) => _selectedSubcategories.contains(id)).length}/${actualIds.length}',
                                style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.black),
                              ),
                            ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: pillBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppTheme.borderSubtle),
                            ),
                            child: Text('• $pillText',
                                style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: pillFg)),
                          ),
                          if (isPartial)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.white,
                                borderRadius: BorderRadius.circular(12),
                                border:
                                    Border.all(color: AppTheme.borderSubtle),
                              ),
                              child: const Text('Partially selected',
                                  style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.black)),
                            ),
                          if (!isContainer)
                            Text(
                              hasCustom &&
                                      (custom['final_price'] != null ||
                                          custom['regular_price'] != null)
                                  ? 'My Price: ₹${custom['final_price'] ?? custom['regular_price']}/${custom['pricing_unit'] ?? unit}'
                                  : '₹${finP ?? '0'}/$unit',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: hasCustom
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                color: AppTheme.black,
                              ),
                            ),
                        ],
                      ),
                      if (!isContainer &&
                          isBookable &&
                          _buildComponentChips(item).isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: _buildComponentChips(item),
                        ),
                      ],
                    ],
                  ),
                ),
                if (!isContainer || actualIds.isNotEmpty)
                  Checkbox(
                    tristate: isContainer,
                    value: triState,
                    activeColor: AppTheme.primaryGreen,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: (_) => _toggleNodeSelection(item),
                  ),
              ],
            ),
          ),
        ),
        if (isContainer && isExpanded && children.isNotEmpty)
          ...children.map(
              (c) => _buildNormalTreeRow(c as Map<String, dynamic>, depth + 1)),
      ],
    );
  }

  Widget _buildServiceCardItem(Map<String, dynamic> item) {
    final itemId = item['id']?.toString() ?? '';
    final itemName = item['name']?.toString() ?? '';
    final isChecked = _selectedSubcategories.contains(itemId);
    final rawType = item['category_type']?.toString() ?? '';
    final rules =
        item['booking_rules'] is Map ? (item['booking_rules'] as Map) : {};
    final moq = rules['min_order_quantity'];
    final unit = rules['pricing_unit'] ?? 'unit';
    final regP = rules['regular_price'] ?? rules['price'];
    final finP = rules['final_price'] ?? regP;
    final desc = item['description']?.toString() ?? '';
    final imgUrl = item['image_url'] ??
        item['banner_url'] ??
        item['icon_url'] ??
        rules['image_url'];

    String badgeText = 'PRODUCT';
    const Color badgeBg = AppTheme.white;
    const Color badgeFg = AppTheme.black;
    if (rawType == 'bookable_service' || rawType == 'appointment_booking') {
      badgeText = 'BOOKABLE SERVICE';
    } else if (rawType == 'custom_quote') {
      badgeText = 'CUSTOM QUOTE';
    }

    final compChips = _buildComponentChips(item);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppTheme.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: AppTheme.black,
          width: isChecked ? 2.0 : 1.0,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: AppTheme.white,
                      border: Border.all(color: AppTheme.borderSubtle),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: imgUrl != null && imgUrl.toString().trim().isNotEmpty
                        ? Image.network(
                            imgUrl.toString().trim(),
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Icon(
                                Icons.inventory_2_outlined,
                                color: AppTheme.black),
                          )
                        : const Icon(Icons.inventory_2_outlined,
                            color: AppTheme.black, size: 24),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if ((item['_category_path']?.toString() ?? '')
                          .isNotEmpty) ...[
                        Text(
                          item['_category_path'].toString(),
                          style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.black),
                        ),
                        const SizedBox(height: 2),
                      ],
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            itemName,
                            style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: AppTheme.black),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: badgeBg,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: AppTheme.borderSubtle),
                            ),
                            child: Text('• $badgeText',
                                style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: badgeFg)),
                          ),
                        ],
                      ),
                      if (desc.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          desc,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 11, color: AppTheme.black),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        'Admin Reference: ₹${finP ?? '0'}/$unit${moq != null ? " • Suggested MOQ: $moq" : ""}',
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.black),
                      ),
                    ],
                  ),
                ),
                Checkbox(
                  value: isChecked,
                  activeColor: AppTheme.primaryGreen,
                  onChanged: (_) => _toggleNodeSelection(item),
                ),
              ],
            ),
            if (_isBookableNode(item) && compChips.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: compChips,
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildComponentChips(Map<String, dynamic> item) {
    final rules =
        item['booking_rules'] is Map ? (item['booking_rules'] as Map) : {};
    final specificComps = (rules['service_components'] is List)
        ? (rules['service_components'] as List)
        : [];
    final List<dynamic> compsToDisplay =
        specificComps.isNotEmpty ? specificComps : _mainServiceComponents;

    if (compsToDisplay.isEmpty) return [];

    return compsToDisplay.map((c) {
      String name = 'Component';
      String mode = 'Mandatory';
      if (c is Map) {
        if (c['component'] is Map) {
          name = c['component']['display_name']?.toString() ??
              c['component']['name']?.toString() ??
              'Component';
        } else {
          name = c['display_name']?.toString() ??
              c['name']?.toString() ??
              'Component';
        }
        mode = c['fulfillment_mode']?.toString() ??
            c['mode']?.toString() ??
            'Mandatory';
      }

      final isMandatory = mode.toLowerCase().contains('mandatory');
      final isIncluded = mode.toLowerCase().contains('included');

      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: AppTheme.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: AppTheme.black,
            width: isMandatory ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isMandatory
                  ? Icons.verified
                  : (isIncluded
                      ? Icons.check_circle
                      : Icons.add_circle_outline),
              size: 11,
              color: AppTheme.black,
            ),
            const SizedBox(width: 4),
            Text(
              '$name (${mode[0].toUpperCase()}${mode.substring(1)})',
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: AppTheme.black,
              ),
            ),
          ],
        ),
      );
    }).toList();
  }

  Widget _buildSelectedSummaryCard() {
    final totalActual = _countAllActualServices();
    final selectedActual = _selectedSubcategories.length;

    Widget buildSummaryNode(Map<String, dynamic> node, int depth) {
      final isContainer = _isContainerNode(node);
      final triState = _getNodeTriState(node);
      final name = node['name']?.toString() ?? 'Service';
      final id = node['id']?.toString() ?? '';
      final children =
          (node['children'] is List) ? (node['children'] as List) : [];

      if (isContainer && triState == false) {
        // Show unselected container briefly as unchecked so selected vs unselected is clear
        return Padding(
          padding: EdgeInsets.only(left: depth * 16.0, top: 3, bottom: 3),
          child: Row(
            children: [
              const Icon(Icons.close, size: 14, color: AppTheme.black),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '$name (Not selected)',
                  style: const TextStyle(fontSize: 12, color: AppTheme.black),
                ),
              ),
            ],
          ),
        );
      }

      if (isContainer) {
        final isPartial = triState == null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(left: depth * 16.0, top: 4, bottom: 4),
              child: Row(
                children: [
                  Icon(
                    isPartial ? Icons.indeterminate_check_box : Icons.check_box,
                    size: 16,
                    color: AppTheme.black,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      isPartial ? '$name (Partially selected)' : name,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                        color: AppTheme.black,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ...children.whereType<Map>().map((c) =>
                buildSummaryNode(Map<String, dynamic>.from(c), depth + 1)),
          ],
        );
      }

      // Actual Service node
      final isSelected = _selectedSubcategories.contains(id);
      final custom = _customizedListings[id];
      return Padding(
        padding: EdgeInsets.only(left: depth * 16.0, top: 3, bottom: 3),
        child: Row(
          children: [
            Icon(
              isSelected ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 14,
              color: AppTheme.black,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                name,
                style: TextStyle(
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                  fontSize: 12.5,
                  color: AppTheme.black,
                ),
              ),
            ),
            if (isSelected &&
                custom != null &&
                (custom['final_price'] != null ||
                    custom['regular_price'] != null)) ...[
              Text(
                '₹${custom['final_price'] ?? custom['regular_price']}/${custom['pricing_unit'] ?? 'unit'}',
                style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 11.5,
                    color: AppTheme.primaryGreenDark),
              ),
              const SizedBox(width: 6),
            ],
            if (isSelected) ...[
              IconButton(
                icon: const Icon(Icons.close, size: 15, color: AppTheme.black),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                tooltip: 'Unselect',
                onPressed: () {
                  setState(() {
                    _selectedSubcategories.remove(id);
                    _customizedListings.remove(id);
                  });
                },
              ),
            ],
          ],
        ),
      );
    }

    return Material(
      color: AppTheme.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppTheme.black, width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.account_tree_outlined,
                    color: AppTheme.primaryGreenDark, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Selected Catalogue Hierarchy ($selectedActual / $totalActual Actual Services)',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: AppTheme.primaryGreenDark),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ..._predefinedSubcategories
                .whereType<Map>()
                .map((n) => buildSummaryNode(Map<String, dynamic>.from(n), 0)),
          ],
        ),
      ),
    );
  }

  Future<void> _showCustomizeListingModal(Map<String, dynamic> item) async {
    final itemId = item['id']?.toString() ?? '';
    final itemName = item['name']?.toString() ?? 'Product / Service';
    final rules =
        item['booking_rules'] is Map ? (item['booking_rules'] as Map) : {};
    final existingCustom = _customizedListings[itemId] ?? {};

    final regularPriceCtrl = TextEditingController(
      text: (existingCustom['regular_price'] ??
              rules['regular_price'] ??
              rules['price'] ??
              '')
          .toString(),
    );
    String discountType = (existingCustom['discount_type'] ??
            rules['discount_type'] ??
            'percentage')
        .toString();
    final discountValCtrl = TextEditingController(
      text: (existingCustom['discount_value'] ?? rules['discount_value'] ?? '')
          .toString(),
    );
    final finalPriceCtrl = TextEditingController(
      text: (existingCustom['final_price'] ?? rules['final_price'] ?? '')
          .toString(),
    );
    String pricingUnit =
        (existingCustom['pricing_unit'] ?? rules['pricing_unit'] ?? 'piece')
            .toString();
    final moqCtrl = TextEditingController(
      text: (existingCustom['min_order_quantity'] ??
              rules['min_order_quantity'] ??
              1)
          .toString(),
    );
    final maxOrderQtyCtrl = TextEditingController(
      text: (existingCustom['max_order_quantity'] ??
              rules['max_order_quantity'] ??
              '')
          .toString(),
    );
    final availableStockCtrl = TextEditingController(
      text: (existingCustom['available_stock'] ?? '').toString(),
    );
    final deliveryInfoCtrl = TextEditingController(
      text: (existingCustom['delivery_info'] ??
              'Vendor delivery / shipping available')
          .toString(),
    );
    final customDescCtrl = TextEditingController(
      text: (existingCustom['vendor_description'] ?? '').toString(),
    );
    final imageUrlCtrl = TextEditingController(
      text: (existingCustom['image_url'] ?? '').toString(),
    );

    final bool isBookable = _isBookableNode(item);
    List<Map<String, dynamic>> adminMappedComps = [];
    if (isBookable) {
      try {
        final compRes = await _api.listPermittedComponentsForService(itemId);
        if (compRes is Map && compRes['items'] is List) {
          adminMappedComps = List<Map<String, dynamic>>.from(compRes['items']);
        }
      } catch (_) {}
      if (adminMappedComps.isEmpty && _mainServiceComponents.isNotEmpty) {
        adminMappedComps =
            List<Map<String, dynamic>>.from(_mainServiceComponents);
      }
    }

    // Track vendor component configs within Admin permissions
    final existingCompList = (existingCustom['service_components'] is List)
        ? List<Map<String, dynamic>>.from(
            (existingCustom['service_components'] as List).whereType<Map>())
        : <Map<String, dynamic>>[];
    final Map<String, String> vendorCompModes = {};
    final Map<String, TextEditingController> vendorCompPrices = {};

    for (final m in adminMappedComps) {
      final comp = m['component'] is Map ? (m['component'] as Map) : m;
      final compId = (m['component_id'] ?? comp['id'] ?? '').toString();
      if (compId.isEmpty) continue;

      final isMandatory = m['is_mandatory'] == true;
      final allowInclusion = m['allow_vendor_inclusion'] != false;
      final allowOptional = m['allow_vendor_optional'] != false;
      final allowCustomer = m['allow_customer_arranged'] != false;
      final allowExclusion = m['allow_exclusion'] != false && !isMandatory;

      String defaultMode = 'optional_addon';
      if (isMandatory && !allowOptional && !allowInclusion) {
        defaultMode = 'included_in_base';
      } else if (allowOptional) {
        defaultMode = 'optional_addon';
      } else if (allowInclusion) {
        defaultMode = 'included_in_base';
      } else if (allowCustomer) {
        defaultMode = 'customer_arranged';
      } else if (allowExclusion) {
        defaultMode = 'not_offered';
      }

      final prev = existingCompList.firstWhere(
        (e) => (e['component_id'] ?? '').toString() == compId,
        orElse: () => <String, dynamic>{},
      );
      vendorCompModes[compId] =
          prev['offering_mode']?.toString() ?? defaultMode;
      final adminFixed = m['price_control']?.toString() == 'ADMIN_FIXED'
          ? (m['admin_fixed_price'] ?? 0)
          : 0;
      vendorCompPrices[compId] = TextEditingController(
        text: (prev['unit_price'] ?? adminFixed).toString(),
      );
    }

    if (!mounted) return;

    void updateFinalPrice(void Function(void Function()) setModalState) {
      final reg = double.tryParse(regularPriceCtrl.text.trim()) ?? 0.0;
      final disc = double.tryParse(discountValCtrl.text.trim()) ?? 0.0;
      if (reg <= 0) {
        finalPriceCtrl.text = '';
        return;
      }
      double finalP = reg;
      if (discountType == 'percentage') {
        finalP = reg - (reg * disc / 100.0);
      } else {
        finalP = reg - disc;
      }
      if (finalP < 0) finalP = 0;
      setModalState(() {
        finalPriceCtrl.text = finalP.toStringAsFixed(2);
      });
    }

    if (finalPriceCtrl.text.isEmpty && regularPriceCtrl.text.isNotEmpty) {
      final reg = double.tryParse(regularPriceCtrl.text.trim()) ?? 0.0;
      final disc = double.tryParse(discountValCtrl.text.trim()) ?? 0.0;
      double finalP = reg;
      if (discountType == 'percentage') {
        finalP = reg - (reg * disc / 100.0);
      } else {
        finalP = reg - disc;
      }
      if (finalP > 0) finalPriceCtrl.text = finalP.toStringAsFixed(2);
    }

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Row(
            children: [
              const Icon(Icons.price_change_outlined,
                  color: AppTheme.primaryGreen),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Customize Terms for "$itemName"',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.borderSubtle),
                    ),
                    child: const Text(
                      'Your customized prices, discounts, MOQ, and terms apply exclusively to your vendor listings. Base Admin catalogue prices remain unchanged.',
                      style: TextStyle(
                          fontSize: 12, color: AppTheme.primaryGreenDark),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: pricingUnit,
                          decoration: const InputDecoration(
                              labelText: 'Pricing Unit *',
                              border: OutlineInputBorder()),
                          items: const [
                            DropdownMenuItem(
                                value: 'piece',
                                child: Text('piece (Per item)')),
                            DropdownMenuItem(
                                value: 'ton', child: Text('ton (Metric ton)')),
                            DropdownMenuItem(
                                value: 'bag', child: Text('bag (50kg bag)')),
                            DropdownMenuItem(
                                value: 'kg', child: Text('kg (Kilograms)')),
                            DropdownMenuItem(
                                value: 'box', child: Text('box (Box)')),
                            DropdownMenuItem(
                                value: 'truck_load',
                                child: Text('load (Full truck)')),
                            DropdownMenuItem(
                                value: 'sq_ft',
                                child: Text('sq_ft (Square feet)')),
                            DropdownMenuItem(
                                value: 'hour', child: Text('hour (Per hour)')),
                            DropdownMenuItem(
                                value: 'trip', child: Text('trip (Per trip)')),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setModalState(() => pricingUnit = val);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: moqCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                              labelText: 'Min Order Qty (MOQ) *',
                              border: OutlineInputBorder()),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: regularPriceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                              labelText: 'Regular Price (₹) *',
                              border: OutlineInputBorder()),
                          onChanged: (_) => updateFinalPrice(setModalState),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: discountType,
                          decoration: const InputDecoration(
                              labelText: 'Discount Type',
                              border: OutlineInputBorder()),
                          items: const [
                            DropdownMenuItem(
                                value: 'percentage',
                                child: Text('Percentage (%)')),
                            DropdownMenuItem(
                                value: 'fixed_amount',
                                child: Text('Fixed Amount (₹)')),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setModalState(() => discountType = val);
                              updateFinalPrice(setModalState);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: discountValCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                            labelText:
                                'Discount Value (${discountType == 'percentage' ? '%' : '₹'})',
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: (_) => updateFinalPrice(setModalState),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: finalPriceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Final Selling Price (₹) *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: availableStockCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Available Stock',
                            hintText: 'Leave empty for unlimited',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: maxOrderQtyCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Max Order Qty',
                            hintText: 'Optional limit',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: deliveryInfoCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Delivery / Freight Terms',
                      hintText:
                          'e.g. Free delivery within 10km, ₹20/km thereafter',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: customDescCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Vendor Product Notes / Specs (Optional)',
                      hintText:
                          'Specific grade, brand, warranty or delivery notes',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: imageUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Listing Image URL (Optional)',
                      hintText: 'https://...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (isBookable && adminMappedComps.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Divider(),
                    const SizedBox(height: 8),
                    const Text(
                      'Admin-Mapped Service Components (Bookable Service)',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: AppTheme.primaryGreenDark),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Configure your offering within the permissions and pricing policies set by Admin.',
                      style: TextStyle(
                          fontSize: 11, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 10),
                    ...adminMappedComps.map((m) {
                      final comp =
                          m['component'] is Map ? (m['component'] as Map) : m;
                      final compId =
                          (m['component_id'] ?? comp['id'] ?? '').toString();
                      final dName = comp['display_name']?.toString() ??
                          comp['name']?.toString() ??
                          'Component';
                      final isMandatory = m['is_mandatory'] == true;
                      final isAdminFixed =
                          m['price_control']?.toString() == 'ADMIN_FIXED';
                      final allowInclusion =
                          m['allow_vendor_inclusion'] != false;
                      final allowOptional = m['allow_vendor_optional'] != false;
                      final allowCustomer =
                          m['allow_customer_arranged'] != false;
                      final allowExclusion =
                          m['allow_exclusion'] != false && !isMandatory;

                      final allowedItems = <DropdownMenuItem<String>>[];
                      if (allowOptional) {
                        allowedItems.add(const DropdownMenuItem(
                            value: 'optional_addon',
                            child: Text('Optional Add-on (Extra Fee)')));
                      }
                      if (allowInclusion) {
                        allowedItems.add(const DropdownMenuItem(
                            value: 'included_in_base',
                            child: Text('Included in Base Price')));
                      }
                      if (allowCustomer) {
                        allowedItems.add(const DropdownMenuItem(
                            value: 'customer_arranged',
                            child: Text('Customer Arranged')));
                      }
                      if (allowExclusion) {
                        allowedItems.add(const DropdownMenuItem(
                            value: 'not_offered', child: Text('Not Offered')));
                      }
                      if (allowedItems.isEmpty) {
                        allowedItems.add(const DropdownMenuItem(
                            value: 'included_in_base',
                            child: Text('Mandatory / Included')));
                      }

                      final currentMode =
                          vendorCompModes[compId] ?? allowedItems.first.value!;
                      final validMode =
                          allowedItems.any((it) => it.value == currentMode)
                              ? currentMode
                              : allowedItems.first.value!;
                      final priceCtrl = vendorCompPrices[compId] ??
                          TextEditingController(text: '0');

                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(dName,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12.5)),
                                ),
                                if (isMandatory)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppTheme.black,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text('Mandatory',
                                        style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.bold,
                                            color: AppTheme.white)),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: DropdownButtonFormField<String>(
                                    initialValue: validMode,
                                    isDense: true,
                                    decoration: const InputDecoration(
                                      labelText: 'Offering Mode',
                                      contentPadding: EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 8),
                                      border: OutlineInputBorder(),
                                    ),
                                    items: allowedItems,
                                    onChanged: (v) {
                                      if (v != null) {
                                        setModalState(
                                            () => vendorCompModes[compId] = v);
                                      }
                                    },
                                  ),
                                ),
                                if (validMode == 'optional_addon') ...[
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: priceCtrl,
                                      readOnly: isAdminFixed,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                              decimal: true),
                                      decoration: InputDecoration(
                                        labelText: isAdminFixed
                                            ? 'Fixed (₹)'
                                            : 'Rate (₹)',
                                        isDense: true,
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 8),
                                        border: const OutlineInputBorder(),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryGreen),
              onPressed: () {
                final reg =
                    double.tryParse(regularPriceCtrl.text.trim()) ?? 0.0;
                final fin = double.tryParse(finalPriceCtrl.text.trim()) ?? reg;
                final moq = double.tryParse(moqCtrl.text.trim()) ?? 1.0;
                final stock = int.tryParse(availableStockCtrl.text.trim());
                final maxQty = double.tryParse(maxOrderQtyCtrl.text.trim());
                final discVal =
                    double.tryParse(discountValCtrl.text.trim()) ?? 0.0;

                final rawType = item['category_type']?.toString() ?? '';
                final lType = isBookable
                    ? 'appointment_booking'
                    : (rawType == 'direct_enquiry'
                        ? 'direct_enquiry'
                        : 'direct_order');

                final configuredComps = <Map<String, dynamic>>[];
                if (isBookable) {
                  for (final m in adminMappedComps) {
                    final comp =
                        m['component'] is Map ? (m['component'] as Map) : m;
                    final compId =
                        (m['component_id'] ?? comp['id'] ?? '').toString();
                    if (compId.isEmpty) continue;
                    final mode = vendorCompModes[compId] ?? 'optional_addon';
                    final rate = double.tryParse(
                            vendorCompPrices[compId]?.text.trim() ?? '0') ??
                        0.0;
                    configuredComps.add({
                      'component_id': compId,
                      'offering_mode': mode,
                      'unit_price': rate,
                      'is_enabled': mode != 'not_offered',
                    });
                  }
                }

                setState(() {
                  _selectedSubcategories.add(itemId);
                  _customizedListings[itemId] = {
                    'item_id': itemId,
                    'category_id': itemId,
                    'item_name': itemName,
                    'product_name': itemName,
                    'pricing_unit': pricingUnit,
                    'regular_price': reg,
                    'discount_type': discountType,
                    'discount_value': discVal,
                    'final_price': fin,
                    'min_order_quantity': moq,
                    'max_order_quantity': maxQty,
                    'available_stock': stock,
                    'is_bookable': isBookable,
                    'listing_type': lType,
                    'image_url': imageUrlCtrl.text.trim(),
                    'delivery_info': deliveryInfoCtrl.text.trim(),
                    'vendor_description': customDescCtrl.text.trim(),
                    if (isBookable) 'service_components': configuredComps,
                  };
                });
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Custom terms saved for "$itemName"')),
                );
              },
              child: const Text('Save & Add to My Listings',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }
}

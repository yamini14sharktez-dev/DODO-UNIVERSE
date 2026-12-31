import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/api_client.dart';
import '../core/document_launcher.dart';
import '../core/location_link_helper.dart';
import '../core/models.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/admin_badge.dart';
import '../widgets/empty_state_view.dart';

class VendorApplicationsScreen extends StatefulWidget {
  final AdminApiClient? apiClient;
  final bool Function(String url)? documentOpener;
  final bool Function(String url, String filename)? documentDownloader;
  final Duration signedUrlRefreshThreshold;

  const VendorApplicationsScreen({
    super.key,
    this.apiClient,
    this.documentOpener,
    this.documentDownloader,
    this.signedUrlRefreshThreshold = const Duration(seconds: 90),
  });

  @override
  State<VendorApplicationsScreen> createState() =>
      _VendorApplicationsScreenState();
}

class _VendorApplicationsScreenState extends State<VendorApplicationsScreen>
    with SingleTickerProviderStateMixin, AdminAutoRefreshMixin {
  late TabController _tabController;
  AdminApiClient get _client => widget.apiClient ?? AdminApiClient();

  @override
  Set<AdminSyncTopic> get syncTopics => const {
        AdminSyncTopic.vendorApplications,
      };

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadAll(silent: silent);

  // Tab 1: Global Registrations
  List<GlobalVendorRegistrationItem> _globalRegistrations = [];
  bool _isLoadingGlobal = true;
  String? _errorGlobal;
  String _filterGlobal = '';

  // Tab 2: Service Qualifications
  List<VendorApplicationItem> _serviceApplications = [];
  bool _isLoadingService = true;
  String? _errorService;
  String _filterService = '';

  // Tab 3: Category Suggestions
  List<VendorCategorySuggestionItem> _suggestions = [];
  bool _isLoadingSuggestions = true;
  String? _errorSuggestions;
  String _filterSuggestions = '';

  // Cached lookup maps for human-readable service application details
  final Map<String, String> _categoryNameCache = {};
  final Map<String, Map<String, String>> _formFieldLabelCache = {};
  bool _categoriesLoaded = false;

  void _indexCategoryTree(List<ServiceCategoryItem> items) {
    for (final item in items) {
      if (item.id.isNotEmpty && item.name.isNotEmpty) {
        _categoryNameCache[item.id] = item.name;
      }
      if (item.children.isNotEmpty) {
        _indexCategoryTree(item.children);
      }
    }
  }

  Future<void> _ensureApplicationMetadataLoaded(String? categoryId) async {
    final futures = <Future<void>>[];

    if (!_categoriesLoaded) {
      futures.add(() async {
        try {
          final cats = await _client.getCategories();
          _indexCategoryTree(cats);
          _categoriesLoaded = true;
        } catch (_) {
          // Graceful fallback: keep humanized values if categories fail to load.
        }
      }());
    }

    final catId = categoryId?.trim() ?? '';
    if (catId.isNotEmpty && !_formFieldLabelCache.containsKey(catId)) {
      futures.add(() async {
        try {
          final res = await _client.getFormDefinition(catId);
          final labels = <String, String>{};
          final rawSchema = res['schema'];
          if (rawSchema is Map && rawSchema['fields'] is List) {
            for (final rawField in rawSchema['fields'] as List) {
              if (rawField is Map) {
                final id = (rawField['id'] ?? '').toString().trim();
                final label = (rawField['label'] ?? '').toString().trim();
                if (id.isNotEmpty && label.isNotEmpty) {
                  labels[id] = label;
                }
              }
            }
          }
          _formFieldLabelCache[catId] = labels;
        } catch (_) {
          _formFieldLabelCache[catId] = const {};
        }
      }());
    }

    if (futures.isNotEmpty) {
      await Future.wait(futures);
    }
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll({bool silent = false}) async {
    await Future.wait([
      _loadGlobalRegistrations(silent: silent),
      _loadServiceApplications(silent: silent),
      _loadCategorySuggestions(silent: silent),
    ]);
  }

  Future<void> _loadGlobalRegistrations({bool silent = false}) async {
    if (!silent && _globalRegistrations.isEmpty) {
      setState(() {
        _isLoadingGlobal = true;
        _errorGlobal = null;
      });
    }
    try {
      final list =
          await _client.getGlobalVendorRegistrations(status: _filterGlobal);
      if (mounted) {
        setState(() {
          _globalRegistrations = list;
          _errorGlobal = null;
          _isLoadingGlobal = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_globalRegistrations.isEmpty) {
            _errorGlobal = e.toString().replaceAll('Exception: ', '');
          }
          _isLoadingGlobal = false;
        });
      }
    }
  }

  Future<void> _loadServiceApplications({bool silent = false}) async {
    if (!silent && _serviceApplications.isEmpty) {
      setState(() {
        _isLoadingService = true;
        _errorService = null;
      });
    }
    try {
      final list = await _client.getVendorApplications(status: _filterService);
      if (mounted) {
        setState(() {
          _serviceApplications = list;
          _errorService = null;
          _isLoadingService = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_serviceApplications.isEmpty) {
            _errorService = e.toString().replaceAll('Exception: ', '');
          }
          _isLoadingService = false;
        });
      }
    }
  }

  Future<void> _loadCategorySuggestions({bool silent = false}) async {
    if (!silent && _suggestions.isEmpty) {
      setState(() {
        _isLoadingSuggestions = true;
        _errorSuggestions = null;
      });
    }
    try {
      final list =
          await _client.getCategorySuggestions(status: _filterSuggestions);
      if (mounted) {
        setState(() {
          _suggestions = list;
          _errorSuggestions = null;
          _isLoadingSuggestions = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_suggestions.isEmpty) {
            _errorSuggestions = e.toString().replaceAll('Exception: ', '');
          }
          _isLoadingSuggestions = false;
        });
      }
    }
  }

  void _invalidateVendorReviewTopics() {
    AdminSyncService.instance.invalidate(const [
      AdminSyncTopic.vendorApplications,
      AdminSyncTopic.dashboardMetrics,
      AdminSyncTopic.servicesCategories,
      AdminSyncTopic.notifications,
    ]);
  }

  // ---------------------------------------------------------------------------
  // Tab 1 Actions: Global Vendor Review
  // ---------------------------------------------------------------------------

  void _inspectGlobalRegistration(GlobalVendorRegistrationItem reg) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.business_outlined, color: AdminTheme.pine700),
            const SizedBox(width: 8),
            Text(reg.legalName.isEmpty
                ? 'Global Vendor Registration'
                : reg.legalName),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 650),
          child: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _detailRow('Registration ID', reg.id),
                  _detailRow('User ID', reg.userId),
                  _detailRow('Applicant Name', reg.userFullName ?? '—'),
                  _detailRow(
                      'Contact Phone',
                      reg.contactPhone.isEmpty
                          ? (reg.userPhone ?? '—')
                          : reg.contactPhone),
                  _detailRow('Contact Email',
                      reg.contactEmail ?? reg.userEmail ?? 'Not provided'),
                  _detailRow('Legal Business Name', reg.legalName),
                  _detailRow('Display / Trade Name', reg.businessName),
                  _detailRow('Business Type', reg.businessType.toUpperCase()),
                  _detailRow('Current Review Status', reg.status.toUpperCase()),
                  _detailRow('PAN Number', reg.panNumber ?? 'Not provided'),
                  _detailRow('GST Number', reg.gstNumber ?? 'Not provided'),
                  _detailRow(
                      'Aadhaar (Last 4)',
                      reg.aadhaarLast4 != null
                          ? 'XXXX-XXXX-${reg.aadhaarLast4}'
                          : 'Not provided'),
                  _detailRow(
                      'Operating Locations',
                      reg.operatingLocations.isEmpty
                          ? 'None'
                          : reg.operatingLocations.join(', ')),
                  _detailRow(
                      'Submitted At',
                      _formatReadableDateTime(
                          reg.submittedAt ?? reg.createdAt)),
                  if (reg.rejectionReason != null &&
                      reg.rejectionReason!.isNotEmpty)
                    _detailRow('Rejection Reason', reg.rejectionReason!),
                  if (reg.reviewNotes != null && reg.reviewNotes!.isNotEmpty)
                    _detailRow('Admin Review Notes', reg.reviewNotes!),
                  const Divider(height: 24),
                  const Text(
                    'Shop / Warehouse Location:',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: AdminTheme.pine800),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AdminTheme.surfaceAlt,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AdminTheme.border),
                    ),
                    child: Builder(
                      builder: (_) {
                        if (reg.businessAddress.isEmpty) {
                          return const Text('No address specified.');
                        }
                        final lines =
                            extractReadableAddressLines(reg.businessAddress);
                        final coords = extractCoordinates(reg.businessAddress);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (lines.isNotEmpty)
                              ...lines.map(
                                  (line) => _detailRow(line.label, line.value))
                            else
                              Text(
                                reg.businessAddress.toString(),
                                style: const TextStyle(
                                    fontFamily: 'monospace', fontSize: 12),
                              ),
                            if (coords != null) ...[
                              const SizedBox(height: 10),
                              LocationPreviewActions(
                                  lat: coords.lat, lng: coords.lng),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Uploaded Verification Documents:',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: AdminTheme.pine800),
                  ),
                  const SizedBox(height: 8),
                  if (reg.documents.isEmpty)
                    const Text('No documents uploaded.')
                  else
                    ...reg.documents.map(_buildDocumentTile),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          if (reg.status != 'approved')
            ElevatedButton(
              style:
                  ElevatedButton.styleFrom(backgroundColor: AdminTheme.success),
              onPressed: () {
                Navigator.pop(ctx);
                _reviewGlobal(reg.id, 'approve');
              },
              child: const Text('Approve Vendor',
                  style: TextStyle(color: Colors.white)),
            ),
        ],
      ),
    );
  }

  Widget _buildDocumentTile(dynamic doc) {
    final d = doc is Map ? doc : <String, dynamic>{'url': doc.toString()};
    final docType = (d['label'] ?? d['doc_type'] ?? 'document').toString();
    final vaultPath =
        (d['vault_path'] ?? d['url'] ?? d['path'] ?? '').toString().trim();
    final filename = (d['filename'] ?? vaultPath.split('/').last).toString();
    final canPreview = vaultPath.startsWith('vault/');

    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading:
          const Icon(Icons.attach_file, size: 20, color: AdminTheme.pine700),
      title: Text(
        '$docType • $filename',
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        vaultPath.isNotEmpty ? vaultPath : doc.toString(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11),
      ),
      trailing: canPreview
          ? TextButton.icon(
              icon: const Icon(Icons.visibility_outlined, size: 16),
              label: const Text('Preview', style: TextStyle(fontSize: 12)),
              onPressed: () => _previewDocument(docType, filename, vaultPath),
            )
          : null,
    );
  }

  Future<void> _previewDocument(
      String docType, String filename, String vaultPath) async {
    try {
      String activeSignedUrl = await _client.getDocumentSignedUrl(vaultPath);
      DateTime issuedAt = DateTime.now();
      if (!mounted) return;
      final lower = filename.toLowerCase();
      final isImage = lower.endsWith('.jpg') ||
          lower.endsWith('.jpeg') ||
          lower.endsWith('.png');
      final opener = widget.documentOpener ?? openDocumentUrl;
      final downloader = widget.documentDownloader ?? downloadDocumentUrl;

      await showDialog<void>(
        context: context,
        builder: (ctx) {
          bool isRefreshing = false;
          String? inlineError;

          return StatefulBuilder(
            builder: (dialogCtx, setDialogState) {
              Future<String?> ensureFreshSignedUrl(
                  {bool forceRefresh = false}) async {
                final age = DateTime.now().difference(issuedAt);
                if (!forceRefresh && age < widget.signedUrlRefreshThreshold) {
                  return activeSignedUrl;
                }
                setDialogState(() {
                  isRefreshing = true;
                  inlineError = null;
                });
                try {
                  final refreshed =
                      await _client.getDocumentSignedUrl(vaultPath);
                  activeSignedUrl = refreshed;
                  issuedAt = DateTime.now();
                  setDialogState(() {
                    isRefreshing = false;
                  });
                  return activeSignedUrl;
                } catch (e) {
                  setDialogState(() {
                    isRefreshing = false;
                    inlineError =
                        'Signed link expired and could not be refreshed: $e';
                  });
                  return null;
                }
              }

              return AlertDialog(
                title: Text(
                  '$docType ($filename)',
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.bold),
                ),
                content: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: 680, maxHeight: 520),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (isImage)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.network(
                              activeSignedUrl,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Unable to render image preview (link may have expired).',
                                    ),
                                    const SizedBox(height: 8),
                                    TextButton.icon(
                                      icon: const Icon(Icons.refresh, size: 16),
                                      label: const Text('Refresh Signed Link'),
                                      onPressed: isRefreshing
                                          ? null
                                          : () => ensureFreshSignedUrl(
                                              forceRefresh: true),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        else
                          Container(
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
                                    const Icon(
                                      Icons.picture_as_pdf_outlined,
                                      color: AdminTheme.pine700,
                                      size: 28,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        'Private PDF ready ($filename). Signed access links auto-refresh when expired.',
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: [
                                    ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AdminTheme.pine700,
                                        foregroundColor: Colors.white,
                                      ),
                                      icon: const Icon(Icons.open_in_new,
                                          size: 16),
                                      label: const Text('Open PDF'),
                                      onPressed: isRefreshing
                                          ? null
                                          : () async {
                                              final freshUrl =
                                                  await ensureFreshSignedUrl();
                                              if (freshUrl == null) return;
                                              final opened = opener(freshUrl);
                                              if (!opened && mounted) {
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                      'Direct tab open is unavailable on this platform. Use Copy Signed Link below.',
                                                    ),
                                                  ),
                                                );
                                              }
                                            },
                                    ),
                                    OutlinedButton.icon(
                                      icon: const Icon(Icons.download_outlined,
                                          size: 16),
                                      label: const Text('Download PDF'),
                                      onPressed: isRefreshing
                                          ? null
                                          : () async {
                                              final freshUrl =
                                                  await ensureFreshSignedUrl();
                                              if (freshUrl == null) return;
                                              final downloaded = downloader(
                                                  freshUrl, filename);
                                              if (!downloaded && mounted) {
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                      'Direct download is unavailable on this platform. Use Copy Signed Link below.',
                                                    ),
                                                  ),
                                                );
                                              }
                                            },
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        if (isRefreshing) ...[
                          const SizedBox(height: 10),
                          const LinearProgressIndicator(minHeight: 2),
                        ],
                        if (inlineError != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            inlineError!,
                            style: const TextStyle(
                                fontSize: 12, color: AdminTheme.error),
                          ),
                        ],
                        const SizedBox(height: 12),
                        SelectableText(
                          activeSignedUrl,
                          style: const TextStyle(
                              fontSize: 11, color: AdminTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton.icon(
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Refresh Link'),
                    onPressed: isRefreshing
                        ? null
                        : () => ensureFreshSignedUrl(forceRefresh: true),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Copy Signed Link'),
                    onPressed: () async {
                      final freshUrl = await ensureFreshSignedUrl();
                      if (freshUrl == null) return;
                      await Clipboard.setData(ClipboardData(text: freshUrl));
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                                'Signed document link copied to clipboard.'),
                          ),
                        );
                      }
                    },
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Close'),
                  ),
                ],
              );
            },
          );
        },
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Document unavailable: $e'),
          backgroundColor: AdminTheme.error,
        ),
      );
    }
  }

  Future<void> _reviewGlobal(String id, String action) async {
    final notesController = TextEditingController();
    final reasonController = TextEditingController();

    if (action == 'reject') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Reject Global Vendor Registration'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                  'Please provide a mandatory reason for rejecting this vendor:'),
              const SizedBox(height: 12),
              TextField(
                controller: reasonController,
                decoration: const InputDecoration(
                    labelText: 'Rejection Reason *',
                    border: OutlineInputBorder()),
                maxLines: 3,
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              style:
                  ElevatedButton.styleFrom(backgroundColor: AdminTheme.error),
              onPressed: () {
                if (reasonController.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Reject Vendor',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    } else if (action == 'request_info') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Request Information from Vendor'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                  'Specify what information or documents the vendor must correct:'),
              const SizedBox(height: 12),
              TextField(
                controller: notesController,
                decoration: const InputDecoration(
                    labelText: 'Instructions for Vendor *',
                    border: OutlineInputBorder()),
                maxLines: 3,
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () {
                if (notesController.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Send Request'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    try {
      await _client.reviewGlobalVendorRegistration(
        id,
        action: action,
        notes: notesController.text.trim(),
        rejectionReason: reasonController.text.trim(),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Global vendor registration $action successful.')),
        );
        _invalidateVendorReviewTopics();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error: $e'), backgroundColor: AdminTheme.error),
        );
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Tab 2 Actions: Service Application Review
  // ---------------------------------------------------------------------------

  void _inspectServiceApplication(VendorApplicationItem app) {
    final catId = app.categoryId?.trim() ?? '';
    final needsMetadata = app.submittedData.isNotEmpty &&
        (!_categoriesLoaded ||
            (catId.isNotEmpty && !_formFieldLabelCache.containsKey(catId)));
    bool metadataRequested = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          if (needsMetadata && !metadataRequested) {
            metadataRequested = true;
            _ensureApplicationMetadataLoaded(app.categoryId).then((_) {
              if (dialogCtx.mounted) {
                setDialogState(() {});
              }
            });
          }

          final fieldLabels = catId.isNotEmpty
              ? (_formFieldLabelCache[catId] ?? const <String, String>{})
              : const <String, String>{};
          final isResolvingMetadata = app.submittedData.isNotEmpty &&
              (!_categoriesLoaded ||
                  (catId.isNotEmpty &&
                      !_formFieldLabelCache.containsKey(catId)));

          return AlertDialog(
            title: Row(
              children: [
                const Icon(Icons.verified_user_outlined,
                    color: AdminTheme.pine700),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    app.businessName.isEmpty
                        ? 'Service Qualification'
                        : app.businessName,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _detailRow('Application ID', app.id),
                      _detailRow('Applicant Name', app.userFullName),
                      _detailRow('Applicant Phone', app.userPhone),
                      _detailRow(
                          'Applicant Email', app.userEmail ?? 'Not provided'),
                      _detailRow(
                          'Business Type', app.businessType ?? 'Not specified'),
                      _detailRow('Current Status', app.status.toUpperCase()),
                      _detailRow('Submitted At',
                          _formatReadableDateTime(app.createdAt)),
                      if (app.rejectionReason != null)
                        _detailRow('Rejection Reason', app.rejectionReason!),
                      if (app.infoRequestNotes != null)
                        _detailRow(
                            'Admin Request Notes', app.infoRequestNotes!),
                      const Divider(height: 24),
                      Row(
                        children: [
                          const Text(
                            'Submitted Application Details',
                            style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: AdminTheme.pine800),
                          ),
                          if (isResolvingMetadata) ...[
                            const SizedBox(width: 8),
                            const SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      _buildSubmittedDetailsCard(
                        app.submittedData,
                        fieldLabels: fieldLabels,
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Attached Documents:',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: AdminTheme.pine800),
                      ),
                      const SizedBox(height: 8),
                      if (app.documents.isEmpty)
                        const Text('No documents attached.')
                      else
                        ...app.documents.map(_buildDocumentTile),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close')),
              if (app.status == 'approved') ...[
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: AdminTheme.error),
                  icon: const Icon(Icons.block, size: 16),
                  label: const Text('Revoke Qualification'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _revokeService(app);
                  },
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AdminTheme.error,
                    side: const BorderSide(color: AdminTheme.errorBorder),
                  ),
                  icon: const Icon(Icons.delete_outline, size: 16),
                  label: const Text('Delete Record'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _deleteService(app);
                  },
                ),
              ],
              if (app.status == 'rejected') ...[
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AdminTheme.success),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _approveService(app);
                  },
                  child: const Text('Re-Approve Qualification',
                      style: TextStyle(color: Colors.white)),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AdminTheme.error,
                    side: const BorderSide(color: AdminTheme.errorBorder),
                  ),
                  icon: const Icon(Icons.delete_outline, size: 16),
                  label: const Text('Delete Record'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _deleteService(app);
                  },
                ),
              ],
              if (app.status == 'pending' ||
                  app.status == 'under_review' ||
                  app.status == 'info_requested') ...[
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AdminTheme.success),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _approveService(app);
                  },
                  child: const Text('Approve Qualification',
                      style: TextStyle(color: Colors.white)),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildSubmittedDetailsCard(
    Map<String, dynamic> data, {
    required Map<String, String> fieldLabels,
  }) {
    if (data.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AdminTheme.surfaceAlt,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AdminTheme.border),
        ),
        child: const Text(
          'No extra form details provided.',
          style: TextStyle(fontSize: 13, color: AdminTheme.textSecondary),
        ),
      );
    }

    final rawSubcategories = data['selected_subcategories'];
    final subcategoryIds = rawSubcategories is List
        ? rawSubcategories
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : <String>[];

    final otherEntries =
        data.entries.where((e) => e.key != 'selected_subcategories').toList();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AdminTheme.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in otherEntries)
            _buildFormattedPayloadEntry(
              _resolvePayloadLabel(entry.key, fieldLabels),
              entry.value,
            ),
          if (subcategoryIds.isNotEmpty) ...[
            if (otherEntries.isNotEmpty) const Divider(height: 20),
            const Text(
              'Selected Subcategories',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: AdminTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: subcategoryIds.map((id) {
                final resolvedName = _categoryNameCache[id];
                final label = (resolvedName != null && resolvedName.isNotEmpty)
                    ? resolvedName
                    : _shortenIfUuid(id);
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AdminTheme.border),
                  ),
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AdminTheme.textPrimary,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFormattedPayloadEntry(String label, dynamic value) {
    if (value == null) {
      return _detailRow(label, '—');
    }
    if (value is bool) {
      return _detailRow(label, value ? 'Yes' : 'No');
    }
    if (value is List) {
      if (value.isEmpty) {
        return _detailRow(label, 'None');
      }
      // Repeatable Group entries (e.g. Cars / Vehicles list of maps)
      if (value.first is Map) {
        final maps = value
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$label (${maps.length})',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: AdminTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              ...maps.asMap().entries.map((item) {
                final idx = item.key;
                final m = item.value;
                return Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AdminTheme.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$label #${idx + 1}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                          color: AdminTheme.pine800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      ...m.entries.map((e) {
                        final k = _humanizeKey(e.key);
                        final v = e.value;
                        if (v is String && v.startsWith('vault/')) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text('$k:',
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: AdminTheme.textSecondary)),
                                ),
                                TextButton.icon(
                                  onPressed: () => _previewDocument(
                                      k, v.split('/').last, v),
                                  icon: const Icon(Icons.visibility_outlined,
                                      size: 14),
                                  label: const Text('View File',
                                      style: TextStyle(fontSize: 12)),
                                  style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact),
                                ),
                              ],
                            ),
                          );
                        }
                        if (v is List &&
                            v.isNotEmpty &&
                            v.first.toString().startsWith('vault/')) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('$k (${v.length} files):',
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: AdminTheme.textSecondary)),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: v.asMap().entries.map((fe) {
                                    final fp = fe.value.toString();
                                    return ActionChip(
                                      avatar: const Icon(
                                          Icons.insert_drive_file_outlined,
                                          size: 14),
                                      label: Text('File #${fe.key + 1}',
                                          style: const TextStyle(fontSize: 11)),
                                      onPressed: () => _previewDocument(
                                          k, fp.split('/').last, fp),
                                    );
                                  }).toList(),
                                ),
                              ],
                            ),
                          );
                        }
                        return _detailRow(k, v?.toString().trim() ?? '—');
                      }),
                    ],
                  ),
                );
              }),
            ],
          ),
        );
      }

      // Multi-file upload list of vault/ paths
      if (value.first.toString().startsWith('vault/')) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$label (${value.length} files)',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: AdminTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: value.asMap().entries.map((fe) {
                  final fp = fe.value.toString();
                  return ActionChip(
                    avatar: const Icon(Icons.visibility_outlined, size: 14),
                    label: Text('View File #${fe.key + 1}',
                        style: const TextStyle(fontSize: 12)),
                    onPressed: () =>
                        _previewDocument(label, fp.split('/').last, fp),
                  );
                }).toList(),
              ),
            ],
          ),
        );
      }

      final items = value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .map((item) => _categoryNameCache[item] ?? _shortenIfUuid(item))
          .toList();
      if (items.isEmpty) {
        return _detailRow(label, 'None');
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: AdminTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: items
                  .map(
                    (item) => Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AdminTheme.border),
                      ),
                      child: Text(
                        item,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AdminTheme.textPrimary,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      );
    }
    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      final addressLines = extractReadableAddressLines(map);
      if (addressLines.isNotEmpty) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: addressLines
              .map((line) => _detailRow(line.label, line.value))
              .toList(),
        );
      }
      final formatted = map.entries
          .map((e) =>
              '${_humanizeKey(e.key)}: ${e.value?.toString().trim() ?? '—'}')
          .join(', ');
      return _detailRow(label, formatted.isEmpty ? '—' : formatted);
    }
    final text = value.toString().trim();
    return _detailRow(label, text.isEmpty ? '—' : text);
  }

  static String _resolvePayloadLabel(
      String key, Map<String, String> fieldLabels) {
    final mapped = fieldLabels[key]?.trim() ?? '';
    if (mapped.isNotEmpty) return mapped;
    if (RegExp(r'^field_\d+$').hasMatch(key)) {
      return 'Custom Field';
    }
    return _humanizeKey(key);
  }

  static String _humanizeKey(String key) {
    final cleaned = key.trim().replaceAll(RegExp(r'[_\-]+'), ' ');
    if (cleaned.isEmpty) return 'Detail';
    return cleaned
        .split(RegExp(r'\s+'))
        .map((w) => w.isEmpty
            ? ''
            : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
        .join(' ');
  }

  static String _shortenIfUuid(String value) {
    final uuidRegex = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    );
    if (uuidRegex.hasMatch(value)) {
      return 'Subcategory (${value.substring(0, 8)})';
    }
    return value;
  }

  static String _formatReadableDateTime(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '—';
    final parsed = DateTime.tryParse(trimmed)?.toLocal();
    if (parsed == null) return trimmed;
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final hour12 = parsed.hour == 0
        ? 12
        : (parsed.hour > 12 ? parsed.hour - 12 : parsed.hour);
    final minute = parsed.minute.toString().padLeft(2, '0');
    final period = parsed.hour >= 12 ? 'PM' : 'AM';
    return '${parsed.day} ${months[parsed.month - 1]} ${parsed.year}, $hour12:$minute $period';
  }

  Future<void> _approveService(VendorApplicationItem app) async {
    try {
      await _client.approveVendorApplication(app.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Service qualification for "${app.businessName}" approved.')),
        );
        _invalidateVendorReviewTopics();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error: $e'), backgroundColor: AdminTheme.error),
        );
      }
    }
  }

  Future<void> _rejectService(VendorApplicationItem app) async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reject Service Qualification'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
                'Provide reason for rejecting application for "${app.businessName}":'),
            const SizedBox(height: 12),
            TextField(
                controller: controller,
                decoration: const InputDecoration(
                    labelText: 'Reason *', border: OutlineInputBorder()),
                maxLines: 3),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.error),
            onPressed: () {
              if (controller.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Reject', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await _client.rejectVendorApplication(app.id, controller.text.trim());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Application rejected.')));
          _invalidateVendorReviewTopics();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Error: $e'), backgroundColor: AdminTheme.error));
        }
      }
    }
  }

  Future<void> _revokeService(VendorApplicationItem app) async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke Service Qualification'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                'Are you sure you want to revoke the qualification for "${app.businessName}"? This will suspend active listings under this category.'),
            const SizedBox(height: 12),
            TextField(
                controller: controller,
                decoration: const InputDecoration(
                    labelText: 'Revocation Reason *',
                    border: OutlineInputBorder()),
                maxLines: 3),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.error),
            onPressed: () {
              if (controller.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Revoke Qualification',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await _client.rejectVendorApplication(app.id, controller.text.trim());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content:
                  Text('Qualification for "${app.businessName}" revoked.')));
          _invalidateVendorReviewTopics();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Error: $e'), backgroundColor: AdminTheme.error));
        }
      }
    }
  }

  Future<void> _deleteService(VendorApplicationItem app) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Qualification Record'),
        content: Text(
            'Permanently delete the service qualification record for "${app.businessName}"? This action cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Record',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await _client.deleteVendorApplication(app.id);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  'Qualification record for "${app.businessName}" deleted.')));
          _invalidateVendorReviewTopics();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Error: $e'), backgroundColor: AdminTheme.error));
        }
      }
    }
  }

  Future<void> _requestInfoService(VendorApplicationItem app) async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Request Information'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Specify what information or documents are missing:'),
            const SizedBox(height: 12),
            TextField(
                controller: controller,
                decoration: const InputDecoration(
                    labelText: 'Notes *', border: OutlineInputBorder()),
                maxLines: 3),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              if (controller.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Submit Request'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await _client.requestInfoVendorApplication(
            app.id, controller.text.trim());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Information requested.')));
          _invalidateVendorReviewTopics();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Error: $e'), backgroundColor: AdminTheme.error));
        }
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Tab 3 Actions: Category Suggestion Promotion
  // ---------------------------------------------------------------------------

  Future<void> _approveSuggestion(VendorCategorySuggestionItem sugg) async {
    List<ServiceCategoryItem> allMainServices = [];
    try {
      allMainServices =
          (await _client.getCategories()).where((c) => !c.isArchived).toList();
    } catch (_) {}

    if (!mounted) return;
    final nameController = TextEditingController(text: sugg.name);
    final notesController = TextEditingController();
    String selectedMainId = sugg.mainServiceId;
    if (allMainServices.isNotEmpty &&
        !allMainServices.any((m) => m.id == selectedMainId)) {
      selectedMainId = allMainServices.first.id;
    }
    String? selectedParentId = sugg.parentCategoryId;
    String selectedType = const [
      'bookable_service',
      'product_category',
      'hybrid',
      'container',
    ].contains(sugg.offeringType)
        ? sugg.offeringType
        : 'bookable_service';

    List<ServiceCategoryItem> collectSubcategories(
      List<ServiceCategoryItem> nodes,
    ) {
      final result = <ServiceCategoryItem>[];
      for (final n in nodes) {
        if (n.categoryType == 'container' ||
            n.categoryType == 'category_only') {
          result.add(n);
        }
        result.addAll(collectSubcategories(n.children));
      }
      return result;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final currentMain =
              allMainServices.where((m) => m.id == selectedMainId).firstOrNull;
          final subcats = currentMain != null
              ? collectSubcategories(currentMain.children)
              : const <ServiceCategoryItem>[];
          final validParentId = subcats.any((s) => s.id == selectedParentId)
              ? selectedParentId
              : null;

          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: const Text('Approve & Assign Service Proposal'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Assign "${sugg.name}" to the right Main Service and category before publishing it to the global catalogue.',
                      style: const TextStyle(
                          fontSize: 13, color: AdminTheme.textSecondary),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Global Service / Category Name *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (allMainServices.isNotEmpty) ...[
                      DropdownButtonFormField<String>(
                        initialValue: selectedMainId,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'Target Main Service',
                          border: OutlineInputBorder(),
                        ),
                        items: allMainServices
                            .map((m) => DropdownMenuItem<String>(
                                  value: m.id,
                                  child: Text(m.name),
                                ))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setDialogState(() {
                              selectedMainId = val;
                              selectedParentId = null;
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (subcats.isNotEmpty) ...[
                      DropdownButtonFormField<String>(
                        initialValue: validParentId ?? '',
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'Parent Subcategory (Optional)',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          const DropdownMenuItem<String>(
                            value: '',
                            child: Text('Directly under Main Service'),
                          ),
                          ...subcats.map((s) => DropdownMenuItem<String>(
                                value: s.id,
                                child: Text(s.name),
                              )),
                        ],
                        onChanged: (val) => setDialogState(() {
                          selectedParentId =
                              (val == null || val.isEmpty) ? null : val;
                        }),
                      ),
                      const SizedBox(height: 12),
                    ],
                    DropdownButtonFormField<String>(
                      initialValue: selectedType,
                      isDense: true,
                      decoration: const InputDecoration(
                        labelText: 'Service Type',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                            value: 'bookable_service',
                            child: Text('Predefined Service · Bookable')),
                        DropdownMenuItem(
                            value: 'product_category',
                            child: Text('Predefined Service · Product')),
                        DropdownMenuItem(
                            value: 'hybrid',
                            child: Text('Predefined Service · Hybrid')),
                        DropdownMenuItem(
                            value: 'container',
                            child: Text('Subcategory (Container)')),
                      ],
                      onChanged: (val) {
                        if (val != null)
                          setDialogState(() => selectedType = val);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesController,
                      decoration: const InputDecoration(
                        labelText: 'Admin Review Note (optional)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: AdminTheme.success),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Approve & Promote',
                    style: TextStyle(color: Colors.white)),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed == true) {
      try {
        await _client.approveCategorySuggestion(
          sugg.id,
          mainServiceId: selectedMainId,
          parentCategoryId: selectedParentId,
          name: nameController.text.trim(),
          offeringType: selectedType,
          notes: notesController.text.trim(),
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                  'Suggestion "${nameController.text.trim()}" approved and promoted into catalog taxonomy.'),
              backgroundColor: AdminTheme.success,
            ),
          );
          _invalidateVendorReviewTopics();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Error: $e'), backgroundColor: AdminTheme.error),
          );
        }
      }
    }
    nameController.dispose();
    notesController.dispose();
  }

  Future<void> _requestChangesSuggestion(
      VendorCategorySuggestionItem sugg) async {
    final notesController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('Request Changes on Proposal'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Tell the vendor what to adjust for "${sugg.name}":'),
              const SizedBox(height: 12),
              TextField(
                controller: notesController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Feedback Notes *',
                  hintText:
                      'e.g., Clarify service scope or check existing Electrical Services',
                  border: OutlineInputBorder(),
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
            style:
                ElevatedButton.styleFrom(backgroundColor: AdminTheme.warning),
            onPressed: () {
              if (notesController.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Request Changes',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await _client.requestChangesCategorySuggestion(
          sugg.id,
          notes: notesController.text.trim(),
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Changes requested on service proposal.'),
              backgroundColor: AdminTheme.warning,
            ),
          );
          _invalidateVendorReviewTopics();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Error: $e'), backgroundColor: AdminTheme.error),
          );
        }
      }
    }
    notesController.dispose();
  }

  Future<void> _rejectSuggestion(VendorCategorySuggestionItem sugg) async {
    final notesController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reject Category Suggestion'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Reject suggestion "${sugg.name}"?'),
            const SizedBox(height: 12),
            TextField(
              controller: notesController,
              decoration: const InputDecoration(
                  labelText: 'Rejection Note (optional)',
                  border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reject', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await _client.rejectCategorySuggestion(sugg.id,
            notes: notesController.text.trim());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Suggestion rejected.')));
          _invalidateVendorReviewTopics();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Error: $e'), backgroundColor: AdminTheme.error));
        }
      }
    }
  }

  static Widget _detailRow(String label, String value) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 400;
        if (isCompact) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: AdminTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  value,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AdminTheme.textPrimary,
                  ),
                ),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 170,
                child: Text(label,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: AdminTheme.textSecondary)),
              ),
              Expanded(
                child: SelectableText(value,
                    style: const TextStyle(
                        fontSize: 13, color: AdminTheme.textPrimary)),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AdminTheme.background,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            color: AdminTheme.surface,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Vendor Onboarding & Verification',
                          style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: AdminTheme.pine800)),
                      SizedBox(height: 4),
                      Text(
                          'Two-stage verification workflow: Global identity review & per-service qualifications.',
                          style: TextStyle(
                              color: AdminTheme.textSecondary, fontSize: 13)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Tab bar
          Container(
            color: AdminTheme.surface,
            child: TabBar(
              controller: _tabController,
              labelColor: AdminTheme.pine700,
              unselectedLabelColor: AdminTheme.textSecondary,
              indicatorColor: AdminTheme.pine700,
              tabs: const [
                Tab(
                    icon: Icon(Icons.verified_outlined),
                    text: 'Stage 1: Global Registrations'),
                Tab(
                    icon: Icon(Icons.handyman_outlined),
                    text: 'Stage 2: Service Qualifications'),
                Tab(
                    icon: Icon(Icons.lightbulb_outline),
                    text: 'Category Suggestions'),
              ],
            ),
          ),
          // Tab views
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildGlobalTab(),
                _buildServiceTab(),
                _buildSuggestionsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 1 View
  // ---------------------------------------------------------------------------
  Widget _buildGlobalTab() {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              _filterChipGlobal('All', ''),
              const SizedBox(width: 8),
              _filterChipGlobal('Pending Review', 'pending_review'),
              const SizedBox(width: 8),
              _filterChipGlobal('Legacy Review', 'legacy_pending_review'),
              const SizedBox(width: 8),
              _filterChipGlobal('Approved', 'approved'),
              const SizedBox(width: 8),
              _filterChipGlobal('Rejected', 'rejected'),
              const SizedBox(width: 8),
              _filterChipGlobal('Needs Info', 'additional_info_required'),
              const SizedBox(width: 8),
              _filterChipGlobal('Suspended', 'suspended'),
            ],
          ),
        ),
        Expanded(
          child: _isLoadingGlobal
              ? const Center(child: CircularProgressIndicator())
              : _errorGlobal != null
                  ? Center(
                      child: Text(_errorGlobal!,
                          style: const TextStyle(color: AdminTheme.error)))
                  : _globalRegistrations.isEmpty
                      ? const EmptyStateView(
                          title: 'No global vendor registrations found',
                          message:
                              'New prospective vendors completing Stage 1 onboarding will appear here.',
                          icon: Icons.business_outlined,
                        )
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowColor:
                                WidgetStateProperty.all(AdminTheme.surfaceAlt),
                            columns: const [
                              DataColumn(
                                  label: Text('Legal Name',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Trade Name',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Applicant Phone',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('PAN / GST',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Status',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Submitted',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Actions',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                            ],
                            rows: _globalRegistrations.map((reg) {
                              return DataRow(
                                cells: [
                                  DataCell(Text(
                                      reg.legalName.isEmpty
                                          ? '—'
                                          : reg.legalName,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600))),
                                  DataCell(Text(reg.businessName)),
                                  DataCell(Text(reg.contactPhone.isNotEmpty
                                      ? reg.contactPhone
                                      : (reg.userPhone ?? '—'))),
                                  DataCell(Text(
                                      reg.panNumber ?? reg.gstNumber ?? '—')),
                                  DataCell(AdminBadge(
                                      label: reg.status.toUpperCase(),
                                      status: reg.status)),
                                  DataCell(Text(reg.submittedAt != null &&
                                          reg.submittedAt!.length >= 10
                                      ? reg.submittedAt!.substring(0, 10)
                                      : (reg.createdAt.length >= 10
                                          ? reg.createdAt.substring(0, 10)
                                          : '—'))),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          icon: const Icon(
                                              Icons.visibility_outlined,
                                              size: 18),
                                          tooltip: 'Inspect Registration & KYC',
                                          color: AdminTheme.info,
                                          onPressed: () =>
                                              _inspectGlobalRegistration(reg),
                                        ),
                                        if (reg.status != 'approved')
                                          IconButton(
                                            icon: const Icon(
                                                Icons.check_circle_outline,
                                                size: 18),
                                            tooltip:
                                                'Approve Global Registration',
                                            color: AdminTheme.success,
                                            onPressed: () => _reviewGlobal(
                                                reg.id, 'approve'),
                                          ),
                                        if (reg.status != 'rejected')
                                          IconButton(
                                            icon: const Icon(
                                                Icons.cancel_outlined,
                                                size: 18),
                                            tooltip: 'Reject Registration',
                                            color: AdminTheme.error,
                                            onPressed: () =>
                                                _reviewGlobal(reg.id, 'reject'),
                                          ),
                                        IconButton(
                                          icon: const Icon(Icons.help_outline,
                                              size: 18),
                                          tooltip: 'Request Information',
                                          color: AdminTheme.warning,
                                          onPressed: () => _reviewGlobal(
                                              reg.id, 'request_info'),
                                        ),
                                        if (reg.status == 'approved')
                                          IconButton(
                                            icon: const Icon(Icons.block,
                                                size: 18),
                                            tooltip: 'Suspend Vendor',
                                            color: AdminTheme.error,
                                            onPressed: () => _reviewGlobal(
                                                reg.id, 'suspend'),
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
      ],
    );
  }

  Widget _filterChipGlobal(String label, String value) {
    final isSelected = _filterGlobal == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) {
        setState(() => _filterGlobal = value);
        _loadGlobalRegistrations();
      },
      selectedColor: AdminTheme.black,
      checkmarkColor: AdminTheme.white,
      labelStyle: TextStyle(
        color: isSelected ? AdminTheme.white : AdminTheme.textSecondary,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        fontSize: 12,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 2 View
  // ---------------------------------------------------------------------------
  Widget _buildServiceTab() {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              _filterChipService('All', ''),
              const SizedBox(width: 8),
              _filterChipService('Pending', 'pending'),
              const SizedBox(width: 8),
              _filterChipService('Under Review', 'under_review'),
              const SizedBox(width: 8),
              _filterChipService('Approved', 'approved'),
              const SizedBox(width: 8),
              _filterChipService('Rejected', 'rejected'),
            ],
          ),
        ),
        Expanded(
          child: _isLoadingService
              ? const Center(child: CircularProgressIndicator())
              : _errorService != null
                  ? Center(
                      child: Text(_errorService!,
                          style: const TextStyle(color: AdminTheme.error)))
                  : _serviceApplications.isEmpty
                      ? const EmptyStateView(
                          title: 'No service applications found',
                          message:
                              'Applications submitted by approved vendors for specific Main Services will appear here.',
                          icon: Icons.assignment_outlined,
                        )
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowColor:
                                WidgetStateProperty.all(AdminTheme.surfaceAlt),
                            columns: const [
                              DataColumn(
                                  label: Text('Business Name',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Applicant',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Phone',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Status',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Submitted Date',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Actions',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                            ],
                            rows: _serviceApplications.map((app) {
                              return DataRow(
                                cells: [
                                  DataCell(Text(
                                      app.businessName.isEmpty
                                          ? '—'
                                          : app.businessName,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600))),
                                  DataCell(Text(app.userFullName)),
                                  DataCell(Text(app.userPhone)),
                                  DataCell(AdminBadge(
                                      label: app.status.toUpperCase(),
                                      status: app.status)),
                                  DataCell(Text(app.createdAt.length >= 10
                                      ? app.createdAt.substring(0, 10)
                                      : app.createdAt)),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          icon: const Icon(
                                              Icons.visibility_outlined,
                                              size: 18),
                                          tooltip:
                                              'Inspect Application & Dynamic Answers',
                                          color: AdminTheme.info,
                                          onPressed: () =>
                                              _inspectServiceApplication(app),
                                        ),
                                        if (app.status == 'approved') ...[
                                          IconButton(
                                            icon: const Icon(Icons.block,
                                                size: 18),
                                            tooltip:
                                                'Revoke Service Qualification',
                                            color: AdminTheme.error,
                                            onPressed: () =>
                                                _revokeService(app),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                                Icons.delete_outline,
                                                size: 18),
                                            tooltip:
                                                'Delete Qualification Record',
                                            color: AdminTheme.error,
                                            onPressed: () =>
                                                _deleteService(app),
                                          ),
                                        ],
                                        if (app.status == 'rejected') ...[
                                          IconButton(
                                            icon: const Icon(
                                                Icons.check_circle_outline,
                                                size: 18),
                                            tooltip: 'Re-Approve Qualification',
                                            color: AdminTheme.success,
                                            onPressed: () =>
                                                _approveService(app),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                                Icons.delete_outline,
                                                size: 18),
                                            tooltip:
                                                'Delete Qualification Record',
                                            color: AdminTheme.error,
                                            onPressed: () =>
                                                _deleteService(app),
                                          ),
                                        ],
                                        if (app.status == 'pending' ||
                                            app.status == 'under_review' ||
                                            app.status == 'info_requested') ...[
                                          IconButton(
                                            icon: const Icon(
                                                Icons.check_circle_outline,
                                                size: 18),
                                            tooltip:
                                                'Approve Service Qualification',
                                            color: AdminTheme.success,
                                            onPressed: () =>
                                                _approveService(app),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                                Icons.cancel_outlined,
                                                size: 18),
                                            tooltip:
                                                'Reject Service Qualification',
                                            color: AdminTheme.error,
                                            onPressed: () =>
                                                _rejectService(app),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.help_outline,
                                                size: 18),
                                            tooltip: 'Request Information',
                                            color: AdminTheme.warning,
                                            onPressed: () =>
                                                _requestInfoService(app),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            }).toList(),
                          ),
                        ),
        ),
      ],
    );
  }

  Widget _filterChipService(String label, String value) {
    final isSelected = _filterService == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) {
        setState(() => _filterService = value);
        _loadServiceApplications();
      },
      selectedColor: AdminTheme.black,
      checkmarkColor: AdminTheme.white,
      labelStyle: TextStyle(
        color: isSelected ? AdminTheme.white : AdminTheme.textSecondary,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        fontSize: 12,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 3 View: Suggestions
  // ---------------------------------------------------------------------------
  Widget _buildSuggestionsTab() {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _filterChipSuggestions('All', ''),
              _filterChipSuggestions('Pending', 'pending'),
              _filterChipSuggestions('Changes Requested', 'changes_requested'),
              _filterChipSuggestions('Approved', 'approved'),
              _filterChipSuggestions('Rejected', 'rejected'),
            ],
          ),
        ),
        Expanded(
          child: _isLoadingSuggestions
              ? const Center(child: CircularProgressIndicator())
              : _errorSuggestions != null
                  ? Center(
                      child: Text(_errorSuggestions!,
                          style: const TextStyle(color: AdminTheme.error)))
                  : _suggestions.isEmpty
                      ? const EmptyStateView(
                          title: 'No category suggestions found',
                          message:
                              'Category suggestions proposed by vendors during onboarding will appear here for review and promotion.',
                          icon: Icons.lightbulb_outline,
                        )
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowColor:
                                WidgetStateProperty.all(AdminTheme.surfaceAlt),
                            columns: const [
                              DataColumn(
                                  label: Text('Suggested Name',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Main Service',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Offering Type',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Status',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Date',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                              DataColumn(
                                  label: Text('Actions',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold))),
                            ],
                            rows: _suggestions.map((sugg) {
                              return DataRow(
                                cells: [
                                  DataCell(
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(sugg.name,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w600)),
                                        if (sugg.description != null &&
                                            sugg.description!.isNotEmpty)
                                          Text(sugg.description!,
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  color: AdminTheme
                                                      .textSecondary)),
                                      ],
                                    ),
                                  ),
                                  DataCell(Text(sugg.mainServiceName ??
                                      sugg.mainServiceId)),
                                  DataCell(Text(sugg.offeringType)),
                                  DataCell(AdminBadge(
                                      label: sugg.status.toUpperCase(),
                                      status: sugg.status)),
                                  DataCell(Text(sugg.createdAt.length >= 10
                                      ? sugg.createdAt.substring(0, 10)
                                      : sugg.createdAt)),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (sugg.status == 'pending' ||
                                            sugg.status ==
                                                'changes_requested') ...[
                                          IconButton(
                                            icon: const Icon(
                                                Icons.check_circle_outline,
                                                size: 18),
                                            tooltip:
                                                'Approve & Assign to Catalogue',
                                            color: AdminTheme.success,
                                            onPressed: () =>
                                                _approveSuggestion(sugg),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                                Icons.edit_note_rounded,
                                                size: 19),
                                            tooltip: 'Request Changes',
                                            color: AdminTheme.warning,
                                            onPressed: () =>
                                                _requestChangesSuggestion(sugg),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                                Icons.cancel_outlined,
                                                size: 18),
                                            tooltip: 'Reject Suggestion',
                                            color: AdminTheme.error,
                                            onPressed: () =>
                                                _rejectSuggestion(sugg),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            }).toList(),
                          ),
                        ),
        ),
      ],
    );
  }

  Widget _filterChipSuggestions(String label, String value) {
    final isSelected = _filterSuggestions == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) {
        setState(() => _filterSuggestions = value);
        _loadCategorySuggestions();
      },
      selectedColor: AdminTheme.black,
      checkmarkColor: AdminTheme.white,
      labelStyle: TextStyle(
        color: isSelected ? AdminTheme.white : AdminTheme.textSecondary,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        fontSize: 12,
      ),
    );
  }
}

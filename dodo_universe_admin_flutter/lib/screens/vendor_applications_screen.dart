import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../widgets/admin_badge.dart';
import '../widgets/empty_state_view.dart';

class VendorApplicationsScreen extends StatefulWidget {
  const VendorApplicationsScreen({super.key});

  @override
  State<VendorApplicationsScreen> createState() => _VendorApplicationsScreenState();
}

class _VendorApplicationsScreenState extends State<VendorApplicationsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _client = AdminApiClient();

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

  void _loadAll() {
    _loadGlobalRegistrations();
    _loadServiceApplications();
    _loadCategorySuggestions();
  }

  Future<void> _loadGlobalRegistrations() async {
    setState(() {
      _isLoadingGlobal = true;
      _errorGlobal = null;
    });
    try {
      final list = await _client.getGlobalVendorRegistrations(status: _filterGlobal);
      if (mounted) {
        setState(() {
          _globalRegistrations = list;
          _isLoadingGlobal = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorGlobal = e.toString().replaceAll('Exception: ', '');
          _isLoadingGlobal = false;
        });
      }
    }
  }

  Future<void> _loadServiceApplications() async {
    setState(() {
      _isLoadingService = true;
      _errorService = null;
    });
    try {
      final list = await _client.getVendorApplications(status: _filterService);
      if (mounted) {
        setState(() {
          _serviceApplications = list;
          _isLoadingService = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorService = e.toString().replaceAll('Exception: ', '');
          _isLoadingService = false;
        });
      }
    }
  }

  Future<void> _loadCategorySuggestions() async {
    setState(() {
      _isLoadingSuggestions = true;
      _errorSuggestions = null;
    });
    try {
      final list = await _client.getCategorySuggestions(status: _filterSuggestions);
      if (mounted) {
        setState(() {
          _suggestions = list;
          _isLoadingSuggestions = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorSuggestions = e.toString().replaceAll('Exception: ', '');
          _isLoadingSuggestions = false;
        });
      }
    }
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
            Text(reg.legalName.isEmpty ? 'Global Vendor Registration' : reg.legalName),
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
                _detailRow('Contact Phone', reg.contactPhone.isEmpty ? (reg.userPhone ?? '—') : reg.contactPhone),
                _detailRow('Contact Email', reg.contactEmail ?? reg.userEmail ?? 'Not provided'),
                _detailRow('Legal Business Name', reg.legalName),
                _detailRow('Display / Trade Name', reg.businessName),
                _detailRow('Business Type', reg.businessType.toUpperCase()),
                _detailRow('Current Review Status', reg.status.toUpperCase()),
                _detailRow('PAN Number', reg.panNumber ?? 'Not provided'),
                _detailRow('GST Number', reg.gstNumber ?? 'Not provided'),
                _detailRow('Aadhaar (Last 4)', reg.aadhaarLast4 != null ? 'XXXX-XXXX-${reg.aadhaarLast4}' : 'Not provided'),
                _detailRow('Operating Locations', reg.operatingLocations.isEmpty ? 'None' : reg.operatingLocations.join(', ')),
                _detailRow('Submitted At', reg.submittedAt ?? reg.createdAt),
                if (reg.rejectionReason != null && reg.rejectionReason!.isNotEmpty)
                  _detailRow('Rejection Reason', reg.rejectionReason!),
                if (reg.reviewNotes != null && reg.reviewNotes!.isNotEmpty)
                  _detailRow('Admin Review Notes', reg.reviewNotes!),
                const Divider(height: 24),
                const Text(
                  'Operating Address (JSONB):',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AdminTheme.pine800),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AdminTheme.surfaceAlt,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AdminTheme.border),
                  ),
                  child: Text(
                    reg.businessAddress.isEmpty ? 'No address specified.' : reg.businessAddress.toString(),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Uploaded Verification Documents:',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AdminTheme.pine800),
                ),
                const SizedBox(height: 8),
                if (reg.documents.isEmpty)
                  const Text('No documents uploaded.')
                else
                  ...reg.documents.map((doc) {
                    final d = doc is Map ? doc : {'path': doc.toString()};
                    final docType = d['doc_type'] ?? 'document';
                    final url = d['url'] ?? d['vault_path'] ?? d.toString();
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.attach_file, size: 20, color: AdminTheme.pine700),
                      title: Text('$docType', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                      subtitle: Text(url.toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                    );
                  }),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          if (reg.status != 'approved')
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.success),
              onPressed: () {
                Navigator.pop(ctx);
                _reviewGlobal(reg.id, 'approve');
              },
              child: const Text('Approve Vendor', style: TextStyle(color: Colors.white)),
            ),
        ],
      ),
    );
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
              const Text('Please provide a mandatory reason for rejecting this vendor:'),
              const SizedBox(height: 12),
              TextField(
                controller: reasonController,
                decoration: const InputDecoration(labelText: 'Rejection Reason *', border: OutlineInputBorder()),
                maxLines: 3,
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.error),
              onPressed: () {
                if (reasonController.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Reject Vendor', style: TextStyle(color: Colors.white)),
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
              const Text('Specify what information or documents the vendor must correct:'),
              const SizedBox(height: 12),
              TextField(
                controller: notesController,
                decoration: const InputDecoration(labelText: 'Instructions for Vendor *', border: OutlineInputBorder()),
                maxLines: 3,
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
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
          SnackBar(content: Text('Global vendor registration $action successful.')),
        );
        _loadGlobalRegistrations();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AdminTheme.error),
        );
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Tab 2 Actions: Service Application Review
  // ---------------------------------------------------------------------------

  void _inspectServiceApplication(VendorApplicationItem app) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.verified_user_outlined, color: AdminTheme.pine700),
            const SizedBox(width: 8),
            Text(app.businessName.isEmpty ? 'Service Qualification' : app.businessName),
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
                _detailRow('Applicant Email', app.userEmail ?? 'Not provided'),
                _detailRow('Business Type', app.businessType ?? 'Not specified'),
                _detailRow('Current Status', app.status.toUpperCase()),
                _detailRow('Submitted At', app.createdAt),
                if (app.rejectionReason != null)
                  _detailRow('Rejection Reason', app.rejectionReason!),
                if (app.infoRequestNotes != null)
                  _detailRow('Admin Request Notes', app.infoRequestNotes!),
                const Divider(height: 24),
                const Text(
                  'Submitted Form Payload (JSONB):',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AdminTheme.pine800),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AdminTheme.surfaceAlt,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AdminTheme.border),
                  ),
                  child: Text(
                    app.submittedData.isEmpty ? 'No extra form parameters provided.' : app.submittedData.toString(),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Attached Documents:',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AdminTheme.pine800),
                ),
                const SizedBox(height: 8),
                if (app.documents.isEmpty)
                  const Text('No documents attached.')
                else
                  ...app.documents.map((doc) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.attach_file, size: 18),
                        title: Text(doc.toString(), style: const TextStyle(fontSize: 12)),
                      )),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          if (app.status == 'pending' || app.status == 'under_review' || app.status == 'info_requested') ...[
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.success),
              onPressed: () {
                Navigator.pop(ctx);
                _approveService(app);
              },
              child: const Text('Approve Qualification', style: TextStyle(color: Colors.white)),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _approveService(VendorApplicationItem app) async {
    try {
      await _client.approveVendorApplication(app.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Service qualification for "${app.businessName}" approved.')),
        );
        _loadServiceApplications();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AdminTheme.error),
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
            Text('Provide reason for rejecting application for "${app.businessName}":'),
            const SizedBox(height: 12),
            TextField(controller: controller, decoration: const InputDecoration(labelText: 'Reason *', border: OutlineInputBorder()), maxLines: 3),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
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
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Application rejected.')));
          _loadServiceApplications();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AdminTheme.error));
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
            TextField(controller: controller, decoration: const InputDecoration(labelText: 'Notes *', border: OutlineInputBorder()), maxLines: 3),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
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
        await _client.requestInfoVendorApplication(app.id, controller.text.trim());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Information requested.')));
          _loadServiceApplications();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AdminTheme.error));
        }
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Tab 3 Actions: Category Suggestion Promotion
  // ---------------------------------------------------------------------------

  Future<void> _approveSuggestion(VendorCategorySuggestionItem sugg) async {
    final notesController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Promote Suggestion to Category'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Promoting "${sugg.name}" (${sugg.offeringType}) into official platform category taxonomy under Main Service.'),
            const SizedBox(height: 12),
            TextField(
              controller: notesController,
              decoration: const InputDecoration(labelText: 'Admin Review Note (optional)', border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AdminTheme.success),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Approve & Promote', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await _client.approveCategorySuggestion(sugg.id, notes: notesController.text.trim());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Suggestion "${sugg.name}" approved and promoted into catalog taxonomy.')),
          );
          _loadCategorySuggestions();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AdminTheme.error));
        }
      }
    }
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
              decoration: const InputDecoration(labelText: 'Rejection Note (optional)', border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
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
        await _client.rejectCategorySuggestion(sugg.id, notes: notesController.text.trim());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Suggestion rejected.')));
          _loadCategorySuggestions();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AdminTheme.error));
        }
      }
    }
  }

  static Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 170,
            child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AdminTheme.textSecondary)),
          ),
          Expanded(
            child: SelectableText(value, style: const TextStyle(fontSize: 13, color: AdminTheme.textPrimary)),
          ),
        ],
      ),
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
                      Text('Vendor Onboarding & Verification', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: AdminTheme.pine800)),
                      SizedBox(height: 4),
                      Text('Two-stage verification workflow: Global identity review & per-service qualifications.', style: TextStyle(color: AdminTheme.textSecondary, fontSize: 13)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.refresh, color: AdminTheme.pine700),
                  tooltip: 'Refresh All',
                  onPressed: _loadAll,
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
                Tab(icon: Icon(Icons.verified_outlined), text: 'Stage 1: Global Registrations'),
                Tab(icon: Icon(Icons.handyman_outlined), text: 'Stage 2: Service Qualifications'),
                Tab(icon: Icon(Icons.lightbulb_outline), text: 'Category Suggestions'),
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
                  ? Center(child: Text(_errorGlobal!, style: const TextStyle(color: AdminTheme.error)))
                  : _globalRegistrations.isEmpty
                      ? const EmptyStateView(
                          title: 'No global vendor registrations found',
                          message: 'New prospective vendors completing Stage 1 onboarding will appear here.',
                          icon: Icons.business_outlined,
                        )
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowColor: WidgetStateProperty.all(AdminTheme.surfaceAlt),
                            columns: const [
                              DataColumn(label: Text('Legal Name', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Trade Name', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Applicant Phone', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('PAN / GST', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Submitted', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.bold))),
                            ],
                            rows: _globalRegistrations.map((reg) {
                              return DataRow(
                                cells: [
                                  DataCell(Text(reg.legalName.isEmpty ? '—' : reg.legalName, style: const TextStyle(fontWeight: FontWeight.w600))),
                                  DataCell(Text(reg.businessName)),
                                  DataCell(Text(reg.contactPhone.isNotEmpty ? reg.contactPhone : (reg.userPhone ?? '—'))),
                                  DataCell(Text(reg.panNumber ?? reg.gstNumber ?? '—')),
                                  DataCell(AdminBadge(label: reg.status.toUpperCase(), status: reg.status)),
                                  DataCell(Text(reg.submittedAt != null && reg.submittedAt!.length >= 10 ? reg.submittedAt!.substring(0, 10) : (reg.createdAt.length >= 10 ? reg.createdAt.substring(0, 10) : '—'))),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          icon: const Icon(Icons.visibility_outlined, size: 18),
                                          tooltip: 'Inspect Registration & KYC',
                                          color: AdminTheme.pine700,
                                          onPressed: () => _inspectGlobalRegistration(reg),
                                        ),
                                        if (reg.status != 'approved')
                                          IconButton(
                                            icon: const Icon(Icons.check_circle_outline, size: 18),
                                            tooltip: 'Approve Global Registration',
                                            color: AdminTheme.success,
                                            onPressed: () => _reviewGlobal(reg.id, 'approve'),
                                          ),
                                        if (reg.status != 'rejected')
                                          IconButton(
                                            icon: const Icon(Icons.cancel_outlined, size: 18),
                                            tooltip: 'Reject Registration',
                                            color: AdminTheme.error,
                                            onPressed: () => _reviewGlobal(reg.id, 'reject'),
                                          ),
                                        IconButton(
                                          icon: const Icon(Icons.help_outline, size: 18),
                                          tooltip: 'Request Information',
                                          color: AdminTheme.warning,
                                          onPressed: () => _reviewGlobal(reg.id, 'request_info'),
                                        ),
                                        if (reg.status == 'approved')
                                          IconButton(
                                            icon: const Icon(Icons.block, size: 18),
                                            tooltip: 'Suspend Vendor',
                                            color: AdminTheme.error,
                                            onPressed: () => _reviewGlobal(reg.id, 'suspend'),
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
      selectedColor: AdminTheme.pine100,
      labelStyle: TextStyle(
        color: isSelected ? AdminTheme.pine800 : AdminTheme.textSecondary,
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
                  ? Center(child: Text(_errorService!, style: const TextStyle(color: AdminTheme.error)))
                  : _serviceApplications.isEmpty
                      ? const EmptyStateView(
                          title: 'No service applications found',
                          message: 'Applications submitted by approved vendors for specific Main Services will appear here.',
                          icon: Icons.assignment_outlined,
                        )
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowColor: WidgetStateProperty.all(AdminTheme.surfaceAlt),
                            columns: const [
                              DataColumn(label: Text('Business Name', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Applicant', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Phone', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Submitted Date', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.bold))),
                            ],
                            rows: _serviceApplications.map((app) {
                              return DataRow(
                                cells: [
                                  DataCell(Text(app.businessName.isEmpty ? '—' : app.businessName, style: const TextStyle(fontWeight: FontWeight.w600))),
                                  DataCell(Text(app.userFullName)),
                                  DataCell(Text(app.userPhone)),
                                  DataCell(AdminBadge(label: app.status.toUpperCase(), status: app.status)),
                                  DataCell(Text(app.createdAt.length >= 10 ? app.createdAt.substring(0, 10) : app.createdAt)),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          icon: const Icon(Icons.visibility_outlined, size: 18),
                                          tooltip: 'Inspect Application & Dynamic Answers',
                                          color: AdminTheme.pine700,
                                          onPressed: () => _inspectServiceApplication(app),
                                        ),
                                        if (app.status == 'pending' || app.status == 'under_review' || app.status == 'info_requested') ...[
                                          IconButton(
                                            icon: const Icon(Icons.check_circle_outline, size: 18),
                                            tooltip: 'Approve Service Qualification',
                                            color: AdminTheme.success,
                                            onPressed: () => _approveService(app),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.cancel_outlined, size: 18),
                                            tooltip: 'Reject Service Qualification',
                                            color: AdminTheme.error,
                                            onPressed: () => _rejectService(app),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.help_outline, size: 18),
                                            tooltip: 'Request Information',
                                            color: AdminTheme.warning,
                                            onPressed: () => _requestInfoService(app),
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
      selectedColor: AdminTheme.pine100,
      labelStyle: TextStyle(
        color: isSelected ? AdminTheme.pine800 : AdminTheme.textSecondary,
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
          child: Row(
            children: [
              _filterChipSuggestions('All', ''),
              const SizedBox(width: 8),
              _filterChipSuggestions('Pending', 'pending'),
              const SizedBox(width: 8),
              _filterChipSuggestions('Approved', 'approved'),
              const SizedBox(width: 8),
              _filterChipSuggestions('Rejected', 'rejected'),
            ],
          ),
        ),
        Expanded(
          child: _isLoadingSuggestions
              ? const Center(child: CircularProgressIndicator())
              : _errorSuggestions != null
                  ? Center(child: Text(_errorSuggestions!, style: const TextStyle(color: AdminTheme.error)))
                  : _suggestions.isEmpty
                      ? const EmptyStateView(
                          title: 'No category suggestions found',
                          message: 'Category suggestions proposed by vendors during onboarding will appear here for review and promotion.',
                          icon: Icons.lightbulb_outline,
                        )
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowColor: WidgetStateProperty.all(AdminTheme.surfaceAlt),
                            columns: const [
                              DataColumn(label: Text('Suggested Name', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Main Service', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Offering Type', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Date', style: TextStyle(fontWeight: FontWeight.bold))),
                              DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.bold))),
                            ],
                            rows: _suggestions.map((sugg) {
                              return DataRow(
                                cells: [
                                  DataCell(
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(sugg.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                                        if (sugg.description != null && sugg.description!.isNotEmpty)
                                          Text(sugg.description!, style: const TextStyle(fontSize: 11, color: AdminTheme.textSecondary)),
                                      ],
                                    ),
                                  ),
                                  DataCell(Text(sugg.mainServiceName ?? sugg.mainServiceId)),
                                  DataCell(Text(sugg.offeringType)),
                                  DataCell(AdminBadge(label: sugg.status.toUpperCase(), status: sugg.status)),
                                  DataCell(Text(sugg.createdAt.length >= 10 ? sugg.createdAt.substring(0, 10) : sugg.createdAt)),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (sugg.status == 'pending') ...[
                                          IconButton(
                                            icon: const Icon(Icons.arrow_upward, size: 18),
                                            tooltip: 'Promote to Platform Taxonomy',
                                            color: AdminTheme.success,
                                            onPressed: () => _approveSuggestion(sugg),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.cancel_outlined, size: 18),
                                            tooltip: 'Reject Suggestion',
                                            color: AdminTheme.error,
                                            onPressed: () => _rejectSuggestion(sugg),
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
      selectedColor: AdminTheme.pine100,
      labelStyle: TextStyle(
        color: isSelected ? AdminTheme.pine800 : AdminTheme.textSecondary,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        fontSize: 12,
      ),
    );
  }
}

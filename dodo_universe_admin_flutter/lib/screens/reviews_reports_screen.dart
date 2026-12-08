import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/api_client.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/admin_badge.dart';
import '../widgets/empty_state_view.dart';

class ReviewsReportsScreen extends StatefulWidget {
  const ReviewsReportsScreen({super.key});

  @override
  State<ReviewsReportsScreen> createState() => _ReviewsReportsScreenState();
}

class _ReviewsReportsScreenState extends State<ReviewsReportsScreen>
    with SingleTickerProviderStateMixin, AdminAutoRefreshMixin {
  final _client = AdminApiClient();
  late TabController _tabController;
  List<Map<String, dynamic>> _reviews = [];
  List<Map<String, dynamic>> _reports = [];
  bool _isLoading = true;
  String? _error;

  @override
  Set<AdminSyncTopic> get syncTopics => const {AdminSyncTopic.reviewsReports};

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadData(silent: silent);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData({bool silent = false}) async {
    if (!silent && _reviews.isEmpty && _reports.isEmpty) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      final results = await Future.wait([
        _client.getReviews(),
        _client.getReports(),
      ]);
      if (mounted) {
        setState(() {
          _reviews = results[0];
          _reports = results[1];
          _error = null;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_reviews.isEmpty && _reports.isEmpty) {
            _error = e.toString().replaceAll('Exception: ', '');
          }
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _moderateReview(String id, String status) async {
    try {
      await _client.moderateReview(id, status);
      AdminSyncService.instance.invalidate(const [
        AdminSyncTopic.reviewsReports,
        AdminSyncTopic.dashboardMetrics,
      ]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Failed: $e'), backgroundColor: AdminTheme.error),
        );
      }
    }
  }

  Future<void> _resolveReport(Map<String, dynamic> rep, String status) async {
    final id = rep['id']?.toString() ?? '';
    if (id.isEmpty) return;
    final notesCtrl =
        TextEditingController(text: rep['resolution_notes']?.toString() ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Update Report (${status.toUpperCase()})'),
        content: TextField(
          controller: notesCtrl,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Resolution Notes'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: AdminTheme.pine700,
                foregroundColor: Colors.white),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _client.updateReport(id,
          status: status, resolutionNotes: notesCtrl.text.trim());
      AdminSyncService.instance.invalidate(const [
        AdminSyncTopic.reviewsReports,
        AdminSyncTopic.dashboardMetrics,
      ]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Failed: $e'), backgroundColor: AdminTheme.error),
        );
      }
    }
  }

  void _exportCSV() {
    final lines = <String>['RecordType,ID,Status,RatingOrSubject,Details'];
    for (final r in _reviews) {
      lines.add(
          'REVIEW,${r['id']},${r['status']},${r['rating']},"${(r['comment'] ?? '').toString().replaceAll('"', '""')}"');
    }
    for (final p in _reports) {
      lines.add(
          'REPORT,${p['id']},${p['status']},"${(p['subject'] ?? '').toString().replaceAll('"', '""')}","${(p['description'] ?? '').toString().replaceAll('"', '""')}"');
    }
    Clipboard.setData(ClipboardData(text: lines.join('\n')));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(
              'Copied ${_reviews.length + _reports.length} rows as CSV (API endpoint: ${_client.getReviewsExportUrl()})')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Reviews & Reports',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: AdminTheme.textPrimary,
                        ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Moderate customer ratings, feedback comments, and user dispute reports',
                    style: TextStyle(
                        color: AdminTheme.textSecondary, fontSize: 13),
                  ),
                ],
              ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.refresh, color: AdminTheme.pine700),
                    onPressed: _loadData,
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _exportCSV,
                    icon: const Icon(Icons.download, size: 16),
                    label: const Text('Export CSV'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AdminTheme.pine700,
                      side: const BorderSide(color: AdminTheme.pine700),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          TabBar(
            controller: _tabController,
            isScrollable: true,
            labelColor: AdminTheme.pine700,
            indicatorColor: AdminTheme.pine700,
            tabs: [
              Tab(text: 'Customer Reviews (${_reviews.length})'),
              Tab(text: 'Dispute & Abuse Reports (${_reports.length})'),
            ],
          ),
          const SizedBox(height: 20),
          if (_isLoading)
            const Center(
                child: Padding(
                    padding: EdgeInsets.all(40),
                    child: CircularProgressIndicator()))
          else if (_error != null)
            Center(
                child: Text('Error: $_error',
                    style: const TextStyle(color: AdminTheme.error)))
          else
            SizedBox(
              height: 550,
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildReviewsTab(),
                  _buildReportsTab(),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildReviewsTab() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AdminTheme.border),
      ),
      child: _reviews.isEmpty
          ? const EmptyStateView(
              title: 'No customer reviews submitted yet',
              message:
                  'Verified reviews and 5-star ratings will appear here for administrative moderation.',
              icon: Icons.star_border,
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _reviews.length,
              separatorBuilder: (_, __) =>
                  const Divider(color: AdminTheme.borderLight),
              itemBuilder: (context, index) {
                final r = _reviews[index];
                final status = r['status']?.toString() ?? 'published';
                final rating = r['rating'] ?? 0;
                final author = (r['author_name']?.toString() ?? '').isNotEmpty
                    ? r['author_name']
                    : r['author_id'];
                return ListTile(
                  title: Text('$author • $rating ★',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(r['comment']?.toString() ?? ''),
                  trailing: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      AdminBadge(label: status.toUpperCase(), status: status),
                      if (status != 'published')
                        TextButton(
                          onPressed: () =>
                              _moderateReview(r['id'].toString(), 'published'),
                          child: const Text('Publish'),
                        ),
                      if (status != 'flagged')
                        TextButton(
                          onPressed: () =>
                              _moderateReview(r['id'].toString(), 'flagged'),
                          child: const Text('Flag'),
                        ),
                      if (status != 'hidden')
                        TextButton(
                          onPressed: () =>
                              _moderateReview(r['id'].toString(), 'hidden'),
                          child: const Text('Hide'),
                        ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  Widget _buildReportsTab() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AdminTheme.border),
      ),
      child: _reports.isEmpty
          ? const EmptyStateView(
              title: 'No complaints or abuse reports',
              message:
                  'Customer and vendor submitted dispute tickets will appear here for investigation.',
              icon: Icons.report_problem_outlined,
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _reports.length,
              separatorBuilder: (_, __) =>
                  const Divider(color: AdminTheme.borderLight),
              itemBuilder: (context, index) {
                final p = _reports[index];
                final status = p['status']?.toString() ?? 'open';
                return ListTile(
                  title: Text(p['subject']?.toString() ?? 'Report',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                      '${p['description'] ?? ''}${(p['resolution_notes']?.toString() ?? '').isNotEmpty ? '\nResolution: ${p['resolution_notes']}' : ''}'),
                  trailing: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      AdminBadge(label: status.toUpperCase(), status: status),
                      if (status != 'resolved')
                        ElevatedButton(
                          onPressed: () => _resolveReport(p, 'resolved'),
                          style: ElevatedButton.styleFrom(
                              backgroundColor: AdminTheme.pine700,
                              foregroundColor: Colors.white),
                          child: const Text('Resolve'),
                        ),
                      if (status == 'open')
                        OutlinedButton(
                          onPressed: () => _resolveReport(p, 'dismissed'),
                          child: const Text('Dismiss'),
                        ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

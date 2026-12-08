import 'package:flutter/foundation.dart';
import '../api_client.dart';
import '../models.dart';

/// Typed refresh topics dedicated to the Admin Flutter application.
enum AdminSyncTopic {
  dashboardMetrics,
  notifications,
  people,
  vendorApplications,
  servicesCategories,
  banners,
  homeSections,
  serviceComponents,
  formBuilder,
  listings,
  orders,
  requestsQuotes,
  payments,
  reviewsReports,
  admins,
  auditLogs,
  settings,
}

/// Independent, lightweight refresh coordinator for the Admin Flutter App.
///
/// Provides:
/// - Typed topic invalidation & dirty-topic version tracking
/// - In-flight request deduplication (`dedup`)
/// - Per-topic cooldown gating for passive lifecycle refreshes
/// - Shared `DashboardMetrics` cache (powering Dashboard, Sidebar badges & Header bell)
class AdminSyncService extends ChangeNotifier {
  static AdminSyncService instance = AdminSyncService();

  static const Duration defaultCooldown = Duration(seconds: 3);

  final DateTime Function() _now;

  AdminSyncService({DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  final Map<AdminSyncTopic, int> _versions = {};
  final Map<AdminSyncTopic, DateTime> _lastRefreshedAt = {};
  final Map<String, Future<dynamic>> _inFlight = {};

  DashboardMetrics? _cachedMetrics;

  int versionOf(AdminSyncTopic topic) => _versions[topic] ?? 0;

  Map<AdminSyncTopic, int> snapshotVersions(Iterable<AdminSyncTopic> topics) {
    return {for (final t in topics) t: versionOf(t)};
  }

  bool hasDirtyTopic(Map<AdminSyncTopic, int> seenVersions) {
    for (final entry in seenVersions.entries) {
      if (versionOf(entry.key) != entry.value) return true;
    }
    return false;
  }

  bool shouldPassiveRefresh(
    AdminSyncTopic topic, {
    Duration cooldown = defaultCooldown,
  }) {
    final last = _lastRefreshedAt[topic];
    if (last == null) return true;
    return _now().difference(last) >= cooldown;
  }

  void markRefreshed(Iterable<AdminSyncTopic> topics) {
    final ts = _now();
    for (final t in topics) {
      _lastRefreshedAt[t] = ts;
    }
  }

  void invalidate(Iterable<AdminSyncTopic> topics) {
    var changed = false;
    for (final t in topics) {
      _versions[t] = (_versions[t] ?? 0) + 1;
      _lastRefreshedAt.remove(t);
      changed = true;
    }
    if (changed) {
      notifyListeners();
    }
  }

  Future<T> dedup<T>(String key, Future<T> Function() loader) {
    final existing = _inFlight[key];
    if (existing != null) {
      return existing as Future<T>;
    }
    final future = loader().whenComplete(() {
      _inFlight.remove(key);
    });
    _inFlight[key] = future;
    return future;
  }

  @visibleForTesting
  int get inFlightCount => _inFlight.length;

  DashboardMetrics? get cachedMetrics => _cachedMetrics;

  int get unreadNotifications => _cachedMetrics?.unreadNotifications ?? 0;

  /// Fetches live Admin DashboardMetrics with in-flight deduplication and cooldown.
  Future<DashboardMetrics> fetchDashboardMetrics(
    AdminApiClient api, {
    bool force = false,
    Duration cooldown = const Duration(seconds: 5),
  }) async {
    if (!force &&
        _cachedMetrics != null &&
        !shouldPassiveRefresh(
          AdminSyncTopic.dashboardMetrics,
          cooldown: cooldown,
        )) {
      return _cachedMetrics!;
    }

    return dedup<DashboardMetrics>('admin_dashboard_metrics', () async {
      final metrics = await api.getDashboardMetrics();
      _cachedMetrics = metrics;
      markRefreshed(const [AdminSyncTopic.dashboardMetrics]);
      notifyListeners();
      return metrics;
    });
  }

  void clearSessionCache() {
    _cachedMetrics = null;
    _lastRefreshedAt.clear();
    _versions.clear();
    _inFlight.clear();
    notifyListeners();
  }
}

import 'package:flutter/foundation.dart';
import '../api/api_client.dart';

/// Typed refresh topics shared across the Customer App and Vendor Portal.
enum SyncTopic {
  addresses,
  notifications,
  profile,
  home,
  catalog,
  orders,
  orderDetail,
  customRequests,
  vendorStatus,
  vendorOverview,
  vendorServices,
  vendorListings,
  vendorCategories,
  vendorOrders,
  vendorWallet,
}

/// Centralized, lightweight refresh coordinator for Customer App & Vendor Portal.
///
/// Provides:
/// - Typed topic invalidation & version tracking (dirty-topic detection)
/// - In-flight request deduplication (`dedup`)
/// - Per-topic cooldown gating for passive lifecycle refreshes
/// - Shared session caches for high-fanout data (addresses, notification summary)
class DataSyncService extends ChangeNotifier {
  static DataSyncService instance = DataSyncService();

  static const Duration defaultCooldown = Duration(seconds: 3);

  final DateTime Function() _now;

  DataSyncService({DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  final Map<SyncTopic, int> _versions = {};
  final Map<SyncTopic, DateTime> _lastRefreshedAt = {};
  final Map<String, Future<dynamic>> _inFlight = {};

  // Shared lightweight session caches
  List<Map<String, dynamic>>? _cachedAddresses;
  Map<String, dynamic>? _cachedNotificationSummary;

  /// Current invalidation version of [topic].
  int versionOf(SyncTopic topic) => _versions[topic] ?? 0;

  /// Snapshot of versions for a set of topics.
  Map<SyncTopic, int> snapshotVersions(Iterable<SyncTopic> topics) {
    return {for (final t in topics) t: versionOf(t)};
  }

  /// Whether any topic in [seenVersions] has been invalidated since the snapshot.
  bool hasDirtyTopic(Map<SyncTopic, int> seenVersions) {
    for (final entry in seenVersions.entries) {
      if (versionOf(entry.key) != entry.value) return true;
    }
    return false;
  }

  /// Returns true if a passive refresh (tab switch, back navigation, app resume)
  /// should run for [topic] given [cooldown].
  bool shouldPassiveRefresh(
    SyncTopic topic, {
    Duration cooldown = defaultCooldown,
  }) {
    final last = _lastRefreshedAt[topic];
    if (last == null) return true;
    return _now().difference(last) >= cooldown;
  }

  /// Marks [topics] as freshly loaded now so passive triggers respect cooldown.
  void markRefreshed(Iterable<SyncTopic> topics) {
    final ts = _now();
    for (final t in topics) {
      _lastRefreshedAt[t] = ts;
    }
  }

  /// Invalidates [topics] after a mutation, clearing their cooldown and notifying
  /// active listeners immediately. Inactive listeners detect the bumped version
  /// as dirty and refresh silently the next time they become visible.
  void invalidate(Iterable<SyncTopic> topics) {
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

  /// Deduplicates concurrent calls sharing the same [key].
  /// All callers awaiting the same [key] receive the single in-flight Future.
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

  /// Number of currently active deduplicated requests (useful for diagnostics/tests).
  @visibleForTesting
  int get inFlightCount => _inFlight.length;

  // ---------------------------------------------------------------------------
  // Shared High-Fanout Session Caches
  // ---------------------------------------------------------------------------

  List<Map<String, dynamic>>? get cachedAddresses =>
      _cachedAddresses == null ? null : List.unmodifiable(_cachedAddresses!);

  Map<String, dynamic>? get defaultAddress {
    final list = _cachedAddresses;
    if (list == null || list.isEmpty) return null;
    for (final a in list) {
      if (a['is_default'] == true) return a;
    }
    return list.first;
  }

  /// Fetches saved customer addresses using in-flight deduplication and cooldown.
  Future<List<Map<String, dynamic>>> fetchAddresses(
    ApiClient api, {
    bool force = false,
    Duration cooldown = const Duration(seconds: 15),
  }) async {
    if (!force &&
        _cachedAddresses != null &&
        !shouldPassiveRefresh(SyncTopic.addresses, cooldown: cooldown)) {
      return List<Map<String, dynamic>>.from(_cachedAddresses!);
    }

    return dedup<List<Map<String, dynamic>>>('customer_addresses', () async {
      final raw = await api.getCustomerAddresses();
      final parsed = raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _cachedAddresses = parsed;
      markRefreshed(const [SyncTopic.addresses]);
      return parsed;
    });
  }

  /// Updates the shared address cache directly after a local mutation without
  /// issuing a redundant GET, and notifies subscribed screens.
  void updateAddressesCache(
    List<Map<String, dynamic>> addresses, {
    bool notify = true,
  }) {
    _cachedAddresses = addresses
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    markRefreshed(const [SyncTopic.addresses]);
    if (notify) {
      _versions[SyncTopic.addresses] = (_versions[SyncTopic.addresses] ?? 0) + 1;
      notifyListeners();
    }
  }

  Map<String, dynamic>? get cachedNotificationSummary =>
      _cachedNotificationSummary == null
          ? null
          : Map<String, dynamic>.from(_cachedNotificationSummary!);

  int get totalUnreadNotifications =>
      (_cachedNotificationSummary?['total_unread'] as num?)?.toInt() ?? 0;

  /// Fetches unified notification summary using in-flight deduplication & cooldown.
  Future<Map<String, dynamic>> fetchNotificationSummary(
    ApiClient api, {
    bool force = false,
    Duration cooldown = const Duration(seconds: 5),
  }) async {
    if (!force &&
        _cachedNotificationSummary != null &&
        !shouldPassiveRefresh(SyncTopic.notifications, cooldown: cooldown)) {
      return Map<String, dynamic>.from(_cachedNotificationSummary!);
    }

    return dedup<Map<String, dynamic>>('notification_summary', () async {
      final raw = await api.getNotificationSummary();
      final parsed = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      _cachedNotificationSummary = parsed;
      markRefreshed(const [SyncTopic.notifications]);
      return parsed;
    });
  }

  /// Clears all cached session state (call on logout or account switch).
  void clearSessionCache() {
    _cachedAddresses = null;
    _cachedNotificationSummary = null;
    _lastRefreshedAt.clear();
    _versions.clear();
    _inFlight.clear();
    notifyListeners();
  }
}

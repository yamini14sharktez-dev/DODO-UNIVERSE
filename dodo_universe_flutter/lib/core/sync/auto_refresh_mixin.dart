import 'dart:async';
import 'package:flutter/material.dart';
import 'data_sync_service.dart';

/// Global [RouteObserver] registered on [MaterialApp.navigatorObservers] so
/// screens automatically detect when they are covered or returned to.
final RouteObserver<ModalRoute<void>> appRouteObserver =
    RouteObserver<ModalRoute<void>>();

/// Lifecycle- and visibility-aware automatic refresh mixin for Customer App
/// and Vendor Portal screens.
///
/// Guarantees:
/// - Automatically refreshes silently on back navigation (`didPopNext`),
///   app foreground resume (`AppLifecycleState.resumed`), tab activation
///   (`setTabVisible(true)`), and matching [SyncTopic] invalidations.
/// - Automatically pauses periodic timers when the app is backgrounded,
///   the route is covered by a pushed screen (`didPushNext`), or the tab is
///   inactive (`setTabVisible(false)`).
/// - Prevents overlapping refreshes with an in-flight guard.
/// - Always passes `silent: true` so existing screen content is never wiped.
class _AutoRefreshLifecycleBridge with WidgetsBindingObserver {
  final ValueChanged<AppLifecycleState> onStateChanged;

  _AutoRefreshLifecycleBridge(this.onStateChanged);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    onStateChanged(state);
  }
}

mixin AutoRefreshMixin<T extends StatefulWidget> on State<T>
    implements RouteAware {
  /// Topics this screen subscribes to for mutation-driven invalidation.
  Set<SyncTopic> get syncTopics => const {};

  /// Optional periodic refresh interval while this screen is actively visible.
  /// Leave `null` for event/lifecycle-only refresh.
  Duration? get autoRefreshInterval => null;

  /// Minimum cooldown between passive refreshes (tab switch, back-nav, resume).
  Duration get passiveRefreshCooldown => DataSyncService.defaultCooldown;

  /// Initial tab visibility (override to `false` for off-screen IndexedStack tabs).
  bool get initialTabVisible => true;

  /// Sync service instance (overridable for tests).
  DataSyncService get syncService => DataSyncService.instance;

  /// Implement this to reload screen data. When [silent] is true, existing UI
  /// content must remain visible (no full-screen loading spinner).
  Future<void> onAutoRefresh({required bool silent});

  bool _isAppResumed = true;
  bool _isRouteVisible = true;
  late bool _isTabVisible;
  bool _isAutoRefreshing = false;
  ModalRoute<void>? _subscribedRoute;
  Timer? _periodicTimer;
  Map<SyncTopic, int> _seenVersions = {};
  late final _AutoRefreshLifecycleBridge _lifecycleBridge;

  /// True only when mounted, app is in foreground, route is top-most, and tab is active.
  bool get isRefreshActive =>
      mounted && _isAppResumed && _isRouteVisible && _isTabVisible;

  @override
  void initState() {
    super.initState();
    _isTabVisible = initialTabVisible;
    _seenVersions = syncService.snapshotVersions(syncTopics);
    _lifecycleBridge = _AutoRefreshLifecycleBridge(_handleAppLifecycleState);
    WidgetsBinding.instance.addObserver(_lifecycleBridge);
    syncService.addListener(_onSyncInvalidated);
    _reconcilePeriodicTimer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && route != _subscribedRoute) {
      if (_subscribedRoute != null) {
        appRouteObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    _stopPeriodicTimer();
    syncService.removeListener(_onSyncInvalidated);
    WidgetsBinding.instance.removeObserver(_lifecycleBridge);
    if (_subscribedRoute != null) {
      appRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    super.dispose();
  }

  /// Call this from parent `IndexedStack` tab containers when tab visibility changes.
  void setTabVisible(bool visible) {
    if (_isTabVisible == visible) return;
    _isTabVisible = visible;
    _reconcilePeriodicTimer();
    if (isRefreshActive) {
      _triggerPassiveRefreshIfNeeded();
    }
  }

  /// Forces an immediate silent refresh if visible, or records dirty state otherwise.
  Future<void> triggerSilentRefresh({bool force = false}) async {
    if (!mounted) return;
    if (_isAutoRefreshing) return;
    if (!force && !isRefreshActive) return;

    _isAutoRefreshing = true;
    try {
      await onAutoRefresh(silent: true);
      if (mounted) {
        _seenVersions = syncService.snapshotVersions(syncTopics);
        syncService.markRefreshed(syncTopics);
      }
    } catch (_) {
      // Errors are handled by the screen's own loader without disrupting cached UI.
    } finally {
      _isAutoRefreshing = false;
    }
  }

  void _onSyncInvalidated() {
    if (!mounted || syncTopics.isEmpty) return;
    if (!syncService.hasDirtyTopic(_seenVersions)) return;
    if (isRefreshActive) {
      triggerSilentRefresh(force: true);
    }
    // If not active, _seenVersions remains older than syncService versions,
    // so the screen will refresh immediately upon returning to visibility.
  }

  void _triggerPassiveRefreshIfNeeded() {
    if (!isRefreshActive) return;
    final hasDirty = syncService.hasDirtyTopic(_seenVersions);
    final pastCooldown = syncTopics.isEmpty ||
        syncTopics.any(
          (t) => syncService.shouldPassiveRefresh(
            t,
            cooldown: passiveRefreshCooldown,
          ),
        );
    if (hasDirty || pastCooldown) {
      triggerSilentRefresh();
    }
  }

  void _reconcilePeriodicTimer() {
    final interval = autoRefreshInterval;
    if (interval == null || !isRefreshActive) {
      _stopPeriodicTimer();
      return;
    }
    if (_periodicTimer != null && _periodicTimer!.isActive) return;
    _periodicTimer = Timer.periodic(interval, (_) {
      if (isRefreshActive) {
        triggerSilentRefresh();
      } else {
        _stopPeriodicTimer();
      }
    });
  }

  void _stopPeriodicTimer() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
  }

  // ---------------------------------------------------------------------------
  // RouteAware callbacks
  // ---------------------------------------------------------------------------

  @override
  void didPush() {
    _isRouteVisible = true;
    _reconcilePeriodicTimer();
  }

  @override
  void didPushNext() {
    _isRouteVisible = false;
    _stopPeriodicTimer();
  }

  @override
  void didPopNext() {
    _isRouteVisible = true;
    _reconcilePeriodicTimer();
    _triggerPassiveRefreshIfNeeded();
  }

  @override
  void didPop() {
    _isRouteVisible = false;
    _stopPeriodicTimer();
  }

  void _handleAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppResumed = true;
      _reconcilePeriodicTimer();
      _triggerPassiveRefreshIfNeeded();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isAppResumed = false;
      _stopPeriodicTimer();
    }
  }
}

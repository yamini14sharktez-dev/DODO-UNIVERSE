import 'dart:async';
import 'package:flutter/material.dart';
import 'admin_sync_service.dart';

/// Global [RouteObserver] for the Admin Flutter App.
final RouteObserver<ModalRoute<void>> adminRouteObserver =
    RouteObserver<ModalRoute<void>>();

class _AdminLifecycleBridge with WidgetsBindingObserver {
  final ValueChanged<AppLifecycleState> onStateChanged;

  _AdminLifecycleBridge(this.onStateChanged);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    onStateChanged(state);
  }
}

/// Lifecycle- and visibility-aware automatic refresh mixin for Admin screens.
///
/// Pauses periodic timers automatically when the app is backgrounded, a route
/// is covered (`didPushNext`), or a module/tab is marked inactive (`setTabVisible(false)`).
/// Always triggers silent refreshes (`silent: true`) so existing data stays visible.
mixin AdminAutoRefreshMixin<T extends StatefulWidget> on State<T>
    implements RouteAware {
  Set<AdminSyncTopic> get syncTopics => const {};

  Duration? get autoRefreshInterval => null;

  Duration get passiveRefreshCooldown => AdminSyncService.defaultCooldown;

  bool get initialTabVisible => true;

  AdminSyncService get syncService => AdminSyncService.instance;

  Future<void> onAutoRefresh({required bool silent});

  bool _isAppResumed = true;
  bool _isRouteVisible = true;
  late bool _isTabVisible;
  bool _isAutoRefreshing = false;
  ModalRoute<void>? _subscribedRoute;
  Timer? _periodicTimer;
  Map<AdminSyncTopic, int> _seenVersions = {};
  late final _AdminLifecycleBridge _lifecycleBridge;

  bool get isRefreshActive =>
      mounted && _isAppResumed && _isRouteVisible && _isTabVisible;

  @override
  void initState() {
    super.initState();
    _isTabVisible = initialTabVisible;
    _seenVersions = syncService.snapshotVersions(syncTopics);
    _lifecycleBridge = _AdminLifecycleBridge(_handleAppLifecycleState);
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
        adminRouteObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      adminRouteObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    _stopPeriodicTimer();
    syncService.removeListener(_onSyncInvalidated);
    WidgetsBinding.instance.removeObserver(_lifecycleBridge);
    if (_subscribedRoute != null) {
      adminRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    super.dispose();
  }

  void setTabVisible(bool visible) {
    if (_isTabVisible == visible) return;
    _isTabVisible = visible;
    _reconcilePeriodicTimer();
    if (isRefreshActive) {
      _triggerPassiveRefreshIfNeeded();
    }
  }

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
      // Handled by screen loader without wiping cached UI.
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

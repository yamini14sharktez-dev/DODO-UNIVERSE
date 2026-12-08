import 'dart:async';
import 'package:dodo_universe_admin/core/models.dart';
import 'package:dodo_universe_admin/core/sync/admin_auto_refresh_mixin.dart';
import 'package:dodo_universe_admin/core/sync/admin_sync_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestAdminScreen extends StatefulWidget {
  final AdminSyncService sync;
  final Set<AdminSyncTopic> topics;
  final Duration? interval;
  final VoidCallback onRefresh;

  const _TestAdminScreen({
    super.key,
    required this.sync,
    required this.topics,
    this.interval,
    required this.onRefresh,
  });

  @override
  State<_TestAdminScreen> createState() => _TestAdminScreenState();
}

class _TestAdminScreenState extends State<_TestAdminScreen>
    with AdminAutoRefreshMixin<_TestAdminScreen> {
  @override
  AdminSyncService get syncService => widget.sync;

  @override
  Set<AdminSyncTopic> get syncTopics => widget.topics;

  @override
  Duration? get autoRefreshInterval => widget.interval;

  @override
  Future<void> onAutoRefresh({required bool silent}) async {
    expect(silent, isTrue);
    widget.onRefresh();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('Admin'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 1 – AdminSyncService & DashboardMetrics', () {
    test('DashboardMetrics parses unread_notifications safely with 0 default',
        () {
      final withCount = DashboardMetrics.fromJson(const {
        'total_people': 10,
        'active_vendors': 3,
        'pending_vendor_applications': 2,
        'total_services': 5,
        'total_categories': 12,
        'total_listings': 20,
        'total_orders': 40,
        'pending_orders': 4,
        'completed_orders': 30,
        'cancelled_orders': 6,
        'pending_quote_requests': 1,
        'unread_notifications': 7,
        'total_payment_volume': 12500.5,
      });
      expect(withCount.unreadNotifications, 7);

      final withoutCount = DashboardMetrics.fromJson(const {});
      expect(withoutCount.unreadNotifications, 0);
    });

    test('deduplicates concurrent calls and tracks dirty topics & cooldown',
        () async {
      var now = DateTime(2026, 12, 7, 10, 0, 0);
      final sync = AdminSyncService(clock: () => now);
      var calls = 0;
      final completer = Completer<int>();

      final f1 = sync.dedup('metrics', () {
        calls++;
        return completer.future;
      });
      final f2 = sync.dedup('metrics', () {
        calls++;
        return completer.future;
      });
      expect(calls, 1);
      completer.complete(42);
      expect(await Future.wait([f1, f2]), [42, 42]);

      final snap = sync.snapshotVersions(const [AdminSyncTopic.listings]);
      sync.markRefreshed(const [AdminSyncTopic.listings]);
      expect(sync.shouldPassiveRefresh(AdminSyncTopic.listings), isFalse);

      sync.invalidate(const [AdminSyncTopic.listings]);
      expect(sync.hasDirtyTopic(snap), isTrue);
      expect(sync.shouldPassiveRefresh(AdminSyncTopic.listings), isTrue);

      now = now.add(const Duration(seconds: 10));
      sync.clearSessionCache();
      expect(sync.cachedMetrics, isNull);
    });

    testWidgets(
        'AdminAutoRefreshMixin pauses polling when backgrounded or tab inactive and refreshes dirty topics on resume',
        (tester) async {
      var now = DateTime(2026, 12, 7, 10, 0, 0);
      final sync = AdminSyncService(clock: () => now);
      sync.markRefreshed(const [AdminSyncTopic.orders]);
      var refreshCount = 0;
      final key = GlobalKey<_TestAdminScreenState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [adminRouteObserver],
          home: _TestAdminScreen(
            key: key,
            sync: sync,
            topics: const {AdminSyncTopic.orders},
            interval: const Duration(seconds: 15),
            onRefresh: () => refreshCount++,
          ),
        ),
      );
      await tester.pump();

      await tester.pump(const Duration(seconds: 15));
      expect(refreshCount, 1);

      // Inactive tab pauses timer & defers invalidation
      key.currentState!.setTabVisible(false);
      await tester.pump(const Duration(seconds: 30));
      sync.invalidate(const [AdminSyncTopic.orders]);
      await tester.pump();
      expect(refreshCount, 1);

      // Reactivating tab triggers immediate silent refresh
      key.currentState!.setTabVisible(true);
      await tester.pump();
      expect(refreshCount, 2);

      // App paused stops timer; app resumed after cooldown triggers silent refresh
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 30));
      expect(refreshCount, 2);

      now = now.add(const Duration(seconds: 20));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(refreshCount, 3);
    });
  });
}

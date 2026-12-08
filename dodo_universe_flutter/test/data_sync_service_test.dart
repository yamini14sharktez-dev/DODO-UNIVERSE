import 'dart:async';
import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/sync/auto_refresh_mixin.dart';
import 'package:dodo_universe/core/sync/data_sync_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _TestRefreshScreen extends StatefulWidget {
  final DataSyncService sync;
  final Set<SyncTopic> topics;
  final Duration? interval;
  final VoidCallback onRefresh;

  const _TestRefreshScreen({
    super.key,
    required this.sync,
    required this.topics,
    this.interval,
    required this.onRefresh,
  });

  @override
  State<_TestRefreshScreen> createState() => _TestRefreshScreenState();
}

class _TestRefreshScreenState extends State<_TestRefreshScreen>
    with AutoRefreshMixin<_TestRefreshScreen> {
  @override
  DataSyncService get syncService => widget.sync;

  @override
  Set<SyncTopic> get syncTopics => widget.topics;

  @override
  Duration? get autoRefreshInterval => widget.interval;

  @override
  Future<void> onAutoRefresh({required bool silent}) async {
    expect(silent, isTrue);
    widget.onRefresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ElevatedButton(
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Pop'),
                  ),
                ),
              ),
            );
          },
          child: const Text('Push'),
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 1 – DataSyncService', () {
    test('deduplicates concurrent in-flight requests for the same key',
        () async {
      final sync = DataSyncService();
      var loaderCalls = 0;
      final completer = Completer<String>();

      final f1 = sync.dedup('key-a', () {
        loaderCalls++;
        return completer.future;
      });
      final f2 = sync.dedup('key-a', () {
        loaderCalls++;
        return completer.future;
      });
      final f3 = sync.dedup('key-a', () {
        loaderCalls++;
        return completer.future;
      });

      expect(loaderCalls, 1);
      expect(sync.inFlightCount, 1);

      completer.complete('ok');
      final results = await Future.wait([f1, f2, f3]);
      expect(results, ['ok', 'ok', 'ok']);
      expect(sync.inFlightCount, 0);
    });

    test(
        'tracks dirty topics, enforces passive cooldown, and clears cooldown on invalidate',
        () {
      var now = DateTime(2026, 12, 7, 10, 0, 0);
      final sync = DataSyncService(clock: () => now);

      final snap = sync.snapshotVersions(const [SyncTopic.orders]);
      expect(sync.hasDirtyTopic(snap), isFalse);
      expect(sync.shouldPassiveRefresh(SyncTopic.orders), isTrue);

      sync.markRefreshed(const [SyncTopic.orders]);
      expect(sync.shouldPassiveRefresh(SyncTopic.orders), isFalse);

      // Advance 2s (within 3s default cooldown) -> still blocked
      now = now.add(const Duration(seconds: 2));
      expect(sync.shouldPassiveRefresh(SyncTopic.orders), isFalse);

      // Advance another 2s (4s total) -> cooldown expired
      now = now.add(const Duration(seconds: 2));
      expect(sync.shouldPassiveRefresh(SyncTopic.orders), isTrue);

      // Mark refreshed then explicitly invalidate -> immediately dirty & bypasses cooldown
      sync.markRefreshed(const [SyncTopic.orders]);
      expect(sync.shouldPassiveRefresh(SyncTopic.orders), isFalse);

      var notified = 0;
      sync.addListener(() => notified++);
      sync.invalidate(const [SyncTopic.orders]);

      expect(notified, 1);
      expect(sync.hasDirtyTopic(snap), isTrue);
      expect(sync.shouldPassiveRefresh(SyncTopic.orders), isTrue);
    });

    test('fetchAddresses shares in-flight call and caches within cooldown',
        () async {
      var now = DateTime(2026, 12, 7, 10, 0, 0);
      final sync = DataSyncService(clock: () => now);
      var httpCalls = 0;

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/customer/addresses') {
            httpCalls++;
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'items': [
                    {
                      'id': 'a1',
                      'label': 'Home',
                      'is_default': true,
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('{"success":true,"data":{}}', 200);
        }),
      );

      // 3 concurrent calls -> 1 HTTP call
      final results = await Future.wait([
        sync.fetchAddresses(api),
        sync.fetchAddresses(api),
        sync.fetchAddresses(api),
      ]);
      expect(httpCalls, 1);
      expect(results.first.length, 1);
      expect(sync.defaultAddress?['id'], 'a1');

      // Immediate subsequent call within cooldown -> served from cache (0 extra HTTP calls)
      final cached = await sync.fetchAddresses(api);
      expect(httpCalls, 1);
      expect(cached.length, 1);

      // Force or invalidate -> fetches fresh
      sync.invalidate(const [SyncTopic.addresses]);
      await sync.fetchAddresses(api);
      expect(httpCalls, 2);

      // clearSessionCache resets everything
      sync.clearSessionCache();
      expect(sync.cachedAddresses, isNull);
    });
  });

  group('Phase 1 – AutoRefreshMixin Lifecycle & Visibility', () {
    testWidgets(
        'pauses periodic polling when route is covered, tab is inactive, or app is backgrounded, and refreshes dirty topics on return',
        (tester) async {
      var now = DateTime(2026, 12, 7, 10, 0, 0);
      final sync = DataSyncService(clock: () => now);
      sync.markRefreshed(const [SyncTopic.orders]);
      var refreshCount = 0;
      final key = GlobalKey<_TestRefreshScreenState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [appRouteObserver],
          home: _TestRefreshScreen(
            key: key,
            sync: sync,
            topics: const {SyncTopic.orders},
            interval: const Duration(seconds: 10),
            onRefresh: () => refreshCount++,
          ),
        ),
      );
      await tester.pump();

      // 1. Periodic tick fires while active
      await tester.pump(const Duration(seconds: 10));
      expect(refreshCount, 1);

      // 2. Push another route -> covered (didPushNext) -> polling pauses
      await tester.tap(find.text('Push'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 25));
      expect(refreshCount, 1);

      // 3. Invalidate while covered -> does NOT refresh while hidden
      sync.invalidate(const [SyncTopic.orders]);
      await tester.pump();
      expect(refreshCount, 1);

      // 4. Pop back (didPopNext) -> dirty topic triggers immediate silent refresh!
      await tester.tap(find.text('Pop'));
      await tester.pumpAndSettle();
      expect(refreshCount, 2);

      // 5. Deactivate IndexedStack tab -> polling pauses & invalidation defers
      key.currentState!.setTabVisible(false);
      await tester.pump(const Duration(seconds: 25));
      sync.invalidate(const [SyncTopic.orders]);
      await tester.pump();
      expect(refreshCount, 2);

      // 6. Reactivate tab -> immediate silent refresh for dirty topic
      key.currentState!.setTabVisible(true);
      await tester.pump();
      expect(refreshCount, 3);

      // 7. Background app -> polling pauses
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 25));
      expect(refreshCount, 3);

      // 8. Resume app after cooldown -> refreshes silently
      now = now.add(const Duration(seconds: 30));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(refreshCount, 4);
    });
  });

  group('Phase 1 – ApiClient Concurrent 401 Token Refresh', () {
    test('shares single refresh request across simultaneous 401 responses',
        () async {
      var refreshCalls = 0;
      var accessToken = 'expired-token';

      final api = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.url.path == '/api/v1/auth/refresh') {
            refreshCalls++;
            await Future<void>.delayed(const Duration(milliseconds: 30));
            accessToken = 'fresh-token';
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'tokens': {
                    'access_token': 'fresh-token',
                    'refresh_token': 'fresh-refresh',
                  },
                },
              }),
              200,
            );
          }

          if (req.headers['Authorization'] != 'Bearer $accessToken' ||
              accessToken == 'expired-token') {
            return http.Response(
              jsonEncode({'success': false, 'message': 'token expired'}),
              401,
            );
          }

          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'path': req.url.path},
            }),
            200,
          );
        }),
      );

      api.setTokens(
          accessToken: 'expired-token', refreshToken: 'valid-refresh');

      // Fire 3 concurrent requests while access token is expired
      final results = await Future.wait([
        api.get('/api/v1/orders/buying'),
        api.get('/api/v1/notifications/summary'),
        api.get('/api/v1/customer/addresses'),
      ]);

      expect(refreshCalls, 1);
      expect(results[0]['path'], '/api/v1/orders/buying');
      expect(results[1]['path'], '/api/v1/notifications/summary');
      expect(results[2]['path'], '/api/v1/customer/addresses');
    });
  });
}

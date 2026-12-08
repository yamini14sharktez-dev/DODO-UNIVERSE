import 'dart:async';
import 'dart:convert';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/sync/data_sync_service.dart';
import 'package:dodo_universe/core/widgets/header_location_and_search.dart';
import 'package:dodo_universe/screens/account/account_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() {
    DataSyncService.instance = DataSyncService();
  });

  group('Customer Address Flow', () {
    test('getCustomerAddresses unwraps {"items": [...]} envelope', () async {
      final client = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          expect(req.url.path, '/api/v1/customer/addresses');
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'items': [
                  {
                    'id': 'addr-1',
                    'label': 'Home',
                    'full_address': 'Plot 42, Jubilee Hills, Hyderabad, 500033',
                    'city': 'Hyderabad',
                    'postal_code': '500033',
                    'is_default': true,
                  }
                ],
              },
            }),
            200,
          );
        }),
      );

      final list = await client.getCustomerAddresses();
      expect(list, hasLength(1));
      expect(list.first['id'], 'addr-1');
      expect(list.first['label'], 'Home');
    });

    test('buildCustomerAddressPayload validates inputs & prevents edit bloat',
        () {
      expect(
        () => ApiClient.buildCustomerAddressPayload(
          label: 'Home',
          line1: '',
          city: 'Hyderabad',
          postalCode: '500033',
          isDefault: true,
        ),
        throwsFormatException,
      );

      final edited = ApiClient.buildCustomerAddressPayload(
        label: 'Work',
        line1: 'Plot 42, Jubilee Hills, Hyderabad, 500033',
        city: 'Hyderabad',
        postalCode: '500033',
        latitude: 17.43,
        longitude: 78.41,
        isDefault: false,
        existingFullAddress: 'Plot 42, Jubilee Hills, Hyderabad, 500033',
      );
      expect(
          edited['full_address'], 'Plot 42, Jubilee Hills, Hyderabad, 500033');
      expect(edited['latitude'], 17.43);

      final invalidCoords = ApiClient.buildCustomerAddressPayload(
        label: 'Home',
        line1: 'Line 1',
        city: 'City',
        postalCode: '500001',
        latitude: 200.0,
        longitude: 78.0,
        isDefault: true,
      );
      expect(invalidCoords.containsKey('latitude'), isFalse);
      expect(invalidCoords.containsKey('longitude'), isFalse);
    });

    testWidgets(
        'SavedAddressSelectorSheet reloads, prevents duplicate save, and switches default',
        (tester) async {
      final serverAddresses = <Map<String, dynamic>>[
        {
          'id': 'addr-work',
          'label': 'Work',
          'full_address': 'HITEC City, Hyderabad, 500081',
          'city': 'Hyderabad',
          'postal_code': '500081',
          'is_default': true,
        },
      ];
      int postCount = 0;
      int setDefaultCount = 0;
      final postGate = Completer<void>();

      final apiClient = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.method == 'GET' &&
              req.url.path == '/api/v1/customer/addresses') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {'items': serverAddresses}
              }),
              200,
            );
          }
          if (req.method == 'POST' &&
              req.url.path == '/api/v1/customer/addresses') {
            postCount++;
            await postGate.future;
            final payload = jsonDecode(req.body) as Map<String, dynamic>;
            for (final a in serverAddresses) {
              a['is_default'] = false;
            }
            final created = {
              'id': 'addr-home',
              'label': payload['label'],
              'full_address': payload['full_address'],
              'city': payload['city'],
              'postal_code': payload['postal_code'],
              'is_default': true,
            };
            serverAddresses.insert(0, created);
            return http.Response(
              jsonEncode({'success': true, 'data': created}),
              201,
            );
          }
          if (req.method == 'PUT' && req.url.path.endsWith('/default')) {
            setDefaultCount++;
            final id = req.url.path.split('/')[5];
            for (final a in serverAddresses) {
              a['is_default'] = a['id'] == id;
            }
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {'updated': true}
              }),
              200,
            );
          }
          return http.Response('{"error":{"message":"Not found"}}', 404);
        }),
      );

      List<Map<String, dynamic>> synced = [];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => SavedAddressSelectorSheet(
                      apiClient: apiClient,
                      initialAddresses: const [],
                      selectedAddressId: null,
                      onAddressesUpdated: (list) => synced = list,
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Reloaded existing saved address from backend on sheet open.
      expect(find.text('Work'), findsOneWidget);
      expect(synced.length, 1);

      // Switch to add form & submit twice rapidly while in-flight.
      await tester.tap(find.text('Add New Address'));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextField, 'Address Line 1 *'), 'Plot 10');
      await tester.enterText(
          find.widgetWithText(TextField, 'City *'), 'Hyderabad');
      await tester.enterText(
          find.widgetWithText(TextField, 'Postal Code *'), '500033');

      final saveBtn = find.text('Save & Use Address');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pump();
      // Button is disabled while busy, second tap cannot trigger duplicate POST.
      expect(postCount, 1);

      postGate.complete();
      await tester.pumpAndSettle();

      expect(postCount, 1);
      expect(synced.length, 2);
      expect(synced.first['label'], 'Home');

      // Re-open the selector sheet (simulating reopening/persistence) & switch default.
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      expect(setDefaultCount, 1);
      expect(postCount, 1);
      expect(synced.firstWhere((a) => a['id'] == 'addr-work')['is_default'],
          isTrue);
    });

    testWidgets(
        'SavedAddressesCard displays backend error instead of false success',
        (tester) async {
      final apiClient = ApiClient(
        baseUrl: 'http://localhost:8080',
        tokenStorage: InMemoryTokenStorage(),
        httpClient: MockClient((req) async {
          if (req.method == 'GET') {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {'items': []}
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'success': false,
              'error': {
                'code': 'VALIDATION_ERROR',
                'message': 'DB rejected row'
              }
            }),
            400,
          );
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SavedAddressesCard(apiClient: apiClient),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Address').first);
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(
              TextField, 'Address Line 1 (Street/Plot/Building) *'),
          'Line 1');
      await tester.enterText(
          find.widgetWithText(TextField, 'City *'), 'Hyderabad');
      await tester.enterText(
          find.widgetWithText(TextField, 'Postal Code *'), '500081');

      await tester.tap(find.widgetWithText(ElevatedButton, 'Add Address').last);
      await tester.pumpAndSettle();

      expect(find.textContaining('DB rejected row'), findsOneWidget);
      expect(find.text('Address added!'), findsNothing);
    });
  });
}

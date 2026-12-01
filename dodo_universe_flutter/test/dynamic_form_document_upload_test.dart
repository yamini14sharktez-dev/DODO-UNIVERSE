import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/screens/provider/dynamic_form_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  ApiClient buildMockApiClient({
    required Future<http.Response> Function(http.Request request) onUpload,
  }) {
    final mockHttp = MockClient((request) async {
      if (request.url.path.endsWith('/form')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'title': 'Service Qualification Form',
              'description': 'Upload required documents',
              'version': 1,
              'schema': {
                'fields': [
                  {
                    'id': 'trade_license',
                    'type': 'file_upload',
                    'label': 'Trade License',
                    'required': true,
                    'placeholder': 'Upload Trade License (PDF / JPG / PNG)',
                  },
                  {
                    'id': 'gst_cert',
                    'type': 'file_upload',
                    'label': 'GST Certificate',
                    'required': false,
                    'placeholder': 'Upload GST Certificate',
                  },
                ],
              },
            },
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/permitted-components')) {
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {'items': []}
            }),
            200);
      }
      if (request.url.path.endsWith('/api/v1/vendor/documents/upload')) {
        return await onUpload(request);
      }
      return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
    });

    return ApiClient(
      baseUrl: 'http://localhost:8080',
      httpClient: mockHttp,
      tokenStorage: InMemoryTokenStorage(),
    );
  }

  Widget wrapScreen({
    required ApiClient apiClient,
    required DocumentFilePicker picker,
    Map<String, dynamic>? existingApplication,
  }) {
    return MaterialApp(
      home: DynamicFormScreen(
        service: const {'id': 'svc-1', 'name': 'Construction Materials'},
        existingApplication: existingApplication,
        onSubmitted: () {},
        apiClient: apiClient,
        documentPicker: picker,
      ),
    );
  }

  group('DynamicFormScreen Document Upload', () {
    testWidgets('cancelling file picker does not attach or mark field uploaded',
        (tester) async {
      var uploadCalls = 0;
      final api = buildMockApiClient(onUpload: (req) async {
        uploadCalls++;
        return http.Response('{}', 200);
      });

      await tester.pumpWidget(wrapScreen(
        apiClient: api,
        picker: (_) async => null, // Simulate user cancelling picker
      ));
      await tester.pumpAndSettle();

      expect(find.text('Upload'), findsNWidgets(2));
      expect(find.text('Document verified and queued for submission'),
          findsNothing);

      await tester.tap(find.text('Upload').first);
      await tester.pumpAndSettle();

      expect(uploadCalls, 0);
      expect(find.text('Document verified and queued for submission'),
          findsNothing);
      expect(find.text('Replace'), findsNothing);
      expect(find.textContaining('Attached:'), findsNothing);
    });

    testWidgets(
        'selecting valid PDF uploads to backend and updates only that field',
        (tester) async {
      var uploadCalls = 0;
      final api = buildMockApiClient(onUpload: (req) async {
        uploadCalls++;
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'document_id': 'doc-123',
              'doc_type': 'trade_license',
              'filename': 'my_trade_license.pdf',
              'vault_path': 'vault/user-1/trade_license_doc123.pdf',
              'uploaded_at': '2026-11-30T12:00:00Z',
            },
          }),
          200,
        );
      });

      await tester.pumpWidget(wrapScreen(
        apiClient: api,
        picker: (_) async => PickedDocumentFile(
          name: 'my_trade_license.pdf',
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          size: 4,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Upload').first);
      await tester.pumpAndSettle();

      expect(uploadCalls, 1);
      expect(find.text('Attached: my_trade_license.pdf'), findsOneWidget);
      expect(find.text('Document verified and queued for submission'),
          findsOneWidget);
      expect(find.text('Replace'), findsOneWidget);
      // Second field remains un-uploaded
      expect(find.text('Upload'), findsOneWidget);
    });

    testWidgets(
        'selecting invalid file type shows error and does not mark uploaded',
        (tester) async {
      var uploadCalls = 0;
      final api = buildMockApiClient(onUpload: (req) async {
        uploadCalls++;
        return http.Response('{}', 200);
      });

      await tester.pumpWidget(wrapScreen(
        apiClient: api,
        picker: (_) async => PickedDocumentFile(
          name: 'malware.exe',
          bytes: Uint8List.fromList([1, 2, 3]),
          size: 3,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Upload').first);
      await tester.pumpAndSettle();

      expect(uploadCalls, 0);
      expect(find.text('Document verified and queued for submission'),
          findsNothing);
      expect(find.textContaining('Unsupported file type'), findsWidgets);
    });

    testWidgets('backend upload failure shows error and does not mark uploaded',
        (tester) async {
      var uploadCalls = 0;
      final api = buildMockApiClient(onUpload: (req) async {
        uploadCalls++;
        return http.Response(
          jsonEncode({
            'success': false,
            'error': {
              'code': 'UPLOAD_FAILED',
              'message': 'Storage unavailable'
            },
          }),
          500,
        );
      });

      await tester.pumpWidget(wrapScreen(
        apiClient: api,
        picker: (_) async => PickedDocumentFile(
          name: 'license.pdf',
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          size: 4,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Upload').first);
      await tester.pumpAndSettle();

      expect(uploadCalls, 1);
      expect(find.text('Document verified and queued for submission'),
          findsNothing);
      expect(find.text('Replace'), findsNothing);
      expect(find.text('Storage unavailable'), findsOneWidget);
    });

    testWidgets(
        'replacing uploaded document keeps old on cancel and updates on success',
        (tester) async {
      var pickCount = 0;
      final api = buildMockApiClient(onUpload: (req) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'document_id': 'doc-$pickCount',
              'doc_type': 'trade_license',
              'filename': pickCount == 1 ? 'first.pdf' : 'second.pdf',
              'vault_path': 'vault/user-1/trade_license_$pickCount.pdf',
              'uploaded_at': '2026-11-30T12:00:00Z',
            },
          }),
          200,
        );
      });

      await tester.pumpWidget(wrapScreen(
        apiClient: api,
        picker: (_) async {
          pickCount++;
          if (pickCount == 1) {
            return PickedDocumentFile(
              name: 'first.pdf',
              bytes: Uint8List.fromList([1, 2, 3]),
              size: 3,
            );
          }
          if (pickCount == 2) {
            // Cancel on replace
            return null;
          }
          return PickedDocumentFile(
            name: 'second.pdf',
            bytes: Uint8List.fromList([4, 5, 6]),
            size: 3,
          );
        },
      ));
      await tester.pumpAndSettle();

      // First upload
      await tester.tap(find.text('Upload').first);
      await tester.pumpAndSettle();
      expect(find.text('Attached: first.pdf'), findsOneWidget);

      // Replace and cancel -> first.pdf stays
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      expect(find.text('Attached: first.pdf'), findsOneWidget);

      // Replace and select second.pdf -> updates to second.pdf
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      expect(find.text('Attached: second.pdf'), findsOneWidget);
      expect(find.text('Attached: first.pdf'), findsNothing);
    });

    testWidgets('draft restoration only shows genuinely saved documents',
        (tester) async {
      final api =
          buildMockApiClient(onUpload: (req) async => http.Response('{}', 200));

      await tester.pumpWidget(wrapScreen(
        apiClient: api,
        picker: (_) async => null,
        existingApplication: {
          'status': 'draft',
          'submitted_data': {
            'trade_license': 'vault/user-1/saved_license.pdf',
          },
          'documents': [
            {
              'doc_type': 'trade_license',
              'vault_path': 'vault/user-1/saved_license.pdf',
              'filename': 'saved_license.pdf',
            },
          ],
        },
      ));
      await tester.pumpAndSettle();

      expect(find.text('Attached: saved_license.pdf'), findsOneWidget);
      expect(find.text('Replace'), findsOneWidget);
      // Unuploaded field still shows Upload
      expect(find.text('Upload'), findsOneWidget);
    });
  });
}

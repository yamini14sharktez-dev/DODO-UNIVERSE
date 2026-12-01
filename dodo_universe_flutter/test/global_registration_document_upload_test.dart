import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dodo_universe/core/api/api_client.dart';
import 'package:dodo_universe/core/widgets/document_upload_field.dart';
import 'package:dodo_universe/screens/provider/global_registration_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  ApiClient buildMockApiClient({
    required Future<http.Response> Function(http.Request request) onUpload,
    void Function(Map<String, dynamic> submittedPayload)? onSubmit,
  }) {
    final mockHttp = MockClient((request) async {
      if (request.url.path == '/api/v1/vendor/global-form') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'id': 'global-form-1',
              'form_type': 'global_vendor_registration',
              'title': 'Vendor Registration Form',
              'version': 1,
              'schema': {
                'fields': [
                  {
                    'id': 'legal_name',
                    'type': 'text',
                    'label': 'Legal Name',
                    'required': true,
                  },
                  {
                    'id': 'business_name',
                    'type': 'text',
                    'label': 'Business Name',
                    'required': true,
                  },
                  {
                    'id': 'kyc_document',
                    'type': 'file_upload',
                    'label': 'Business KYC Document',
                    'required': true,
                    'placeholder': 'Upload KYC PDF',
                  },
                ],
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (request.url.path == '/api/v1/vendor/documents/upload') {
        return await onUpload(request);
      }
      if (request.url.path == '/api/v1/vendor/global-register/submit') {
        if (onSubmit != null) {
          onSubmit(jsonDecode(request.body) as Map<String, dynamic>);
        }
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {'status': 'pending'}
            }),
            200);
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
    Map<String, dynamic>? initialData,
  }) {
    return MaterialApp(
      home: GlobalRegistrationScreen(
        initialData: initialData,
        onSaved: () {},
        apiClient: apiClient,
        documentPicker: picker,
      ),
    );
  }

  group('GlobalRegistrationScreen Real Document Upload', () {
    testWidgets('cancelling file picker does not attach or call upload API',
        (tester) async {
      var uploadCalls = 0;
      final api = buildMockApiClient(onUpload: (_) async {
        uploadCalls++;
        return http.Response('{}', 200);
      });

      await tester.pumpWidget(wrapScreen(
        apiClient: api,
        picker: (_) async => null,
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Upload'));
      await tester.tap(find.text('Upload'));
      await tester.pumpAndSettle();

      expect(uploadCalls, 0);
      expect(find.textContaining('Attached:'), findsNothing);
      expect(find.text('Upload'), findsOneWidget);
    });

    testWidgets('cancelling in-flight upload ignores late response',
        (tester) async {
      final completer = Completer<http.Response>();
      final api = buildMockApiClient(onUpload: (_) => completer.future);

      await tester.pumpWidget(wrapScreen(
        apiClient: api,
        picker: (_) async => PickedDocumentFile(
          name: 'slow_kyc.pdf',
          bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2d]),
          size: 5,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Upload'));
      await tester.tap(find.text('Upload'));
      await tester.pump();

      expect(find.text('Uploading document...'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();

      completer.complete(http.Response(
        jsonEncode({
          'success': true,
          'data': {
            'document_id': 'doc-late',
            'doc_type': 'kyc_document',
            'filename': 'slow_kyc.pdf',
            'vault_path': 'vault/u1/kyc_late.pdf',
          },
        }),
        200,
      ));
      await tester.pumpAndSettle();

      expect(find.text('Upload cancelled.'), findsOneWidget);
      expect(find.textContaining('Attached:'), findsNothing);
    });

    testWidgets(
        'failed upload shows error and submit does not inject fake kyc_verified.pdf',
        (tester) async {
      Map<String, dynamic>? submitted;
      final api = buildMockApiClient(
        onUpload: (_) async => http.Response(
          jsonEncode({
            'success': false,
            'error': {'message': 'Storage unavailable'}
          }),
          500,
        ),
        onSubmit: (payload) => submitted = payload,
      );

      await tester.pumpWidget(wrapScreen(
        apiClient: api,
        picker: (_) async => PickedDocumentFile(
          name: 'kyc.pdf',
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          size: 4,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Upload'));
      await tester.tap(find.text('Upload'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Attached:'), findsNothing);
      expect(find.text('Storage unavailable'), findsOneWidget);

      // Fill required text fields and attempt submit
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Acme Legal');
      await tester.enterText(fields.at(1), 'Acme Trade');
      await tester.ensureVisible(find.text('Submit Application'));
      await tester.tap(find.text('Submit Application'));
      await tester.pumpAndSettle();

      expect(submitted, isNull);
      expect(
          find.textContaining(
              'Mandatory: Please upload "Business KYC Document"'),
          findsOneWidget);
    });

    testWidgets(
        'successful upload, replacement (with failed replacement preservation), and removal',
        (tester) async {
      var attempt = 0;
      final api = buildMockApiClient(
        onUpload: (_) async {
          attempt++;
          if (attempt == 1) {
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'document_id': 'doc-1',
                  'doc_type': 'kyc_document',
                  'filename': 'first_kyc.pdf',
                  'vault_path': 'vault/u1/kyc_1.pdf',
                },
              }),
              200,
            );
          }
          if (attempt == 2) {
            return http.Response(
              jsonEncode({
                'success': false,
                'error': {'message': 'Temporary network failure'}
              }),
              500,
            );
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'document_id': 'doc-2',
                'doc_type': 'kyc_document',
                'filename': 'second_kyc.pdf',
                'vault_path': 'vault/u1/kyc_2.pdf',
              },
            }),
            200,
          );
        },
      );

      var pickCount = 0;
      await tester.pumpWidget(wrapScreen(
        apiClient: api,
        picker: (_) async {
          pickCount++;
          return PickedDocumentFile(
            name: pickCount == 1 ? 'first_kyc.pdf' : 'second_kyc.pdf',
            bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46]),
            size: 4,
          );
        },
      ));
      await tester.pumpAndSettle();

      // 1. Successful upload
      await tester.ensureVisible(find.text('Upload'));
      await tester.tap(find.text('Upload'));
      await tester.pumpAndSettle();
      expect(find.text('Attached: first_kyc.pdf'), findsOneWidget);
      expect(find.text('Replace'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);

      // 2. Failed replacement preserves first_kyc.pdf
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      expect(find.text('Attached: first_kyc.pdf'), findsOneWidget);
      expect(find.text('Temporary network failure'), findsOneWidget);

      // 3. Successful replacement updates to second_kyc.pdf
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      expect(find.text('Attached: second_kyc.pdf'), findsOneWidget);
      expect(find.text('Attached: first_kyc.pdf'), findsNothing);

      // 4. Removal clears document
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Attached:'), findsNothing);
      expect(find.text('Upload'), findsOneWidget);
    });

    testWidgets('restores previously uploaded documents from initialData',
        (tester) async {
      final api =
          buildMockApiClient(onUpload: (_) async => http.Response('{}', 200));
      await tester.pumpWidget(wrapScreen(
        apiClient: api,
        picker: (_) async => null,
        initialData: {
          'legal_name': 'Saved Legal',
          'business_name': 'Saved Biz',
          'documents': [
            {
              'document_id': 'doc-saved',
              'doc_type': 'kyc_document',
              'filename': 'restored_kyc.pdf',
              'vault_path': 'vault/u1/restored_kyc.pdf',
              'url': 'vault/u1/restored_kyc.pdf',
            }
          ],
        },
      ));
      await tester.pumpAndSettle();

      expect(find.text('Attached: restored_kyc.pdf'), findsOneWidget);
      expect(find.text('Replace'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);
    });
  });
}

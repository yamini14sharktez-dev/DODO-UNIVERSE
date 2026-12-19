import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodo_universe_admin/core/api_client.dart';
import 'package:dodo_universe_admin/core/models.dart';
import 'package:dodo_universe_admin/screens/vendor_applications_screen.dart';

class _FakeAdminApiClient implements AdminApiClient {
  final List<GlobalVendorRegistrationItem> registrations;
  final Future<String> Function(String vaultPath) onGetSignedUrl;

  _FakeAdminApiClient({
    required this.registrations,
    required this.onGetSignedUrl,
  });

  @override
  Future<List<GlobalVendorRegistrationItem>> getGlobalVendorRegistrations({
    String status = '',
    int limit = 20,
    int offset = 0,
  }) async {
    return registrations;
  }

  @override
  Future<List<VendorApplicationItem>> getVendorApplications({
    String status = '',
    int limit = 20,
    int offset = 0,
  }) async {
    return const [];
  }

  @override
  Future<List<VendorCategorySuggestionItem>> getCategorySuggestions({
    String status = '',
    int limit = 20,
    int offset = 0,
  }) async {
    return const [];
  }

  @override
  Future<String> getDocumentSignedUrl(String vaultPath) =>
      onGetSignedUrl(vaultPath);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

GlobalVendorRegistrationItem _sampleRegistration({
  required List<dynamic> documents,
}) {
  return GlobalVendorRegistrationItem(
    id: 'reg-1',
    userId: 'user-1',
    userFullName: 'Alice Vendor',
    userPhone: '9876543210',
    userEmail: 'alice@vendor.test',
    legalName: 'Alice Enterprises Pvt Ltd',
    businessName: 'Alice Supplies',
    businessType: 'private_limited',
    businessAddress: const {'city': 'Hyderabad'},
    operatingLocations: const ['Hyderabad'],
    contactPhone: '9876543210',
    contactEmail: 'alice@vendor.test',
    documents: documents,
    formVersion: 1,
    status: 'pending',
    createdAt: '2026-12-01T00:00:00Z',
  );
}

void main() {
  group('VendorApplicationsScreen Admin PDF & Document Preview', () {
    testWidgets(
      'PDF document exposes Open PDF and Download PDF actions and refreshes expired signed URLs',
      (tester) async {
        var signedUrlCalls = 0;
        String? openedUrl;
        String? downloadedUrl;
        String? downloadedFilename;

        final client = _FakeAdminApiClient(
          registrations: [
            _sampleRegistration(
              documents: const [
                {
                  'doc_type': 'kyc_document',
                  'label': 'KYC Certificate',
                  'filename': 'kyc_certificate.pdf',
                  'vault_path': 'vault/user-1/kyc_1234.pdf',
                },
              ],
            ),
          ],
          onGetSignedUrl: (vaultPath) async {
            signedUrlCalls++;
            return 'https://example.supabase.co/storage/v1/object/sign/vendor-documents/$vaultPath?token=t$signedUrlCalls';
          },
        );

        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VendorApplicationsScreen(
                apiClient: client,
                signedUrlRefreshThreshold: Duration.zero,
                documentOpener: (url) {
                  openedUrl = url;
                  return true;
                },
                documentDownloader: (url, filename) {
                  downloadedUrl = url;
                  downloadedFilename = filename;
                  return true;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open registration detail dialog
        await tester
            .ensureVisible(find.byTooltip('Inspect Registration & KYC'));
        await tester.tap(find.byTooltip('Inspect Registration & KYC'));
        await tester.pumpAndSettle();

        // Tap Preview on the PDF document
        await tester.ensureVisible(find.text('Preview'));
        await tester.ensureVisible(find.text('Preview'));
        await tester.tap(find.text('Preview'));
        await tester.pumpAndSettle();

        expect(signedUrlCalls, 1);
        expect(find.text('Open PDF'), findsOneWidget);
        expect(find.text('Download PDF'), findsOneWidget);

        // Because signedUrlRefreshThreshold is Duration.zero, clicking Open PDF refreshes link
        await tester.tap(find.text('Open PDF'));
        await tester.pumpAndSettle();
        expect(signedUrlCalls, 2);
        expect(openedUrl, contains('token=t2'));

        // Clicking Download PDF refreshes link again and passes filename
        await tester.tap(find.text('Download PDF'));
        await tester.pumpAndSettle();
        expect(signedUrlCalls, 3);
        expect(downloadedUrl, contains('token=t3'));
        expect(downloadedFilename, 'kyc_certificate.pdf');
      },
    );

    testWidgets(
      'missing legacy document shows graceful error without opening broken dialog',
      (tester) async {
        final client = _FakeAdminApiClient(
          registrations: [
            _sampleRegistration(
              documents: const [
                {
                  'doc_type': 'kyc_document',
                  'filename': 'kyc_verified.pdf',
                  'vault_path': 'vault/kyc_verified.pdf',
                },
              ],
            ),
          ],
          onGetSignedUrl: (_) async =>
              throw Exception('404: document not found in storage'),
        );

        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VendorApplicationsScreen(apiClient: client),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester
            .ensureVisible(find.byTooltip('Inspect Registration & KYC'));
        await tester.tap(find.byTooltip('Inspect Registration & KYC'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Preview'));
        await tester.tap(find.text('Preview'));
        await tester.pumpAndSettle();

        expect(find.textContaining('Document unavailable:'), findsOneWidget);
        expect(find.text('Open PDF'), findsNothing);
      },
    );

    testWidgets(
      'image document preserves inline Image.network preview',
      (tester) async {
        final client = _FakeAdminApiClient(
          registrations: [
            _sampleRegistration(
              documents: const [
                {
                  'doc_type': 'shop_photo',
                  'filename': 'storefront.png',
                  'vault_path': 'vault/user-1/shop_1234.png',
                },
              ],
            ),
          ],
          onGetSignedUrl: (vaultPath) async =>
              'https://example.supabase.co/storage/v1/object/sign/vendor-documents/$vaultPath?token=img1',
        );

        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VendorApplicationsScreen(apiClient: client),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester
            .ensureVisible(find.byTooltip('Inspect Registration & KYC'));
        await tester.tap(find.byTooltip('Inspect Registration & KYC'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Preview'));
        await tester.tap(find.text('Preview'));
        await tester.pumpAndSettle();

        expect(find.byType(Image), findsOneWidget);
        expect(find.text('Open PDF'), findsNothing);
        expect(find.text('Download PDF'), findsNothing);
      },
    );
  });
}

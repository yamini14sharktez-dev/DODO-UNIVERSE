import 'document_launcher_stub.dart'
    if (dart.library.html) 'document_launcher_web.dart' as impl;

/// Opens a short-lived signed document URL in a new browser tab/window when supported.
bool openDocumentUrl(String url) => impl.openDocumentUrl(url);

/// Triggers a browser download for a short-lived signed document URL when supported.
bool downloadDocumentUrl(String url, String filename) =>
    impl.downloadDocumentUrl(url, filename);

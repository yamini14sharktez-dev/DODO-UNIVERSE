// ignore: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

bool openDocumentUrl(String url) {
  html.window.open(url, '_blank');
  return true;
}

bool downloadDocumentUrl(String url, String filename) {
  String targetUrl = url;
  final parsed = Uri.tryParse(url);
  if (parsed != null && parsed.path.contains('/storage/v1/object/sign/')) {
    final qp = Map<String, String>.from(parsed.queryParameters);
    qp['download'] = filename;
    targetUrl = parsed.replace(queryParameters: qp).toString();
  }
  final anchor = html.AnchorElement(href: targetUrl)
    ..setAttribute('download', filename)
    ..target = '_blank'
    ..style.display = 'none';
  html.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  return true;
}

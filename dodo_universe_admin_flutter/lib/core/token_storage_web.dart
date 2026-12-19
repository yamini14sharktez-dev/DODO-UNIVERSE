// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;

class StorageImpl {
  static const _accessKey = 'dodo_admin_access_token';
  static const _refreshKey = 'dodo_admin_refresh_token';

  static Future<String?> getAccessToken() async =>
      html.window.localStorage[_accessKey];
  static Future<String?> getRefreshToken() async =>
      html.window.localStorage[_refreshKey];

  static Future<void> saveTokens(
      {required String accessToken, required String refreshToken}) async {
    html.window.localStorage[_accessKey] = accessToken;
    html.window.localStorage[_refreshKey] = refreshToken;
  }

  static Future<void> clearTokens() async {
    html.window.localStorage.remove(_accessKey);
    html.window.localStorage.remove(_refreshKey);
  }
}

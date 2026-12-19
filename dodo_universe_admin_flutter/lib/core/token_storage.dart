import 'token_storage_stub.dart'
    if (dart.library.html) 'token_storage_web.dart';

abstract class AdminTokenStorage {
  static Future<String?> getAccessToken() => StorageImpl.getAccessToken();
  static Future<String?> getRefreshToken() => StorageImpl.getRefreshToken();
  static Future<void> saveTokens(
          {required String accessToken, required String refreshToken}) =>
      StorageImpl.saveTokens(
          accessToken: accessToken, refreshToken: refreshToken);
  static Future<void> clearTokens() => StorageImpl.clearTokens();
}

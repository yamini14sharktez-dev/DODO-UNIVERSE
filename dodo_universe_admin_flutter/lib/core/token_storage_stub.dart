class StorageImpl {
  static String? _access;
  static String? _refresh;

  static Future<String?> getAccessToken() async => _access;
  static Future<String?> getRefreshToken() async => _refresh;

  static Future<void> saveTokens(
      {required String accessToken, required String refreshToken}) async {
    _access = accessToken;
    _refresh = refreshToken;
  }

  static Future<void> clearTokens() async {
    _access = null;
    _refresh = null;
  }
}

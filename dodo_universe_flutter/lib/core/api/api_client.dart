import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Token storage interface for persistent or in-memory session tokens.
abstract class ITokenStorage {
  Future<String?> getAccessToken();
  Future<String?> getRefreshToken();
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  });
  Future<void> clearTokens();
}

/// SharedPreferences persistent implementation of token storage.
class SharedPrefsTokenStorage implements ITokenStorage {
  static const _accessKey = 'dodo_auth_access_token';
  static const _refreshKey = 'dodo_auth_refresh_token';
  String? _cachedAccess;
  String? _cachedRefresh;

  @override
  Future<String?> getAccessToken() async {
    if (_cachedAccess != null && _cachedAccess!.isNotEmpty) return _cachedAccess;
    try {
      final prefs = await SharedPreferences.getInstance();
      _cachedAccess = prefs.getString(_accessKey);
      return _cachedAccess;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> getRefreshToken() async {
    if (_cachedRefresh != null && _cachedRefresh!.isNotEmpty) return _cachedRefresh;
    try {
      final prefs = await SharedPreferences.getInstance();
      _cachedRefresh = prefs.getString(_refreshKey);
      return _cachedRefresh;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    _cachedAccess = accessToken;
    _cachedRefresh = refreshToken;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_accessKey, accessToken);
      await prefs.setString(_refreshKey, refreshToken);
    } catch (_) {}
  }

  @override
  Future<void> clearTokens() async {
    _cachedAccess = null;
    _cachedRefresh = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_accessKey);
      await prefs.remove(_refreshKey);
    } catch (_) {}
  }
}

/// Default in-memory implementation of token storage.
class InMemoryTokenStorage implements ITokenStorage {
  String? _access;
  String? _refresh;

  @override
  Future<String?> getAccessToken() async => _access;

  @override
  Future<String?> getRefreshToken() async => _refresh;

  @override
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    _access = accessToken;
    _refresh = refreshToken;
  }

  @override
  Future<void> clearTokens() async {
    _access = null;
    _refresh = null;
  }
}

/// Structured API exception thrown on error responses from the Go backend.
class ApiException implements Exception {
  final int statusCode;
  final String code;
  final String message;
  final dynamic details;

  const ApiException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  @override
  String toString() => message;
}

/// Centralized HTTP client for all Go backend API communications.
class ApiClient {
  final String baseUrl;
  final http.Client _httpClient;
  final ITokenStorage _tokenStorage;
  String? _accessToken;
  String? _refreshToken;

  ApiClient({
    required this.baseUrl,
    http.Client? httpClient,
    ITokenStorage? tokenStorage,
  })  : _httpClient = httpClient ?? http.Client(),
        _tokenStorage = tokenStorage ?? SharedPrefsTokenStorage();

  String? get accessToken => _accessToken;
  String? get refreshToken => _refreshToken;
  bool get isAuthenticated => _accessToken != null && _accessToken!.isNotEmpty;
  ITokenStorage get tokenStorage => _tokenStorage;

  void setTokens({String? accessToken, String? refreshToken}) {
    if (accessToken != null) _accessToken = accessToken;
    if (refreshToken != null) _refreshToken = refreshToken;
    if (_accessToken != null && _refreshToken != null) {
      _tokenStorage.saveTokens(
        accessToken: _accessToken!,
        refreshToken: _refreshToken!,
      );
    }
  }

  void clearTokens() {
    _accessToken = null;
    _refreshToken = null;
    _tokenStorage.clearTokens();
  }

  Future<Map<String, String>> _headers([Map<String, String>? extra]) async {
    if (_accessToken == null || _accessToken!.isEmpty) {
      _accessToken = await _tokenStorage.getAccessToken();
    }
    if (_refreshToken == null || _refreshToken!.isEmpty) {
      _refreshToken = await _tokenStorage.getRefreshToken();
    }
    final headers = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
      'Accept': 'application/json',
    };
    if (_accessToken != null && _accessToken!.isNotEmpty) {
      headers['Authorization'] = 'Bearer $_accessToken';
    }
    if (extra != null) {
      headers.addAll(extra);
    }
    return headers;
  }

  Uri _uri(String path, [Map<String, dynamic>? queryParams]) {
    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final fullUrl = '$cleanBase$cleanPath';

    if (queryParams != null && queryParams.isNotEmpty) {
      final query = queryParams.entries
          .map((e) =>
              '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value.toString())}')
          .join('&');
      return Uri.parse('$fullUrl?$query');
    }
    return Uri.parse(fullUrl);
  }

  static const Duration requestTimeout = Duration(seconds: 10);

  Future<dynamic> get(String path, {Map<String, dynamic>? queryParams}) async {
    try {
      final hdrs = await _headers();
      final res = await _httpClient
          .get(_uri(path, queryParams), headers: hdrs)
          .timeout(requestTimeout);
      return _processResponse(res);
    } on TimeoutException {
      throw ApiException(
        statusCode: 0,
        code: 'TIMEOUT',
        message:
            'Connection timed out. Please ensure the Go backend is running on $baseUrl.',
      );
    } on http.ClientException catch (e) {
      throw ApiException(
        statusCode: 0,
        code: 'NETWORK_ERROR',
        message:
            'Unable to connect to authentication server. Please ensure the Go backend is running.',
        details: e.toString(),
      );
    }
  }

  Future<dynamic> post(String path, {Map<String, dynamic>? body}) async {
    try {
      final hdrs = await _headers();
      final res = await _httpClient
          .post(
            _uri(path),
            headers: hdrs,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(requestTimeout);
      return _processResponse(res);
    } on TimeoutException {
      throw ApiException(
        statusCode: 0,
        code: 'TIMEOUT',
        message:
            'Connection timed out. Please ensure the Go backend is running on $baseUrl.',
      );
    } on http.ClientException catch (e) {
      throw ApiException(
        statusCode: 0,
        code: 'NETWORK_ERROR',
        message:
            'Unable to connect to authentication server. Please ensure the Go backend is running.',
        details: e.toString(),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Vendor Operations (Two-Stage Onboarding & Service Applications)
  // ---------------------------------------------------------------------------

  Future<dynamic> getGlobalVendorStatus() async {
    return await get('/api/v1/vendor/global-status');
  }

  Future<dynamic> getGlobalVendorForm() async {
    return await get('/api/v1/vendor/global-form');
  }

  Future<dynamic> saveGlobalDraft(Map<String, dynamic> body) async {
    return await post('/api/v1/vendor/global-register/draft', body: body);
  }

  Future<dynamic> submitGlobalRegistration(Map<String, dynamic> body) async {
    return await post('/api/v1/vendor/global-register/submit', body: body);
  }

  Future<dynamic> getAvailableMainServices() async {
    return await get('/api/v1/vendor/services/available');
  }

  Future<dynamic> getServiceForm(String serviceId) async {
    return await get('/api/v1/vendor/services/$serviceId/form');
  }

  Future<dynamic> applyService(Map<String, dynamic> body) async {
    return await post('/api/v1/vendor/services/apply', body: body);
  }

  Future<dynamic> listServiceApplications() async {
    return await get('/api/v1/vendor/services/applications');
  }

  Future<dynamic> suggestCategory(Map<String, dynamic> body) async {
    return await post('/api/v1/vendor/categories/suggest', body: body);
  }

  Future<dynamic> listVendorListings() async {
    return await get('/api/v1/vendor/listings');
  }

  // ---------------------------------------------------------------------------
  // Customer Operations (Discovery, Ordering & Appointments)
  // ---------------------------------------------------------------------------

  Future<dynamic> getCatalogCategories() async {
    return await get('/api/v1/admin/categories');
  }

  Future<dynamic> getCatalogListings() async {
    return await get('/api/v1/admin/listings');
  }

  Future<dynamic> placeProductOrder(Map<String, dynamic> body) async {
    return await post('/api/v1/orders/product', body: body);
  }

  Future<dynamic> bookServiceAppointment(Map<String, dynamic> body) async {
    return await post('/api/v1/orders/booking', body: body);
  }

  Future<dynamic> getCustomerOrders() async {
    return await get('/api/v1/orders/buying');
  }

  Future<dynamic> getOrderDetails(String orderId) async {
    return await get('/api/v1/orders/$orderId');
  }

  Future<dynamic> getOrderHistory(String orderId) async {
    return await get('/api/v1/orders/$orderId/history');
  }

  Future<dynamic> rescheduleBooking(String bookingId, Map<String, dynamic> body) async {
    return await post('/api/v1/bookings/$bookingId/reschedule', body: body);
  }

  Future<dynamic> transitionOrderStatus(String orderId, Map<String, dynamic> body) async {
    return await post('/api/v1/orders/$orderId/status', body: body);
  }

  dynamic _processResponse(http.Response res) {
    dynamic decoded;
    try {
      if (res.body.isNotEmpty) {
        decoded = jsonDecode(res.body);
      }
    } catch (_) {
      decoded = null;
    }

    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (decoded is Map && decoded.containsKey('data')) {
        return decoded['data'];
      }
      return decoded;
    }

    String code = 'API_ERROR';
    String message = 'An error occurred (${res.statusCode})';
    dynamic details;

    if (decoded is Map && decoded['error'] is Map) {
      final errMap = decoded['error'] as Map;
      code = errMap['code']?.toString() ?? code;
      message = errMap['message']?.toString() ?? message;
      details = errMap['details'];
    } else if (decoded is Map && decoded['message'] != null) {
      message = decoded['message'].toString();
    }

    throw ApiException(
      statusCode: res.statusCode,
      code: code,
      message: message,
      details: details,
    );
  }
}

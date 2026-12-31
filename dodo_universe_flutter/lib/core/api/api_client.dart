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
    if (_cachedAccess != null && _cachedAccess!.isNotEmpty) {
      return _cachedAccess;
    }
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
    if (_cachedRefresh != null && _cachedRefresh!.isNotEmpty) {
      return _cachedRefresh;
    }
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

  static const Duration requestTimeout = Duration(seconds: 45);
  Future<bool>? _refreshFuture;

  Future<bool> tryRefreshToken() {
    final existing = _refreshFuture;
    if (existing != null) return existing;
    final future = _performTokenRefresh().whenComplete(() {
      _refreshFuture = null;
    });
    _refreshFuture = future;
    return future;
  }

  Future<bool> _performTokenRefresh() async {
    try {
      final refresh = _refreshToken ?? await _tokenStorage.getRefreshToken();
      if (refresh == null || refresh.isEmpty) {
        clearTokens();
        return false;
      }
      final uri = _uri('/api/v1/auth/refresh');
      final res = await _httpClient
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json; charset=utf-8',
              'Accept': 'application/json',
            },
            body: jsonEncode({'refresh_token': refresh}),
          )
          .timeout(requestTimeout);

      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        final data = decoded is Map && decoded.containsKey('data')
            ? decoded['data']
            : decoded;
        if (data is Map) {
          final tokens = data['tokens'] is Map ? data['tokens'] as Map : data;
          final newAccess = tokens['access_token']?.toString();
          final newRefresh = tokens['refresh_token']?.toString() ?? refresh;
          if (newAccess != null && newAccess.isNotEmpty) {
            setTokens(accessToken: newAccess, refreshToken: newRefresh);
            return true;
          }
        }
      }
      clearTokens();
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? queryParams}) async {
    try {
      final hdrs = await _headers();
      final res = await _httpClient
          .get(_uri(path, queryParams), headers: hdrs)
          .timeout(requestTimeout);
      if (res.statusCode == 401 &&
          path != '/api/v1/auth/refresh' &&
          path != '/api/v1/auth/login/verify-otp') {
        final refreshed = await tryRefreshToken();
        if (refreshed) {
          final retryHdrs = await _headers();
          final retryRes = await _httpClient
              .get(_uri(path, queryParams), headers: retryHdrs)
              .timeout(requestTimeout);
          return _processResponse(retryRes);
        }
      }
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
      if (res.statusCode == 401 &&
          path != '/api/v1/auth/refresh' &&
          path != '/api/v1/auth/login/verify-otp') {
        final refreshed = await tryRefreshToken();
        if (refreshed) {
          final retryHdrs = await _headers();
          final retryRes = await _httpClient
              .post(
                _uri(path),
                headers: retryHdrs,
                body: body != null ? jsonEncode(body) : null,
              )
              .timeout(requestTimeout);
          return _processResponse(retryRes);
        }
      }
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

  Future<dynamic> put(String path, {Map<String, dynamic>? body}) async {
    try {
      final hdrs = await _headers();
      final res = await _httpClient
          .put(
            _uri(path),
            headers: hdrs,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(requestTimeout);
      if (res.statusCode == 401 &&
          path != '/api/v1/auth/refresh' &&
          path != '/api/v1/auth/login/verify-otp') {
        final refreshed = await tryRefreshToken();
        if (refreshed) {
          final retryHdrs = await _headers();
          final retryRes = await _httpClient
              .put(
                _uri(path),
                headers: retryHdrs,
                body: body != null ? jsonEncode(body) : null,
              )
              .timeout(requestTimeout);
          return _processResponse(retryRes);
        }
      }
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
            'Unable to connect to server. Please ensure the Go backend is running.',
        details: e.toString(),
      );
    }
  }

  Future<dynamic> patch(String path, {Map<String, dynamic>? body}) async {
    try {
      final hdrs = await _headers();
      final res = await _httpClient
          .patch(
            _uri(path),
            headers: hdrs,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(requestTimeout);
      if (res.statusCode == 401 &&
          path != '/api/v1/auth/refresh' &&
          path != '/api/v1/auth/login/verify-otp') {
        final refreshed = await tryRefreshToken();
        if (refreshed) {
          final retryHdrs = await _headers();
          final retryRes = await _httpClient
              .patch(
                _uri(path),
                headers: retryHdrs,
                body: body != null ? jsonEncode(body) : null,
              )
              .timeout(requestTimeout);
          return _processResponse(retryRes);
        }
      }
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
            'Unable to connect to server. Please ensure the Go backend is running.',
        details: e.toString(),
      );
    }
  }

  Future<dynamic> delete(String path) async {
    try {
      final hdrs = await _headers();
      final res = await _httpClient
          .delete(_uri(path), headers: hdrs)
          .timeout(requestTimeout);
      if (res.statusCode == 401 &&
          path != '/api/v1/auth/refresh' &&
          path != '/api/v1/auth/login/verify-otp') {
        final refreshed = await tryRefreshToken();
        if (refreshed) {
          final retryHdrs = await _headers();
          final retryRes = await _httpClient
              .delete(_uri(path), headers: retryHdrs)
              .timeout(requestTimeout);
          return _processResponse(retryRes);
        }
      }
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
            'Unable to connect to server. Please ensure the Go backend is running.',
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

  Future<dynamic> updateVendorBusinessLocation(
      Map<String, dynamic> body) async {
    return await put('/api/v1/vendor/business-location', body: body);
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

  /// Upload a real vendor qualification document via multipart/form-data.
  Future<Map<String, dynamic>> uploadVendorDocument({
    required String docType,
    required String filename,
    required List<int> bytes,
  }) async {
    Future<http.Response> sendUpload() async {
      final hdrs = await _headers();
      hdrs.remove(
          'Content-Type'); // Let MultipartRequest set multipart boundary
      final req = http.MultipartRequest(
        'POST',
        _uri('/api/v1/vendor/documents/upload'),
      );
      req.headers.addAll(hdrs);
      req.fields['doc_type'] = docType;
      req.files.add(
        http.MultipartFile.fromBytes(
          'document',
          bytes,
          filename: filename,
        ),
      );
      final streamed = await _httpClient.send(req).timeout(requestTimeout);
      return await http.Response.fromStream(streamed);
    }

    try {
      var res = await sendUpload();
      if (res.statusCode == 401) {
        final refreshed = await tryRefreshToken();
        if (refreshed) {
          res = await sendUpload();
        }
      }
      final data = _processResponse(res);
      if (data is Map) {
        return Map<String, dynamic>.from(data);
      }
      throw ApiException(
        statusCode: res.statusCode,
        code: 'INVALID_RESPONSE',
        message: 'Unexpected upload response from server.',
      );
    } on TimeoutException {
      throw const ApiException(
        statusCode: 0,
        code: 'TIMEOUT',
        message: 'Document upload timed out. Please try again.',
      );
    } on http.ClientException catch (e) {
      throw ApiException(
        statusCode: 0,
        code: 'NETWORK_ERROR',
        message: 'Unable to upload document. Please check your connection.',
        details: e.toString(),
      );
    }
  }

  Future<String> getDocumentSignedUrl(String vaultPath) async {
    final encoded = Uri.encodeQueryComponent(vaultPath);
    final res = await get('/api/v1/vendor/documents/signed-url?path=$encoded');
    if (res is Map && res['signed_url'] != null) {
      return res['signed_url'].toString();
    }
    throw const ApiException(
      statusCode: 0,
      code: 'INVALID_RESPONSE',
      message: 'Server did not return a signed document URL.',
    );
  }

  Future<dynamic> listServiceApplications() async {
    return await get('/api/v1/vendor/services/applications');
  }

  Future<dynamic> suggestCategory(Map<String, dynamic> body) async {
    return await post('/api/v1/vendor/categories/suggest', body: body);
  }

  Future<dynamic> listMyCategorySuggestions() async {
    return await get('/api/v1/vendor/categories/suggestions');
  }

  Future<dynamic> listVendorCategories({String? mainServiceId}) async {
    final params = <String, String>{};
    if (mainServiceId != null && mainServiceId.trim().isNotEmpty) {
      params['main_service_id'] = mainServiceId.trim();
    }
    return await get(
      '/api/v1/vendor/categories',
      queryParams: params.isEmpty ? null : params,
    );
  }

  Future<dynamic> createVendorCategory(Map<String, dynamic> body) async {
    return await post('/api/v1/vendor/categories', body: body);
  }

  Future<dynamic> updateVendorCategory(
      String id, Map<String, dynamic> body) async {
    return await put('/api/v1/vendor/categories/$id', body: body);
  }

  Future<dynamic> reorderVendorCategories(
      List<Map<String, dynamic>> items) async {
    return await put('/api/v1/vendor/categories/reorder',
        body: {'items': items});
  }

  Future<dynamic> deleteVendorCategory(String id) async {
    return await delete('/api/v1/vendor/categories/$id');
  }

  Future<dynamic> assignListingVendorCategory(
      String listingId, String? vendorCategoryId) async {
    return await put('/api/v1/vendor/listings/$listingId/vendor-category',
        body: {'vendor_category_id': vendorCategoryId});
  }

  Future<dynamic> listVendorListings() async {
    return await get('/api/v1/vendor/listings');
  }

  Future<dynamic> createListing(Map<String, dynamic> body) async {
    return await post('/api/v1/vendor/listings', body: body);
  }

  Future<dynamic> updateVendorListing(
      String id, Map<String, dynamic> body) async {
    return await put('/api/v1/vendor/listings/$id', body: body);
  }

  Future<dynamic> deleteVendorListing(String id) async {
    return await delete('/api/v1/vendor/listings/$id');
  }

  Future<dynamic> addVendorListingImage(String id, String imageUrl) async {
    return await post('/api/v1/vendor/listings/$id/images',
        body: {'image_url': imageUrl});
  }

  Future<dynamic> reorderVendorListingImages(
      String id, List<String> images) async {
    return await put('/api/v1/vendor/listings/$id/images/reorder',
        body: {'images': images});
  }

  Future<dynamic> removeVendorListingImage(String id, String imageUrl) async {
    return await delete(
        '/api/v1/vendor/listings/$id/images?image_url=${Uri.encodeComponent(imageUrl)}');
  }

  /// Upload a public marketplace image (JPEG, PNG, WebP, max 5MB) for vendor listings/profile.
  Future<String> uploadVendorImage({
    required String filename,
    required List<int> bytes,
    String folder = 'listings',
  }) async {
    Future<http.Response> sendUpload() async {
      final hdrs = await _headers();
      hdrs.remove('Content-Type');
      final req = http.MultipartRequest(
        'POST',
        _uri('/api/v1/vendor/images/upload'),
      );
      req.headers.addAll(hdrs);
      req.fields['folder'] = folder;
      req.files.add(
        http.MultipartFile.fromBytes(
          'image',
          bytes,
          filename: filename,
        ),
      );
      final streamed = await _httpClient.send(req).timeout(requestTimeout);
      return await http.Response.fromStream(streamed);
    }

    try {
      var res = await sendUpload();
      if (res.statusCode == 401) {
        final refreshed = await tryRefreshToken();
        if (refreshed) {
          res = await sendUpload();
        }
      }
      final data = _processResponse(res);
      if (data is Map && data['image_url'] != null) {
        return data['image_url'].toString();
      }
      throw ApiException(
        statusCode: res.statusCode,
        code: 'INVALID_RESPONSE',
        message: 'Unexpected image upload response format',
      );
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException(
        statusCode: 0,
        code: 'NETWORK_ERROR',
        message: 'Network error during image upload: $e',
      );
    }
  }

  Future<dynamic> submitListingUpdateRequest(
      String listingId, Map<String, dynamic> body) async {
    return await post('/api/v1/vendor/listings/$listingId/update-request',
        body: body);
  }

  Future<dynamic> listListingUpdateRequests() async {
    return await get('/api/v1/vendor/listings/update-requests');
  }

  // ---------------------------------------------------------------------------
  // Listing Dynamic Components (Phase 3)
  // ---------------------------------------------------------------------------

  Future<dynamic> listPermittedComponentsForService(String serviceId) async {
    return await get('/api/v1/vendor/services/$serviceId/permitted-components');
  }

  Future<dynamic> listComponentsForListing(String listingId) async {
    return await get('/api/v1/vendor/listings/$listingId/components');
  }

  Future<dynamic> getListingComponents(String listingId) async {
    return await get('/api/v1/listings/$listingId/components');
  }

  Future<dynamic> saveListingComponents(
      String listingId, List<Map<String, dynamic>> components) async {
    return await put('/api/v1/vendor/listings/$listingId/components', body: {
      'components': components,
    });
  }

  Future<dynamic> listListingVariations(String listingId) async {
    return await get('/api/v1/vendor/listings/$listingId/variations');
  }

  Future<dynamic> saveListingVariations(
      String listingId, List<Map<String, dynamic>> variations) async {
    return await put('/api/v1/vendor/listings/$listingId/variations', body: {
      'variations': variations,
    });
  }

  Future<dynamic> getAddonPartnerVendors(
    String addonServiceId, {
    String? excludeVendorId,
    double? pickupLat,
    double? pickupLng,
  }) async {
    final params = <String, String>{
      'addon_service_id': addonServiceId,
      if (excludeVendorId != null && excludeVendorId.isNotEmpty)
        'exclude_vendor_id': excludeVendorId,
      if (pickupLat != null) 'pickup_lat': pickupLat.toString(),
      if (pickupLng != null) 'pickup_lng': pickupLng.toString(),
    };
    final qs = Uri(queryParameters: params).query;
    return await get('/api/v1/catalog/addon-vendors?$qs');
  }

  Future<dynamic> replaceOrderVendor(
      String orderId, String newListingId) async {
    return await post('/api/v1/orders/$orderId/replace-vendor', body: {
      'new_listing_id': newListingId,
    });
  }

  Future<dynamic> getVendorNotifications() async {
    return await get('/api/v1/vendor/notifications');
  }

  Future<dynamic> markVendorNotificationRead(String notificationId) async {
    return await post('/api/v1/vendor/notifications/$notificationId/read');
  }

  Future<dynamic> getNotifications({String? category}) async {
    final query = (category != null && category.isNotEmpty && category != 'all')
        ? '?category=$category'
        : '';
    return await get('/api/v1/notifications$query');
  }

  Future<dynamic> getNotificationSummary() async {
    return await get('/api/v1/notifications/summary');
  }

  Future<dynamic> markNotificationRead(String notificationId) async {
    return await post('/api/v1/notifications/$notificationId/read');
  }

  Future<dynamic> markAllNotificationsRead() async {
    return await post('/api/v1/notifications/read-all');
  }

  Future<dynamic> getVendorPendingCorrections() async {
    return await get('/api/v1/vendor/corrections');
  }

  Future<dynamic> submitVendorCorrections(Map<String, dynamic> body) async {
    return await post('/api/v1/vendor/corrections/submit', body: body);
  }

  Future<dynamic> resubmitGlobalRegistration(Map<String, dynamic> body) async {
    return await post('/api/v1/vendor/global-register/resubmit', body: body);
  }

  // ---------------------------------------------------------------------------
  // Geocoding & Location Autocomplete (Go Backend Proxy)
  // ---------------------------------------------------------------------------

  Future<dynamic> searchLocations(String query, {int limit = 6}) async {
    return await get(
      '/api/v1/location/search',
      queryParams: {'q': query, 'limit': limit.toString()},
    );
  }

  Future<dynamic> reverseGeocode(double lat, double lon) async {
    return await get(
      '/api/v1/location/reverse',
      queryParams: {'lat': lat.toString(), 'lon': lon.toString()},
    );
  }

  // ---------------------------------------------------------------------------
  // Customer Operations (Discovery, Ordering & Appointments)
  // ---------------------------------------------------------------------------

  Future<dynamic> getCatalogCategories() async {
    return await get('/api/v1/admin/categories');
  }

  Future<dynamic> getPublicCatalogCategories() async {
    return await get('/api/v1/catalog/categories',
        queryParams: {'flat': 'true'});
  }

  Future<dynamic> getCatalogListings() async {
    return await get('/api/v1/admin/listings');
  }

  Future<dynamic> getCatalogBanners() async {
    return await get('/api/v1/catalog/banners');
  }

  Future<dynamic> getCatalogHomeSections({double? lat, double? lng}) async {
    final params = <String, String>{};
    if (lat != null && lng != null) {
      params['lat'] = lat.toString();
      params['lng'] = lng.toString();
    }
    return await get(
      '/api/v1/catalog/home-sections',
      queryParams: params.isEmpty ? null : params,
    );
  }

  /// Extracts valid finite non-zero coordinates from a saved customer address.
  static (double?, double?) extractAddressCoordinates(
      Map<String, dynamic>? address) {
    if (address == null) return (null, null);
    final rawLat = address['latitude'];
    final rawLng = address['longitude'];
    final lat = rawLat is num
        ? rawLat.toDouble()
        : double.tryParse(rawLat?.toString() ?? '');
    final lng = rawLng is num
        ? rawLng.toDouble()
        : double.tryParse(rawLng?.toString() ?? '');
    if (lat == null ||
        lng == null ||
        !lat.isFinite ||
        !lng.isFinite ||
        (lat == 0 && lng == 0) ||
        lat < -90 ||
        lat > 90 ||
        lng < -180 ||
        lng > 180) {
      return (null, null);
    }
    return (lat, lng);
  }

  Future<dynamic> getCatalogVendors({
    String? categoryId,
    String? query,
    double? minPrice,
    double? maxPrice,
    double? lat,
    double? lng,
  }) async {
    final params = <String, String>{};
    if (categoryId != null && categoryId.trim().isNotEmpty) {
      params['category_id'] = categoryId.trim();
    }
    if (query != null && query.trim().isNotEmpty) {
      params['q'] = query.trim();
    }
    if (minPrice != null) {
      params['min_price'] = minPrice.toString();
    }
    if (maxPrice != null) {
      params['max_price'] = maxPrice.toString();
    }
    if (lat != null && lng != null) {
      params['lat'] = lat.toString();
      params['lng'] = lng.toString();
    }
    final qs = params.isEmpty ? '' : '?${Uri(queryParameters: params).query}';
    return await get('/api/v1/catalog/vendors$qs');
  }

  Future<dynamic> getVendorPublicCatalogue(
    String vendorId, {
    String? categoryId,
    String? query,
    double? lat,
    double? lng,
  }) async {
    final params = <String, String>{};
    if (categoryId != null && categoryId.trim().isNotEmpty) {
      params['category_id'] = categoryId.trim();
    }
    if (query != null && query.trim().isNotEmpty) {
      params['q'] = query.trim();
    }
    if (lat != null && lng != null) {
      params['lat'] = lat.toString();
      params['lng'] = lng.toString();
    }
    return await get(
      '/api/v1/catalog/vendors/$vendorId/listings',
      queryParams: params.isEmpty ? null : params,
    );
  }

  Future<dynamic> searchCatalog(
    String query, {
    String? categoryId,
    int limit = 20,
    double? lat,
    double? lng,
  }) async {
    final params = <String, String>{
      'q': query.trim(),
      'limit': '$limit',
    };
    if (categoryId != null && categoryId.trim().isNotEmpty) {
      params['category_id'] = categoryId.trim();
    }
    if (lat != null && lng != null) {
      params['lat'] = lat.toString();
      params['lng'] = lng.toString();
    }
    return await get(
        '/api/v1/catalog/search?${Uri(queryParameters: params).query}');
  }

  Future<dynamic> placeProductOrder(Map<String, dynamic> body) async {
    return await post('/api/v1/orders/product', body: body);
  }

  // User Profile
  Future<dynamic> getUserProfile() async {
    return await get('/api/v1/users/profile');
  }

  Future<dynamic> updateUserProfile(Map<String, dynamic> body) async {
    return await put('/api/v1/users/profile', body: body);
  }

  // Customer Addresses
  static List<Map<String, dynamic>> extractAddressList(dynamic raw) {
    final Iterable<dynamic> items;
    if (raw is List) {
      items = raw;
    } else if (raw is Map) {
      final candidate = raw['items'] ?? raw['addresses'];
      items = candidate is List ? candidate : const [];
    } else {
      items = const [];
    }
    return items
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  /// Validates inputs and builds a clean Go backend address payload without
  /// duplicating city/postal segments when editing an existing full_address.
  static Map<String, dynamic> buildCustomerAddressPayload({
    required String label,
    required String line1,
    String line2 = '',
    required String city,
    String state = '',
    required String postalCode,
    double? latitude,
    double? longitude,
    required bool isDefault,
    String? existingFullAddress,
  }) {
    final cleanLabel = label.trim().isEmpty ? 'Home' : label.trim();
    final cleanLine1 = line1.trim();
    final cleanLine2 = line2.trim();
    final cleanCity = city.trim();
    final cleanState = state.trim();
    final cleanPostal = postalCode.trim();

    if (cleanLine1.isEmpty || cleanCity.isEmpty || cleanPostal.isEmpty) {
      throw const FormatException(
          'Address Line 1, City, and Postal Code are required.');
    }
    if (cleanLabel.length > 32) {
      throw const FormatException('Label must be 32 characters or fewer.');
    }
    if (cleanCity.length > 64) {
      throw const FormatException('City must be 64 characters or fewer.');
    }
    if (cleanPostal.length > 16) {
      throw const FormatException(
          'Postal Code must be 16 characters or fewer.');
    }

    final existingFull = existingFullAddress?.trim() ?? '';
    final fullAddress = (existingFull.isNotEmpty && cleanLine1 == existingFull)
        ? existingFull
        : [
            cleanLine1,
            cleanLine2,
            cleanCity,
            cleanState,
            cleanPostal,
          ].where((s) => s.isNotEmpty).join(', ');

    final hasValidCoords = latitude != null &&
        longitude != null &&
        latitude.isFinite &&
        longitude.isFinite &&
        latitude >= -90 &&
        latitude <= 90 &&
        longitude >= -180 &&
        longitude <= 180;

    return {
      'label': cleanLabel,
      'full_address': fullAddress,
      if (cleanLine2.isNotEmpty) 'landmark': cleanLine2,
      'address_line1': cleanLine1,
      if (cleanLine2.isNotEmpty) 'address_line2': cleanLine2,
      'city': cleanCity,
      if (cleanState.isNotEmpty) 'state': cleanState,
      'postal_code': cleanPostal,
      if (hasValidCoords) 'latitude': latitude,
      if (hasValidCoords) 'longitude': longitude,
      'is_default': isDefault,
    };
  }

  Future<List<Map<String, dynamic>>> getCustomerAddresses() async {
    final res = await get('/api/v1/customer/addresses');
    return extractAddressList(res);
  }

  Future<dynamic> createCustomerAddress(Map<String, dynamic> body) async {
    return await post('/api/v1/customer/addresses', body: body);
  }

  Future<dynamic> updateCustomerAddress(
      String id, Map<String, dynamic> body) async {
    return await put('/api/v1/customer/addresses/$id', body: body);
  }

  Future<dynamic> deleteCustomerAddress(String id) async {
    return await delete('/api/v1/customer/addresses/$id');
  }

  Future<dynamic> setDefaultCustomerAddress(String id) async {
    return await put('/api/v1/customer/addresses/$id/default');
  }

  Future<dynamic> updateOrderDeliveryAddress(
      String orderId, Map<String, dynamic> address) async {
    return await patch('/api/v1/orders/$orderId/address',
        body: {'delivery_address': address});
  }

  // Payments & Vendor Wallet
  Future<dynamic> createPaymentOrder(Map<String, dynamic> body) async {
    return await post('/api/v1/payments/orders', body: body);
  }

  Future<dynamic> verifyPayment(Map<String, dynamic> body) async {
    return await post('/api/v1/payments/verify', body: body);
  }

  Future<dynamic> getVendorWallet() async {
    return await get('/api/v1/payments/wallet');
  }

  Future<dynamic> getVendorWalletTransactions() async {
    return await get('/api/v1/vendor/wallet/transactions');
  }

  Future<dynamic> requestVendorPayout(double amount,
      {String notes = ''}) async {
    return await post('/api/v1/vendor/payouts/request', body: {
      'amount': amount,
      if (notes.isNotEmpty) 'notes': notes,
    });
  }

  // Reviews & Reports
  Future<dynamic> submitReview(Map<String, dynamic> body) async {
    return await post('/api/v1/reviews', body: body);
  }

  Future<dynamic> listReviews({String? targetId, String? orderId}) async {
    final params = <String>[];
    if (targetId != null && targetId.isNotEmpty) {
      params.add('target_id=${Uri.encodeComponent(targetId)}');
    }
    if (orderId != null && orderId.isNotEmpty) {
      params.add('order_id=${Uri.encodeComponent(orderId)}');
    }
    final q = params.isEmpty ? '' : '?${params.join('&')}';
    return await get('/api/v1/reviews$q');
  }

  Future<dynamic> submitReport(Map<String, dynamic> body) async {
    return await post('/api/v1/reports', body: body);
  }

  // Custom Requests / RFQ
  Future<dynamic> listCustomRequests() async {
    return await get('/api/v1/requests');
  }

  Future<dynamic> createCustomRequest(Map<String, dynamic> body) async {
    return await post('/api/v1/requests', body: body);
  }

  Future<dynamic> getCustomRequest(String id) async {
    return await get('/api/v1/requests/$id');
  }

  Future<dynamic> respondToQuotation(
      String requestId, String quoteId, String action) async {
    return await patch('/api/v1/requests/$requestId/quotations/$quoteId',
        body: {'action': action});
  }

  // ---------------------------------------------------------------------------
  // Cart, Revalidation & Multi-Vendor Checkout (Phase 4)
  // ---------------------------------------------------------------------------

  Future<dynamic> calculateQuote({
    Map<String, dynamic>? body,
    String? listingId,
    String? variationId,
    double? quantity,
    List<String>? selectedComponentIds,
    List<String>? customerArrangedComponentIds,
    Map<String, dynamic>? customerInputs,
    double? deliveryDistanceKm,
  }) async {
    if (body != null) {
      return await post('/api/v1/cart/quote', body: body);
    }
    return await post('/api/v1/cart/quote', body: {
      'listing_id': listingId ?? '',
      if (variationId != null && variationId.isNotEmpty)
        'variation_id': variationId,
      'quantity': quantity ?? 1.0,
      'selected_component_ids': selectedComponentIds ?? [],
      if (customerArrangedComponentIds != null &&
          customerArrangedComponentIds.isNotEmpty)
        'customer_arranged_component_ids': customerArrangedComponentIds,
      'customer_inputs': customerInputs ?? {},
      'delivery_distance_km': deliveryDistanceKm ?? 0.0,
    });
  }

  Future<dynamic> revalidateCart(List<Map<String, dynamic>> items) async {
    return await post('/api/v1/cart/revalidate', body: {'items': items});
  }

  Future<dynamic> processCheckout(Map<String, dynamic> body) async {
    return await post('/api/v1/orders/checkout', body: body);
  }

  Future<dynamic> getMasterOrder(String id) async {
    return await get('/api/v1/master-orders/$id');
  }

  // Dynamic Stages & Fulfillment Trips (Phase 5)
  Future<dynamic> getOrderStages(String orderId) async {
    return await get('/api/v1/orders/$orderId/stages');
  }

  Future<dynamic> completeOrderStage(
    String orderId,
    String stageKey, {
    String? verificationPin,
    Map<String, dynamic>? metadata,
  }) async {
    return await post('/api/v1/orders/$orderId/stages/$stageKey/complete',
        body: {
          if (verificationPin != null) 'verification_pin': verificationPin,
          if (metadata != null) 'metadata': metadata,
        });
  }

  Future<dynamic> getOrderTrips(String orderId) async {
    return await get('/api/v1/orders/$orderId/trips');
  }

  Future<dynamic> createFulfillmentTrip(
      String orderId, Map<String, dynamic> data) async {
    return await post('/api/v1/orders/$orderId/trips', body: data);
  }

  Future<dynamic> dispatchTrip(String tripId) async {
    return await post('/api/v1/trips/$tripId/dispatch', body: {});
  }

  Future<dynamic> verifyTripDelivery(
    String tripId, {
    required String verificationPin,
    List<String>? proofPhotos,
    String? notes,
  }) async {
    return await post('/api/v1/trips/$tripId/verify-delivery', body: {
      'verification_pin': verificationPin,
      if (proofPhotos != null) 'proof_photos': proofPhotos,
      if (notes != null) 'notes': notes,
    });
  }

  // Additional Support & Emergency Incident Requests (Phase 6)
  Future<dynamic> createAdditionalRequest(
      String orderId, Map<String, dynamic> data) async {
    return await post('/api/v1/orders/$orderId/additional-requests',
        body: data);
  }

  Future<dynamic> listAdditionalRequests(String orderId) async {
    return await get('/api/v1/orders/$orderId/additional-requests');
  }

  Future<dynamic> resolveAdditionalRequest(
      String reqId, Map<String, dynamic> data) async {
    return await post('/api/v1/additional-requests/$reqId/resolve', body: data);
  }

  Future<dynamic> submitIncidentDecision(String reqId, String action,
      {String? notes}) async {
    return await post('/api/v1/additional-requests/$reqId/customer-decision',
        body: {
          'action': action,
          if (notes != null) 'notes': notes,
        });
  }

  Future<dynamic> bookServiceAppointment(Map<String, dynamic> body) async {
    return await post('/api/v1/orders/booking', body: body);
  }

  Future<dynamic> getCustomerOrders() async {
    return await get('/api/v1/orders/buying');
  }

  Future<dynamic> getVendorOrders() async {
    return await get('/api/v1/orders/providing');
  }

  Future<dynamic> getOrderDetails(String orderId) async {
    return await get('/api/v1/orders/$orderId');
  }

  Future<dynamic> getOrder(String orderId) async {
    return await getOrderDetails(orderId);
  }

  Future<dynamic> getOrderComponents(String orderId) async {
    return await get('/api/v1/orders/$orderId/components');
  }

  Future<dynamic> updateOrderComponentFulfillment(
      String orderId, String componentId, Map<String, dynamic> details) async {
    return await post(
      '/api/v1/orders/$orderId/components/$componentId/fulfillment',
      body: {'details': details},
    );
  }

  Future<dynamic> getOrderHistory(String orderId) async {
    return await get('/api/v1/orders/$orderId/history');
  }

  Future<dynamic> rescheduleBooking(
      String bookingId, Map<String, dynamic> body) async {
    return await post('/api/v1/bookings/$bookingId/reschedule', body: body);
  }

  Future<dynamic> transitionOrderStatus(
      String orderId, Map<String, dynamic> body) async {
    return await post('/api/v1/orders/$orderId/status', body: body);
  }

  Future<dynamic> findAlternativeVendors(Map<String, dynamic> body) async {
    return await post('/api/v1/catalog/alternative-vendors', body: body);
  }

  Future<dynamic> adjustVendorListingStock(
      String listingId, Map<String, dynamic> body) async {
    return await post('/api/v1/vendor/listings/$listingId/stock-adjust',
        body: body);
  }

  Future<dynamic> getVendorListingStockLedger(String listingId,
      {int limit = 50, int offset = 0}) async {
    return await get(
        '/api/v1/vendor/listings/$listingId/stock-ledger?limit=$limit&offset=$offset');
  }

  Future<dynamic> getVendorInventoryLedger(
      {int limit = 50, int offset = 0}) async {
    return await get(
        '/api/v1/vendor/inventory/ledger?limit=$limit&offset=$offset');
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

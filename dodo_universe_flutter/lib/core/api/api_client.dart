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
  bool _isRefreshing = false;

  Future<bool> tryRefreshToken() async {
    if (_isRefreshing) return false;
    _isRefreshing = true;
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
        if (data is Map && data['tokens'] is Map) {
          final tokens = data['tokens'] as Map;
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
    } finally {
      _isRefreshing = false;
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

  Future<dynamic> removeVendorListingImage(String id, String imageUrl) async {
    return await delete(
        '/api/v1/vendor/listings/$id/images?image_url=${Uri.encodeComponent(imageUrl)}');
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

  Future<dynamic> getCatalogListings() async {
    return await get('/api/v1/admin/listings');
  }

  Future<dynamic> placeProductOrder(Map<String, dynamic> body) async {
    return await post('/api/v1/orders/product', body: body);
  }

  // Customer Addresses
  Future<dynamic> getCustomerAddresses() async {
    return await get('/api/v1/customer/addresses');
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

  // ---------------------------------------------------------------------------
  // Cart, Revalidation & Multi-Vendor Checkout (Phase 4)
  // ---------------------------------------------------------------------------

  Future<dynamic> calculateQuote({
    Map<String, dynamic>? body,
    String? listingId,
    double? quantity,
    List<String>? selectedComponentIds,
    Map<String, dynamic>? customerInputs,
    double? deliveryDistanceKm,
  }) async {
    if (body != null) {
      return await post('/api/v1/cart/quote', body: body);
    }
    return await post('/api/v1/cart/quote', body: {
      'listing_id': listingId ?? '',
      'quantity': quantity ?? 1.0,
      'selected_component_ids': selectedComponentIds ?? [],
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

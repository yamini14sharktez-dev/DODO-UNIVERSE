import 'dart:convert';
import 'package:http/http.dart' as http;
import 'models.dart';
import 'token_storage.dart';

class AdminApiClient {
  static final AdminApiClient _instance = AdminApiClient._internal();
  factory AdminApiClient() => _instance;
  AdminApiClient._internal();

  static const String _configuredApiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://localhost:8080',
  );

  String baseUrl =
      '${_configuredApiBaseUrl.replaceFirst(RegExp(r'/+$'), '')}/api/v1/admin';
  String? accessToken;
  String? refreshToken;
  AdminUser? currentAdmin;

  void setTokens(String access, String refresh) {
    accessToken = access;
    refreshToken = refresh;
    AdminTokenStorage.saveTokens(accessToken: access, refreshToken: refresh);
  }

  void clearTokens() {
    accessToken = null;
    refreshToken = null;
    currentAdmin = null;
    AdminTokenStorage.clearTokens();
  }

  Future<void> _ensureTokensLoaded() async {
    if (accessToken == null || accessToken!.isEmpty) {
      accessToken = await AdminTokenStorage.getAccessToken();
    }
    if (refreshToken == null || refreshToken!.isEmpty) {
      refreshToken = await AdminTokenStorage.getRefreshToken();
    }
  }

  Future<Map<String, String>> _headers() async {
    await _ensureTokensLoaded();
    final map = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    if (accessToken != null && accessToken!.isNotEmpty) {
      map['Authorization'] = 'Bearer $accessToken';
    }
    return map;
  }

  Future<bool>? _refreshFuture;

  Future<bool> refreshAuthToken() {
    final existing = _refreshFuture;
    if (existing != null) return existing;
    final future = _performRefreshAuthToken().whenComplete(() {
      _refreshFuture = null;
    });
    _refreshFuture = future;
    return future;
  }

  Future<bool> _performRefreshAuthToken() async {
    try {
      await _ensureTokensLoaded();
      final refresh = refreshToken;
      if (refresh == null || refresh.isEmpty) {
        clearTokens();
        return false;
      }
      final res = await http.post(
        Uri.parse('$baseUrl/auth/refresh'),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({'refresh_token': refresh}),
      );

      if (res.statusCode >= 200 && res.statusCode < 300) {
        final parsed = jsonDecode(res.body);
        final data =
            (parsed is Map<String, dynamic> && parsed.containsKey('data'))
                ? parsed['data'] as Map<String, dynamic>
                : parsed as Map<String, dynamic>;

        final tokens = data['tokens'] is Map<String, dynamic>
            ? data['tokens'] as Map<String, dynamic>
            : data;
        final newAccess = tokens['access_token']?.toString();
        final newRefresh = tokens['refresh_token']?.toString() ?? refresh;

        if (newAccess != null && newAccess.isNotEmpty) {
          setTokens(newAccess, newRefresh);
          if (data['admin'] is Map<String, dynamic>) {
            currentAdmin =
                AdminUser.fromJson(data['admin'] as Map<String, dynamic>);
          }
          return true;
        }
      }
      clearTokens();
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> restoreSession() async {
    await _ensureTokensLoaded();
    if (accessToken == null || accessToken!.isEmpty) {
      if (refreshToken == null || refreshToken!.isEmpty) {
        return false;
      }
      final refreshed = await refreshAuthToken();
      if (!refreshed) return false;
    }

    try {
      final data = await get('/auth/me');
      if (data is Map<String, dynamic>) {
        final adminData = data.containsKey('admin') ? data['admin'] : data;
        if (adminData is Map<String, dynamic>) {
          currentAdmin = AdminUser.fromJson(adminData);
          return true;
        }
      }
    } catch (e) {
      final errStr = e.toString().toLowerCase();
      if (errStr.contains('401') || errStr.contains('unauthorized')) {
        final refreshed = await refreshAuthToken();
        if (refreshed) {
          try {
            final data = await get('/auth/me');
            if (data is Map<String, dynamic>) {
              final adminData =
                  data.containsKey('admin') ? data['admin'] : data;
              if (adminData is Map<String, dynamic>) {
                currentAdmin = AdminUser.fromJson(adminData);
                return true;
              }
            }
          } catch (_) {}
        }
      } else {
        // If server temporarily unreachable on refresh, don't discard valid token
        return accessToken != null;
      }
    }
    return currentAdmin != null;
  }

  Future<dynamic> get(String path) async {
    final hdrs = await _headers();
    final res = await http.get(Uri.parse('$baseUrl$path'), headers: hdrs);
    if (res.statusCode == 401 &&
        path != '/auth/login' &&
        path != '/auth/refresh') {
      final refreshed = await refreshAuthToken();
      if (refreshed) {
        final retryHdrs = await _headers();
        final retryRes =
            await http.get(Uri.parse('$baseUrl$path'), headers: retryHdrs);
        return _handleResponse(retryRes);
      }
    }
    return _handleResponse(res);
  }

  Future<dynamic> post(String path, dynamic body) async {
    final hdrs = await _headers();
    final res = await http.post(
      Uri.parse('$baseUrl$path'),
      headers: hdrs,
      body: jsonEncode(body),
    );
    if (res.statusCode == 401 &&
        path != '/auth/login' &&
        path != '/auth/refresh') {
      final refreshed = await refreshAuthToken();
      if (refreshed) {
        final retryHdrs = await _headers();
        final retryRes = await http.post(
          Uri.parse('$baseUrl$path'),
          headers: retryHdrs,
          body: jsonEncode(body),
        );
        return _handleResponse(retryRes);
      }
    }
    return _handleResponse(res);
  }

  Future<dynamic> put(String path, dynamic body) async {
    final hdrs = await _headers();
    final res = await http.put(
      Uri.parse('$baseUrl$path'),
      headers: hdrs,
      body: jsonEncode(body),
    );
    if (res.statusCode == 401 &&
        path != '/auth/login' &&
        path != '/auth/refresh') {
      final refreshed = await refreshAuthToken();
      if (refreshed) {
        final retryHdrs = await _headers();
        final retryRes = await http.put(
          Uri.parse('$baseUrl$path'),
          headers: retryHdrs,
          body: jsonEncode(body),
        );
        return _handleResponse(retryRes);
      }
    }
    return _handleResponse(res);
  }

  Future<dynamic> patch(String path, dynamic body) async {
    final hdrs = await _headers();
    final res = await http.patch(
      Uri.parse('$baseUrl$path'),
      headers: hdrs,
      body: jsonEncode(body),
    );
    if (res.statusCode == 401 &&
        path != '/auth/login' &&
        path != '/auth/refresh') {
      final refreshed = await refreshAuthToken();
      if (refreshed) {
        final retryHdrs = await _headers();
        final retryRes = await http.patch(
          Uri.parse('$baseUrl$path'),
          headers: retryHdrs,
          body: jsonEncode(body),
        );
        return _handleResponse(retryRes);
      }
    }
    return _handleResponse(res);
  }

  Future<dynamic> delete(String path) async {
    final hdrs = await _headers();
    final res = await http.delete(Uri.parse('$baseUrl$path'), headers: hdrs);
    if (res.statusCode == 401 &&
        path != '/auth/login' &&
        path != '/auth/refresh') {
      final refreshed = await refreshAuthToken();
      if (refreshed) {
        final retryHdrs = await _headers();
        final retryRes =
            await http.delete(Uri.parse('$baseUrl$path'), headers: retryHdrs);
        return _handleResponse(retryRes);
      }
    }
    return _handleResponse(res);
  }

  dynamic _handleResponse(http.Response res) {
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (res.body.isEmpty) return {};
      final parsed = jsonDecode(res.body);
      if (parsed is Map<String, dynamic> && parsed.containsKey('data')) {
        return parsed['data'];
      }
      return parsed;
    }
    String msg = 'Request failed (${res.statusCode})';
    try {
      final err = jsonDecode(res.body);
      if (err is Map<String, dynamic>) {
        if (err['error'] is Map<String, dynamic> &&
            err['error']['message'] != null) {
          msg = err['error']['message'].toString();
        } else if (err['message'] != null) {
          msg = err['message'].toString();
        } else if (err['error'] is String) {
          msg = err['error'].toString();
        }
      }
    } catch (_) {}
    throw Exception(msg);
  }

  // Auth
  Future<AdminUser> login(String identifier, String password) async {
    final res = await post('/auth/login', {
      'identifier': identifier,
      'password': password,
    });
    final data = (res is Map<String, dynamic> &&
            res.containsKey('data') &&
            res['data'] is Map<String, dynamic>)
        ? res['data'] as Map<String, dynamic>
        : res as Map<String, dynamic>;

    final tokens = data['tokens'] as Map<String, dynamic>? ?? {};
    final aToken = tokens['access_token']?.toString() ?? '';
    final rToken = tokens['refresh_token']?.toString() ?? '';
    setTokens(aToken, rToken);
    currentAdmin =
        AdminUser.fromJson(data['admin'] as Map<String, dynamic>? ?? {});
    return currentAdmin!;
  }

  Future<void> logout() async {
    if (refreshToken != null) {
      try {
        await post('/auth/logout', {'refresh_token': refreshToken});
      } catch (_) {}
    }
    clearTokens();
  }

  // Dashboard
  Future<DashboardMetrics> getDashboardMetrics() async {
    final data = await get('/dashboard/metrics');
    return DashboardMetrics.fromJson(data);
  }

  // People
  Future<List<Person>> getPeople(
      {String search = '', int limit = 20, int offset = 0}) async {
    final data = await get(
        '/people?search=${Uri.encodeComponent(search)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => Person.fromJson(e)).toList();
  }

  Future<Map<String, dynamic>> getPersonDetails(String id) async {
    final data = await get('/people/$id');
    return data;
  }

  Future<void> setPersonStatus(String id, bool suspended) async {
    await patch('/people/$id/status', {'suspended': suspended});
  }

  // Global Vendor Registrations (Stage 1)
  Future<List<GlobalVendorRegistrationItem>> getGlobalVendorRegistrations(
      {String status = '', int limit = 20, int offset = 0}) async {
    final data = await get(
        '/vendor-registrations?status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => GlobalVendorRegistrationItem.fromJson(e)).toList();
  }

  Future<GlobalVendorRegistrationItem> getGlobalVendorRegistrationDetails(
      String id) async {
    final data = await get('/vendor-registrations/$id');
    return GlobalVendorRegistrationItem.fromJson(data);
  }

  Future<void> reviewGlobalVendorRegistration(String id,
      {required String action,
      String notes = '',
      String rejectionReason = ''}) async {
    String status = action;
    if (action == 'approve') status = 'approved';
    if (action == 'reject') status = 'rejected';
    if (action == 'request_info') status = 'additional_info_required';
    if (action == 'suspend') status = 'suspended';
    if (action == 'unsuspend') status = 'approved';

    await post('/vendor-registrations/$id/review', {
      'status': status,
      'action': action,
      'review_notes': notes,
      'notes': notes,
      'rejection_reason': rejectionReason,
    });
  }

  Future<void> suspendGlobalVendorRegistration(String id,
      {required String reason}) async {
    await post('/vendor-registrations/$id/suspend', {'reason': reason});
  }

  Future<void> unsuspendGlobalVendorRegistration(String id,
      {String notes = ''}) async {
    await post('/vendor-registrations/$id/unsuspend', {'notes': notes});
  }

  Future<List<GlobalVendorRegistrationHistoryItem>> getGlobalVendorHistory(
      String id) async {
    final data = await get('/vendor-registrations/$id/history');
    final list = data is List
        ? data
        : (data is Map && data['data'] is List ? data['data'] as List : []);
    return list
        .map((e) => GlobalVendorRegistrationHistoryItem.fromJson(
            e as Map<String, dynamic>))
        .toList();
  }

  Future<void> requestGlobalVendorCorrection(String id,
      {required String fieldId,
      required String fieldLabel,
      required String reason}) async {
    await post('/vendor-registrations/$id/correction-request', {
      'field_id': fieldId,
      'field_label': fieldLabel,
      'reason': reason,
    });
  }

  Future<List<GlobalVendorCorrectionRequestItem>> getGlobalVendorCorrections(
      String id) async {
    final data = await get('/vendor-registrations/$id/corrections');
    final list = data is List
        ? data
        : (data is Map && data['data'] is List ? data['data'] as List : []);
    return list
        .map((e) => GlobalVendorCorrectionRequestItem.fromJson(
            e as Map<String, dynamic>))
        .toList();
  }

  Future<void> reviewGlobalVendorCorrection(String id, String corrId,
      {required bool confirmed}) async {
    await post('/vendor-registrations/$id/corrections/$corrId/review', {
      'confirmed': confirmed,
    });
  }

  Future<void> directEditGlobalVendorRegistration(String id,
      {required String reason, required Map<String, dynamic> changes}) async {
    await post('/vendor-registrations/$id/direct-edit', {
      'reason': reason,
      'changes': changes,
    });
  }

  Future<int> triggerGlobalFormReverification(int formVersion,
      {required String reason, DateTime? deadline}) async {
    final data = await post('/vendor-forms/global/trigger-reverification', {
      'form_version': formVersion,
      'reason': reason,
      if (deadline != null) 'deadline': deadline.toUtc().toIso8601String(),
    });
    return data is Map && data['affected_vendors'] is int
        ? data['affected_vendors']
        : 0;
  }

  // Vendor Applications (Service Qualifications - Stage 2)
  Future<List<VendorApplicationItem>> getVendorApplications(
      {String status = '', int limit = 20, int offset = 0}) async {
    final data = await get(
        '/vendor-applications?status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => VendorApplicationItem.fromJson(e)).toList();
  }

  Future<void> approveVendorApplication(String id) async {
    await post('/vendor-applications/$id/approve', {});
  }

  Future<void> rejectVendorApplication(String id, String reason) async {
    await post('/vendor-applications/$id/reject', {'reason': reason});
  }

  Future<void> requestInfoVendorApplication(String id, String notes) async {
    await post('/vendor-applications/$id/request-info', {'notes': notes});
  }

  Future<String> getDocumentSignedUrl(String vaultPath) async {
    final encoded = Uri.encodeQueryComponent(vaultPath);
    final res = await get('/documents/signed-url?path=$encoded');
    if (res is Map && res['signed_url'] != null) {
      return res['signed_url'].toString();
    }
    throw Exception('Server did not return a signed document URL.');
  }

  Future<void> deleteVendorApplication(String id) async {
    await delete('/vendor-applications/$id');
  }

  // Vendor Category Suggestions
  Future<List<VendorCategorySuggestionItem>> getCategorySuggestions(
      {String status = '', int limit = 20, int offset = 0}) async {
    final data = await get(
        '/category-suggestions?status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => VendorCategorySuggestionItem.fromJson(e)).toList();
  }

  Future<void> approveCategorySuggestion(
    String id, {
    String? mainServiceId,
    String? parentCategoryId,
    String? name,
    String? offeringType,
    String notes = '',
  }) async {
    await post('/category-suggestions/$id/approve', {
      if (mainServiceId != null && mainServiceId.isNotEmpty)
        'main_service_id': mainServiceId,
      if (parentCategoryId != null && parentCategoryId.isNotEmpty)
        'parent_category_id': parentCategoryId,
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      if (offeringType != null && offeringType.isNotEmpty)
        'offering_type': offeringType,
      'notes': notes,
    });
  }

  Future<void> requestChangesCategorySuggestion(
    String id, {
    required String notes,
  }) async {
    await post('/category-suggestions/$id/request-changes', {'notes': notes});
  }

  Future<void> rejectCategorySuggestion(String id, {String notes = ''}) async {
    await post('/category-suggestions/$id/reject', {'notes': notes});
  }

  // Categories
  Future<List<ServiceCategoryItem>> getCategories() async {
    final data = await get('/categories');
    if (data is List) {
      return data
          .map((e) => ServiceCategoryItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<void> createCategory(Map<String, dynamic> body) async {
    await post('/categories', body);
  }

  Future<void> updateCategory(String id, Map<String, dynamic> body) async {
    await put('/categories/$id', body);
  }

  Future<void> deleteCategory(String id) async {
    await delete('/categories/$id');
  }

  Future<void> archiveMainService(String id) async {
    await post('/categories/$id/archive', const {});
  }

  Future<void> restoreMainService(String id) async {
    await post('/categories/$id/restore', const {});
  }

  Future<CategoryDeleteImpact> getCategoryDeleteImpact(String id) async {
    final data = await get('/categories/$id/delete-impact');
    return CategoryDeleteImpact.fromJson(
        Map<String, dynamic>.from(data as Map));
  }

  Future<Map<String, dynamic>> permanentDeleteMainService(
    String id, {
    required String reason,
    required String confirmName,
  }) async {
    final data = await post(
      '/categories/$id/permanent-delete',
      {
        'reason': reason,
        'confirm_name': confirmName,
      },
    );
    return Map<String, dynamic>.from(data as Map);
  }

  // Form Builder
  Future<List<FormDefinitionListItem>> listFormDefinitions() async {
    final data = await get('/forms');
    if (data is List) {
      return data
          .map(
              (e) => FormDefinitionListItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> getFormDefinition(String target) async {
    final data = await get('/forms/$target');
    if (data is Map<String, dynamic>) {
      return data;
    }
    return {};
  }

  Future<void> saveFormDefinition(
      String target, Map<String, dynamic> body) async {
    await post('/forms/$target', body);
  }

  Future<void> updateFormStatus(String formId, String status) async {
    await patch('/forms/$formId/status', {'status': status});
  }

  // Listings
  Future<List<ProductListingItem>> getListings(
      {String status = '', int limit = 20, int offset = 0}) async {
    final data = await get(
        '/listings?status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => ProductListingItem.fromJson(e)).toList();
  }

  Future<ProductListingItem> getListing(String id) async {
    final data = await get('/listings/$id');
    return ProductListingItem.fromJson(data);
  }

  Future<ProductListingItem> createListing(Map<String, dynamic> body) async {
    final data = await post('/listings', body);
    return ProductListingItem.fromJson(data);
  }

  Future<ProductListingItem> updateListing(
      String id, Map<String, dynamic> body) async {
    final data = await put('/listings/$id', body);
    return ProductListingItem.fromJson(data);
  }

  Future<void> deleteListing(String id) async {
    await delete('/listings/$id');
  }

  Future<List<String>> addListingImage(String id, String imageUrl) async {
    final data = await post('/listings/$id/images', {'image_url': imageUrl});
    if (data is Map && data['images'] is List) {
      return (data['images'] as List).map((e) => e.toString()).toList();
    }
    return [];
  }

  Future<List<String>> removeListingImage(String id, String imageUrl) async {
    final data = await delete(
        '/listings/$id/images?image_url=${Uri.encodeComponent(imageUrl)}');
    if (data is Map && data['images'] is List) {
      return (data['images'] as List).map((e) => e.toString()).toList();
    }
    return [];
  }

  Future<List<String>> reorderListingImages(
      String id, List<String> images) async {
    final data = await put('/listings/$id/images/reorder', {'images': images});
    if (data is Map && data['images'] is List) {
      return (data['images'] as List).map((e) => e.toString()).toList();
    }
    return images;
  }

  Future<String> uploadAdminImage({
    required String filename,
    required List<int> bytes,
    String folder = 'categories',
  }) async {
    final headers = await _headers();
    headers.remove('Content-Type');
    final req =
        http.MultipartRequest('POST', Uri.parse('$baseUrl/images/upload'));
    req.headers.addAll(headers);
    req.fields['folder'] = folder;
    req.files.add(
      http.MultipartFile.fromBytes('image', bytes, filename: filename),
    );
    final streamed = await req.send();
    final res = await http.Response.fromStream(streamed);
    final decoded = jsonDecode(res.body);
    if (res.statusCode >= 200 &&
        res.statusCode < 300 &&
        decoded is Map &&
        decoded['success'] == true &&
        decoded['data'] is Map &&
        decoded['data']['image_url'] != null) {
      return decoded['data']['image_url'].toString();
    }
    final errMsg = (decoded is Map && decoded['error'] is Map)
        ? decoded['error']['message']?.toString()
        : null;
    throw Exception(errMsg ?? 'Image upload failed (${res.statusCode})');
  }

  Future<void> updateListingApproval(String id, String approval,
      {String? reviewNotes}) async {
    await patch('/listings/$id/approval', {
      'approval': approval,
      if (reviewNotes != null && reviewNotes.trim().isNotEmpty)
        'review_notes': reviewNotes.trim(),
    });
  }

  Future<void> updateListingStatus(String id, bool active) async {
    await patch('/listings/$id/status', {'active': active});
  }

  // Price & Detail Update Requests (Moderation)
  Future<List<ListingUpdateRequestItem>> getListingUpdateRequests(
      {String status = '', int limit = 50, int offset = 0}) async {
    final data = await get(
        '/listing-update-requests?status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => ListingUpdateRequestItem.fromJson(e)).toList();
  }

  Future<void> reviewListingUpdateRequest(String id,
      {required String status, String notes = ''}) async {
    await patch('/listing-update-requests/$id/review', {
      'status': status,
      'admin_notes': notes,
    });
  }

  // Admin Persisted Notifications
  Future<List<AdminNotificationItem>> getNotifications(
      {int limit = 50, int offset = 0}) async {
    final data = await get('/notifications?limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => AdminNotificationItem.fromJson(e)).toList();
  }

  Future<void> createNotification(Map<String, dynamic> body) async {
    await post('/notifications', body);
  }

  Future<void> markNotificationRead(String id) async {
    await patch('/notifications/$id/read', {});
  }

  // Orders
  Future<List<AdminOrderItem>> getOrders(
      {String status = '',
      String search = '',
      int limit = 20,
      int offset = 0}) async {
    final data = await get(
        '/orders?status=${Uri.encodeComponent(status)}&search=${Uri.encodeComponent(search)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => AdminOrderItem.fromJson(e)).toList();
  }

  Future<AdminOrderItem> getOrderDetails(String id) async {
    final data = await get('/orders/$id');
    return AdminOrderItem.fromJson(data);
  }

  Future<List<OrderStatusHistoryItem>> getOrderStatusHistory(
      String orderId) async {
    final data = await get('/orders/$orderId/history');
    if (data is List) {
      return data
          .map(
              (e) => OrderStatusHistoryItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<void> resolveOrderDispute(String id, String resolution) async {
    await patch('/orders/$id/dispute', {'resolution': resolution});
  }

  // Requests
  Future<List<QuotationRequestItem>> getQuotationRequests(
      {String status = '', int limit = 20, int offset = 0}) async {
    final data = await get(
        '/quotes/requests?status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = (data is Map<String, dynamic> && data['items'] is List)
        ? data['items'] as List
        : [];
    return items
        .map((e) => QuotationRequestItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  // Payments & Commission
  Future<List<PaymentRecordItem>> getPayments(
      {String type = '',
      String status = '',
      int limit = 20,
      int offset = 0}) async {
    final data = await get(
        '/finance/transactions?type=${Uri.encodeComponent(type)}&status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = (data is Map<String, dynamic> && data['items'] is List)
        ? data['items'] as List
        : [];
    return items
        .map((e) => PaymentRecordItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<Map<String, dynamic>>> getPayoutRequests(
      {String status = ''}) async {
    final data =
        await get('/finance/payouts?status=${Uri.encodeComponent(status)}');
    final items = (data is Map<String, dynamic> && data['items'] is List)
        ? data['items'] as List
        : [];
    return items
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> reviewPayoutRequest(String payoutId,
      {required String action,
      String bankReference = '',
      String adminNotes = ''}) async {
    await post('/finance/payouts/$payoutId/review', {
      'action': action,
      if (bankReference.isNotEmpty) 'bank_reference': bankReference,
      if (adminNotes.isNotEmpty) 'admin_notes': adminNotes,
    });
  }

  // Reviews & Reports
  Future<List<Map<String, dynamic>>> getReviews({String status = ''}) async {
    final data = await get('/reviews?status=${Uri.encodeComponent(status)}');
    final items = (data is Map<String, dynamic> && data['items'] is List)
        ? data['items'] as List
        : [];
    return items
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> moderateReview(String reviewId, String status) async {
    await patch('/reviews/$reviewId', {'status': status});
  }

  Future<List<Map<String, dynamic>>> getReports({String status = ''}) async {
    final data = await get('/reports?status=${Uri.encodeComponent(status)}');
    final items = (data is Map<String, dynamic> && data['items'] is List)
        ? data['items'] as List
        : [];
    return items
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> updateReport(String reportId,
      {required String status, String resolutionNotes = ''}) async {
    await patch('/reports/$reportId', {
      'status': status,
      if (resolutionNotes.isNotEmpty) 'resolution_notes': resolutionNotes,
    });
  }

  String getReviewsExportUrl() => '$baseUrl/reviews/export';

  Future<List<CommissionRuleItem>> getCommissionRules() async {
    final data = await get('/finance/commissions');
    if (data is List) {
      return data
          .map((e) => CommissionRuleItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<void> setCommissionRule(Map<String, dynamic> body) async {
    await put('/finance/commissions', body);
  }

  // Admins
  Future<List<AdminUser>> getAdmins() async {
    final data = await get('/admins');
    if (data is List) {
      return data
          .map((e) => AdminUser.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<void> createAdmin(Map<String, dynamic> body) async {
    await post('/admins', body);
  }

  Future<void> updateAdmin(String id, Map<String, dynamic> body) async {
    await patch('/admins/$id', body);
  }

  // Audit Logs
  Future<List<AuditLogItem>> getAuditLogs(
      {String entityType = '',
      String action = '',
      int limit = 20,
      int offset = 0}) async {
    final data = await get(
        '/audit-logs?entity_type=${Uri.encodeComponent(entityType)}&action=${Uri.encodeComponent(action)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => AuditLogItem.fromJson(e)).toList();
  }

  // Settings
  Future<Map<String, dynamic>> getSettings() async {
    return await get('/settings');
  }

  Future<void> updateSetting(String key, dynamic value) async {
    await put('/settings', {'key': key, 'value': value});
  }

  // Dynamic Service Components & Requirements (Phase 2)
  Future<List<Map<String, dynamic>>> getServiceComponents(
      {bool activeOnly = false}) async {
    final data = await get('/components?active_only=$activeOnly');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> getServiceComponent(String id) async {
    final data = await get('/components/$id');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> createServiceComponent(
      Map<String, dynamic> body) async {
    final data = await post('/components', body);
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> updateServiceComponent(
      String id, Map<String, dynamic> body) async {
    final data = await put('/components/$id', body);
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> deleteServiceComponent(String id) async {
    final data = await delete('/components/$id');
    return data is Map<String, dynamic> ? Map<String, dynamic>.from(data) : {};
  }

  Future<List<Map<String, dynamic>>> getComponentsForService(
      String serviceId) async {
    final data = await get('/services/$serviceId/components');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<List<Map<String, dynamic>>> getServicesForComponent(
      String componentId) async {
    final data = await get('/components/$componentId/services');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<void> mapComponentToService(
      String serviceId, Map<String, dynamic> body) async {
    await post('/services/$serviceId/components', body);
  }

  Future<List<Map<String, dynamic>>> configureServiceAddons(
      String serviceId, List<Map<String, dynamic>> addons) async {
    final data = await put('/services/$serviceId/addons', {'addons': addons});
    final items = data is Map ? (data['items'] as List<dynamic>? ?? []) : [];
    return items.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<void> removeComponentFromService(
      String serviceId, String componentId) async {
    await delete('/services/$serviceId/components/$componentId');
  }

  Future<List<Map<String, dynamic>>> getRequirementFields(
      String componentId) async {
    final data = await get('/components/$componentId/requirements');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> createRequirementField(
      String componentId, Map<String, dynamic> body) async {
    final data = await post('/components/$componentId/requirements', body);
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> updateRequirementField(
      String fieldId, Map<String, dynamic> body) async {
    final data = await put('/components/requirements/$fieldId', body);
    return Map<String, dynamic>.from(data as Map);
  }

  Future<void> reorderRequirementFields(
      String componentId, List<String> fieldIds) async {
    await put('/components/$componentId/requirements/reorder',
        {'field_ids': fieldIds});
  }

  Future<void> deleteRequirementField(String fieldId) async {
    await delete('/components/requirements/$fieldId');
  }

  // Promotional Banners & Carousel Config
  Future<List<PromotionalBannerItem>> getPromotionalBanners() async {
    final data = await get('/banners');
    final items = (data is Map ? data['items'] : null) as List<dynamic>? ?? [];
    return items
        .map((e) =>
            PromotionalBannerItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<PromotionalBannerItem> createPromotionalBanner(
      Map<String, dynamic> body) async {
    final data = await post('/banners', body);
    return PromotionalBannerItem.fromJson(
        Map<String, dynamic>.from(data as Map));
  }

  Future<PromotionalBannerItem> updatePromotionalBanner(
      String id, Map<String, dynamic> body) async {
    final data = await put('/banners/$id', body);
    return PromotionalBannerItem.fromJson(
        Map<String, dynamic>.from(data as Map));
  }

  Future<PromotionalBannerItem> updatePromotionalBannerStatus(
    String id, {
    bool? isActive,
    bool? isPublished,
  }) async {
    final payload = <String, dynamic>{};
    if (isActive != null) payload['is_active'] = isActive;
    if (isPublished != null) payload['is_published'] = isPublished;
    final data = await patch('/banners/$id/status', payload);
    return PromotionalBannerItem.fromJson(
        Map<String, dynamic>.from(data as Map));
  }

  Future<void> deletePromotionalBanner(String id) async {
    await delete('/banners/$id');
  }

  Future<BannerCarouselConfigModel> getBannerCarouselConfig() async {
    final data = await get('/banners/carousel-config');
    return BannerCarouselConfigModel.fromJson(
        data is Map ? Map<String, dynamic>.from(data) : {});
  }

  Future<BannerCarouselConfigModel> updateBannerCarouselConfig(
      BannerCarouselConfigModel cfg) async {
    final data = await put('/banners/carousel-config', cfg.toJson());
    return BannerCarouselConfigModel.fromJson(
        data is Map ? Map<String, dynamic>.from(data) : cfg.toJson());
  }

  Future<HomeServiceSectionsData> getHomeServiceSections() async {
    final data = await get('/home-sections');
    return HomeServiceSectionsData.fromJson(
        data is Map ? Map<String, dynamic>.from(data) : {});
  }

  Future<List<HomeServiceSectionEntry>> saveHomeServiceSection(
    String sectionType,
    List<HomeServiceSectionEntry> items,
  ) async {
    final payload = {
      'items': [
        for (int i = 0; i < items.length; i++) items[i].toSavePayload(i),
      ],
    };
    final data = await put('/home-sections/$sectionType', payload);
    final rawItems = (data is Map ? data['items'] : null) as List? ?? [];
    return rawItems
        .whereType<Map>()
        .map((e) =>
            HomeServiceSectionEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  // Inventory Monitoring & Stock Audit (Phase 4B)
  Future<Map<String, dynamic>> getInventoryOverview() async {
    final data = await get('/inventory/overview');
    return data is Map<String, dynamic>
        ? data
        : Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> getListingStockLedger(String listingId,
      {int limit = 50, int offset = 0}) async {
    final data = await get(
        '/listings/$listingId/stock-ledger?limit=$limit&offset=$offset');
    return data is Map<String, dynamic>
        ? data
        : Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> adjustListingStock(
      String listingId, Map<String, dynamic> body) async {
    final data = await post('/listings/$listingId/stock-adjust', body);
    return data is Map<String, dynamic>
        ? data
        : Map<String, dynamic>.from(data as Map);
  }
}

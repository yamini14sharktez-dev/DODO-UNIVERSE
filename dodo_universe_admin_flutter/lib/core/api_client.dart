import 'dart:convert';
import 'package:http/http.dart' as http;
import 'models.dart';

class AdminApiClient {
  static final AdminApiClient _instance = AdminApiClient._internal();
  factory AdminApiClient() => _instance;
  AdminApiClient._internal();

  String baseUrl = 'http://localhost:8080/api/v1/admin';
  String? accessToken;
  String? refreshToken;
  AdminUser? currentAdmin;

  void setTokens(String access, String refresh) {
    accessToken = access;
    refreshToken = refresh;
  }

  void clearTokens() {
    accessToken = null;
    refreshToken = null;
    currentAdmin = null;
  }

  Map<String, String> get _headers {
    final map = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    if (accessToken != null) {
      map['Authorization'] = 'Bearer $accessToken';
    }
    return map;
  }

  Future<dynamic> get(String path) async {
    final res = await http.get(Uri.parse('$baseUrl$path'), headers: _headers);
    return _handleResponse(res);
  }

  Future<dynamic> post(String path, dynamic body) async {
    final res = await http.post(
      Uri.parse('$baseUrl$path'),
      headers: _headers,
      body: jsonEncode(body),
    );
    return _handleResponse(res);
  }

  Future<dynamic> put(String path, dynamic body) async {
    final res = await http.put(
      Uri.parse('$baseUrl$path'),
      headers: _headers,
      body: jsonEncode(body),
    );
    return _handleResponse(res);
  }

  Future<dynamic> patch(String path, dynamic body) async {
    final res = await http.patch(
      Uri.parse('$baseUrl$path'),
      headers: _headers,
      body: jsonEncode(body),
    );
    return _handleResponse(res);
  }

  Future<dynamic> delete(String path) async {
    final res = await http.delete(Uri.parse('$baseUrl$path'), headers: _headers);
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
        if (err['error'] is Map<String, dynamic> && err['error']['message'] != null) {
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
    final data = (res is Map<String, dynamic> && res.containsKey('data') && res['data'] is Map<String, dynamic>)
        ? res['data'] as Map<String, dynamic>
        : res as Map<String, dynamic>;

    final tokens = data['tokens'] as Map<String, dynamic>? ?? {};
    accessToken = tokens['access_token']?.toString();
    refreshToken = tokens['refresh_token']?.toString();
    currentAdmin = AdminUser.fromJson(data['admin'] as Map<String, dynamic>? ?? {});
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
  Future<List<Person>> getPeople({String search = '', int limit = 20, int offset = 0}) async {
    final data = await get('/people?search=${Uri.encodeComponent(search)}&limit=$limit&offset=$offset');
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
  Future<List<GlobalVendorRegistrationItem>> getGlobalVendorRegistrations({String status = '', int limit = 20, int offset = 0}) async {
    final data = await get('/vendor-registrations?status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => GlobalVendorRegistrationItem.fromJson(e)).toList();
  }

  Future<GlobalVendorRegistrationItem> getGlobalVendorRegistrationDetails(String id) async {
    final data = await get('/vendor-registrations/$id');
    return GlobalVendorRegistrationItem.fromJson(data);
  }

  Future<void> reviewGlobalVendorRegistration(String id, {required String action, String notes = '', String rejectionReason = ''}) async {
    await post('/vendor-registrations/$id/review', {
      'action': action,
      'notes': notes,
      'rejection_reason': rejectionReason,
    });
  }

  // Vendor Applications (Service Qualifications - Stage 2)
  Future<List<VendorApplicationItem>> getVendorApplications({String status = '', int limit = 20, int offset = 0}) async {
    final data = await get('/vendor-applications?status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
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

  // Vendor Category Suggestions
  Future<List<VendorCategorySuggestionItem>> getCategorySuggestions({String status = '', int limit = 20, int offset = 0}) async {
    final data = await get('/category-suggestions?status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => VendorCategorySuggestionItem.fromJson(e)).toList();
  }

  Future<void> approveCategorySuggestion(String id, {String? parentId, String notes = ''}) async {
    await post('/category-suggestions/$id/approve', {
      if (parentId != null) 'parent_id': parentId,
      'notes': notes,
    });
  }

  Future<void> rejectCategorySuggestion(String id, {String notes = ''}) async {
    await post('/category-suggestions/$id/reject', {'notes': notes});
  }

  // Categories
  Future<List<ServiceCategoryItem>> getCategories() async {
    final data = await get('/categories');
    if (data is List) {
      return data.map((e) => ServiceCategoryItem.fromJson(e as Map<String, dynamic>)).toList();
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

  // Form Builder
  Future<Map<String, dynamic>> getFormDefinition(String target) async {
    final data = await get('/forms/$target');
    if (data is Map<String, dynamic>) {
      return data;
    }
    return {};
  }

  Future<void> saveFormDefinition(String target, Map<String, dynamic> body) async {
    await post('/forms/$target', body);
  }

  // Listings
  Future<List<ProductListingItem>> getListings({String status = '', int limit = 20, int offset = 0}) async {
    final data = await get('/listings?status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => ProductListingItem.fromJson(e)).toList();
  }

  Future<void> updateListingApproval(String id, String approval) async {
    await patch('/listings/$id/approval', {'approval': approval});
  }

  Future<void> updateListingStatus(String id, bool active) async {
    await patch('/listings/$id/status', {'active': active});
  }

  // Orders
  Future<List<AdminOrderItem>> getOrders({String status = '', String search = '', int limit = 20, int offset = 0}) async {
    final data = await get('/orders?status=${Uri.encodeComponent(status)}&search=${Uri.encodeComponent(search)}&limit=$limit&offset=$offset');
    final items = data['items'] as List<dynamic>? ?? [];
    return items.map((e) => AdminOrderItem.fromJson(e)).toList();
  }

  Future<AdminOrderItem> getOrderDetails(String id) async {
    final data = await get('/orders/$id');
    return AdminOrderItem.fromJson(data);
  }

  Future<List<OrderStatusHistoryItem>> getOrderStatusHistory(String orderId) async {
    final data = await get('/orders/$orderId/history');
    if (data is List) {
      return data.map((e) => OrderStatusHistoryItem.fromJson(e as Map<String, dynamic>)).toList();
    }
    return [];
  }

  Future<void> resolveOrderDispute(String id, String resolution) async {
    await patch('/orders/$id/dispute', {'resolution': resolution});
  }

  // Requests
  Future<List<QuotationRequestItem>> getQuotationRequests({String status = '', int limit = 20, int offset = 0}) async {
    final data = await get('/quotes/requests?status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = (data is Map<String, dynamic> && data['items'] is List) ? data['items'] as List : [];
    return items.map((e) => QuotationRequestItem.fromJson(e as Map<String, dynamic>)).toList();
  }

  // Payments & Commission
  Future<List<PaymentRecordItem>> getPayments({String type = '', String status = '', int limit = 20, int offset = 0}) async {
    final data = await get('/finance/transactions?type=${Uri.encodeComponent(type)}&status=${Uri.encodeComponent(status)}&limit=$limit&offset=$offset');
    final items = (data is Map<String, dynamic> && data['items'] is List) ? data['items'] as List : [];
    return items.map((e) => PaymentRecordItem.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<CommissionRuleItem>> getCommissionRules() async {
    final data = await get('/finance/commissions');
    if (data is List) {
      return data.map((e) => CommissionRuleItem.fromJson(e as Map<String, dynamic>)).toList();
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
      return data.map((e) => AdminUser.fromJson(e as Map<String, dynamic>)).toList();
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
  Future<List<AuditLogItem>> getAuditLogs({String entityType = '', String action = '', int limit = 20, int offset = 0}) async {
    final data = await get('/audit-logs?entity_type=${Uri.encodeComponent(entityType)}&action=${Uri.encodeComponent(action)}&limit=$limit&offset=$offset');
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
}

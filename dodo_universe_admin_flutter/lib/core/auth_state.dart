import 'package:flutter/material.dart';
import 'api_client.dart';
import 'models.dart';

class AdminAuthState extends ChangeNotifier {
  final AdminApiClient _api = AdminApiClient();
  bool _isLoading = false;
  bool _isInitialized = false;
  String? _errorMessage;

  AdminUser? get currentAdmin => _api.currentAdmin;
  bool get isAuthenticated => _api.currentAdmin != null;
  bool get isLoading => _isLoading;
  bool get isInitialized => _isInitialized;
  String? get errorMessage => _errorMessage;

  Future<void> checkSession() async {
    _isLoading = true;
    notifyListeners();
    try {
      await _api.restoreSession();
    } catch (_) {}
    _isLoading = false;
    _isInitialized = true;
    notifyListeners();
  }

  Future<bool> login(String identifier, String password) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _api.login(identifier, password);
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      _isLoading = false;
      final raw = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      if (raw.contains('Failed to fetch') ||
          raw.contains('Connection refused') ||
          raw.contains('SocketException')) {
        _errorMessage =
            'Cannot reach backend server at ${_api.baseUrl.replaceFirst(RegExp(r'/api/v1/admin$'), '')}. Please ensure the Go backend server is running.';
      } else {
        _errorMessage = raw;
      }
      notifyListeners();
      return false;
    }
  }

  Future<void> logout() async {
    await _api.logout();
    notifyListeners();
  }
}

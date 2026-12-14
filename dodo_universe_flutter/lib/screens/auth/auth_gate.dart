import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/auth/auth_service.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/config/app_config.dart';
import '../../core/supabase/supabase_client.dart';
import '../../core/theme/app_theme.dart';
import '../home_screen.dart';
import 'verify_email_screen.dart';

/// App authentication gate: Root entry point for DODO Universe.
///
/// Determines authentication and registration completion state:
/// 1. Shows a loading indicator while determining authentication state.
/// 2. If unauthenticated -> [WelcomeScreen].
/// 3. If authenticated and registration complete -> [Phase0Screen].
/// 4. If authenticated but registration incomplete -> resumes [VerifyEmailScreen].
/// 5. Dynamically reacts to session changes, expiration, and logouts.
class AuthGate extends StatefulWidget {
  final IAuthService? authService;
  final bool initialLoading;

  const AuthGate({
    super.key,
    this.authService,
    this.initialLoading = false,
  });

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final IAuthService _auth;
  StreamSubscription<AuthState>? _authSubscription;
  late bool _isLoading;
  User? _currentUser;
  bool _isTrustedComplete = false;
  bool _hasProfileQueryFailed = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _auth = widget.authService ??
        (AppConfig.current().useGoBackend
            ? GoAuthService.create()
            : AuthService.instance);
    _currentUser = _auth.currentUser;
    // Always start with loading true so unverified/restoring state never flashes Welcome/Login
    _isLoading = true;
    _initAuth();
  }

  Future<void> _verifyTrustedCompletion() async {
    final user = _currentUser;
    if (user == null) {
      if (!mounted) return;
      setState(() {
        _isTrustedComplete = false;
        _hasProfileQueryFailed = false;
        _isLoading = false;
      });
      return;
    }

    try {
      final isComplete = await _auth.getTrustedRegistrationStatus(user);
      if (!mounted) return;
      setState(() {
        _isTrustedComplete = isComplete;
        _hasProfileQueryFailed = false;
        _errorMessage = null;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isTrustedComplete = false;
        _hasProfileQueryFailed = true;
        _errorMessage =
            'Unable to verify registration profile. Please check your network connection.';
        _isLoading = false;
      });
    }
  }

  Future<void> _initAuth() async {
    if (_auth is GoAuthService) {
      await (_auth).restoreSession();
      if (!mounted) return;
      _currentUser = _auth.currentUser;
    } else if (widget.authService == null &&
        !AppConfig.current().useGoBackend &&
        !SupabaseManager.isInitialized) {
      await SupabaseManager.initialize();
      if (!mounted) return;
      _currentUser = _auth.currentUser;
    }

    _authSubscription = _auth.onAuthStateChange.listen((data) {
      if (!mounted) return;
      if (data.event == AuthChangeEvent.signedOut) {
        setState(() {
          _currentUser = null;
          _isTrustedComplete = false;
          _hasProfileQueryFailed = false;
          _isLoading = false;
        });
      } else {
        setState(() {
          _currentUser = data.session?.user ?? _auth.currentUser;
          _isLoading = true;
        });
        _verifyTrustedCompletion();
      }
    });

    if (_currentUser != null) {
      await _verifyTrustedCompletion();
    } else {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: AppTheme.backgroundLight,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: const BoxDecoration(
                  color: AppTheme.primaryGreenLight,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.school_rounded,
                  size: 38,
                  color: AppTheme.primaryGreen,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'DODO Universe',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.3,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Securing session & loading marketplace...',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 20),
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  key: Key('auth_gate_loading_indicator'),
                  strokeWidth: 2.5,
                  color: AppTheme.primaryGreen,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_hasProfileQueryFailed) {
      return Scaffold(
        backgroundColor: AppTheme.backgroundLight,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.wifi_off_rounded,
                  size: 56,
                  color: AppTheme.errorRed,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Connection Error',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _errorMessage ?? 'Unable to verify profile. Please retry.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 24),
                ElevatedButton.icon(
                  key: const Key('auth_gate_retry_button'),
                  onPressed: () {
                    setState(() {
                      _isLoading = true;
                    });
                    _verifyTrustedCompletion();
                  },
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final user = _currentUser;
    if (user == null) {
      // Guest browsing mode: allow visitors to explore services, categories,
      // and vendors immediately and prompt login only on protected actions.
      return HomeScreen(
        key: const ValueKey<String>('guest_home'),
        authService: _auth,
      );
    }

    if (_isTrustedComplete) {
      return HomeScreen(
        key: ValueKey<String>('auth_home_${user.id}'),
        authService: _auth,
      );
    }

    // Incomplete registration: resume email verification
    final fullName = (user.userMetadata?['full_name'] as String?) ?? '';
    final mobileNumber = user.phone ?? '';
    final email = user.newEmail ??
        user.email ??
        (user.userMetadata?['email'] as String?) ??
        '';

    return VerifyEmailScreen(
      fullName: fullName,
      mobileNumber: mobileNumber,
      email: email,
      authService: _auth,
      onVerifyOtp: (otp) async {
        final targetEmail = email.isNotEmpty
            ? email
            : (user.email ?? (user.userMetadata?['email'] as String?) ?? '');
        final res = await _auth.verifyEmailOtp(email: targetEmail, otp: otp);
        if (res.isSuccess) {
          if (mounted) {
            setState(() {
              _currentUser = _auth.currentUser;
              _isLoading = true;
            });
            await _verifyTrustedCompletion();
          }
          return true;
        }
        return false;
      },
      onEmailChanged: (newEmail) async {
        await _auth.attachEmail(email: newEmail);
      },
      onResendOtp: () async {
        await _auth.attachEmail(email: email);
      },
    );
  }
}

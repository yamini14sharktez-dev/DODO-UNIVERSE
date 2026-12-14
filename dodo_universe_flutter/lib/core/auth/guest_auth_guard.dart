import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../theme/app_theme.dart';
import '../../screens/auth/login_screen.dart';
import '../../screens/auth/register_screen.dart';
import 'auth_service.dart';
import 'go_auth_service.dart';

/// Helper for Guest Browsing + On-Demand Login across the Customer App.
///
/// Guests can browse the marketplace, categories, vendors, and listings freely.
/// When a guest attempts a protected action (checkout, booking, orders,
/// saved addresses, notifications, account, or provider portal), [requireAuth]
/// displays a clean sign-in modal offering Login or Create Account.
class GuestAuthGuard {
  GuestAuthGuard._();

  static IAuthService resolveAuth([IAuthService? authService]) {
    if (authService != null) return authService;
    return AppConfig.current().useGoBackend
        ? GoAuthService.instance
        : AuthService.instance;
  }

  static bool isAuthenticated([IAuthService? authService]) {
    return resolveAuth(authService).currentUser != null;
  }

  /// Ensures the user is signed in before running a protected action.
  ///
  /// Returns `true` immediately if already signed in. Otherwise opens a clean
  /// sign-in dialog and navigates to [LoginScreen] or [RegisterScreen] if the
  /// user chooses to sign in, returning `false` so the caller does not proceed
  /// while unauthenticated.
  static Future<bool> requireAuth(
    BuildContext context, {
    IAuthService? authService,
    required String actionDescription,
  }) async {
    final auth = resolveAuth(authService);
    if (auth.currentUser != null) return true;

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: AppTheme.surfaceWhite,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceMuted,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.lock_outline_rounded,
                        size: 22,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Sign in to continue',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.close_rounded,
                        color: AppTheme.textSecondary,
                      ),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Please sign in or create an account to $actionDescription.',
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 22),
                ElevatedButton(
                  key: const Key('guest_auth_login_button'),
                  onPressed: () => Navigator.pop(ctx, 'login'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.black,
                    foregroundColor: AppTheme.white,
                    elevation: 0,
                    minimumSize: const Size(double.infinity, 46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  child: const Text(
                    'Login',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  key: const Key('guest_auth_register_button'),
                  onPressed: () => Navigator.pop(ctx, 'register'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.textPrimary,
                    side: const BorderSide(color: AppTheme.borderFocused),
                    minimumSize: const Size(double.infinity, 46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  child: const Text(
                    'Create Account',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text(
                    'Continue Browsing',
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (!context.mounted) return auth.currentUser != null;

    if (choice == 'login') {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LoginScreen(authService: auth),
        ),
      );
    } else if (choice == 'register') {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => RegisterScreen(authService: auth),
        ),
      );
    }

    return auth.currentUser != null;
  }
}

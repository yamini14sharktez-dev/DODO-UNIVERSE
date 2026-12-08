import 'package:flutter/material.dart';
import 'core/auth_state.dart';
import 'core/sync/admin_auto_refresh_mixin.dart';
import 'core/theme.dart';
import 'screens/admin_shell_screen.dart';
import 'screens/login_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DodoUniverseAdminApp());
}

class DodoUniverseAdminApp extends StatefulWidget {
  const DodoUniverseAdminApp({super.key});

  @override
  State<DodoUniverseAdminApp> createState() => _DodoUniverseAdminAppState();
}

class _DodoUniverseAdminAppState extends State<DodoUniverseAdminApp> {
  final _authState = AdminAuthState();

  @override
  void initState() {
    super.initState();
    _authState.checkSession();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _authState,
      builder: (context, _) {
        Widget content;
        if (!_authState.isInitialized) {
          content = const Scaffold(
            body: Center(
              child: CircularProgressIndicator(color: AdminTheme.pine700),
            ),
          );
        } else if (_authState.isAuthenticated) {
          content = AdminShellScreen(authState: _authState);
        } else {
          content = LoginScreen(authState: _authState);
        }

        return MaterialApp(
          title: 'DODO Universe – Admin Panel',
          debugShowCheckedModeBanner: false,
          theme: AdminTheme.lightTheme,
          navigatorObservers: [adminRouteObserver],
          home: content,
        );
      },
    );
  }
}

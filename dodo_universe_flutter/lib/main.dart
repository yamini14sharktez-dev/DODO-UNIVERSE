import 'package:flutter/material.dart';
import 'core/auth/auth_service.dart';
import 'core/auth/go_auth_service.dart';
import 'core/config/app_config.dart';
import 'core/sync/auto_refresh_mixin.dart';
import 'core/theme/app_theme.dart';
import 'screens/auth/auth_gate.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = AppConfig.current();

  final goAuth = GoAuthService.create(baseUrl: config.apiBaseUrl);
  // Pre-restore session on startup so authentication state is determined before UI mounts
  await goAuth.restoreSession();

  runApp(DodoUniverseApp(authService: goAuth));
}

class DodoUniverseApp extends StatelessWidget {
  final IAuthService? authService;

  const DodoUniverseApp({super.key, this.authService});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DODO Universe',
      theme: AppTheme.lightTheme,
      themeMode: ThemeMode.light,
      debugShowCheckedModeBanner: false,
      navigatorObservers: [appRouteObserver],
      home: AuthGate(authService: authService),
    );
  }
}

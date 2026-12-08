import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/network/api_client.dart';
import 'core/network/session_manager.dart';
import 'core/theme/app_theme.dart';
import 'features/00_splash/splash_screen.dart';
import 'features/02_auth/login_screen.dart';
import 'features/03_dashboard/admin_dashboard_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const ManufacturingErpApp());
}

class ManufacturingErpApp extends StatefulWidget {
  const ManufacturingErpApp({super.key});

  @override
  State<ManufacturingErpApp> createState() => _ManufacturingErpAppState();
}

class _ManufacturingErpAppState extends State<ManufacturingErpApp>
    with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  Timer? _inactivityTimer;
  bool _isRedirectingToLogin = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ApiClient.onUnauthorized = () {
      _forceLogout('Session expired. Please log in again.');
    };
    _resetInactivityTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _inactivityTimer?.cancel();
    if (ApiClient.onUnauthorized != null) {
      ApiClient.onUnauthorized = null;
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkSessionOnResume();
    }
  }

  Future<void> _checkSessionOnResume() async {
    if (await SessionManager.isSessionExpired()) {
      await SessionManager.clearSession();
      _forceLogout('Logged out due to 30 minutes of inactivity.');
    } else {
      _onUserActivity();
    }
  }

  void _onUserActivity() {
    SessionManager.touchActivity();
    _resetInactivityTimer();
  }

  void _resetInactivityTimer() {
    _inactivityTimer?.cancel();
    _inactivityTimer = Timer(SessionManager.inactivityTimeout, () async {
      if (await SessionManager.isLoggedIn()) {
        await SessionManager.clearSession();
        _forceLogout('Logged out due to 30 minutes of inactivity.');
      }
    });
  }

  void _forceLogout(String message) {
    if (_isRedirectingToLogin) return;
    _isRedirectingToLogin = true;
    _navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
    _messengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: const Color(0xFFDC2626),
        behavior: SnackBarBehavior.floating,
      ),
    );
    Future.delayed(const Duration(seconds: 2), () {
      _isRedirectingToLogin = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.dark,
        systemNavigationBarDividerColor: Colors.transparent,
      ),
    );

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _onUserActivity(),
      onPointerSignal: (_) => _onUserActivity(),
      child: MaterialApp(
        navigatorKey: _navigatorKey,
        scaffoldMessengerKey: _messengerKey,
        title: 'Manufacturing ERP',
        debugShowCheckedModeBanner: false,
        themeMode: ThemeMode.light,
        theme: AppTheme.light(),
        // Keep system font scaling from shattering the dense ERP layouts
        // while still respecting users who prefer slightly larger text.
        builder: (context, child) {
          return MediaQuery.withClampedTextScaling(
            minScaleFactor: 0.9,
            maxScaleFactor: 1.2,
            child: child ?? const SizedBox.shrink(),
          );
        },
        // The splash only covers the home route on a cold start. Navigating
        // away from here does not replay it.
        home: const _ColdStartSplash(child: AuthGate()),
      ),
    );
  }
}

/// Plays the animated splash over the real first screen.
///
/// [child] is built immediately behind the splash, so when the circle reveal
/// finishes there is already a painted screen underneath and nothing pops in.
class _ColdStartSplash extends StatefulWidget {
  const _ColdStartSplash({required this.child});

  final Widget child;

  @override
  State<_ColdStartSplash> createState() => _ColdStartSplashState();
}

class _ColdStartSplashState extends State<_ColdStartSplash> {
  bool _showSplash = true;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_showSplash)
          SplashScreen(
            onFinished: () {
              if (mounted) {
                setState(() => _showSplash = false);
              }
            },
          ),
      ],
    );
  }
}

/// Automatically checks if the user is already logged in
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: SessionManager.getUserSession(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            backgroundColor: Color(0xFF050B12),
            body: Center(
              child: CircularProgressIndicator(color: Color(0xFF10B981)),
            ),
          );
        }

        final data = snapshot.data;
        if (data != null &&
            data['isLoggedIn'] == true &&
            (data['token'] as String).isNotEmpty) {
          // Stored session found -> Jump straight to Dashboard!
          return AdminDashboardScreen(
            companyName: data['companyName'] ?? 'Manufacturing Co',
            adminEmail: data['email'] ?? 'admin@erp.com',
            role: data['role'] ?? 'Super Admin',
          );
        }

        // No session found -> Show Login Screen
        return const LoginScreen();
      },
    );
  }
}

import 'dart:async';
import 'dart:ui';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'src/features/auth/login_screen.dart';
import 'src/features/home/role_home_screen.dart';
import 'src/features/notifications/mobile_notifications_screen.dart';
import 'src/features/privacy/mobile_privacy_acceptance_screen.dart';
import 'src/services/api_client.dart';
import 'src/services/auth_session.dart';
import 'src/services/mobile_fcm_service.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('[Startup] Flutter error: ${details.exception}');
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('[Startup] Unhandled platform error: $error');
    return true;
  };

  try {
    if (_supportsNativeFcm) {
      FirebaseMessaging.onBackgroundMessage(mobileFcmBackgroundHandler);
    }
  } catch (exception) {
    debugPrint(
      '[Startup] FCM background handler registration failed: $exception',
    );
  }

  runApp(const SchoolServiceApp());
}

class SchoolServiceApp extends StatelessWidget {
  const SchoolServiceApp({super.key, this.authSession});

  final AuthSession? authSession;

  @override
  Widget build(BuildContext context) {
    const seedColor = Color(0xFF146236);

    return MaterialApp(
      title: 'School Service Monitoring',
      debugShowCheckedModeBanner: false,
      navigatorKey: appNavigatorKey,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: seedColor),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        cardTheme: CardThemeData(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      home: AuthGate(authSession: authSession),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key, this.authSession});

  final AuthSession? authSession;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final AuthSession _authSession;
  late final MobileFcmService _mobileFcmService;
  AuthSessionData? _session;
  bool _isLoading = true;
  bool _isEndingInvalidSession = false;
  String? _loginMessage;

  @override
  void initState() {
    super.initState();
    _authSession = widget.authSession ?? AuthSession();
    _mobileFcmService = MobileFcmService(
      onNotificationTap: _handleNotificationTap,
    );
    ApiClient.onSessionInvalidated = _handleSessionInvalidated;
    _restoreSession();
  }

  @override
  void dispose() {
    if (ApiClient.onSessionInvalidated == _handleSessionInvalidated) {
      ApiClient.onSessionInvalidated = null;
    }
    _mobileFcmService.dispose();
    super.dispose();
  }

  Future<void> _restoreSession() async {
    AuthSessionData? savedSession;
    try {
      savedSession = await _authSession.load().timeout(
        const Duration(seconds: 3),
      );
    } catch (exception) {
      debugPrint('[Startup] Saved session load failed: $exception');
      await _authSession.clear();
      if (mounted) {
        setState(() {
          _session = null;
          _isLoading = false;
        });
      }
      return;
    }

    if (savedSession == null) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
      return;
    }

    try {
      final refreshed = await _authSession
          .refreshMe(savedSession.token)
          .timeout(const Duration(seconds: 8));
      if (!mounted) {
        return;
      }
      setState(() {
        _session = refreshed;
        _isLoading = false;
      });
      if (refreshed.hasAcceptedCurrentPrivacyTerms) {
        unawaited(_mobileFcmService.activate(refreshed));
      }
    } catch (exception) {
      debugPrint('[Startup] Session restore failed: $exception');
      await _authSession.clear();
      if (mounted) {
        setState(() {
          _session = null;
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _logout() async {
    final token = _session?.token;
    if (token != null) {
      await _mobileFcmService.unregister(token);
      await _authSession.logout(token);
    }

    setState(() {
      _session = null;
      _loginMessage = null;
    });
  }

  void _handleSessionInvalidated(String message) {
    final role = _session?.role;
    if (!shouldAutomaticallyEndInvalidSession(role) ||
        _isEndingInvalidSession) {
      return;
    }

    unawaited(_endInvalidSession(message));
  }

  Future<void> _endInvalidSession(String message) async {
    _isEndingInvalidSession = true;
    await _mobileFcmService.deactivateLocally();
    await _authSession.clear();

    if (mounted) {
      setState(() {
        _session = null;
        _loginMessage = message.toLowerCase().contains('inactive')
            ? 'Your account has been deactivated. Please contact your administrator.'
            : 'Your session has ended. Please log in again.';
      });
    }

    _isEndingInvalidSession = false;
  }

  void _handleNotificationTap(Map<String, dynamic> data) {
    final session = _session;
    final navigator = appNavigatorKey.currentState;
    if (session == null ||
        !session.hasAcceptedCurrentPrivacyTerms ||
        navigator == null) {
      return;
    }

    navigator.push(
      MaterialPageRoute(
        builder: (_) => MobileNotificationsScreen(session: session),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final session = _session;
    if (session != null) {
      if (!session.hasAcceptedCurrentPrivacyTerms) {
        return MobilePrivacyAcceptanceScreen(
          session: session,
          authSession: _authSession,
          onAccepted: (refreshed) {
            setState(() => _session = refreshed);
            unawaited(_mobileFcmService.activate(refreshed));
          },
          onLogout: _logout,
        );
      }

      return RoleHomeScreen(session: session, onLogout: _logout);
    }

    return LoginScreen(
      authSession: _authSession,
      initialMessage: _loginMessage,
      onLoggedIn: (session) {
        setState(() {
          _session = session;
          _loginMessage = null;
        });
        if (session.hasAcceptedCurrentPrivacyTerms) {
          unawaited(_mobileFcmService.activate(session));
        }
      },
    );
  }
}

bool get _supportsNativeFcm {
  if (kIsWeb) {
    return false;
  }

  return defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
}

bool shouldAutomaticallyEndInvalidSession(String? role) {
  return role == 'student' || role == 'parent';
}

import 'package:flutter/material.dart';

import 'src/features/auth/login_screen.dart';
import 'src/features/home/role_home_screen.dart';
import 'src/services/auth_session.dart';

void main() {
  runApp(const SchoolServiceApp());
}

class SchoolServiceApp extends StatelessWidget {
  const SchoolServiceApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seedColor = Color(0xFF146236);

    return MaterialApp(
      title: 'School Service',
      debugShowCheckedModeBanner: false,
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
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  final _authSession = AuthSession();
  AuthSessionData? _session;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    final savedSession = await _authSession.load();

    if (savedSession == null) {
      setState(() => _isLoading = false);
      return;
    }

    try {
      final refreshed = await _authSession.refreshMe(savedSession.token);
      setState(() {
        _session = refreshed;
        _isLoading = false;
      });
    } catch (_) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _logout() async {
    final token = _session?.token;
    if (token != null) {
      await _authSession.logout(token);
    }

    setState(() => _session = null);
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final session = _session;
    if (session != null) {
      return RoleHomeScreen(session: session, onLogout: _logout);
    }

    return LoginScreen(
      authSession: _authSession,
      onLoggedIn: (session) => setState(() => _session = session),
    );
  }
}

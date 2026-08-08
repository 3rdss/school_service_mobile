import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/api_config.dart';
import '../../services/auth_session.dart';
import '../../widgets/privacy_agreement_action.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.authSession,
    required this.onLoggedIn,
  });

  final AuthSession authSession;
  final ValueChanged<AuthSessionData> onLoggedIn;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _isLoading = false;
  bool _isPasswordVisible = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _passwordController.addListener(_handlePasswordChanged);
  }

  void _handlePasswordChanged() {
    if (!mounted) {
      return;
    }

    setState(() {
      if (_passwordController.text.isEmpty) {
        _isPasswordVisible = false;
      }
    });
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.removeListener(_handlePasswordChanged);
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final session = await widget.authSession.login(
        email: _emailController.text,
        password: _passwordController.text,
      );
      widget.onLoggedIn(session);
    } on AuthException catch (exception) {
      setState(() => _errorMessage = exception.message);
    } catch (_) {
      setState(
        () =>
            _errorMessage = 'Unable to login. Please check the API connection.',
      );
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _openRegistration(String path) async {
    await _openWebPage(
      path: path,
      configurationMessage:
          'Registration link is not configured. Set MOBILE_WEB_BASE_URL or use a MOBILE_API_BASE_URL ending in /api/mobile.',
      failureMessage: 'Unable to open the registration page. Please try again.',
    );
  }

  Future<void> _openForgotPassword() async {
    await _openWebPage(
      path: '/forgot-password',
      configurationMessage:
          'Forgot password link is not configured. Set MOBILE_WEB_BASE_URL or use a MOBILE_API_BASE_URL ending in /api/mobile.',
      failureMessage:
          'Unable to open the forgot password page. Please try again.',
    );
  }

  Future<void> _openWebPage({
    required String path,
    required String configurationMessage,
    required String failureMessage,
  }) async {
    final uri = ApiConfig.webUri(path);
    if (uri == null) {
      setState(() => _errorMessage = configurationMessage);
      return;
    }

    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        setState(() => _errorMessage = failureMessage);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = failureMessage);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _BrandHeader(),
                    const SizedBox(height: 28),
                    TextFormField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        prefixIcon: Icon(Icons.mail_outline),
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Email is required.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _passwordController,
                      obscureText: !_isPasswordVisible,
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _isLoading ? null : _submit(),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: _passwordController.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: _isPasswordVisible
                                    ? 'Hide password'
                                    : 'Show password',
                                onPressed: () {
                                  setState(() {
                                    _isPasswordVisible = !_isPasswordVisible;
                                  });
                                },
                                icon: Icon(
                                  _isPasswordVisible
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                              ),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Password is required.';
                        }
                        return null;
                      },
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _isLoading ? null : _openForgotPassword,
                        child: const Text('Forgot password?'),
                      ),
                    ),
                    if (_errorMessage != null) ...[
                      const SizedBox(height: 8),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.red.shade100),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(color: Colors.red.shade900),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: _isLoading ? null : _submit,
                      icon: _isLoading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.login),
                      label: Text(_isLoading ? 'Signing in...' : 'Sign in'),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Create an account',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey.shade700),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: _isLoading
                          ? null
                          : () => _openRegistration('/student/register'),
                      icon: const Icon(Icons.school_outlined),
                      label: const Text('Create student account'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: _isLoading
                          ? null
                          : () => _openRegistration('/parent/register'),
                      icon: const Icon(Icons.family_restroom_outlined),
                      label: const Text('Create parent account'),
                    ),
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: _isLoading
                          ? null
                          : () => PrivacyAgreementAction.open(context),
                      icon: const Icon(Icons.privacy_tip_outlined),
                      label: const Text('Privacy Notice & User Agreement'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final logoAsset = kIsWeb
        ? 'assets/branding/school-service-web-logo.png'
        : 'assets/branding/school-service-app-icon.png';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Image.asset(
            logoAsset,
            width: kIsWeb ? 168 : 124,
            fit: BoxFit.contain,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'School Service Monitoring',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Sign in with your approved school service account.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: Colors.grey.shade700,
          ),
        ),
      ],
    );
  }
}

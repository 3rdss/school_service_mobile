import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../config/api_config.dart';
import '../../services/auth_session.dart';
import '../../utils/mobile_web_launcher.dart';
import '../../widgets/privacy_agreement_action.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.authSession,
    required this.onLoggedIn,
    this.initialMessage,
  });

  final AuthSession authSession;
  final ValueChanged<AuthSessionData> onLoggedIn;
  final String? initialMessage;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _emailFocusNode = FocusNode();
  final _passwordController = TextEditingController();

  bool _isLoading = false;
  bool _isPasswordVisible = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _errorMessage = widget.initialMessage;
    _emailFocusNode.addListener(_handleEmailFocusChanged);
    _passwordController.addListener(_handlePasswordChanged);
  }

  void _handleEmailFocusChanged() {
    if (!_emailFocusNode.hasFocus) {
      _normalizeEmailInput();
    }
  }

  void _normalizeEmailInput() {
    final normalizedEmail = _emailController.text.trim().toLowerCase();
    if (_emailController.text == normalizedEmail) {
      return;
    }

    _emailController.value = TextEditingValue(
      text: normalizedEmail,
      selection: TextSelection.collapsed(offset: normalizedEmail.length),
    );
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
    _emailFocusNode.removeListener(_handleEmailFocusChanged);
    _emailFocusNode.dispose();
    _emailController.dispose();
    _passwordController.removeListener(_handlePasswordChanged);
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    _normalizeEmailInput();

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

  Future<void> _openForgotPassword() async {
    await _openWebPage(
      path: '/forgot-password?source=mobile',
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

    final opened = await launchMobileWebPage(uri);
    if (!opened && mounted) {
      setState(() => _errorMessage = failureMessage);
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
                      focusNode: _emailFocusNode,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        prefixIcon: Icon(Icons.mail_outline),
                      ),
                      validator: (value) {
                        final email = value?.trim() ?? '';
                        if (email.isEmpty) {
                          return 'Email is required.';
                        }
                        final emailPattern = RegExp(
                          r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
                        );
                        if (!emailPattern.hasMatch(email)) {
                          return 'Enter a valid email address.';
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
                      label: Text(_isLoading ? 'Logging in...' : 'Log in'),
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
          'Log in with your approved school service account.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: Colors.grey.shade700,
          ),
        ),
      ],
    );
  }
}

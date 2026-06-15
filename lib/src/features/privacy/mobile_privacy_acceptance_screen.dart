import 'package:flutter/material.dart';

import '../../services/auth_session.dart';
import '../../widgets/privacy_agreement_action.dart';

class MobilePrivacyAcceptanceScreen extends StatefulWidget {
  const MobilePrivacyAcceptanceScreen({
    super.key,
    required this.session,
    required this.authSession,
    required this.onAccepted,
    required this.onLogout,
  });

  final AuthSessionData session;
  final AuthSession authSession;
  final ValueChanged<AuthSessionData> onAccepted;
  final VoidCallback onLogout;

  @override
  State<MobilePrivacyAcceptanceScreen> createState() =>
      _MobilePrivacyAcceptanceScreenState();
}

class _MobilePrivacyAcceptanceScreenState
    extends State<MobilePrivacyAcceptanceScreen> {
  bool _hasAgreed = false;
  bool _isSubmitting = false;
  String? _errorMessage;

  Future<void> _accept() async {
    if (!_hasAgreed || _isSubmitting) {
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final refreshed = await widget.authSession.acceptPrivacyTerms(
        widget.session.token,
      );
      widget.onAccepted(refreshed);
    } on AuthException catch (exception) {
      setState(() => _errorMessage = exception.message);
    } catch (_) {
      setState(() {
        _errorMessage =
            'Unable to save your agreement. Please check your connection and try again.';
      });
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final version = widget.session.currentPrivacyTermsVersion;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Privacy Agreement'),
        actions: [
          TextButton(onPressed: widget.onLogout, child: const Text('Log out')),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(
                        Icons.privacy_tip_outlined,
                        size: 48,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Privacy Notice & User Agreement',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        version.isEmpty
                            ? 'Review and accept the current agreement before continuing.'
                            : 'Review and accept version $version before continuing.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey.shade700),
                      ),
                      const SizedBox(height: 20),
                      OutlinedButton.icon(
                        onPressed: _isSubmitting
                            ? null
                            : () => PrivacyAgreementAction.open(context),
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Open Full Agreement'),
                      ),
                      const SizedBox(height: 12),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _hasAgreed,
                        onChanged: _isSubmitting
                            ? null
                            : (value) {
                                setState(() => _hasAgreed = value == true);
                              },
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text(
                          'I have read and agree to the current Privacy Notice & User Agreement.',
                        ),
                      ),
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _errorMessage!,
                          style: TextStyle(color: Colors.red.shade800),
                        ),
                      ],
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _hasAgreed && !_isSubmitting
                            ? _accept
                            : null,
                        icon: _isSubmitting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.check_circle_outline),
                        label: Text(
                          _isSubmitting
                              ? 'Saving agreement...'
                              : 'I Agree & Continue',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

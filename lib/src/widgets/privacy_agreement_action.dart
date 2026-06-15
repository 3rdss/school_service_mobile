import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/api_config.dart';

class PrivacyAgreementAction extends StatelessWidget {
  const PrivacyAgreementAction({
    super.key,
    required this.onLogout,
    this.onFeedback,
  });

  final VoidCallback onLogout;
  final VoidCallback? onFeedback;

  static Future<void> open(BuildContext context) async {
    final uri = ApiConfig.webUri('/privacy-notice-user-agreement');
    if (uri == null) {
      _showMessage(
        context,
        'Privacy Notice link is not configured. Set MOBILE_WEB_BASE_URL.',
      );
      return;
    }

    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && context.mounted) {
        _showMessage(context, 'Unable to open the Privacy Notice.');
      }
    } catch (_) {
      if (context.mounted) {
        _showMessage(context, 'Unable to open the Privacy Notice.');
      }
    }
  }

  static void _showMessage(BuildContext context, String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'More options',
      onSelected: (value) {
        if (value == 'feedback') {
          onFeedback?.call();
        } else if (value == 'privacy') {
          open(context);
        } else if (value == 'logout') {
          onLogout();
        }
      },
      itemBuilder: (context) => [
        if (onFeedback != null)
          const PopupMenuItem(
            value: 'feedback',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.feedback_outlined),
              title: Text('Submit Feedback'),
            ),
          ),
        if (onFeedback != null) const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'privacy',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.privacy_tip_outlined),
            title: Text('Privacy Notice & User Agreement'),
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'logout',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.logout),
            title: Text('Log out'),
          ),
        ),
      ],
    );
  }
}

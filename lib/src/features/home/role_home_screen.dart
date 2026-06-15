import 'package:flutter/material.dart';

import '../admin/admin_dashboard_screen.dart';
import '../driver/driver_dashboard_screen.dart';
import '../parent/parent_dashboard_screen.dart';
import '../super_admin/super_admin_dashboard_screen.dart';
import '../student/student_dashboard_screen.dart';
import '../../services/auth_session.dart';
import '../../widgets/privacy_agreement_action.dart';

class RoleHomeScreen extends StatelessWidget {
  const RoleHomeScreen({
    super.key,
    required this.session,
    required this.onLogout,
  });

  final AuthSessionData session;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    if (session.role == 'student') {
      return StudentDashboardScreen(session: session, onLogout: onLogout);
    }

    if (session.role == 'admin') {
      return AdminDashboardScreen(session: session, onLogout: onLogout);
    }

    if (session.role == 'parent') {
      return ParentDashboardScreen(session: session, onLogout: onLogout);
    }

    if (session.role == 'driver') {
      return DriverDashboardScreen(session: session, onLogout: onLogout);
    }

    if (session.role == 'super_admin') {
      return SuperAdminDashboardScreen(session: session, onLogout: onLogout);
    }

    final user = session.user;
    final barangayId = user['barangay_id']?.toString() ?? 'N/A';

    return Scaffold(
      appBar: AppBar(
        title: const Text('School Service'),
        actions: [PrivacyAgreementAction(onLogout: onLogout)],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Welcome, ${session.name}',
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text('Role: ${session.role}'),
            Text('Barangay ID: $barangayId'),
            Text('Approval: ${session.approvalStatus}'),
            const SizedBox(height: 20),
            _RoleStatusCard(session: session),
            const SizedBox(height: 20),
            _NextStepCard(role: session.role),
          ],
        ),
      ),
    );
  }
}

class _RoleStatusCard extends StatelessWidget {
  const _RoleStatusCard({required this.session});

  final AuthSessionData session;

  @override
  Widget build(BuildContext context) {
    final color = session.isApproved ? Colors.green : Colors.orange;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(
              session.isApproved ? Icons.verified : Icons.info_outline,
              color: color,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                session.isApproved
                    ? 'Your mobile account is ready.'
                    : 'Your account can sign in, but approval is still required before live features are available.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NextStepCard extends StatelessWidget {
  const _NextStepCard({required this.role});

  final String role;

  @override
  Widget build(BuildContext context) {
    final label = switch (role) {
      'student' => 'Student dashboard screen is next.',
      'parent' => 'Parent dashboard screen is next.',
      'driver' => 'Driver dashboard screen is next.',
      _ => 'Mobile screen for this role can be added later.',
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Next build step',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(label),
          ],
        ),
      ),
    );
  }
}

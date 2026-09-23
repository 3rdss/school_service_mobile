import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../shared/widgets/utility_app_bar_accent.dart';

class StudentProfileScreen extends StatefulWidget {
  const StudentProfileScreen({
    super.key,
    required this.session,
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final ApiClient apiClient;

  @override
  State<StudentProfileScreen> createState() => _StudentProfileScreenState();
}

class _StudentProfileScreenState extends State<StudentProfileScreen> {
  late AuthSessionData _session;
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    _session = widget.session;
  }

  Map<String, dynamic> get _profile {
    final value = _session.payload['profile'];
    return value is Map<String, dynamic> ? value : <String, dynamic>{};
  }

  String _value(Object? value) => value?.toString().trim() ?? '';

  Future<void> _refreshProfile() async {
    if (_isRefreshing) {
      return;
    }
    setState(() => _isRefreshing = true);
    try {
      final response = await widget.apiClient.get(
        '/me',
        token: widget.session.token,
      );
      if (!response.isOk) {
        throw ApiClientException(response.message);
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _session = AuthSessionData(
          token: widget.session.token,
          payload: response.body,
        );
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Profile refreshed.')));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Unable to refresh profile.')),
          );
      }
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    final fullName = _value(profile['full_name']).isNotEmpty
        ? _value(profile['full_name'])
        : _session.name;
    final details = <(String, String, IconData)>[
      (
        'Student ID',
        _value(profile['student_id_number']),
        Icons.badge_outlined,
      ),
      ('Course', _value(profile['course']), Icons.school_outlined),
      ('Year Level', _value(profile['year_level']), Icons.stairs_outlined),
      ('Email', _value(_session.user['email']), Icons.email_outlined),
      (
        'Contact Number',
        _value(_session.user['contact_number']),
        Icons.phone_outlined,
      ),
    ].where((detail) => detail.$2.isNotEmpty).toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        bottom: utilityAppBarAccent,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _isRefreshing ? null : _refreshProfile,
            icon: UtilityRefreshIcon(isRefreshing: _isRefreshing),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF146236),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 30,
                    backgroundColor: Colors.white.withValues(alpha: 0.18),
                    child: const Icon(
                      Icons.person,
                      size: 32,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          fullName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _approvalLabel(_session.approvalStatus),
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Student details',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (details.isEmpty)
                      Text(
                        'No additional profile details are available.',
                        style: TextStyle(color: Colors.grey.shade700),
                      )
                    else
                      for (final detail in details)
                        _ProfileDetail(
                          label: detail.$1,
                          value: detail.$2,
                          icon: detail.$3,
                        ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Profile changes are managed through the secured web account.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade700),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileDetail extends StatelessWidget {
  const _ProfileDetail({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 21, color: const Color(0xFF146236)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: Colors.grey.shade700,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                SelectableText(value),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _approvalLabel(String status) {
  return switch (status.trim().toLowerCase()) {
    'approved' => 'Approved Student',
    'pending' => 'Registration Under Review',
    'rejected' => 'Registration Needs Changes',
    _ => 'Student Account',
  };
}

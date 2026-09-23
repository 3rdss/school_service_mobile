import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../shared/widgets/utility_app_bar_accent.dart';

class DriverProfileScreen extends StatefulWidget {
  const DriverProfileScreen({
    super.key,
    required this.session,
    required this.initialBusName,
    required this.initialRouteName,
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final String initialBusName;
  final String initialRouteName;
  final ApiClient apiClient;

  @override
  State<DriverProfileScreen> createState() => _DriverProfileScreenState();
}

class _DriverProfileScreenState extends State<DriverProfileScreen> {
  late AuthSessionData _session;
  late String _busName;
  late String _routeName;
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    _session = widget.session;
    _busName = widget.initialBusName;
    _routeName = widget.initialRouteName;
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
      final responses = await Future.wait([
        widget.apiClient.get('/me', token: widget.session.token),
        widget.apiClient.get('/driver/dashboard', token: widget.session.token),
      ]);
      final meResponse = responses[0];
      final dashboardResponse = responses[1];
      if (!meResponse.isOk) {
        throw ApiClientException(meResponse.message);
      }
      if (!dashboardResponse.isOk) {
        throw ApiClientException(dashboardResponse.message);
      }
      if (!mounted) {
        return;
      }

      final bus = _map(dashboardResponse.body['assigned_bus']);
      final route = _map(bus['route']);
      setState(() {
        _session = AuthSessionData(
          token: widget.session.token,
          payload: meResponse.body,
        );
        _busName = _value(bus['bus_name']);
        _routeName = _value(route['route_name']);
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
    final profileName = _value(profile['full_name']);
    final details = <(String, String, IconData)>[
      ('Assigned Bus', _busName, Icons.directions_bus_outlined),
      ('Route', _routeName, Icons.route_outlined),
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
                      Icons.badge_outlined,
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
                          profileName.isEmpty ? _session.name : profileName,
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
                          _session.isActive
                              ? 'Active Driver'
                              : 'Inactive Driver',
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
                      'Driver details',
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
                        _DriverProfileDetail(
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

class _DriverProfileDetail extends StatelessWidget {
  const _DriverProfileDetail({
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

Map<String, dynamic> _map(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  return <String, dynamic>{};
}

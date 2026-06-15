import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../notifications/mobile_notifications_screen.dart';
import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../widgets/privacy_agreement_action.dart';

const Color _superAdminBlue = Color(0xFF0F172A);
const Color _superAdminBlueSoft = Color(0xFFEFF2F7);
const Color _superAdminGold = Color(0xFFF4C542);

class SuperAdminDashboardScreen extends StatefulWidget {
  const SuperAdminDashboardScreen({
    super.key,
    required this.session,
    required this.onLogout,
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final VoidCallback onLogout;
  final ApiClient apiClient;

  @override
  State<SuperAdminDashboardScreen> createState() =>
      _SuperAdminDashboardScreenState();
}

class _SuperAdminDashboardScreenState extends State<SuperAdminDashboardScreen> {
  Map<String, dynamic>? _dashboard;
  bool _isRefreshing = false;
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadInitialDashboard();
  }

  Future<Map<String, dynamic>> _loadDashboard() async {
    final response = await widget.apiClient.get(
      '/super-admin/dashboard',
      token: widget.session.token,
    );

    if (!response.isOk) {
      throw ApiClientException(response.message);
    }

    return response.body;
  }

  Future<void> _loadInitialDashboard() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final dashboard = await _loadDashboard();
      if (!mounted) {
        return;
      }

      setState(() {
        _dashboard = dashboard;
        _isLoading = false;
      });
    } on ApiClientException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = exception.toString();
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = 'Unable to load the super-admin dashboard.';
        _isLoading = false;
      });
    }
  }

  Future<void> _refresh() async {
    if (_isRefreshing) {
      return;
    }

    setState(() {
      _isRefreshing = true;
    });

    try {
      final dashboard = await _loadDashboard();
      if (!mounted) {
        return;
      }

      setState(() {
        _dashboard = dashboard;
        _errorMessage = null;
      });
    } on ApiClientException catch (exception) {
      if (!mounted) {
        return;
      }

      if (_dashboard == null) {
        setState(() => _errorMessage = exception.toString());
      } else {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(exception.toString())));
      }
    } catch (_) {
      if (!mounted) {
        return;
      }

      const message = 'Unable to refresh the super-admin dashboard.';
      if (_dashboard == null) {
        setState(() => _errorMessage = message);
      } else {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  void _openNotifications() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => MobileNotificationsScreen(
          session: widget.session,
          apiClient: widget.apiClient,
        ),
      ),
    );
  }

  Future<void> _openWeb(String? url) async {
    if (url == null || url.isEmpty) {
      setState(() {
        _errorMessage = 'Web link is not available yet.';
      });
      return;
    }

    final uri = Uri.tryParse(url);
    if (uri == null) {
      setState(() {
        _errorMessage = 'Web link is not valid.';
      });
      return;
    }

    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      setState(() {
        _errorMessage = 'Unable to open the web page.';
      });
    }
  }

  int _asInt(dynamic value) => value is num ? value.toInt() : 0;

  String _asString(dynamic value, {String fallback = 'N/A'}) {
    final text = value?.toString().trim();
    return (text == null || text.isEmpty) ? fallback : text;
  }

  Map<String, dynamic> _mapOrEmpty(dynamic value) {
    return value is Map<String, dynamic> ? value : <String, dynamic>{};
  }

  List<Map<String, dynamic>> _listOfMaps(dynamic value) {
    if (value is! List) {
      return const <Map<String, dynamic>>[];
    }

    return value.whereType<Map<String, dynamic>>().toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Super Admin'),
        backgroundColor: _superAdminBlue,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Refresh dashboard',
            onPressed: _isRefreshing ? null : _refresh,
            icon: _isRefreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Notifications',
            onPressed: _openNotifications,
            icon: const Icon(Icons.notifications_none_outlined),
          ),
          PrivacyAgreementAction(onLogout: widget.onLogout),
        ],
      ),
      body: SafeArea(
        child: Builder(
          builder: (context) {
            final dashboard = _dashboard;

            if (_isLoading && dashboard == null) {
              return const _LoadingView();
            }

            if (dashboard == null) {
              return _ErrorView(
                message:
                    _errorMessage ?? 'No super-admin dashboard data returned.',
                onRetry: _loadInitialDashboard,
              );
            }

            return Stack(
              children: [
                RefreshIndicator(
                  onRefresh: _refresh,
                  child: Builder(
                    builder: (context) {
                      final data = dashboard;
                      final summary = _mapOrEmpty(data['summary']);
                      final webUrls = _mapOrEmpty(data['web_urls']);
                      final barangays = _listOfMaps(data['barangays']);

                      final unreadContactRequests = _asInt(
                        summary['unread_contact_requests'],
                      );
                      final metricCards = [
                        _MetricCard(
                          label: 'Unread Contact Requests',
                          value: unreadContactRequests.toString(),
                          icon: Icons.mark_email_unread_outlined,
                        ),
                        _MetricCard(
                          label: 'Barangays',
                          value: _asInt(summary['total_barangays']).toString(),
                          subtitle:
                              '${_asInt(summary['active_barangays'])} active, ${_asInt(summary['inactive_barangays'])} inactive',
                          icon: Icons.location_city_outlined,
                        ),
                        _MetricCard(
                          label: 'Barangay Admins',
                          value: _asInt(
                            summary['total_barangay_admins'],
                          ).toString(),
                          subtitle:
                              '${_asInt(summary['active_barangay_admins'])} active, ${_asInt(summary['inactive_barangay_admins'])} inactive',
                          icon: Icons.admin_panel_settings_outlined,
                        ),
                        _MetricCard(
                          label: 'Active Trips',
                          value: _asInt(summary['active_trips']).toString(),
                          subtitle: 'Running now',
                          icon: Icons.directions_bus_outlined,
                        ),
                        _MetricCard(
                          label: 'Students',
                          value: _asInt(summary['total_students']).toString(),
                          icon: Icons.school_outlined,
                        ),
                        _MetricCard(
                          label: 'Parents',
                          value: _asInt(summary['total_parents']).toString(),
                          icon: Icons.family_restroom_outlined,
                        ),
                        _MetricCard(
                          label: 'Drivers',
                          value: _asInt(summary['total_drivers']).toString(),
                          icon: Icons.badge_outlined,
                        ),
                        _MetricCard(
                          label: 'Buses / Routes',
                          value:
                              '${_asInt(summary['total_buses'])} / ${_asInt(summary['total_routes'])}',
                          icon: Icons.route_outlined,
                        ),
                      ];

                      return ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        children: [
                          _HeaderCard(
                            name: widget.session.name,
                            unreadContactRequests: unreadContactRequests,
                            onOpenDashboard: () => _openWeb(
                              _asString(webUrls['dashboard'], fallback: ''),
                            ),
                            onOpenManagement: () => _openWeb(
                              _asString(webUrls['management'], fallback: ''),
                            ),
                            onOpenContactRequests: () => _openWeb(
                              _asString(
                                webUrls['contact_requests'],
                                fallback: '',
                              ),
                            ),
                          ),
                          if (_errorMessage != null) ...[
                            const SizedBox(height: 12),
                            _InlineNotice(
                              message: _errorMessage!,
                              onDismiss: () =>
                                  setState(() => _errorMessage = null),
                            ),
                          ],
                          const SizedBox(height: 16),
                          Text(
                            'Barangay Health',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 12),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final columns = constraints.maxWidth < 320
                                  ? 1
                                  : 2;

                              return GridView.count(
                                crossAxisCount: columns,
                                mainAxisSpacing: 12,
                                crossAxisSpacing: 12,
                                mainAxisExtent: 156,
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                children: metricCards,
                              );
                            },
                          ),
                          const SizedBox(height: 8),
                          _SectionHeader(
                            title: 'Barangay Summary Cards',
                            subtitle:
                                'Read-only cards with a web shortcut for detail.',
                          ),
                          const SizedBox(height: 12),
                          if (barangays.isEmpty)
                            const _EmptyState(
                              message:
                                  'No barangay summaries are available yet.',
                            )
                          else
                            ...barangays.map(
                              (barangay) => Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: _BarangayCard(
                                  name: _asString(barangay['name']),
                                  isActive: barangay['is_active'] == true,
                                  adminsTotal: _asInt(barangay['admins_total']),
                                  adminsActive: _asInt(
                                    barangay['admins_active'],
                                  ),
                                  adminsInactive: _asInt(
                                    barangay['admins_inactive'],
                                  ),
                                  students: _asInt(barangay['students']),
                                  parents: _asInt(barangay['parents']),
                                  drivers: _asInt(barangay['drivers']),
                                  buses: _asInt(barangay['buses']),
                                  routes: _asInt(barangay['routes']),
                                  activeTrips: _asInt(barangay['active_trips']),
                                  availableBuses: _asInt(
                                    barangay['available_buses'],
                                  ),
                                  maintenanceBuses: _asInt(
                                    barangay['maintenance_buses'],
                                  ),
                                  unavailableBuses: _asInt(
                                    barangay['not_available_buses'],
                                  ),
                                  lastActivity: _asString(
                                    barangay['last_activity_label'],
                                  ),
                                  onOpenWeb: () => _openWeb(
                                    _asString(
                                      barangay['summary_url'],
                                      fallback: '',
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          const SizedBox(height: 12),
                          _SectionHeader(
                            title: 'Web Shortcuts',
                            subtitle: 'Heavy admin actions stay on the web.',
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: _WebActionButton(
                                  label: 'Manage on Web',
                                  icon: Icons.settings_outlined,
                                  onPressed: () => _openWeb(
                                    _asString(
                                      webUrls['management'],
                                      fallback: '',
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _WebActionButton(
                                  label: 'Contact Requests',
                                  icon: Icons.inbox_outlined,
                                  onPressed: () => _openWeb(
                                    _asString(
                                      webUrls['contact_requests'],
                                      fallback: '',
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
                if (_isRefreshing)
                  const Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: LinearProgressIndicator(),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
    required this.name,
    required this.unreadContactRequests,
    required this.onOpenDashboard,
    required this.onOpenManagement,
    required this.onOpenContactRequests,
  });

  final String name;
  final int unreadContactRequests;
  final VoidCallback onOpenDashboard;
  final VoidCallback onOpenManagement;
  final VoidCallback onOpenContactRequests;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Super Admin Dashboard',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Welcome, $name. This is a read-only mobile summary with web shortcuts for heavier tasks.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _PillCount(
                  label: 'Unread',
                  value: unreadContactRequests.toString(),
                ),
                const _RoleChip(label: 'Read only'),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onOpenDashboard,
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open in Web'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                backgroundColor: _superAdminBlue,
                foregroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onOpenManagement,
                    icon: const Icon(Icons.settings_outlined),
                    label: const Text('Manage on Web'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      foregroundColor: _superAdminBlue,
                      side: const BorderSide(color: _superAdminBlue),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onOpenContactRequests,
                    icon: const Icon(Icons.inbox_outlined),
                    label: const Text('Contact Requests'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      foregroundColor: _superAdminBlue,
                      side: const BorderSide(color: _superAdminBlue),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
    this.subtitle,
  });

  final String label;
  final String value;
  final String? subtitle;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: _superAdminBlue, size: 20),
            const SizedBox(height: 6),
            Text(
              value,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: Colors.grey.shade700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BarangayCard extends StatelessWidget {
  const _BarangayCard({
    required this.name,
    required this.isActive,
    required this.adminsTotal,
    required this.adminsActive,
    required this.adminsInactive,
    required this.students,
    required this.parents,
    required this.drivers,
    required this.buses,
    required this.routes,
    required this.activeTrips,
    required this.availableBuses,
    required this.maintenanceBuses,
    required this.unavailableBuses,
    required this.lastActivity,
    required this.onOpenWeb,
  });

  final String name;
  final bool isActive;
  final int adminsTotal;
  final int adminsActive;
  final int adminsInactive;
  final int students;
  final int parents;
  final int drivers;
  final int buses;
  final int routes;
  final int activeTrips;
  final int availableBuses;
  final int maintenanceBuses;
  final int unavailableBuses;
  final String lastActivity;
  final VoidCallback onOpenWeb;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Chip(
                  label: Text(isActive ? 'Active' : 'Inactive'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 10),
            _StatLine(
              children: [
                _MetricPill(label: 'Admins', value: adminsTotal.toString()),
                _MetricPill(label: 'Active', value: adminsActive.toString()),
                _MetricPill(
                  label: 'Inactive',
                  value: adminsInactive.toString(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _StatLine(
              children: [
                _MetricPill(label: 'Students', value: students.toString()),
                _MetricPill(label: 'Parents', value: parents.toString()),
                _MetricPill(label: 'Drivers', value: drivers.toString()),
              ],
            ),
            const SizedBox(height: 8),
            _StatLine(
              children: [
                _MetricPill(label: 'Buses', value: buses.toString()),
                _MetricPill(label: 'Routes', value: routes.toString()),
                _MetricPill(label: 'Trips', value: activeTrips.toString()),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Bus status: $availableBuses available, $maintenanceBuses maintenance, $unavailableBuses unavailable',
              style: const TextStyle(height: 1.3),
            ),
            const SizedBox(height: 4),
            Text(
              'Last activity: $lastActivity',
              style: TextStyle(color: Colors.grey.shade700),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: onOpenWeb,
                icon: const Icon(Icons.open_in_new),
                label: const Text('Open barangay summary on web'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _superAdminBlue,
                  side: const BorderSide(color: _superAdminBlue),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WebActionButton extends StatelessWidget {
  const _WebActionButton({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: _superAdminBlueSoft,
        foregroundColor: _superAdminBlue,
        side: const BorderSide(color: _superAdminBlue),
        minimumSize: const Size.fromHeight(48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.clip,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(subtitle),
      ],
    );
  }
}

class _RoleChip extends StatelessWidget {
  const _RoleChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Chip(
      avatar: const Icon(Icons.lock_outline, size: 16),
      label: Text(label),
      visualDensity: VisualDensity.compact,
      backgroundColor: _superAdminGold.withValues(alpha: 0.16),
      side: BorderSide(color: _superAdminGold.withValues(alpha: 0.45)),
    );
  }
}

class _PillCount extends StatelessWidget {
  const _PillCount({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Chip(
      label: Text('$label $value'),
      visualDensity: VisualDensity.compact,
      backgroundColor: _superAdminBlueSoft,
      side: BorderSide(color: _superAdminBlue.withValues(alpha: 0.25)),
    );
  }
}

class _MetricPill extends StatelessWidget {
  const _MetricPill({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 68),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFD8DEE8)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Colors.grey.shade700,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              fontSize: 18,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatLine extends StatelessWidget {
  const _StatLine({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var index = 0; index < children.length; index++) ...[
          Expanded(child: children[index]),
          if (index != children.length - 1) const SizedBox(width: 8),
        ],
      ],
    );
  }
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _superAdminBlueSoft,
      borderRadius: BorderRadius.circular(8),
      child: ListTile(
        leading: const Icon(Icons.info_outline),
        title: Text(message),
        trailing: IconButton(
          onPressed: onDismiss,
          icon: const Icon(Icons.close),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(padding: const EdgeInsets.all(16), child: Text(message)),
    );
  }
}

class _LoadingView extends StatelessWidget {
  const _LoadingView();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const SizedBox(height: 220),
        const Center(child: CircularProgressIndicator()),
      ],
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 140),
        Icon(Icons.error_outline, size: 48, color: Colors.red.shade400),
        const SizedBox(height: 12),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 16),
        Center(
          child: FilledButton.icon(
            onPressed: () => onRetry(),
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ),
      ],
    );
  }
}

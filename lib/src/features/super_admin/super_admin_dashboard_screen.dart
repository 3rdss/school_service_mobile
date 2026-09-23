import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../notifications/mobile_notifications_screen.dart';
import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../widgets/privacy_agreement_action.dart';
import 'super_admin_profile_screen.dart';

const Color _superAdminBlue = Color(0xFF146236);
const Color _superAdminBlueSoft = Color(0xFFD5F2DE);
const Color _superAdminGold = Color(0xFF146236);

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
  bool _notificationsOpen = false;
  int _selectedIndex = 0;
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
        _errorMessage = 'Unable to load the Super Admin dashboard.';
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

      const message = 'Unable to refresh the Super Admin dashboard.';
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

  Future<void> _openNotifications() async {
    if (_notificationsOpen) {
      return;
    }
    _notificationsOpen = true;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => MobileNotificationsScreen(
          session: widget.session,
          apiClient: widget.apiClient,
        ),
      ),
    );
    _notificationsOpen = false;
  }

  Future<void> _openWeb(String? url) async {
    if (url == null || url.isEmpty) {
      setState(() {
        _errorMessage = 'Web link is not available yet.';
      });
      return;
    }

    final uri = Uri.tryParse(url);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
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

  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text('You will need to log in again to use the app.'),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        actions: [
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Log Out'),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      widget.onLogout();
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
    const titles = ['Super Admin', 'Companies', 'Operations', 'Inbox', 'More'];
    return PopScope(
      canPop: _selectedIndex == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _selectedIndex != 0) {
          setState(() => _selectedIndex = 0);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(titles[_selectedIndex]),
          backgroundColor: Theme.of(context).colorScheme.surface,
          actions: [
            IconButton(
              tooltip: 'Refresh dashboard',
              onPressed: _isRefreshing ? null : _refresh,
              icon: _isRefreshing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: 'Notifications',
              onPressed: _openNotifications,
              icon: const Icon(Icons.notifications_none_outlined),
            ),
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
                      _errorMessage ??
                      'No Super Admin dashboard data was returned.',
                  onRetry: _loadInitialDashboard,
                );
              }

              final summary = _mapOrEmpty(dashboard['summary']);
              final webUrls = _mapOrEmpty(dashboard['web_urls']);
              final companies = _listOfMaps(dashboard['barangays']);
              final unreadContactRequests = _asInt(
                summary['unread_contact_requests'],
              );
              final companyMetrics = [
                _MetricCard(
                  label: 'Companies',
                  value: _asInt(summary['total_barangays']).toString(),
                  subtitle:
                      '${_asInt(summary['active_barangays'])} active, ${_asInt(summary['inactive_barangays'])} inactive',
                  icon: Icons.business_outlined,
                ),
                _MetricCard(
                  label: 'Company Admins',
                  value: _asInt(summary['total_barangay_admins']).toString(),
                  subtitle:
                      '${_asInt(summary['active_barangay_admins'])} active, ${_asInt(summary['inactive_barangay_admins'])} inactive',
                  icon: Icons.admin_panel_settings_outlined,
                ),
              ];
              final operationMetrics = [
                _MetricCard(
                  label: 'Active Trips',
                  value: _asInt(summary['active_trips']).toString(),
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
                  label: 'Buses',
                  value: _asInt(summary['total_buses']).toString(),
                  icon: Icons.directions_bus_outlined,
                ),
                _MetricCard(
                  label: 'Routes',
                  value: _asInt(summary['total_routes']).toString(),
                  icon: Icons.route_outlined,
                ),
              ];
              final pages = <Widget>[
                _SuperAdminPage(
                  storageKey: 'super-admin-home',
                  onRefresh: _refresh,
                  children: [
                    _HeaderCard(
                      name: widget.session.name,
                      unreadContactRequests: unreadContactRequests,
                      onOpenDashboard: () => _openWeb(
                        _asString(webUrls['dashboard'], fallback: ''),
                      ),
                    ),
                    if (_errorMessage != null) ...[
                      const SizedBox(height: 12),
                      _InlineNotice(
                        message: _errorMessage!,
                        onDismiss: () => setState(() => _errorMessage = null),
                      ),
                    ],
                    const SizedBox(height: 16),
                    const _SectionHeader(
                      title: 'System at a Glance',
                      subtitle: 'Current read-only Company and Trip status.',
                    ),
                    const SizedBox(height: 12),
                    _SummaryGrid(
                      children: [
                        ...companyMetrics,
                        _MetricCard(
                          label: 'Active Trips',
                          value: _asInt(summary['active_trips']).toString(),
                          icon: Icons.directions_bus_outlined,
                        ),
                        _MetricCard(
                          label: 'Unread Requests',
                          value: unreadContactRequests.toString(),
                          icon: Icons.mark_email_unread_outlined,
                        ),
                      ],
                    ),
                  ],
                ),
                _SuperAdminPage(
                  storageKey: 'super-admin-companies',
                  onRefresh: _refresh,
                  children: [
                    const _SectionHeader(
                      title: 'Company Summaries',
                      subtitle: 'Read-only operational cards for each Company.',
                    ),
                    const SizedBox(height: 12),
                    if (companies.isEmpty)
                      const _EmptyState(
                        message: 'No Company summaries are available yet.',
                      )
                    else
                      ...companies.map(
                        (company) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _BarangayCard(
                            name: _asString(company['name']),
                            isActive: company['is_active'] == true,
                            adminsTotal: _asInt(company['admins_total']),
                            adminsActive: _asInt(company['admins_active']),
                            adminsInactive: _asInt(company['admins_inactive']),
                            students: _asInt(company['students']),
                            parents: _asInt(company['parents']),
                            drivers: _asInt(company['drivers']),
                            buses: _asInt(company['buses']),
                            routes: _asInt(company['routes']),
                            activeTrips: _asInt(company['active_trips']),
                            availableBuses: _asInt(company['available_buses']),
                            maintenanceBuses: _asInt(
                              company['maintenance_buses'],
                            ),
                            unavailableBuses: _asInt(
                              company['not_available_buses'],
                            ),
                            lastActivity: _asString(
                              company['last_activity_label'],
                            ),
                            onOpenWeb: () => _openWeb(
                              _asString(company['summary_url'], fallback: ''),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                _SuperAdminPage(
                  storageKey: 'super-admin-operations',
                  onRefresh: _refresh,
                  children: [
                    const _SectionHeader(
                      title: 'System Operations',
                      subtitle: 'Read-only totals across official Companies.',
                    ),
                    const SizedBox(height: 12),
                    _SummaryGrid(children: operationMetrics),
                  ],
                ),
                _SuperAdminPage(
                  storageKey: 'super-admin-inbox',
                  onRefresh: _refresh,
                  children: [
                    const _SectionHeader(
                      title: 'Contact Requests',
                      subtitle: 'Review and management remain on Laravel web.',
                    ),
                    const SizedBox(height: 12),
                    _InboxCard(
                      unreadCount: unreadContactRequests,
                      onOpenWeb: () => _openWeb(
                        _asString(webUrls['contact_requests'], fallback: ''),
                      ),
                    ),
                  ],
                ),
                _SuperAdminPage(
                  storageKey: 'super-admin-more',
                  onRefresh: _refresh,
                  children: [
                    _SuperAdminAccountCard(
                      name: widget.session.name,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SuperAdminProfileScreen(
                            session: widget.session,
                            apiClient: widget.apiClient,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const _SectionHeader(
                      title: 'Open on Laravel Web',
                      subtitle:
                          'Company management and destructive actions stay on the secured website.',
                    ),
                    const SizedBox(height: 10),
                    _SuperAdminMoreTile(
                      icon: Icons.business_outlined,
                      title: 'Company Management',
                      subtitle:
                          'Companies, Company Admins, archives, and maintenance.',
                      onTap: () => _openWeb(
                        _asString(webUrls['management'], fallback: ''),
                      ),
                    ),
                    _SuperAdminMoreTile(
                      icon: Icons.inbox_outlined,
                      title: 'Contact Requests',
                      subtitle: 'Open the secured web inbox.',
                      onTap: () => _openWeb(
                        _asString(webUrls['contact_requests'], fallback: ''),
                      ),
                    ),
                    _SuperAdminMoreTile(
                      icon: Icons.privacy_tip_outlined,
                      title: 'Privacy',
                      subtitle: 'Open the Privacy Notice & User Agreement.',
                      onTap: () => PrivacyAgreementAction.open(context),
                    ),
                    _SuperAdminMoreTile(
                      icon: Icons.logout,
                      title: 'Log Out',
                      subtitle: 'End this session on this device.',
                      isDestructive: true,
                      onTap: _confirmLogout,
                    ),
                  ],
                ),
              ];

              return Stack(
                children: [
                  IndexedStack(index: _selectedIndex, children: pages),
                  if (_isRefreshing && _selectedIndex == 0)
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
        bottomNavigationBar: NavigationBar(
          selectedIndex: _selectedIndex,
          indicatorColor: const Color(0xFFD5F2DE),
          onDestinationSelected: (index) {
            if (index != _selectedIndex) {
              setState(() => _selectedIndex = index);
            }
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.business_outlined),
              selectedIcon: Icon(Icons.business),
              label: 'Companies',
            ),
            NavigationDestination(
              icon: Icon(Icons.monitor_heart_outlined),
              selectedIcon: Icon(Icons.monitor_heart),
              label: 'Operations',
            ),
            NavigationDestination(
              icon: Icon(Icons.inbox_outlined),
              selectedIcon: Icon(Icons.inbox),
              label: 'Inbox',
            ),
            NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
          ],
        ),
      ),
    );
  }
}

class _SuperAdminPage extends StatelessWidget {
  const _SuperAdminPage({
    required this.storageKey,
    required this.onRefresh,
    required this.children,
  });

  final String storageKey;
  final Future<void> Function() onRefresh;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        key: PageStorageKey<String>(storageKey),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: children,
      ),
    );
  }
}

class _SummaryGrid extends StatelessWidget {
  const _SummaryGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth < 320 ? 1 : 2;
        return GridView.count(
          crossAxisCount: columns,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          mainAxisExtent: columns == 1 ? 140 : 156,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: children,
        );
      },
    );
  }
}

class _InboxCard extends StatelessWidget {
  const _InboxCard({required this.unreadCount, required this.onOpenWeb});

  final int unreadCount;
  final VoidCallback onOpenWeb;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              unreadCount > 0
                  ? Icons.mark_email_unread_outlined
                  : Icons.inbox_outlined,
              color: _superAdminBlue,
              size: 30,
            ),
            const SizedBox(height: 12),
            Text(
              unreadCount == 1
                  ? '1 unread request'
                  : '$unreadCount unread requests',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              'The mobile app shows the current count only. Review, archive, restore, and delete actions stay on Laravel web.',
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: onOpenWeb,
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open Contact Requests'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SuperAdminAccountCard extends StatelessWidget {
  const _SuperAdminAccountCard({required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const CircleAvatar(
                radius: 26,
                backgroundColor: _superAdminBlueSoft,
                child: Icon(Icons.security_outlined, color: _superAdminBlue),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Profile',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: _superAdminBlue,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Text('Super Admin account'),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

class _SuperAdminMoreTile extends StatelessWidget {
  const _SuperAdminMoreTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.isDestructive = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    final color = isDestructive
        ? Theme.of(context).colorScheme.error
        : _superAdminBlue;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        minVerticalPadding: 12,
        leading: Icon(icon, color: color),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
    required this.name,
    required this.unreadContactRequests,
    required this.onOpenDashboard,
  });

  final String name;
  final int unreadContactRequests;
  final VoidCallback onOpenDashboard;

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
                label: const Text('Open Company summary on web'),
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
          tooltip: 'Dismiss notice',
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

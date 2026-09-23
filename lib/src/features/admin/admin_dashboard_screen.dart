import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../notifications/mobile_notifications_screen.dart';
import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../widgets/privacy_agreement_action.dart';
import 'admin_profile_screen.dart';

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({
    super.key,
    required this.session,
    required this.onLogout,
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final VoidCallback onLogout;
  final ApiClient apiClient;

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  Map<String, dynamic>? _dashboard;
  bool _isLoading = true;
  bool _isRefreshing = false;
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
      '/admin/dashboard',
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
        _errorMessage = 'Unable to load the Company Admin dashboard.';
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

      const message = 'Unable to refresh the Company Admin dashboard.';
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
        builder: (_) => MobileNotificationsScreen(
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
    final titles = ['Company Admin', 'Overview', 'Activity', 'Updates', 'More'];
    return PopScope(
      canPop: _selectedIndex == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _selectedIndex != 0) {
          setState(() => _selectedIndex = 0);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Theme.of(context).colorScheme.surface,
          title: Text(titles[_selectedIndex]),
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
                      'No Company Admin dashboard data was returned.',
                  onRetry: _loadInitialDashboard,
                );
              }

              final summary = _mapOrEmpty(dashboard['summary']);
              final webUrls = _mapOrEmpty(dashboard['web_urls']);
              final dashboardInfo = _mapOrEmpty(dashboard['dashboard']);
              final company = _mapOrEmpty(dashboardInfo['barangay']);
              final recentActivities = _listOfMaps(
                dashboard['recent_activities'],
              );
              final recentAnnouncements = _listOfMaps(
                dashboard['recent_announcements'],
              );
              final recentFeedback = _listOfMaps(dashboard['recent_feedback']);

              final coreSummaryCards = [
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
                _MetricCard(
                  label: 'Schedules',
                  value: _asInt(summary['total_schedules']).toString(),
                  icon: Icons.event_outlined,
                ),
                _MetricCard(
                  label: 'Pickup Points',
                  value: _asInt(summary['total_pickup_points']).toString(),
                  icon: Icons.place_outlined,
                ),
              ];
              final operationSummaryCards = [
                _MetricCard(
                  label: 'Active Trips',
                  value: _asInt(summary['active_trips']).toString(),
                  icon: Icons.directions_bus_outlined,
                ),
                _MetricCard(
                  label: 'Available Buses',
                  value: _asInt(summary['available_buses']).toString(),
                  icon: Icons.directions_bus_filled_outlined,
                ),
                _MetricCard(
                  label: 'Waiting Requests',
                  value: _asInt(summary['active_waiting_requests']).toString(),
                  icon: Icons.front_hand_outlined,
                ),
                _MetricCard(
                  label: 'Announcements',
                  value: _asInt(summary['active_announcements']).toString(),
                  icon: Icons.campaign_outlined,
                ),
                _MetricCard(
                  label: 'Submitted Feedback',
                  value: _asInt(summary['submitted_feedback']).toString(),
                  icon: Icons.feedback_outlined,
                ),
                _MetricCard(
                  label: 'Overspeed Events',
                  value: _asInt(summary['overspeed_events']).toString(),
                  icon: Icons.speed_outlined,
                ),
              ];

              final pages = <Widget>[
                _AdminPage(
                  storageKey: 'company-admin-home',
                  onRefresh: _refresh,
                  children: [
                    _HeaderCard(
                      companyName: _asString(company['name']),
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
                      title: 'Today at a Glance',
                      subtitle: 'Current operational status for your Company.',
                    ),
                    const SizedBox(height: 10),
                    _SummaryGrid(children: operationSummaryCards),
                  ],
                ),
                _AdminPage(
                  storageKey: 'company-admin-overview',
                  onRefresh: _refresh,
                  children: [
                    const _SectionHeader(
                      title: 'Company Overview',
                      subtitle: 'Read-only people, fleet, and route totals.',
                    ),
                    const SizedBox(height: 10),
                    _SummaryGrid(children: coreSummaryCards),
                    const SizedBox(height: 16),
                    const _SectionHeader(
                      title: 'Operations',
                      subtitle: 'Current read-only operating totals.',
                    ),
                    const SizedBox(height: 10),
                    _SummaryGrid(children: operationSummaryCards),
                  ],
                ),
                _AdminPage(
                  storageKey: 'company-admin-activity',
                  onRefresh: _refresh,
                  children: [
                    _SectionHeader(
                      title: 'Recent Activity',
                      subtitle: 'Approvals, trips, and boarding updates.',
                    ),
                    const SizedBox(height: 12),
                    if (recentActivities.isEmpty)
                      const _EmptyState(
                        message: 'No recent activity data is available yet.',
                      )
                    else
                      ...recentActivities.map(
                        (activity) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _ActivityCard(
                            type: _asString(activity['type']),
                            details: _asString(activity['details']),
                            date: _asString(activity['date']),
                          ),
                        ),
                      ),
                  ],
                ),
                _AdminPage(
                  storageKey: 'company-admin-updates',
                  onRefresh: _refresh,
                  children: [
                    _SectionHeader(
                      title: 'Latest Announcements',
                      subtitle: 'Active announcements for your Company.',
                    ),
                    const SizedBox(height: 10),
                    if (recentAnnouncements.isEmpty)
                      const _EmptyState(message: 'No active announcements yet.')
                    else
                      ...recentAnnouncements.map(
                        (announcement) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _AnnouncementCard(
                            title: _asString(announcement['title']),
                            body: _asString(announcement['body']),
                            date: _asString(announcement['date']),
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    _SectionHeader(
                      title: 'Latest Feedback',
                      subtitle: 'Recent student reports and concerns.',
                    ),
                    const SizedBox(height: 10),
                    if (recentFeedback.isEmpty)
                      const _EmptyState(message: 'No student feedback yet.')
                    else
                      ...recentFeedback.map(
                        (feedback) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _FeedbackCard(
                            subject: _asString(feedback['subject']),
                            studentName: _asString(feedback['student_name']),
                            category: _asString(feedback['category']),
                            status: _asString(feedback['status']),
                            date: _asString(feedback['date']),
                          ),
                        ),
                      ),
                  ],
                ),
                _AdminPage(
                  storageKey: 'company-admin-more',
                  onRefresh: _refresh,
                  children: [
                    _AccountCard(
                      name: widget.session.name,
                      companyName: _asString(company['name']),
                      approvalStatus: widget.session.approvalStatus,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => AdminProfileScreen(
                            session: widget.session,
                            companyName: _asString(company['name']),
                            apiClient: widget.apiClient,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const _SectionHeader(
                      title: 'Open on Laravel Web',
                      subtitle:
                          'Management and detailed reports remain on the secured website.',
                    ),
                    const SizedBox(height: 10),
                    _WebShortcutGroup(
                      storageKey: 'company-admin-management-shortcuts',
                      icon: Icons.people_outline,
                      title: 'Management',
                      subtitle: 'Students, Parents, and Drivers',
                      shortcuts: [
                        _WebShortcut(
                          'Students',
                          Icons.school_outlined,
                          () => _openWeb(
                            _asString(webUrls['students'], fallback: ''),
                          ),
                        ),
                        _WebShortcut(
                          'Parents',
                          Icons.family_restroom_outlined,
                          () => _openWeb(
                            _asString(webUrls['parents'], fallback: ''),
                          ),
                        ),
                        _WebShortcut(
                          'Drivers',
                          Icons.badge_outlined,
                          () => _openWeb(
                            _asString(webUrls['drivers'], fallback: ''),
                          ),
                        ),
                      ],
                    ),
                    _WebShortcutGroup(
                      storageKey: 'company-admin-operations-shortcuts',
                      icon: Icons.directions_bus_outlined,
                      title: 'Operations',
                      subtitle: 'Buses, routes, schedules, and monitoring',
                      shortcuts: [
                        _WebShortcut(
                          'Buses',
                          Icons.directions_bus_outlined,
                          () => _openWeb(
                            _asString(webUrls['buses'], fallback: ''),
                          ),
                        ),
                        _WebShortcut(
                          'Routes',
                          Icons.route_outlined,
                          () => _openWeb(
                            _asString(webUrls['routes'], fallback: ''),
                          ),
                        ),
                        _WebShortcut(
                          'Schedules',
                          Icons.event_outlined,
                          () => _openWeb(
                            _asString(webUrls['schedules'], fallback: ''),
                          ),
                        ),
                        _WebShortcut(
                          'Pickup Points',
                          Icons.place_outlined,
                          () => _openWeb(
                            _asString(webUrls['pickup_points'], fallback: ''),
                          ),
                        ),
                        _WebShortcut(
                          'Announcements',
                          Icons.campaign_outlined,
                          () => _openWeb(
                            _asString(webUrls['announcements'], fallback: ''),
                          ),
                        ),
                        _WebShortcut(
                          'Live Monitoring',
                          Icons.location_searching,
                          () => _openWeb(
                            _asString(webUrls['live_monitoring'], fallback: ''),
                          ),
                        ),
                      ],
                    ),
                    _WebShortcutGroup(
                      storageKey: 'company-admin-reports-shortcuts',
                      icon: Icons.analytics_outlined,
                      title: 'Reports',
                      subtitle: 'Analytics, logs, feedback, and history',
                      shortcuts: [
                        _WebShortcut(
                          'Analytics',
                          Icons.analytics_outlined,
                          () => _openWeb(
                            _asString(webUrls['analytics'], fallback: ''),
                          ),
                        ),
                        _WebShortcut(
                          'Audit Logs',
                          Icons.history_outlined,
                          () => _openWeb(
                            _asString(webUrls['audit_logs'], fallback: ''),
                          ),
                        ),
                        _WebShortcut(
                          'Reports / Feedback',
                          Icons.feedback_outlined,
                          () => _openWeb(
                            _asString(webUrls['feedback'], fallback: ''),
                          ),
                        ),
                        _WebShortcut(
                          'Trip History',
                          Icons.route_outlined,
                          () => _openWeb(
                            _asString(webUrls['trip_history'], fallback: ''),
                          ),
                        ),
                        _WebShortcut(
                          'Overspeed Monitoring',
                          Icons.speed_outlined,
                          () => _openWeb(
                            _asString(webUrls['overspeed'], fallback: ''),
                          ),
                        ),
                      ],
                    ),
                    _MoreTile(
                      icon: Icons.privacy_tip_outlined,
                      title: 'Privacy',
                      subtitle: 'Open the Privacy Notice & User Agreement.',
                      onTap: () => PrivacyAgreementAction.open(context),
                    ),
                    _MoreTile(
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
              icon: Icon(Icons.grid_view_outlined),
              selectedIcon: Icon(Icons.grid_view),
              label: 'Overview',
            ),
            NavigationDestination(
              icon: Icon(Icons.history_outlined),
              selectedIcon: Icon(Icons.history),
              label: 'Activity',
            ),
            NavigationDestination(
              icon: Icon(Icons.campaign_outlined),
              selectedIcon: Icon(Icons.campaign),
              label: 'Updates',
            ),
            NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
          ],
        ),
      ),
    );
  }
}

class _AdminPage extends StatelessWidget {
  const _AdminPage({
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

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.name,
    required this.companyName,
    required this.approvalStatus,
    required this.onTap,
  });

  final String name;
  final String companyName;
  final String approvalStatus;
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
                backgroundColor: Color(0xFFD5F2DE),
                child: Icon(
                  Icons.admin_panel_settings,
                  color: Color(0xFF146236),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Profile',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: const Color(0xFF146236),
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
                    const SizedBox(height: 3),
                    Text(
                      'Company Admin • $approvalStatus',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      companyName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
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

class _WebShortcut {
  const _WebShortcut(this.title, this.icon, this.onTap);

  final String title;
  final IconData icon;
  final VoidCallback onTap;
}

class _WebShortcutGroup extends StatelessWidget {
  const _WebShortcutGroup({
    required this.storageKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.shortcuts,
  });

  final String storageKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final List<_WebShortcut> shortcuts;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey<String>(storageKey),
        leading: Icon(icon, color: const Color(0xFF146236)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        children: [
          const Divider(height: 1),
          for (final shortcut in shortcuts)
            ListTile(
              leading: Icon(shortcut.icon, color: const Color(0xFF146236)),
              title: Text(shortcut.title),
              subtitle: const Text('Open secured Laravel web page'),
              trailing: const Icon(Icons.open_in_new, size: 20),
              onTap: shortcut.onTap,
            ),
        ],
      ),
    );
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({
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
        : const Color(0xFF146236);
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
  const _HeaderCard({required this.companyName, required this.onOpenDashboard});

  final String companyName;
  final VoidCallback onOpenDashboard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Company Admin Dashboard',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Welcome back. This is a read-only mobile summary with web shortcuts for heavier tasks.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _PillCount(label: companyName),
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
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: theme.colorScheme.primary, size: 18),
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
          ],
        ),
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
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          mainAxisExtent: columns == 1 ? 112 : 120,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: children,
        );
      },
    );
  }
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({
    required this.type,
    required this.details,
    required this.date,
  });

  final String type;
  final String details;
  final String date;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final heading = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  type.isEmpty ? 'Activity' : type,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(details.isEmpty ? '-' : details),
              ],
            );

            if (date.isEmpty || constraints.maxWidth < 420) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  heading,
                  if (date.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      date,
                      style: TextStyle(
                        color: Colors.grey.shade700,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: heading),
                const SizedBox(width: 12),
                Text(
                  date,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    color: Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _AnnouncementCard extends StatelessWidget {
  const _AnnouncementCard({
    required this.title,
    required this.body,
    required this.date,
  });

  final String title;
  final String body;
  final String date;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title.isEmpty ? 'Announcement' : title,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(body.isEmpty ? '-' : body),
            if (date.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                date,
                style: TextStyle(
                  color: Colors.grey.shade700,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FeedbackCard extends StatelessWidget {
  const _FeedbackCard({
    required this.subject,
    required this.studentName,
    required this.category,
    required this.status,
    required this.date,
  });

  final String subject;
  final String studentName;
  final String category;
  final String status;
  final String date;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    subject.isEmpty ? 'Feedback' : subject,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 8),
                Chip(
                  label: Text(status.isEmpty ? 'submitted' : status),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${studentName.isEmpty ? 'Student' : studentName} - ${category.isEmpty ? 'general' : category}',
              style: TextStyle(color: Colors.grey.shade700),
            ),
            if (date.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                date,
                style: TextStyle(
                  color: Colors.grey.shade700,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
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
    );
  }
}

class _PillCount extends StatelessWidget {
  const _PillCount({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Chip(label: Text(label), visualDensity: VisualDensity.compact);
  }
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.amber.shade50,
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
      children: const [
        SizedBox(height: 220),
        Center(child: CircularProgressIndicator()),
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

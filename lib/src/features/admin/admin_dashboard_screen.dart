import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../notifications/mobile_notifications_screen.dart';
import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../widgets/privacy_agreement_action.dart';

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
        _errorMessage = 'Unable to load the barangay-admin dashboard.';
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

      const message = 'Unable to refresh the barangay-admin dashboard.';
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
        builder: (_) => MobileNotificationsScreen(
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
        title: const Text('Barangay Admin'),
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
                    _errorMessage ??
                    'No barangay-admin dashboard data returned.',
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
                      final dashboardInfo = _mapOrEmpty(data['dashboard']);
                      final barangay = _mapOrEmpty(dashboardInfo['barangay']);
                      final recentActivities = _listOfMaps(
                        data['recent_activities'],
                      );
                      final recentAnnouncements = _listOfMaps(
                        data['recent_announcements'],
                      );
                      final recentFeedback = _listOfMaps(
                        data['recent_feedback'],
                      );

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
                          value: _asInt(
                            summary['total_pickup_points'],
                          ).toString(),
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
                          value: _asInt(
                            summary['active_waiting_requests'],
                          ).toString(),
                          icon: Icons.front_hand_outlined,
                        ),
                        _MetricCard(
                          label: 'Announce',
                          value: _asInt(
                            summary['active_announcements'],
                          ).toString(),
                          icon: Icons.campaign_outlined,
                        ),
                        _MetricCard(
                          label: 'Submitted Feedback',
                          value: _asInt(
                            summary['submitted_feedback'],
                          ).toString(),
                          icon: Icons.feedback_outlined,
                        ),
                        _MetricCard(
                          label: 'Overspeed Events',
                          value: _asInt(summary['overspeed_events']).toString(),
                          icon: Icons.speed_outlined,
                        ),
                      ];

                      return ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        children: [
                          _HeaderCard(
                            barangayName: _asString(barangay['name']),
                            onOpenDashboard: () => _openWeb(
                              _asString(webUrls['dashboard'], fallback: ''),
                            ),
                            onOpenManagement: () => _openWeb(
                              _asString(webUrls['management'], fallback: ''),
                            ),
                            onOpenAnnouncements: () => _openWeb(
                              _asString(webUrls['announcements'], fallback: ''),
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
                          const SizedBox(height: 12),
                          Text(
                            'Barangay Overview',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Read-only counts for the active barangay.',
                            style: TextStyle(color: Colors.grey.shade700),
                          ),
                          const SizedBox(height: 12),
                          _SummaryGrid(children: coreSummaryCards),
                          const SizedBox(height: 12),
                          Text(
                            'Operations',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Light operational snapshot and status counts.',
                            style: TextStyle(color: Colors.grey.shade700),
                          ),
                          const SizedBox(height: 12),
                          _SummaryGrid(children: operationSummaryCards),
                          const SizedBox(height: 12),
                          _SectionHeader(
                            title: 'Recent Activity',
                            subtitle: 'Approvals, trips, and boarding updates.',
                          ),
                          const SizedBox(height: 12),
                          if (recentActivities.isEmpty)
                            const _EmptyState(
                              message:
                                  'No recent activity data is available yet.',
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
                          const SizedBox(height: 6),
                          _SectionHeader(
                            title: 'Latest Announcements',
                            subtitle: 'Active announcements for this barangay.',
                          ),
                          const SizedBox(height: 10),
                          if (recentAnnouncements.isEmpty)
                            const _EmptyState(
                              message: 'No active announcements yet.',
                            )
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
                          const SizedBox(height: 6),
                          _SectionHeader(
                            title: 'Latest Feedback',
                            subtitle: 'Recent student reports and concerns.',
                          ),
                          const SizedBox(height: 10),
                          if (recentFeedback.isEmpty)
                            const _EmptyState(
                              message: 'No student feedback yet.',
                            )
                          else
                            ...recentFeedback.map(
                              (feedback) => Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: _FeedbackCard(
                                  subject: _asString(feedback['subject']),
                                  studentName: _asString(
                                    feedback['student_name'],
                                  ),
                                  category: _asString(feedback['category']),
                                  status: _asString(feedback['status']),
                                  date: _asString(feedback['date']),
                                ),
                              ),
                            ),
                          const SizedBox(height: 6),
                          _SectionHeader(
                            title: 'Web Shortcuts',
                            subtitle: 'Heavy admin pages stay on the web.',
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: _WebActionButton(
                                  label: 'Manage on Web',
                                  icon: Icons.open_in_new,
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
                                  label: 'Announcements',
                                  icon: Icons.campaign_outlined,
                                  onPressed: () => _openWeb(
                                    _asString(
                                      webUrls['announcements'],
                                      fallback: '',
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: _WebActionButton(
                                  label: 'Feedback',
                                  icon: Icons.feedback_outlined,
                                  onPressed: () => _openWeb(
                                    _asString(
                                      webUrls['feedback'],
                                      fallback: '',
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _WebActionButton(
                                  label: 'Overspeed',
                                  icon: Icons.speed_outlined,
                                  onPressed: () => _openWeb(
                                    _asString(
                                      webUrls['overspeed'],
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
    required this.barangayName,
    required this.onOpenDashboard,
    required this.onOpenManagement,
    required this.onOpenAnnouncements,
  });

  final String barangayName;
  final VoidCallback onOpenDashboard;
  final VoidCallback onOpenManagement;
  final VoidCallback onOpenAnnouncements;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Barangay Admin Dashboard',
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
                _PillCount(label: barangayName),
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
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onOpenAnnouncements,
                    icon: const Icon(Icons.campaign_outlined),
                    label: const Text('Announce'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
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
    return FilledButton.tonal(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(56),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
              style: const TextStyle(fontWeight: FontWeight.w700),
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

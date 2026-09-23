import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../shared/widgets/utility_app_bar_accent.dart';

class MobileNotificationsController extends ChangeNotifier {
  Future<void> Function()? _refreshCallback;
  bool _isRefreshing = false;
  bool _isDisposed = false;

  bool get isRefreshing => _isRefreshing;
  bool get canRefresh => _refreshCallback != null && !_isRefreshing;

  Future<void> refresh() async {
    final callback = _refreshCallback;
    if (callback == null || _isRefreshing) {
      return;
    }

    _isRefreshing = true;
    if (!_isDisposed) {
      notifyListeners();
    }
    try {
      await callback();
    } finally {
      _isRefreshing = false;
      if (!_isDisposed) {
        notifyListeners();
      }
    }
  }

  void attach(Future<void> Function() callback) {
    if (_isDisposed) {
      return;
    }
    _refreshCallback = callback;
    notifyListeners();
  }

  void detach() {
    _refreshCallback = null;
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _refreshCallback = null;
    super.dispose();
  }
}

class MobileNotificationsScreen extends StatefulWidget {
  const MobileNotificationsScreen({
    super.key,
    required this.session,
    this.apiClient = const ApiClient(),
    this.embedded = false,
    this.controller,
  });

  final AuthSessionData session;
  final ApiClient apiClient;
  final bool embedded;
  final MobileNotificationsController? controller;

  @override
  State<MobileNotificationsScreen> createState() =>
      _MobileNotificationsScreenState();
}

class _MobileNotificationsScreenState extends State<MobileNotificationsScreen> {
  List<MobileNotificationItem> _notifications =
      const <MobileNotificationItem>[];
  bool _isLoading = true;
  bool _isRefreshing = false;
  int? _dismissingNotificationId;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    widget.controller?.attach(_refreshFromController);
    _loadNotifications();
  }

  @override
  void didUpdateWidget(covariant MobileNotificationsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detach();
      widget.controller?.attach(_refreshFromController);
    }
  }

  @override
  void dispose() {
    widget.controller?.detach();
    super.dispose();
  }

  Future<void> _refreshFromController() => _loadNotifications(isRefresh: true);

  Future<void> _loadNotifications({bool isRefresh = false}) async {
    if (isRefresh) {
      setState(() => _isRefreshing = true);
    } else {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final response = await widget.apiClient.get(
        '/notifications',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw MobileNotificationsException(response.message);
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _notifications = _notificationList(response.body);
        _errorMessage = null;
      });
    } on MobileNotificationsException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() => _errorMessage = exception.message);
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = 'Unable to load notifications right now.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    }
  }

  Future<void> _confirmDismissNotification(
    MobileNotificationItem notification,
  ) async {
    final shouldDismiss = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Remove notification?'),
          content: const Text('Remove this notification from your inbox?'),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Remove'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
            ),
          ],
        );
      },
    );

    if (shouldDismiss == true) {
      await _dismissNotification(notification);
    }
  }

  Future<void> _dismissNotification(MobileNotificationItem notification) async {
    if (_dismissingNotificationId != null) {
      return;
    }

    setState(() => _dismissingNotificationId = notification.id);

    try {
      final response = await widget.apiClient.post(
        '/notifications/${notification.id}/dismiss',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw MobileNotificationsException(response.message);
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _notifications = _notifications
            .where((item) => item.id != notification.id)
            .toList(growable: false);
      });

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(response.message)));
    } on MobileNotificationsException catch (exception) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(exception.message)));
    } catch (_) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Unable to remove this notification right now.'),
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _dismissingNotificationId = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = SafeArea(
      top: !widget.embedded,
      child: RefreshIndicator(
        onRefresh: () => _loadNotifications(isRefresh: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            if (_isLoading)
              const _LoadingCard()
            else if (_errorMessage != null)
              _InboxStateCard(
                icon: Icons.error_outline,
                title: 'Unable to load notifications.',
                message: _errorMessage!,
                actionLabel: 'Try again',
                onAction: _loadNotifications,
              )
            else if (_notifications.isEmpty)
              const _InboxStateCard(
                icon: Icons.notifications_none_outlined,
                title: 'No notifications yet',
                message: 'Alerts and status updates will appear here.',
              )
            else
              for (final notification in _notifications) ...[
                _NotificationCard(
                  notification: notification,
                  isDismissing: _dismissingNotificationId == notification.id,
                  onDismiss: () => _confirmDismissNotification(notification),
                ),
                if (notification != _notifications.last)
                  const SizedBox(height: 12),
              ],
          ],
        ),
      ),
    );

    if (widget.embedded) {
      return body;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        bottom: utilityAppBarAccent,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _isLoading || _isRefreshing
                ? null
                : () => _loadNotifications(isRefresh: true),
            icon: UtilityRefreshIcon(isRefreshing: _isRefreshing),
          ),
        ],
      ),
      body: body,
    );
  }
}

class MobileNotificationItem {
  const MobileNotificationItem({
    required this.id,
    required this.type,
    required this.typeLabel,
    required this.title,
    required this.body,
    required this.createdAtLabel,
  });

  final int id;
  final String type;
  final String typeLabel;
  final String title;
  final String body;
  final String createdAtLabel;

  factory MobileNotificationItem.fromJson(Map<String, dynamic> json) {
    return MobileNotificationItem(
      id: _int(json['id']),
      type: _string(json['type']),
      typeLabel: _string(json['type_label'], 'Notification'),
      title: _string(json['title'], 'Notification'),
      body: _string(json['body']),
      createdAtLabel: _string(json['created_at_label'], 'N/A'),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({
    required this.notification,
    required this.isDismissing,
    required this.onDismiss,
  });

  final MobileNotificationItem notification;
  final bool isDismissing;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: const Color(0xFFE1F2E6),
              foregroundColor: const Color(0xFF146236),
              child: Icon(_notificationIcon(notification.type), size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          notification.title,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Remove from inbox',
                        onPressed: isDismissing ? null : onDismiss,
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(
                          minWidth: 40,
                          minHeight: 40,
                        ),
                        icon: isDismissing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.close),
                      ),
                    ],
                  ),
                  Text(
                    notification.createdAtLabel,
                    style: TextStyle(
                      color: Colors.grey.shade700,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    notification.typeLabel,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(notification.body),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _notificationIcon(String type) {
    return switch (type) {
      'student_feedback_status_update' => Icons.feedback_outlined,
      'student_boarding_confirmation' => Icons.confirmation_number_outlined,
      'driver_response' => Icons.front_hand_outlined,
      'announcement_alert' => Icons.campaign_outlined,
      'schedule_change_alert' => Icons.event_outlined,
      'bus_on_the_way' ||
      'bus_arrived_pickup' ||
      'bus_arrived_destination' ||
      'bus_delayed' => Icons.directions_bus_outlined,
      _ => Icons.notifications_outlined,
    };
  }
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard();

  @override
  Widget build(BuildContext context) {
    return const Card(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ),
    );
  }
}

class _InboxStateCard extends StatelessWidget {
  const _InboxStateCard({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Icon(icon, size: 42, color: Colors.grey.shade700),
            const SizedBox(height: 12),
            Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.refresh),
                label: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class MobileNotificationsException implements Exception {
  const MobileNotificationsException(this.message);

  final String message;

  @override
  String toString() => message;
}

List<MobileNotificationItem> _notificationList(Map<String, dynamic> body) {
  final data = body['data'];
  final notifications = data is Map<String, dynamic>
      ? data['notifications']
      : null;
  if (notifications is! List) {
    return const <MobileNotificationItem>[];
  }

  return notifications
      .whereType<Map<String, dynamic>>()
      .map(MobileNotificationItem.fromJson)
      .toList(growable: false);
}

String _string(Object? value, [String fallback = '']) {
  if (value == null) {
    return fallback;
  }

  final text = value.toString();
  return text.isEmpty ? fallback : text;
}

int _int(Object? value) {
  if (value is int) {
    return value;
  }

  return int.tryParse(value?.toString() ?? '') ?? 0;
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/api_config.dart';
import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../shared/widgets/utility_app_bar_accent.dart';
import '../notifications/mobile_notifications_screen.dart';
import '../student/student_live_tracking_screen.dart';
import 'parent_more_screen.dart';

enum ParentDestination { home, child, tracking, notifications, more }

class ParentDashboardScreen extends StatefulWidget {
  const ParentDashboardScreen({
    super.key,
    required this.session,
    required this.onLogout,
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final VoidCallback onLogout;
  final ApiClient apiClient;

  @override
  State<ParentDashboardScreen> createState() => _ParentDashboardScreenState();
}

class _ParentDashboardScreenState extends State<ParentDashboardScreen> {
  ParentDashboardData? _dashboard;
  String? _errorMessage;
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _statusPollInFlight = false;
  int _liveTrackingReconnectRevision = 0;
  Timer? _statusTimer;
  ParentDestination _destination = ParentDestination.home;
  final MobileNotificationsController _notificationsController =
      MobileNotificationsController();

  @override
  void initState() {
    super.initState();
    _loadInitialDashboard();
    _statusTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _pollStatus(),
    );
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _notificationsController.dispose();
    super.dispose();
  }

  Future<ParentDashboardData> _loadDashboard() async {
    try {
      final response = await widget.apiClient.get(
        '/parent/dashboard',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw ParentDashboardException(response.message);
      }

      return ParentDashboardData.fromJson(response.body);
    } on ParentDashboardException {
      rethrow;
    } catch (_) {
      throw const ParentDashboardException(
        'Unable to reach the server. Please check the API connection.',
      );
    }
  }

  Future<ParentStatusUpdate> _loadStatus() async {
    final response = await widget.apiClient.get(
      '/parent/waiting-state/status',
      token: widget.session.token,
    );

    if (!response.isOk) {
      throw ParentDashboardException(response.message);
    }

    return ParentStatusUpdate.fromJson(response.body);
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
    } on ParentDashboardException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = exception.message;
        _isLoading = false;
      });
    }
  }

  Future<void> _refresh() async {
    if (_isRefreshing) {
      return;
    }

    setState(() => _isRefreshing = true);

    try {
      final dashboard = await _loadDashboard();
      if (!mounted) {
        return;
      }

      setState(() {
        _dashboard = dashboard;
        _errorMessage = null;
        _liveTrackingReconnectRevision++;
      });
    } on ParentDashboardException catch (exception) {
      if (!mounted) {
        return;
      }

      if (_dashboard == null) {
        setState(() => _errorMessage = exception.message);
      } else {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(exception.message)));
      }
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  Future<void> _pollStatus() async {
    final dashboard = _dashboard;
    if (!mounted ||
        dashboard == null ||
        !dashboard.parent.isApproved ||
        _statusPollInFlight) {
      return;
    }

    _statusPollInFlight = true;

    try {
      final update = await _loadStatus();
      if (!mounted) {
        return;
      }

      final currentDashboard = _dashboard;
      if (currentDashboard == null) {
        return;
      }

      if (update.status.trackedBusId !=
          currentDashboard.busTripSummary?.busId) {
        final refreshedDashboard = await _loadDashboard();
        if (!mounted) {
          return;
        }
        setState(() {
          _dashboard = refreshedDashboard;
          _liveTrackingReconnectRevision++;
        });
        return;
      }

      setState(() {
        _dashboard = currentDashboard.copyWithStatus(update);
      });
    } catch (_) {
      // Match the web dashboard: polling failures stay quiet and retry later.
    } finally {
      _statusPollInFlight = false;
    }
  }

  Future<void> _openRegistrationEdit(String path) async {
    final uri = ApiConfig.webUri(path);
    if (uri == null) {
      _showMessage('Registration edit link is not configured.');
      return;
    }

    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        _showMessage('Unable to open the registration edit page.');
      }
    } catch (_) {
      if (mounted) {
        _showMessage('Unable to open the registration edit page.');
      }
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _selectDestination(int index) {
    final next = ParentDestination.values[index];
    if (next == _destination) {
      return;
    }

    if (next == ParentDestination.tracking &&
        _dashboard?.canShowLiveTracking != true) {
      _showMessage(
        'Live tracking is available after both the Parent and linked Student are approved and assigned to a Bus.',
      );
      return;
    }

    setState(() => _destination = next);
  }

  String get _pageTitle {
    return switch (_destination) {
      ParentDestination.home => 'Parent Dashboard',
      ParentDestination.child => 'Linked Student',
      ParentDestination.tracking => 'Live Tracking',
      ParentDestination.notifications => 'Notifications',
      ParentDestination.more => 'More',
    };
  }

  Widget _dashboardList(List<Widget> children) {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        children: children,
      ),
    );
  }

  List<Widget> _destinationPages(ParentDashboardData dashboard) {
    final linkedChildIsApproved = dashboard.linkedStudent?.isApproved == true;
    final hasRequestSignal =
        dashboard.activeWaitingState != null ||
        dashboard.latestCannotWaitState != null;

    return [
      _dashboardList([
        _ParentHeader(data: dashboard),
        const SizedBox(height: 16),
        if (dashboard.parent.isApproved &&
            linkedChildIsApproved &&
            hasRequestSignal)
          _CurrentChildRequestCard(data: dashboard)
        else
          _ChildStatusCard(
            data: dashboard,
            onReviewRegistration: () =>
                _openRegistrationEdit(dashboard.dashboard.registrationEditPath),
          ),
        if (dashboard.parent.isApproved && linkedChildIsApproved) ...[
          const SizedBox(height: 16),
          _LatestBoardingCard(boarding: dashboard.latestBoarding),
        ],
        if (dashboard.parent.isApproved) ...[
          const SizedBox(height: 16),
          _AnnouncementsCard(announcements: dashboard.announcements),
        ],
      ]),
      _dashboardList([
        _LinkedChildCard(student: dashboard.linkedStudent),
        if (dashboard.parent.isApproved && linkedChildIsApproved) ...[
          const SizedBox(height: 16),
          _BusTripCard(summary: dashboard.busTripSummary),
        ],
      ]),
      _dashboardList([
        if (dashboard.canShowLiveTracking)
          _ParentLiveTrackingCard(
            session: widget.session,
            apiClient: widget.apiClient,
            parent: dashboard.parent,
            summary: dashboard.busTripSummary!,
            activeWaitingState: dashboard.activeWaitingState,
            latestBoarding: dashboard.latestBoarding,
            pickupPoints: dashboard.pickupPoints,
            liveTrackingReconnectRevision: _liveTrackingReconnectRevision,
          )
        else
          const _EmptyCard(
            title: 'Live Tracking',
            icon: Icons.map_outlined,
            message:
                'Tracking becomes available after approval and Bus assignment.',
          ),
      ]),
      MobileNotificationsScreen(
        key: const PageStorageKey('parent-notifications'),
        session: widget.session,
        apiClient: widget.apiClient,
        embedded: true,
        controller: _notificationsController,
      ),
      ParentMoreScreen(
        session: widget.session,
        onLogout: widget.onLogout,
        apiClient: widget.apiClient,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    return Theme(
      data: baseTheme.copyWith(
        scaffoldBackgroundColor: const Color(0xFFF5FAF6),
        appBarTheme: baseTheme.appBarTheme.copyWith(
          backgroundColor: const Color(0xFFF5FAF6),
          foregroundColor: const Color(0xFF173C27),
          surfaceTintColor: Colors.transparent,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: const Color(0xFFFBFDFB),
          indicatorColor: const Color(0xFFD5F2DE),
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            return TextStyle(
              color: states.contains(WidgetState.selected)
                  ? const Color(0xFF146236)
                  : const Color(0xFF405448),
              fontSize: 11,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w800
                  : FontWeight.w600,
            );
          }),
        ),
      ),
      child: PopScope(
        canPop: _destination == ParentDestination.home,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) {
            setState(() => _destination = ParentDestination.home);
          }
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(_pageTitle),
            actions: [
              if (_destination == ParentDestination.notifications)
                ListenableBuilder(
                  listenable: _notificationsController,
                  builder: (context, child) => IconButton(
                    tooltip: 'Refresh',
                    onPressed: _notificationsController.canRefresh
                        ? _notificationsController.refresh
                        : null,
                    icon: UtilityRefreshIcon(
                      isRefreshing: _notificationsController.isRefreshing,
                    ),
                  ),
                )
              else if (_destination.index <= ParentDestination.tracking.index)
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _isRefreshing ? null : _refresh,
                  icon: _isRefreshing
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Builder(
              builder: (context) {
                final dashboard = _dashboard;
                if (_isLoading && dashboard == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (dashboard == null) {
                  return _ParentDashboardError(
                    message:
                        _errorMessage ??
                        'No parent dashboard data was returned.',
                    onRetry: _loadInitialDashboard,
                  );
                }
                return Stack(
                  children: [
                    IndexedStack(
                      index: _destination.index,
                      children: _destinationPages(dashboard),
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
          bottomNavigationBar: SafeArea(
            top: false,
            child: NavigationBar(
              selectedIndex: _destination.index,
              onDestinationSelected: _selectDestination,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: 'Home',
                ),
                NavigationDestination(
                  icon: Icon(Icons.child_care_outlined),
                  selectedIcon: Icon(Icons.child_care),
                  label: 'Child',
                ),
                NavigationDestination(
                  icon: Icon(Icons.location_on_outlined),
                  selectedIcon: Icon(Icons.location_on),
                  label: 'Tracking',
                ),
                NavigationDestination(
                  icon: Icon(Icons.notifications_outlined),
                  selectedIcon: Icon(Icons.notifications),
                  label: 'Notifs',
                ),
                NavigationDestination(
                  icon: Icon(Icons.more_horiz),
                  selectedIcon: Icon(Icons.more),
                  label: 'More',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ParentDashboardData {
  const ParentDashboardData({
    required this.parent,
    required this.linkedStudent,
    required this.dashboard,
    required this.busTripSummary,
    required this.activeWaitingState,
    required this.latestCannotWaitState,
    required this.latestBoarding,
    required this.pickupPoints,
    required this.announcements,
  });

  final ParentSummary parent;
  final LinkedStudentSummary? linkedStudent;
  final ParentDashboardSummary dashboard;
  final BusTripSummary? busTripSummary;
  final ParentWaitingState? activeWaitingState;
  final ParentCannotWaitState? latestCannotWaitState;
  final ParentBoardingSummary? latestBoarding;
  final List<PickupPointMapData> pickupPoints;
  final List<ParentAnnouncementSummary> announcements;

  bool get canShowLiveTracking {
    return dashboard.canMonitor &&
        parent.barangayId != null &&
        busTripSummary?.busId != null;
  }

  factory ParentDashboardData.fromJson(Map<String, dynamic> json) {
    return ParentDashboardData(
      parent: ParentSummary.fromJson(_asMap(json['parent'])),
      linkedStudent: _optionalMap(
        json['linked_student'],
        LinkedStudentSummary.fromJson,
      ),
      dashboard: ParentDashboardSummary.fromJson(_asMap(json['dashboard'])),
      busTripSummary: _optionalMap(
        json['bus_trip_summary'],
        BusTripSummary.fromJson,
      ),
      activeWaitingState: _optionalMap(
        json['active_waiting_state'],
        ParentWaitingState.fromJson,
      ),
      latestCannotWaitState: _optionalMap(
        json['latest_closed_cannot_wait_state'],
        ParentCannotWaitState.fromJson,
      ),
      latestBoarding: _optionalMap(
        json['latest_boarding'],
        ParentBoardingSummary.fromJson,
      ),
      pickupPoints: _listOf(
        json['pickup_points'],
        parentPickupPointMapDataFromJson,
      ),
      announcements: _listOf(
        json['announcements'],
        ParentAnnouncementSummary.fromJson,
      ),
    );
  }

  ParentDashboardData copyWithStatus(ParentStatusUpdate update) {
    return ParentDashboardData(
      parent: parent.copyWithApproval(update.parent),
      linkedStudent: update.linkedStudent ?? linkedStudent,
      dashboard: dashboard.copyWithStatus(update.status),
      busTripSummary: busTripSummary?.copyWithActiveTrip(
        update.status.hasActiveTrip,
      ),
      activeWaitingState: update.activeWaitingState,
      latestCannotWaitState: update.latestCannotWaitState,
      latestBoarding: update.latestBoarding ?? latestBoarding,
      pickupPoints: pickupPoints,
      announcements: announcements,
    );
  }
}

class ParentSummary {
  const ParentSummary({
    required this.barangayId,
    required this.fullName,
    required this.studentIdNumber,
    required this.relationship,
    required this.approvalStatus,
    required this.isApproved,
  });

  final int? barangayId;
  final String fullName;
  final String studentIdNumber;
  final String relationship;
  final String approvalStatus;
  final bool isApproved;

  factory ParentSummary.fromJson(Map<String, dynamic> json) {
    return ParentSummary(
      barangayId: _nullableInt(json['barangay_id']),
      fullName: _string(json['full_name'], 'Parent'),
      studentIdNumber: _string(json['student_id_number'], 'N/A'),
      relationship: _string(json['relationship'], 'Guardian'),
      approvalStatus: _string(json['approval_status'], 'unknown'),
      isApproved: json['is_approved'] == true,
    );
  }

  ParentSummary copyWithApproval(ParentApprovalStatus update) {
    return ParentSummary(
      barangayId: barangayId,
      fullName: fullName,
      studentIdNumber: studentIdNumber,
      relationship: relationship,
      approvalStatus: update.approvalStatus,
      isApproved: update.isApproved,
    );
  }
}

class LinkedStudentSummary {
  const LinkedStudentSummary({
    required this.fullName,
    required this.studentIdNumber,
    required this.approvalStatus,
    required this.isApproved,
  });

  final String fullName;
  final String studentIdNumber;
  final String approvalStatus;
  final bool isApproved;

  factory LinkedStudentSummary.fromJson(Map<String, dynamic> json) {
    return LinkedStudentSummary(
      fullName: _string(json['full_name'], 'Linked student'),
      studentIdNumber: _string(json['student_id_number'], 'N/A'),
      approvalStatus: _string(json['approval_status'], 'unknown'),
      isApproved: json['is_approved'] == true,
    );
  }
}

class ParentDashboardSummary {
  const ParentDashboardSummary({
    required this.canMonitor,
    required this.currentStatus,
    required this.trackingMessage,
    required this.rejectionReason,
    required this.registrationEditPath,
  });

  final bool canMonitor;
  final String currentStatus;
  final String trackingMessage;
  final String rejectionReason;
  final String registrationEditPath;

  factory ParentDashboardSummary.fromJson(Map<String, dynamic> json) {
    return ParentDashboardSummary(
      canMonitor: json['can_monitor'] == true,
      currentStatus: _string(json['current_status'], 'Unknown'),
      trackingMessage: _string(json['tracking_message']),
      rejectionReason: _string(json['rejection_reason']),
      registrationEditPath: _string(
        json['registration_edit_path'],
        '/parent/registration/edit',
      ),
    );
  }

  ParentDashboardSummary copyWithStatus(ParentStatusSummary status) {
    return ParentDashboardSummary(
      canMonitor: status.canMonitor,
      currentStatus: status.currentStatus,
      trackingMessage: status.statusMessage,
      rejectionReason: rejectionReason,
      registrationEditPath: registrationEditPath,
    );
  }
}

class BusTripSummary {
  const BusTripSummary({
    required this.busId,
    required this.busName,
    required this.plateNumber,
    required this.routeName,
    required this.routeMap,
    required this.driverName,
    required this.tripStatus,
    required this.tripDirection,
  });

  final int? busId;
  final String busName;
  final String plateNumber;
  final String routeName;
  final RouteMapData? routeMap;
  final String driverName;
  final String tripStatus;
  final String tripDirection;
  bool get hasActiveTrip => tripStatus.trim().toLowerCase() == 'active';

  factory BusTripSummary.fromJson(Map<String, dynamic> json) {
    final bus = _asMap(json['bus']);
    final route = _asMap(bus['route']);
    final driver = _asMap(bus['driver']);
    final trip = _asMap(json['tracked_trip']);

    return BusTripSummary(
      busId: _nullableInt(bus['id']),
      busName: _string(bus['bus_name'], 'No bus context'),
      plateNumber: _string(bus['plate_number'], 'N/A'),
      routeName: _string(route['route_name'], 'No route assigned'),
      routeMap: route.isEmpty ? null : RouteMapData.fromJson(route),
      driverName: _string(driver['full_name'], 'Driver unavailable'),
      tripStatus: _label(_string(trip['trip_status'], 'No Active Trip')),
      tripDirection: _directionLabel(_string(trip['trip_direction'])),
    );
  }

  BusTripSummary copyWithActiveTrip(bool hasActiveTrip) {
    return BusTripSummary(
      busId: busId,
      busName: busName,
      plateNumber: plateNumber,
      routeName: routeName,
      routeMap: routeMap,
      driverName: driverName,
      tripStatus: hasActiveTrip ? 'Active' : 'No Active Trip',
      tripDirection: tripDirection,
    );
  }
}

PickupPointMapData parentPickupPointMapDataFromJson(Map<String, dynamic> json) {
  return PickupPointMapData(
    id: _nullableInt(json['id']) ?? 0,
    name: _string(json['pickup_point_name'], 'Pickup point'),
    latitude: _doubleOrNull(json['latitude']),
    longitude: _doubleOrNull(json['longitude']),
    radiusMeters: _doubleOrNull(json['radius_meters']),
  );
}

class ParentWaitingState {
  const ParentWaitingState({
    required this.actionLabel,
    required this.busName,
    required this.pickupPointId,
    required this.pickupPointName,
    required this.pickupPointLatitude,
    required this.pickupPointLongitude,
    required this.driverResponseLabel,
    required this.requestedAt,
  });

  final String actionLabel;
  final String busName;
  final int? pickupPointId;
  final String pickupPointName;
  final double? pickupPointLatitude;
  final double? pickupPointLongitude;
  final String driverResponseLabel;
  final String requestedAt;

  factory ParentWaitingState.fromJson(Map<String, dynamic> json) {
    final bus = _asMap(json['bus']);
    final pickupPoint = _asMap(json['pickup_point']);

    return ParentWaitingState(
      actionLabel: _string(json['action_label'], 'Active request'),
      busName: _string(json['bus_name'], _string(bus['bus_name'], 'N/A')),
      pickupPointId: _nullableInt(json['pickup_point_id']),
      pickupPointName: _string(
        pickupPoint['pickup_point_name'],
        _string(json['pickup_point_name'], 'N/A'),
      ),
      pickupPointLatitude: _doubleOrNull(pickupPoint['latitude']),
      pickupPointLongitude: _doubleOrNull(pickupPoint['longitude']),
      driverResponseLabel: _string(
        json['driver_response_label'],
        'Waiting for driver response',
      ),
      requestedAt: _dateLabel(json['requested_at']),
    );
  }
}

class ParentCannotWaitState {
  const ParentCannotWaitState({
    required this.busName,
    required this.pickupPointName,
    required this.driverRespondedAt,
  });

  final String busName;
  final String pickupPointName;
  final String driverRespondedAt;

  factory ParentCannotWaitState.fromJson(Map<String, dynamic> json) {
    return ParentCannotWaitState(
      busName: _string(json['bus_name'], 'N/A'),
      pickupPointName: _string(json['pickup_point_name'], 'N/A'),
      driverRespondedAt: _dateLabel(json['driver_responded_at']),
    );
  }
}

class ParentBoardingSummary {
  const ParentBoardingSummary({
    required this.boardingStatus,
    required this.boardedAt,
    required this.busName,
    required this.routeName,
    required this.pickupPointName,
    required this.pickupPointId,
    required this.pickupPointLatitude,
    required this.pickupPointLongitude,
  });

  final String boardingStatus;
  final String boardedAt;
  final String busName;
  final String routeName;
  final String pickupPointName;
  final int? pickupPointId;
  final double? pickupPointLatitude;
  final double? pickupPointLongitude;

  factory ParentBoardingSummary.fromJson(Map<String, dynamic> json) {
    return ParentBoardingSummary(
      boardingStatus: _label(_string(json['boarding_status'], 'N/A')),
      boardedAt: _string(
        json['boarded_at_label'],
        _dateLabel(json['boarded_at']),
      ),
      busName: _string(json['bus_name'], 'N/A'),
      routeName: _string(json['route_name'], 'N/A'),
      pickupPointName: _string(json['pickup_point_name'], 'N/A'),
      pickupPointId: _nullableInt(json['pickup_point_id']),
      pickupPointLatitude: _doubleOrNull(json['pickup_point_latitude']),
      pickupPointLongitude: _doubleOrNull(json['pickup_point_longitude']),
    );
  }
}

class ParentAnnouncementSummary {
  const ParentAnnouncementSummary({
    required this.title,
    required this.message,
    required this.publishedDateLabel,
  });

  final String title;
  final String message;
  final String publishedDateLabel;

  factory ParentAnnouncementSummary.fromJson(Map<String, dynamic> json) {
    return ParentAnnouncementSummary(
      title: _string(json['title'], 'Announcement'),
      message: _string(json['message']),
      publishedDateLabel: _string(json['published_date_label']),
    );
  }
}

class ParentStatusUpdate {
  const ParentStatusUpdate({
    required this.parent,
    required this.linkedStudent,
    required this.status,
    required this.activeWaitingState,
    required this.latestCannotWaitState,
    required this.latestBoarding,
  });

  final ParentApprovalStatus parent;
  final LinkedStudentSummary? linkedStudent;
  final ParentStatusSummary status;
  final ParentWaitingState? activeWaitingState;
  final ParentCannotWaitState? latestCannotWaitState;
  final ParentBoardingSummary? latestBoarding;

  factory ParentStatusUpdate.fromJson(Map<String, dynamic> json) {
    return ParentStatusUpdate(
      parent: ParentApprovalStatus.fromJson(_asMap(json['parent'])),
      linkedStudent: _optionalMap(
        json['linked_student'],
        LinkedStudentSummary.fromJson,
      ),
      status: ParentStatusSummary.fromJson(_asMap(json['status'])),
      activeWaitingState: _optionalMap(
        json['active_waiting_state'],
        ParentWaitingState.fromJson,
      ),
      latestCannotWaitState: _optionalMap(
        json['latest_closed_cannot_wait_state'],
        ParentCannotWaitState.fromJson,
      ),
      latestBoarding: _optionalMap(
        json['latest_boarding'],
        ParentBoardingSummary.fromJson,
      ),
    );
  }
}

class ParentApprovalStatus {
  const ParentApprovalStatus({
    required this.approvalStatus,
    required this.isApproved,
  });

  final String approvalStatus;
  final bool isApproved;

  factory ParentApprovalStatus.fromJson(Map<String, dynamic> json) {
    return ParentApprovalStatus(
      approvalStatus: _string(json['approval_status'], 'unknown'),
      isApproved: json['is_approved'] == true,
    );
  }
}

class ParentStatusSummary {
  const ParentStatusSummary({
    required this.canMonitor,
    required this.trackedBusId,
    required this.hasActiveTrip,
    required this.currentStatus,
    required this.statusMessage,
  });

  final bool canMonitor;
  final int? trackedBusId;
  final bool hasActiveTrip;
  final String currentStatus;
  final String statusMessage;

  factory ParentStatusSummary.fromJson(Map<String, dynamic> json) {
    return ParentStatusSummary(
      canMonitor: json['can_monitor'] == true,
      trackedBusId: _nullableInt(json['tracked_bus_id']),
      hasActiveTrip: json['has_active_trip'] == true,
      currentStatus: _string(json['current_status'], 'Unknown'),
      statusMessage: _string(json['status_message']),
    );
  }
}

class _ParentHeader extends StatelessWidget {
  const _ParentHeader({required this.data});

  final ParentDashboardData data;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: const Color(0xFF146C3A),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            const CircleAvatar(
              radius: 28,
              backgroundColor: Color(0xFF3C8B5D),
              child: Icon(Icons.family_restroom, color: Colors.white, size: 30),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Welcome,',
                    style: TextStyle(color: Color(0xFFDDF3E4)),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    data.parent.fullName,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Monitoring ${data.linkedStudent?.fullName ?? data.parent.studentIdNumber}',
                    style: const TextStyle(color: Color(0xFFDDF3E4)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChildStatusCard extends StatelessWidget {
  const _ChildStatusCard({
    required this.data,
    required this.onReviewRegistration,
  });

  final ParentDashboardData data;
  final VoidCallback onReviewRegistration;

  @override
  Widget build(BuildContext context) {
    final status = data.dashboard.currentStatus;
    final color = _statusColor(status, data.dashboard.canMonitor);

    return Card(
      color: status.toLowerCase().contains('cannot')
          ? Colors.orange.shade50
          : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_statusIcon(status), color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    status,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (data.dashboard.trackingMessage.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(data.dashboard.trackingMessage),
                  ],
                  if (data.dashboard.rejectionReason.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Reason: ${data.dashboard.rejectionReason}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                  if (!data.parent.isApproved) ...[
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: onReviewRegistration,
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Review / Edit Registration'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LinkedChildCard extends StatelessWidget {
  const _LinkedChildCard({required this.student});

  final LinkedStudentSummary? student;

  @override
  Widget build(BuildContext context) {
    final child = student;
    if (child == null) {
      return const _EmptyCard(
        title: 'Linked Child',
        icon: Icons.person_search_outlined,
        message: 'No linked student record was found for this account.',
      );
    }

    return _SectionCard(
      title: 'Linked Child',
      icon: Icons.child_care_outlined,
      children: [
        _InfoRow(label: 'Name', value: child.fullName),
        _InfoRow(label: 'Student ID', value: child.studentIdNumber),
        _InfoRow(label: 'Status', value: _label(child.approvalStatus)),
      ],
    );
  }
}

class _CurrentChildRequestCard extends StatelessWidget {
  const _CurrentChildRequestCard({required this.data});

  final ParentDashboardData data;

  @override
  Widget build(BuildContext context) {
    final waitingState = data.activeWaitingState;
    final cannotWaitState = data.latestCannotWaitState;

    if (waitingState != null) {
      return _SectionCard(
        title: 'Child Request',
        icon: Icons.front_hand_outlined,
        children: [
          _StatusLine(
            icon: Icons.check_circle_outline,
            color: Colors.green.shade700,
            title: waitingState.actionLabel,
          ),
          const SizedBox(height: 12),
          _InfoRow(label: 'Bus', value: waitingState.busName),
          _InfoRow(label: 'Pickup point', value: waitingState.pickupPointName),
          _InfoRow(label: 'Requested', value: waitingState.requestedAt),
        ],
      );
    }

    if (cannotWaitState != null) {
      return Card(
        color: Colors.orange.shade50,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.warning_amber_outlined,
                    color: Colors.orange.shade800,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Driver Cannot Wait',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _InfoRow(label: 'Bus', value: cannotWaitState.busName),
              _InfoRow(
                label: 'Pickup Point',
                value: cannotWaitState.pickupPointName,
              ),
              _InfoRow(
                label: 'Responded At',
                value: cannotWaitState.driverRespondedAt,
              ),
            ],
          ),
        ),
      );
    }

    return const _EmptyCard(
      title: 'Child Request',
      icon: Icons.front_hand_outlined,
      message: 'No active wait request or pickup-point status right now.',
    );
  }
}

class _BusTripCard extends StatelessWidget {
  const _BusTripCard({required this.summary});

  final BusTripSummary? summary;

  @override
  Widget build(BuildContext context) {
    final data = summary;
    if (data == null) {
      return const _EmptyCard(
        title: 'Bus & Trip',
        icon: Icons.directions_bus_outlined,
        message: 'No bus context is available yet.',
      );
    }

    return _SectionCard(
      title: 'Bus & Trip',
      icon: Icons.directions_bus_outlined,
      children: [
        _InfoRow(label: 'Bus', value: data.busName),
        _InfoRow(label: 'Route', value: data.routeName),
        _InfoRow(label: 'Driver', value: data.driverName),
        _InfoRow(label: 'Trip status', value: data.tripStatus),
      ],
    );
  }
}

class _ParentLiveTrackingCard extends StatelessWidget {
  const _ParentLiveTrackingCard({
    required this.session,
    required this.apiClient,
    required this.parent,
    required this.summary,
    required this.activeWaitingState,
    required this.latestBoarding,
    required this.pickupPoints,
    required this.liveTrackingReconnectRevision,
  });

  final AuthSessionData session;
  final ApiClient apiClient;
  final ParentSummary parent;
  final BusTripSummary summary;
  final ParentWaitingState? activeWaitingState;
  final ParentBoardingSummary? latestBoarding;
  final List<PickupPointMapData> pickupPoints;
  final int liveTrackingReconnectRevision;

  @override
  Widget build(BuildContext context) {
    return StudentLiveTrackingPreview(
      session: session,
      apiClient: apiClient,
      barangayId: parent.barangayId,
      selectedBusId: summary.busId!,
      hasActiveTrip: summary.hasActiveTrip,
      showEtaPanel: true,
      compact: false,
      reconnectRevision: liveTrackingReconnectRevision,
      fallbackBusName: summary.busName,
      fallbackRouteName: summary.routeName,
      fallbackDriverName: summary.driverName,
      showDriverInSummary: true,
      routeMap: summary.routeMap,
      activePickupPointId: activeWaitingState?.pickupPointId,
      activePickupPointLatitude: activeWaitingState?.pickupPointLatitude,
      activePickupPointLongitude: activeWaitingState?.pickupPointLongitude,
      latestBoardingPickupPointId: latestBoarding?.pickupPointId,
      latestBoardingPickupPointLatitude: latestBoarding?.pickupPointLatitude,
      latestBoardingPickupPointLongitude: latestBoarding?.pickupPointLongitude,
      pickupPoints: pickupPoints,
    );
  }
}

class _LatestBoardingCard extends StatelessWidget {
  const _LatestBoardingCard({required this.boarding});

  final ParentBoardingSummary? boarding;

  @override
  Widget build(BuildContext context) {
    final data = boarding;
    if (data == null) {
      return const _EmptyCard(
        title: 'Latest Boarding',
        icon: Icons.confirmation_number_outlined,
        message: 'No boarding record yet.',
      );
    }

    return _SectionCard(
      title: 'Latest Boarding',
      icon: Icons.confirmation_number_outlined,
      children: [
        _InfoRow(label: 'Status', value: data.boardingStatus),
        _InfoRow(label: 'Boarded', value: data.boardedAt),
        _InfoRow(label: 'Bus', value: data.busName),
        _InfoRow(label: 'Route', value: data.routeName),
        _InfoRow(label: 'Pickup point', value: data.pickupPointName),
      ],
    );
  }
}

class _AnnouncementsCard extends StatelessWidget {
  const _AnnouncementsCard({required this.announcements});

  final List<ParentAnnouncementSummary> announcements;

  @override
  Widget build(BuildContext context) {
    if (announcements.isEmpty) {
      return const _EmptyCard(
        title: 'Announcements',
        icon: Icons.campaign_outlined,
        message: 'No active announcements.',
      );
    }

    return _SectionCard(
      title: 'Announcements',
      icon: Icons.campaign_outlined,
      children: [
        for (final announcement in announcements)
          _ListTileSummary(
            title: announcement.title,
            subtitle: announcement.message,
            trailing: announcement.publishedDateLabel,
          ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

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
                Icon(icon, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({
    required this.title,
    required this.icon,
    required this.message,
  });

  final String title;
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: title,
      icon: icon,
      children: [Text(message, style: TextStyle(color: Colors.grey.shade700))],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final displayValue = value.isEmpty ? 'N/A' : value;

    return LayoutBuilder(
      builder: (context, constraints) {
        final labelStyle = TextStyle(
          color: Colors.grey.shade700,
          fontWeight: FontWeight.w600,
        );

        if (constraints.maxWidth < 340) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: labelStyle),
                const SizedBox(height: 2),
                Text(displayValue),
              ],
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 116, child: Text(label, style: labelStyle)),
              const SizedBox(width: 8),
              Expanded(child: Text(displayValue)),
            ],
          ),
        );
      },
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.icon,
    required this.color,
    required this.title,
  });

  final IconData icon;
  final Color color;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ListTileSummary extends StatelessWidget {
  const _ListTileSummary({
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  final String title;
  final String subtitle;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textBlock = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(subtitle, style: TextStyle(color: Colors.grey.shade700)),
            ],
          );

          if (trailing.isEmpty || constraints.maxWidth < 420) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                textBlock,
                if (trailing.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    trailing,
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
              Expanded(child: textBlock),
              const SizedBox(width: 12),
              Text(
                trailing,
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
    );
  }
}

class _ParentDashboardError extends StatelessWidget {
  const _ParentDashboardError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 42, color: Colors.red.shade700),
            const SizedBox(height: 12),
            Text(
              'Unable to load parent dashboard.',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}

class ParentDashboardException implements Exception {
  const ParentDashboardException(this.message);

  final String message;

  @override
  String toString() => message;
}

Color _statusColor(String status, bool canMonitor) {
  final normalized = status.toLowerCase();
  if (!canMonitor || normalized.contains('required')) {
    return Colors.orange;
  }
  if (normalized.contains('cannot')) {
    return Colors.red;
  }
  if (normalized.contains('board')) {
    return Colors.blue;
  }
  if (normalized.contains('wait')) {
    return Colors.green;
  }

  return Colors.green;
}

IconData _statusIcon(String status) {
  final normalized = status.toLowerCase();
  if (normalized.contains('cannot')) {
    return Icons.warning_amber_outlined;
  }
  if (normalized.contains('board')) {
    return Icons.confirmation_number_outlined;
  }
  if (normalized.contains('wait')) {
    return Icons.front_hand_outlined;
  }

  return Icons.family_restroom_outlined;
}

String _directionLabel(String value) {
  return switch (value) {
    'outbound' => 'Morning Pickup - Barangay to School',
    'return' => 'Afternoon Return - School to Barangay',
    '' => '',
    _ => _label(value),
  };
}

String _label(String value) {
  if (value.isEmpty) {
    return value;
  }

  return value
      .replaceAll('_', ' ')
      .split(' ')
      .where((part) => part.isNotEmpty)
      .map((part) => part[0].toUpperCase() + part.substring(1).toLowerCase())
      .join(' ');
}

String _dateLabel(Object? value) {
  if (value == null) {
    return 'N/A';
  }

  final parsed = DateTime.tryParse(value.toString());
  if (parsed == null) {
    return value.toString();
  }

  final local = parsed.toLocal();
  final hour = local.hour == 0
      ? 12
      : local.hour > 12
      ? local.hour - 12
      : local.hour;
  final minute = local.minute.toString().padLeft(2, '0');
  final suffix = local.hour >= 12 ? 'PM' : 'AM';

  return '${_monthName(local.month)} ${local.day}, ${local.year} '
      '$hour:$minute $suffix';
}

String _monthName(int month) {
  const names = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  if (month < 1 || month > names.length) {
    return '';
  }

  return names[month - 1];
}

Map<String, dynamic> _asMap(Object? value) {
  return value is Map<String, dynamic> ? value : <String, dynamic>{};
}

T? _optionalMap<T>(Object? value, T Function(Map<String, dynamic>) mapper) {
  if (value is Map<String, dynamic>) {
    return mapper(value);
  }

  return null;
}

List<T> _listOf<T>(Object? value, T Function(Map<String, dynamic>) mapper) {
  if (value is! List) {
    return <T>[];
  }

  return value
      .whereType<Map<String, dynamic>>()
      .map(mapper)
      .toList(growable: false);
}

String _string(Object? value, [String fallback = '']) {
  if (value == null) {
    return fallback;
  }

  final text = value.toString();
  return text.isEmpty ? fallback : text;
}

int? _nullableInt(Object? value) {
  if (value == null) {
    return null;
  }

  if (value is int) {
    return value;
  }

  return int.tryParse(value.toString());
}

double? _doubleOrNull(Object? value) {
  if (value is num) {
    return value.toDouble();
  }

  return double.tryParse(value?.toString() ?? '');
}

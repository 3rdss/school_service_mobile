import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../notifications/mobile_notifications_screen.dart';
import 'driver_qr_validation_screen.dart';

enum DriverLocationState {
  inactive,
  permissionNeeded,
  serviceDisabled,
  denied,
  updating,
  active,
  failed,
}

class DriverDashboardScreen extends StatefulWidget {
  const DriverDashboardScreen({
    super.key,
    required this.session,
    required this.onLogout,
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final VoidCallback onLogout;
  final ApiClient apiClient;

  @override
  State<DriverDashboardScreen> createState() => _DriverDashboardScreenState();
}

class _DriverDashboardScreenState extends State<DriverDashboardScreen> {
  DriverDashboardData? _dashboard;
  String? _errorMessage;
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _snapshotPollInFlight = false;
  bool _locationUpdatesEnabled = false;
  bool _locationUpdateInFlight = false;
  DriverLocationState _locationState = DriverLocationState.inactive;
  String _locationMessage = 'Location updates start when a trip is active.';
  DateTime? _lastLocationUpdatedAt;
  double? _lastSpeedKmh;
  final Set<int> _actionIds = <int>{};
  Timer? _snapshotTimer;
  Timer? _locationTimer;

  @override
  void initState() {
    super.initState();
    _loadInitialDashboard();
    _snapshotTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _pollSnapshot(),
    );
  }

  @override
  void dispose() {
    _snapshotTimer?.cancel();
    _stopLocationLoop();
    super.dispose();
  }

  Future<DriverDashboardData> _loadDashboard() async {
    try {
      final response = await widget.apiClient.get(
        '/driver/dashboard',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw DriverDashboardException(response.message);
      }

      return DriverDashboardData.fromJson(response.body);
    } on DriverDashboardException {
      rethrow;
    } catch (_) {
      throw const DriverDashboardException(
        'Unable to reach the server. Please check the API connection.',
      );
    }
  }

  Future<DriverSnapshotUpdate> _loadSnapshot() async {
    final response = await widget.apiClient.get(
      '/driver/waiting-states/snapshot',
      token: widget.session.token,
    );

    if (!response.isOk) {
      throw DriverDashboardException(response.message);
    }

    return DriverSnapshotUpdate.fromJson(response.body);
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
      _syncLocationLoopWithTrip();
    } on DriverDashboardException catch (exception) {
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
      });
      _syncLocationLoopWithTrip();
    } on DriverDashboardException catch (exception) {
      if (!mounted) {
        return;
      }

      if (_dashboard == null) {
        setState(() => _errorMessage = exception.message);
      } else {
        _showMessage(exception.message);
      }
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  Future<void> _pollSnapshot() async {
    final dashboard = _dashboard;
    if (!mounted ||
        dashboard == null ||
        !dashboard.dashboard.canOperate ||
        _snapshotPollInFlight) {
      return;
    }

    _snapshotPollInFlight = true;

    try {
      final update = await _loadSnapshot();
      if (!mounted) {
        return;
      }

      final currentDashboard = _dashboard;
      if (currentDashboard == null) {
        return;
      }

      setState(() {
        _dashboard = currentDashboard.copyWithSnapshot(update);
      });
      _syncLocationLoopWithTrip();
    } catch (_) {
      // Same direction as web: keep dashboard usable and retry quietly.
    } finally {
      _snapshotPollInFlight = false;
    }
  }

  Future<void> _startTrip() async {
    final dashboard = _dashboard;
    if (dashboard == null) {
      return;
    }

    final result = await showDialog<_StartTripResult>(
      context: context,
      builder: (context) => _StartTripDialog(
        initialDirection:
            dashboard.tripDirectionSuggestion.direction ?? 'outbound',
        suggestion: dashboard.tripDirectionSuggestion,
      ),
    );

    if (result == null) {
      return;
    }

    setState(() => _isRefreshing = true);

    try {
      final response = await widget.apiClient.post(
        '/driver/trips/start',
        token: widget.session.token,
        body: {
          'trip_direction': result.direction,
          if (result.notes.isNotEmpty) 'notes': result.notes,
        },
      );

      if (!response.isOk) {
        throw DriverDashboardException(response.message);
      }

      _showMessage(response.message);
      final refreshed = await _loadDashboard();
      if (!mounted) {
        return;
      }

      setState(() => _dashboard = refreshed);
      _syncLocationLoopWithTrip();
    } on DriverDashboardException catch (exception) {
      _showMessage(exception.message);
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  Future<void> _endTrip() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => const _EndTripConfirmationDialog(),
    );

    if (confirmed != true) {
      return;
    }

    setState(() => _isRefreshing = true);

    try {
      final response = await widget.apiClient.post(
        '/driver/trips/end',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw DriverDashboardException(response.message);
      }

      _showMessage(response.message);
      final refreshed = await _loadDashboard();
      if (!mounted) {
        return;
      }

      setState(() => _dashboard = refreshed);
      _syncLocationLoopWithTrip();
    } on DriverDashboardException catch (exception) {
      _showMessage(exception.message);
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  Future<void> _respondToWaitingState(
    DriverWaitingState waitingState,
    String responseValue,
  ) async {
    if (responseValue == 'cannot_wait') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => _CannotWaitConfirmationDialog(
          studentName: waitingState.studentName,
        ),
      );

      if (confirmed != true) {
        return;
      }
    }

    await _runWaitingAction(waitingState.id, () async {
      final response = await widget.apiClient.post(
        '/driver/waiting-states/${waitingState.id}/respond',
        token: widget.session.token,
        body: {'driver_response': responseValue},
      );

      if (!response.isOk) {
        throw DriverDashboardException(response.message);
      }

      _showMessage(_driverResponseSuccessLabel(responseValue));
      await _refreshSnapshotAfterAction();
    });
  }

  Future<void> _markDone(DriverWaitingState waitingState) async {
    await _runWaitingAction(waitingState.id, () async {
      final response = await widget.apiClient.post(
        '/driver/waiting-states/${waitingState.id}/done',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw DriverDashboardException(response.message);
      }

      _showMessage('Request marked done.');
      await _refreshSnapshotAfterAction();
    });
  }

  Future<void> _runWaitingAction(
    int waitingStateId,
    Future<void> Function() action,
  ) async {
    if (_actionIds.contains(waitingStateId)) {
      return;
    }

    setState(() => _actionIds.add(waitingStateId));

    try {
      await action();
    } on DriverDashboardException catch (exception) {
      _showMessage(exception.message);
    } catch (_) {
      _showMessage('Unable to update the request. Please try again.');
    } finally {
      if (mounted) {
        setState(() => _actionIds.remove(waitingStateId));
      }
    }
  }

  Future<void> _refreshSnapshotAfterAction() async {
    final update = await _loadSnapshot();
    if (!mounted) {
      return;
    }

    final currentDashboard = _dashboard;
    if (currentDashboard == null) {
      return;
    }

    setState(() {
      _dashboard = currentDashboard.copyWithSnapshot(update);
    });
    _syncLocationLoopWithTrip();
  }

  Future<void> _enableLocationUpdates() async {
    final dashboard = _dashboard;
    if (dashboard?.activeTrip == null) {
      setState(() {
        _locationState = DriverLocationState.inactive;
        _locationMessage = 'Start a trip before enabling live tracking.';
      });
      return;
    }

    final ready = await _ensureLocationPermission();
    if (!ready || !mounted) {
      return;
    }

    setState(() {
      _locationUpdatesEnabled = true;
      _locationState = DriverLocationState.updating;
      _locationMessage = 'Sending bus location for live tracking...';
    });

    _startLocationLoop();
    await _sendLocationUpdate();
  }

  Future<bool> _ensureLocationPermission() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (mounted) {
        setState(() {
          _locationState = DriverLocationState.serviceDisabled;
          _locationMessage =
              'Location services are disabled. Enable location on this device.';
        });
      }
      return false;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      if (mounted) {
        setState(() {
          _locationState = DriverLocationState.permissionNeeded;
          _locationMessage = 'Requesting location permission...';
        });
      }
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied) {
      if (mounted) {
        setState(() {
          _locationState = DriverLocationState.denied;
          _locationMessage =
              'Location permission is needed for live tracking during a trip.';
        });
      }
      return false;
    }

    if (permission == LocationPermission.deniedForever) {
      if (mounted) {
        setState(() {
          _locationState = DriverLocationState.denied;
          _locationMessage =
              'Location permission is blocked. Enable it from app settings.';
        });
      }
      return false;
    }

    return true;
  }

  void _syncLocationLoopWithTrip() {
    final hasActiveTrip = _dashboard?.activeTrip != null;

    if (!hasActiveTrip) {
      _stopLocationLoop();
      if (mounted) {
        setState(() {
          _locationUpdatesEnabled = false;
          _locationUpdateInFlight = false;
          _locationState = DriverLocationState.inactive;
          _locationMessage = 'Live tracking starts when a trip is active.';
          _lastSpeedKmh = null;
        });
      }
      return;
    }

    if (_locationUpdatesEnabled && _locationTimer == null) {
      _startLocationLoop();
    } else if (!_locationUpdatesEnabled &&
        _locationState == DriverLocationState.inactive) {
      setState(() {
        _locationState = DriverLocationState.permissionNeeded;
        _locationMessage =
            'Enable live tracking so students and parents can see the bus and receive pickup arrival alerts.';
      });
    }
  }

  void _startLocationLoop() {
    if (_locationTimer != null) {
      return;
    }

    _locationTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _sendLocationUpdate(),
    );
  }

  void _stopLocationLoop() {
    _locationTimer?.cancel();
    _locationTimer = null;
  }

  Future<void> _sendLocationUpdate() async {
    final dashboard = _dashboard;
    if (!mounted ||
        dashboard?.activeTrip == null ||
        !_locationUpdatesEnabled ||
        _locationUpdateInFlight) {
      return;
    }

    _locationUpdateInFlight = true;
    if (mounted) {
      setState(() {
        _locationState = DriverLocationState.updating;
        _locationMessage = 'Sending bus location for live tracking...';
      });
    }

    try {
      final ready = await _ensureLocationPermission();
      if (!ready) {
        _locationUpdatesEnabled = false;
        _stopLocationLoop();
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );

      final speedKmh = position.speed >= 0 ? position.speed * 3.6 : null;
      final body = <String, dynamic>{
        'latitude': position.latitude,
        'longitude': position.longitude,
        if (speedKmh != null)
          'speed_kmh': double.parse(speedKmh.toStringAsFixed(2)),
      };

      final response = await widget.apiClient.post(
        '/driver/location/update',
        token: widget.session.token,
        body: body,
      );

      if (!response.isOk) {
        throw DriverDashboardException(response.message);
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _locationState = DriverLocationState.active;
        _locationMessage =
            'Live tracking is active for students, parents, and pickup arrival alerts.';
        _lastLocationUpdatedAt = DateTime.now();
        _lastSpeedKmh = speedKmh;
      });
    } on DriverDashboardException catch (exception) {
      if (mounted) {
        setState(() {
          _locationState = DriverLocationState.failed;
          _locationMessage = exception.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _locationState = DriverLocationState.failed;
          _locationMessage =
              'Unable to update location. The app will try again shortly.';
        });
      }
    } finally {
      _locationUpdateInFlight = false;
    }
  }

  void _openNotificationsScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MobileNotificationsScreen(session: widget.session),
      ),
    );
  }

  Future<void> _openQrValidationScreen() async {
    final shouldRefresh = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DriverQrValidationScreen(
          session: widget.session,
          apiClient: widget.apiClient,
        ),
      ),
    );

    if (shouldRefresh == true && mounted) {
      await _refresh();
    }
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Driver Dashboard'),
        actions: [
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
          IconButton(
            tooltip: 'Notifications',
            onPressed: _openNotificationsScreen,
            icon: const Icon(Icons.notifications_outlined),
          ),
          IconButton(
            tooltip: 'Logout',
            onPressed: widget.onLogout,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: SafeArea(
        child: Builder(
          builder: (context) {
            final dashboard = _dashboard;

            if (_isLoading && dashboard == null) {
              return const Center(child: CircularProgressIndicator());
            }

            if (dashboard == null) {
              return _DriverDashboardError(
                message:
                    _errorMessage ?? 'No driver dashboard data was returned.',
                onRetry: _loadInitialDashboard,
              );
            }

            return Stack(
              children: [
                RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(20),
                    children: [
                      _DriverHeader(data: dashboard),
                      const SizedBox(height: 16),
                      _DriverStatusCard(data: dashboard),
                      const SizedBox(height: 16),
                      _AssignedBusCard(bus: dashboard.assignedBus),
                      const SizedBox(height: 16),
                      _TripControlCard(
                        data: dashboard,
                        isBusy: _isRefreshing,
                        onStartTrip: _startTrip,
                        onEndTrip: _endTrip,
                      ),
                      const SizedBox(height: 16),
                      _LocationStatusCard(
                        hasActiveTrip: dashboard.activeTrip != null,
                        state: _locationState,
                        message: _locationMessage,
                        lastUpdatedAt: _lastLocationUpdatedAt,
                        speedKmh: _lastSpeedKmh,
                        isUpdating: _locationUpdateInFlight,
                        onEnable: _enableLocationUpdates,
                      ),
                      const SizedBox(height: 16),
                      _QrValidationEntryCard(
                        hasAssignedBus: dashboard.assignedBus != null,
                        onOpen: _openQrValidationScreen,
                      ),
                      const SizedBox(height: 16),
                      _WaitingSnapshotCard(
                        snapshot: dashboard.snapshot,
                        actionIds: _actionIds,
                        onRespond: _respondToWaitingState,
                        onDone: _markDone,
                      ),
                      const SizedBox(height: 16),
                      _RecentBoardingCard(logs: dashboard.recentBoardingLogs),
                      const SizedBox(height: 16),
                      _ScheduleCard(schedules: dashboard.visibleSchedules),
                      const SizedBox(height: 16),
                      _AnnouncementsCard(
                        announcements: dashboard.announcements,
                      ),
                    ],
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

class DriverDashboardData {
  const DriverDashboardData({
    required this.driver,
    required this.dashboard,
    required this.assignedBus,
    required this.activeTrip,
    required this.tripDirectionSuggestion,
    required this.snapshot,
    required this.recentBoardingLogs,
    required this.visibleSchedules,
    required this.announcements,
  });

  final DriverSummary? driver;
  final DriverDashboardSummary dashboard;
  final DriverBusSummary? assignedBus;
  final DriverTripSummary? activeTrip;
  final TripDirectionSuggestion tripDirectionSuggestion;
  final DriverWaitingSnapshot snapshot;
  final List<DriverBoardingLog> recentBoardingLogs;
  final List<DriverScheduleSummary> visibleSchedules;
  final List<DriverAnnouncementSummary> announcements;

  factory DriverDashboardData.fromJson(Map<String, dynamic> json) {
    final activeWaitingStates = _listOf(
      json['active_waiting_states'],
      DriverWaitingState.fromJson,
    );
    final waitingCounts = _listOf(
      json['waiting_counts'],
      DriverWaitingCount.fromJson,
    );
    final pickupPoints = _listOf(
      json['pickup_points'],
      DriverPickupPointSummary.fromJson,
    );

    return DriverDashboardData(
      driver: _optionalMap(json['driver'], DriverSummary.fromJson),
      dashboard: DriverDashboardSummary.fromJson(_asMap(json['dashboard'])),
      assignedBus: _optionalMap(
        json['assigned_bus'],
        DriverBusSummary.fromJson,
      ),
      activeTrip: _optionalMap(json['active_trip'], DriverTripSummary.fromJson),
      tripDirectionSuggestion: TripDirectionSuggestion.fromJson(
        _asMap(json['trip_direction_suggestion']),
      ),
      snapshot: DriverWaitingSnapshot(
        canViewRequests: true,
        statusMessage: 'Waiting-state snapshot is available.',
        activeTripBoardingCount: _int(json['active_trip_boarding_count']),
        totalActiveCount: activeWaitingStates.length,
        waitRequestCount: activeWaitingStates
            .where((state) => state.actionType == 'wait_request')
            .length,
        imHereCount: activeWaitingStates
            .where((state) => state.actionType == 'im_here')
            .length,
        waitingCounts: waitingCounts,
        pickupPoints: pickupPoints,
        activeWaitingStates: activeWaitingStates,
      ),
      recentBoardingLogs: _listOf(
        json['recent_boarding_logs'],
        DriverBoardingLog.fromJson,
      ),
      visibleSchedules: _listOf(
        json['visible_schedules'],
        DriverScheduleSummary.fromJson,
      ),
      announcements: _listOf(
        json['announcements'],
        DriverAnnouncementSummary.fromJson,
      ),
    );
  }

  DriverDashboardData copyWithSnapshot(DriverSnapshotUpdate update) {
    return DriverDashboardData(
      driver: update.driver ?? driver,
      dashboard: dashboard.copyWithTrip(update.activeTrip),
      assignedBus: update.assignedBus ?? assignedBus,
      activeTrip: update.activeTrip,
      tripDirectionSuggestion: tripDirectionSuggestion,
      snapshot: update.snapshot,
      recentBoardingLogs: recentBoardingLogs,
      visibleSchedules: visibleSchedules,
      announcements: announcements,
    );
  }
}

class DriverSnapshotUpdate {
  const DriverSnapshotUpdate({
    required this.driver,
    required this.assignedBus,
    required this.activeTrip,
    required this.snapshot,
  });

  final DriverSummary? driver;
  final DriverBusSummary? assignedBus;
  final DriverTripSummary? activeTrip;
  final DriverWaitingSnapshot snapshot;

  factory DriverSnapshotUpdate.fromJson(Map<String, dynamic> json) {
    return DriverSnapshotUpdate(
      driver: _optionalMap(json['driver'], DriverSummary.fromJson),
      assignedBus: _optionalMap(
        json['assigned_bus'],
        DriverBusSummary.fromJson,
      ),
      activeTrip: _optionalMap(json['active_trip'], DriverTripSummary.fromJson),
      snapshot: DriverWaitingSnapshot.fromJson(_asMap(json['snapshot'])),
    );
  }
}

class DriverSummary {
  const DriverSummary({required this.fullName, required this.isActive});

  final String fullName;
  final bool isActive;

  factory DriverSummary.fromJson(Map<String, dynamic> json) {
    return DriverSummary(
      fullName: _string(json['full_name'], 'Driver'),
      isActive: json['is_active'] == true,
    );
  }
}

class DriverDashboardSummary {
  const DriverDashboardSummary({
    required this.canOperate,
    required this.currentStatus,
    required this.statusMessage,
  });

  final bool canOperate;
  final String currentStatus;
  final String statusMessage;

  factory DriverDashboardSummary.fromJson(Map<String, dynamic> json) {
    return DriverDashboardSummary(
      canOperate: json['can_operate'] == true,
      currentStatus: _string(json['current_status'], 'Unknown'),
      statusMessage: _string(json['status_message']),
    );
  }

  DriverDashboardSummary copyWithTrip(DriverTripSummary? activeTrip) {
    return DriverDashboardSummary(
      canOperate: canOperate,
      currentStatus: activeTrip == null ? 'No Active Trip' : 'Trip Active',
      statusMessage: activeTrip == null
          ? 'No active trip is running.'
          : 'Active trip is running.',
    );
  }
}

class DriverBusSummary {
  const DriverBusSummary({
    required this.id,
    required this.busName,
    required this.plateNumber,
    required this.status,
    required this.capacity,
    required this.routeName,
  });

  final int? id;
  final String busName;
  final String plateNumber;
  final String status;
  final String capacity;
  final String routeName;

  factory DriverBusSummary.fromJson(Map<String, dynamic> json) {
    final route = _asMap(json['route']);

    return DriverBusSummary(
      id: _nullableInt(json['id']),
      busName: _string(json['bus_name'], 'No assigned bus'),
      plateNumber: _string(json['plate_number'], 'N/A'),
      status: _label(_string(json['status'], 'unknown')),
      capacity: _string(json['capacity'], 'N/A'),
      routeName: _string(route['route_name'], 'No route assigned'),
    );
  }
}

class DriverTripSummary {
  const DriverTripSummary({
    required this.id,
    required this.tripStatus,
    required this.tripDirection,
    required this.startedAt,
    required this.lastLocationAt,
    required this.busName,
    required this.routeName,
  });

  final int? id;
  final String tripStatus;
  final String tripDirection;
  final String startedAt;
  final String lastLocationAt;
  final String busName;
  final String routeName;

  factory DriverTripSummary.fromJson(Map<String, dynamic> json) {
    return DriverTripSummary(
      id: _nullableInt(json['id']),
      tripStatus: _label(_string(json['trip_status'], 'active')),
      tripDirection: _directionLabel(_string(json['trip_direction'])),
      startedAt: _dateLabel(json['started_at']),
      lastLocationAt: _dateLabel(json['last_location_at']),
      busName: _string(json['bus_name'], 'Assigned bus'),
      routeName: _string(json['route_name'], 'Assigned route'),
    );
  }
}

class TripDirectionSuggestion {
  const TripDirectionSuggestion({
    required this.direction,
    required this.label,
    required this.highlight,
    required this.message,
  });

  final String? direction;
  final String label;
  final String highlight;
  final String message;

  factory TripDirectionSuggestion.fromJson(Map<String, dynamic> json) {
    final direction = _string(json['direction']);
    return TripDirectionSuggestion(
      direction: direction.isEmpty ? null : direction,
      label: _string(json['label']),
      highlight: _string(json['highlight']),
      message: _string(json['message']),
    );
  }
}

class DriverWaitingSnapshot {
  const DriverWaitingSnapshot({
    required this.canViewRequests,
    required this.statusMessage,
    required this.activeTripBoardingCount,
    required this.totalActiveCount,
    required this.waitRequestCount,
    required this.imHereCount,
    required this.waitingCounts,
    required this.pickupPoints,
    required this.activeWaitingStates,
  });

  final bool canViewRequests;
  final String statusMessage;
  final int activeTripBoardingCount;
  final int totalActiveCount;
  final int waitRequestCount;
  final int imHereCount;
  final List<DriverWaitingCount> waitingCounts;
  final List<DriverPickupPointSummary> pickupPoints;
  final List<DriverWaitingState> activeWaitingStates;

  factory DriverWaitingSnapshot.fromJson(Map<String, dynamic> json) {
    return DriverWaitingSnapshot(
      canViewRequests: json['can_view_requests'] == true,
      statusMessage: _string(json['status_message']),
      activeTripBoardingCount: _int(json['active_trip_boarding_count']),
      totalActiveCount: _int(json['total_active_count']),
      waitRequestCount: _int(json['wait_request_count']),
      imHereCount: _int(json['im_here_count']),
      waitingCounts: _listOf(
        json['waiting_counts'],
        DriverWaitingCount.fromJson,
      ),
      pickupPoints: _listOf(
        json['pickup_points'],
        DriverPickupPointSummary.fromJson,
      ),
      activeWaitingStates: _listOf(
        json['active_waiting_states'],
        DriverWaitingState.fromJson,
      ),
    );
  }
}

class DriverWaitingState {
  const DriverWaitingState({
    required this.id,
    required this.studentName,
    required this.studentIdNumber,
    required this.actionType,
    required this.actionLabel,
    required this.pickupPointName,
    required this.requestedAt,
    required this.driverResponse,
    required this.isActive,
  });

  final int id;
  final String studentName;
  final String studentIdNumber;
  final String actionType;
  final String actionLabel;
  final String pickupPointName;
  final String requestedAt;
  final String driverResponse;
  final bool isActive;

  bool get canRespond {
    return actionType == 'wait_request' && driverResponse.isEmpty && isActive;
  }

  factory DriverWaitingState.fromJson(Map<String, dynamic> json) {
    final student = _asMap(json['student']);
    final pickupPoint = _asMap(json['pickup_point']);

    return DriverWaitingState(
      id: _int(json['id']),
      studentName: _string(student['full_name'], 'Student'),
      studentIdNumber: _string(student['student_id_number']),
      actionType: _string(json['action_type']),
      actionLabel: _string(json['action_label'], 'Request'),
      pickupPointName: _string(
        pickupPoint['pickup_point_name'],
        _string(json['pickup_point_name'], 'Pickup point unavailable'),
      ),
      requestedAt: _dateLabel(json['requested_at']),
      driverResponse: _string(json['driver_response']),
      isActive: json['is_active'] == true,
    );
  }
}

class DriverWaitingCount {
  const DriverWaitingCount({
    required this.pickupPointName,
    required this.count,
  });

  final String pickupPointName;
  final int count;

  factory DriverWaitingCount.fromJson(Map<String, dynamic> json) {
    return DriverWaitingCount(
      pickupPointName: _string(
        json['pickup_point_name'],
        'Unknown Pickup Point',
      ),
      count: _int(json['count']),
    );
  }
}

class DriverPickupPointSummary {
  const DriverPickupPointSummary({
    required this.name,
    required this.totalActiveCount,
    required this.waitRequestCount,
    required this.imHereCount,
  });

  final String name;
  final int totalActiveCount;
  final int waitRequestCount;
  final int imHereCount;

  factory DriverPickupPointSummary.fromJson(Map<String, dynamic> json) {
    return DriverPickupPointSummary(
      name: _string(json['name'], 'Pickup Point'),
      totalActiveCount: _int(json['total_active_count']),
      waitRequestCount: _int(json['wait_request_count']),
      imHereCount: _int(json['im_here_count']),
    );
  }
}

class DriverBoardingLog {
  const DriverBoardingLog({
    required this.studentName,
    required this.studentIdNumber,
    required this.boardingStatus,
    required this.scanSource,
    required this.boardedAt,
    required this.pickupPointName,
  });

  final String studentName;
  final String studentIdNumber;
  final String boardingStatus;
  final String scanSource;
  final String boardedAt;
  final String pickupPointName;

  factory DriverBoardingLog.fromJson(Map<String, dynamic> json) {
    final student = _asMap(json['student']);

    return DriverBoardingLog(
      studentName: _string(student['full_name'], 'Student'),
      studentIdNumber: _string(student['student_id_number']),
      boardingStatus: _label(_string(json['boarding_status'], 'boarded')),
      scanSource: _label(_string(json['scan_source'], 'manual')),
      boardedAt: _string(
        json['boarded_at_label'],
        _dateLabel(json['boarded_at']),
      ),
      pickupPointName: _string(json['pickup_point_name'], 'N/A'),
    );
  }
}

class DriverScheduleSummary {
  const DriverScheduleSummary({
    required this.scheduleName,
    required this.tripDirection,
    required this.departureTime,
    required this.arrivalTime,
    required this.days,
    required this.routeName,
  });

  final String scheduleName;
  final String tripDirection;
  final String departureTime;
  final String arrivalTime;
  final List<String> days;
  final String routeName;

  factory DriverScheduleSummary.fromJson(Map<String, dynamic> json) {
    final route = _asMap(json['route']);

    return DriverScheduleSummary(
      scheduleName: _string(json['schedule_name'], 'Schedule'),
      tripDirection: _directionLabel(_string(json['trip_direction'])),
      departureTime: _string(json['departure_time_label'], 'N/A'),
      arrivalTime: _string(json['arrival_time_label'], 'N/A'),
      days: _stringList(json['days']),
      routeName: _string(route['route_name'], 'N/A'),
    );
  }
}

class DriverAnnouncementSummary {
  const DriverAnnouncementSummary({
    required this.title,
    required this.message,
    required this.publishedDateLabel,
  });

  final String title;
  final String message;
  final String publishedDateLabel;

  factory DriverAnnouncementSummary.fromJson(Map<String, dynamic> json) {
    return DriverAnnouncementSummary(
      title: _string(json['title'], 'Announcement'),
      message: _string(json['message']),
      publishedDateLabel: _string(json['published_date_label']),
    );
  }
}

class _DriverHeader extends StatelessWidget {
  const _DriverHeader({required this.data});

  final DriverDashboardData data;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Welcome, ${data.driver?.fullName ?? 'Driver'}',
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          data.assignedBus == null
              ? 'No assigned bus yet.'
              : '${data.assignedBus!.busName} - ${data.assignedBus!.routeName}',
          style: TextStyle(color: Colors.grey.shade700),
        ),
      ],
    );
  }
}

class _DriverStatusCard extends StatelessWidget {
  const _DriverStatusCard({required this.data});

  final DriverDashboardData data;

  @override
  Widget build(BuildContext context) {
    final isActive = data.activeTrip != null;
    final canOperate = data.dashboard.canOperate;
    final color = !canOperate
        ? Colors.orange
        : isActive
        ? Colors.green
        : Colors.blueGrey;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isActive
                  ? Icons.route_outlined
                  : canOperate
                  ? Icons.pause_circle_outline
                  : Icons.info_outline,
              color: color,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    data.dashboard.currentStatus,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (data.dashboard.statusMessage.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(data.dashboard.statusMessage),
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

class _AssignedBusCard extends StatelessWidget {
  const _AssignedBusCard({required this.bus});

  final DriverBusSummary? bus;

  @override
  Widget build(BuildContext context) {
    final data = bus;
    if (data == null) {
      return const _EmptyCard(
        title: 'Assigned Bus',
        icon: Icons.directions_bus_outlined,
        message: 'No bus is assigned to this driver account yet.',
      );
    }

    return _SectionCard(
      title: 'Assigned Bus',
      icon: Icons.directions_bus_outlined,
      children: [
        _InfoRow(label: 'Bus', value: data.busName),
        _InfoRow(label: 'Plate', value: data.plateNumber),
        _InfoRow(label: 'Route', value: data.routeName),
        _InfoRow(label: 'Status', value: data.status),
        _InfoRow(label: 'Capacity', value: data.capacity),
      ],
    );
  }
}

class _TripControlCard extends StatelessWidget {
  const _TripControlCard({
    required this.data,
    required this.isBusy,
    required this.onStartTrip,
    required this.onEndTrip,
  });

  final DriverDashboardData data;
  final bool isBusy;
  final VoidCallback onStartTrip;
  final VoidCallback onEndTrip;

  @override
  Widget build(BuildContext context) {
    final activeTrip = data.activeTrip;
    final canOperate = data.dashboard.canOperate;

    return _SectionCard(
      title: 'Trip Controls',
      icon: Icons.alt_route_outlined,
      children: [
        if (activeTrip != null) ...[
          _InfoRow(label: 'Direction', value: activeTrip.tripDirection),
          _InfoRow(label: 'Started At', value: activeTrip.startedAt),
          _InfoRow(label: 'Last Location', value: activeTrip.lastLocationAt),
          _InfoRow(
            label: 'Boarded',
            value: data.snapshot.activeTripBoardingCount.toString(),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: isBusy ? null : onEndTrip,
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('End Trip'),
            ),
          ),
        ] else ...[
          Text(
            canOperate
                ? 'Start a trip when the bus is ready to operate.'
                : 'Trip controls are unavailable until the driver has an active assigned bus and route.',
            style: TextStyle(color: Colors.grey.shade700),
          ),
          if (data.tripDirectionSuggestion.highlight.isNotEmpty) ...[
            const SizedBox(height: 10),
            _SoftNotice(
              icon: Icons.schedule_outlined,
              message: data.tripDirectionSuggestion.highlight,
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: canOperate && !isBusy ? onStartTrip : null,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Start Trip'),
            ),
          ),
        ],
      ],
    );
  }
}

class _LocationStatusCard extends StatelessWidget {
  const _LocationStatusCard({
    required this.hasActiveTrip,
    required this.state,
    required this.message,
    required this.lastUpdatedAt,
    required this.speedKmh,
    required this.isUpdating,
    required this.onEnable,
  });

  final bool hasActiveTrip;
  final DriverLocationState state;
  final String message;
  final DateTime? lastUpdatedAt;
  final double? speedKmh;
  final bool isUpdating;
  final VoidCallback onEnable;

  @override
  Widget build(BuildContext context) {
    final color = _locationColor(state);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(_locationIcon(state), color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Live Tracking',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(message),
                      if (hasActiveTrip) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Required for student/parent live map updates and pickup arrival alerts.',
                          style: TextStyle(color: Colors.grey.shade700),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (isUpdating) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (lastUpdatedAt != null || speedKmh != null) ...[
              const SizedBox(height: 12),
              if (lastUpdatedAt != null)
                _InfoRow(
                  label: 'Last Update',
                  value: _timeLabel(lastUpdatedAt!),
                ),
              if (speedKmh != null)
                _InfoRow(
                  label: 'Speed',
                  value: '${speedKmh!.toStringAsFixed(1)} km/h',
                ),
            ],
            if (hasActiveTrip &&
                state != DriverLocationState.active &&
                state != DriverLocationState.updating) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onEnable,
                  icon: const Icon(Icons.my_location_outlined),
                  label: const Text('Enable Live Tracking'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _QrValidationEntryCard extends StatelessWidget {
  const _QrValidationEntryCard({
    required this.hasAssignedBus,
    required this.onOpen,
  });

  final bool hasAssignedBus;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.qr_code_scanner_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'QR Boarding',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        hasAssignedBus
                            ? 'Validate a student QR token for boarding.'
                            : 'Assign a bus first before validating QR tokens.',
                        style: TextStyle(color: Colors.grey.shade700),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: hasAssignedBus ? onOpen : null,
                icon: const Icon(Icons.verified_outlined),
                label: const Text('Open QR Validation'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WaitingSnapshotCard extends StatelessWidget {
  const _WaitingSnapshotCard({
    required this.snapshot,
    required this.actionIds,
    required this.onRespond,
    required this.onDone,
  });

  final DriverWaitingSnapshot snapshot;
  final Set<int> actionIds;
  final void Function(DriverWaitingState waitingState, String response)
  onRespond;
  final void Function(DriverWaitingState waitingState) onDone;

  @override
  Widget build(BuildContext context) {
    if (!snapshot.canViewRequests) {
      return _EmptyCard(
        title: 'Student Requests',
        icon: Icons.front_hand_outlined,
        message: snapshot.statusMessage.isEmpty
            ? 'Student requests are unavailable.'
            : snapshot.statusMessage,
      );
    }

    return _SectionCard(
      title: 'Student Requests',
      icon: Icons.front_hand_outlined,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _CountChip(
              label: 'Active',
              count: snapshot.totalActiveCount,
              color: Colors.green,
            ),
            _CountChip(
              label: 'Wait',
              count: snapshot.waitRequestCount,
              color: Colors.orange,
            ),
            _CountChip(
              label: "I'm Here",
              count: snapshot.imHereCount,
              color: Colors.blue,
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (snapshot.pickupPoints.isNotEmpty ||
            snapshot.waitingCounts.isNotEmpty) ...[
          _PickupSummaryExpansion(snapshot: snapshot),
          const SizedBox(height: 12),
        ],
        if (snapshot.activeWaitingStates.isEmpty)
          Text(
            'No active wait requests or pickup-point statuses.',
            style: TextStyle(color: Colors.grey.shade700),
          )
        else
          for (final waitingState in snapshot.activeWaitingStates)
            _WaitingStateTile(
              waitingState: waitingState,
              isBusy: actionIds.contains(waitingState.id),
              onRespond: onRespond,
              onDone: onDone,
            ),
      ],
    );
  }
}

class _WaitingStateTile extends StatelessWidget {
  const _WaitingStateTile({
    required this.waitingState,
    required this.isBusy,
    required this.onRespond,
    required this.onDone,
  });

  final DriverWaitingState waitingState;
  final bool isBusy;
  final void Function(DriverWaitingState waitingState, String response)
  onRespond;
  final void Function(DriverWaitingState waitingState) onDone;

  @override
  Widget build(BuildContext context) {
    final responseLabel = _driverResponseLabel(waitingState.driverResponse);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                waitingState.actionType == 'wait_request'
                    ? Icons.front_hand_outlined
                    : Icons.location_on_outlined,
                color: waitingState.actionType == 'wait_request'
                    ? Colors.orange.shade800
                    : Colors.blue.shade700,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      waitingState.studentName,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      waitingState.actionLabel,
                      style: TextStyle(color: Colors.grey.shade700),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _InfoRow(label: 'Pickup', value: waitingState.pickupPointName),
          if (waitingState.studentIdNumber.isNotEmpty)
            _InfoRow(label: 'Student ID', value: waitingState.studentIdNumber),
          _InfoRow(label: 'Requested', value: waitingState.requestedAt),
          if (responseLabel.isNotEmpty)
            _InfoRow(label: 'Response', value: responseLabel),
          const SizedBox(height: 8),
          if (isBusy)
            const LinearProgressIndicator()
          else ...[
            if (waitingState.canRespond)
              _WaitingResponseActions(
                onWaitFive: () => onRespond(waitingState, 'wait_5_minutes'),
                onWaitTen: () => onRespond(waitingState, 'wait_10_minutes'),
                onCannotWait: () => onRespond(waitingState, 'cannot_wait'),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: waitingState.isActive
                    ? () => onDone(waitingState)
                    : null,
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Mark Done'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PickupSummaryExpansion extends StatelessWidget {
  const _PickupSummaryExpansion({required this.snapshot});

  final DriverWaitingSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final pickupPoints = snapshot.pickupPoints;
    final counts = snapshot.waitingCounts;

    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        leading: const Icon(Icons.pin_drop_outlined, size: 20),
        title: const Text(
          'Pickup point summary',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          '${snapshot.totalActiveCount} active across pickup points',
          style: TextStyle(color: Colors.grey.shade700),
        ),
        children: [
          const SizedBox(height: 8),
          if (pickupPoints.isNotEmpty)
            for (final pickupPoint in pickupPoints)
              _ListTileSummary(
                title: pickupPoint.name,
                subtitle:
                    '${pickupPoint.waitRequestCount} wait, ${pickupPoint.imHereCount} here',
                trailing: pickupPoint.totalActiveCount.toString(),
              )
          else
            for (final count in counts)
              _ListTileSummary(
                title: count.pickupPointName,
                subtitle: 'Active student requests',
                trailing: count.count.toString(),
              ),
        ],
      ),
    );
  }
}

class _WaitingResponseActions extends StatelessWidget {
  const _WaitingResponseActions({
    required this.onWaitFive,
    required this.onWaitTen,
    required this.onCannotWait,
  });

  final VoidCallback onWaitFive;
  final VoidCallback onWaitTen;
  final VoidCallback onCannotWait;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final waitFiveButton = _FixedActionButton(
      child: OutlinedButton(
        onPressed: onWaitFive,
        child: const Text('Wait 5 minutes'),
      ),
    );
    final waitTenButton = _FixedActionButton(
      child: OutlinedButton(
        onPressed: onWaitTen,
        child: const Text('Wait 10 minutes'),
      ),
    );
    final cannotWaitButton = _FixedActionButton(
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: colorScheme.error,
          foregroundColor: colorScheme.onError,
        ),
        onPressed: onCannotWait,
        icon: const Icon(Icons.warning_amber_outlined),
        label: const Text('Cannot Wait'),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 420) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              waitFiveButton,
              const SizedBox(height: 8),
              waitTenButton,
              const SizedBox(height: 8),
              cannotWaitButton,
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: waitFiveButton),
                const SizedBox(width: 8),
                Expanded(child: waitTenButton),
              ],
            ),
            const SizedBox(height: 8),
            cannotWaitButton,
          ],
        );
      },
    );
  }
}

class _FixedActionButton extends StatelessWidget {
  const _FixedActionButton({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(width: double.infinity, height: 48, child: child);
  }
}

class _RecentBoardingCard extends StatelessWidget {
  const _RecentBoardingCard({required this.logs});

  final List<DriverBoardingLog> logs;

  @override
  Widget build(BuildContext context) {
    if (logs.isEmpty) {
      return const _EmptyCard(
        title: 'Recent Boarding',
        icon: Icons.confirmation_number_outlined,
        message: 'No boarding records yet.',
      );
    }

    return _SectionCard(
      title: 'Recent Boarding',
      icon: Icons.confirmation_number_outlined,
      children: [
        for (final log in logs.take(5))
          _ListTileSummary(
            title: log.studentName,
            subtitle:
                '${log.boardingStatus} via ${log.scanSource} - ${log.pickupPointName}',
            trailing: log.boardedAt,
          ),
      ],
    );
  }
}

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({required this.schedules});

  final List<DriverScheduleSummary> schedules;

  @override
  Widget build(BuildContext context) {
    if (schedules.isEmpty) {
      return const _EmptyCard(
        title: 'Schedules',
        icon: Icons.calendar_month_outlined,
        message: 'No schedules are visible yet.',
      );
    }

    return _SectionCard(
      title: 'Schedules',
      icon: Icons.calendar_month_outlined,
      children: [
        for (final schedule in schedules.take(4))
          _ListTileSummary(
            title: schedule.scheduleName,
            subtitle:
                '${schedule.departureTime} - ${schedule.arrivalTime}\n${schedule.tripDirection}',
            trailing: schedule.days.join(', '),
          ),
      ],
    );
  }
}

class _AnnouncementsCard extends StatelessWidget {
  const _AnnouncementsCard({required this.announcements});

  final List<DriverAnnouncementSummary> announcements;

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

class _StartTripDialog extends StatefulWidget {
  const _StartTripDialog({
    required this.initialDirection,
    required this.suggestion,
  });

  final String initialDirection;
  final TripDirectionSuggestion suggestion;

  @override
  State<_StartTripDialog> createState() => _StartTripDialogState();
}

class _StartTripDialogState extends State<_StartTripDialog> {
  late String _direction;
  final TextEditingController _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _direction = widget.initialDirection == 'return' ? 'return' : 'outbound';
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.route_outlined, color: colorScheme.primary),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Start Trip',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (widget.suggestion.message.isNotEmpty) ...[
                Text(widget.suggestion.message),
                const SizedBox(height: 14),
              ],
              DropdownButtonFormField<String>(
                initialValue: _direction,
                decoration: const InputDecoration(labelText: 'Trip Direction'),
                items: const [
                  DropdownMenuItem(
                    value: 'outbound',
                    child: Text('Morning Pickup'),
                  ),
                  DropdownMenuItem(
                    value: 'return',
                    child: Text('Afternoon Return'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _direction = value);
                  }
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _notesController,
                minLines: 2,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Notes',
                  hintText: 'Optional',
                ),
              ),
              const SizedBox(height: 20),
              _TripDialogActions(
                cancelLabel: 'Cancel',
                confirmLabel: 'Start Trip',
                confirmColor: colorScheme.primary,
                confirmTextColor: colorScheme.onPrimary,
                onCancel: () => Navigator.of(context).pop(),
                onConfirm: () => Navigator.of(context).pop(
                  _StartTripResult(
                    direction: _direction,
                    notes: _notesController.text.trim(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EndTripConfirmationDialog extends StatelessWidget {
  const _EndTripConfirmationDialog();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.stop_circle_outlined, color: colorScheme.error),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'End active trip?',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                'This will close the current active trip.',
                style: TextStyle(color: Colors.grey.shade700),
              ),
              const SizedBox(height: 20),
              _TripDialogActions(
                cancelLabel: 'Cancel',
                confirmLabel: 'End Trip',
                confirmColor: colorScheme.error,
                confirmTextColor: colorScheme.onError,
                onCancel: () => Navigator.of(context).pop(false),
                onConfirm: () => Navigator.of(context).pop(true),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CannotWaitConfirmationDialog extends StatelessWidget {
  const _CannotWaitConfirmationDialog({required this.studentName});

  final String studentName;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_outlined, color: colorScheme.error),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Send cannot wait response?',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                'This will tell $studentName that the bus cannot wait and close the request.',
                style: TextStyle(color: Colors.grey.shade700),
              ),
              const SizedBox(height: 20),
              _TripDialogActions(
                cancelLabel: 'Cancel',
                confirmLabel: 'Send Response',
                confirmColor: colorScheme.error,
                confirmTextColor: colorScheme.onError,
                onCancel: () => Navigator.of(context).pop(false),
                onConfirm: () => Navigator.of(context).pop(true),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TripDialogActions extends StatelessWidget {
  const _TripDialogActions({
    required this.cancelLabel,
    required this.confirmLabel,
    required this.confirmColor,
    required this.confirmTextColor,
    required this.onCancel,
    required this.onConfirm,
  });

  final String cancelLabel;
  final String confirmLabel;
  final Color confirmColor;
  final Color confirmTextColor;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final cancelButton = SizedBox(
      height: 48,
      child: OutlinedButton(onPressed: onCancel, child: Text(cancelLabel)),
    );
    final confirmButton = SizedBox(
      height: 48,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: confirmColor,
          foregroundColor: confirmTextColor,
        ),
        onPressed: onConfirm,
        child: Text(confirmLabel),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 300) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [confirmButton, const SizedBox(height: 10), cancelButton],
          );
        }

        return Row(
          children: [
            Expanded(child: cancelButton),
            const SizedBox(width: 12),
            Expanded(child: confirmButton),
          ],
        );
      },
    );
  }
}

class _StartTripResult {
  const _StartTripResult({required this.direction, required this.notes});

  final String direction;
  final String notes;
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
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(
                  trailing,
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 2,
                  style: TextStyle(
                    color: Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CountChip extends StatelessWidget {
  const _CountChip({
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Chip(
      avatar: CircleAvatar(
        backgroundColor: color.withValues(alpha: 0.14),
        foregroundColor: color,
        child: Text(count.toString()),
      ),
      label: Text(label),
    );
  }
}

class _SoftNotice extends StatelessWidget {
  const _SoftNotice({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.green.shade100),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: Colors.green.shade800),
          const SizedBox(width: 8),
          Expanded(child: Text(message)),
        ],
      ),
    );
  }
}

class _DriverDashboardError extends StatelessWidget {
  const _DriverDashboardError({required this.message, required this.onRetry});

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
              'Unable to load driver dashboard.',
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

class DriverDashboardException implements Exception {
  const DriverDashboardException(this.message);

  final String message;

  @override
  String toString() => message;
}

String _directionLabel(String value) {
  return switch (value) {
    'outbound' => 'Morning Pickup - Barangay to School',
    'return' => 'Afternoon Return - School to Barangay',
    '' => '',
    _ => _label(value),
  };
}

String _driverResponseLabel(String value) {
  return switch (value) {
    'wait_5_minutes' => 'Driver will wait 5 minutes',
    'wait_10_minutes' => 'Driver will wait 10 minutes',
    'cannot_wait' => 'Driver cannot wait',
    _ => '',
  };
}

String _driverResponseSuccessLabel(String value) {
  final label = _driverResponseLabel(value);
  return label.isEmpty ? 'Response sent.' : '$label.';
}

IconData _locationIcon(DriverLocationState state) {
  return switch (state) {
    DriverLocationState.active => Icons.location_on_outlined,
    DriverLocationState.updating => Icons.sync_outlined,
    DriverLocationState.failed => Icons.error_outline,
    DriverLocationState.denied => Icons.location_disabled_outlined,
    DriverLocationState.serviceDisabled => Icons.location_off_outlined,
    DriverLocationState.permissionNeeded => Icons.my_location_outlined,
    DriverLocationState.inactive => Icons.pause_circle_outline,
  };
}

Color _locationColor(DriverLocationState state) {
  return switch (state) {
    DriverLocationState.active => Colors.green,
    DriverLocationState.updating => Colors.blue,
    DriverLocationState.failed => Colors.red,
    DriverLocationState.denied => Colors.orange,
    DriverLocationState.serviceDisabled => Colors.orange,
    DriverLocationState.permissionNeeded => Colors.blueGrey,
    DriverLocationState.inactive => Colors.grey,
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

  return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')} $hour:$minute $suffix';
}

String _timeLabel(DateTime value) {
  final local = value.toLocal();
  final hour = local.hour == 0
      ? 12
      : local.hour > 12
      ? local.hour - 12
      : local.hour;
  final minute = local.minute.toString().padLeft(2, '0');
  final second = local.second.toString().padLeft(2, '0');
  final suffix = local.hour >= 12 ? 'PM' : 'AM';

  return '$hour:$minute:$second $suffix';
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

List<String> _stringList(Object? value) {
  if (value is! List) {
    return <String>[];
  }

  return value.map((item) => item.toString()).toList(growable: false);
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

int? _nullableInt(Object? value) {
  if (value == null) {
    return null;
  }

  if (value is int) {
    return value;
  }

  return int.tryParse(value.toString());
}

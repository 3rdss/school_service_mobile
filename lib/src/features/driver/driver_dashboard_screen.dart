import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../shared/widgets/utility_app_bar_accent.dart';
import '../../widgets/privacy_agreement_action.dart';
import '../notifications/mobile_notifications_screen.dart';
import '../student/student_wait_conversation_screen.dart';
import 'driver_profile_screen.dart';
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

enum DriverDestination { home, requests, board, notifications, more }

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
  DriverDestination _destination = DriverDestination.home;
  final Set<DriverDestination> _visitedDestinations = {DriverDestination.home};
  final MobileNotificationsController _notificationsController =
      MobileNotificationsController();
  DriverDashboardData? _dashboard;
  String? _errorMessage;
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isDepartingForBarangayRoute = false;
  bool _isDepartingForSchool = false;
  bool _snapshotPollInFlight = false;
  bool _locationUpdatesEnabled = false;
  bool _locationUpdateInFlight = false;
  DriverLocationState _locationState = DriverLocationState.inactive;
  String _locationMessage = 'Location updates start when a trip is active.';
  DateTime? _lastLocationUpdatedAt;
  double? _lastSpeedKmh;
  Position? _lastDriverPosition;
  int? _activeMapTripId;
  int? _lastArrivedPickupPointId;
  String? _liveOperationalStatus;
  int _pickupInfoWindowRequestId = 0;
  bool _returnDestinationReminderShown = false;
  final Set<int> _actionIds = <int>{};
  final Set<int> _departedReturnTripIds = <int>{};
  final Set<int> _departedSchoolTripIds = <int>{};
  final Set<int> _shownArrivedPickupPointIds = <int>{};
  Timer? _snapshotTimer;
  StreamSubscription<Position>? _locationSubscription;
  Timer? _locationRestartTimer;
  int _locationRestartAttempts = 0;
  DateTime? _lastLocationSentAt;

  @override
  void initState() {
    super.initState();
    _loadInitialDashboard();
    _startSnapshotTimer();
  }

  void _startSnapshotTimer() {
    _snapshotTimer?.cancel();
    _snapshotTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _pollSnapshot(),
    );
  }

  @override
  void dispose() {
    _snapshotTimer?.cancel();
    _locationRestartTimer?.cancel();
    _stopLocationLoop();
    _notificationsController.dispose();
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

    final locationReady = await _confirmLocationReadyForTripStart();
    if (!locationReady || !mounted) {
      if (mounted) await _showLocationRequiredDialog();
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

      setState(() {
        _dashboard = refreshed;
        _liveOperationalStatus = null;
        _returnDestinationReminderShown = false;
      });
      _syncLocationLoopWithTrip();
      unawaited(_autoEnableLocationAfterTripStart());
    } on DriverDashboardException catch (exception) {
      _showMessage(exception.message);
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  Future<void> _showLocationRequiredDialog() {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Location required'),
        content: const Text(
          'Turn on device Location/GPS and allow location access, then tap Start Trip again.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirmLocationReadyForTripStart() async {
    final permissionReady = await _ensureLocationPermission();
    if (!permissionReady || !mounted) return false;

    setState(() {
      _locationState = DriverLocationState.updating;
      _locationMessage = 'Checking current GPS before starting the trip...';
    });
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (!mounted) return false;
      setState(() {
        _lastDriverPosition = position;
        _locationState = DriverLocationState.updating;
        _locationMessage =
            'Location is ready. Live tracking will start with the trip.';
      });
      return true;
    } catch (_) {
      if (mounted) {
        setState(() {
          _locationState = DriverLocationState.failed;
          _locationMessage =
              'Current GPS could not be confirmed. Check device Location, then try Start Trip again.';
        });
      }
      return false;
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
      _locationUpdatesEnabled = false;
      _stopLocationLoop();
      final refreshed = await _loadDashboard();
      if (!mounted) {
        return;
      }

      setState(() {
        _dashboard = refreshed;
        _liveOperationalStatus = null;
        _returnDestinationReminderShown = false;
      });
      _syncLocationLoopWithTrip();
    } on DriverDashboardException catch (exception) {
      _showMessage(exception.message);
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  Future<void> _departForSchool() async {
    final activeTrip = _dashboard?.activeTrip;
    final activeTripId = activeTrip?.id;
    if (activeTrip == null ||
        activeTrip.tripDirectionValue != 'outbound' ||
        activeTripId == null ||
        _isDepartingForSchool ||
        _departedSchoolTripIds.contains(activeTripId)) {
      return;
    }

    setState(() => _isDepartingForSchool = true);

    try {
      final response = await widget.apiClient.post(
        '/driver/trips/depart-for-school',
        token: widget.session.token,
      );

      if (!response.isOk) {
        if (response.message ==
            'Departure for school has already been recorded for this morning trip.') {
          setState(() => _departedSchoolTripIds.add(activeTripId));
        }
        throw DriverDashboardException(response.message);
      }

      setState(() => _departedSchoolTripIds.add(activeTripId));
      _showMessage('Departure for school has been recorded.');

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
        setState(() => _isDepartingForSchool = false);
      }
    }
  }

  Future<void> _departForBarangayRoute() async {
    final activeTrip = _dashboard?.activeTrip;
    final activeTripId = activeTrip?.id;
    if (activeTrip == null ||
        activeTrip.tripDirectionValue != 'return' ||
        activeTripId == null ||
        _isDepartingForBarangayRoute ||
        _departedReturnTripIds.contains(activeTripId)) {
      return;
    }

    setState(() => _isDepartingForBarangayRoute = true);

    try {
      final response = await widget.apiClient.post(
        '/driver/trips/depart-for-barangay-route',
        token: widget.session.token,
      );

      if (!response.isOk) {
        if (response.message ==
            'This return trip has already been marked departed for the barangay route.') {
          setState(() => _departedReturnTripIds.add(activeTripId));
        }
        throw DriverDashboardException(response.message);
      }

      setState(() => _departedReturnTripIds.add(activeTripId));
      _showMessage('Departed for barangay route has been recorded.');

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
        setState(() => _isDepartingForBarangayRoute = false);
      }
    }
  }

  Future<NonQrBoardingPreview> _previewNonQrFallbackBoarding(
    String studentIdNumber,
  ) async {
    try {
      final response = await widget.apiClient.post(
        '/driver/boarding/preview',
        token: widget.session.token,
        body: {'student_id_number': studentIdNumber},
      );

      if (!response.isOk) {
        throw DriverDashboardException(response.message);
      }

      return NonQrBoardingPreview.fromJson(response.body);
    } on DriverDashboardException {
      rethrow;
    } catch (_) {
      throw const DriverDashboardException(
        'Unable to preview non-QR fallback boarding. Please check the API connection.',
      );
    }
  }

  Future<NonQrBoardingResult> _confirmNonQrFallbackBoarding(
    String studentIdNumber,
  ) async {
    try {
      final response = await widget.apiClient.post(
        '/driver/boarding',
        token: widget.session.token,
        body: {'student_id_number': studentIdNumber},
      );

      if (!response.isOk) {
        throw DriverDashboardException(response.message);
      }

      final result = NonQrBoardingResult.fromJson(response.body);
      final refreshed = await _loadDashboard();

      if (mounted) {
        setState(() => _dashboard = refreshed);
        _syncLocationLoopWithTrip();
        _showMessage(response.message);
      }

      return result;
    } on DriverDashboardException {
      rethrow;
    } catch (_) {
      throw const DriverDashboardException(
        'Unable to confirm non-QR fallback boarding. Please check the API connection.',
      );
    }
  }

  Future<void> _openNonQrFallbackDialog() async {
    await showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _NonQrFallbackBoardingDialog(
        onPreview: _previewNonQrFallbackBoarding,
        onConfirm: _confirmNonQrFallbackBoarding,
      ),
    );
  }

  Future<void> _correctTripDirection(String direction) async {
    final dashboard = _dashboard;
    if (dashboard?.activeTrip == null || _isRefreshing) {
      return;
    }

    setState(() => _isRefreshing = true);

    try {
      final response = await widget.apiClient.post(
        '/driver/trips/start',
        token: widget.session.token,
        body: {'trip_action': 'correct_direction', 'trip_direction': direction},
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

  Future<void> _openWaitConversation(DriverWaitingState waitingState) async {
    _snapshotTimer?.cancel();
    _snapshotTimer = null;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => StudentWaitConversationScreen(
          session: widget.session,
          apiClient: widget.apiClient,
          waitingStateId: waitingState.id,
          busName: _dashboard?.assignedBus?.busName ?? 'Assigned Bus',
          pickupPointName: waitingState.pickupPointName,
          apiRole: 'driver',
          title: waitingState.studentName,
        ),
      ),
    );
    if (!mounted) return;
    _startSnapshotTimer();
    await _pollSnapshot();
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

  Future<void> _autoEnableLocationAfterTripStart() async {
    final dashboard = _dashboard;
    if (!mounted ||
        dashboard?.activeTrip == null ||
        _locationUpdatesEnabled ||
        _locationUpdateInFlight) {
      return;
    }

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (mounted) {
        setState(() {
          _locationState = DriverLocationState.serviceDisabled;
          _locationMessage =
              'Location services are disabled. Enable location, then tap Enable Live Tracking.';
        });
      }
      return;
    }

    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse) {
      await _enableLocationUpdates();
      return;
    }

    if (mounted) {
      setState(() {
        _locationState = permission == LocationPermission.deniedForever
            ? DriverLocationState.denied
            : DriverLocationState.permissionNeeded;
        _locationMessage =
            'Tap Enable Live Tracking to allow GPS updates for this trip.';
      });
    }
  }

  Future<bool> _ensureLocationPermission() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (mounted) {
        setState(() {
          _locationState = DriverLocationState.serviceDisabled;
          _locationMessage =
              'Location services are disabled. Turn on device location, then tap Enable Live Tracking again.';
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
              'Location permission is still blocked or not allowed.';
        });
      }
      return false;
    }

    return true;
  }

  void _syncLocationLoopWithTrip() {
    final activeTripId = _dashboard?.activeTrip?.id;
    final hasActiveTrip = activeTripId != null;

    if (!hasActiveTrip) {
      _stopLocationLoop();
      if (mounted) {
        setState(() {
          _activeMapTripId = null;
          _locationUpdatesEnabled = false;
          _locationUpdateInFlight = false;
          _locationState = DriverLocationState.inactive;
          _locationMessage = 'Live tracking starts when a trip is active.';
          _lastSpeedKmh = null;
          _lastDriverPosition = null;
          _shownArrivedPickupPointIds.clear();
        });
      }
      return;
    }

    if (_activeMapTripId != activeTripId) {
      _activeMapTripId = activeTripId;
      _lastDriverPosition = null;
      _returnDestinationReminderShown = false;
      _shownArrivedPickupPointIds.clear();
    }

    if (_locationUpdatesEnabled && _locationSubscription == null) {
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
    if (_locationSubscription != null) {
      return;
    }

    _locationRestartTimer?.cancel();
    _locationRestartTimer = null;

    final locationSettings = defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 0,
            intervalDuration: Duration(seconds: 5),
            foregroundNotificationConfig: ForegroundNotificationConfig(
              notificationTitle: 'Trip tracking active',
              notificationText:
                  'School Service Monitor is sharing the bus location for the active trip.',
              notificationChannelName: 'Active trip tracking',
              enableWakeLock: true,
              setOngoing: true,
            ),
          )
        : const LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 0,
          );

    _locationSubscription = Geolocator.getPositionStream(
      locationSettings: locationSettings,
    ).listen(_handleLocationPosition, onError: _handleLocationStreamError);
  }

  void _stopLocationLoop() {
    _locationRestartTimer?.cancel();
    _locationRestartTimer = null;
    _locationRestartAttempts = 0;
    final subscription = _locationSubscription;
    _locationSubscription = null;
    _lastLocationSentAt = null;
    if (subscription != null) {
      unawaited(subscription.cancel());
    }
  }

  void _handleLocationPosition(Position position) {
    _locationRestartAttempts = 0;
    final now = DateTime.now();
    final lastSentAt = _lastLocationSentAt;
    if (lastSentAt != null &&
        now.difference(lastSentAt) < const Duration(seconds: 4)) {
      return;
    }

    _lastLocationSentAt = now;
    unawaited(_sendLocationUpdate(position));
  }

  void _handleLocationStreamError(Object _) {
    if (!mounted) {
      return;
    }

    setState(() {
      _locationState = DriverLocationState.failed;
      _locationMessage =
          'Location tracking was interrupted. Checking GPS and retrying automatically.';
    });

    final subscription = _locationSubscription;
    _locationSubscription = null;
    if (subscription != null) {
      unawaited(subscription.cancel());
    }
    _scheduleLocationStreamRestart();
  }

  void _scheduleLocationStreamRestart() {
    if (!mounted ||
        !_locationUpdatesEnabled ||
        _dashboard?.activeTrip == null) {
      return;
    }

    _locationRestartTimer?.cancel();
    final delaySeconds = math.min(
      30,
      2 << math.min(_locationRestartAttempts, 4),
    );
    _locationRestartAttempts += 1;
    _locationRestartTimer = Timer(Duration(seconds: delaySeconds), () async {
      _locationRestartTimer = null;
      if (!mounted ||
          !_locationUpdatesEnabled ||
          _dashboard?.activeTrip == null) {
        return;
      }

      final ready = await _ensureLocationPermission();
      if (!ready || !mounted) {
        return;
      }

      _startLocationLoop();
    });
  }

  Future<void> _sendLocationUpdate([Position? streamedPosition]) async {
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

      final position =
          streamedPosition ??
          await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 12),
            ),
          );
      if (mounted) {
        setState(() => _lastDriverPosition = position);
      }

      final speedKmh = position.speed >= 0 ? position.speed * 3.6 : null;
      final body = <String, dynamic>{
        'latitude': position.latitude,
        'longitude': position.longitude,
        'location_accuracy_meters': double.parse(
          position.accuracy.toStringAsFixed(2),
        ),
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

      final arrivedPickupPointId = _nullableInt(
        _asMap(response.body['data'])['arrived_pickup_point_id'],
      );
      final operationalStatus = _string(
        _asMap(response.body['data'])['operational_status'],
      );
      final shouldShowArrivedMessage =
          arrivedPickupPointId != null &&
          _shownArrivedPickupPointIds.add(arrivedPickupPointId);

      setState(() {
        _locationState = DriverLocationState.active;
        _locationMessage =
            'Live tracking is active for students, parents, and pickup arrival alerts.';
        _lastLocationUpdatedAt = DateTime.now();
        _lastSpeedKmh = speedKmh;
        _lastDriverPosition = position;
        _liveOperationalStatus = operationalStatus.isEmpty
            ? _liveOperationalStatus
            : operationalStatus;
        if (shouldShowArrivedMessage) {
          _lastArrivedPickupPointId = arrivedPickupPointId;
          _pickupInfoWindowRequestId += 1;
        }
      });

      _showReturnDestinationReminderIfNeeded(position);

      if (shouldShowArrivedMessage) {
        _showMessage(
          'Arrived at ${_pickupPointNameById(arrivedPickupPointId)}.',
        );
      }
    } on DriverDashboardException catch (exception) {
      if (exception.message.toLowerCase().contains('no active trip')) {
        _locationUpdatesEnabled = false;
        _stopLocationLoop();
      }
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

  String _pickupPointNameById(int pickupPointId) {
    final pickupPoints = _dashboard?.snapshot.pickupPoints ?? const [];
    for (final pickupPoint in pickupPoints) {
      if (pickupPoint.id == pickupPointId) {
        return pickupPoint.name;
      }
    }

    return 'pickup point';
  }

  void _showReturnDestinationReminderIfNeeded(Position position) {
    final dashboard = _dashboard;
    final destination = dashboard?.assignedBus?.routeStartLatLng;
    if (_returnDestinationReminderShown ||
        dashboard?.activeTrip?.tripDirectionValue != 'return' ||
        destination == null ||
        position.accuracy > 100) {
      return;
    }

    final distanceMeters = Geolocator.distanceBetween(
      position.latitude,
      position.longitude,
      destination.latitude,
      destination.longitude,
    );
    if (distanceMeters > 100) {
      return;
    }

    _returnDestinationReminderShown = true;
    _showMessage(
      'Return destination reached. If service is complete and the bus is safely stopped, end the trip manually.',
    );
  }

  void _logout() {
    _locationUpdatesEnabled = false;
    _stopLocationLoop();
    widget.onLogout();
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

  void _selectDestination(int index) {
    final next = DriverDestination.values[index];
    if (next == _destination) {
      return;
    }

    setState(() {
      _destination = next;
      _visitedDestinations.add(next);
    });
  }

  void _returnHome() {
    if (_destination == DriverDestination.home) {
      return;
    }
    setState(() => _destination = DriverDestination.home);
  }

  String get _pageTitle => switch (_destination) {
    DriverDestination.home => 'Driver Dashboard',
    DriverDestination.requests => 'Pickup Requests',
    DriverDestination.board => 'Student Boarding',
    DriverDestination.notifications => 'Notifications',
    DriverDestination.more => 'More',
  };

  List<Widget> _destinationPages(DriverDashboardData dashboard) {
    return [
      _DriverDestinationList(
        children: [
          _DriverHeader(data: dashboard),
          const SizedBox(height: 16),
          _DriverStatusCard(
            data: dashboard,
            liveOperationalStatus: _liveOperationalStatus,
          ),
          const SizedBox(height: 16),
          _AssignedBusCard(bus: dashboard.assignedBus),
          const SizedBox(height: 16),
          _TripControlCard(
            data: dashboard,
            isBusy: _isRefreshing,
            isDepartingForBarangayRoute: _isDepartingForBarangayRoute,
            departedReturnTripIds: _departedReturnTripIds,
            isDepartingForSchool: _isDepartingForSchool,
            departedSchoolTripIds: _departedSchoolTripIds,
            onStartTrip: _startTrip,
            onEndTrip: _endTrip,
            onDepartForBarangayRoute: _departForBarangayRoute,
            onDepartForSchool: _departForSchool,
            onCorrectDirection: _correctTripDirection,
          ),
          const SizedBox(height: 16),
          _LocationStatusCard(
            hasActiveTrip: dashboard.activeTrip != null,
            state: _locationState,
            message: _locationMessage,
            lastUpdatedAt: _lastLocationUpdatedAt,
            speedKmh: _lastSpeedKmh,
            activeTripId: dashboard.activeTrip?.id,
            activeTripDirectionValue: dashboard.activeTrip?.tripDirectionValue,
            driverPosition: _lastDriverPosition,
            pickupPoints: dashboard.snapshot.pickupPoints,
            activeWaitingStates: dashboard.snapshot.activeWaitingStates,
            assignedBus: dashboard.assignedBus,
            arrivedPickupPointId: _lastArrivedPickupPointId,
            pickupInfoWindowRequestId: _pickupInfoWindowRequestId,
            isUpdating: _locationUpdateInFlight,
            onEnable: _enableLocationUpdates,
          ),
        ],
      ),
      _DriverDestinationList(
        children: [
          _DriverDestinationIntro(
            icon: Icons.front_hand_outlined,
            title: 'Pickup Requests',
            message:
                'Review active Wait Request and I\'m Here updates for this Bus and Trip.',
            count: dashboard.snapshot.totalActiveCount,
          ),
          const SizedBox(height: 16),
          _WaitingSnapshotCard(
            snapshot: dashboard.snapshot,
            actionIds: _actionIds,
            onRespond: _respondToWaitingState,
            onOpenConversation: _openWaitConversation,
          ),
        ],
      ),
      _DriverDestinationList(
        children: [
          const _DriverDestinationIntro(
            icon: Icons.how_to_reg_outlined,
            title: 'Student Boarding',
            message:
                'Use the existing QR process for boarding. The non-QR option remains a fallback.',
          ),
          const SizedBox(height: 16),
          _QrValidationEntryCard(
            hasActiveTrip: dashboard.activeTrip != null,
            hasAssignedBus: dashboard.assignedBus != null,
            onOpen: _openQrValidationScreen,
          ),
          const SizedBox(height: 16),
          _NonQrFallbackBoardingCard(
            hasActiveTrip: dashboard.activeTrip != null,
            hasAssignedBus: dashboard.assignedBus != null,
            onOpen: _openNonQrFallbackDialog,
          ),
          const SizedBox(height: 16),
          _RecentBoardingCard(logs: dashboard.recentBoardingLogs),
        ],
      ),
      _visitedDestinations.contains(DriverDestination.notifications)
          ? MobileNotificationsScreen(
              key: const PageStorageKey('driver-notifications'),
              session: widget.session,
              apiClient: widget.apiClient,
              embedded: true,
              controller: _notificationsController,
            )
          : const SizedBox.shrink(),
      _DriverMoreDestination(
        session: widget.session,
        driver: dashboard.driver,
        assignedBus: dashboard.assignedBus,
        schedules: dashboard.visibleSchedules,
        announcements: dashboard.announcements,
        onLogout: _logout,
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
        canPop: _destination == DriverDestination.home,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) {
            _returnHome();
          }
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(_pageTitle),
            actions: [
              if (_destination == DriverDestination.notifications)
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
              else if (_destination != DriverDestination.more)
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
                  return _DriverDashboardError(
                    message:
                        _errorMessage ??
                        'No driver dashboard data was returned.',
                    onRetry: _loadInitialDashboard,
                  );
                }
                return Stack(
                  children: [
                    IndexedStack(
                      index: _destination.index,
                      children: _destinationPages(dashboard),
                    ),
                    if (_isRefreshing && _destination == DriverDestination.home)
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
                  tooltip: 'Driver home',
                ),
                NavigationDestination(
                  icon: Icon(Icons.front_hand_outlined),
                  selectedIcon: Icon(Icons.front_hand),
                  label: 'Requests',
                  tooltip: 'Pickup requests',
                ),
                NavigationDestination(
                  icon: Icon(Icons.how_to_reg_outlined),
                  selectedIcon: Icon(Icons.how_to_reg),
                  label: 'Board',
                  tooltip: 'Student boarding',
                ),
                NavigationDestination(
                  icon: Icon(Icons.notifications_outlined),
                  selectedIcon: Icon(Icons.notifications),
                  label: 'Notifs',
                  tooltip: 'Notifications',
                ),
                NavigationDestination(
                  icon: Icon(Icons.more_horiz),
                  selectedIcon: Icon(Icons.more),
                  label: 'More',
                  tooltip: 'More driver options',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DriverDestinationList extends StatelessWidget {
  const _DriverDestinationList({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async {
        final state = context
            .findAncestorStateOfType<_DriverDashboardScreenState>();
        await state?._refresh();
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        children: children,
      ),
    );
  }
}

class _DriverDestinationIntro extends StatelessWidget {
  const _DriverDestinationIntro({
    required this.icon,
    required this.title,
    required this.message,
    this.count,
  });

  final IconData icon;
  final String title;
  final String message;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: const Color(0xFFE7F6EC),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: const Color(0xFFD5F2DE),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: const Color(0xFF146236)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                      if (count != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF146236),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '$count active',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(message),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DriverMoreDestination extends StatelessWidget {
  const _DriverMoreDestination({
    required this.session,
    required this.driver,
    required this.assignedBus,
    required this.schedules,
    required this.announcements,
    required this.onLogout,
    required this.apiClient,
  });

  final AuthSessionData session;
  final DriverSummary? driver;
  final DriverBusSummary? assignedBus;
  final List<DriverScheduleSummary> schedules;
  final List<DriverAnnouncementSummary> announcements;
  final VoidCallback onLogout;
  final ApiClient apiClient;

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text(
          'Active location updates on this device will stop when you log out.',
        ),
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
      onLogout();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        Card(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => DriverProfileScreen(
                  session: session,
                  initialBusName: assignedBus?.busName ?? '',
                  initialRouteName: assignedBus?.routeName ?? '',
                  apiClient: apiClient,
                ),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 26,
                    backgroundColor: Color(0xFFD5F2DE),
                    child: Icon(Icons.badge_outlined, color: Color(0xFF146236)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          driver?.fullName ?? session.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          assignedBus == null
                              ? 'Driver account - No assigned Bus'
                              : 'Driver - ${assignedBus!.busName}',
                        ),
                        Text(
                          driver?.isActive == true
                              ? 'Active account'
                              : 'Inactive account',
                          style: TextStyle(color: Colors.grey.shade700),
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
        ),
        const SizedBox(height: 16),
        _DriverMoreNavigationTile(
          icon: Icons.calendar_month_outlined,
          title: 'Schedules',
          subtitle: schedules.isEmpty
              ? 'No schedules are visible yet.'
              : '${schedules.length} ${schedules.length == 1 ? 'schedule' : 'schedules'} available',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => _DriverSchedulesScreen(
                session: session,
                apiClient: apiClient,
                initialSchedules: schedules,
              ),
            ),
          ),
        ),
        _DriverMoreNavigationTile(
          icon: Icons.campaign_outlined,
          title: 'Announcements',
          subtitle: announcements.isEmpty
              ? 'No active announcements.'
              : '${announcements.length} active ${announcements.length == 1 ? 'announcement' : 'announcements'}',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => _DriverAnnouncementsScreen(
                session: session,
                apiClient: apiClient,
                initialAnnouncements: announcements,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            minVerticalPadding: 12,
            leading: const Icon(
              Icons.privacy_tip_outlined,
              color: Color(0xFF146236),
            ),
            title: const Text(
              'Privacy',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: const Text('Open the Privacy Notice & User Agreement.'),
            trailing: const Icon(Icons.open_in_new),
            onTap: () => PrivacyAgreementAction.open(context),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: ListTile(
            minVerticalPadding: 12,
            leading: Icon(
              Icons.logout,
              color: Theme.of(context).colorScheme.error,
            ),
            title: const Text(
              'Log Out',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: const Text('End this session on this device.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _confirmLogout(context),
          ),
        ),
      ],
    );
  }
}

class _DriverMoreNavigationTile extends StatelessWidget {
  const _DriverMoreNavigationTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        minVerticalPadding: 12,
        leading: Icon(icon, color: const Color(0xFF146236)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}

class _DriverSchedulesScreen extends StatefulWidget {
  const _DriverSchedulesScreen({
    required this.session,
    required this.apiClient,
    required this.initialSchedules,
  });

  final AuthSessionData session;
  final ApiClient apiClient;
  final List<DriverScheduleSummary> initialSchedules;

  @override
  State<_DriverSchedulesScreen> createState() => _DriverSchedulesScreenState();
}

class _DriverSchedulesScreenState extends State<_DriverSchedulesScreen> {
  late List<DriverScheduleSummary> _schedules;
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    _schedules = widget.initialSchedules;
  }

  Future<void> _refresh() async {
    if (_isRefreshing) {
      return;
    }
    setState(() => _isRefreshing = true);
    try {
      final response = await widget.apiClient.get(
        '/driver/dashboard',
        token: widget.session.token,
      );
      if (!response.isOk) {
        throw DriverDashboardException(response.message);
      }
      final dashboard = DriverDashboardData.fromJson(response.body);
      if (mounted) {
        setState(() => _schedules = dashboard.visibleSchedules);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Unable to refresh schedules.')),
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Schedules'),
        bottom: utilityAppBarAccent,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _isRefreshing ? null : _refresh,
            icon: UtilityRefreshIcon(isRefreshing: _isRefreshing),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            children: [_ScheduleCard(schedules: _schedules, showAll: true)],
          ),
        ),
      ),
    );
  }
}

class _DriverAnnouncementsScreen extends StatefulWidget {
  const _DriverAnnouncementsScreen({
    required this.session,
    required this.apiClient,
    required this.initialAnnouncements,
  });

  final AuthSessionData session;
  final ApiClient apiClient;
  final List<DriverAnnouncementSummary> initialAnnouncements;

  @override
  State<_DriverAnnouncementsScreen> createState() =>
      _DriverAnnouncementsScreenState();
}

class _DriverAnnouncementsScreenState
    extends State<_DriverAnnouncementsScreen> {
  late List<DriverAnnouncementSummary> _announcements;
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    _announcements = widget.initialAnnouncements;
  }

  Future<void> _refresh() async {
    if (_isRefreshing) {
      return;
    }
    setState(() => _isRefreshing = true);
    try {
      final response = await widget.apiClient.get(
        '/driver/dashboard',
        token: widget.session.token,
      );
      if (!response.isOk) {
        throw DriverDashboardException(response.message);
      }
      final dashboard = DriverDashboardData.fromJson(response.body);
      if (mounted) {
        setState(() => _announcements = dashboard.announcements);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Unable to refresh announcements.')),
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Announcements'),
        bottom: utilityAppBarAccent,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _isRefreshing ? null : _refresh,
            icon: UtilityRefreshIcon(isRefreshing: _isRefreshing),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            children: [_AnnouncementsCard(announcements: _announcements)],
          ),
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
    required this.directionCorrection,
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
  final DriverDirectionCorrection directionCorrection;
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
      directionCorrection: DriverDirectionCorrection.fromJson(
        _asMap(json['active_trip_direction_correction']),
      ),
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
    final nextAssignedBus =
        update.assignedBus?.copyWithMissingRouteGeometryFrom(assignedBus) ??
        assignedBus;

    return DriverDashboardData(
      driver: update.driver ?? driver,
      dashboard: dashboard.copyWithTrip(update.activeTrip),
      assignedBus: nextAssignedBus,
      activeTrip: update.activeTrip,
      directionCorrection:
          update.snapshot.activeTripBoardingCount > 0 ||
              update.snapshot.activeWaitingStates.isNotEmpty
          ? const DriverDirectionCorrection(
              allowed: false,
              message:
                  'Direction cannot be changed because trip activity has already started. End the trip and start a new one with the correct direction.',
            )
          : directionCorrection,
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
    required this.routeStartLatitude,
    required this.routeStartLongitude,
    required this.routeEndLatitude,
    required this.routeEndLongitude,
    required this.routePolyline,
  });

  final int? id;
  final String busName;
  final String plateNumber;
  final String status;
  final String capacity;
  final String routeName;
  final double? routeStartLatitude;
  final double? routeStartLongitude;
  final double? routeEndLatitude;
  final double? routeEndLongitude;
  final String routePolyline;

  LatLng? get routeStartLatLng {
    final lat = routeStartLatitude;
    final lng = routeStartLongitude;
    if (lat == null || lng == null) {
      return null;
    }

    return LatLng(lat, lng);
  }

  LatLng? get routeEndLatLng {
    final lat = routeEndLatitude;
    final lng = routeEndLongitude;
    if (lat == null || lng == null) {
      return null;
    }

    return LatLng(lat, lng);
  }

  DriverBusSummary copyWithMissingRouteGeometryFrom(
    DriverBusSummary? fallback,
  ) {
    if (fallback == null ||
        (id != null && fallback.id != null && id != fallback.id)) {
      return this;
    }

    return DriverBusSummary(
      id: id,
      busName: busName,
      plateNumber: plateNumber,
      status: status,
      capacity: capacity,
      routeName: routeName,
      routeStartLatitude: routeStartLatitude ?? fallback.routeStartLatitude,
      routeStartLongitude: routeStartLongitude ?? fallback.routeStartLongitude,
      routeEndLatitude: routeEndLatitude ?? fallback.routeEndLatitude,
      routeEndLongitude: routeEndLongitude ?? fallback.routeEndLongitude,
      routePolyline: routePolyline.isEmpty
          ? fallback.routePolyline
          : routePolyline,
    );
  }

  factory DriverBusSummary.fromJson(Map<String, dynamic> json) {
    final route = _asMap(json['route']);

    return DriverBusSummary(
      id: _nullableInt(json['id']),
      busName: _string(json['bus_name'], 'No assigned bus'),
      plateNumber: _string(json['plate_number'], 'N/A'),
      status: _label(_string(json['status'], 'unknown')),
      capacity: _string(json['capacity'], 'N/A'),
      routeName: _string(route['route_name'], 'No route assigned'),
      routeStartLatitude: _doubleOrNull(route['start_latitude']),
      routeStartLongitude: _doubleOrNull(route['start_longitude']),
      routeEndLatitude: _doubleOrNull(route['end_latitude']),
      routeEndLongitude: _doubleOrNull(route['end_longitude']),
      routePolyline: _string(route['route_polyline']),
    );
  }
}

class DriverDirectionCorrection {
  const DriverDirectionCorrection({
    required this.allowed,
    required this.message,
  });

  final bool allowed;
  final String message;

  factory DriverDirectionCorrection.fromJson(Map<String, dynamic> json) {
    return DriverDirectionCorrection(
      allowed: json['allowed'] == true,
      message: _string(json['message']),
    );
  }
}

class DriverTripSummary {
  const DriverTripSummary({
    required this.id,
    required this.tripStatus,
    required this.tripDirectionValue,
    required this.tripDirection,
    required this.startedAt,
    required this.lastLocationAt,
    required this.busName,
    required this.routeName,
    required this.departedForBarangayRoute,
    required this.departedForSchool,
  });

  final int? id;
  final String tripStatus;
  final String tripDirectionValue;
  final String tripDirection;
  final String startedAt;
  final String lastLocationAt;
  final String busName;
  final String routeName;
  final bool departedForBarangayRoute;
  final bool departedForSchool;

  factory DriverTripSummary.fromJson(Map<String, dynamic> json) {
    return DriverTripSummary(
      id: _nullableInt(json['id']),
      tripStatus: _label(_string(json['trip_status'], 'active')),
      tripDirectionValue: _string(json['trip_direction']),
      tripDirection: _directionLabel(_string(json['trip_direction'])),
      startedAt: _dateLabel(json['started_at']),
      lastLocationAt: _dateLabel(json['last_location_at']),
      busName: _string(json['bus_name'], 'Assigned bus'),
      routeName: _string(json['route_name'], 'Assigned route'),
      departedForBarangayRoute:
          json['departed_for_barangay_route'] == true ||
          json['has_departed_for_barangay_route'] == true ||
          json['active_trip_departed_for_barangay'] == true,
      departedForSchool: json['departed_for_school'] == true,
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
    required this.unreadMessageCount,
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
  final int unreadMessageCount;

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
      unreadMessageCount: _int(json['unread_message_count']),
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
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.radiusMeters,
    required this.stopOrder,
    required this.distanceFromPreviousMeters,
    required this.durationFromPreviousSeconds,
    required this.totalActiveCount,
    required this.waitRequestCount,
    required this.imHereCount,
  });

  final int id;
  final String name;
  final double? latitude;
  final double? longitude;
  final double? radiusMeters;
  final int? stopOrder;
  final int? distanceFromPreviousMeters;
  final int? durationFromPreviousSeconds;
  final int totalActiveCount;
  final int waitRequestCount;
  final int imHereCount;

  LatLng? get latLng {
    final lat = latitude;
    final lng = longitude;
    if (lat == null || lng == null) {
      return null;
    }

    return LatLng(lat, lng);
  }

  String get mapDetailLabel {
    return '$radiusDetailLabel\n'
        'Total Active Waiting Count: $totalActiveCount\n'
        'Wait Request Count: $waitRequestCount\n'
        'I\'m Here Count: $imHereCount';
  }

  String get radiusDetailLabel {
    return radiusMeters == null
        ? 'Radius unavailable'
        : 'Radius: ${radiusMeters!.toStringAsFixed(0)} meters';
  }

  factory DriverPickupPointSummary.fromJson(Map<String, dynamic> json) {
    return DriverPickupPointSummary(
      id: _int(json['id']),
      name: _string(json['name'], 'Pickup Point'),
      latitude: _doubleOrNull(json['latitude']),
      longitude: _doubleOrNull(json['longitude']),
      radiusMeters: _doubleOrNull(json['radius_meters']),
      stopOrder: _nullableInt(json['stop_order']),
      distanceFromPreviousMeters: _nullableInt(
        json['distance_from_previous_meters'],
      ),
      durationFromPreviousSeconds: _nullableInt(
        json['duration_from_previous_seconds'],
      ),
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
      scanSource: _scanSourceLabel(_string(json['scan_source'], 'manual')),
      boardedAt: _string(
        json['boarded_at_label'],
        _dateLabel(json['boarded_at']),
      ),
      pickupPointName: _string(json['pickup_point_name'], 'N/A'),
    );
  }
}

class NonQrBoardingPreview {
  const NonQrBoardingPreview({
    required this.studentName,
    required this.studentIdNumber,
    required this.pickupPointName,
    required this.busName,
    required this.routeName,
    required this.tripLabel,
    required this.boardingStatus,
  });

  final String studentName;
  final String studentIdNumber;
  final String pickupPointName;
  final String busName;
  final String routeName;
  final String tripLabel;
  final String boardingStatus;

  factory NonQrBoardingPreview.fromJson(Map<String, dynamic> json) {
    final data = _asMap(json['data']);
    final preview = _asMap(data['boarding_preview']);
    final tripId = _nullableInt(preview['trip_id']);
    final direction = _string(preview['trip_direction'], 'Trip');

    return NonQrBoardingPreview(
      studentName: _string(preview['student_name'], 'Student'),
      studentIdNumber: _string(preview['student_id_number']),
      pickupPointName: _string(preview['pickup_point_name'], 'Not linked'),
      busName: _string(preview['bus_name'], 'Assigned bus'),
      routeName: _string(preview['route_name'], 'N/A'),
      tripLabel: tripId == null ? direction : 'Trip #$tripId - $direction',
      boardingStatus: _string(
        preview['boarding_status'],
        'Pending confirmation',
      ),
    );
  }
}

class NonQrBoardingResult {
  const NonQrBoardingResult({
    required this.studentName,
    required this.studentIdNumber,
    required this.busName,
    required this.tripLabel,
    required this.boardingStatus,
    required this.boardedAt,
  });

  final String studentName;
  final String studentIdNumber;
  final String busName;
  final String tripLabel;
  final String boardingStatus;
  final String boardedAt;

  factory NonQrBoardingResult.fromJson(Map<String, dynamic> json) {
    final data = _asMap(json['data']);
    final log = _asMap(data['boarding_log']);
    final tripId = _nullableInt(log['trip_id']);

    return NonQrBoardingResult(
      studentName: _string(log['student_name'], 'Student'),
      studentIdNumber: _string(log['student_id_number']),
      busName: _string(log['bus_name'], 'Assigned bus'),
      tripLabel: tripId == null ? 'Current trip' : 'Trip #$tripId',
      boardingStatus: _label(_string(log['boarding_status'], 'boarded')),
      boardedAt: _dateLabel(log['boarded_at']),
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
    final hasActiveTrip = data.activeTrip != null;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F5A37), Color(0xFF146B40)],
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(
            color: Color(0x24145A36),
            blurRadius: 14,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          const CircleAvatar(
            radius: 25,
            backgroundColor: Color(0x33FFFFFF),
            child: Icon(Icons.badge_outlined, color: Colors.white),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Good day,',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.78),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  data.driver?.fullName ?? 'Driver',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 7),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    child: Text(
                      hasActiveTrip ? 'Active Trip' : 'No Active Trip',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  data.assignedBus == null
                      ? 'No assigned Bus yet'
                      : '${data.assignedBus!.busName} - ${data.assignedBus!.routeName}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFFD8F5E2),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DriverStatusCard extends StatelessWidget {
  const _DriverStatusCard({
    required this.data,
    required this.liveOperationalStatus,
  });

  final DriverDashboardData data;
  final String? liveOperationalStatus;

  @override
  Widget build(BuildContext context) {
    final trip = data.activeTrip;
    final isActive = trip != null;
    final canOperate = data.dashboard.canOperate;
    final status = _driverOperationalStatus(
      trip: trip,
      canOperate: canOperate,
      liveOperationalStatus: liveOperationalStatus,
    );
    final color = _driverOperationalStatusColor(status);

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
                    status,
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

String _driverOperationalStatus({
  required DriverTripSummary? trip,
  required bool canOperate,
  required String? liveOperationalStatus,
}) {
  if (trip == null) {
    return canOperate ? 'Available' : 'Bus Unavailable';
  }

  if (trip.tripDirectionValue == 'return') {
    return trip.departedForBarangayRoute ? 'Departed' : 'Arrived';
  }

  return switch (liveOperationalStatus?.trim().toLowerCase()) {
    'arrived' => 'Arrived',
    'departed' => 'Departed',
    _ => 'On the Way',
  };
}

Color _driverOperationalStatusColor(String status) {
  return switch (status.toLowerCase()) {
    'available' => Colors.green,
    'on the way' => Colors.blue,
    'arrived' => Colors.amber.shade800,
    'departed' => Colors.deepPurple,
    'ended' => Colors.grey.shade800,
    _ => Colors.orange,
  };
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
    required this.isDepartingForBarangayRoute,
    required this.departedReturnTripIds,
    required this.isDepartingForSchool,
    required this.departedSchoolTripIds,
    required this.onStartTrip,
    required this.onEndTrip,
    required this.onDepartForBarangayRoute,
    required this.onDepartForSchool,
    required this.onCorrectDirection,
  });

  final DriverDashboardData data;
  final bool isBusy;
  final bool isDepartingForBarangayRoute;
  final Set<int> departedReturnTripIds;
  final bool isDepartingForSchool;
  final Set<int> departedSchoolTripIds;
  final VoidCallback onStartTrip;
  final VoidCallback onEndTrip;
  final VoidCallback onDepartForBarangayRoute;
  final VoidCallback onDepartForSchool;
  final ValueChanged<String> onCorrectDirection;

  @override
  Widget build(BuildContext context) {
    final activeTrip = data.activeTrip;
    final canOperate = data.dashboard.canOperate;
    final activeTripId = activeTrip?.id;
    final hasDepartedForBarangayRoute =
        activeTrip?.departedForBarangayRoute == true ||
        (activeTripId != null && departedReturnTripIds.contains(activeTripId));
    final hasDepartedForSchool =
        activeTrip?.departedForSchool == true ||
        (activeTripId != null && departedSchoolTripIds.contains(activeTripId));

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
          if (data.directionCorrection.allowed) ...[
            const SizedBox(height: 8),
            _DirectionCorrectionControl(
              currentDirection: activeTrip.tripDirectionValue,
              isBusy: isBusy,
              onCorrectDirection: onCorrectDirection,
            ),
          ] else if (data.directionCorrection.message.isNotEmpty) ...[
            const SizedBox(height: 8),
            _WarningNotice(message: data.directionCorrection.message),
          ],
          if (activeTrip.tripDirectionValue == 'return') ...[
            const SizedBox(height: 8),
            if (hasDepartedForBarangayRoute)
              const _SuccessNotice(
                message:
                    'Departed for barangay route has already been recorded for this return trip.',
              )
            else ...[
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: isBusy || isDepartingForBarangayRoute
                      ? null
                      : onDepartForBarangayRoute,
                  icon: isDepartingForBarangayRoute
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.route_outlined),
                  label: Text(
                    isDepartingForBarangayRoute
                        ? 'Recording...'
                        : 'Depart for Barangay Route',
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Use this when the bus actually leaves school for the barangay route.',
                style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
              ),
            ],
          ],
          if (activeTrip.tripDirectionValue == 'outbound') ...[
            const SizedBox(height: 8),
            if (hasDepartedForSchool)
              const _SuccessNotice(
                message:
                    'Departure for school has already been recorded for this morning trip.',
              )
            else ...[
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: isBusy || isDepartingForSchool
                      ? null
                      : onDepartForSchool,
                  icon: isDepartingForSchool
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.school_outlined),
                  label: Text(
                    isDepartingForSchool ? 'Recording...' : 'Depart for School',
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Use this after pickup stops, when the bus actually leaves for school.',
                style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
              ),
            ],
          ],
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

class _DirectionCorrectionControl extends StatefulWidget {
  const _DirectionCorrectionControl({
    required this.currentDirection,
    required this.isBusy,
    required this.onCorrectDirection,
  });

  final String currentDirection;
  final bool isBusy;
  final ValueChanged<String> onCorrectDirection;

  @override
  State<_DirectionCorrectionControl> createState() =>
      _DirectionCorrectionControlState();
}

class _DirectionCorrectionControlState
    extends State<_DirectionCorrectionControl> {
  late String _direction;

  @override
  void initState() {
    super.initState();
    _direction = widget.currentDirection == 'outbound' ? 'return' : 'outbound';
  }

  @override
  void didUpdateWidget(_DirectionCorrectionControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentDirection != widget.currentDirection) {
      _direction = widget.currentDirection == 'outbound'
          ? 'return'
          : 'outbound';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: Colors.orange.shade50,
        border: Border.all(color: Colors.orange.shade100),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Correct Direction',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _direction,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Trip Direction'),
            items: const [
              DropdownMenuItem(value: 'outbound', child: Text('Outbound')),
              DropdownMenuItem(value: 'return', child: Text('Return')),
            ],
            selectedItemBuilder: (context) {
              return const [
                Text('Outbound', overflow: TextOverflow.ellipsis, maxLines: 1),
                Text('Return', overflow: TextOverflow.ellipsis, maxLines: 1),
              ];
            },
            onChanged: widget.isBusy
                ? null
                : (value) {
                    if (value != null) {
                      setState(() => _direction = value);
                    }
                  },
          ),
          const SizedBox(height: 6),
          Text(
            _direction == 'outbound'
                ? 'The bus is on the way to school.'
                : 'Boarding at school. Use Depart for Barangay Route when the bus leaves school.',
            style: TextStyle(color: Colors.grey.shade700),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: widget.isBusy
                  ? null
                  : () => widget.onCorrectDirection(_direction),
              icon: const Icon(Icons.swap_calls_outlined),
              label: const Text('Correct Direction'),
            ),
          ),
        ],
      ),
    );
  }
}

class _WarningNotice extends StatelessWidget {
  const _WarningNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.orange.shade100),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.warning_amber_outlined,
            size: 20,
            color: Colors.orange.shade800,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(message)),
        ],
      ),
    );
  }
}

class _SuccessNotice extends StatelessWidget {
  const _SuccessNotice({required this.message});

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
          Icon(
            Icons.check_circle_outline,
            size: 20,
            color: Colors.green.shade800,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(message)),
        ],
      ),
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
    required this.activeTripId,
    required this.activeTripDirectionValue,
    required this.driverPosition,
    required this.pickupPoints,
    required this.activeWaitingStates,
    required this.assignedBus,
    required this.arrivedPickupPointId,
    required this.pickupInfoWindowRequestId,
    required this.isUpdating,
    required this.onEnable,
  });

  final bool hasActiveTrip;
  final DriverLocationState state;
  final String message;
  final DateTime? lastUpdatedAt;
  final double? speedKmh;
  final int? activeTripId;
  final String? activeTripDirectionValue;
  final Position? driverPosition;
  final List<DriverPickupPointSummary> pickupPoints;
  final List<DriverWaitingState> activeWaitingStates;
  final DriverBusSummary? assignedBus;
  final int? arrivedPickupPointId;
  final int pickupInfoWindowRequestId;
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
                        const SizedBox(height: 4),
                        Text(
                          'Keep the ongoing “Trip tracking active” notification visible. Battery Saver, revoked GPS permission, or Force Stop can interrupt tracking.',
                          style: TextStyle(
                            color: Colors.grey.shade700,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (hasActiveTrip) ...[
              const SizedBox(height: 12),
              _DriverLiveMapPreview(
                activeTripId: activeTripId,
                activeTripDirectionValue: activeTripDirectionValue,
                driverPosition: driverPosition,
                pickupPoints: pickupPoints,
                activeWaitingStates: activeWaitingStates,
                assignedBus: assignedBus,
                arrivedPickupPointId: arrivedPickupPointId,
                pickupInfoWindowRequestId: pickupInfoWindowRequestId,
                speedKmh: speedKmh,
              ),
            ],
            if (isUpdating) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (lastUpdatedAt != null) ...[
              const SizedBox(height: 12),
              _InfoRow(
                label: 'Last successful server update',
                value: _timeLabel(lastUpdatedAt!),
              ),
            ],
            if (driverPosition != null) ...[
              const SizedBox(height: 4),
              _InfoRow(
                label: 'GPS accuracy',
                value: '${driverPosition!.accuracy.toStringAsFixed(2)} m',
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

class _DriverLiveMapPreview extends StatefulWidget {
  const _DriverLiveMapPreview({
    required this.activeTripId,
    required this.activeTripDirectionValue,
    required this.driverPosition,
    required this.pickupPoints,
    required this.activeWaitingStates,
    required this.assignedBus,
    required this.arrivedPickupPointId,
    required this.pickupInfoWindowRequestId,
    required this.speedKmh,
  });

  final int? activeTripId;
  final String? activeTripDirectionValue;
  final Position? driverPosition;
  final List<DriverPickupPointSummary> pickupPoints;
  final List<DriverWaitingState> activeWaitingStates;
  final DriverBusSummary? assignedBus;
  final int? arrivedPickupPointId;
  final int pickupInfoWindowRequestId;
  final double? speedKmh;

  @override
  State<_DriverLiveMapPreview> createState() => _DriverLiveMapPreviewState();
}

class _DriverLiveMapPreviewState extends State<_DriverLiveMapPreview>
    with SingleTickerProviderStateMixin {
  static const _busMarkerAnimationDuration = Duration(milliseconds: 4500);
  static const _tinyMovementMeters = 8.0;
  static const _maximumAnimatedMovementMeters = 350.0;
  static const _routeSnapMaxMeters = 180.0;
  static const _routeFollowMinMeters = 20.0;
  static const _routeFollowMaxMeters = 300.0;
  static const _routeIndexSlack = 1;

  BitmapDescriptor? _busMarkerIcon;
  BitmapDescriptor? _routeStartMarkerIcon;
  BitmapDescriptor? _routeEndMarkerIcon;
  GoogleMapController? _mapController;
  LatLng? _lastDriverLatLng;
  late final AnimationController _busMarkerAnimationController;
  LatLng? _animationStartPosition;
  LatLng? _animationTargetPosition;
  List<LatLng>? _animationPathPositions;
  List<double> _animationPathCumulativeDistances = const <double>[];
  double _animationPathTotalDistance = 0;
  String? _lastCameraFitSignature;
  DriverPickupPointSummary? _selectedPickupPoint;

  @override
  void initState() {
    super.initState();
    _lastDriverLatLng = _latLngFromPosition(widget.driverPosition);
    _busMarkerAnimationController = AnimationController(
      vsync: this,
      duration: _busMarkerAnimationDuration,
    )..addListener(_updateDisplayedDriverPosition);
    unawaited(_loadBusMarkerIcon());
  }

  @override
  void didUpdateWidget(_DriverLiveMapPreview oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.pickupInfoWindowRequestId !=
            widget.pickupInfoWindowRequestId ||
        oldWidget.arrivedPickupPointId != widget.arrivedPickupPointId) {
      unawaited(_showArrivedPickupOverlay());
    }

    final nextDriverLatLng = _latLngFromPosition(widget.driverPosition);
    if (nextDriverLatLng != null) {
      _animateDriverPosition(nextDriverLatLng);
    }

    if (_mapController != null && _cameraFitSignature() != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }

        unawaited(_fitMapIfNeeded());
      });
    }
  }

  void _animateDriverPosition(LatLng target) {
    final current = _lastDriverLatLng;
    if (current == null) {
      _lastDriverLatLng = target;
      return;
    }

    final distanceMeters = Geolocator.distanceBetween(
      current.latitude,
      current.longitude,
      target.latitude,
      target.longitude,
    );
    if (distanceMeters <= _tinyMovementMeters) {
      return;
    }

    if (distanceMeters >= _maximumAnimatedMovementMeters) {
      _busMarkerAnimationController.stop();
      _lastDriverLatLng = target;
      return;
    }

    final routeFollowPositions = _buildRoadFollowPositions(
      current,
      target,
      widget.activeTripDirectionValue ?? 'outbound',
      distanceMeters,
    );

    _animationStartPosition = current;
    _animationTargetPosition = target;
    _setAnimationPath(routeFollowPositions);
    _busMarkerAnimationController.forward(from: 0);
  }

  void _updateDisplayedDriverPosition() {
    final start = _animationStartPosition;
    final target = _animationTargetPosition;
    if (!mounted || start == null || target == null) {
      return;
    }

    final progress = _busMarkerAnimationController.value;
    final pathPosition = _positionAlongAnimationPath(progress);
    setState(() {
      _lastDriverLatLng =
          pathPosition ??
          LatLng(
            start.latitude + ((target.latitude - start.latitude) * progress),
            start.longitude + ((target.longitude - start.longitude) * progress),
          );
    });
  }

  void _setAnimationPath(List<LatLng>? positions) {
    final normalized = _normalizePathPositions(positions ?? const <LatLng>[]);
    if (normalized.length < 2) {
      _animationPathPositions = null;
      _animationPathCumulativeDistances = const <double>[];
      _animationPathTotalDistance = 0;
      return;
    }

    final cumulativeDistances = <double>[0];
    var totalDistance = 0.0;
    for (var index = 1; index < normalized.length; index += 1) {
      totalDistance += _distanceMeters(
        normalized[index - 1],
        normalized[index],
      );
      cumulativeDistances.add(totalDistance);
    }

    if (totalDistance <= 0) {
      _animationPathPositions = null;
      _animationPathCumulativeDistances = const <double>[];
      _animationPathTotalDistance = 0;
      return;
    }

    _animationPathPositions = normalized;
    _animationPathCumulativeDistances = cumulativeDistances;
    _animationPathTotalDistance = totalDistance;
  }

  LatLng? _positionAlongAnimationPath(double progress) {
    final positions = _animationPathPositions;
    if (positions == null ||
        positions.length < 2 ||
        _animationPathCumulativeDistances.length != positions.length ||
        _animationPathTotalDistance <= 0) {
      return null;
    }

    final boundedProgress = progress.clamp(0.0, 1.0).toDouble();
    final targetDistance = _animationPathTotalDistance * boundedProgress;
    var segmentIndex = 0;
    while (segmentIndex < positions.length - 2 &&
        _animationPathCumulativeDistances[segmentIndex + 1] < targetDistance) {
      segmentIndex += 1;
    }

    final segmentStart = positions[segmentIndex];
    final segmentEnd = positions[segmentIndex + 1];
    final segmentStartDistance =
        _animationPathCumulativeDistances[segmentIndex];
    final segmentEndDistance =
        _animationPathCumulativeDistances[segmentIndex + 1];
    final segmentDistance = segmentEndDistance - segmentStartDistance;
    final segmentProgress = segmentDistance <= 0
        ? 1.0
        : ((targetDistance - segmentStartDistance) / segmentDistance)
              .clamp(0.0, 1.0)
              .toDouble();

    return LatLng(
      segmentStart.latitude +
          ((segmentEnd.latitude - segmentStart.latitude) * segmentProgress),
      segmentStart.longitude +
          ((segmentEnd.longitude - segmentStart.longitude) * segmentProgress),
    );
  }

  List<LatLng>? _buildRoadFollowPositions(
    LatLng fromPosition,
    LatLng toPosition,
    String tripDirection,
    double movementDistanceMeters,
  ) {
    if (movementDistanceMeters < _routeFollowMinMeters ||
        movementDistanceMeters > _routeFollowMaxMeters) {
      return null;
    }

    final routePoints = _routePolylinePoints();
    if (routePoints.length < 2) {
      return null;
    }

    final fromRoutePoint = _nearestMarkerRoutePoint(fromPosition, routePoints);
    final toRoutePoint = _nearestMarkerRoutePoint(toPosition, routePoints);
    if (fromRoutePoint == null ||
        toRoutePoint == null ||
        fromRoutePoint.distanceMeters > _routeSnapMaxMeters ||
        toRoutePoint.distanceMeters > _routeSnapMaxMeters) {
      return null;
    }

    final normalizedDirection = tripDirection == 'return'
        ? 'return'
        : 'outbound';
    final indexDelta = toRoutePoint.index - fromRoutePoint.index;
    if (indexDelta.abs() <= _routeIndexSlack) {
      return null;
    }

    if (normalizedDirection == 'return' && indexDelta > _routeIndexSlack) {
      return null;
    }

    if (normalizedDirection == 'outbound' && indexDelta < -_routeIndexSlack) {
      return null;
    }

    final positions = <LatLng>[fromPosition];
    if (normalizedDirection == 'return') {
      for (
        var index = fromRoutePoint.index;
        index >= toRoutePoint.index;
        index -= 1
      ) {
        positions.add(routePoints[index]);
      }
    } else {
      for (
        var index = fromRoutePoint.index;
        index <= toRoutePoint.index;
        index += 1
      ) {
        positions.add(routePoints[index]);
      }
    }
    positions.add(toPosition);

    return positions;
  }

  _DriverMarkerRoutePoint? _nearestMarkerRoutePoint(
    LatLng position,
    List<LatLng> routePoints,
  ) {
    if (routePoints.isEmpty) {
      return null;
    }

    _DriverMarkerRoutePoint? nearest;
    for (var index = 0; index < routePoints.length; index += 1) {
      final distanceMeters = _distanceMeters(position, routePoints[index]);
      if (nearest == null || distanceMeters < nearest.distanceMeters) {
        nearest = _DriverMarkerRoutePoint(index, distanceMeters);
      }
    }

    return nearest;
  }

  List<LatLng> _normalizePathPositions(List<LatLng> positions) {
    final normalized = <LatLng>[];
    for (final position in positions) {
      final previous = normalized.isEmpty ? null : normalized.last;
      if (previous != null && _distanceMeters(previous, position) <= 0.5) {
        continue;
      }
      normalized.add(position);
    }

    return normalized;
  }

  @override
  void dispose() {
    _busMarkerAnimationController.dispose();
    _mapController?.dispose();
    super.dispose();
  }

  Future<void> _loadBusMarkerIcon() async {
    final icon = await _createBusMarkerIcon();
    final startIcon = await _createRouteCircleMarkerIcon(
      label: 'S',
      color: const Color(0xFF0D6EFD),
    );
    final endIcon = await _createRouteCircleMarkerIcon(
      label: 'E',
      color: const Color(0xFFDC3545),
    );
    if (!mounted) {
      return;
    }

    setState(() {
      _busMarkerIcon = icon;
      _routeStartMarkerIcon = startIcon;
      _routeEndMarkerIcon = endIcon;
    });
  }

  Future<void> _showArrivedPickupOverlay() async {
    final pickupPoint = _pickupPointById(widget.arrivedPickupPointId);
    if (pickupPoint == null) {
      return;
    }

    _showPickupInfoOverlay(pickupPoint);
  }

  DriverPickupPointSummary? _pickupPointById(int? pickupPointId) {
    if (pickupPointId == null) {
      return null;
    }

    for (final pickupPoint in widget.pickupPoints) {
      if (pickupPoint.id == pickupPointId && pickupPoint.latLng != null) {
        return pickupPoint;
      }
    }

    return null;
  }

  void _showPickupInfoOverlay(DriverPickupPointSummary pickupPoint) {
    if (_selectedPickupPoint?.id == pickupPoint.id) {
      return;
    }

    setState(() {
      _selectedPickupPoint = pickupPoint;
    });
  }

  void _closePickupInfoOverlay() {
    setState(() {
      _selectedPickupPoint = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final latestDriverLatLng = _latLngFromPosition(widget.driverPosition);
    final driverLatLng = _lastDriverLatLng ?? latestDriverLatLng;
    final pickupMarkers = widget.pickupPoints
        .where((pickupPoint) => pickupPoint.latLng != null)
        .toList(growable: false);
    final routeStart = widget.assignedBus?.routeStartLatLng;
    final routeEnd = widget.assignedBus?.routeEndLatLng;
    final hasRouteLine = routeStart != null && routeEnd != null;
    final savedRoutePolylinePoints = _decodeEncodedPolyline(
      widget.assignedBus?.routePolyline ?? '',
    );
    final routePolylinePoints = savedRoutePolylinePoints.length >= 2
        ? savedRoutePolylinePoints
        : hasRouteLine
        ? <LatLng>[routeStart, routeEnd]
        : const <LatLng>[];

    if (driverLatLng == null) {
      return const _DriverMapFallbackPanel(
        icon: Icons.location_searching_outlined,
        title: 'Waiting for current GPS',
        message:
            'Enable live tracking to show your bus position with pickup points.',
      );
    }

    if (!_canRenderDriverGoogleMap) {
      return _DriverMapFallbackPanel(
        icon: Icons.map_outlined,
        title: 'Driver map preview',
        message:
            'Map preview is available on Android after setup. Current GPS: '
            '${driverLatLng.latitude.toStringAsFixed(6)}, '
            '${driverLatLng.longitude.toStringAsFixed(6)}.',
      );
    }

    final markers = <Marker>{
      Marker(
        markerId: const MarkerId('driver_current_position'),
        position: driverLatLng,
        zIndexInt: 30,
        icon:
            _busMarkerIcon ??
            BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
        infoWindow: InfoWindow(
          title: widget.assignedBus?.busName ?? 'Current bus location',
          snippet: 'Driver current location',
        ),
      ),
      if (routeStart != null)
        Marker(
          markerId: const MarkerId('route_start'),
          position: routeStart,
          zIndexInt: 10,
          anchor: const Offset(0.5, 0.5),
          icon:
              _routeStartMarkerIcon ??
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueBlue),
          infoWindow: const InfoWindow(title: 'Route Start'),
        ),
      if (routeEnd != null)
        Marker(
          markerId: const MarkerId('route_end'),
          position: routeEnd,
          zIndexInt: 10,
          anchor: const Offset(0.5, 0.5),
          icon:
              _routeEndMarkerIcon ??
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
          infoWindow: const InfoWindow(title: 'Route End'),
        ),
      for (final pickupPoint in pickupMarkers)
        Marker(
          markerId: MarkerId('pickup_${pickupPoint.id}'),
          position: pickupPoint.latLng!,
          zIndexInt: 20,
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
          onTap: () {
            _showPickupInfoOverlay(pickupPoint);
          },
        ),
    };

    final polylines = <Polyline>{
      if (routePolylinePoints.length >= 2)
        Polyline(
          polylineId: const PolylineId('route_guide'),
          points: routePolylinePoints,
          color: const Color(0xFF0D6EFD),
          width: 6,
          geodesic: true,
        ),
    };

    final circles = <Circle>{
      for (final pickupPoint in pickupMarkers)
        if (pickupPoint.radiusMeters != null && pickupPoint.radiusMeters! > 0)
          Circle(
            circleId: CircleId('pickup_radius_${pickupPoint.id}'),
            center: pickupPoint.latLng!,
            radius: pickupPoint.radiusMeters!,
            strokeWidth: 2,
            strokeColor: Colors.green.withValues(alpha: 0.55),
            fillColor: Colors.green.withValues(alpha: 0.12),
          ),
    };

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Column(
        children: [
          SizedBox(
            height: 310,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GoogleMap(
                  initialCameraPosition: CameraPosition(
                    target: driverLatLng,
                    zoom: 15,
                  ),
                  onMapCreated: (controller) {
                    _mapController = controller;
                    unawaited(_fitMapIfNeeded(force: true));
                    unawaited(_showArrivedPickupOverlay());
                  },
                  markers: markers,
                  circles: circles,
                  polylines: polylines,
                  gestureRecognizers: {
                    Factory<OneSequenceGestureRecognizer>(
                      () => EagerGestureRecognizer(),
                    ),
                  },
                  myLocationButtonEnabled: false,
                  myLocationEnabled: false,
                  mapToolbarEnabled: false,
                  zoomControlsEnabled: false,
                  zoomGesturesEnabled: true,
                  scrollGesturesEnabled: true,
                  rotateGesturesEnabled: true,
                  tiltGesturesEnabled: true,
                  compassEnabled: false,
                ),
                if (_selectedPickupPoint != null)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 28,
                    child: _DriverPickupInfoOverlay(
                      pickupPoint: _selectedPickupPoint!,
                      onClose: _closePickupInfoOverlay,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _DriverRouteSummaryStrip(summary: _buildRouteSummary()),
        ],
      ),
    );
  }

  _DriverRouteSummaryData _buildRouteSummary() {
    final driverLatLng =
        _latLngFromPosition(widget.driverPosition) ?? _lastDriverLatLng;
    final routePoints = _routePolylinePoints();
    final tripStatusLabel = widget.activeTripId != null
        ? 'Active Trip'
        : 'Not Started';
    final speedLabel = widget.speedKmh == null
        ? '—'
        : '${widget.speedKmh!.toStringAsFixed(2)} km/h';
    final fallbackNextStopLabel = _nextStopFallbackLabel();

    if (driverLatLng == null || routePoints.length < 2) {
      return _DriverRouteSummaryData(
        tripStatusLabel: tripStatusLabel,
        currentSpeedLabel: speedLabel,
        nextStopLabel: fallbackNextStopLabel,
        etaLabel: '—',
      );
    }

    final routeSnap = _nearestSegment(driverLatLng, routePoints);
    if (routeSnap.distanceMeters > 200) {
      return _DriverRouteSummaryData(
        tripStatusLabel: tripStatusLabel,
        currentSpeedLabel: speedLabel,
        nextStopLabel: fallbackNextStopLabel,
        etaLabel: 'Bus off route',
      );
    }

    final nextStop = _nextStopForPosition(
      routePoints: routePoints,
      currentIndex: routeSnap.segmentIndex,
      directionValue: widget.activeTripDirectionValue,
      pickupPoints: widget.pickupPoints,
    );

    if (nextStop == null) {
      return _DriverRouteSummaryData(
        tripStatusLabel: tripStatusLabel,
        currentSpeedLabel: speedLabel,
        nextStopLabel: fallbackNextStopLabel,
        etaLabel: '—',
      );
    }

    final distanceMeters = _remainingDistanceMeters(
      driverLatLng,
      routeSnap.segmentIndex,
      nextStop.targetIndex,
      routePoints,
    );
    final timing = _timingForDistance(
      distanceMeters: distanceMeters,
      speedKmh: widget.speedKmh,
      pickupPoints: widget.pickupPoints,
    );

    return _DriverRouteSummaryData(
      tripStatusLabel: tripStatusLabel,
      currentSpeedLabel: speedLabel,
      nextStopLabel: nextStop.name,
      etaLabel: _etaText(timing.seconds, timing.isEstimated),
    );
  }

  List<LatLng> _routePolylinePoints() {
    final routeStart = widget.assignedBus?.routeStartLatLng;
    final routeEnd = widget.assignedBus?.routeEndLatLng;
    final savedRoutePolylinePoints = _decodeEncodedPolyline(
      widget.assignedBus?.routePolyline ?? '',
    );

    if (savedRoutePolylinePoints.length >= 2) {
      return savedRoutePolylinePoints;
    }

    if (routeStart != null && routeEnd != null) {
      return <LatLng>[routeStart, routeEnd];
    }

    return const <LatLng>[];
  }

  String _nextStopFallbackLabel() {
    final activeWaitingPickupName = widget.activeWaitingStates.isNotEmpty
        ? widget.activeWaitingStates.first.pickupPointName
        : '';
    if (activeWaitingPickupName.isNotEmpty) {
      return activeWaitingPickupName;
    }

    final pickupPoints = widget.pickupPoints
        .where((pickupPoint) => pickupPoint.latLng != null)
        .toList(growable: false);
    if (pickupPoints.isEmpty) {
      return '—';
    }

    final outbound = widget.activeTripDirectionValue != 'return';
    final fallbackPoint = outbound ? pickupPoints.first : pickupPoints.last;
    return fallbackPoint.name;
  }

  Future<void> _fitMapIfNeeded({bool force = false}) async {
    final controller = _mapController;
    final signature = _cameraFitSignature();
    final visiblePoints = _visibleMapPoints();

    if (controller == null ||
        signature == null ||
        visiblePoints.length < 2 ||
        (!force && signature == _lastCameraFitSignature)) {
      return;
    }

    _lastCameraFitSignature = signature;
    await _fitVisibleMapPoints(controller, visiblePoints);
  }

  List<LatLng> _visibleMapPoints() {
    final driverLatLng =
        _latLngFromPosition(widget.driverPosition) ?? _lastDriverLatLng;
    final routeStart = widget.assignedBus?.routeStartLatLng;
    final routeEnd = widget.assignedBus?.routeEndLatLng;
    final savedRoutePolylinePoints = _decodeEncodedPolyline(
      widget.assignedBus?.routePolyline ?? '',
    );
    final routePolylinePoints = savedRoutePolylinePoints.length >= 2
        ? savedRoutePolylinePoints
        : routeStart != null && routeEnd != null
        ? <LatLng>[routeStart, routeEnd]
        : const <LatLng>[];

    return <LatLng>[
      ?driverLatLng,
      ?routeStart,
      ?routeEnd,
      for (final pickupPoint in widget.pickupPoints)
        if (pickupPoint.latLng != null) pickupPoint.latLng!,
      ...routePolylinePoints,
    ];
  }

  String? _cameraFitSignature() {
    final driverLatLng =
        _latLngFromPosition(widget.driverPosition) ?? _lastDriverLatLng;
    if (driverLatLng == null) {
      return null;
    }

    final routeStart = widget.assignedBus?.routeStartLatLng;
    final routeEnd = widget.assignedBus?.routeEndLatLng;
    final pickupSignature = widget.pickupPoints
        .where((pickupPoint) => pickupPoint.latLng != null)
        .map(
          (pickupPoint) =>
              '${pickupPoint.id}:'
              '${pickupPoint.latitude?.toStringAsFixed(6)}:'
              '${pickupPoint.longitude?.toStringAsFixed(6)}:'
              '${pickupPoint.radiusMeters?.toStringAsFixed(0)}',
        )
        .join('|');

    return <String>[
      'trip:${widget.activeTripId ?? 'none'}',
      'bus:${widget.assignedBus?.id ?? 'none'}',
      'start:${_latLngSignature(routeStart)}',
      'end:${_latLngSignature(routeEnd)}',
      'route:${widget.assignedBus?.routePolyline.hashCode ?? 0}',
      'pickups:$pickupSignature',
    ].join(';');
  }
}

class _DriverRouteSummaryData {
  const _DriverRouteSummaryData({
    required this.tripStatusLabel,
    required this.currentSpeedLabel,
    required this.nextStopLabel,
    required this.etaLabel,
  });

  final String tripStatusLabel;
  final String currentSpeedLabel;
  final String nextStopLabel;
  final String etaLabel;
}

LatLng? _latLngFromPosition(Position? position) {
  if (position == null) {
    return null;
  }

  return LatLng(position.latitude, position.longitude);
}

String _latLngSignature(LatLng? latLng) {
  if (latLng == null) {
    return 'none';
  }

  return '${latLng.latitude.toStringAsFixed(6)},'
      '${latLng.longitude.toStringAsFixed(6)}';
}

class _DriverPickupInfoOverlay extends StatelessWidget {
  const _DriverPickupInfoOverlay({
    required this.pickupPoint,
    required this.onClose,
  });

  final DriverPickupPointSummary pickupPoint;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: Colors.transparent,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFE3E8E4)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x26000000),
              blurRadius: 18,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 3),
                    child: Icon(
                      Icons.location_on,
                      color: Color(0xFFDC3545),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      pickupPoint.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 32,
                    height: 32,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: 'Close pickup details',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: onClose,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _DriverPickupInfoRow(text: pickupPoint.radiusDetailLabel),
              _DriverPickupInfoRow(
                text:
                    'Total Active Waiting Count: '
                    '${pickupPoint.totalActiveCount}',
              ),
              _DriverPickupInfoRow(
                text: 'Wait Request Count: ${pickupPoint.waitRequestCount}',
              ),
              _DriverPickupInfoRow(
                text: 'I\'m Here Count: ${pickupPoint.imHereCount}',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DriverPickupInfoRow extends StatelessWidget {
  const _DriverPickupInfoRow({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: const Color(0xFF37443D),
          height: 1.2,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _DriverRouteSummaryStrip extends StatelessWidget {
  const _DriverRouteSummaryStrip({required this.summary});

  final _DriverRouteSummaryData summary;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final itemWidth = constraints.maxWidth < 380
            ? constraints.maxWidth
            : (constraints.maxWidth - 8) / 2;

        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SizedBox(
              width: itemWidth,
              child: _DriverSummaryMetric(
                label: 'Trip Status',
                value: summary.tripStatusLabel,
                icon: Icons.route_outlined,
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _DriverSummaryMetric(
                label: 'Current Speed',
                value: summary.currentSpeedLabel,
                icon: Icons.speed_outlined,
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _DriverSummaryMetric(
                label: 'Next Stop',
                value: summary.nextStopLabel,
                icon: Icons.flag_outlined,
              ),
            ),
            SizedBox(
              width: itemWidth,
              child: _DriverSummaryMetric(
                label: 'ETA',
                value: summary.etaLabel,
                icon: Icons.schedule_outlined,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DriverSummaryMetric extends StatelessWidget {
  const _DriverSummaryMetric({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF7FAF8),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE3E8E4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: const Color(0xFF146236)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: const Color(0xFF64716A),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

_DriverRouteTiming _timingForDistance({
  required double distanceMeters,
  required double? speedKmh,
  required List<DriverPickupPointSummary> pickupPoints,
}) {
  final savedMeters = pickupPoints.fold<double>(
    0,
    (total, point) =>
        total +
        ((point.distanceFromPreviousMeters != null &&
                point.distanceFromPreviousMeters! > 0 &&
                point.durationFromPreviousSeconds != null &&
                point.durationFromPreviousSeconds! > 0)
            ? point.distanceFromPreviousMeters!.toDouble()
            : 0),
  );
  final savedSeconds = pickupPoints.fold<double>(
    0,
    (total, point) =>
        total +
        ((point.distanceFromPreviousMeters != null &&
                point.distanceFromPreviousMeters! > 0 &&
                point.durationFromPreviousSeconds != null &&
                point.durationFromPreviousSeconds! > 0)
            ? point.durationFromPreviousSeconds!.toDouble()
            : 0),
  );

  final isEstimated = speedKmh == null || speedKmh < 5;
  if (savedMeters > 0 && savedSeconds > 0) {
    return _DriverRouteTiming(
      seconds: distanceMeters / (savedMeters / savedSeconds),
      usesSavedRouteTiming: true,
      isEstimated: isEstimated,
    );
  }

  final calculationSpeedKmh = speedKmh != null && speedKmh >= 5
      ? speedKmh
      : 22.0;
  return _DriverRouteTiming(
    seconds: distanceMeters / (calculationSpeedKmh / 3.6),
    usesSavedRouteTiming: false,
    isEstimated: isEstimated,
  );
}

_DriverRouteSnap _nearestSegment(LatLng point, List<LatLng> routePoints) {
  var nearest = const _DriverRouteSnap(
    segmentIndex: 0,
    distanceMeters: double.maxFinite,
  );

  for (var index = 0; index < routePoints.length - 1; index += 1) {
    final distance = _distanceToSegmentMeters(
      point,
      routePoints[index],
      routePoints[index + 1],
    );

    if (distance < nearest.distanceMeters) {
      nearest = _DriverRouteSnap(segmentIndex: index, distanceMeters: distance);
    }
  }

  return nearest;
}

_DriverRouteStopResult? _nextStopForPosition({
  required List<LatLng> routePoints,
  required int currentIndex,
  required String? directionValue,
  required List<DriverPickupPointSummary> pickupPoints,
}) {
  final pickupEntries = pickupPoints
      .where((pickupPoint) => pickupPoint.latLng != null)
      .toList(growable: false);

  if (pickupEntries.isEmpty) {
    return null;
  }

  final stops = pickupEntries
      .map(
        (pickupPoint) => _DriverRouteStopResult(
          name: pickupPoint.name,
          targetIndex: _nearestPointIndex(pickupPoint.latLng!, routePoints),
        ),
      )
      .toList(growable: false);

  final outbound = directionValue != 'return';
  var candidates = stops
      .where((stop) {
        return outbound
            ? stop.targetIndex >= currentIndex
            : stop.targetIndex <= currentIndex;
      })
      .toList(growable: false);

  if (candidates.isEmpty) {
    candidates = stops;
  }

  candidates.sort((first, second) {
    return outbound
        ? first.targetIndex - second.targetIndex
        : second.targetIndex - first.targetIndex;
  });

  return candidates.first;
}

int _nearestPointIndex(LatLng point, List<LatLng> routePoints) {
  var nearestIndex = 0;
  var nearestDistance = double.maxFinite;

  for (var index = 0; index < routePoints.length; index += 1) {
    final distance = _distanceMeters(point, routePoints[index]);
    if (distance < nearestDistance) {
      nearestIndex = index;
      nearestDistance = distance;
    }
  }

  return nearestIndex;
}

double _remainingDistanceMeters(
  LatLng busPosition,
  int snapIndex,
  int targetIndex,
  List<LatLng> routePoints,
) {
  if (snapIndex == targetIndex) {
    return 0;
  }

  var total = 0.0;
  if (snapIndex < targetIndex) {
    total += _distanceMeters(busPosition, routePoints[snapIndex + 1]);
    for (var index = snapIndex + 1; index < targetIndex; index += 1) {
      total += _distanceMeters(routePoints[index], routePoints[index + 1]);
    }
  } else {
    total += _distanceMeters(busPosition, routePoints[snapIndex]);
    for (var index = snapIndex; index > targetIndex; index -= 1) {
      total += _distanceMeters(routePoints[index], routePoints[index - 1]);
    }
  }

  return total;
}

double _distanceToSegmentMeters(LatLng point, LatLng start, LatLng end) {
  final segmentLength = _distanceMeters(start, end);
  if (segmentLength == 0) {
    return _distanceMeters(point, start);
  }

  final projection = _segmentProjectionFraction(
    point,
    start,
    end,
  ).clamp(0.0, 1.0);
  final closest = _interpolate(start, end, projection);
  return _distanceMeters(point, closest);
}

double _segmentProjectionFraction(LatLng point, LatLng start, LatLng end) {
  const metersPerDegreeLat = 111320.0;
  final meanLatitude =
      ((start.latitude + end.latitude + point.latitude) / 3) * math.pi / 180;
  final metersPerDegreeLng = metersPerDegreeLat * math.cos(meanLatitude);
  final sx = start.longitude * metersPerDegreeLng;
  final sy = start.latitude * metersPerDegreeLat;
  final ex = end.longitude * metersPerDegreeLng;
  final ey = end.latitude * metersPerDegreeLat;
  final px = point.longitude * metersPerDegreeLng;
  final py = point.latitude * metersPerDegreeLat;
  final dx = ex - sx;
  final dy = ey - sy;
  final lengthSquared = dx * dx + dy * dy;

  if (lengthSquared == 0) {
    return 0;
  }

  return ((px - sx) * dx + (py - sy) * dy) / lengthSquared;
}

LatLng _interpolate(LatLng start, LatLng end, double fraction) {
  return LatLng(
    start.latitude + (end.latitude - start.latitude) * fraction,
    start.longitude + (end.longitude - start.longitude) * fraction,
  );
}

double _distanceMeters(LatLng first, LatLng second) {
  const earthRadiusMeters = 6371000.0;
  final firstLat = first.latitude * math.pi / 180;
  final secondLat = second.latitude * math.pi / 180;
  final deltaLat = (second.latitude - first.latitude) * math.pi / 180;
  final deltaLng = (second.longitude - first.longitude) * math.pi / 180;
  final haversine =
      math.sin(deltaLat / 2) * math.sin(deltaLat / 2) +
      math.cos(firstLat) *
          math.cos(secondLat) *
          math.sin(deltaLng / 2) *
          math.sin(deltaLng / 2);

  return earthRadiusMeters *
      2 *
      math.atan2(math.sqrt(haversine), math.sqrt(1 - haversine));
}

String _etaText(double seconds, bool isEstimated) {
  final minutes = (seconds / 60).round();
  final suffix = isEstimated ? ' (Estimated)' : '';

  if (minutes < 1) {
    return '< 1 min$suffix';
  }

  return '$minutes ${minutes == 1 ? 'min' : 'mins'}$suffix';
}

class _DriverRouteTiming {
  const _DriverRouteTiming({
    required this.seconds,
    required this.usesSavedRouteTiming,
    required this.isEstimated,
  });

  final double seconds;
  final bool usesSavedRouteTiming;
  final bool isEstimated;
}

class _DriverRouteSnap {
  const _DriverRouteSnap({
    required this.segmentIndex,
    required this.distanceMeters,
  });

  final int segmentIndex;
  final double distanceMeters;
}

class _DriverRouteStopResult {
  const _DriverRouteStopResult({required this.name, required this.targetIndex});

  final String name;
  final int targetIndex;
}

Future<void> _fitVisibleMapPoints(
  GoogleMapController controller,
  List<LatLng> points,
) async {
  if (points.length < 2) {
    return;
  }

  await Future<void>.delayed(const Duration(milliseconds: 350));

  try {
    await controller.animateCamera(
      CameraUpdate.newLatLngBounds(_boundsForLatLngs(points), 48),
    );
  } catch (_) {
    // Some devices need the map to finish layout first; the initial camera still works.
  }
}

LatLngBounds _boundsForLatLngs(List<LatLng> points) {
  var south = points.first.latitude;
  var north = points.first.latitude;
  var west = points.first.longitude;
  var east = points.first.longitude;

  for (final point in points.skip(1)) {
    south = point.latitude < south ? point.latitude : south;
    north = point.latitude > north ? point.latitude : north;
    west = point.longitude < west ? point.longitude : west;
    east = point.longitude > east ? point.longitude : east;
  }

  return LatLngBounds(
    southwest: LatLng(south, west),
    northeast: LatLng(north, east),
  );
}

List<LatLng> _decodeEncodedPolyline(String encoded) {
  if (encoded.trim().isEmpty) {
    return const <LatLng>[];
  }

  final points = <LatLng>[];
  var index = 0;
  var latitude = 0;
  var longitude = 0;

  while (index < encoded.length) {
    final latitudeResult = _decodePolylineValue(encoded, index);
    if (latitudeResult == null) {
      return const <LatLng>[];
    }
    index = latitudeResult.nextIndex;
    latitude += latitudeResult.value;

    final longitudeResult = _decodePolylineValue(encoded, index);
    if (longitudeResult == null) {
      return const <LatLng>[];
    }
    index = longitudeResult.nextIndex;
    longitude += longitudeResult.value;

    points.add(LatLng(latitude / 1E5, longitude / 1E5));
  }

  return points;
}

_PolylineDecodeResult? _decodePolylineValue(String encoded, int startIndex) {
  var index = startIndex;
  var result = 0;
  var shift = 0;

  while (index < encoded.length) {
    final byte = encoded.codeUnitAt(index++) - 63;
    result |= (byte & 0x1F) << shift;
    shift += 5;

    if (byte < 0x20) {
      final value = (result & 1) != 0 ? ~(result >> 1) : result >> 1;
      return _PolylineDecodeResult(value: value, nextIndex: index);
    }
  }

  return null;
}

class _PolylineDecodeResult {
  const _PolylineDecodeResult({required this.value, required this.nextIndex});

  final int value;
  final int nextIndex;
}

class _DriverMarkerRoutePoint {
  const _DriverMarkerRoutePoint(this.index, this.distanceMeters);

  final int index;
  final double distanceMeters;
}

class _DriverMapFallbackPanel extends StatelessWidget {
  const _DriverMapFallbackPanel({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 300),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: const Color(0xFFEAF4EE),
        border: Border.all(color: Colors.green.shade100),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 48, color: const Color(0xFF146236)),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade700),
          ),
        ],
      ),
    );
  }
}

bool get _canRenderDriverGoogleMap {
  return !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
}

Future<BitmapDescriptor> _createBusMarkerIcon() async {
  const markerWidth = 44.0;
  const markerHeight = 42.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final shadowPaint = Paint()
    ..color = const Color(0x3D000000)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
  canvas.drawOval(const Rect.fromLTWH(5, 34, 35, 5), shadowPaint);

  final busPaint = Paint()..color = const Color(0xFFFFB300);
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      const Rect.fromLTWH(3, 8, 35, 25),
      const Radius.circular(5),
    ),
    busPaint,
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      const Rect.fromLTWH(35, 17, 7, 16),
      const Radius.circular(3),
    ),
    busPaint,
  );

  final windowPaint = Paint()..color = const Color(0xFFEAF7FA);
  for (final left in <double>[7, 15, 23]) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(left, 12, 6, 8),
        const Radius.circular(1.5),
      ),
      windowPaint,
    );
  }
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      const Rect.fromLTWH(31, 12, 5, 8),
      const Radius.circular(1.5),
    ),
    windowPaint,
  );
  canvas.drawRect(
    const Rect.fromLTWH(4, 23, 37, 2),
    Paint()..color = const Color(0xFF5E4300),
  );
  canvas.drawCircle(
    const Offset(40, 27),
    1.8,
    Paint()..color = const Color(0xFFFFF3B0),
  );

  final wheelPaint = Paint()..color = const Color(0xFF26352C);
  canvas.drawCircle(const Offset(12, 33), 4, wheelPaint);
  canvas.drawCircle(const Offset(34, 33), 4, wheelPaint);
  final hubPaint = Paint()..color = const Color(0xFFB7C2BB);
  canvas.drawCircle(const Offset(12, 33), 1.7, hubPaint);
  canvas.drawCircle(const Offset(34, 33), 1.7, hubPaint);

  final picture = recorder.endRecording();
  final image = await picture.toImage(
    markerWidth.toInt(),
    markerHeight.toInt(),
  );
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);

  if (bytes == null) {
    return BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange);
  }

  final data = Uint8List.view(bytes.buffer);
  return BitmapDescriptor.bytes(data);
}

Future<BitmapDescriptor> _createRouteCircleMarkerIcon({
  required String label,
  required Color color,
}) async {
  const markerSize = 34.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);

  final shadowPaint = Paint()
    ..color = const Color(0x33000000)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
  canvas.drawCircle(const Offset(17, 18), 13, shadowPaint);

  final fillPaint = Paint()..color = color;
  canvas.drawCircle(const Offset(17, 17), 13, fillPaint);

  final borderPaint = Paint()
    ..color = Colors.white
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2;
  canvas.drawCircle(const Offset(17, 17), 13, borderPaint);

  final textPainter = TextPainter(
    text: TextSpan(
      text: label,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 15,
        fontWeight: FontWeight.w800,
      ),
    ),
    textAlign: TextAlign.center,
    textDirection: TextDirection.ltr,
  )..layout();

  textPainter.paint(
    canvas,
    Offset(17 - textPainter.width / 2, 17 - textPainter.height / 2),
  );

  final picture = recorder.endRecording();
  final image = await picture.toImage(markerSize.toInt(), markerSize.toInt());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);

  if (bytes == null) {
    return BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueBlue);
  }

  final data = Uint8List.view(bytes.buffer);
  return BitmapDescriptor.bytes(data);
}

class _QrValidationEntryCard extends StatelessWidget {
  const _QrValidationEntryCard({
    required this.hasActiveTrip,
    required this.hasAssignedBus,
    required this.onOpen,
  });

  final bool hasActiveTrip;
  final bool hasAssignedBus;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final canValidateQr = hasActiveTrip && hasAssignedBus;
    final helperText = canValidateQr
        ? 'Validate a student QR token for boarding.'
        : !hasActiveTrip
        ? 'Start an active trip before validating QR tokens.'
        : 'Assign a bus first before validating QR tokens.';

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
                        helperText,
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
                onPressed: canValidateQr ? onOpen : null,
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

class _NonQrFallbackBoardingCard extends StatelessWidget {
  const _NonQrFallbackBoardingCard({
    required this.hasActiveTrip,
    required this.hasAssignedBus,
    required this.onOpen,
  });

  final bool hasActiveTrip;
  final bool hasAssignedBus;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final canUseFallback = hasActiveTrip && hasAssignedBus;
    final helperText = canUseFallback
        ? 'Use only when the student QR cannot be scanned.'
        : !hasActiveTrip
        ? 'Start an active trip before using non-QR fallback boarding.'
        : 'Assign a bus first before using non-QR fallback boarding.';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.badge_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Non-QR Fallback Boarding',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          Chip(
                            label: const Text('Exception only'),
                            visualDensity: VisualDensity.compact,
                            backgroundColor: Colors.amber.shade100,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        helperText,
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
                onPressed: canUseFallback ? onOpen : null,
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Review Student ID'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NonQrFallbackBoardingDialog extends StatefulWidget {
  const _NonQrFallbackBoardingDialog({
    required this.onPreview,
    required this.onConfirm,
  });

  final Future<NonQrBoardingPreview> Function(String studentIdNumber) onPreview;
  final Future<NonQrBoardingResult> Function(String studentIdNumber) onConfirm;

  @override
  State<_NonQrFallbackBoardingDialog> createState() =>
      _NonQrFallbackBoardingDialogState();
}

class _NonQrFallbackBoardingDialogState
    extends State<_NonQrFallbackBoardingDialog> {
  final TextEditingController _studentIdController = TextEditingController();
  NonQrBoardingPreview? _preview;
  NonQrBoardingResult? _result;
  String? _errorMessage;
  bool _isPreviewing = false;
  bool _isConfirming = false;

  @override
  void dispose() {
    _studentIdController.dispose();
    super.dispose();
  }

  Future<void> _previewStudent() async {
    final studentIdNumber = _studentIdController.text.trim();

    if (!RegExp(r'^20\d{7,8}$').hasMatch(studentIdNumber)) {
      setState(() {
        _errorMessage =
            'Student ID number must start with 20 and contain 9 or 10 digits.';
      });
      return;
    }

    setState(() {
      _isPreviewing = true;
      _errorMessage = null;
      _preview = null;
      _result = null;
    });

    try {
      final preview = await widget.onPreview(studentIdNumber);
      if (!mounted) {
        return;
      }

      setState(() => _preview = preview);
    } on DriverDashboardException catch (exception) {
      if (mounted) {
        setState(() => _errorMessage = exception.message);
      }
    } finally {
      if (mounted) {
        setState(() => _isPreviewing = false);
      }
    }
  }

  Future<void> _confirmBoarding() async {
    final studentIdNumber = _studentIdController.text.trim();

    if (_preview == null || _isConfirming) {
      return;
    }

    setState(() {
      _isConfirming = true;
      _errorMessage = null;
    });

    try {
      final result = await widget.onConfirm(studentIdNumber);
      if (!mounted) {
        return;
      }

      setState(() {
        _result = result;
        _preview = null;
      });
    } on DriverDashboardException catch (exception) {
      if (mounted) {
        setState(() => _errorMessage = exception.message);
      }
    } finally {
      if (mounted) {
        setState(() => _isConfirming = false);
      }
    }
  }

  void _boardNext() {
    setState(() {
      _studentIdController.clear();
      _preview = null;
      _result = null;
      _errorMessage = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final result = _result;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 14),
            result == null
                ? _NonQrReviewCard(
                    studentIdController: _studentIdController,
                    preview: preview,
                    errorMessage: _errorMessage,
                    isPreviewing: _isPreviewing,
                    isConfirming: _isConfirming,
                    onCancel: () => Navigator.of(context).pop(),
                    onPreview: _previewStudent,
                    onConfirm: _confirmBoarding,
                  )
                : _NonQrSuccessCard(
                    result: result,
                    onBoardNext: _boardNext,
                    onClose: () => Navigator.of(context).pop(),
                  ),
          ],
        ),
      ),
    );
  }
}

class _NonQrReviewCard extends StatelessWidget {
  const _NonQrReviewCard({
    required this.studentIdController,
    required this.preview,
    required this.errorMessage,
    required this.isPreviewing,
    required this.isConfirming,
    required this.onCancel,
    required this.onPreview,
    required this.onConfirm,
  });

  final TextEditingController studentIdController;
  final NonQrBoardingPreview? preview;
  final String? errorMessage;
  final bool isPreviewing;
  final bool isConfirming;
  final VoidCallback onCancel;
  final VoidCallback onPreview;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final currentPreview = preview;
    final isBusy = isPreviewing || isConfirming;

    return Card(
      color: Colors.green.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Non-QR Fallback',
              style: TextStyle(
                color: Colors.amber.shade800,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(Icons.badge_outlined, color: Colors.green.shade800),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Confirm student identity',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: studentIdController,
              enabled: currentPreview == null && !isBusy,
              keyboardType: TextInputType.number,
              maxLength: 10,
              decoration: const InputDecoration(
                labelText: 'Student ID Number',
                helperText: 'Use only when the student QR cannot be scanned.',
                border: OutlineInputBorder(),
              ),
            ),
            if (currentPreview != null) ...[
              const SizedBox(height: 8),
              _NonQrReviewDetails(preview: currentPreview),
            ],
            if (errorMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                errorMessage!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 14),
            if (currentPreview != null)
              _NonQrActionButtons(
                primaryLabel: isConfirming
                    ? 'Confirming...'
                    : 'Confirm Boarding',
                primaryIcon: Icons.check_circle_outline,
                isBusy: isConfirming,
                onPrimary: isBusy ? null : onConfirm,
                onCancel: isBusy ? null : onCancel,
              )
            else
              _NonQrActionButtons(
                primaryLabel: isPreviewing ? 'Reviewing...' : 'Review',
                primaryIcon: Icons.fact_check_outlined,
                isBusy: isPreviewing,
                onPrimary: isBusy ? null : onPreview,
                onCancel: isBusy ? null : onCancel,
              ),
          ],
        ),
      ),
    );
  }
}

class _NonQrReviewDetails extends StatelessWidget {
  const _NonQrReviewDetails({required this.preview});

  final NonQrBoardingPreview preview;

  @override
  Widget build(BuildContext context) {
    return _NonQrDetailPanel(
      children: [
        _NonQrInfoRow(label: 'Student', value: preview.studentName),
        _NonQrInfoRow(label: 'Student ID', value: preview.studentIdNumber),
        _NonQrInfoRow(label: 'Status', value: preview.boardingStatus),
        _NonQrInfoRow(label: 'Pickup', value: preview.pickupPointName),
        _NonQrInfoRow(label: 'Bus', value: preview.busName),
        _NonQrInfoRow(label: 'Route', value: preview.routeName),
        _NonQrInfoRow(label: 'Trip', value: preview.tripLabel),
      ],
    );
  }
}

class _NonQrSuccessCard extends StatelessWidget {
  const _NonQrSuccessCard({
    required this.result,
    required this.onBoardNext,
    required this.onClose,
  });

  final NonQrBoardingResult result;
  final VoidCallback onBoardNext;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.green.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.check_circle_outline, color: Colors.green.shade800),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Boarding Confirmed',
                        style: TextStyle(
                          color: Colors.green.shade800,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Non-QR fallback recorded',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _NonQrDetailPanel(
              children: [
                _NonQrInfoRow(label: 'Student', value: result.studentName),
                _NonQrInfoRow(
                  label: 'Student ID',
                  value: result.studentIdNumber,
                ),
                _NonQrInfoRow(label: 'Status', value: result.boardingStatus),
                _NonQrInfoRow(label: 'Bus', value: result.busName),
                _NonQrInfoRow(label: 'Trip', value: result.tripLabel),
                _NonQrInfoRow(label: 'Boarded At', value: result.boardedAt),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onBoardNext,
                icon: const Icon(Icons.badge_outlined),
                label: const Text('Board Next'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: onClose,
                child: const Text('Close'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NonQrActionButtons extends StatelessWidget {
  const _NonQrActionButtons({
    required this.primaryLabel,
    required this.primaryIcon,
    required this.isBusy,
    required this.onPrimary,
    required this.onCancel,
  });

  final String primaryLabel;
  final IconData primaryIcon;
  final bool isBusy;
  final VoidCallback? onPrimary;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final primaryButton = FilledButton.icon(
      onPressed: onPrimary,
      icon: isBusy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(primaryIcon),
      label: Text(primaryLabel),
    );
    final cancelButton = OutlinedButton(
      onPressed: onCancel,
      child: const Text('Cancel'),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 320) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [primaryButton, const SizedBox(height: 10), cancelButton],
          );
        }

        return Row(
          children: [
            Expanded(child: cancelButton),
            const SizedBox(width: 12),
            Expanded(child: primaryButton),
          ],
        );
      },
    );
  }
}

class _NonQrDetailPanel extends StatelessWidget {
  const _NonQrDetailPanel({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

class _NonQrInfoRow extends StatelessWidget {
  const _NonQrInfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final displayValue = value.isEmpty ? 'N/A' : value;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(
              label,
              style: TextStyle(
                color: Colors.grey.shade700,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(displayValue)),
        ],
      ),
    );
  }
}

class _WaitingSnapshotCard extends StatelessWidget {
  const _WaitingSnapshotCard({
    required this.snapshot,
    required this.actionIds,
    required this.onRespond,
    required this.onOpenConversation,
  });

  final DriverWaitingSnapshot snapshot;
  final Set<int> actionIds;
  final void Function(DriverWaitingState waitingState, String response)
  onRespond;
  final void Function(DriverWaitingState waitingState) onOpenConversation;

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
              onOpenConversation: onOpenConversation,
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
    required this.onOpenConversation,
  });

  final DriverWaitingState waitingState;
  final bool isBusy;
  final void Function(DriverWaitingState waitingState, String response)
  onRespond;
  final void Function(DriverWaitingState waitingState) onOpenConversation;

  @override
  Widget build(BuildContext context) {
    final responseLabel = waitingState.actionType == 'im_here'
        ? 'At pickup point'
        : _driverResponseLabel(waitingState.driverResponse);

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
                size: 30,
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
            if (waitingState.actionType == 'wait_request') ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: waitingState.isActive
                      ? () => onOpenConversation(waitingState)
                      : null,
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: Text(
                    waitingState.unreadMessageCount > 0
                        ? 'Messages (${waitingState.unreadMessageCount})'
                        : 'Messages',
                  ),
                ),
              ),
            ],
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
        key: const PageStorageKey<String>('driver-pickup-summary'),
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
        if (constraints.maxWidth < 300) {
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
    return SizedBox(width: double.infinity, height: 44, child: child);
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
  const _ScheduleCard({required this.schedules, this.showAll = false});

  final List<DriverScheduleSummary> schedules;
  final bool showAll;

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
        for (final schedule in showAll ? schedules : schedules.take(4))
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
                    child: Text('Morning Trip'),
                  ),
                  DropdownMenuItem(
                    value: 'return',
                    child: Text('Afternoon Trip'),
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

String _scanSourceLabel(String value) {
  final normalized = value.trim().toLowerCase().replaceAll('_', ' ');
  if (normalized == 'qr reusable' || normalized == 'reusable qr') {
    return 'Reusable QR';
  }
  if (normalized == 'qr') {
    return 'QR';
  }
  return _label(value);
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

double? _doubleOrNull(Object? value) {
  if (value is num) {
    return value.toDouble();
  }

  return double.tryParse(value?.toString() ?? '');
}

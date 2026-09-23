import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/api_config.dart';
import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../widgets/privacy_agreement_action.dart';
import '../notifications/mobile_notifications_screen.dart';
import 'student_feedback_screen.dart';
import 'student_bus_selection_controller.dart';
import 'student_live_tracking_screen.dart';
import 'student_qr_screen.dart';
import 'student_wait_conversation_screen.dart';

class StudentDashboardScreen extends StatefulWidget {
  const StudentDashboardScreen({
    super.key,
    required this.session,
    required this.onLogout,
    this.apiClient = const ApiClient(),
    this.embeddedInNavigationShell = false,
    this.onOpenTracking,
    this.busSelection,
  });

  final AuthSessionData session;
  final VoidCallback onLogout;
  final ApiClient apiClient;
  final bool embeddedInNavigationShell;
  final VoidCallback? onOpenTracking;
  final StudentBusSelectionController? busSelection;

  @override
  State<StudentDashboardScreen> createState() => _StudentDashboardScreenState();
}

class _StudentDashboardScreenState extends State<StudentDashboardScreen>
    with WidgetsBindingObserver {
  StudentDashboardData? _dashboard;
  RouteDetailData? _routeDetail;
  String? _errorMessage;
  String? _routeDetailError;
  String? _waitingActionNotice;
  String? _manualFallbackActionType;
  int? _selectedBusId;
  int? _manualPickupPointId;
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isLoadingRouteDetail = false;
  String? _submittingActionType;
  bool _isClearingWaitingState = false;
  bool _waitingStatusPollInFlight = false;
  int _liveTrackingReconnectRevision = 0;
  Set<String> _dismissedCannotWaitKeys = const {};
  Timer? _waitingStatusTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.busSelection?.addListener(_handleSharedBusSelection);
    _loadDismissedCannotWaitKeys();
    _loadInitialDashboard();
    _waitingStatusTimer = Timer.periodic(
      const Duration(seconds: 8),
      (_) => _pollWaitingStatus(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.busSelection?.removeListener(_handleSharedBusSelection);
    _waitingStatusTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_pollWaitingStatus());
    }
  }

  Future<StudentDashboardData> _loadDashboard() async {
    try {
      final response = await widget.apiClient.get(
        '/student/dashboard',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw StudentDashboardException(response.message);
      }

      return StudentDashboardData.fromJson(response.body);
    } on StudentDashboardException {
      rethrow;
    } catch (_) {
      throw const StudentDashboardException(
        'Unable to reach the server. Please check the API connection.',
      );
    }
  }

  String get _cannotWaitPrefsKey {
    final userId = widget.session.user['id']?.toString() ?? widget.session.name;
    return 'student_dashboard_dismissed_cannot_wait_$userId';
  }

  String get _selectedBusPrefsKey {
    final userId = widget.session.user['id']?.toString() ?? widget.session.name;
    return 'student_dashboard_selected_bus_$userId';
  }

  Future<int?> _loadSavedSelectedBusId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_selectedBusPrefsKey);
  }

  Future<void> _saveSelectedBusId(int busId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_selectedBusPrefsKey, busId);
  }

  Future<void> _clearSavedSelectedBusId() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_selectedBusPrefsKey);
  }

  Future<void> _syncSelectedBusId(int? busId) async {
    try {
      final response = await widget.apiClient.put(
        '/student/selected-bus',
        token: widget.session.token,
        body: {'bus_id': busId},
      );
      if (!response.isOk) {
        throw StudentDashboardException(response.message);
      }
    } catch (_) {
      if (mounted) {
        _showMessage(
          'The Bus changed on this device, but it could not be synced for Parent tracking. Pull to refresh and try again.',
        );
      }
    }
  }

  Future<void> _syncSelectedBusAndRefreshActions(int? busId) async {
    await _syncSelectedBusId(busId);
    if (mounted) {
      await _applyWaitingStatus();
    }
  }

  int? _validSelectedBusId(StudentDashboardData dashboard, int? busId) {
    if (busId == null) {
      return null;
    }

    return dashboard.availableBuses.any((bus) => bus.id == busId)
        ? busId
        : null;
  }

  Future<void> _loadDismissedCannotWaitKeys() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) {
      return;
    }

    setState(() {
      _dismissedCannotWaitKeys =
          prefs.getStringList(_cannotWaitPrefsKey)?.toSet() ?? <String>{};
    });
  }

  Future<void> _dismissCannotWaitNotice(ClosedCannotWaitState state) async {
    final nextKeys = <String>{..._dismissedCannotWaitKeys, state.noticeKey};
    setState(() => _dismissedCannotWaitKeys = nextKeys);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_cannotWaitPrefsKey, nextKeys.toList());
  }

  Future<RouteDetailData?> _loadRouteDetail(int busId) async {
    final response = await widget.apiClient.get(
      '/student/buses/$busId/route-detail',
      token: widget.session.token,
    );

    if (!response.isOk) {
      throw StudentDashboardException(response.message);
    }

    return RouteDetailData.fromJson(response.body);
  }

  Future<WaitingStatusData> _loadWaitingStatus() async {
    final response = await widget.apiClient.get(
      '/student/waiting-state/status',
      token: widget.session.token,
    );

    if (!response.isOk) {
      throw StudentDashboardException(response.message);
    }

    return WaitingStatusData.fromJson(response.body);
  }

  Future<void> _loadRouteDetailForSelectedBus() async {
    final selectedBusId = _selectedBusId;
    if (selectedBusId == null) {
      setState(() {
        _routeDetail = null;
        _routeDetailError = null;
        _isLoadingRouteDetail = false;
      });
      return;
    }

    setState(() {
      _isLoadingRouteDetail = true;
      _routeDetailError = null;
      _routeDetail = null;
      _manualFallbackActionType = null;
      _manualPickupPointId = null;
    });

    try {
      final routeDetail = await _loadRouteDetail(selectedBusId);
      if (!mounted || _selectedBusId != selectedBusId) {
        return;
      }

      setState(() {
        _routeDetail = routeDetail;
        _isLoadingRouteDetail = false;
      });
    } on StudentDashboardException catch (exception) {
      if (!mounted || _selectedBusId != selectedBusId) {
        return;
      }

      setState(() {
        _routeDetailError = exception.message;
        _isLoadingRouteDetail = false;
      });
    } catch (_) {
      if (!mounted || _selectedBusId != selectedBusId) {
        return;
      }

      setState(() {
        _routeDetailError = 'Unable to load pickup points for this bus.';
        _isLoadingRouteDetail = false;
      });
    }
  }

  Future<void> _applyWaitingStatus() async {
    final dashboard = _dashboard;
    if (dashboard == null) {
      return;
    }

    final status = await _loadWaitingStatus();
    if (!mounted) {
      return;
    }

    final currentDashboard = _dashboard;
    if (currentDashboard == null) {
      return;
    }

    setState(() {
      _dashboard = currentDashboard.copyWithWaitingStatus(status);
      _waitingActionNotice = null;
    });
  }

  Future<void> _pollWaitingStatus() async {
    final dashboard = _dashboard;
    if (!mounted ||
        dashboard == null ||
        !dashboard.canUseActions ||
        _waitingStatusPollInFlight) {
      return;
    }

    _waitingStatusPollInFlight = true;

    try {
      final status = await _loadWaitingStatus();
      if (!mounted) {
        return;
      }

      final currentDashboard = _dashboard;
      if (currentDashboard == null) {
        return;
      }

      setState(() {
        _dashboard = currentDashboard.copyWithWaitingStatus(status);
        _waitingActionNotice = null;
      });
    } catch (_) {
      // Match the web dashboard: polling failures stay quiet and retry later.
    } finally {
      _waitingStatusPollInFlight = false;
    }
  }

  Future<Position> _currentPosition() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw const StudentDashboardException(
        'Location services are disabled. Enable location before submitting this action.',
      );
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied) {
      throw const StudentDashboardException(
        'Location permission is required for this action.',
      );
    }

    if (permission == LocationPermission.deniedForever) {
      throw const StudentDashboardException(
        'Location permission is permanently denied. Enable it from app settings before using this action.',
      );
    }

    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 10),
      ),
    );
  }

  Future<void> _submitWaitingAction(String actionType) async {
    final selectedBusId = _selectedBusId;
    if (selectedBusId == null) {
      _showMessage('Select a bus before submitting this action.');
      return;
    }

    setState(() {
      _submittingActionType = actionType;
      if (_manualFallbackActionType != actionType) {
        _manualFallbackActionType = null;
        _manualPickupPointId = null;
      }
    });

    try {
      final position = await _currentPosition();
      final response = await widget.apiClient.post(
        '/student/waiting-state',
        token: widget.session.token,
        body: {
          'bus_id': selectedBusId,
          'action_type': actionType,
          'current_latitude': position.latitude,
          'current_longitude': position.longitude,
          'location_accuracy_meters': position.accuracy,
        },
      );

      if (response.isOk) {
        setState(() {
          _manualFallbackActionType = null;
          _manualPickupPointId = null;
          _waitingActionNotice = null;
        });
        await _applyWaitingStatus();
        _showMessage(_successMessage(response.body, actionType));
        return;
      }

      if (response.body['manual_fallback_available'] == true &&
          response.body['error_code'] == 'pickup_point_detection_failed') {
        await _loadRouteDetailForSelectedBus();
        if (!mounted) {
          return;
        }

        setState(() {
          _manualFallbackActionType = actionType;
          _manualPickupPointId = null;
        });
        _showMessage(response.message);
        return;
      }

      _handleWaitingActionFailure(response.message);
      throw StudentDashboardException(response.message);
    } on StudentDashboardException catch (exception) {
      _showMessage(exception.message);
    } on ApiClientException catch (exception) {
      _showMessage(exception.message);
    } on TimeoutException {
      _showMessage(
        'Location took too long to respond. Please try again near your pickup point.',
      );
    } catch (exception) {
      _showMessage(_friendlyActionError(exception));
    } finally {
      if (mounted) {
        setState(() => _submittingActionType = null);
      }
    }
  }

  Future<void> _submitManualFallback(String actionType) async {
    final selectedBusId = _selectedBusId;
    final pickupPointId = _manualPickupPointId;
    if (selectedBusId == null) {
      _showMessage('Select a bus before submitting this action.');
      return;
    }
    if (pickupPointId == null) {
      _showMessage('Select a pickup point first.');
      return;
    }

    setState(() => _submittingActionType = actionType);

    try {
      final position = await _currentPosition();
      final response = await widget.apiClient.post(
        '/student/waiting-state',
        token: widget.session.token,
        body: {
          'bus_id': selectedBusId,
          'pickup_point_id': pickupPointId,
          'action_type': actionType,
          'current_latitude': position.latitude,
          'current_longitude': position.longitude,
          'location_accuracy_meters': position.accuracy,
        },
      );

      if (!response.isOk) {
        _handleWaitingActionFailure(response.message);
        throw StudentDashboardException(response.message);
      }

      setState(() {
        _manualFallbackActionType = null;
        _manualPickupPointId = null;
        _waitingActionNotice = null;
      });
      await _applyWaitingStatus();
      _showMessage(_successMessage(response.body, actionType));
    } on StudentDashboardException catch (exception) {
      _showMessage(exception.message);
    } on ApiClientException catch (exception) {
      _showMessage(exception.message);
    } on TimeoutException {
      _showMessage(
        'Location took too long to respond. Please try again near your pickup point.',
      );
    } catch (exception) {
      _showMessage(_friendlyActionError(exception));
    } finally {
      if (mounted) {
        setState(() => _submittingActionType = null);
      }
    }
  }

  Future<void> _clearWaitingState() async {
    if (_isClearingWaitingState) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel current request?'),
        content: const Text(
          'The Driver will no longer see this active request. You can send a new request later while the Trip is active.',
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Keep Request'),
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Cancel Request'),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) {
      return;
    }

    setState(() => _isClearingWaitingState = true);

    try {
      final response = await widget.apiClient.post(
        '/student/waiting-state/clear',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw StudentDashboardException(response.message);
      }

      setState(() {
        _manualFallbackActionType = null;
        _manualPickupPointId = null;
        _waitingActionNotice = null;
      });
      await _applyWaitingStatus();
      _showMessage(response.message);
    } on StudentDashboardException catch (exception) {
      _showMessage(exception.message);
    } catch (_) {
      _showMessage('Unable to clear the current request right now.');
    } finally {
      if (mounted) {
        setState(() => _isClearingWaitingState = false);
      }
    }
  }

  void _handleBusChanged(int? busId) {
    if (busId == _selectedBusId) {
      return;
    }

    if (busId == null) {
      unawaited(_clearSavedSelectedBusId());
      unawaited(_syncSelectedBusId(null));
      setState(() {
        _selectedBusId = null;
        _routeDetail = null;
        _routeDetailError = null;
        _manualFallbackActionType = null;
        _manualPickupPointId = null;
        _waitingActionNotice = null;
        _isLoadingRouteDetail = false;
      });
      if (widget.busSelection?.value != null) {
        widget.busSelection?.value = null;
      }
      return;
    }

    setState(() {
      _selectedBusId = busId;
      _waitingActionNotice = 'Checking active trip availability...';
    });
    if (widget.busSelection?.value != busId) {
      widget.busSelection?.value = busId;
    }
    unawaited(_saveSelectedBusId(busId));
    unawaited(_syncSelectedBusAndRefreshActions(busId));
    _loadRouteDetailForSelectedBus();
  }

  void _handleSharedBusSelection() {
    final busId = widget.busSelection?.value;
    if (busId == _selectedBusId) {
      return;
    }

    final dashboard = _dashboard;
    if (busId != null &&
        dashboard != null &&
        _validSelectedBusId(dashboard, busId) == null) {
      return;
    }

    _handleBusChanged(busId);
  }

  void _handleWaitingActionFailure(String message) {
    if (message != _activeTripRequiredMessage || !mounted) {
      return;
    }

    setState(() {
      _manualFallbackActionType = null;
      _manualPickupPointId = null;
      _waitingActionNotice = message;
    });
  }

  void _openQrScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StudentQrScreen(session: widget.session),
      ),
    );
  }

  void _openFeedbackScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StudentFeedbackScreen(session: widget.session),
      ),
    );
  }

  void _openNotificationsScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MobileNotificationsScreen(session: widget.session),
      ),
    );
  }

  Future<void> _openWaitConversation(WaitingStateSummary waitingState) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StudentWaitConversationScreen(
          session: widget.session,
          apiClient: widget.apiClient,
          waitingStateId: waitingState.id,
          busName: waitingState.busName,
          pickupPointName: waitingState.pickupPointName,
        ),
      ),
    );
    if (mounted) {
      unawaited(_pollWaitingStatus());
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
    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _successMessage(Map<String, dynamic> body, String actionType) {
    final message = body['message']?.toString();
    final detected = _asMap(body['detected_pickup_point']);
    final pickupName = detected['name']?.toString();

    if (message != null && message.isNotEmpty) {
      return pickupName == null || pickupName.isEmpty
          ? message
          : '$message Pickup point: $pickupName.';
    }

    return actionType == 'wait_request'
        ? 'Wait request submitted successfully.'
        : 'I\'m Here status submitted successfully.';
  }

  Future<void> _loadInitialDashboard() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final dashboard = await _loadDashboard();
      final savedBusId = await _loadSavedSelectedBusId();
      if (!mounted) {
        return;
      }

      final sharedBusId = widget.busSelection?.value;
      final restoredBusId = _validSelectedBusId(
        dashboard,
        sharedBusId ?? dashboard.student.selectedBusId ?? savedBusId,
      );
      setState(() {
        _dashboard = dashboard;
        _selectedBusId = restoredBusId;
        _isLoading = false;
      });
      if (widget.busSelection?.value != restoredBusId) {
        widget.busSelection?.value = restoredBusId;
      }
      unawaited(_pollWaitingStatus());

      if (savedBusId != null && restoredBusId == null) {
        unawaited(_clearSavedSelectedBusId());
      }

      if (restoredBusId != null &&
          dashboard.student.selectedBusId != restoredBusId) {
        unawaited(_syncSelectedBusId(restoredBusId));
      }

      if (restoredBusId != null) {
        await _loadRouteDetailForSelectedBus();
      }
    } on StudentDashboardException catch (exception) {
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

      final selectedBusIsStillValid =
          _validSelectedBusId(dashboard, _selectedBusId) != null;
      if (!selectedBusIsStillValid) {
        unawaited(_clearSavedSelectedBusId());
        if (_selectedBusId != null) {
          unawaited(_syncSelectedBusId(null));
        }
      }

      setState(() {
        _dashboard = dashboard;
        _waitingActionNotice = null;
        if (!selectedBusIsStillValid) {
          _selectedBusId = null;
          _routeDetail = null;
          _routeDetailError = null;
          _manualFallbackActionType = null;
          _manualPickupPointId = null;
        }
        _errorMessage = null;
      });
      if (_selectedBusId != null) {
        await _loadRouteDetailForSelectedBus();
      }
      if (mounted) {
        setState(() => _liveTrackingReconnectRevision++);
      }
    } on StudentDashboardException catch (exception) {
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Student Dashboard'),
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
          if (!widget.embeddedInNavigationShell &&
              _dashboard?.canUseActions == true)
            IconButton(
              tooltip: 'My QR',
              onPressed: _openQrScreen,
              icon: const Icon(Icons.qr_code_2),
            ),
          if (!widget.embeddedInNavigationShell)
            IconButton(
              tooltip: 'Notifications',
              onPressed: _openNotificationsScreen,
              icon: const Icon(Icons.notifications_outlined),
            ),
          if (!widget.embeddedInNavigationShell)
            PrivacyAgreementAction(
              onFeedback: _dashboard?.canUseActions == true
                  ? _openFeedbackScreen
                  : null,
              onLogout: widget.onLogout,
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
              return _DashboardError(
                message:
                    _errorMessage ?? 'No student dashboard data was returned.',
                onRetry: _loadInitialDashboard,
              );
            }

            final visibleCannotWaitState =
                dashboard.latestClosedCannotWaitState;
            final shouldShowCannotWait =
                visibleCannotWaitState != null &&
                !_dismissedCannotWaitKeys.contains(
                  visibleCannotWaitState.noticeKey,
                );
            final shouldShowTopStatusCard =
                dashboard.activeWaitingState == null &&
                dashboard.latestClosedCannotWaitState == null &&
                !_isGenericStudentStatusMessage(dashboard.statusMessage);

            return Stack(
              children: [
                RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(20),
                    children: [
                      _StudentHeader(data: dashboard),
                      if (!dashboard.canUseActions) ...[
                        const SizedBox(height: 16),
                        _StatusCard(
                          data: dashboard,
                          onReviewRegistration: () => _openRegistrationEdit(
                            dashboard.registrationEditPath,
                          ),
                        ),
                      ] else ...[
                        if (shouldShowTopStatusCard) ...[
                          const SizedBox(height: 16),
                          _StatusCard(
                            data: dashboard,
                            onReviewRegistration: () => _openRegistrationEdit(
                              dashboard.registrationEditPath,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        _WaitingStateCard(
                          data: dashboard,
                          showCannotWaitNotice: shouldShowCannotWait,
                          onDismissCannotWait: visibleCannotWaitState == null
                              ? null
                              : () => _dismissCannotWaitNotice(
                                  visibleCannotWaitState,
                                ),
                          isClearingWaitingState: _isClearingWaitingState,
                          submittingActionType: _submittingActionType,
                          onClearWaitingState: _clearWaitingState,
                          onCountdownEnded: _pollWaitingStatus,
                          onOpenConversation: _openWaitConversation,
                        ),
                        const SizedBox(height: 16),
                        _StudentActionCard(
                          dashboard: dashboard,
                          session: widget.session,
                          apiClient: widget.apiClient,
                          routeDetail: _routeDetail,
                          selectedBusId: _selectedBusId,
                          waitingActionNotice: _waitingActionNotice,
                          manualFallbackActionType: _manualFallbackActionType,
                          manualPickupPointId: _manualPickupPointId,
                          isLoadingRouteDetail: _isLoadingRouteDetail,
                          routeDetailError: _routeDetailError,
                          submittingActionType: _submittingActionType,
                          isClearingWaitingState: _isClearingWaitingState,
                          liveTrackingReconnectRevision:
                              _liveTrackingReconnectRevision,
                          showLiveTrackingPreview:
                              !widget.embeddedInNavigationShell,
                          onOpenTracking: widget.onOpenTracking,
                          onBusChanged: _handleBusChanged,
                          onSubmitAction: _submitWaitingAction,
                          onSubmitManualFallback: _submitManualFallback,
                          onManualPickupPointChanged: (pickupPointId) {
                            setState(
                              () => _manualPickupPointId = pickupPointId,
                            );
                          },
                        ),
                        const SizedBox(height: 16),
                        _NextScheduleCard(schedule: dashboard.nextSchedule),
                        const SizedBox(height: 16),
                        _LatestBoardingCard(boarding: dashboard.latestBoarding),
                        const SizedBox(height: 16),
                        _StudentSecondaryUpdates(
                          schedules: dashboard.visibleSchedules,
                          announcements: dashboard.announcements,
                        ),
                      ],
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

class StudentDashboardData {
  const StudentDashboardData({
    required this.student,
    required this.canUseActions,
    required this.canSubmitWaitingActions,
    required this.waitingActionsMessage,
    required this.approvalStatus,
    required this.currentStatus,
    required this.statusMessage,
    required this.rejectionReason,
    required this.registrationEditPath,
    required this.activeWaitingState,
    required this.latestClosedCannotWaitState,
    required this.latestBoarding,
    required this.availableBuses,
    required this.visibleSchedules,
    required this.nextSchedule,
    required this.announcements,
  });

  final StudentSummary student;
  final bool canUseActions;
  final bool canSubmitWaitingActions;
  final String waitingActionsMessage;
  final String approvalStatus;
  final String currentStatus;
  final String statusMessage;
  final String rejectionReason;
  final String registrationEditPath;
  final WaitingStateSummary? activeWaitingState;
  final ClosedCannotWaitState? latestClosedCannotWaitState;
  final BoardingSummary? latestBoarding;
  final List<BusSummary> availableBuses;
  final List<ScheduleSummary> visibleSchedules;
  final ScheduleSummary? nextSchedule;
  final List<AnnouncementSummary> announcements;

  factory StudentDashboardData.fromJson(Map<String, dynamic> json) {
    final dashboard = _asMap(json['dashboard']);

    return StudentDashboardData(
      student: StudentSummary.fromJson(_asMap(json['student'])),
      canUseActions: dashboard['can_use_actions'] == true,
      canSubmitWaitingActions: dashboard['can_submit_waiting_actions'] != false,
      waitingActionsMessage: _string(dashboard['waiting_actions_message']),
      approvalStatus: _string(dashboard['approval_status'], 'unknown'),
      currentStatus: _string(dashboard['current_status'], 'Unknown'),
      statusMessage: _string(dashboard['status_message']),
      rejectionReason: _string(dashboard['rejection_reason']),
      registrationEditPath: _string(
        dashboard['registration_edit_path'],
        '/student/registration/edit',
      ),
      activeWaitingState: _optionalMap(
        json['active_waiting_state'],
        WaitingStateSummary.fromJson,
      ),
      latestClosedCannotWaitState: _optionalMap(
        json['latest_closed_cannot_wait_state'],
        ClosedCannotWaitState.fromJson,
      ),
      latestBoarding: _optionalMap(
        json['latest_boarding'],
        BoardingSummary.fromJson,
      ),
      availableBuses: _listOf(json['available_buses'], BusSummary.fromJson),
      visibleSchedules: _listOf(
        json['visible_schedules'],
        ScheduleSummary.fromJson,
      ),
      nextSchedule: _optionalMap(
        json['next_schedule'],
        ScheduleSummary.fromJson,
      ),
      announcements: _listOf(
        json['announcements'],
        AnnouncementSummary.fromJson,
      ),
    );
  }

  StudentDashboardData copyWithWaitingStatus(WaitingStatusData status) {
    return StudentDashboardData(
      student: student.copyWithWaitingStatus(
        approvalStatus: status.approvalStatus,
        isApproved: status.studentIsApproved,
      ),
      canUseActions: status.canUseActions,
      canSubmitWaitingActions: status.canSubmitWaitingActions,
      waitingActionsMessage: status.waitingActionsMessage,
      approvalStatus: status.approvalStatus,
      currentStatus: status.currentStatus,
      statusMessage: status.statusMessage,
      rejectionReason: rejectionReason,
      registrationEditPath: registrationEditPath,
      activeWaitingState: status.activeWaitingState,
      latestClosedCannotWaitState: status.latestClosedCannotWaitState,
      latestBoarding: latestBoarding,
      availableBuses: [
        for (final bus in availableBuses)
          if (bus.id == student.selectedBusId)
            bus.copyWithActiveTrip(status.selectedBusHasActiveTrip)
          else
            bus,
      ],
      visibleSchedules: visibleSchedules,
      nextSchedule: nextSchedule,
      announcements: announcements,
    );
  }
}

class StudentSummary {
  const StudentSummary({
    required this.barangayId,
    required this.selectedBusId,
    required this.fullName,
    required this.studentIdNumber,
    required this.course,
    required this.yearLevel,
    required this.email,
    required this.contactNumber,
    required this.approvalStatus,
    required this.isApproved,
  });

  final int? barangayId;
  final int? selectedBusId;
  final String fullName;
  final String studentIdNumber;
  final String course;
  final String yearLevel;
  final String email;
  final String contactNumber;
  final String approvalStatus;
  final bool isApproved;

  factory StudentSummary.fromJson(Map<String, dynamic> json) {
    return StudentSummary(
      barangayId: _nullableInt(json['barangay_id']),
      selectedBusId: _nullableInt(json['selected_bus_id']),
      fullName: _string(json['full_name'], 'Student'),
      studentIdNumber: _string(json['student_id_number'], 'N/A'),
      course: _string(json['course'], 'N/A'),
      yearLevel: _string(json['year_level'], 'N/A'),
      email: _string(json['email'], 'N/A'),
      contactNumber: _string(json['contact_number'], 'N/A'),
      approvalStatus: _string(json['approval_status'], 'unknown'),
      isApproved: json['is_approved'] == true,
    );
  }

  StudentSummary copyWithWaitingStatus({
    required String approvalStatus,
    required bool isApproved,
  }) {
    return StudentSummary(
      barangayId: barangayId,
      selectedBusId: selectedBusId,
      fullName: fullName,
      studentIdNumber: studentIdNumber,
      course: course,
      yearLevel: yearLevel,
      email: email,
      contactNumber: contactNumber,
      approvalStatus: approvalStatus,
      isApproved: isApproved,
    );
  }
}

class WaitingStateSummary {
  const WaitingStateSummary({
    required this.id,
    required this.actionType,
    required this.busId,
    required this.actionLabel,
    required this.busName,
    required this.pickupPointId,
    required this.pickupPointName,
    required this.pickupPointLatitude,
    required this.pickupPointLongitude,
    required this.driverResponse,
    required this.driverResponseLabel,
    required this.requestedAt,
    required this.lifecycleStatus,
    required this.expiresAt,
    required this.serverTime,
    required this.remainingSeconds,
    required this.unreadMessageCount,
  });

  final int id;
  final String actionType;
  final int? busId;
  final String actionLabel;
  final String busName;
  final int? pickupPointId;
  final String pickupPointName;
  final double? pickupPointLatitude;
  final double? pickupPointLongitude;
  final String driverResponse;
  final String driverResponseLabel;
  final String requestedAt;
  final String lifecycleStatus;
  final DateTime? expiresAt;
  final DateTime? serverTime;
  final int? remainingSeconds;
  final int unreadMessageCount;

  bool get hasDriverResponse => driverResponse.isNotEmpty;
  int? get authoritativeRemainingSeconds {
    final seconds = remainingSeconds;
    if (seconds != null) {
      return seconds < 0 ? 0 : seconds;
    }

    final expiry = expiresAt;
    final serverNow = serverTime;
    if (expiry == null || serverNow == null) {
      return null;
    }

    final difference = expiry.difference(serverNow).inSeconds;
    return difference < 0 ? 0 : difference;
  }

  factory WaitingStateSummary.fromJson(Map<String, dynamic> json) {
    final bus = _asMap(json['bus']);
    final pickupPoint = _asMap(json['pickup_point']);
    final actionType = _string(json['action_type']);

    return WaitingStateSummary(
      id: _int(json['id']),
      actionType: actionType,
      busId: _nullableInt(bus['id'] ?? json['bus_id']),
      actionLabel: actionType == 'im_here'
          ? 'I am at the Pick-up Point'
          : actionType == 'wait_request'
          ? 'Wait Request'
          : _string(json['action_label'], '—'),
      busName: _string(bus['bus_name'], '—'),
      pickupPointId: _nullableInt(json['pickup_point_id']),
      pickupPointName: _string(pickupPoint['pickup_point_name'], '—'),
      pickupPointLatitude: _double(pickupPoint['latitude']),
      pickupPointLongitude: _double(pickupPoint['longitude']),
      driverResponse: _string(json['driver_response']),
      driverResponseLabel: _string(
        json['driver_response_label'],
        'No response yet',
      ),
      requestedAt: _readableDateTime(json['requested_at'], fallback: '—'),
      lifecycleStatus: _string(json['lifecycle_status'], 'pending'),
      expiresAt: _dateTimeOrNull(json['expires_at']),
      serverTime: _dateTimeOrNull(json['server_time']),
      remainingSeconds: _nullableInt(json['remaining_seconds']),
      unreadMessageCount: _int(json['unread_message_count']),
    );
  }
}

class ClosedCannotWaitState {
  const ClosedCannotWaitState({
    required this.busName,
    required this.pickupPointName,
    required this.driverRespondedAt,
    required this.noticeKey,
  });

  final String busName;
  final String pickupPointName;
  final String driverRespondedAt;
  final String noticeKey;

  factory ClosedCannotWaitState.fromJson(Map<String, dynamic> json) {
    final rawRespondedAt = _string(json['driver_responded_at']);
    final timestamp = _string(json['driver_responded_at_timestamp']);
    final id = _string(json['id']);

    return ClosedCannotWaitState(
      busName: _string(json['bus_name'], '—'),
      pickupPointName: _string(json['pickup_point_name'], '—'),
      driverRespondedAt: _readableDateTime(rawRespondedAt, fallback: '—'),
      noticeKey: '$id|$timestamp|$rawRespondedAt',
    );
  }
}

class BoardingSummary {
  const BoardingSummary({
    required this.boardingStatus,
    required this.boardedAtLabel,
    required this.busName,
    required this.routeName,
    required this.pickupPointName,
  });

  final String boardingStatus;
  final String boardedAtLabel;
  final String busName;
  final String routeName;
  final String pickupPointName;

  factory BoardingSummary.fromJson(Map<String, dynamic> json) {
    return BoardingSummary(
      boardingStatus: _string(json['boarding_status'], 'N/A'),
      boardedAtLabel: _readableDateTime(
        json['boarded_at_label'] ?? json['boarded_at'],
        fallback: 'N/A',
      ),
      busName: _string(json['bus_name'], 'N/A'),
      routeName: _string(json['route_name'], 'N/A'),
      pickupPointName: _string(json['pickup_point_name'], 'N/A'),
    );
  }
}

class BusSummary {
  const BusSummary({
    required this.id,
    required this.busName,
    required this.plateNumber,
    required this.status,
    required this.routeName,
    required this.driverName,
    required this.hasActiveTrip,
  });

  final int id;
  final String busName;
  final String plateNumber;
  final String status;
  final String routeName;
  final String driverName;
  final bool hasActiveTrip;

  factory BusSummary.fromJson(Map<String, dynamic> json) {
    final route = _asMap(json['route']);
    final driver = _asMap(json['driver']);

    return BusSummary(
      id: _int(json['id']),
      busName: _string(json['bus_name'], 'Unnamed bus'),
      plateNumber: _string(json['plate_number'], 'N/A'),
      status: _string(json['status'], 'unknown'),
      routeName: _string(route['route_name'], 'No route assigned'),
      driverName: _string(driver['full_name']),
      hasActiveTrip: json['has_active_trip'] == true,
    );
  }

  BusSummary copyWithActiveTrip(bool hasActiveTrip) {
    return BusSummary(
      id: id,
      busName: busName,
      plateNumber: plateNumber,
      status: status,
      routeName: routeName,
      driverName: driverName,
      hasActiveTrip: hasActiveTrip,
    );
  }
}

class ScheduleSummary {
  const ScheduleSummary({
    required this.scheduleName,
    required this.tripDirectionLabel,
    required this.departureTimeLabel,
    required this.arrivalTimeLabel,
    required this.days,
    required this.routeName,
    required this.departureLabel,
  });

  final String scheduleName;
  final String tripDirectionLabel;
  final String departureTimeLabel;
  final String arrivalTimeLabel;
  final List<String> days;
  final String routeName;
  final String departureLabel;

  factory ScheduleSummary.fromJson(Map<String, dynamic> json) {
    final route = _asMap(json['route']);

    return ScheduleSummary(
      scheduleName: _string(json['schedule_name'], 'Unnamed schedule'),
      tripDirectionLabel: _string(
        json['trip_direction_label'],
        'Not specified',
      ),
      departureTimeLabel: _string(json['departure_time_label'], 'N/A'),
      arrivalTimeLabel: _string(json['arrival_time_label'], 'N/A'),
      days: _stringList(json['days']),
      routeName: _string(route['route_name'], 'No route assigned'),
      departureLabel: _string(json['departure_label']),
    );
  }
}

class AnnouncementSummary {
  const AnnouncementSummary({
    required this.title,
    required this.message,
    required this.publishedDateLabel,
  });

  final String title;
  final String message;
  final String publishedDateLabel;

  factory AnnouncementSummary.fromJson(Map<String, dynamic> json) {
    return AnnouncementSummary(
      title: _string(json['title'], 'Announcement'),
      message: _string(json['message']),
      publishedDateLabel: _string(json['published_date_label']),
    );
  }
}

class WaitingStatusData {
  const WaitingStatusData({
    required this.approvalStatus,
    required this.studentIsApproved,
    required this.canUseActions,
    required this.canSubmitWaitingActions,
    required this.selectedBusHasActiveTrip,
    required this.waitingActionsMessage,
    required this.currentStatus,
    required this.statusMessage,
    required this.activeWaitingState,
    required this.latestClosedCannotWaitState,
  });

  final String approvalStatus;
  final bool studentIsApproved;
  final bool canUseActions;
  final bool canSubmitWaitingActions;
  final bool selectedBusHasActiveTrip;
  final String waitingActionsMessage;
  final String currentStatus;
  final String statusMessage;
  final WaitingStateSummary? activeWaitingState;
  final ClosedCannotWaitState? latestClosedCannotWaitState;

  factory WaitingStatusData.fromJson(Map<String, dynamic> json) {
    final student = _asMap(json['student']);
    final status = _asMap(json['status']);

    return WaitingStatusData(
      approvalStatus: _string(student['approval_status'], 'unknown'),
      studentIsApproved: student['is_approved'] == true,
      canUseActions: status['can_use_actions'] == true,
      canSubmitWaitingActions: status['can_submit_waiting_actions'] != false,
      selectedBusHasActiveTrip: status['selected_bus_has_active_trip'] == true,
      waitingActionsMessage: _string(status['waiting_actions_message']),
      currentStatus: _string(status['current_status'], 'Unknown'),
      statusMessage: _string(status['status_message']),
      activeWaitingState: _optionalMap(
        json['active_waiting_state'],
        WaitingStateSummary.fromJson,
      ),
      latestClosedCannotWaitState: _optionalMap(
        json['latest_closed_cannot_wait_state'],
        ClosedCannotWaitState.fromJson,
      ),
    );
  }
}

class RouteDetailData {
  const RouteDetailData({
    required this.busName,
    required this.routeName,
    required this.routeMap,
    required this.pickupPoints,
  });

  final String busName;
  final String routeName;
  final RouteMapData routeMap;
  final List<PickupPointSummary> pickupPoints;

  factory RouteDetailData.fromJson(Map<String, dynamic> json) {
    final bus = _asMap(json['bus']);
    final route = _asMap(json['route']);

    return RouteDetailData(
      busName: _string(bus['bus_name'], 'Selected bus'),
      routeName: _string(route['route_name'], 'Selected route'),
      routeMap: RouteMapData.fromJson(route),
      pickupPoints: _listOf(json['pickup_points'], PickupPointSummary.fromJson),
    );
  }
}

class PickupPointSummary {
  const PickupPointSummary({
    required this.id,
    required this.name,
    required this.description,
    required this.latitude,
    required this.longitude,
    required this.radiusMeters,
    required this.stopOrder,
    required this.distanceFromPreviousMeters,
    required this.durationFromPreviousSeconds,
  });

  final int id;
  final String name;
  final String description;
  final double? latitude;
  final double? longitude;
  final int? radiusMeters;
  final int? stopOrder;
  final int? distanceFromPreviousMeters;
  final int? durationFromPreviousSeconds;

  factory PickupPointSummary.fromJson(Map<String, dynamic> json) {
    return PickupPointSummary(
      id: _int(json['id']),
      name: _string(json['pickup_point_name'], 'Pickup point'),
      description: _string(json['pickup_point_description']),
      latitude: _double(json['latitude']),
      longitude: _double(json['longitude']),
      radiusMeters: _nullableInt(json['radius_meters']),
      stopOrder: _nullableInt(json['stop_order']),
      distanceFromPreviousMeters: _nullableInt(
        json['distance_from_previous_meters'],
      ),
      durationFromPreviousSeconds: _nullableInt(
        json['duration_from_previous_seconds'],
      ),
    );
  }
}

class _StudentHeader extends StatelessWidget {
  const _StudentHeader({required this.data});

  final StudentDashboardData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusMessage = _isGenericStudentStatusMessage(data.statusMessage)
        ? data.activeWaitingState == null
              ? 'Ready for today\'s school service updates.'
              : 'Your current ride request is shown below.'
        : data.statusMessage;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF146236),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F0B3D20),
            blurRadius: 14,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CircleAvatar(
            radius: 24,
            backgroundColor: Color(0x33FFFFFF),
            child: Icon(Icons.school_outlined, color: Colors.white),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Welcome, ${data.student.fullName}',
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  statusMessage,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: const Color(0xFFE0F3E6),
                    height: 1.35,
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

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.data, required this.onReviewRegistration});

  final StudentDashboardData data;
  final VoidCallback onReviewRegistration;

  @override
  Widget build(BuildContext context) {
    final isReady = data.canUseActions;
    final color = isReady ? Colors.green : Colors.orange;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(isReady ? Icons.verified : Icons.info_outline, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    data.currentStatus,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(data.statusMessage),
                  if (data.rejectionReason.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Reason: ${data.rejectionReason}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                  if (!data.canUseActions) ...[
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

class _WaitingStateCard extends StatelessWidget {
  const _WaitingStateCard({
    required this.data,
    required this.showCannotWaitNotice,
    required this.onDismissCannotWait,
    required this.isClearingWaitingState,
    required this.submittingActionType,
    required this.onClearWaitingState,
    required this.onCountdownEnded,
    required this.onOpenConversation,
  });

  final StudentDashboardData data;
  final bool showCannotWaitNotice;
  final VoidCallback? onDismissCannotWait;
  final bool isClearingWaitingState;
  final String? submittingActionType;
  final VoidCallback onClearWaitingState;
  final VoidCallback onCountdownEnded;
  final ValueChanged<WaitingStateSummary> onOpenConversation;

  @override
  Widget build(BuildContext context) {
    final waitingState = data.activeWaitingState;
    final cannotWaitState = data.latestClosedCannotWaitState;

    if (cannotWaitState != null &&
        showCannotWaitNotice &&
        (waitingState == null ||
            waitingState.driverResponse == 'cannot_wait')) {
      return Card(
        color: Colors.orange.shade50,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_outlined,
                    color: Colors.orange.shade800,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Live Update: Cannot wait',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Dismiss',
                    onPressed: onDismissCannotWait,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Your latest wait request was closed automatically by the driver.',
                style: TextStyle(color: Colors.grey.shade800),
              ),
              const SizedBox(height: 12),
              _InfoRow(label: 'Bus', value: cannotWaitState.busName),
              _InfoRow(
                label: 'Pickup Point',
                value: cannotWaitState.pickupPointName,
              ),
              _InfoRow(
                label: 'Status',
                value:
                    'Your latest wait request was closed automatically by the driver.',
              ),
            ],
          ),
        ),
      );
    }

    if (waitingState != null) {
      final isCannotWait = waitingState.driverResponse == 'cannot_wait';

      return _SectionCard(
        title: 'Current Request',
        icon: Icons.front_hand_outlined,
        children: [
          _InfoRow(label: 'Action', value: waitingState.actionLabel),
          _InfoRow(label: 'Bus', value: waitingState.busName),
          _InfoRow(label: 'Pickup Point', value: waitingState.pickupPointName),
          _InfoRow(label: 'Requested At', value: waitingState.requestedAt),
          if (waitingState.hasDriverResponse) ...[
            const SizedBox(height: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: isCannotWait
                    ? Colors.orange.shade50
                    : Colors.green.shade50,
                border: Border.all(
                  color: isCannotWait
                      ? Colors.orange.shade100
                      : Colors.green.shade100,
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      isCannotWait
                          ? Icons.warning_amber_outlined
                          : Icons.schedule_outlined,
                      color: isCannotWait
                          ? Colors.orange.shade800
                          : Colors.green.shade800,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isCannotWait
                                ? 'Live Update: Cannot wait'
                                : 'Driver Response',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            isCannotWait
                                ? 'Your latest wait request was closed automatically by the driver.'
                                : waitingState.driverResponseLabel,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (waitingState.lifecycleStatus == 'waiting' &&
              waitingState.authoritativeRemainingSeconds != null) ...[
            const SizedBox(height: 12),
            _WaitRequestCountdown(
              waitingState: waitingState,
              onEnded: onCountdownEnded,
            ),
          ] else if (!waitingState.hasDriverResponse &&
              waitingState.actionLabel == 'Wait Request') ...[
            const SizedBox(height: 10),
            const _WaitingForDriverNotice(),
          ],
          if (waitingState.actionLabel == 'Wait Request') ...[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => onOpenConversation(waitingState),
              icon: const Icon(Icons.chat_bubble_outline),
              label: Text(
                waitingState.unreadMessageCount > 0
                    ? 'Messages (${waitingState.unreadMessageCount})'
                    : 'Messages',
              ),
            ),
          ],
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: isClearingWaitingState || submittingActionType != null
                ? null
                : onClearWaitingState,
            icon: isClearingWaitingState
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.close),
            label: Text(
              isClearingWaitingState
                  ? 'Cancelling...'
                  : 'Cancel Current Request',
            ),
          ),
        ],
      );
    }

    return const _EmptyCard(
      title: 'Current Request',
      icon: Icons.front_hand_outlined,
      message: 'No active wait request right now.',
    );
  }
}

class _WaitRequestCountdown extends StatefulWidget {
  const _WaitRequestCountdown({
    required this.waitingState,
    required this.onEnded,
  });

  final WaitingStateSummary waitingState;
  final VoidCallback onEnded;

  @override
  State<_WaitRequestCountdown> createState() => _WaitRequestCountdownState();
}

class _WaitRequestCountdownState extends State<_WaitRequestCountdown> {
  Timer? _timer;
  late int _initialSeconds;
  late int _remainingSeconds;
  bool _reportedEnd = false;

  @override
  void initState() {
    super.initState();
    _resetFromServer();
  }

  @override
  void didUpdateWidget(_WaitRequestCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.waitingState.id != widget.waitingState.id ||
        oldWidget.waitingState.expiresAt != widget.waitingState.expiresAt ||
        oldWidget.waitingState.driverResponse !=
            widget.waitingState.driverResponse) {
      _resetFromServer();
      return;
    }

    if (oldWidget.waitingState.authoritativeRemainingSeconds !=
        widget.waitingState.authoritativeRemainingSeconds) {
      _syncRemainingFromServer();
    }
  }

  void _resetFromServer() {
    final serverRemaining =
        widget.waitingState.authoritativeRemainingSeconds ?? 0;
    final responseDuration = switch (widget.waitingState.driverResponse) {
      'wait_5_minutes' => 5 * 60,
      'wait_10_minutes' => 10 * 60,
      _ => serverRemaining,
    };
    _initialSeconds = responseDuration > serverRemaining
        ? responseDuration
        : serverRemaining;
    _remainingSeconds = serverRemaining;
    _reportedEnd = false;

    if (_remainingSeconds <= 0) {
      _timer?.cancel();
      _reportEndAfterBuild();
      return;
    }

    _startTimer();
  }

  void _syncRemainingFromServer() {
    final serverRemaining =
        widget.waitingState.authoritativeRemainingSeconds ?? 0;
    if (serverRemaining < _remainingSeconds) {
      _remainingSeconds = serverRemaining;
    }

    if (_remainingSeconds <= 0) {
      _timer?.cancel();
      _reportEndAfterBuild();
      return;
    }

    _reportedEnd = false;
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _remainingSeconds = _remainingSeconds > 0 ? _remainingSeconds - 1 : 0;
      });

      if (_remainingSeconds == 0) {
        _timer?.cancel();
        _reportEnd();
      }
    });
  }

  void _reportEndAfterBuild() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _reportEnd();
      }
    });
  }

  void _reportEnd() {
    if (_reportedEnd) {
      return;
    }
    _reportedEnd = true;
    widget.onEnded();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final minutes = _remainingSeconds ~/ 60;
    final seconds = (_remainingSeconds % 60).toString().padLeft(2, '0');
    final ended = _remainingSeconds == 0;
    final progress = _initialSeconds <= 0
        ? 0.0
        : (_remainingSeconds / _initialSeconds).clamp(0.0, 1.0);

    return Semantics(
      liveRegion: true,
      label: ended
          ? 'Wait time ended. Checking request status with the server.'
          : '$minutes minutes and ${_remainingSeconds % 60} seconds remaining',
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: ended ? Colors.orange.shade50 : const Color(0xFFEAF6EE),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: ended ? Colors.orange.shade200 : const Color(0xFFB9DEC5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  ended ? Icons.sync : Icons.timer_outlined,
                  color: ended
                      ? Colors.orange.shade800
                      : const Color(0xFF146236),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    ended ? 'Checking request status…' : 'Time remaining',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                if (!ended)
                  Text(
                    '$minutes:$seconds',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: const Color(0xFF146236),
                      fontWeight: FontWeight.w900,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              borderRadius: BorderRadius.circular(999),
              color: ended ? Colors.orange.shade700 : const Color(0xFF2E7D4F),
              backgroundColor: Colors.white,
            ),
            const SizedBox(height: 8),
            Text(
              ended
                  ? 'Waiting for the server to confirm whether this request has expired or changed.'
                  : 'This countdown follows the expiry time set by the server.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _WaitingForDriverNotice extends StatelessWidget {
  const _WaitingForDriverNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F6F2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFD7E4DA)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.hourglass_top, color: Color(0xFF146236)),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Waiting for the driver to respond. The countdown starts only when a timed response is confirmed.',
            ),
          ),
        ],
      ),
    );
  }
}

class _StudentActionCard extends StatelessWidget {
  const _StudentActionCard({
    required this.dashboard,
    required this.session,
    required this.apiClient,
    required this.routeDetail,
    required this.selectedBusId,
    required this.waitingActionNotice,
    required this.manualFallbackActionType,
    required this.manualPickupPointId,
    required this.isLoadingRouteDetail,
    required this.routeDetailError,
    required this.submittingActionType,
    required this.isClearingWaitingState,
    required this.liveTrackingReconnectRevision,
    required this.showLiveTrackingPreview,
    required this.onOpenTracking,
    required this.onBusChanged,
    required this.onSubmitAction,
    required this.onSubmitManualFallback,
    required this.onManualPickupPointChanged,
  });

  final StudentDashboardData dashboard;
  final AuthSessionData session;
  final ApiClient apiClient;
  final RouteDetailData? routeDetail;
  final int? selectedBusId;
  final String? waitingActionNotice;
  final String? manualFallbackActionType;
  final int? manualPickupPointId;
  final bool isLoadingRouteDetail;
  final String? routeDetailError;
  final String? submittingActionType;
  final bool isClearingWaitingState;
  final int liveTrackingReconnectRevision;
  final bool showLiveTrackingPreview;
  final VoidCallback? onOpenTracking;
  final ValueChanged<int?> onBusChanged;
  final ValueChanged<String> onSubmitAction;
  final ValueChanged<String> onSubmitManualFallback;
  final ValueChanged<int?> onManualPickupPointChanged;

  @override
  Widget build(BuildContext context) {
    final route = routeDetail;
    BusSummary? selectedBus;
    for (final bus in dashboard.availableBuses) {
      if (bus.id == selectedBusId) {
        selectedBus = bus;
        break;
      }
    }
    final actionBlockedByTrip = waitingActionNotice != null;
    final actionBlockedByBoarding = !dashboard.canSubmitWaitingActions;
    final activeRequest = dashboard.activeWaitingState;
    final activeRequestUsesAnotherBus =
        activeRequest != null && activeRequest.busId != selectedBusId;
    final waitRequestBlocked = activeRequest != null;
    final imHereBlocked =
        activeRequestUsesAnotherBus || activeRequest?.actionType == 'im_here';

    return _SectionCard(
      title: "Today's Ride",
      icon: Icons.directions_bus_filled_outlined,
      children: [
        if (dashboard.availableBuses.isEmpty)
          Text(
            'No available bus can receive a wait request right now.',
            style: TextStyle(color: Colors.grey.shade700),
          )
        else ...[
          DropdownButtonFormField<int?>(
            key: ValueKey<int?>(selectedBusId),
            initialValue: selectedBusId,
            decoration: const InputDecoration(
              labelText: 'Available Buses',
              prefixIcon: Icon(Icons.directions_bus_outlined),
            ),
            isExpanded: true,
            hint: const Text('Select Bus'),
            items: [
              const DropdownMenuItem<int?>(
                value: null,
                child: Text('Select Bus'),
              ),
              for (final bus in dashboard.availableBuses)
                DropdownMenuItem<int?>(
                  value: bus.id,
                  child: Text(
                    '${bus.busName} - Route: '
                    '${bus.id == selectedBusId && route != null ? route.routeName : bus.routeName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: submittingActionType == null && !isClearingWaitingState
                ? onBusChanged
                : null,
          ),
          const SizedBox(height: 12),
          if (selectedBusId == null)
            Text(
              'Select a bus to use today\'s ride actions.',
              style: TextStyle(color: Colors.grey.shade700),
            )
          else ...[
            if (showLiveTrackingPreview)
              StudentLiveTrackingPreview(
                session: session,
                apiClient: apiClient,
                barangayId: dashboard.student.barangayId,
                selectedBusId: selectedBusId!,
                hasActiveTrip: selectedBus?.hasActiveTrip == true,
                showEtaPanel: true,
                reconnectRevision: liveTrackingReconnectRevision,
                fallbackBusName: selectedBus?.busName,
                fallbackRouteName: selectedBus?.routeName ?? route?.routeName,
                fallbackDriverName: selectedBus?.driverName,
                routeMap: route?.routeMap,
                activePickupPointId:
                    dashboard.activeWaitingState?.pickupPointId,
                activePickupPointLatitude:
                    dashboard.activeWaitingState?.pickupPointLatitude,
                activePickupPointLongitude:
                    dashboard.activeWaitingState?.pickupPointLongitude,
                pickupPoints: [
                  for (final pickupPoint
                      in route?.pickupPoints ?? <PickupPointSummary>[])
                    PickupPointMapData(
                      id: pickupPoint.id,
                      name: pickupPoint.name,
                      latitude: pickupPoint.latitude,
                      longitude: pickupPoint.longitude,
                      radiusMeters: pickupPoint.radiusMeters?.toDouble(),
                      stopOrder: pickupPoint.stopOrder,
                      distanceFromPreviousMeters:
                          pickupPoint.distanceFromPreviousMeters,
                      durationFromPreviousSeconds:
                          pickupPoint.durationFromPreviousSeconds,
                    ),
                ],
              )
            else if (onOpenTracking != null)
              OutlinedButton.icon(
                onPressed: onOpenTracking,
                icon: const Icon(Icons.location_on_outlined),
                label: const Text('Open Live Tracking'),
              ),
            const SizedBox(height: 14),
            if (isLoadingRouteDetail)
              const LinearProgressIndicator()
            else if (routeDetailError != null)
              Text(
                routeDetailError!,
                style: TextStyle(color: Colors.red.shade700),
              )
            else if (route != null) ...[
              Text(
                '${route.routeName} - ${route.pickupPoints.length} pickup point(s)',
                style: TextStyle(color: Colors.grey.shade700),
              ),
              const SizedBox(height: 14),
              if (route.pickupPoints.isEmpty)
                Text(
                  'No pickup points are available yet for this bus route.',
                  style: TextStyle(color: Colors.orange.shade800),
                )
              else ...[
                if (waitingActionNotice != null) ...[
                  _StudentWarningNotice(message: waitingActionNotice!),
                  const SizedBox(height: 12),
                ],
                if (actionBlockedByBoarding) ...[
                  _StudentWarningNotice(
                    message: dashboard.waitingActionsMessage.isNotEmpty
                        ? dashboard.waitingActionsMessage
                        : 'You have already boarded the active trip. Wait Request and I\'m Here will be available again after the trip ends.',
                  ),
                  const SizedBox(height: 12),
                ],
                if (activeRequest != null) ...[
                  _StudentWarningNotice(
                    message: activeRequestUsesAnotherBus
                        ? 'You already have an active request for ${activeRequest.busName}. Ride actions are disabled for this Bus.'
                        : activeRequest.actionType == 'im_here'
                        ? 'You already marked that you are at the pickup point.'
                        : 'Your active Wait Request stays with ${activeRequest.busName}. You may mark I\'m Here when you arrive.',
                  ),
                  const SizedBox(height: 12),
                ],
                _ActionButton(
                  icon: Icons.place_outlined,
                  label: "I'm at the Pick-up Point",
                  actionType: 'im_here',
                  isLoading: submittingActionType == 'im_here',
                  isDisabled:
                      actionBlockedByTrip ||
                      actionBlockedByBoarding ||
                      imHereBlocked ||
                      submittingActionType != null ||
                      isClearingWaitingState,
                  onPressed: onSubmitAction,
                ),
                const SizedBox(height: 10),
                _ActionButton(
                  icon: Icons.front_hand_outlined,
                  label: 'Wait Request',
                  actionType: 'wait_request',
                  isLoading: submittingActionType == 'wait_request',
                  isDisabled:
                      actionBlockedByTrip ||
                      actionBlockedByBoarding ||
                      waitRequestBlocked ||
                      submittingActionType != null ||
                      isClearingWaitingState,
                  onPressed: onSubmitAction,
                ),
                if (!actionBlockedByTrip &&
                    !actionBlockedByBoarding &&
                    manualFallbackActionType != null) ...[
                  const SizedBox(height: 14),
                  _ManualFallbackPicker(
                    actionType: manualFallbackActionType!,
                    routeDetail: route,
                    selectedPickupPointId: manualPickupPointId,
                    isSubmitting:
                        submittingActionType == manualFallbackActionType,
                    onPickupPointChanged: onManualPickupPointChanged,
                    onSubmit: onSubmitManualFallback,
                  ),
                ],
              ],
            ] else ...[
              Text(
                'Pickup point actions are not available yet for this bus.',
                style: TextStyle(color: Colors.grey.shade700),
              ),
            ],
          ],
        ],
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.actionType,
    required this.isLoading,
    required this.isDisabled,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final String actionType;
  final bool isLoading;
  final bool isDisabled;
  final ValueChanged<String> onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: isDisabled ? null : () => onPressed(actionType),
      icon: isLoading
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon),
      label: Text(isLoading ? 'Submitting...' : label),
    );
  }
}

class _ManualFallbackPicker extends StatelessWidget {
  const _ManualFallbackPicker({
    required this.actionType,
    required this.routeDetail,
    required this.selectedPickupPointId,
    required this.isSubmitting,
    required this.onPickupPointChanged,
    required this.onSubmit,
  });

  final String actionType;
  final RouteDetailData? routeDetail;
  final int? selectedPickupPointId;
  final bool isSubmitting;
  final ValueChanged<int?> onPickupPointChanged;
  final ValueChanged<String> onSubmit;

  @override
  Widget build(BuildContext context) {
    final pickupPoints = routeDetail?.pickupPoints ?? <PickupPointSummary>[];
    final actionLabel = actionType == 'wait_request'
        ? 'Wait Request'
        : "I'm at the Pick-up Point";

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        border: Border.all(color: Colors.orange.shade100),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$actionLabel pickup point',
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            if (pickupPoints.isEmpty)
              const Text('No pickup points are available for this bus route.')
            else ...[
              DropdownButtonFormField<int>(
                initialValue: selectedPickupPointId,
                decoration: const InputDecoration(
                  labelText: 'Pickup Point',
                  prefixIcon: Icon(Icons.pin_drop_outlined),
                ),
                items: [
                  for (final pickupPoint in pickupPoints)
                    DropdownMenuItem(
                      value: pickupPoint.id,
                      child: Text(pickupPoint.name),
                    ),
                ],
                onChanged: isSubmitting ? null : onPickupPointChanged,
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: isSubmitting || selectedPickupPointId == null
                    ? null
                    : () => onSubmit(actionType),
                icon: isSubmitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text(
                  isSubmitting ? 'Submitting...' : 'Submit Selected Pickup',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StudentWarningNotice extends StatelessWidget {
  const _StudentWarningNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        border: Border.all(color: Colors.orange.shade100),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline, size: 20, color: Colors.orange.shade900),
            const SizedBox(width: 8),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
  }
}

class _NextScheduleCard extends StatelessWidget {
  const _NextScheduleCard({required this.schedule});

  final ScheduleSummary? schedule;

  @override
  Widget build(BuildContext context) {
    final value = schedule;
    if (value == null) {
      return const _EmptyCard(
        title: 'Next Schedule',
        icon: Icons.event_outlined,
        message: 'No upcoming schedule is available.',
      );
    }

    return _SectionCard(
      title: 'Next Schedule',
      icon: Icons.event_outlined,
      children: [
        Text(
          value.scheduleName,
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        _InfoRow(
          label: 'Departure',
          value: value.departureLabel.isEmpty
              ? value.departureTimeLabel
              : value.departureLabel,
        ),
        _InfoRow(label: 'Arrival', value: value.arrivalTimeLabel),
        _InfoRow(label: 'Direction', value: value.tripDirectionLabel),
        _InfoRow(label: 'Route', value: value.routeName),
      ],
    );
  }
}

class _LatestBoardingCard extends StatelessWidget {
  const _LatestBoardingCard({required this.boarding});

  final BoardingSummary? boarding;

  @override
  Widget build(BuildContext context) {
    final value = boarding;
    if (value == null) {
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
        _InfoRow(label: 'Status', value: value.boardingStatus),
        _InfoRow(label: 'Boarded At', value: value.boardedAtLabel),
        _InfoRow(label: 'Bus', value: value.busName),
        _InfoRow(label: 'Route', value: value.routeName),
        _InfoRow(label: 'Pickup Point', value: value.pickupPointName),
      ],
    );
  }
}

class _StudentSecondaryUpdates extends StatelessWidget {
  const _StudentSecondaryUpdates({
    required this.schedules,
    required this.announcements,
  });

  final List<ScheduleSummary> schedules;
  final List<AnnouncementSummary> announcements;

  @override
  Widget build(BuildContext context) {
    final scheduleCount = schedules.length;
    final announcementCount = announcements.length;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: const PageStorageKey<String>('student-secondary-updates'),
        leading: Icon(
          Icons.view_agenda_outlined,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: const Text(
          'Schedules & Announcements',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          '$scheduleCount schedule${scheduleCount == 1 ? '' : 's'} • '
          '$announcementCount announcement${announcementCount == 1 ? '' : 's'}',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SchedulesCard(schedules: schedules),
          const SizedBox(height: 12),
          _AnnouncementsCard(announcements: announcements),
        ],
      ),
    );
  }
}

class _SchedulesCard extends StatelessWidget {
  const _SchedulesCard({required this.schedules});

  final List<ScheduleSummary> schedules;

  @override
  Widget build(BuildContext context) {
    if (schedules.isEmpty) {
      return const _EmptyCard(
        title: 'Schedules',
        icon: Icons.schedule_outlined,
        message: 'No schedules are visible yet.',
      );
    }

    return _SectionCard(
      title: 'Schedules',
      icon: Icons.schedule_outlined,
      children: [
        for (final schedule in schedules) _ScheduleItem(schedule: schedule),
      ],
    );
  }
}

class _ScheduleItem extends StatelessWidget {
  const _ScheduleItem({required this.schedule});

  final ScheduleSummary schedule;

  @override
  Widget build(BuildContext context) {
    final days = schedule.days;
    final timeLabel =
        '${schedule.departureTimeLabel} - ${schedule.arrivalTimeLabel}';

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.green.shade50.withValues(alpha: 0.45),
          border: Border.all(color: Colors.green.shade100),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                schedule.scheduleName,
                softWrap: true,
                overflow: TextOverflow.visible,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: _InfoChip(icon: Icons.access_time, label: timeLabel),
              ),
              const SizedBox(height: 6),
              _ScheduleDirectionLabel(label: schedule.tripDirectionLabel),
              if (schedule.routeName.isNotEmpty &&
                  schedule.routeName != 'No route assigned') ...[
                const SizedBox(height: 8),
                Text(
                  'Route: ${schedule.routeName}',
                  softWrap: true,
                  style: TextStyle(color: Colors.grey.shade700),
                ),
              ],
              const SizedBox(height: 8),
              if (days.isEmpty)
                Text(
                  'No days set',
                  style: TextStyle(color: Colors.grey.shade700),
                )
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final day in days)
                      Chip(
                        label: Text(day),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Chip(
      avatar: Icon(icon, size: 16),
      label: Text(label),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: EdgeInsets.zero,
    );
  }
}

class _ScheduleDirectionLabel extends StatelessWidget {
  const _ScheduleDirectionLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.swap_vert, size: 16),
            const SizedBox(width: 8),
            Expanded(child: Text(label)),
          ],
        ),
      ),
    );
  }
}

class _AnnouncementsCard extends StatelessWidget {
  const _AnnouncementsCard({required this.announcements});

  final List<AnnouncementSummary> announcements;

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
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: TextStyle(
                color: Colors.grey.shade700,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(value.isEmpty ? 'N/A' : value)),
        ],
      ),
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
          final useStackedLayout = constraints.maxWidth < 420;

          final mainContent = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(
                subtitle,
                softWrap: true,
                style: TextStyle(color: Colors.grey.shade700),
              ),
            ],
          );

          if (trailing.isEmpty) {
            return mainContent;
          }

          if (useStackedLayout) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                mainContent,
                const SizedBox(height: 6),
                Text(
                  trailing,
                  softWrap: true,
                  style: TextStyle(
                    color: Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: mainContent),
              const SizedBox(width: 12),
              Flexible(
                flex: 0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 148),
                  child: Text(
                    trailing,
                    textAlign: TextAlign.end,
                    softWrap: true,
                    style: TextStyle(
                      color: Colors.grey.shade700,
                      fontWeight: FontWeight.w600,
                    ),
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

class _DashboardError extends StatelessWidget {
  const _DashboardError({required this.message, required this.onRetry});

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
              'Unable to load student dashboard.',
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

class StudentDashboardException implements Exception {
  const StudentDashboardException(this.message);

  final String message;

  @override
  String toString() => message;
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

DateTime? _dateTimeOrNull(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : DateTime.tryParse(text);
}

double? _double(Object? value) {
  if (value == null) {
    return null;
  }

  if (value is num) {
    return value.toDouble();
  }

  return double.tryParse(value.toString());
}

String _friendlyActionError(Object exception) {
  final message = exception.toString().replaceFirst('Exception: ', '').trim();

  if (message.isEmpty) {
    return 'Unable to finish this action. Please check your location and try again.';
  }

  final normalized = message.toLowerCase();
  if (normalized.contains('location') ||
      normalized.contains('permission') ||
      normalized.contains('gps') ||
      normalized.contains('position')) {
    return message;
  }

  return 'Unable to finish this action. Please check your location and try again.';
}

bool _isGenericStudentStatusMessage(String statusMessage) {
  final message = statusMessage.trim().toLowerCase();
  return message == 'student mobile dashboard data is available.' ||
      message == 'student waiting-state status is available.';
}

const _activeTripRequiredMessage =
    'Wait Request and I\'m Here are available only while this bus has an active trip.';

String _readableDateTime(Object? value, {String fallback = ''}) {
  final text = value?.toString().trim() ?? '';
  if (text.isEmpty) {
    return fallback;
  }

  final parsed = DateTime.tryParse(text);
  if (parsed == null) {
    return text;
  }

  final local = parsed.toLocal();
  const months = <String>[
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
  final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  final period = local.hour >= 12 ? 'PM' : 'AM';

  return '${months[local.month - 1]} ${local.day}, ${local.year} '
      '$hour12:$minute $period';
}

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' as firebase_auth;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../../shared/live_location_snapshot_order.dart';
import '../../shared/widgets/utility_app_bar_accent.dart';
import 'student_bus_selection_controller.dart';

class StudentLiveTrackingPreview extends StatefulWidget {
  const StudentLiveTrackingPreview({
    super.key,
    required this.session,
    required this.barangayId,
    required this.selectedBusId,
    required this.hasActiveTrip,
    this.showEtaPanel = false,
    this.compact = true,
    this.fallbackBusName,
    this.fallbackRouteName,
    this.fallbackDriverName,
    this.showDriverInSummary = false,
    this.reconnectRevision = 0,
    this.routeMap,
    this.activePickupPointId,
    this.activePickupPointLatitude,
    this.activePickupPointLongitude,
    this.latestBoardingPickupPointId,
    this.latestBoardingPickupPointLatitude,
    this.latestBoardingPickupPointLongitude,
    this.pickupPoints = const <PickupPointMapData>[],
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final int? barangayId;
  final int selectedBusId;
  final bool hasActiveTrip;
  final bool showEtaPanel;
  final bool compact;
  final String? fallbackBusName;
  final String? fallbackRouteName;
  final String? fallbackDriverName;
  final bool showDriverInSummary;
  final int reconnectRevision;
  final RouteMapData? routeMap;
  final int? activePickupPointId;
  final double? activePickupPointLatitude;
  final double? activePickupPointLongitude;
  final int? latestBoardingPickupPointId;
  final double? latestBoardingPickupPointLatitude;
  final double? latestBoardingPickupPointLongitude;
  final List<PickupPointMapData> pickupPoints;
  final ApiClient apiClient;

  @override
  State<StudentLiveTrackingPreview> createState() =>
      _StudentLiveTrackingPreviewState();
}

class _StudentLiveTrackingPreviewState
    extends State<StudentLiveTrackingPreview> {
  FirebaseFirestore? _firestore;
  Stream<DocumentSnapshot<Map<String, dynamic>>>? _liveStream;
  String? _liveStreamKey;
  bool _isConnecting = false;
  bool _hasConnectionError = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    if (widget.hasActiveTrip) {
      unawaited(_connectFirebaseIfNeeded());
    }
  }

  @override
  void didUpdateWidget(StudentLiveTrackingPreview oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.selectedBusId != widget.selectedBusId ||
        oldWidget.barangayId != widget.barangayId ||
        oldWidget.hasActiveTrip != widget.hasActiveTrip) {
      setState(() {
        _message = _firestore == null ? null : _message;
        _syncLiveStream();
      });

      if (widget.hasActiveTrip && _firestore == null) {
        unawaited(_connectFirebaseIfNeeded());
      }
    } else if (oldWidget.reconnectRevision != widget.reconnectRevision) {
      unawaited(_reconnectFirebase());
    }
  }

  Future<void> _reconnectFirebase() async {
    if (!widget.hasActiveTrip || _isConnecting || widget.barangayId == null) {
      return;
    }

    setState(() {
      _message = 'Refreshing live tracking...';
      _hasConnectionError = false;
    });

    await _connectFirebaseIfNeeded(forceReconnect: true);
  }

  Future<void> _connectFirebaseIfNeeded({bool forceReconnect = false}) async {
    if (!widget.hasActiveTrip) {
      return;
    }

    if (_firestore != null && !forceReconnect) {
      setState(_syncLiveStream);
      return;
    }

    if (_isConnecting || widget.barangayId == null) {
      return;
    }

    setState(() {
      _isConnecting = true;
      _message = 'Connecting to live tracking...';
    });

    try {
      final response = await widget.apiClient.post(
        '/firebase/custom-token',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw StudentLiveTrackingException(response.message);
      }

      final token = _string(response.body['custom_token']);
      final config = _asMap(response.body['firebase']);
      final options = _firebaseOptionsFromConfig(config);

      if (token.isEmpty) {
        throw const StudentLiveTrackingException(
          'Live tracking access is not available right now.',
        );
      }

      final app = await _firebaseApp(options);
      await firebase_auth.FirebaseAuth.instanceFor(
        app: app,
      ).signInWithCustomToken(token);

      if (!mounted) {
        return;
      }

      setState(() {
        _firestore = FirebaseFirestore.instanceFor(app: app);
        _liveStream = null;
        _liveStreamKey = null;
        _syncLiveStream();
        _message = null;
        _hasConnectionError = false;
      });
    } on StudentLiveTrackingException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() {
        _message = exception.message;
        _hasConnectionError = true;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _message = 'Live tracking failed to connect.';
        _hasConnectionError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _isConnecting = false);
      }
    }
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>>? _liveBusStream() {
    return _liveStream;
  }

  void _syncLiveStream() {
    final firestore = _firestore;
    final barangayId = widget.barangayId;

    if (!widget.hasActiveTrip || firestore == null || barangayId == null) {
      _liveStream = null;
      _liveStreamKey = null;
      return;
    }

    final nextKey = '$barangayId:${widget.selectedBusId}';
    if (_liveStreamKey == nextKey && _liveStream != null) {
      return;
    }

    _liveStreamKey = nextKey;
    _liveStream = firestore
        .collection('barangays')
        .doc(barangayId.toString())
        .collection('live_buses')
        .doc(widget.selectedBusId.toString())
        .snapshots();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.hasActiveTrip) {
      return const _EmptyState(
        icon: Icons.directions_bus_outlined,
        title: 'No active trip',
        message:
            'The saved route remains available. Live Bus location and ETA will appear after the Driver starts the Trip.',
      );
    }

    final message = _message;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (message != null && !_isConnecting) ...[
          _StatusBanner(
            icon: _firestore == null
                ? Icons.info_outline
                : Icons.check_circle_outline,
            message: message,
            color: _firestore == null ? Colors.orange : Colors.green,
          ),
          const SizedBox(height: 12),
        ],
        if (_hasConnectionError && !_isConnecting) ...[
          OutlinedButton.icon(
            onPressed: () => _connectFirebaseIfNeeded(),
            icon: const Icon(Icons.refresh),
            label: const Text('Retry Live Tracking'),
          ),
          const SizedBox(height: 12),
        ],
        if (_isConnecting && _liveBusStream() != null) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 12),
        ],
        _LiveBusDocumentView(
          stream: _liveBusStream(),
          compact: widget.compact,
          showEtaPanel: widget.showEtaPanel,
          fallbackBusName: widget.fallbackBusName,
          fallbackRouteName: widget.fallbackRouteName,
          fallbackDriverName: widget.fallbackDriverName,
          showDriverInSummary: widget.showDriverInSummary,
          routeMap: widget.routeMap,
          activePickupPointId: widget.activePickupPointId,
          activePickupPointLatitude: widget.activePickupPointLatitude,
          activePickupPointLongitude: widget.activePickupPointLongitude,
          latestBoardingPickupPointId: widget.latestBoardingPickupPointId,
          latestBoardingPickupPointLatitude:
              widget.latestBoardingPickupPointLatitude,
          latestBoardingPickupPointLongitude:
              widget.latestBoardingPickupPointLongitude,
          pickupPoints: widget.pickupPoints,
        ),
      ],
    );
  }
}

class StudentLiveTrackingScreen extends StatefulWidget {
  const StudentLiveTrackingScreen({
    super.key,
    required this.session,
    this.apiClient = const ApiClient(),
    this.busSelection,
  });

  final AuthSessionData session;
  final ApiClient apiClient;
  final StudentBusSelectionController? busSelection;

  @override
  State<StudentLiveTrackingScreen> createState() =>
      _StudentLiveTrackingScreenState();
}

class _StudentLiveTrackingScreenState extends State<StudentLiveTrackingScreen> {
  LiveTrackingContext? _trackingContext;
  LiveTrackingRouteDetail? _routeDetail;
  FirebaseFirestore? _firestore;
  Stream<DocumentSnapshot<Map<String, dynamic>>>? _liveStream;
  String? _liveStreamKey;
  int? _selectedBusId;
  bool _isLoadingContext = true;
  bool _isRefreshingContext = false;
  bool _isConnectingFirebase = false;
  bool _isLoadingRouteDetail = false;
  bool _hasFirebaseConnectionError = false;
  String? _errorMessage;
  String? _firebaseMessage;
  String? _routeDetailError;

  @override
  void initState() {
    super.initState();
    _selectedBusId = widget.busSelection?.value;
    widget.busSelection?.addListener(_handleSharedBusSelection);
    _loadContext();
  }

  @override
  void dispose() {
    widget.busSelection?.removeListener(_handleSharedBusSelection);
    super.dispose();
  }

  Future<void> _loadContext({bool isRefresh = false}) async {
    setState(() {
      _isLoadingContext = !isRefresh;
      _isRefreshingContext = isRefresh;
      _errorMessage = null;
      if (isRefresh) {
        _firebaseMessage = null;
      }
    });

    try {
      final response = await widget.apiClient.get(
        '/student/dashboard',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw StudentLiveTrackingException(response.message);
      }

      final context = LiveTrackingContext.fromJson(response.body);

      if (!mounted) {
        return;
      }

      setState(() {
        _trackingContext = context;
        if (!context.buses.any((bus) => bus.id == _selectedBusId)) {
          _selectedBusId =
              context.buses.any((bus) => bus.id == context.selectedBusId)
              ? context.selectedBusId
              : null;
        }
        _syncLiveStream();
      });
      if (widget.busSelection?.value != _selectedBusId) {
        widget.busSelection?.value = _selectedBusId;
      }
      if (_selectedBusId != null) {
        unawaited(_connectFirebaseIfNeeded());
        unawaited(_loadRouteDetail(_selectedBusId!));
      }
    } on StudentLiveTrackingException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() => _errorMessage = exception.message);
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage = 'Unable to load live tracking details right now.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingContext = false;
          _isRefreshingContext = false;
        });
      }
    }
  }

  Future<void> _connectFirebaseIfNeeded() async {
    if (_firestore != null || _isConnectingFirebase) {
      return;
    }

    setState(() {
      _isConnectingFirebase = true;
      _firebaseMessage = 'Connecting to live tracking...';
      _hasFirebaseConnectionError = false;
    });

    try {
      final response = await widget.apiClient.post(
        '/firebase/custom-token',
        token: widget.session.token,
      );

      if (!response.isOk) {
        throw StudentLiveTrackingException(response.message);
      }

      final token = _string(response.body['custom_token']);
      final config = _asMap(response.body['firebase']);
      final options = _firebaseOptionsFromConfig(config);

      if (token.isEmpty) {
        throw const StudentLiveTrackingException(
          'Live tracking access is not available right now.',
        );
      }

      final app = await _firebaseApp(options);
      await firebase_auth.FirebaseAuth.instanceFor(
        app: app,
      ).signInWithCustomToken(token);

      if (!mounted) {
        return;
      }

      setState(() {
        _firestore = FirebaseFirestore.instanceFor(app: app);
        _syncLiveStream();
        _firebaseMessage = null;
        _hasFirebaseConnectionError = false;
      });
    } on StudentLiveTrackingException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() {
        _firebaseMessage = exception.message;
        _hasFirebaseConnectionError = true;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _firebaseMessage = 'Live tracking failed to connect.';
        _hasFirebaseConnectionError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _isConnectingFirebase = false);
      }
    }
  }

  Future<void> _loadRouteDetail(int busId) async {
    setState(() {
      _isLoadingRouteDetail = true;
      _routeDetailError = null;
    });

    try {
      final response = await widget.apiClient.get(
        '/student/buses/$busId/route-detail',
        token: widget.session.token,
      );
      if (!response.isOk) {
        throw StudentLiveTrackingException(response.message);
      }

      final detail = LiveTrackingRouteDetail.fromJson(response.body);
      if (!mounted || _selectedBusId != busId) {
        return;
      }
      setState(() => _routeDetail = detail);
    } on StudentLiveTrackingException catch (exception) {
      if (mounted && _selectedBusId == busId) {
        setState(() => _routeDetailError = exception.message);
      }
    } catch (_) {
      if (mounted && _selectedBusId == busId) {
        setState(() {
          _routeDetailError =
              'Route, pickup points, and ETA are unavailable right now.';
        });
      }
    } finally {
      if (mounted && _selectedBusId == busId) {
        setState(() => _isLoadingRouteDetail = false);
      }
    }
  }

  Future<void> _retryLiveTracking() async {
    if (_isConnectingFirebase) {
      return;
    }

    setState(() {
      _firestore = null;
      _liveStream = null;
      _liveStreamKey = null;
      _firebaseMessage = null;
      _hasFirebaseConnectionError = false;
    });
    await _loadContext(isRefresh: true);
    if (mounted && _selectedBusId != null) {
      await _connectFirebaseIfNeeded();
    }
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>>? _liveBusStream() {
    return _liveStream;
  }

  void _syncLiveStream() {
    final context = _trackingContext;
    final selectedBusId = _selectedBusId;
    final firestore = _firestore;
    final selectedBus = context?.busById(selectedBusId);

    if (context == null ||
        selectedBusId == null ||
        selectedBus?.hasActiveTrip != true ||
        firestore == null ||
        context.barangayId == null) {
      _liveStream = null;
      _liveStreamKey = null;
      return;
    }

    final nextKey = '${context.barangayId}:$selectedBusId';
    if (_liveStreamKey == nextKey && _liveStream != null) {
      return;
    }

    _liveStreamKey = nextKey;
    _liveStream = firestore
        .collection('barangays')
        .doc(context.barangayId.toString())
        .collection('live_buses')
        .doc(selectedBusId.toString())
        .snapshots();
  }

  void _handleBusChanged(int? busId) {
    setState(() {
      _selectedBusId = busId;
      _firebaseMessage = null;
      _syncLiveStream();
      _routeDetail = null;
      _routeDetailError = null;
    });

    if (widget.busSelection?.value != busId) {
      widget.busSelection?.value = busId;
    }

    if (busId != null) {
      unawaited(_connectFirebaseIfNeeded());
      unawaited(_loadRouteDetail(busId));
    }

    if (widget.busSelection == null) {
      unawaited(_syncStandaloneSelectedBus(busId));
    }
  }

  Future<void> _syncStandaloneSelectedBus(int? busId) async {
    try {
      await widget.apiClient.put(
        '/student/selected-bus',
        token: widget.session.token,
        body: {'bus_id': busId},
      );
    } catch (_) {
      // The focused shell synchronizes through Home. Standalone tracking keeps
      // viewing available and will retry when the user changes the Bus again.
    }
  }

  void _handleSharedBusSelection() {
    final busId = widget.busSelection?.value;
    if (busId == _selectedBusId) {
      return;
    }

    final context = _trackingContext;
    if (busId != null &&
        context != null &&
        !context.buses.any((bus) => bus.id == busId)) {
      return;
    }

    _handleBusChanged(busId);
  }

  @override
  Widget build(BuildContext context) {
    final trackingContext = _trackingContext;
    final selectedBus = trackingContext?.busById(_selectedBusId);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Live Tracking'),
        bottom: utilityAppBarAccent,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _isLoadingContext || _isRefreshingContext
                ? null
                : () => _loadContext(isRefresh: true),
            icon: UtilityRefreshIcon(isRefreshing: _isRefreshingContext),
          ),
        ],
      ),
      body: SafeArea(
        child: _isLoadingContext
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: () => _loadContext(isRefresh: true),
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Text(
                      'Select a bus to watch its live location and trip status.',
                      style: TextStyle(color: Colors.grey.shade700),
                    ),
                    const SizedBox(height: 20),
                    if (_errorMessage != null)
                      _TrackingRecoveryState(
                        icon: Icons.error_outline,
                        title: 'Unable to load tracking details',
                        message: _errorMessage!,
                        onRetry: _retryLiveTracking,
                      )
                    else if (trackingContext == null)
                      _EmptyState(
                        icon: Icons.map_outlined,
                        title: 'Live tracking is unavailable',
                        message: 'Try refreshing in a moment.',
                        actionLabel: 'Retry',
                        onAction: _retryLiveTracking,
                      )
                    else ...[
                      _BusPickerCard(
                        buses: trackingContext.buses,
                        selectedBusId: _selectedBusId,
                        onChanged: _handleBusChanged,
                      ),
                      const SizedBox(height: 16),
                      if (trackingContext.buses.isEmpty)
                        const _EmptyState(
                          icon: Icons.directions_bus_outlined,
                          title: 'No available buses',
                          message:
                              'Live tracking appears after your barangay has an available bus.',
                        )
                      else if (_selectedBusId == null)
                        const _EmptyState(
                          icon: Icons.touch_app_outlined,
                          title: 'Select Bus',
                          message: 'Choose a bus first to start live tracking.',
                        )
                      else if (trackingContext.barangayId == null)
                        const _EmptyState(
                          icon: Icons.location_city_outlined,
                          title: 'Barangay context missing',
                          message:
                              'Live tracking needs your barangay assignment.',
                        )
                      else if (selectedBus?.hasActiveTrip == false)
                        const _EmptyState(
                          icon: Icons.directions_bus_outlined,
                          title: 'No active trip',
                          message:
                              'This bus is available for selection, but its Driver has not started a trip yet. Pull down or tap Refresh after the trip starts.',
                        )
                      else ...[
                        if (_firebaseMessage != null && !_isConnectingFirebase)
                          _StatusBanner(
                            icon: _firestore == null
                                ? Icons.info_outline
                                : Icons.check_circle_outline,
                            message: _firebaseMessage!,
                            color: _firestore == null
                                ? Colors.orange
                                : Colors.green,
                          ),
                        if (_hasFirebaseConnectionError &&
                            !_isConnectingFirebase) ...[
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: _retryLiveTracking,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry Live Tracking'),
                          ),
                        ],
                        if (_isConnectingFirebase && _liveBusStream() != null)
                          const Padding(
                            padding: EdgeInsets.only(top: 12),
                            child: LinearProgressIndicator(),
                          ),
                        if (_isLoadingRouteDetail)
                          const Padding(
                            padding: EdgeInsets.only(top: 12),
                            child: LinearProgressIndicator(),
                          ),
                        if (_routeDetailError != null) ...[
                          const SizedBox(height: 12),
                          _StatusBanner(
                            icon: Icons.route_outlined,
                            message: _routeDetailError!,
                            color: Colors.orange,
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: selectedBus == null
                                  ? null
                                  : () => _loadRouteDetail(selectedBus.id),
                              icon: const Icon(Icons.refresh),
                              label: const Text('Retry Route Details'),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        _LiveBusDocumentView(
                          stream: _liveBusStream(),
                          showEtaPanel: true,
                          fallbackBusName: selectedBus?.busName,
                          fallbackRouteName:
                              _routeDetail?.routeName ?? selectedBus?.routeName,
                          fallbackDriverName: selectedBus?.driverName,
                          routeMap:
                              _routeDetail?.routeMap ?? selectedBus?.routeMap,
                          activePickupPointId:
                              trackingContext.activePickupPointId,
                          activePickupPointLatitude:
                              trackingContext.activePickupPointLatitude,
                          activePickupPointLongitude:
                              trackingContext.activePickupPointLongitude,
                          pickupPoints:
                              _routeDetail?.pickupPoints ??
                              const <PickupPointMapData>[],
                          onRetry: _retryLiveTracking,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}

class _BusPickerCard extends StatelessWidget {
  const _BusPickerCard({
    required this.buses,
    required this.selectedBusId,
    required this.onChanged,
  });

  final List<LiveTrackingBus> buses;
  final int? selectedBusId;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    LiveTrackingBus? selectedBus;
    for (final bus in buses) {
      if (bus.id == selectedBusId) {
        selectedBus = bus;
        break;
      }
    }

    return _SectionCard(
      title: 'Available Buses',
      icon: Icons.directions_bus_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButtonFormField<int?>(
            key: ValueKey<int?>(selectedBusId),
            initialValue: selectedBusId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Available Buses',
              prefixIcon: Icon(Icons.directions_bus_outlined),
            ),
            hint: const Text('Select Bus'),
            items: [
              const DropdownMenuItem<int?>(
                value: null,
                child: Text('Select Bus'),
              ),
              for (final bus in buses)
                DropdownMenuItem<int?>(
                  value: bus.id,
                  child: Text(
                    '${bus.busName} - Route: ${bus.routeName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: onChanged,
          ),
          if (selectedBus != null &&
              _isUsefulDetail(selectedBus.driverName)) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(
                  Icons.person_outline,
                  size: 20,
                  color: Color(0xFF146236),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Driver: ${selectedBus.driverName}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LiveBusDocumentView extends StatefulWidget {
  const _LiveBusDocumentView({
    required this.stream,
    this.compact = false,
    this.showEtaPanel = false,
    this.fallbackBusName,
    this.fallbackRouteName,
    this.fallbackDriverName,
    this.showDriverInSummary = false,
    this.routeMap,
    this.activePickupPointId,
    this.activePickupPointLatitude,
    this.activePickupPointLongitude,
    this.latestBoardingPickupPointId,
    this.latestBoardingPickupPointLatitude,
    this.latestBoardingPickupPointLongitude,
    this.pickupPoints = const <PickupPointMapData>[],
    this.onRetry,
  });

  final Stream<DocumentSnapshot<Map<String, dynamic>>>? stream;
  final bool compact;
  final bool showEtaPanel;
  final String? fallbackBusName;
  final String? fallbackRouteName;
  final String? fallbackDriverName;
  final bool showDriverInSummary;
  final RouteMapData? routeMap;
  final int? activePickupPointId;
  final double? activePickupPointLatitude;
  final double? activePickupPointLongitude;
  final int? latestBoardingPickupPointId;
  final double? latestBoardingPickupPointLatitude;
  final double? latestBoardingPickupPointLongitude;
  final List<PickupPointMapData> pickupPoints;
  final VoidCallback? onRetry;

  @override
  State<_LiveBusDocumentView> createState() => _LiveBusDocumentViewState();
}

class _LiveBusDocumentViewState extends State<_LiveBusDocumentView> {
  LiveBusSnapshot? _lastData;
  Timer? _freshnessTimer;
  Timer? _connectionWaitTimer;
  bool _connectionWaitTimedOut = false;

  @override
  void initState() {
    super.initState();
    _startConnectionWaitTimer();
    _freshnessTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted && _lastData != null) {
        setState(() {});
      }
    });
  }

  @override
  void didUpdateWidget(_LiveBusDocumentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stream != widget.stream) {
      _lastData = null;
      _startConnectionWaitTimer();
    }
  }

  void _startConnectionWaitTimer() {
    _connectionWaitTimer?.cancel();
    _connectionWaitTimedOut = false;
    if (widget.stream == null) {
      return;
    }

    _connectionWaitTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) {
        setState(() => _connectionWaitTimedOut = true);
      }
    });
  }

  @override
  void dispose() {
    _freshnessTimer?.cancel();
    _connectionWaitTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final liveStream = widget.stream;
    if (liveStream == null) {
      return _EmptyState(
        icon: Icons.cloud_sync_outlined,
        title: 'Connecting to live tracking',
        message: 'Please wait while the bus location feed opens.',
        actionLabel: widget.onRetry == null ? null : 'Retry',
        onAction: widget.onRetry,
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: liveStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _TrackingRecoveryState(
            icon: Icons.cloud_off_outlined,
            title: 'Live location unavailable',
            message:
                'Check your internet connection, then try opening the location feed again.',
            onRetry: widget.onRetry,
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          final lastData = _lastData;
          if (lastData != null) {
            return _LiveBusCard(
              data: lastData,
              compact: widget.compact,
              showDriverInSummary: widget.showDriverInSummary,
              showEtaPanel: widget.showEtaPanel,
              routeMap: widget.routeMap,
              activePickupPointId: widget.activePickupPointId,
              activePickupPointLatitude: widget.activePickupPointLatitude,
              activePickupPointLongitude: widget.activePickupPointLongitude,
              latestBoardingPickupPointId: widget.latestBoardingPickupPointId,
              latestBoardingPickupPointLatitude:
                  widget.latestBoardingPickupPointLatitude,
              latestBoardingPickupPointLongitude:
                  widget.latestBoardingPickupPointLongitude,
              pickupPoints: widget.pickupPoints,
            );
          }

          if (_connectionWaitTimedOut) {
            return _EmptyState(
              icon: Icons.location_off_outlined,
              title: 'No live update for this bus',
              message:
                  'The Driver may not have an active trip yet. Check again after the trip starts.',
              actionLabel: widget.onRetry == null ? null : 'Check Again',
              onAction: widget.onRetry,
            );
          }

          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            ),
          );
        }

        _connectionWaitTimer?.cancel();

        final document = snapshot.data;
        if (document == null || !document.exists || document.data() == null) {
          return _EmptyState(
            icon: Icons.location_off_outlined,
            title: 'No live location yet for this bus',
            message:
                'Location will appear after the assigned Driver starts sending updates for an active trip.',
            actionLabel: widget.onRetry == null ? null : 'Check Again',
            onAction: widget.onRetry,
          );
        }

        final liveData = LiveBusSnapshot.fromJson(
          document.data()!,
          fallbackBusName: widget.fallbackBusName,
          fallbackRouteName: widget.fallbackRouteName,
          fallbackDriverName: widget.fallbackDriverName,
        );

        if (!liveData.hasActiveTrip) {
          _lastData = null;
          return _EmptyState(
            icon: Icons.directions_bus_outlined,
            title: 'No active trip',
            message:
                'The saved route remains available. Live Bus location and ETA will appear after the Driver starts the Trip.',
            actionLabel: widget.onRetry == null ? null : 'Refresh',
            onAction: widget.onRetry,
          );
        }

        final lastData = _lastData;
        if (lastData != null &&
            !shouldAcceptLiveLocationSnapshot(
              incomingTimestamp: liveData.lastLocationTimestamp,
              lastAcceptedTimestamp: lastData.lastLocationTimestamp,
            )) {
          return _LiveBusCard(
            data: lastData,
            compact: widget.compact,
            showDriverInSummary: widget.showDriverInSummary,
            showEtaPanel: widget.showEtaPanel,
            routeMap: widget.routeMap,
            activePickupPointId: widget.activePickupPointId,
            activePickupPointLatitude: widget.activePickupPointLatitude,
            activePickupPointLongitude: widget.activePickupPointLongitude,
            latestBoardingPickupPointId: widget.latestBoardingPickupPointId,
            latestBoardingPickupPointLatitude:
                widget.latestBoardingPickupPointLatitude,
            latestBoardingPickupPointLongitude:
                widget.latestBoardingPickupPointLongitude,
            pickupPoints: widget.pickupPoints,
          );
        }
        _lastData = liveData;

        return _LiveBusCard(
          data: liveData,
          compact: widget.compact,
          showDriverInSummary: widget.showDriverInSummary,
          showEtaPanel: widget.showEtaPanel,
          routeMap: widget.routeMap,
          activePickupPointId: widget.activePickupPointId,
          activePickupPointLatitude: widget.activePickupPointLatitude,
          activePickupPointLongitude: widget.activePickupPointLongitude,
          latestBoardingPickupPointId: widget.latestBoardingPickupPointId,
          latestBoardingPickupPointLatitude:
              widget.latestBoardingPickupPointLatitude,
          latestBoardingPickupPointLongitude:
              widget.latestBoardingPickupPointLongitude,
          pickupPoints: widget.pickupPoints,
        );
      },
    );
  }
}

class _LiveBusCard extends StatelessWidget {
  const _LiveBusCard({
    required this.data,
    this.compact = false,
    this.showEtaPanel = false,
    this.showDriverInSummary = false,
    this.routeMap,
    this.activePickupPointId,
    this.activePickupPointLatitude,
    this.activePickupPointLongitude,
    this.latestBoardingPickupPointId,
    this.latestBoardingPickupPointLatitude,
    this.latestBoardingPickupPointLongitude,
    this.pickupPoints = const <PickupPointMapData>[],
  });

  final LiveBusSnapshot data;
  final bool compact;
  final bool showEtaPanel;
  final bool showDriverInSummary;
  final RouteMapData? routeMap;
  final int? activePickupPointId;
  final double? activePickupPointLatitude;
  final double? activePickupPointLongitude;
  final int? latestBoardingPickupPointId;
  final double? latestBoardingPickupPointLatitude;
  final double? latestBoardingPickupPointLongitude;
  final List<PickupPointMapData> pickupPoints;

  @override
  Widget build(BuildContext context) {
    final freshness = data.freshness;
    final MaterialColor freshnessColor = switch (freshness) {
      LocationFreshness.fresh => Colors.green,
      LocationFreshness.delayed => Colors.blue,
      LocationFreshness.stale => Colors.orange,
      LocationFreshness.veryStale => Colors.red,
      LocationFreshness.unavailable => Colors.blueGrey,
    };
    final freshnessMessage = switch (freshness) {
      LocationFreshness.fresh => 'Live location',
      LocationFreshness.delayed =>
        'Updating slowly — the last location is 20–60 seconds old.',
      LocationFreshness.stale =>
        'Last known location — no update for more than 1 minute.',
      LocationFreshness.veryStale =>
        'Very stale — no location update for more than 5 minutes. Showing the last known location.',
      LocationFreshness.unavailable => 'Location timestamp unavailable.',
    };
    final visibleSummary = <Widget>[
      _OperationalStatusPanel(status: data.tripStatus),
      const SizedBox(height: 12),
      if (!data.hasLocation)
        _DetailRow(
          label: 'Location',
          value: data.isTripEnded
              ? 'No location recorded for this trip'
              : 'Waiting for live location',
        ),
      if (_isUsefulDetail(data.lastLocationAt))
        _DetailRow(label: 'Last Updated', value: data.lastLocationAt),
    ];
    final locationDetails = <Widget>[
      if (_isUsefulDetail(data.driverName) && (showDriverInSummary || !compact))
        _LocationDetailRow(label: 'Driver', value: data.driverName),
      if (_isUsefulDetail(data.routeName))
        _LocationDetailRow(label: 'Route', value: data.routeName),
      if (_isUsefulDetail(data.tripStatus))
        _LocationDetailRow(label: 'Trip', value: data.tripStatus),
      if (_isUsefulDetail(data.tripDirection))
        _LocationDetailRow(label: 'Direction', value: data.tripDirection),
      if (_isUsefulDetail(data.speed))
        _LocationDetailRow(label: 'Speed', value: data.speed),
      _LocationDetailRow(label: 'Latitude', value: data.latitude),
      _LocationDetailRow(label: 'Longitude', value: data.longitude),
      _LocationDetailRow(label: 'Last Synced', value: data.lastSyncedAt),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact &&
            ((data.isTripEnded && data.hasLocation) ||
                (data.hasActiveTrip &&
                    freshness != LocationFreshness.fresh))) ...[
          _StatusBanner(
            icon: data.isTripEnded
                ? Icons.flag_outlined
                : freshness == LocationFreshness.fresh
                ? Icons.check_circle_outline
                : Icons.history_toggle_off_outlined,
            message: data.isTripEnded
                ? 'This trip has ended. The map shows the last location received from the server.'
                : freshnessMessage,
            color: data.isTripEnded ? Colors.blueGrey : freshnessColor,
          ),
          const SizedBox(height: 16),
        ],
        _LiveMapPanel(
          data: data,
          compact: compact,
          showEtaPanel: showEtaPanel,
          routeMap: routeMap,
          activePickupPointId: activePickupPointId,
          activePickupPointLatitude: activePickupPointLatitude,
          activePickupPointLongitude: activePickupPointLongitude,
          latestBoardingPickupPointId: latestBoardingPickupPointId,
          latestBoardingPickupPointLatitude: latestBoardingPickupPointLatitude,
          latestBoardingPickupPointLongitude:
              latestBoardingPickupPointLongitude,
          pickupPoints: pickupPoints,
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: Colors.white,
            border: Border.all(color: Colors.green.shade100),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    data.hasLocation
                        ? Icons.my_location_outlined
                        : Icons.location_searching_outlined,
                    color: const Color(0xFF146236),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      data.hasLocation
                          ? 'Live Location'
                          : data.isTripEnded
                          ? 'Trip Summary'
                          : 'Waiting for GPS',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ...visibleSummary,
              if (locationDetails.isNotEmpty)
                Theme(
                  data: Theme.of(
                    context,
                  ).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    key: const PageStorageKey<String>('live-location-details'),
                    dense: true,
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 4),
                    title: const Text('View location details'),
                    children: locationDetails,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LiveMapPanel extends StatefulWidget {
  const _LiveMapPanel({
    required this.data,
    this.compact = false,
    this.showEtaPanel = false,
    this.routeMap,
    this.activePickupPointId,
    this.activePickupPointLatitude,
    this.activePickupPointLongitude,
    this.latestBoardingPickupPointId,
    this.latestBoardingPickupPointLatitude,
    this.latestBoardingPickupPointLongitude,
    this.pickupPoints = const <PickupPointMapData>[],
  });

  final LiveBusSnapshot data;
  final bool compact;
  final bool showEtaPanel;
  final RouteMapData? routeMap;
  final int? activePickupPointId;
  final double? activePickupPointLatitude;
  final double? activePickupPointLongitude;
  final int? latestBoardingPickupPointId;
  final double? latestBoardingPickupPointLatitude;
  final double? latestBoardingPickupPointLongitude;
  final List<PickupPointMapData> pickupPoints;

  @override
  State<_LiveMapPanel> createState() => _LiveMapPanelState();
}

class _LiveMapPanelState extends State<_LiveMapPanel>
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
  PickupPointMapData? _manualSelectedPickupPoint;
  late final AnimationController _busMarkerAnimationController;
  LatLng? _displayedBusPosition;
  LatLng? _animationStartPosition;
  LatLng? _animationTargetPosition;
  List<LatLng>? _animationPathPositions;
  List<double> _animationPathCumulativeDistances = const <double>[];
  double _animationPathTotalDistance = 0;

  @override
  void initState() {
    super.initState();
    _displayedBusPosition = widget.data.latLng;
    _busMarkerAnimationController = AnimationController(
      vsync: this,
      duration: _busMarkerAnimationDuration,
    )..addListener(_updateDisplayedBusPosition);
    unawaited(_loadMarkerIcons());
  }

  @override
  void didUpdateWidget(_LiveMapPanel oldWidget) {
    super.didUpdateWidget(oldWidget);

    final target = widget.data.latLng;
    if (target == null) {
      _busMarkerAnimationController.stop();
      _displayedBusPosition = null;
      return;
    }

    final current = _displayedBusPosition;
    if (current == null) {
      _displayedBusPosition = target;
      return;
    }

    final distanceMeters = _latLngDistanceMeters(current, target);
    if (distanceMeters <= _tinyMovementMeters) {
      return;
    }

    if (distanceMeters >= _maximumAnimatedMovementMeters) {
      _busMarkerAnimationController.stop();
      _displayedBusPosition = target;
      return;
    }

    final routeFollowPositions = _buildRoadFollowPositions(
      current,
      target,
      widget.data.tripDirectionValue,
      distanceMeters,
    );

    _animationStartPosition = current;
    _animationTargetPosition = target;
    _setAnimationPath(routeFollowPositions);
    _busMarkerAnimationController.forward(from: 0);
  }

  void _updateDisplayedBusPosition() {
    final start = _animationStartPosition;
    final target = _animationTargetPosition;
    if (!mounted || start == null || target == null) {
      return;
    }

    final progress = _busMarkerAnimationController.value;
    final pathPosition = _positionAlongAnimationPath(progress);
    setState(() {
      _displayedBusPosition =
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
      totalDistance += _latLngDistanceMeters(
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

    final routePoints = _routePoints();
    if (routePoints.length < 2) {
      return null;
    }

    final fromRoutePoint = _nearestRoutePoint(fromPosition, routePoints);
    final toRoutePoint = _nearestRoutePoint(toPosition, routePoints);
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

  List<LatLng> _routePoints() {
    final routeMap = widget.routeMap;
    final routePolylinePoints = routeMap?.polylinePoints ?? const <LatLng>[];
    if (routePolylinePoints.length >= 2) {
      return routePolylinePoints;
    }

    final routeStart = routeMap?.routeStartLatLng;
    final routeEnd = routeMap?.routeEndLatLng;
    if (routeStart != null && routeEnd != null) {
      return <LatLng>[routeStart, routeEnd];
    }

    return const <LatLng>[];
  }

  _MarkerRoutePoint? _nearestRoutePoint(
    LatLng position,
    List<LatLng> routePoints,
  ) {
    if (routePoints.isEmpty) {
      return null;
    }

    _MarkerRoutePoint? nearest;
    for (var index = 0; index < routePoints.length; index += 1) {
      final distanceMeters = _latLngDistanceMeters(
        position,
        routePoints[index],
      );
      if (nearest == null || distanceMeters < nearest.distanceMeters) {
        nearest = _MarkerRoutePoint(index, distanceMeters);
      }
    }

    return nearest;
  }

  List<LatLng> _normalizePathPositions(List<LatLng> positions) {
    final normalized = <LatLng>[];
    for (final position in positions) {
      final previous = normalized.isEmpty ? null : normalized.last;
      if (previous != null &&
          _latLngDistanceMeters(previous, position) <= 0.5) {
        continue;
      }
      normalized.add(position);
    }

    return normalized;
  }

  @override
  void dispose() {
    _busMarkerAnimationController.dispose();
    super.dispose();
  }

  Future<void> _loadMarkerIcons() async {
    final busIcon = await _createBusMarkerIcon();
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
      _busMarkerIcon = busIcon;
      _routeStartMarkerIcon = startIcon;
      _routeEndMarkerIcon = endIcon;
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final compact = widget.compact;
    final routeMap = widget.routeMap;
    final pickupPoints = widget.pickupPoints
        .where((pickupPoint) => pickupPoint.latLng != null)
        .toList(growable: false);
    final receivedPosition = data.latLng;
    final position = _displayedBusPosition ?? receivedPosition;
    final activeRequestPickupPoint = _pickupPointFromActiveWaitingState(
      pickupPoints,
      widget.activePickupPointId,
      widget.activePickupPointLatitude,
      widget.activePickupPointLongitude,
    );
    final latestBoardingPickupPoint = _pickupPointFromIdentifier(
      pickupPoints,
      widget.latestBoardingPickupPointId,
      widget.latestBoardingPickupPointLatitude,
      widget.latestBoardingPickupPointLongitude,
    );
    final selectedPickupPoint =
        _manualSelectedPickupPoint ??
        activeRequestPickupPoint ??
        latestBoardingPickupPoint;

    if (!data.hasActiveTrip && !data.isTripEnded) {
      return _LocationFallbackPanel(
        data: data,
        compact: compact,
        title: 'No active trip',
        message:
            'The live map will appear after the Driver starts an active trip.',
      );
    }

    if (position == null) {
      return _LocationFallbackPanel(
        data: data,
        compact: compact,
        message: data.isTripEnded
            ? 'This trip ended before a usable location was received.'
            : null,
      );
    }

    if (!_canRenderGoogleMap) {
      return _LocationFallbackPanel(
        data: data,
        compact: compact,
        message:
            'Map preview is available on Android after setup. Live location details are shown below.',
      );
    }

    final routePolylinePoints = routeMap?.polylinePoints ?? const <LatLng>[];
    final routeStart = routeMap?.routeStartLatLng;
    final routeEnd = routeMap?.routeEndLatLng;
    final fallbackRoutePoints = routeStart != null && routeEnd != null
        ? <LatLng>[routeStart, routeEnd]
        : const <LatLng>[];
    final routePoints = routePolylinePoints.length >= 2
        ? routePolylinePoints
        : fallbackRoutePoints;
    final eta = StudentEtaCalculator.calculate(
      busPosition: position,
      routePoints: routePoints,
      routeStart: routeStart,
      routeEnd: routeEnd,
      tripDirection: data.tripDirectionValue,
      speedKmh: data.speedKmh,
      pickupPoints: pickupPoints,
      selectedPickupPoint: selectedPickupPoint,
      activePickupPoint: activeRequestPickupPoint,
      latestBoardingPickupPoint: latestBoardingPickupPoint,
    );
    final visiblePoints = <LatLng>[
      position,
      ...routePoints,
      for (final pickupPoint in pickupPoints) pickupPoint.latLng!,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: compact ? 300 : 380,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GoogleMap(
                  initialCameraPosition: CameraPosition(
                    target: position,
                    zoom: 16,
                  ),
                  onMapCreated: (controller) {
                    unawaited(_fitLiveMapPoints(controller, visiblePoints));
                  },
                  markers: {
                    Marker(
                      markerId: const MarkerId('live_bus'),
                      position: position,
                      zIndexInt: 30,
                      alpha: data.isStale ? 0.5 : 1,
                      icon:
                          _busMarkerIcon ??
                          BitmapDescriptor.defaultMarkerWithHue(
                            BitmapDescriptor.hueOrange,
                          ),
                      infoWindow: InfoWindow(
                        title: data.busName,
                        snippet: data.tripStatus,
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
                            BitmapDescriptor.defaultMarkerWithHue(
                              BitmapDescriptor.hueBlue,
                            ),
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
                            BitmapDescriptor.defaultMarkerWithHue(
                              BitmapDescriptor.hueRed,
                            ),
                        infoWindow: const InfoWindow(title: 'Route End'),
                      ),
                    for (final pickupPoint in pickupPoints)
                      Marker(
                        markerId: MarkerId('pickup_${pickupPoint.id}'),
                        position: pickupPoint.latLng!,
                        zIndexInt: 20,
                        icon: BitmapDescriptor.defaultMarkerWithHue(
                          BitmapDescriptor.hueRed,
                        ),
                        onTap: () {
                          setState(() {
                            _manualSelectedPickupPoint = pickupPoint;
                          });
                        },
                        infoWindow: InfoWindow(
                          title: pickupPoint.name,
                          snippet: pickupPoint.mapDetailLabel,
                        ),
                      ),
                  },
                  circles: {
                    for (final pickupPoint in pickupPoints)
                      if (pickupPoint.radiusMeters != null &&
                          pickupPoint.radiusMeters! > 0)
                        Circle(
                          circleId: CircleId('pickup_radius_${pickupPoint.id}'),
                          center: pickupPoint.latLng!,
                          radius: pickupPoint.radiusMeters!,
                          strokeWidth: 2,
                          strokeColor: Colors.green.withValues(alpha: 0.55),
                          fillColor: Colors.green.withValues(alpha: 0.12),
                        ),
                  },
                  polylines: {
                    if (routePoints.length >= 2)
                      Polyline(
                        polylineId: const PolylineId('route_guide'),
                        points: routePoints,
                        color: const Color(0xFF0D6EFD),
                        width: 5,
                        geodesic: true,
                      ),
                  },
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
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 12,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white.withAlpha(238),
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: const [
                          BoxShadow(
                            blurRadius: 10,
                            offset: Offset(0, 2),
                            color: Color(0x22000000),
                          ),
                        ],
                      ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              data.isTripEnded
                                  ? Icons.flag_outlined
                                  : Icons.my_location_outlined,
                              size: 18,
                              color: data.isTripEnded
                                  ? Colors.blueGrey.shade700
                                  : data.isStale
                                  ? Colors.grey.shade700
                                  : const Color(0xFF146236),
                            ),
                            SizedBox(width: 6),
                            Text(
                              data.isTripEnded
                                  ? 'Trip ended • last known location'
                                  : data.isStale
                                  ? 'Showing last known location'
                                  : 'Bus location is updating',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (widget.showEtaPanel) ...[
          const SizedBox(height: 10),
          StudentEtaPanel(eta: eta),
        ],
      ],
    );
  }
}

PickupPointMapData? _pickupPointFromActiveWaitingState(
  List<PickupPointMapData> pickupPoints,
  int? pickupPointId,
  double? pickupPointLatitude,
  double? pickupPointLongitude,
) {
  if (pickupPointId != null) {
    for (final pickupPoint in pickupPoints) {
      if (pickupPoint.id == pickupPointId) {
        return pickupPoint;
      }
    }
  }

  if (pickupPointLatitude != null && pickupPointLongitude != null) {
    for (final pickupPoint in pickupPoints) {
      final lat = pickupPoint.latitude;
      final lng = pickupPoint.longitude;
      if (lat == null || lng == null) {
        continue;
      }

      if ((lat - pickupPointLatitude).abs() < 0.00001 &&
          (lng - pickupPointLongitude).abs() < 0.00001) {
        return pickupPoint;
      }
    }
  }

  return null;
}

PickupPointMapData? _pickupPointFromIdentifier(
  List<PickupPointMapData> pickupPoints,
  int? pickupPointId,
  double? pickupPointLatitude,
  double? pickupPointLongitude,
) {
  if (pickupPointId != null) {
    for (final pickupPoint in pickupPoints) {
      if (pickupPoint.id == pickupPointId) {
        return pickupPoint;
      }
    }
  }

  if (pickupPointLatitude != null && pickupPointLongitude != null) {
    for (final pickupPoint in pickupPoints) {
      final lat = pickupPoint.latitude;
      final lng = pickupPoint.longitude;
      if (lat == null || lng == null) {
        continue;
      }

      if ((lat - pickupPointLatitude).abs() < 0.00001 &&
          (lng - pickupPointLongitude).abs() < 0.00001) {
        return pickupPoint;
      }
    }
  }

  return null;
}

class StudentEtaPanel extends StatelessWidget {
  const StudentEtaPanel({super.key, required this.eta});

  final StudentEtaResult eta;

  @override
  Widget build(BuildContext context) {
    final statusColor = switch (eta.status) {
      StudentEtaStatus.savedTiming => Colors.green,
      StudentEtaStatus.estimated => Colors.grey,
      StudentEtaStatus.offRoute => Colors.red,
      StudentEtaStatus.unavailable => Colors.orange,
    };

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FBF9),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE1E8E3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.schedule_outlined,
                size: 18,
                color: Color(0xFF146236),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'ETA & Distance',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.shade50,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: statusColor.shade100),
                ),
                child: Text(
                  eta.statusLabel,
                  style: TextStyle(
                    color: statusColor.shade800,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _EtaMetricRow(
            label: 'Destination ETA',
            value: eta.destinationEtaLabel,
          ),
          _EtaMetricRow(
            label: 'Destination distance',
            value: eta.destinationDistanceLabel,
          ),
          const Divider(height: 16),
          _EtaMetricRow(label: 'Pickup ETA', value: eta.pickupEtaLabel),
          _EtaMetricRow(
            label: 'Pickup distance',
            value: eta.pickupDistanceLabel,
          ),
        ],
      ),
    );
  }
}

class _EtaMetricRow extends StatelessWidget {
  const _EtaMetricRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(
              label,
              style: TextStyle(
                color: Colors.grey.shade700,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

enum StudentEtaStatus { savedTiming, estimated, offRoute, unavailable }

class StudentEtaResult {
  const StudentEtaResult({
    required this.destinationEtaLabel,
    required this.destinationDistanceLabel,
    required this.pickupEtaLabel,
    required this.pickupDistanceLabel,
    required this.status,
  });

  final String destinationEtaLabel;
  final String destinationDistanceLabel;
  final String pickupEtaLabel;
  final String pickupDistanceLabel;
  final StudentEtaStatus status;

  String get statusLabel {
    return switch (status) {
      StudentEtaStatus.savedTiming => 'Using saved route timing',
      StudentEtaStatus.estimated => 'Estimated',
      StudentEtaStatus.offRoute => 'Bus off route',
      StudentEtaStatus.unavailable => 'ETA unavailable',
    };
  }

  static const unavailable = StudentEtaResult(
    destinationEtaLabel: 'ETA unavailable',
    destinationDistanceLabel: '-',
    pickupEtaLabel: 'Select pickup marker for ETA',
    pickupDistanceLabel: '-',
    status: StudentEtaStatus.unavailable,
  );
}

class StudentEtaCalculator {
  const StudentEtaCalculator._();

  static StudentEtaResult calculate({
    required LatLng busPosition,
    required List<LatLng> routePoints,
    required LatLng? routeStart,
    required LatLng? routeEnd,
    required String tripDirection,
    required double? speedKmh,
    required List<PickupPointMapData> pickupPoints,
    required PickupPointMapData? selectedPickupPoint,
    required PickupPointMapData? activePickupPoint,
    required PickupPointMapData? latestBoardingPickupPoint,
  }) {
    if (routePoints.length < 2) {
      return StudentEtaResult.unavailable;
    }

    final busSnap = _nearestSegment(busPosition, routePoints);
    if (busSnap.distanceMeters > 200) {
      return const StudentEtaResult(
        destinationEtaLabel: 'Bus off route',
        destinationDistanceLabel: 'More than 200 m from saved route',
        pickupEtaLabel: 'ETA unavailable',
        pickupDistanceLabel: 'More than 200 m from saved route',
        status: StudentEtaStatus.offRoute,
      );
    }

    final isReturn = tripDirection == 'return';
    final destinationIndex = isReturn ? 0 : routePoints.length - 1;
    final destinationName = isReturn ? 'Barangay Hall' : 'School';
    final destinationDistance = _remainingDistanceMeters(
      busPosition,
      busSnap.segmentIndex,
      destinationIndex,
      routePoints,
    );
    final timing = _timingForDistance(
      distanceMeters: destinationDistance,
      speedKmh: speedKmh,
      pickupPoints: pickupPoints,
    );

    final selectedLatLng = selectedPickupPoint?.latLng;
    String pickupEtaLabel = 'Select pickup marker for ETA';
    String pickupDistanceLabel = '-';

    if (selectedPickupPoint != null && selectedLatLng != null) {
      final targetIndex = _nearestPointIndexWithEndpointSnap(
        selectedLatLng,
        routePoints,
      );
      final pickupDistance = _remainingDistanceMeters(
        busPosition,
        busSnap.segmentIndex,
        targetIndex,
        routePoints,
      );
      final pickupTiming = _timingForDistance(
        distanceMeters: pickupDistance,
        speedKmh: speedKmh,
        pickupPoints: pickupPoints,
      );
      final isActiveRequestTarget =
          activePickupPoint != null &&
          selectedPickupPoint.id == activePickupPoint.id;
      pickupEtaLabel =
          '${selectedPickupPoint.name} - '
          '${_etaText(pickupTiming.seconds, pickupTiming.isEstimated)}'
          '${isActiveRequestTarget ? ' (Active Request)' : ''}';
      pickupDistanceLabel = _distanceText(pickupDistance);
    }

    return StudentEtaResult(
      destinationEtaLabel:
          '$destinationName - '
          '${_etaText(timing.seconds, timing.isEstimated)}',
      destinationDistanceLabel:
          '${_distanceText(destinationDistance)} to destination',
      pickupEtaLabel: pickupEtaLabel,
      pickupDistanceLabel: pickupDistanceLabel,
      status: timing.usesSavedRouteTiming
          ? StudentEtaStatus.savedTiming
          : StudentEtaStatus.estimated,
    );
  }

  static _EtaTiming _timingForDistance({
    required double distanceMeters,
    required double? speedKmh,
    required List<PickupPointMapData> pickupPoints,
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

    if (savedMeters > 0 && savedSeconds > 0) {
      return _EtaTiming(
        seconds: distanceMeters / (savedMeters / savedSeconds),
        usesSavedRouteTiming: true,
        isEstimated: speedKmh == null || speedKmh < 5,
      );
    }

    final calculationSpeedKmh = speedKmh != null && speedKmh >= 5
        ? speedKmh
        : 22.0;

    return _EtaTiming(
      seconds: distanceMeters / (calculationSpeedKmh / 3.6),
      usesSavedRouteTiming: false,
      isEstimated: speedKmh == null || speedKmh < 5,
    );
  }

  static _RouteSnap _nearestSegment(LatLng point, List<LatLng> routePoints) {
    var nearest = const _RouteSnap(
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
        nearest = _RouteSnap(segmentIndex: index, distanceMeters: distance);
      }
    }

    return nearest;
  }

  static int _nearestPointIndexWithEndpointSnap(
    LatLng point,
    List<LatLng> routePoints, {
    double endpointSnapMeters = 120,
  }) {
    if (routePoints.length > 1) {
      final startDistance = _distanceMeters(point, routePoints.first);
      final endDistance = _distanceMeters(point, routePoints.last);

      if (startDistance <= endpointSnapMeters) {
        return 0;
      }

      if (endDistance <= endpointSnapMeters) {
        return routePoints.length - 1;
      }
    }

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

  static double _remainingDistanceMeters(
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

  static double _distanceToSegmentMeters(
    LatLng point,
    LatLng start,
    LatLng end,
  ) {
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

  static double _segmentProjectionFraction(
    LatLng point,
    LatLng start,
    LatLng end,
  ) {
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

  static LatLng _interpolate(LatLng start, LatLng end, double fraction) {
    return LatLng(
      start.latitude + (end.latitude - start.latitude) * fraction,
      start.longitude + (end.longitude - start.longitude) * fraction,
    );
  }

  static double _distanceMeters(LatLng first, LatLng second) {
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

  static String _etaText(double seconds, bool isEstimated) {
    final minutes = (seconds / 60).round();
    final suffix = isEstimated ? ' (Estimated)' : '';

    if (minutes < 1) {
      return '< 1 min$suffix';
    }

    return '$minutes ${minutes == 1 ? 'min' : 'mins'}$suffix';
  }

  static String _distanceText(double meters) {
    return '${(meters / 1000).toStringAsFixed(2)} km';
  }
}

class _EtaTiming {
  const _EtaTiming({
    required this.seconds,
    required this.usesSavedRouteTiming,
    required this.isEstimated,
  });

  final double seconds;
  final bool usesSavedRouteTiming;
  final bool isEstimated;
}

class _RouteSnap {
  const _RouteSnap({required this.segmentIndex, required this.distanceMeters});

  final int segmentIndex;
  final double distanceMeters;
}

Future<void> _fitLiveMapPoints(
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
    // Keep the initial camera if the map has not finished layout yet.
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

bool get _canRenderGoogleMap {
  return !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
}

double _latLngDistanceMeters(LatLng first, LatLng second) {
  const earthRadiusMeters = 6371000.0;
  final firstLatitude = first.latitude * math.pi / 180;
  final secondLatitude = second.latitude * math.pi / 180;
  final latitudeDelta = (second.latitude - first.latitude) * math.pi / 180;
  final longitudeDelta = (second.longitude - first.longitude) * math.pi / 180;
  final haversine =
      math.sin(latitudeDelta / 2) * math.sin(latitudeDelta / 2) +
      math.cos(firstLatitude) *
          math.cos(secondLatitude) *
          math.sin(longitudeDelta / 2) *
          math.sin(longitudeDelta / 2);

  return earthRadiusMeters *
      2 *
      math.atan2(math.sqrt(haversine), math.sqrt(1 - haversine));
}

class _LocationFallbackPanel extends StatelessWidget {
  const _LocationFallbackPanel({
    required this.data,
    required this.compact,
    this.title,
    this.message,
  });

  final LiveBusSnapshot data;
  final bool compact;
  final String? title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(minHeight: compact ? 150 : 220),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: const Color(0xFFEAF4EE),
        border: Border.all(color: Colors.green.shade100),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            data.hasLocation
                ? Icons.map_outlined
                : Icons.location_searching_outlined,
            size: compact ? 42 : 54,
            color: const Color(0xFF146236),
          ),
          const SizedBox(height: 12),
          Text(
            title ??
                (data.hasLocation
                    ? data.busName
                    : data.isTripEnded
                    ? 'No location recorded'
                    : 'Waiting for live location'),
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            message ??
                (data.hasLocation
                    ? '${data.latitude}, ${data.longitude}'
                    : data.isTripEnded
                    ? 'This trip ended before a usable location was received.'
                    : 'Location will appear here once the bus starts updating.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade700),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.icon,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: Colors.green.withAlpha(14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 22),
                const SizedBox(width: 10),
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
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.icon,
    required this.message,
    required this.color,
  });

  final IconData icon;
  final String message;
  final MaterialColor color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: color.shade50,
        border: Border.all(color: color.shade100),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color.shade700),
          const SizedBox(width: 12),
          Expanded(
            child: Text(message, style: TextStyle(color: color.shade900)),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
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
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: Colors.white,
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        children: [
          Icon(icon, size: 42, color: Colors.grey.shade600),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade700),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.refresh),
              label: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class _TrackingRecoveryState extends StatelessWidget {
  const _TrackingRecoveryState({
    required this.icon,
    required this.title,
    required this.message,
    this.onRetry,
  });

  final IconData icon;
  final String title;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return _EmptyState(
      icon: icon,
      title: title,
      message: message,
      actionLabel: onRetry == null ? null : 'Retry',
      onAction: onRetry,
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final labelStyle = TextStyle(
            color: Colors.grey.shade700,
            fontWeight: FontWeight.w700,
          );
          final displayValue = value.isEmpty ? 'N/A' : value;

          if (constraints.maxWidth < 320) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: labelStyle),
                const SizedBox(height: 2),
                Text(displayValue, softWrap: true),
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 112, child: Text(label, style: labelStyle)),
              const SizedBox(width: 8),
              Expanded(child: Text(displayValue, softWrap: true)),
            ],
          );
        },
      ),
    );
  }
}

class _LocationDetailRow extends StatelessWidget {
  const _LocationDetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final displayValue = value.isEmpty ? 'N/A' : value;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Align(
        alignment: Alignment.centerLeft,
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
            Text(displayValue, softWrap: true),
          ],
        ),
      ),
    );
  }
}

bool _isUsefulDetail(String value) {
  final normalized = value.trim().toLowerCase();

  return normalized.isNotEmpty &&
      normalized != 'n/a' &&
      !normalized.contains('unavailable') &&
      normalized != 'no live trip data yet';
}

class LiveTrackingContext {
  const LiveTrackingContext({
    required this.barangayId,
    required this.selectedBusId,
    required this.buses,
    required this.activePickupPointId,
    required this.activePickupPointLatitude,
    required this.activePickupPointLongitude,
  });

  final int? barangayId;
  final int? selectedBusId;
  final List<LiveTrackingBus> buses;
  final int? activePickupPointId;
  final double? activePickupPointLatitude;
  final double? activePickupPointLongitude;

  factory LiveTrackingContext.fromJson(Map<String, dynamic> json) {
    final student = _asMap(json['student']);
    final waitingState = _asMap(json['active_waiting_state']);
    final pickupPoint = _asMap(waitingState['pickup_point']);

    return LiveTrackingContext(
      barangayId: _intOrNull(student['barangay_id']),
      selectedBusId: _intOrNull(student['selected_bus_id']),
      buses: _listOf(json['available_buses'], LiveTrackingBus.fromJson),
      activePickupPointId: _intOrNull(
        waitingState['pickup_point_id'] ?? pickupPoint['id'],
      ),
      activePickupPointLatitude: _doubleOrNull(pickupPoint['latitude']),
      activePickupPointLongitude: _doubleOrNull(pickupPoint['longitude']),
    );
  }

  LiveTrackingBus? busById(int? id) {
    if (id == null) {
      return null;
    }

    for (final bus in buses) {
      if (bus.id == id) {
        return bus;
      }
    }

    return null;
  }
}

class LiveTrackingRouteDetail {
  const LiveTrackingRouteDetail({
    required this.routeName,
    required this.routeMap,
    required this.pickupPoints,
  });

  final String routeName;
  final RouteMapData routeMap;
  final List<PickupPointMapData> pickupPoints;

  factory LiveTrackingRouteDetail.fromJson(Map<String, dynamic> json) {
    final route = _asMap(json['route']);
    return LiveTrackingRouteDetail(
      routeName: _string(route['route_name'], 'Route unavailable'),
      routeMap: RouteMapData.fromJson(route),
      pickupPoints: _listOf(json['pickup_points'], (pickupPoint) {
        return PickupPointMapData(
          id: _intOrNull(pickupPoint['id']) ?? 0,
          name: _string(pickupPoint['pickup_point_name'], 'Pickup point'),
          latitude: _doubleOrNull(pickupPoint['latitude']),
          longitude: _doubleOrNull(pickupPoint['longitude']),
          radiusMeters: _doubleOrNull(pickupPoint['radius_meters']),
          stopOrder: _intOrNull(pickupPoint['stop_order']),
          distanceFromPreviousMeters: _intOrNull(
            pickupPoint['distance_from_previous_meters'],
          ),
          durationFromPreviousSeconds: _intOrNull(
            pickupPoint['duration_from_previous_seconds'],
          ),
        );
      }),
    );
  }
}

class LiveTrackingBus {
  const LiveTrackingBus({
    required this.id,
    required this.busName,
    required this.routeName,
    required this.status,
    required this.driverName,
    required this.hasActiveTrip,
    required this.routeMap,
  });

  final int id;
  final String busName;
  final String routeName;
  final String status;
  final String driverName;
  final bool hasActiveTrip;
  final RouteMapData? routeMap;

  factory LiveTrackingBus.fromJson(Map<String, dynamic> json) {
    final route = _asMap(json['route']);

    return LiveTrackingBus(
      id: _intOrNull(json['id']) ?? 0,
      busName: _string(json['bus_name'], 'Bus'),
      routeName: _string(route['route_name'], 'Route unavailable'),
      status: _string(json['status'], 'Status unavailable'),
      driverName: _string(_asMap(json['driver'])['full_name']),
      hasActiveTrip: json['has_active_trip'] == true,
      routeMap: route.isEmpty ? null : RouteMapData.fromJson(route),
    );
  }
}

class RouteMapData {
  const RouteMapData({
    required this.routeStartLatitude,
    required this.routeStartLongitude,
    required this.routeEndLatitude,
    required this.routeEndLongitude,
    required this.routePolyline,
  });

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

  List<LatLng> get polylinePoints => _decodeEncodedPolyline(routePolyline);

  factory RouteMapData.fromJson(Map<String, dynamic> json) {
    return RouteMapData(
      routeStartLatitude: _doubleOrNull(json['start_latitude']),
      routeStartLongitude: _doubleOrNull(json['start_longitude']),
      routeEndLatitude: _doubleOrNull(json['end_latitude']),
      routeEndLongitude: _doubleOrNull(json['end_longitude']),
      routePolyline: _string(json['route_polyline']),
    );
  }
}

class PickupPointMapData {
  const PickupPointMapData({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.radiusMeters,
    this.stopOrder,
    this.distanceFromPreviousMeters,
    this.durationFromPreviousSeconds,
  });

  final int id;
  final String name;
  final double? latitude;
  final double? longitude;
  final double? radiusMeters;
  final int? stopOrder;
  final int? distanceFromPreviousMeters;
  final int? durationFromPreviousSeconds;

  LatLng? get latLng {
    final lat = latitude;
    final lng = longitude;
    if (lat == null || lng == null) {
      return null;
    }

    return LatLng(lat, lng);
  }

  String get mapDetailLabel {
    if (radiusMeters == null) {
      return 'Radius unavailable';
    }

    return 'Radius ${radiusMeters!.toStringAsFixed(0)} m';
  }
}

class LiveBusSnapshot {
  const LiveBusSnapshot({
    required this.tripStatus,
    required this.driverName,
    required this.busName,
    required this.routeName,
    required this.tripDirectionValue,
    required this.tripDirection,
    required this.latitude,
    required this.longitude,
    required this.speedKmh,
    required this.speed,
    required this.lastLocationAt,
    required this.lastLocationTimestamp,
    required this.lastSyncedAt,
    required this.hasLocation,
  });

  final String tripStatus;
  final String driverName;
  final String busName;
  final String routeName;
  final String tripDirectionValue;
  final String tripDirection;
  final String latitude;
  final String longitude;
  final double? speedKmh;
  final String speed;
  final String lastLocationAt;
  final DateTime? lastLocationTimestamp;
  final String lastSyncedAt;
  final bool hasLocation;
  LocationFreshness get freshness => _locationFreshness(lastLocationTimestamp);
  bool get isStale =>
      freshness == LocationFreshness.stale ||
      freshness == LocationFreshness.veryStale;
  bool get isTripEnded => tripStatus.trim().toLowerCase() == 'ended';
  bool get hasActiveTrip {
    final normalized = tripStatus.trim().toLowerCase();
    return normalized != 'available' && normalized != 'ended';
  }

  LatLng? get latLng {
    final lat = double.tryParse(latitude);
    final lng = double.tryParse(longitude);

    if (lat == null || lng == null) {
      return null;
    }

    return LatLng(lat, lng);
  }

  factory LiveBusSnapshot.fromJson(
    Map<String, dynamic> json, {
    String? fallbackBusName,
    String? fallbackRouteName,
    String? fallbackDriverName,
  }) {
    final latitude = json['current_latitude'];
    final longitude = json['current_longitude'];
    final tripDirectionValue = _string(json['trip_direction'], 'outbound');
    final speedKmh = _doubleOrNull(json['current_speed_kmh']);
    final hasLocation =
        _doubleOrNull(latitude) != null && _doubleOrNull(longitude) != null;

    return LiveBusSnapshot(
      tripStatus: _operationalStatusLabel(
        _string(
          json['operational_status'],
          _string(json['trip_status'], 'available'),
        ),
        tripDirection: tripDirectionValue,
        statusContext: _string(json['operational_status_context']),
      ),
      driverName: _string(
        json['driver_name'],
        fallbackDriverName ?? 'Driver unavailable',
      ),
      busName: _string(json['bus_name'], fallbackBusName ?? 'Selected bus'),
      routeName: _string(
        json['route_name'],
        fallbackRouteName ?? 'Route unavailable',
      ),
      tripDirectionValue: tripDirectionValue,
      tripDirection: _directionLabel(tripDirectionValue),
      latitude: _coordinateLabel(latitude),
      longitude: _coordinateLabel(longitude),
      speedKmh: speedKmh,
      speed: _speedLabel(json['current_speed_kmh']),
      lastLocationAt: _timestampLabel(
        json['last_location_at'] ?? json['last_location_updated_at'],
      ),
      lastLocationTimestamp: _timestampDateTime(
        json['last_location_at'] ?? json['last_location_updated_at'],
      ),
      lastSyncedAt: _timestampLabel(json['last_synced_at']),
      hasLocation: hasLocation,
    );
  }
}

enum LocationFreshness { fresh, delayed, stale, veryStale, unavailable }

LocationFreshness _locationFreshness(DateTime? timestamp) {
  if (timestamp == null) {
    return LocationFreshness.unavailable;
  }

  final age = DateTime.now().difference(timestamp);
  if (age > const Duration(minutes: 5)) {
    return LocationFreshness.veryStale;
  }
  if (age > const Duration(minutes: 1)) {
    return LocationFreshness.stale;
  }
  if (age > const Duration(seconds: 20)) {
    return LocationFreshness.delayed;
  }
  return LocationFreshness.fresh;
}

class _OperationalStatusPanel extends StatelessWidget {
  const _OperationalStatusPanel({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final normalized = status.trim().toLowerCase();
    final color = switch (normalized) {
      'available' => Colors.green,
      'on the way' => Colors.blue,
      'at pickup' ||
      'at school' ||
      'arrived at pickup' ||
      'arrived at school' => Colors.amber.shade800,
      'departed' => Colors.deepPurple,
      'ended' => Colors.grey.shade800,
      _ => Colors.blueGrey,
    };
    const statusTextColor = Colors.black87;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.directions_bus_outlined, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Today Status',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    status,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: statusTextColor,
                      fontWeight: FontWeight.w800,
                    ),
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

String _operationalStatusLabel(
  String rawStatus, {
  required String tripDirection,
  required String statusContext,
}) {
  return switch (rawStatus.trim().toLowerCase()) {
    'active' || 'on_the_way' => 'On the Way',
    'arrived' =>
      tripDirection.trim().toLowerCase() == 'return' ||
              statusContext.trim().toLowerCase() == 'school'
          ? 'Arrived at School'
          : 'Arrived at Pickup',
    'departed' => 'Departed',
    'ended' => 'Ended',
    'available' => 'Available',
    _ => 'Available',
  };
}

class StudentLiveTrackingException implements Exception {
  const StudentLiveTrackingException(this.message);

  final String message;
}

Future<FirebaseApp> _firebaseApp(FirebaseOptions options) async {
  const appName = 'schoolServiceLiveTracking';

  for (final app in Firebase.apps) {
    if (app.name == appName) {
      return app;
    }
  }

  return Firebase.initializeApp(name: appName, options: options);
}

FirebaseOptions _firebaseOptionsFromConfig(Map<String, dynamic> config) {
  final apiKey = _string(config['apiKey']);
  final appId = _string(config['appId']);
  final messagingSenderId = _string(config['messagingSenderId']);
  final projectId = _string(config['projectId']);
  final authDomain = _string(config['authDomain']);

  if (apiKey.isEmpty ||
      appId.isEmpty ||
      messagingSenderId.isEmpty ||
      projectId.isEmpty ||
      authDomain.isEmpty) {
    throw const StudentLiveTrackingException(
      'Live tracking is not configured completely yet.',
    );
  }

  return FirebaseOptions(
    apiKey: apiKey,
    appId: appId,
    messagingSenderId: messagingSenderId,
    projectId: projectId,
    authDomain: authDomain,
  );
}

Map<String, dynamic> _asMap(Object? value) {
  return value is Map<String, dynamic> ? value : <String, dynamic>{};
}

List<T> _listOf<T>(
  Object? value,
  T Function(Map<String, dynamic> json) fromJson,
) {
  if (value is! List) {
    return const [];
  }

  return value
      .whereType<Map<String, dynamic>>()
      .map(fromJson)
      .toList(growable: false);
}

int? _intOrNull(Object? value) {
  if (value is int) {
    return value;
  }

  if (value is String) {
    return int.tryParse(value);
  }

  return null;
}

String _string(Object? value, [String fallback = '']) {
  if (value == null) {
    return fallback;
  }

  final text = value.toString();
  return text.isEmpty ? fallback : text;
}

String _directionLabel(String value) {
  return switch (value) {
    'outbound' => 'Morning Pickup - Barangay to School',
    'return' => 'Afternoon Return - School to Barangay',
    '' => 'Direction unavailable',
    _ => value,
  };
}

String _speedLabel(Object? value) {
  final speed = _doubleOrNull(value);
  if (speed == null) {
    return 'Speed unavailable';
  }

  return '${speed.toStringAsFixed(1)} km/h';
}

String _timestampLabel(Object? value) {
  if (value == null) {
    return 'Time unavailable';
  }

  if (value is Timestamp) {
    return _formatDateTime(value.toDate());
  }

  if (value is DateTime) {
    return _formatDateTime(value);
  }

  final parsed = DateTime.tryParse(value.toString());
  if (parsed == null) {
    return value.toString();
  }

  return _formatDateTime(parsed);
}

DateTime? _timestampDateTime(Object? value) {
  if (value is Timestamp) {
    return value.toDate();
  }
  if (value is DateTime) {
    return value;
  }

  return DateTime.tryParse(value?.toString() ?? '');
}

double? _doubleOrNull(Object? value) {
  if (value is num) {
    return value.toDouble();
  }

  return double.tryParse(value?.toString() ?? '');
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

class _MarkerRoutePoint {
  const _MarkerRoutePoint(this.index, this.distanceMeters);

  final int index;
  final double distanceMeters;
}

String _coordinateLabel(Object? value) {
  final coordinate = _doubleOrNull(value);
  if (coordinate == null) {
    return 'Location unavailable';
  }

  return coordinate.toStringAsFixed(6);
}

String _formatDateTime(DateTime value) {
  const months = [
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
  final local = value.toLocal();
  final hour = local.hour == 0
      ? 12
      : local.hour > 12
      ? local.hour - 12
      : local.hour;
  final minute = local.minute.toString().padLeft(2, '0');
  final suffix = local.hour >= 12 ? 'PM' : 'AM';
  final month = months[local.month - 1];

  return '$month ${local.day}, ${local.year} $hour:$minute $suffix';
}

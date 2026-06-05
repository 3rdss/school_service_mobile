import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' as firebase_auth;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';

class StudentLiveTrackingPreview extends StatefulWidget {
  const StudentLiveTrackingPreview({
    super.key,
    required this.session,
    required this.barangayId,
    required this.selectedBusId,
    this.fallbackBusName,
    this.fallbackRouteName,
    this.fallbackDriverName,
    this.showDriverInSummary = false,
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final int? barangayId;
  final int selectedBusId;
  final String? fallbackBusName;
  final String? fallbackRouteName;
  final String? fallbackDriverName;
  final bool showDriverInSummary;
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
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_connectFirebaseIfNeeded());
  }

  @override
  void didUpdateWidget(StudentLiveTrackingPreview oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.selectedBusId != widget.selectedBusId ||
        oldWidget.barangayId != widget.barangayId) {
      setState(() {
        _message = _firestore == null ? null : _message;
        _syncLiveStream();
      });

      if (_firestore == null) {
        unawaited(_connectFirebaseIfNeeded());
      }
    }
  }

  Future<void> _connectFirebaseIfNeeded() async {
    if (_firestore != null) {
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
        _syncLiveStream();
        _message = 'Live tracking is ready.';
      });
    } on StudentLiveTrackingException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() => _message = exception.message);
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() => _message = 'Live tracking failed to connect.');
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

    if (firestore == null || barangayId == null) {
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
    final message = _message;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (message != null) ...[
          _StatusBanner(
            icon: _firestore == null
                ? Icons.info_outline
                : Icons.check_circle_outline,
            message: message,
            color: _firestore == null ? Colors.orange : Colors.green,
          ),
          const SizedBox(height: 12),
        ],
        if (_isConnecting) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 12),
        ],
        _LiveBusDocumentView(
          stream: _liveBusStream(),
          compact: true,
          fallbackBusName: widget.fallbackBusName,
          fallbackRouteName: widget.fallbackRouteName,
          fallbackDriverName: widget.fallbackDriverName,
          showDriverInSummary: widget.showDriverInSummary,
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
  });

  final AuthSessionData session;
  final ApiClient apiClient;

  @override
  State<StudentLiveTrackingScreen> createState() =>
      _StudentLiveTrackingScreenState();
}

class _StudentLiveTrackingScreenState extends State<StudentLiveTrackingScreen> {
  LiveTrackingContext? _trackingContext;
  FirebaseFirestore? _firestore;
  Stream<DocumentSnapshot<Map<String, dynamic>>>? _liveStream;
  String? _liveStreamKey;
  int? _selectedBusId;
  bool _isLoadingContext = true;
  bool _isConnectingFirebase = false;
  String? _errorMessage;
  String? _firebaseMessage;

  @override
  void initState() {
    super.initState();
    _loadContext();
  }

  Future<void> _loadContext({bool isRefresh = false}) async {
    setState(() {
      _isLoadingContext = !isRefresh;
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
          _selectedBusId = null;
        }
        _syncLiveStream();
      });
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
        setState(() => _isLoadingContext = false);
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
        _firebaseMessage = 'Live tracking is ready.';
      });
    } on StudentLiveTrackingException catch (exception) {
      if (!mounted) {
        return;
      }

      setState(() => _firebaseMessage = exception.message);
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _firebaseMessage = 'Live tracking failed to connect.';
      });
    } finally {
      if (mounted) {
        setState(() => _isConnectingFirebase = false);
      }
    }
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>>? _liveBusStream() {
    return _liveStream;
  }

  void _syncLiveStream() {
    final context = _trackingContext;
    final selectedBusId = _selectedBusId;
    final firestore = _firestore;

    if (context == null ||
        selectedBusId == null ||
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
    });

    if (busId != null) {
      unawaited(_connectFirebaseIfNeeded());
    }
  }

  @override
  Widget build(BuildContext context) {
    final trackingContext = _trackingContext;
    final selectedBus = trackingContext?.busById(_selectedBusId);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Live Tracking'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _isLoadingContext
                ? null
                : () => _loadContext(isRefresh: true),
            icon: const Icon(Icons.refresh),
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
                      'Student Live Tracking',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Select a bus to watch its live location and trip status.',
                      style: TextStyle(color: Colors.grey.shade700),
                    ),
                    const SizedBox(height: 20),
                    if (_errorMessage != null)
                      _StatusBanner(
                        icon: Icons.error_outline,
                        message: _errorMessage!,
                        color: Colors.red,
                      )
                    else if (trackingContext == null)
                      const _EmptyState(
                        icon: Icons.map_outlined,
                        title: 'Live tracking is unavailable',
                        message: 'Try refreshing in a moment.',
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
                      else ...[
                        if (selectedBus != null)
                          _SelectedBusCard(bus: selectedBus),
                        const SizedBox(height: 16),
                        if (_firebaseMessage != null)
                          _StatusBanner(
                            icon: _firestore == null
                                ? Icons.info_outline
                                : Icons.check_circle_outline,
                            message: _firebaseMessage!,
                            color: _firestore == null
                                ? Colors.orange
                                : Colors.green,
                          ),
                        if (_isConnectingFirebase)
                          const Padding(
                            padding: EdgeInsets.only(top: 12),
                            child: LinearProgressIndicator(),
                          ),
                        const SizedBox(height: 16),
                        _LiveBusDocumentView(
                          stream: _liveBusStream(),
                          fallbackBusName: selectedBus?.busName,
                          fallbackRouteName: selectedBus?.routeName,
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
    return _SectionCard(
      title: 'Available Buses',
      icon: Icons.directions_bus_outlined,
      child: DropdownButtonFormField<int?>(
        initialValue: selectedBusId,
        decoration: const InputDecoration(
          labelText: 'Available Buses',
          prefixIcon: Icon(Icons.directions_bus_outlined),
        ),
        hint: const Text('Select Bus'),
        items: [
          const DropdownMenuItem<int?>(value: null, child: Text('Select Bus')),
          for (final bus in buses)
            DropdownMenuItem<int?>(
              value: bus.id,
              child: Text('${bus.busName} - Route: ${bus.routeName}'),
            ),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

class _SelectedBusCard extends StatelessWidget {
  const _SelectedBusCard({required this.bus});

  final LiveTrackingBus bus;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Selected Bus',
      icon: Icons.route_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _DetailRow(label: 'Bus', value: bus.busName),
          _DetailRow(label: 'Route', value: bus.routeName),
          _DetailRow(label: 'Status', value: bus.status),
        ],
      ),
    );
  }
}

class _LiveBusDocumentView extends StatefulWidget {
  const _LiveBusDocumentView({
    required this.stream,
    this.compact = false,
    this.fallbackBusName,
    this.fallbackRouteName,
    this.fallbackDriverName,
    this.showDriverInSummary = false,
  });

  final Stream<DocumentSnapshot<Map<String, dynamic>>>? stream;
  final bool compact;
  final String? fallbackBusName;
  final String? fallbackRouteName;
  final String? fallbackDriverName;
  final bool showDriverInSummary;

  @override
  State<_LiveBusDocumentView> createState() => _LiveBusDocumentViewState();
}

class _LiveBusDocumentViewState extends State<_LiveBusDocumentView> {
  LiveBusSnapshot? _lastData;

  @override
  Widget build(BuildContext context) {
    final liveStream = widget.stream;
    if (liveStream == null) {
      return const _EmptyState(
        icon: Icons.cloud_sync_outlined,
        title: 'Connecting to live tracking',
        message: 'Please wait while the bus location feed opens.',
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: liveStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const _StatusBanner(
            icon: Icons.error_outline,
            message: 'Live tracking failed to connect.',
            color: Colors.red,
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          final lastData = _lastData;
          if (lastData != null) {
            return _LiveBusCard(
              data: lastData,
              compact: widget.compact,
              showDriverInSummary: widget.showDriverInSummary,
            );
          }

          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            ),
          );
        }

        final document = snapshot.data;
        if (document == null || !document.exists || document.data() == null) {
          return const _EmptyState(
            icon: Icons.location_off_outlined,
            title: 'No live location yet for this bus',
            message: 'Location will appear here once the active trip updates.',
          );
        }

        final liveData = LiveBusSnapshot.fromJson(
          document.data()!,
          fallbackBusName: widget.fallbackBusName,
          fallbackRouteName: widget.fallbackRouteName,
          fallbackDriverName: widget.fallbackDriverName,
        );
        _lastData = liveData;

        return _LiveBusCard(
          data: liveData,
          compact: widget.compact,
          showDriverInSummary: widget.showDriverInSummary,
        );
      },
    );
  }
}

class _LiveBusCard extends StatelessWidget {
  const _LiveBusCard({
    required this.data,
    this.compact = false,
    this.showDriverInSummary = false,
  });

  final LiveBusSnapshot data;
  final bool compact;
  final bool showDriverInSummary;

  @override
  Widget build(BuildContext context) {
    final visibleSummary = <Widget>[
      if (!data.hasLocation)
        const _DetailRow(label: 'Location', value: 'Waiting for live location'),
      _DetailRow(label: 'Bus', value: data.busName),
      _DetailRow(label: 'Route', value: data.routeName),
      if (_isUsefulDetail(data.lastLocationAt))
        _DetailRow(label: 'Last Updated', value: data.lastLocationAt),
    ];
    final locationDetails = <Widget>[
      if (_isUsefulDetail(data.driverName) && (showDriverInSummary || !compact))
        _LocationDetailRow(label: 'Driver', value: data.driverName),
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
        if (!compact) ...[
          _StatusBanner(
            icon: Icons.check_circle_outline,
            message: 'Bus location is updating.',
            color: Colors.green,
          ),
          const SizedBox(height: 16),
        ],
        _LiveMapPanel(data: data, compact: compact),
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
                      data.hasLocation ? 'Live Location' : 'Waiting for GPS',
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

class _LiveMapPanel extends StatelessWidget {
  const _LiveMapPanel({required this.data, this.compact = false});

  final LiveBusSnapshot data;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final position = data.latLng;

    if (position == null) {
      return _LocationFallbackPanel(data: data, compact: compact);
    }

    if (!_canRenderGoogleMap) {
      return _LocationFallbackPanel(
        data: data,
        compact: compact,
        message:
            'Map preview is available on Android after setup. Live location details are shown below.',
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: compact ? 300 : 320,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GoogleMap(
              initialCameraPosition: CameraPosition(target: position, zoom: 16),
              markers: {
                Marker(
                  markerId: const MarkerId('live_bus'),
                  position: position,
                  infoWindow: InfoWindow(
                    title: data.busName,
                    snippet: data.tripStatus,
                  ),
                ),
              },
              myLocationButtonEnabled: false,
              myLocationEnabled: false,
              mapToolbarEnabled: false,
              zoomControlsEnabled: false,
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
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.my_location_outlined,
                          size: 18,
                          color: Color(0xFF146236),
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Bus location is updating',
                          style: TextStyle(fontWeight: FontWeight.w700),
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
    );
  }
}

bool get _canRenderGoogleMap {
  return !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
}

class _LocationFallbackPanel extends StatelessWidget {
  const _LocationFallbackPanel({
    required this.data,
    required this.compact,
    this.message,
  });

  final LiveBusSnapshot data;
  final bool compact;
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
            data.hasLocation ? data.busName : 'Waiting for live location',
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
  });

  final IconData icon;
  final String title;
  final String message;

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
        ],
      ),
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
  const LiveTrackingContext({required this.barangayId, required this.buses});

  final int? barangayId;
  final List<LiveTrackingBus> buses;

  factory LiveTrackingContext.fromJson(Map<String, dynamic> json) {
    final student = _asMap(json['student']);

    return LiveTrackingContext(
      barangayId: _intOrNull(student['barangay_id']),
      buses: _listOf(json['available_buses'], LiveTrackingBus.fromJson),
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

class LiveTrackingBus {
  const LiveTrackingBus({
    required this.id,
    required this.busName,
    required this.routeName,
    required this.status,
  });

  final int id;
  final String busName;
  final String routeName;
  final String status;

  factory LiveTrackingBus.fromJson(Map<String, dynamic> json) {
    final route = _asMap(json['route']);

    return LiveTrackingBus(
      id: _intOrNull(json['id']) ?? 0,
      busName: _string(json['bus_name'], 'Bus'),
      routeName: _string(route['route_name'], 'Route unavailable'),
      status: _string(json['status'], 'Status unavailable'),
    );
  }
}

class LiveBusSnapshot {
  const LiveBusSnapshot({
    required this.tripStatus,
    required this.driverName,
    required this.busName,
    required this.routeName,
    required this.tripDirection,
    required this.latitude,
    required this.longitude,
    required this.speed,
    required this.lastLocationAt,
    required this.lastSyncedAt,
    required this.hasLocation,
  });

  final String tripStatus;
  final String driverName;
  final String busName;
  final String routeName;
  final String tripDirection;
  final String latitude;
  final String longitude;
  final String speed;
  final String lastLocationAt;
  final String lastSyncedAt;
  final bool hasLocation;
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
    final hasLocation =
        _doubleOrNull(latitude) != null && _doubleOrNull(longitude) != null;

    return LiveBusSnapshot(
      tripStatus: _string(json['trip_status'], 'No live trip data yet'),
      driverName: _string(
        json['driver_name'],
        fallbackDriverName ?? 'Driver unavailable',
      ),
      busName: _string(json['bus_name'], fallbackBusName ?? 'Selected bus'),
      routeName: _string(
        json['route_name'],
        fallbackRouteName ?? 'Route unavailable',
      ),
      tripDirection: _directionLabel(_string(json['trip_direction'])),
      latitude: _coordinateLabel(latitude),
      longitude: _coordinateLabel(longitude),
      speed: _speedLabel(json['current_speed_kmh']),
      lastLocationAt: _timestampLabel(json['last_location_at']),
      lastSyncedAt: _timestampLabel(json['last_synced_at']),
      hasLocation: hasLocation,
    );
  }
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

double? _doubleOrNull(Object? value) {
  if (value is num) {
    return value.toDouble();
  }

  return double.tryParse(value?.toString() ?? '');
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

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:school_service_mobile/src/features/student/student_navigation_shell.dart';
import 'package:school_service_mobile/src/features/student/student_dashboard_screen.dart';
import 'package:school_service_mobile/src/features/student/student_live_tracking_screen.dart';
import 'package:school_service_mobile/src/features/student/student_qr_screen.dart';
import 'package:school_service_mobile/src/features/student/student_wait_conversation_screen.dart';
import 'package:school_service_mobile/src/services/api_client.dart';
import 'package:school_service_mobile/src/services/auth_session.dart';

void main() {
  const approvedSession = AuthSessionData(
    token: 'test-token',
    payload: {
      'user': {
        'name': 'Test Student',
        'role': 'student',
        'approval_status': 'approved',
        'is_approved': true,
        'email': 'student@example.test',
        'contact_number': '00000000000',
      },
      'profile': {
        'full_name': 'Test Student',
        'student_id_number': 'STU-001',
        'course': 'BSIT',
        'year_level': '2nd Year',
      },
    },
  );

  test('waiting countdown prefers authoritative server remaining seconds', () {
    final state = WaitingStateSummary.fromJson({
      'id': 42,
      'action_type': 'wait_request',
      'lifecycle_status': 'waiting',
      'server_time': '2026-09-21T10:00:00+08:00',
      'expires_at': '2026-09-21T10:05:00+08:00',
      'remaining_seconds': 287,
    });

    expect(state.id, 42);
    expect(state.lifecycleStatus, 'waiting');
    expect(state.authoritativeRemainingSeconds, 287);
  });

  test('waiting countdown can derive duration from server timestamps', () {
    final state = WaitingStateSummary.fromJson({
      'id': 43,
      'action_type': 'wait_request',
      'lifecycle_status': 'waiting',
      'server_time': '2026-09-21T10:00:00+08:00',
      'expires_at': '2026-09-21T10:05:00+08:00',
    });

    expect(state.authoritativeRemainingSeconds, 300);
  });

  test('live snapshot identifies the authoritative Trip-ended state', () {
    final snapshot = LiveBusSnapshot.fromJson({
      'operational_status': 'ended',
      'trip_status': 'ended',
      'bus_name': 'Test Bus',
      'route_name': 'Test Route',
      'current_latitude': 15.1,
      'current_longitude': 120.6,
    });

    expect(snapshot.isTripEnded, isTrue);
  });

  test('focused tracking parses route geometry and pickup ETA inputs', () {
    final detail = LiveTrackingRouteDetail.fromJson({
      'route': {
        'route_name': 'Test Route',
        'route_start_latitude': 15.1,
        'route_start_longitude': 120.6,
        'route_end_latitude': 15.2,
        'route_end_longitude': 120.7,
        'route_polyline': 'encoded-route',
      },
      'pickup_points': [
        {
          'id': 9,
          'pickup_point_name': 'Main Gate',
          'latitude': 15.15,
          'longitude': 120.65,
          'radius_meters': 75,
          'stop_order': 1,
          'distance_from_previous_meters': 1200,
          'duration_from_previous_seconds': 240,
        },
      ],
    });

    expect(detail.routeName, 'Test Route');
    expect(detail.routeMap.routePolyline, 'encoded-route');
    expect(detail.pickupPoints, hasLength(1));
    expect(detail.pickupPoints.single.name, 'Main Gate');
    expect(detail.pickupPoints.single.radiusMeters, 75);
    expect(detail.pickupPoints.single.durationFromPreviousSeconds, 240);
  });

  test('tracking Bus summary reads the assigned Driver from the API', () {
    final bus = LiveTrackingBus.fromJson({
      'id': 7,
      'bus_name': 'Bus 7',
      'status': 'available',
      'route': {'route_name': 'North Route'},
      'driver': {'full_name': 'Test Driver'},
    });

    expect(bus.driverName, 'Test Driver');
  });

  testWidgets('boarding QR fits a 320px screen without exposing token text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const rawToken = 'private-boarding-token';
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'can_generate': true,
          'student': {
            'full_name': 'Test Student',
            'student_id_number': 'STU-001',
            'approval_status': 'approved',
            'is_approved': true,
          },
          'active_qr_token': {
            'id': 1,
            'token': rawToken,
            'expires_at': DateTime.now()
                .add(const Duration(minutes: 2))
                .toIso8601String(),
            'expires_in_seconds': 120,
            'is_active': true,
          },
          'reusable_qr_credential': null,
        }),
        200,
        headers: const {'content-type': 'application/json'},
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: StudentQrScreen(
          session: approvedSession,
          apiClient: ApiClient(
            client: client,
            baseUrl: 'https://example.test/api/mobile',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('My Boarding QR'), findsOneWidget);
    expect(find.text(rawToken), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows five Student destinations and keeps logout in More', (
    tester,
  ) async {
    await _pumpShell(tester, session: approvedSession);

    expect(find.byType(NavigationDestination), findsNWidgets(5));
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Tracking'), findsOneWidget);
    expect(find.text('QR'), findsOneWidget);
    expect(find.text('Notifs'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    expect(find.text('Log Out'), findsNothing);

    await tester.tap(find.text('More'));
    await tester.pump();

    expect(find.text('Feedback / Reports'), findsOneWidget);
    expect(find.text('Privacy'), findsOneWidget);
    expect(find.text('Log Out'), findsOneWidget);
    expect(find.text('Test Student'), findsOneWidget);
  });

  testWidgets('Profile summary opens focused read-only Student details', (
    tester,
  ) async {
    await _pumpShell(tester, session: approvedSession);

    await tester.tap(find.text('More'));
    await tester.pump();
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();

    expect(find.text('Student details'), findsOneWidget);
    expect(find.text('STU-001'), findsOneWidget);
    expect(find.text('BSIT'), findsOneWidget);
    expect(find.text('2nd Year'), findsOneWidget);
    expect(
      find.text('Profile changes are managed through the secured web account.'),
      findsOneWidget,
    );
  });

  testWidgets('Feedback supports visible and pull-to-refresh history updates', (
    tester,
  ) async {
    await _pumpShell(tester, session: approvedSession);

    await tester.tap(find.text('More'));
    await tester.pump();
    await tester.tap(find.text('Feedback / Reports'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(RefreshIndicator), findsOneWidget);
    expect(find.text('Latest Report Updates'), findsOneWidget);
    expect(find.byTooltip('Refresh'), findsOneWidget);
  });

  testWidgets(
    'selected destination does not add routes and Back returns Home',
    (tester) async {
      await _pumpShell(tester, session: approvedSession);

      await tester.tap(
        find.byType(NavigationDestination).at(StudentDestination.more.index),
      );
      await tester.pump();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        StudentDestination.more.index,
      );

      await tester.tap(
        find.byType(NavigationDestination).at(StudentDestination.more.index),
      );
      await tester.pump();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        StudentDestination.more.index,
      );

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        StudentDestination.home.index,
      );
    },
  );

  testWidgets('pending Student keeps operational destination gates', (
    tester,
  ) async {
    const pendingSession = AuthSessionData(
      token: 'test-token',
      payload: {
        'user': {
          'name': 'Pending Student',
          'role': 'student',
          'approval_status': 'pending',
          'is_approved': false,
        },
      },
    );

    await _pumpShell(tester, session: pendingSession);

    await tester.tap(find.text('QR'));
    await tester.pump();

    expect(
      find.text('Live tracking and QR boarding are available after approval.'),
      findsOneWidget,
    );
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      StudentDestination.home.index,
    );

    await tester.tap(find.text('More'));
    await tester.pump();
    expect(find.text('Feedback / Reports'), findsNothing);
  });

  testWidgets('logout confirmation keeps two consistent protected actions', (
    tester,
  ) async {
    await _pumpShell(tester, session: approvedSession);

    await tester.tap(find.text('More'));
    await tester.pump();
    await tester.tap(find.text('Log Out'));
    await tester.pumpAndSettle();

    expect(find.text('Log out?'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Cancel'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Log Out'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Log out?'), findsNothing);
  });

  testWidgets('Home keeps secondary updates collapsed and opens Tracking tab', (
    tester,
  ) async {
    await _pumpShell(tester, session: approvedSession);

    await tester.scrollUntilVisible(
      find.text('Schedules & Announcements'),
      240,
    );
    expect(find.text('Schedules & Announcements'), findsOneWidget);
    expect(find.text('Morning Schedule'), findsNothing);

    await tester.scrollUntilVisible(find.text('Select Bus'), -240);
    await tester.tap(find.text('Select Bus'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Bus - Route: Test Route').last);
    await tester.pumpAndSettle();

    expect(find.text('Open Live Tracking'), findsOneWidget);
    await tester.tap(find.text('Open Live Tracking'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byType(DropdownButtonFormField<int?>),
      240,
    );

    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      StudentDestination.tracking.index,
    );
    expect(
      tester
          .widget<DropdownButtonFormField<int?>>(
            find.byType(DropdownButtonFormField<int?>),
          )
          .initialValue,
      1,
    );
  });

  testWidgets('shows the server-authoritative timed wait countdown', (
    tester,
  ) async {
    await _pumpShell(
      tester,
      session: approvedSession,
      activeWaitingState: {
        'id': 42,
        'action_type': 'wait_request',
        'driver_response': 'wait_5_minutes',
        'driver_response_label': 'Wait 5 minutes',
        'lifecycle_status': 'waiting',
        'server_time': '2026-09-21T10:00:00+08:00',
        'expires_at': '2026-09-21T10:05:00+08:00',
        'remaining_seconds': 287,
        'bus': {'id': 1, 'bus_name': 'Test Bus'},
        'pickup_point': {'id': 2, 'pickup_point_name': 'Test Pickup'},
      },
    );

    expect(find.text('Time remaining'), findsOneWidget);
    expect(find.text('4:47'), findsOneWidget);
    expect(
      find.text('This countdown follows the expiry time set by the server.'),
      findsOneWidget,
    );

    final initialProgress = tester
        .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
        .value!;
    await tester.pump(const Duration(seconds: 8));
    await tester.pump();
    final polledProgress = tester
        .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
        .value!;

    expect(polledProgress, lessThan(initialProgress));
  });

  testWidgets('Wait Request conversation renders server text as plain text', (
    tester,
  ) async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'request': {'id': 42, 'is_writable': true},
          'messages': [
            {
              'id': 1,
              'sender_name': 'Test Driver',
              'message': '<b>Please wait near the gate.</b>',
              'sent_at': '2026-09-22T12:00:00+08:00',
              'is_mine': false,
            },
          ],
        }),
        200,
        headers: const {'content-type': 'application/json'},
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: StudentWaitConversationScreen(
          session: approvedSession,
          waitingStateId: 42,
          busName: 'Test Bus',
          pickupPointName: 'Test Pickup',
          apiClient: ApiClient(
            client: client,
            baseUrl: 'https://example.test/api/mobile',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('<b>Please wait near the gate.</b>'), findsOneWidget);
    expect(find.text('Test Driver'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _pumpShell(
  WidgetTester tester, {
  required AuthSessionData session,
  Map<String, dynamic>? activeWaitingState,
}) async {
  SharedPreferences.setMockInitialValues({});
  final client = MockClient((request) async {
    if (request.url.path.endsWith('/student/buses/1/route-detail')) {
      return http.Response(
        jsonEncode({
          'route': {'route_name': 'Test Route', 'pickup_points': <Object>[]},
        }),
        200,
        headers: const {'content-type': 'application/json'},
      );
    }

    if (request.url.path.endsWith('/student/waiting-state/status')) {
      return http.Response(
        jsonEncode({
          'student': {
            'approval_status': session.approvalStatus,
            'is_approved': session.isApproved,
          },
          'status': {
            'can_use_actions': session.isApproved,
            'can_submit_waiting_actions': true,
            'current_status': activeWaitingState == null
                ? 'No Active Request'
                : 'Wait Request Active',
          },
          'active_waiting_state': activeWaitingState,
          'latest_closed_cannot_wait_state': null,
        }),
        200,
        headers: const {'content-type': 'application/json'},
      );
    }

    return http.Response(
      jsonEncode({
        'message': 'Student mobile dashboard data is available.',
        'student': {
          'full_name': session.name,
          'approval_status': session.approvalStatus,
          'is_approved': session.isApproved,
        },
        'dashboard': {
          'can_use_actions': session.isApproved,
          'can_submit_waiting_actions': true,
          'approval_status': session.approvalStatus,
          'current_status': 'No Active Request',
        },
        'active_waiting_state': activeWaitingState,
        'available_buses': [
          {
            'id': 1,
            'bus_name': 'Test Bus',
            'plate_number': 'TEST-001',
            'status': 'active',
            'route': {'route_name': 'Test Route'},
          },
          {
            'id': 2,
            'bus_name': 'Second Test Bus',
            'plate_number': 'TEST-002',
            'status': 'active',
            'route': {'route_name': 'Second Test Route'},
          },
        ],
        'visible_schedules': [
          {
            'schedule_name': 'Morning Schedule',
            'departure_time_label': '7:00 AM',
            'arrival_time_label': '8:00 AM',
            'route': {'route_name': 'Test Route'},
          },
        ],
        'announcements': [
          {'title': 'Test Announcement', 'message': 'Test message'},
        ],
      }),
      200,
      headers: const {'content-type': 'application/json'},
    );
  });

  await tester.pumpWidget(
    MaterialApp(
      home: StudentNavigationShell(
        session: session,
        onLogout: () {},
        apiClient: ApiClient(
          client: client,
          baseUrl: 'https://example.test/api/mobile',
        ),
      ),
    ),
  );
  await tester.pump();
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:school_service_mobile/src/features/driver/driver_dashboard_screen.dart';
import 'package:school_service_mobile/src/services/api_client.dart';
import 'package:school_service_mobile/src/services/auth_session.dart';

void main() {
  test('Driver trip summary reads the outbound school departure state', () {
    final summary = DriverTripSummary.fromJson({
      'id': 42,
      'trip_status': 'active',
      'trip_direction': 'outbound',
      'departed_for_school': true,
    });

    expect(summary.departedForSchool, isTrue);
    expect(summary.departedForBarangayRoute, isFalse);
  });
  const session = AuthSessionData(
    token: 'driver-token',
    payload: {
      'user': {
        'name': 'Test Driver',
        'role': 'driver',
        'approval_status': 'approved',
        'is_approved': true,
      },
      'profile': {'full_name': 'Test Driver'},
    },
  );

  testWidgets(
    'Driver uses five focused destinations with one shared dashboard state',
    (tester) async {
      var dashboardRequests = 0;
      var notificationRequests = 0;
      var profileRequests = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/notifications')) {
          notificationRequests++;
          return http.Response(
            jsonEncode({
              'data': {'notifications': <Object>[]},
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }

        if (request.url.path.endsWith('/me')) {
          profileRequests++;
          return http.Response(
            jsonEncode({
              'user': {
                'name': 'Test Driver',
                'role': 'driver',
                'approval_status': 'approved',
                'is_approved': true,
                'is_active': true,
                'email': 'driver@example.test',
                'contact_number': '00000000000',
              },
              'profile': {'full_name': 'Test Driver'},
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }

        if (request.url.path.endsWith('/driver/dashboard')) {
          dashboardRequests++;
          return http.Response(
            jsonEncode(_dashboardPayload),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }

        return http.Response(
          jsonEncode({'message': 'Unexpected request'}),
          404,
          headers: const {'content-type': 'application/json'},
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: DriverDashboardScreen(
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
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(NavigationDestination), findsNWidgets(5));
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Requests'), findsOneWidget);
      expect(find.text('Board'), findsOneWidget);
      expect(find.text('Notifs'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);
      expect(dashboardRequests, 1);
      expect(notificationRequests, 0);

      await tester.tap(find.text('Requests'));
      await tester.pump();
      expect(find.text('Pickup Requests'), findsWidgets);

      await tester.tap(find.text('Board'));
      await tester.pump();
      expect(find.text('Student Boarding'), findsWidgets);
      expect(find.text('QR Boarding'), findsOneWidget);

      await tester.tap(find.text('Notifs'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(notificationRequests, 1);
      expect(dashboardRequests, 1);
      expect(find.byTooltip('Refresh'), findsOneWidget);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(notificationRequests, 2);

      await tester.tap(find.text('More'));
      await tester.pump();
      expect(find.text('Test Driver'), findsWidgets);
      expect(find.text('Privacy'), findsOneWidget);
      expect(find.text('Log Out'), findsOneWidget);
      expect(dashboardRequests, 1);

      await tester.tap(find.text('Schedules'));
      await tester.pumpAndSettle();
      expect(find.text('Schedules'), findsWidgets);
      expect(find.text('No schedules are visible yet.'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Announcements'));
      await tester.pumpAndSettle();
      expect(find.text('Announcements'), findsWidgets);
      expect(find.text('No active announcements.'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Test Driver').first);
      await tester.pumpAndSettle();
      expect(find.text('Profile'), findsOneWidget);
      expect(find.text('Driver details'), findsOneWidget);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(profileRequests, 1);
      expect(dashboardRequests, 2);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('Driver Dashboard'), findsOneWidget);
      expect(dashboardRequests, 2);
    },
  );

  testWidgets('Driver logout remains confirmed', (tester) async {
    var loggedOut = false;
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode(_dashboardPayload),
        200,
        headers: const {'content-type': 'application/json'},
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: DriverDashboardScreen(
          session: session,
          onLogout: () => loggedOut = true,
          apiClient: ApiClient(
            client: client,
            baseUrl: 'https://example.test/api/mobile',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('More'));
    await tester.pump();
    await tester.tap(find.text('Log Out'));
    await tester.pumpAndSettle();

    expect(find.text('Log out?'), findsOneWidget);
    expect(loggedOut, isFalse);
    await tester.tap(find.widgetWithText(FilledButton, 'Log Out'));
    await tester.pump();
    expect(loggedOut, isTrue);
  });
}

const Map<String, Object?> _dashboardPayload = {
  'driver': {'full_name': 'Test Driver', 'is_active': true},
  'dashboard': {
    'can_operate': false,
    'current_status': 'No Active Trip',
    'status_message': 'No assigned bus is available for this driver.',
  },
  'assigned_bus': null,
  'active_trip': null,
  'active_trip_direction_correction': {'allowed': false, 'message': ''},
  'trip_direction_suggestion': {
    'direction': null,
    'label': null,
    'highlight': null,
    'message': 'No matching schedule found today.',
  },
  'active_trip_boarding_count': 0,
  'active_waiting_states': <Object>[],
  'waiting_counts': <Object>[],
  'pickup_points': <Object>[],
  'recent_boarding_logs': <Object>[],
  'visible_schedules': <Object>[],
  'announcements': <Object>[],
};

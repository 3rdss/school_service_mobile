import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_service_mobile/src/features/admin/admin_dashboard_screen.dart';
import 'package:school_service_mobile/src/services/api_client.dart';
import 'package:school_service_mobile/src/services/auth_session.dart';

void main() {
  const session = AuthSessionData(
    token: 'admin-token',
    payload: {
      'user': {
        'name': 'Casey Administrator',
        'role': 'admin',
        'approval_status': 'approved',
        'is_approved': true,
        'is_active': true,
      },
    },
  );

  testWidgets('uses Company terminology and five read-only destinations', (
    tester,
  ) async {
    final apiClient = _AdminApiClient();

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorSchemeSeed: const Color(0xFF146236)),
        home: AdminDashboardScreen(
          session: session,
          onLogout: () {},
          apiClient: apiClient,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(apiClient.dashboardRequests, 1);
    expect(find.text('Company Admin Dashboard'), findsOneWidget);
    expect(find.text('Barangay Admin Dashboard'), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Activity'), findsOneWidget);
    expect(find.text('Updates'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);

    await tester.tap(find.byType(NavigationDestination).at(1));
    await tester.pumpAndSettle();
    expect(find.text('Company Overview'), findsOneWidget);
    expect(apiClient.dashboardRequests, 1);

    await tester.tap(find.byType(NavigationDestination).at(1));
    await tester.pump();
    expect(apiClient.dashboardRequests, 1);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Company Admin Dashboard'), findsOneWidget);

    await tester.tap(find.byType(NavigationDestination).at(4));
    await tester.pumpAndSettle();
    expect(find.text('Open on Laravel Web'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Privacy'), 240);
    expect(find.text('Privacy'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Log Out'), 240);
    expect(find.text('Log Out'), findsOneWidget);
    expect(find.text('Approve Student'), findsNothing);
    expect(find.text('Delete Driver'), findsNothing);

    await tester.scrollUntilVisible(find.text('Management'), -240);
    await tester.tap(find.text('Management'));
    await tester.pumpAndSettle();
    expect(find.text('Students'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(find.text('Profile'), -240);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Company Admin details'), findsOneWidget);
    expect(find.text('North Star School Transport Company'), findsOneWidget);
  });

  testWidgets('remains usable at 320px with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: MaterialApp(
          theme: ThemeData(colorSchemeSeed: const Color(0xFF146236)),
          home: AdminDashboardScreen(
            session: session,
            onLogout: () {},
            apiClient: _AdminApiClient(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Open on Laravel Web'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _AdminApiClient extends ApiClient {
  int dashboardRequests = 0;

  @override
  Future<ApiResponse> get(String path, {String? token}) async {
    if (path != '/admin/dashboard') {
      return const ApiResponse(statusCode: 404, body: {'message': 'Missing'});
    }
    dashboardRequests += 1;
    return const ApiResponse(statusCode: 200, body: _dashboardBody);
  }
}

const _dashboardBody = <String, dynamic>{
  'dashboard': {
    'role': 'admin',
    'barangay': {'id': 7, 'name': 'North Star School Transport Company'},
  },
  'summary': {
    'total_students': 20,
    'total_parents': 18,
    'total_drivers': 4,
    'total_buses': 5,
    'total_routes': 3,
    'total_schedules': 6,
    'total_pickup_points': 9,
    'active_trips': 2,
    'available_buses': 3,
    'active_waiting_requests': 1,
    'active_announcements': 2,
    'submitted_feedback': 1,
    'overspeed_events': 0,
  },
  'web_urls': {
    'dashboard': 'https://example.test/admin/dashboard',
    'students': 'https://example.test/admin/students',
    'parents': 'https://example.test/admin/parents',
    'drivers': 'https://example.test/admin/drivers',
    'buses': 'https://example.test/admin/buses',
    'routes': 'https://example.test/admin/routes',
    'schedules': 'https://example.test/admin/schedules',
    'pickup_points': 'https://example.test/admin/pickup-points',
    'announcements': 'https://example.test/admin/announcements',
    'live_monitoring': 'https://example.test/admin/live-monitoring',
    'analytics': 'https://example.test/admin/analytics',
    'audit_logs': 'https://example.test/admin/audit-logs',
    'feedback': 'https://example.test/admin/student-feedback',
    'trip_history': 'https://example.test/admin/trip-history',
    'overspeed': 'https://example.test/admin/overspeed',
  },
  'recent_activities': [
    {
      'type': 'Trip Started',
      'details': 'Driver One started Bus One.',
      'date': 'Sep 23, 2026 08:00 AM',
    },
  ],
  'recent_announcements': [
    {
      'title': 'Service Update',
      'body': 'Morning service is operating normally.',
      'date': 'Sep 23, 2026 07:00 AM',
    },
  ],
  'recent_feedback': [
    {
      'subject': 'Pickup concern',
      'student_name': 'Student One',
      'category': 'service',
      'status': 'submitted',
      'date': 'Sep 23, 2026 09:00 AM',
    },
  ],
};

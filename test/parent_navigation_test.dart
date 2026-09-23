import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:school_service_mobile/src/features/parent/parent_dashboard_screen.dart';
import 'package:school_service_mobile/src/services/api_client.dart';
import 'package:school_service_mobile/src/services/auth_session.dart';

void main() {
  const session = AuthSessionData(
    token: 'parent-token',
    payload: {
      'user': {
        'name': 'Test Parent',
        'role': 'parent',
        'approval_status': 'approved',
        'is_approved': true,
        'email': 'parent@example.test',
        'contact_number': '00000000000',
      },
      'profile': {
        'full_name': 'Test Parent',
        'student_id_number': 'STU-001',
        'relationship': 'Mother',
      },
    },
  );

  testWidgets('Parent uses five focused destinations and linked Student page', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/notifications')) {
        return http.Response(
          jsonEncode({
            'data': {'notifications': <Object>[]},
          }),
          200,
          headers: const {'content-type': 'application/json'},
        );
      }

      return http.Response(
        jsonEncode({
          'parent': {
            'barangay_id': 1,
            'full_name': 'Test Parent',
            'student_id_number': 'STU-001',
            'relationship': 'Mother',
            'approval_status': 'approved',
            'is_approved': true,
          },
          'linked_student': {
            'full_name': 'Test Child',
            'student_id_number': 'STU-001',
            'approval_status': 'approved',
            'is_approved': true,
          },
          'dashboard': {
            'can_monitor': true,
            'current_status': 'No Active Request',
            'tracking_message': 'No active request right now.',
          },
          'bus_trip_summary': null,
          'active_waiting_state': null,
          'latest_closed_cannot_wait_state': null,
          'latest_boarding': null,
          'pickup_points': <Object>[],
          'announcements': <Object>[],
        }),
        200,
        headers: const {'content-type': 'application/json'},
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: ParentDashboardScreen(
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
    expect(find.text('Child'), findsOneWidget);
    expect(find.text('Tracking'), findsOneWidget);
    expect(find.text('Notifs'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);

    await tester.tap(find.text('Child'));
    await tester.pump();
    expect(find.text('Linked Student'), findsOneWidget);
    expect(find.text('Test Child'), findsOneWidget);

    await tester.tap(find.text('More'));
    await tester.pump();
    expect(find.text('Privacy'), findsOneWidget);
    expect(find.text('Log Out'), findsOneWidget);

    await tester.tap(find.text('Test Parent'));
    await tester.pumpAndSettle();
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Parent details'), findsOneWidget);
    expect(find.text('Linked Student ID'), findsOneWidget);
    expect(find.text('STU-001'), findsOneWidget);
    expect(find.text('Relationship'), findsOneWidget);
    expect(find.text('Mother'), findsOneWidget);
    expect(find.text('parent@example.test'), findsOneWidget);
  });
}

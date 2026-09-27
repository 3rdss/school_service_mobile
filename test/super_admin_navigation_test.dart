import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_service_mobile/src/features/super_admin/super_admin_dashboard_screen.dart';
import 'package:school_service_mobile/src/services/api_client.dart';
import 'package:school_service_mobile/src/services/auth_session.dart';

void main() {
  const session = AuthSessionData(
    token: 'super-admin-token',
    payload: {
      'user': {
        'name': 'System Owner',
        'role': 'super_admin',
        'approval_status': 'approved',
        'is_approved': true,
        'is_active': true,
      },
    },
  );

  testWidgets('uses five read-only Super Admin destinations', (tester) async {
    final apiClient = _SuperAdminApiClient();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorSchemeSeed: const Color(0xFF146236)),
        home: SuperAdminDashboardScreen(
          session: session,
          onLogout: () {},
          apiClient: apiClient,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(apiClient.dashboardRequests, 1);
    expect(find.text('Super Admin Dashboard'), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Companies'), findsWidgets);
    expect(find.text('Operations'), findsOneWidget);
    expect(find.text('Inbox'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    expect(find.text('Barangay Health'), findsNothing);
    expect(find.text('Barangay Summary Cards'), findsNothing);

    await tester.tap(find.byType(NavigationDestination).at(1));
    await tester.pumpAndSettle();
    expect(find.text('Company Summaries'), findsOneWidget);
    expect(find.text('Alpha School Transport'), findsOneWidget);
    expect(find.text('Admins'), findsOneWidget);
    expect(find.text('Company Admins'), findsNothing);
    expect(apiClient.dashboardRequests, 1);

    await tester.tap(find.byType(NavigationDestination).at(1));
    await tester.pump();
    expect(apiClient.dashboardRequests, 1);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Super Admin Dashboard'), findsOneWidget);

    await tester.tap(find.byType(NavigationDestination).at(2));
    await tester.pumpAndSettle();
    expect(find.text('Buses'), findsOneWidget);
    expect(find.text('Routes'), findsOneWidget);
    expect(find.text('Buses / Routes'), findsNothing);
    expect(find.text('Running now'), findsNothing);

    await tester.tap(find.byType(NavigationDestination).at(4));
    await tester.pumpAndSettle();
    expect(find.text('Company Management'), findsOneWidget);
    expect(find.text('Privacy'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Log Out'), 240);
    expect(find.text('Log Out'), findsOneWidget);
    expect(find.text('Create Company'), findsNothing);
    expect(find.text('Delete Company'), findsNothing);

    await tester.scrollUntilVisible(find.text('Profile'), -240);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Super Admin details'), findsOneWidget);
  });

  testWidgets('renders at 320px with large text without an exception', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: MaterialApp(
          theme: ThemeData(colorSchemeSeed: const Color(0xFF146236)),
          home: SuperAdminDashboardScreen(
            session: session,
            onLogout: () {},
            apiClient: _SuperAdminApiClient(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Inbox'));
    await tester.pumpAndSettle();
    expect(find.text('Contact Requests'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}

class _SuperAdminApiClient extends ApiClient {
  int dashboardRequests = 0;

  @override
  Future<ApiResponse> get(String path, {String? token}) async {
    if (path != '/super-admin/dashboard') {
      return const ApiResponse(statusCode: 404, body: {'message': 'Missing'});
    }
    dashboardRequests += 1;
    return const ApiResponse(statusCode: 200, body: _dashboardBody);
  }
}

const _dashboardBody = <String, dynamic>{
  'dashboard': {'role': 'super_admin'},
  'summary': {
    'unread_contact_requests': 2,
    'total_barangays': 1,
    'active_barangays': 1,
    'inactive_barangays': 0,
    'total_barangay_admins': 1,
    'active_barangay_admins': 1,
    'inactive_barangay_admins': 0,
    'total_students': 20,
    'total_parents': 18,
    'total_drivers': 4,
    'total_buses': 5,
    'total_routes': 3,
    'active_trips': 2,
  },
  'web_urls': {
    'dashboard': 'https://example.test/superadmin/dashboard',
    'management': 'https://example.test/superadmin/management',
    'contact_requests': 'https://example.test/superadmin/contact-requests',
  },
  'barangays': [
    {
      'id': 1,
      'name': 'Alpha School Transport',
      'is_active': true,
      'admins_total': 1,
      'admins_active': 1,
      'admins_inactive': 0,
      'students': 20,
      'parents': 18,
      'drivers': 4,
      'buses': 5,
      'routes': 3,
      'available_buses': 3,
      'maintenance_buses': 1,
      'not_available_buses': 1,
      'active_trips': 2,
      'last_activity_label': 'Sep 23, 2026 10:00 AM',
      'summary_url': 'https://example.test/superadmin/companies/1',
    },
  ],
};

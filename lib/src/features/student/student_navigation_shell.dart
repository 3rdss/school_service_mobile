import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/auth_session.dart';
import '../notifications/mobile_notifications_screen.dart';
import 'student_bus_selection_controller.dart';
import 'student_dashboard_screen.dart';
import 'student_live_tracking_screen.dart';
import 'student_more_screen.dart';
import 'student_qr_screen.dart';

enum StudentDestination { home, tracking, qr, notifications, more }

class StudentNavigationShell extends StatefulWidget {
  const StudentNavigationShell({
    super.key,
    required this.session,
    required this.onLogout,
    this.apiClient = const ApiClient(),
  });

  final AuthSessionData session;
  final VoidCallback onLogout;
  final ApiClient apiClient;

  @override
  State<StudentNavigationShell> createState() => _StudentNavigationShellState();
}

class _StudentNavigationShellState extends State<StudentNavigationShell> {
  StudentDestination _destination = StudentDestination.home;
  final StudentBusSelectionController _busSelection =
      StudentBusSelectionController();
  late final List<Widget?> _pages = List<Widget?>.filled(
    StudentDestination.values.length,
    null,
  );

  @override
  void initState() {
    super.initState();
    _pages[StudentDestination.home.index] = StudentDashboardScreen(
      session: widget.session,
      onLogout: widget.onLogout,
      apiClient: widget.apiClient,
      embeddedInNavigationShell: true,
      busSelection: _busSelection,
      onOpenTracking: () =>
          _selectDestination(StudentDestination.tracking.index),
    );
  }

  Widget _buildPage(StudentDestination destination) {
    return switch (destination) {
      StudentDestination.home => _pages[destination.index]!,
      StudentDestination.tracking => StudentLiveTrackingScreen(
        session: widget.session,
        apiClient: widget.apiClient,
        busSelection: _busSelection,
      ),
      StudentDestination.qr => StudentQrScreen(
        session: widget.session,
        apiClient: widget.apiClient,
      ),
      StudentDestination.notifications => MobileNotificationsScreen(
        session: widget.session,
        apiClient: widget.apiClient,
      ),
      StudentDestination.more => StudentMoreScreen(
        session: widget.session,
        onLogout: widget.onLogout,
        apiClient: widget.apiClient,
      ),
    };
  }

  void _selectDestination(int index) {
    final next = StudentDestination.values[index];
    if (next == _destination) {
      return;
    }

    if (!widget.session.isApproved &&
        (next == StudentDestination.tracking ||
            next == StudentDestination.qr)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Live tracking and QR boarding are available after approval.',
            ),
          ),
        );
      return;
    }

    setState(() {
      _destination = next;
      _pages[index] ??= _buildPage(next);
    });
  }

  void _returnHome() {
    if (_destination == StudentDestination.home) {
      return;
    }
    setState(() => _destination = StudentDestination.home);
  }

  @override
  void dispose() {
    _busSelection.dispose();
    super.dispose();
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
          iconTheme: WidgetStateProperty.resolveWith((states) {
            return IconThemeData(
              color: states.contains(WidgetState.selected)
                  ? const Color(0xFF146236)
                  : const Color(0xFF405448),
            );
          }),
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
        canPop: _destination == StudentDestination.home,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) {
            _returnHome();
          }
        },
        child: Scaffold(
          body: IndexedStack(
            index: _destination.index,
            children: List<Widget>.generate(_pages.length, (index) {
              return _pages[index] ?? const SizedBox.shrink();
            }),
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
                  tooltip: 'Student home',
                ),
                NavigationDestination(
                  icon: Icon(Icons.location_on_outlined),
                  selectedIcon: Icon(Icons.location_on),
                  label: 'Tracking',
                  tooltip: 'Live tracking',
                ),
                NavigationDestination(
                  icon: Icon(Icons.qr_code_2_outlined),
                  selectedIcon: Icon(Icons.qr_code_2),
                  label: 'QR',
                  tooltip: 'My boarding QR',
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
                  tooltip: 'More student options',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

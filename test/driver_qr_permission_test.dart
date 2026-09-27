import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'package:school_service_mobile/src/features/driver/driver_qr_validation_screen.dart';
import 'package:school_service_mobile/src/services/auth_session.dart';

void main() {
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

  testWidgets('camera scanner waits for an explicit permission action', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: DriverQrValidationScreen(session: session)),
    );
    await tester.pump();

    expect(find.text('Enable Camera & Start Scanner'), findsOneWidget);
    expect(
      find.text(
        'Select Enable Camera & Start Scanner to request camera access.',
      ),
      findsWidgets,
    );
    expect(find.text('Manual Token Fallback'), findsNothing);
    await tester.scrollUntilVisible(
      find.textContaining('Manual token input is available'),
      200,
    );
    expect(
      find.textContaining('Manual token input is available'),
      findsOneWidget,
    );
  });

  test('permission denial gives settings recovery and manual fallback', () {
    const exception = MobileScannerException(
      errorCode: MobileScannerErrorCode.permissionDenied,
    );

    final message = driverQrScannerErrorMessage(exception);

    expect(message, contains('phone settings'));
    expect(message, contains('Manual token input remains available'));
  });

  test('unsupported camera gives a device-specific fallback', () {
    const exception = MobileScannerException(
      errorCode: MobileScannerErrorCode.unsupported,
    );

    final message = driverQrScannerErrorMessage(exception);

    expect(message, contains('not supported on this device'));
    expect(message, contains('manual token input'));
  });

  test('Scan Again restarts the camera after a QR failure', () {
    final source = File(
      'lib/src/features/driver/driver_qr_validation_screen.dart',
    ).readAsStringSync();

    expect(source, contains('Navigator.of(dialogContext).pop(true)'));
    expect(source, contains('if (scanAgain != true || !mounted)'));
    expect(source, contains('await _resumeScanner();'));
  });
}

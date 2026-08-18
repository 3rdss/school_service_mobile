import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:school_service_mobile/main.dart';
import 'package:school_service_mobile/src/features/privacy/mobile_privacy_acceptance_screen.dart';
import 'package:school_service_mobile/src/services/auth_session.dart';
import 'package:school_service_mobile/src/services/credential_storage.dart';
import 'package:school_service_mobile/src/widgets/privacy_agreement_action.dart';

void main() {
  test('automatic invalid-session logout is limited to student and parent', () {
    expect(shouldAutomaticallyEndInvalidSession('student'), isTrue);
    expect(shouldAutomaticallyEndInvalidSession('parent'), isTrue);
    expect(shouldAutomaticallyEndInvalidSession('driver'), isFalse);
    expect(shouldAutomaticallyEndInvalidSession('admin'), isFalse);
    expect(shouldAutomaticallyEndInvalidSession('super_admin'), isFalse);
  });

  testWidgets('renders the school service login screen', (tester) async {
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(
      SchoolServiceApp(
        authSession: AuthSession(credentialStorage: EmptyCredentialStorage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('School Service Monitoring'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(find.text('Log in'), findsOneWidget);
    expect(find.text('Privacy Notice & User Agreement'), findsOneWidget);
    expect(find.text('Create an account'), findsNothing);
    expect(find.text('Create student account'), findsNothing);
    expect(find.text('Create parent account'), findsNothing);
  });

  testWidgets('privacy menu keeps logout available', (tester) async {
    var loggedOut = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [PrivacyAgreementAction(onLogout: () => loggedOut = true)],
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();

    expect(find.text('Privacy Notice & User Agreement'), findsOneWidget);
    expect(find.text('Log out'), findsOneWidget);

    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();

    expect(loggedOut, isTrue);
  });

  testWidgets('privacy menu can include student feedback', (tester) async {
    var feedbackOpened = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              PrivacyAgreementAction(
                onFeedback: () => feedbackOpened = true,
                onLogout: () {},
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();

    expect(find.text('Submit Feedback'), findsOneWidget);

    await tester.tap(find.text('Submit Feedback'));
    await tester.pumpAndSettle();

    expect(feedbackOpened, isTrue);
  });

  testWidgets('mobile privacy gate requires explicit agreement', (
    tester,
  ) async {
    const session = AuthSessionData(
      token: 'test-token',
      payload: {
        'user': {'name': 'Test User', 'role': 'student'},
        'privacy_terms': {'accepted': false, 'current_version': '1.0'},
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MobilePrivacyAcceptanceScreen(
          session: session,
          authSession: AuthSession(),
          onAccepted: (_) {},
          onLogout: () {},
        ),
      ),
    );

    expect(
      find.text('Review and accept version 1.0 before continuing.'),
      findsOneWidget,
    );

    var agreeButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'I Agree & Continue'),
    );
    expect(agreeButton.onPressed, isNull);

    await tester.tap(find.byType(Checkbox));
    await tester.pump();

    agreeButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'I Agree & Continue'),
    );
    expect(agreeButton.onPressed, isNotNull);
  });
}

class EmptyCredentialStorage implements CredentialStorage {
  @override
  Future<void> deleteToken() async {}

  @override
  Future<String?> readToken() async => null;

  @override
  Future<void> writeToken(String token) async {}
}

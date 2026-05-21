import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:school_service_mobile/main.dart';

void main() {
  testWidgets('renders the school service login screen', (tester) async {
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(const SchoolServiceApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('School Service'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(find.text('Sign in'), findsOneWidget);
  });
}

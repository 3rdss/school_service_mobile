import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_service_mobile/src/services/api_client.dart';

void main() {
  tearDown(() {
    ApiClient.onSessionInvalidated = null;
  });

  test(
    'reports a revoked authenticated token to the app session gate',
    () async {
      String? invalidationMessage;
      ApiClient.onSessionInvalidated = (message) {
        invalidationMessage = message;
      };
      final client = ApiClient(
        baseUrl: 'https://example.test/api/mobile',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({'message': 'Unauthenticated.'}),
            401,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );

      await client.get('/me', token: 'revoked-token');

      expect(invalidationMessage, 'Unauthenticated.');
    },
  );

  test('fails a stalled request with an explicit timeout message', () async {
    final client = ApiClient(
      baseUrl: 'https://example.test/api/mobile',
      requestTimeout: const Duration(milliseconds: 10),
      client: MockClient((_) => Completer<http.Response>().future),
    );

    await expectLater(
      client.post('/driver/location/update'),
      throwsA(
        isA<ApiClientException>().having(
          (exception) => exception.message,
          'message',
          contains('too long to respond'),
        ),
      ),
    );
  });

  test('reports the explicit inactive-account response', () async {
    String? invalidationMessage;
    ApiClient.onSessionInvalidated = (message) {
      invalidationMessage = message;
    };
    final client = ApiClient(
      baseUrl: 'https://example.test/api/mobile',
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'message':
                'This account is inactive. Please contact your administrator.',
          }),
          403,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );

    await client.get('/me', token: 'inactive-token');

    expect(
      invalidationMessage,
      'This account is inactive. Please contact your administrator.',
    );
  });

  test('does not report an ordinary authorization failure', () async {
    var invalidated = false;
    ApiClient.onSessionInvalidated = (_) {
      invalidated = true;
    };
    final client = ApiClient(
      baseUrl: 'https://example.test/api/mobile',
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({'message': 'Unauthorized action.'}),
          403,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );

    await client.get('/restricted', token: 'valid-token');

    expect(invalidated, isFalse);
  });

  test(
    'does not report failed login because no session token was sent',
    () async {
      var invalidated = false;
      ApiClient.onSessionInvalidated = (_) {
        invalidated = true;
      };
      final client = ApiClient(
        baseUrl: 'https://example.test/api/mobile',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({'message': 'Invalid credentials.'}),
            401,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );

      await client.post('/login');

      expect(invalidated, isFalse);
    },
  );
}

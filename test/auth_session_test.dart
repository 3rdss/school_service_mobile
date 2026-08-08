import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:school_service_mobile/src/services/api_client.dart';
import 'package:school_service_mobile/src/services/auth_session.dart';
import 'package:school_service_mobile/src/services/credential_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test(
    'loads an encrypted token without persisting a profile payload',
    () async {
      final credentials = MemoryCredentialStorage('secure-token');
      final session = AuthSession(credentialStorage: credentials);

      final loaded = await session.load();

      expect(loaded?.token, 'secure-token');
      expect(loaded?.payload, isEmpty);
    },
  );

  test(
    'migrates a legacy plaintext token once and removes legacy data',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'mobile_auth_token': 'legacy-token',
        'mobile_auth_payload': '{"user":{"name":"Legacy User"}}',
      });
      final credentials = MemoryCredentialStorage();
      final session = AuthSession(credentialStorage: credentials);

      final loaded = await session.load();
      final prefs = await SharedPreferences.getInstance();

      expect(loaded?.token, 'legacy-token');
      expect(credentials.token, 'legacy-token');
      expect(prefs.containsKey('mobile_auth_token'), isFalse);
      expect(prefs.containsKey('mobile_auth_payload'), isFalse);
    },
  );

  test('clear removes encrypted and legacy session data', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'mobile_auth_token': 'legacy-token',
      'mobile_auth_payload': '{}',
    });
    final credentials = MemoryCredentialStorage('secure-token');
    final session = AuthSession(credentialStorage: credentials);

    await session.clear();
    final prefs = await SharedPreferences.getInstance();

    expect(credentials.token, isNull);
    expect(prefs.containsKey('mobile_auth_token'), isFalse);
    expect(prefs.containsKey('mobile_auth_payload'), isFalse);
  });

  test(
    'logout clears local credentials even when the API is unavailable',
    () async {
      final credentials = MemoryCredentialStorage('secure-token');
      final session = AuthSession(
        apiClient: FailingLogoutApiClient(),
        credentialStorage: credentials,
      );

      await expectLater(
        session.logout('secure-token'),
        throwsA(isA<ApiClientException>()),
      );

      expect(credentials.token, isNull);
    },
  );
}

class MemoryCredentialStorage implements CredentialStorage {
  MemoryCredentialStorage([this.token]);

  String? token;

  @override
  Future<void> deleteToken() async {
    token = null;
  }

  @override
  Future<String?> readToken() async => token;

  @override
  Future<void> writeToken(String value) async {
    token = value;
  }
}

class FailingLogoutApiClient extends ApiClient {
  @override
  Future<ApiResponse> post(
    String path, {
    Map<String, dynamic>? body,
    String? token,
  }) {
    throw const ApiClientException('API unavailable.');
  }
}

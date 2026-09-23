import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'credential_storage.dart';

class AuthSessionData {
  const AuthSessionData({required this.token, required this.payload});

  final String token;
  final Map<String, dynamic> payload;

  Map<String, dynamic> get user {
    final value = payload['user'];
    return value is Map<String, dynamic> ? value : <String, dynamic>{};
  }

  String get role => (user['role'] ?? '').toString();
  String get name => (user['name'] ?? 'User').toString();
  String get approvalStatus =>
      (user['approval_status'] ?? 'unknown').toString();
  bool get isApproved => user['is_approved'] == true;
  bool get isActive => user['is_active'] != false;

  Map<String, dynamic> get privacyTerms {
    final value = payload['privacy_terms'];
    return value is Map<String, dynamic> ? value : <String, dynamic>{};
  }

  bool get hasAcceptedCurrentPrivacyTerms => privacyTerms['accepted'] == true;
  String get currentPrivacyTermsVersion =>
      (privacyTerms['current_version'] ?? '').toString();
}

class AuthSession {
  AuthSession({
    ApiClient apiClient = const ApiClient(),
    CredentialStorage credentialStorage = const SecureCredentialStorage(),
  }) : _apiClient = apiClient,
       _credentialStorage = credentialStorage;

  static const _legacyTokenKey = 'mobile_auth_token';
  static const _legacyPayloadKey = 'mobile_auth_payload';

  final ApiClient _apiClient;
  final CredentialStorage _credentialStorage;

  Future<AuthSessionData?> load() async {
    var token = await _credentialStorage.readToken();
    final prefs = await SharedPreferences.getInstance();
    final legacyToken = prefs.getString(_legacyTokenKey);

    if ((token == null || token.isEmpty) &&
        legacyToken != null &&
        legacyToken.isNotEmpty) {
      await _credentialStorage.writeToken(legacyToken);
      token = legacyToken;
    }

    await _clearLegacyPreferences(prefs);

    if (token == null || token.isEmpty) {
      return null;
    }

    return AuthSessionData(token: token, payload: const <String, dynamic>{});
  }

  Future<AuthSessionData> login({
    required String email,
    required String password,
  }) async {
    final response = await _apiClient
        .post(
          '/login',
          body: {
            'email': email.trim().toLowerCase(),
            'password': password,
            'device_name': 'Flutter App',
          },
        )
        .onError<ApiClientException>((exception, stackTrace) {
          throw AuthException(exception.message);
        });

    if (!response.isOk) {
      throw AuthException(response.message);
    }

    final token = response.body['token']?.toString();
    if (token == null || token.isEmpty) {
      throw const AuthException(
        'Login succeeded but no mobile token was returned.',
      );
    }

    await _save(token);
    return AuthSessionData(token: token, payload: response.body);
  }

  Future<AuthSessionData> refreshMe(String token) async {
    final response = await _apiClient.get('/me', token: token);

    if (!response.isOk) {
      await clear();
      throw AuthException(response.message);
    }

    final payload = <String, dynamic>{...response.body, 'token': token};
    await _save(token);
    return AuthSessionData(token: token, payload: payload);
  }

  Future<AuthSessionData> acceptPrivacyTerms(String token) async {
    final response = await _apiClient.post(
      '/privacy-agreement/accept',
      token: token,
      body: const {'accepted': true},
    );

    if (!response.isOk) {
      throw AuthException(response.message);
    }

    return refreshMe(token);
  }

  Future<void> logout(String token) async {
    try {
      await _apiClient.post('/logout', token: token);
    } finally {
      await clear();
    }
  }

  Future<void> clear() async {
    await _credentialStorage.deleteToken();
    final prefs = await SharedPreferences.getInstance();
    await _clearLegacyPreferences(prefs);
  }

  Future<void> _save(String token) async {
    await _credentialStorage.writeToken(token);
    final prefs = await SharedPreferences.getInstance();
    await _clearLegacyPreferences(prefs);
  }

  Future<void> _clearLegacyPreferences(SharedPreferences prefs) async {
    await prefs.remove(_legacyTokenKey);
    await prefs.remove(_legacyPayloadKey);
  }
}

class AuthException implements Exception {
  const AuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

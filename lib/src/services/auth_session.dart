import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';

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
  AuthSession({ApiClient apiClient = const ApiClient()})
    : _apiClient = apiClient;

  static const _tokenKey = 'mobile_auth_token';
  static const _payloadKey = 'mobile_auth_payload';

  final ApiClient _apiClient;

  Future<AuthSessionData?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_tokenKey);
    final payloadJson = prefs.getString(_payloadKey);

    if (token == null || token.isEmpty || payloadJson == null) {
      return null;
    }

    try {
      final decoded = jsonDecode(payloadJson);
      if (decoded is Map<String, dynamic>) {
        return AuthSessionData(token: token, payload: decoded);
      }
    } catch (_) {
      await clear();
    }

    return null;
  }

  Future<AuthSessionData> login({
    required String email,
    required String password,
  }) async {
    final response = await _apiClient
        .post(
          '/login',
          body: {
            'email': email.trim(),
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

    await _save(token, response.body);
    return AuthSessionData(token: token, payload: response.body);
  }

  Future<AuthSessionData> refreshMe(String token) async {
    final response = await _apiClient.get('/me', token: token);

    if (!response.isOk) {
      await clear();
      throw AuthException(response.message);
    }

    final payload = <String, dynamic>{...response.body, 'token': token};
    await _save(token, payload);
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_payloadKey);
  }

  Future<void> _save(String token, Map<String, dynamic> payload) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
    await prefs.setString(_payloadKey, jsonEncode(payload));
  }
}

class AuthException implements Exception {
  const AuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

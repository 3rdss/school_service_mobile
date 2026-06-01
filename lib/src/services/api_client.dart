import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';

class ApiResponse {
  const ApiResponse({required this.statusCode, required this.body});

  final int statusCode;
  final Map<String, dynamic> body;

  bool get isOk => statusCode >= 200 && statusCode < 300;

  String get message {
    final value = body['message'];
    return value is String && value.isNotEmpty
        ? value
        : 'Something went wrong. Please try again.';
  }
}

class ApiClient {
  const ApiClient({http.Client? client}) : _client = client;

  final http.Client? _client;

  http.Client get _http => _client ?? http.Client();

  Future<ApiResponse> get(String path, {String? token}) {
    return _send('GET', path, token: token);
  }

  Future<ApiResponse> post(
    String path, {
    Map<String, dynamic>? body,
    String? token,
  }) {
    return _send('POST', path, body: body, token: token);
  }

  Future<ApiResponse> delete(
    String path, {
    Map<String, dynamic>? body,
    String? token,
  }) {
    return _send('DELETE', path, body: body, token: token);
  }

  Future<ApiResponse> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? token,
  }) async {
    final uri = Uri.parse('${ApiConfig.mobileBaseUrl}$path');
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      'ngrok-skip-browser-warning': 'true',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };

    final http.Response response;
    try {
      response = switch (method) {
        'GET' => await _http.get(uri, headers: headers),
        'DELETE' => await _http.delete(
          uri,
          headers: headers,
          body: jsonEncode(body ?? {}),
        ),
        _ => await _http.post(
          uri,
          headers: headers,
          body: jsonEncode(body ?? {}),
        ),
      };
    } on SocketException {
      throw ApiClientException(
        'Unable to reach the API server at ${ApiConfig.mobileBaseUrl}.',
      );
    } on http.ClientException catch (exception) {
      throw ApiClientException(
        'Unable to reach the API server at ${ApiConfig.mobileBaseUrl}. ${exception.message}',
      );
    }

    return ApiResponse(
      statusCode: response.statusCode,
      body: _decodeBody(response.body),
    );
  }

  Map<String, dynamic> _decodeBody(String body) {
    if (body.isEmpty) {
      return <String, dynamic>{};
    }

    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }

    return <String, dynamic>{'data': decoded};
  }
}

class ApiClientException implements Exception {
  const ApiClientException(this.message);

  final String message;

  @override
  String toString() => message;
}

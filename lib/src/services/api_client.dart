import 'dart:async';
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
  const ApiClient({
    http.Client? client,
    String? baseUrl,
    Duration requestTimeout = const Duration(seconds: 20),
  }) : _client = client,
       _baseUrl = baseUrl,
       _requestTimeout = requestTimeout;

  static void Function(String message)? onSessionInvalidated;

  final http.Client? _client;
  final String? _baseUrl;
  final Duration _requestTimeout;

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

  Future<ApiResponse> put(
    String path, {
    Map<String, dynamic>? body,
    String? token,
  }) {
    return _send('PUT', path, body: body, token: token);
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
    final baseUrl = _baseUrl ?? ApiConfig.mobileBaseUrl;
    final uri = Uri.parse('$baseUrl$path');
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };

    final http.Response response;
    try {
      response = await (switch (method) {
        'GET' => _http.get(uri, headers: headers),
        'DELETE' => _http.delete(
          uri,
          headers: headers,
          body: jsonEncode(body ?? {}),
        ),
        'PUT' => _http.put(uri, headers: headers, body: jsonEncode(body ?? {})),
        _ => _http.post(uri, headers: headers, body: jsonEncode(body ?? {})),
      }).timeout(_requestTimeout);
    } on SocketException {
      throw ApiClientException(
        'Unable to reach the API server at ${ApiConfig.mobileBaseUrl}.',
      );
    } on http.ClientException catch (exception) {
      throw ApiClientException(
        'Unable to reach the API server at ${ApiConfig.mobileBaseUrl}. ${exception.message}',
      );
    } on TimeoutException {
      throw const ApiClientException(
        'The server took too long to respond. Please check the connection and try again.',
      );
    }

    final apiResponse = ApiResponse(
      statusCode: response.statusCode,
      body: _decodeBody(response, uri),
    );

    final isAuthenticatedRequest = token != null && token.isNotEmpty;
    final isInactiveResponse =
        response.statusCode == 403 &&
        apiResponse.message.toLowerCase().contains('inactive');
    if (isAuthenticatedRequest &&
        (response.statusCode == 401 || isInactiveResponse)) {
      onSessionInvalidated?.call(apiResponse.message);
    }

    return apiResponse;
  }

  Map<String, dynamic> _decodeBody(http.Response response, Uri requestUri) {
    if (response.body.isEmpty) {
      return <String, dynamic>{};
    }

    final contentType = response.headers['content-type'] ?? 'unknown';
    final normalizedContentType = contentType.toLowerCase();
    final isJsonResponse =
        normalizedContentType.contains('application/json') ||
        normalizedContentType.contains('+json');
    final looksLikeHtml =
        response.body.trimLeft().startsWith('<!DOCTYPE') ||
        response.body.trimLeft().startsWith('<html') ||
        response.body.trimLeft().startsWith('<body');

    if (!isJsonResponse || looksLikeHtml) {
      throw ApiClientException(
        'API request failed with status ${response.statusCode} for $requestUri (content-type: $contentType). Expected JSON but received a non-JSON response.',
      );
    }

    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }

      return <String, dynamic>{'data': decoded};
    } on FormatException {
      throw ApiClientException(
        'API request failed with status ${response.statusCode} for $requestUri (content-type: $contentType). Expected JSON but received an unexpected response format.',
      );
    }
  }
}

class ApiClientException implements Exception {
  const ApiClientException(this.message);

  final String message;

  @override
  String toString() => message;
}

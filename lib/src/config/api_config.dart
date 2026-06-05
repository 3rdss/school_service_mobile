class ApiConfig {
  const ApiConfig._();

  static const String mobileBaseUrl = String.fromEnvironment(
    'MOBILE_API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000/api/mobile',
  );

  static const String _webBaseUrlOverride = String.fromEnvironment(
    'MOBILE_WEB_BASE_URL',
  );

  static String get webBaseUrl {
    final override = _normalizeBaseUrl(_webBaseUrlOverride);
    if (override.isNotEmpty) {
      return override;
    }

    final mobileBase = _normalizeBaseUrl(mobileBaseUrl);
    const mobileSuffix = '/api/mobile';
    if (mobileBase.endsWith(mobileSuffix)) {
      return mobileBase.substring(0, mobileBase.length - mobileSuffix.length);
    }

    return '';
  }

  static Uri? webUri(String path) {
    final baseUrl = webBaseUrl;
    if (baseUrl.isEmpty) {
      return null;
    }

    return Uri.tryParse('$baseUrl$path');
  }

  static String _normalizeBaseUrl(String value) {
    var normalized = value.trim();
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }
}

class ApiConfig {
  const ApiConfig._();

  static const String mobileBaseUrl = String.fromEnvironment(
    'MOBILE_API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000/api/mobile',
  );
}

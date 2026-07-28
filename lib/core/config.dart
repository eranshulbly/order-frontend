/// App-wide configuration.
///
/// The API base URL can be overridden at build/run time without editing code:
///   flutter run --dart-define=API_BASE_URL=http://192.168.1.10:5002
///
/// Defaults to localhost:5002 (the wms-tool Flask backend, served via nginx;
/// the /api/v1/* routes formerly provided by wms-v2-backend now live there).
/// Note for the Android emulator: localhost refers to the emulator itself, so
/// use 10.0.2.2 to reach the host machine — pass
/// --dart-define=API_BASE_URL=http://10.0.2.2:5002.
class AppConfig {
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://localhost:5002',
  );

  /// All backend routes live under this prefix.
  static String get apiRoot => '$apiBaseUrl/api/v1';
}

/// App-wide configuration.
///
/// The API base URL can be overridden at build/run time without editing code:
///   flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000
///
/// Defaults to localhost:8000 (the FastAPI backend). Note for the Android
/// emulator: localhost refers to the emulator itself, so use 10.0.2.2 to reach
/// the host machine — pass --dart-define=API_BASE_URL=http://10.0.2.2:8000.
class AppConfig {
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://localhost:8000',
  );

  /// All backend routes live under this prefix.
  static String get apiRoot => '$apiBaseUrl/api/v1';
}

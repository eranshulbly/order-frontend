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
  /// Defaults to **production**, not localhost.
  ///
  /// It was the other way round, and the failure mode was silent and expensive:
  /// forgetting `--dart-define` on a release build produced an APK that looked
  /// fine, installed fine, and could never reach a server — every rep given it
  /// would report "the app doesn't work" with nothing in any log to explain it.
  ///
  /// Inverted, the worst case is a developer who forgets the define and talks to
  /// production, which is immediately obvious (real dealers, real orders) and
  /// caught in seconds. A build that ships to the field is the one that must be
  /// right by default.
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://warehub.duckdns.org',
  );

  /// All backend routes live under this prefix.
  static String get apiRoot => '$apiBaseUrl/api/v1';
}

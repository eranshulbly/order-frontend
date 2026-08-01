import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/api_client.dart';
import '../core/config.dart';
import '../models/models.dart';

/// Immutable auth state. Logged out == token is null.
class AuthState {
  final bool initializing; // true while we restore a persisted token on boot
  final String? token;
  final CurrentUser? user;

  /// Why restoring the session failed, when it failed for a reason that is not
  /// "this token is no longer valid" — the server was unreachable, or took too
  /// long to answer. The token is deliberately kept in that case, so a retry can
  /// recover the session; the splash shows this message instead of spinning.
  final String? restoreError;

  const AuthState({
    this.initializing = false,
    this.token,
    this.user,
    this.restoreError,
  });

  bool get isAuthed => token != null && user != null;

  AuthState copyWith({bool? initializing, String? token, CurrentUser? user}) => AuthState(
        initializing: initializing ?? this.initializing,
        token: token ?? this.token,
        user: user ?? this.user,
      );

  static const loggedOut = AuthState();
}

const _kTokenKey = 'wms_access_token';

/// Dev convenience: when built with --dart-define=DEV_LOGIN=user:pass, a fresh
/// (token-less) session auto-authenticates with those credentials. Empty in
/// normal builds, so production is unaffected.
const _devLogin = String.fromEnvironment('DEV_LOGIN');

final _storage = const FlutterSecureStorage();

/// Holds the session. On construction it restores any persisted token and
/// re-validates it by calling /auth/me; a stale/expired token drops to logged
/// out. login()/logout() mutate state and persistence together.
final authProvider = NotifierProvider<AuthNotifier, AuthState>(AuthNotifier.new);

class AuthNotifier extends Notifier<AuthState> {
  // A bare Dio (no interceptor) for auth calls — avoids depending on the
  // token-injecting client while we're still establishing the token.
  //
  // The timeouts matter more here than anywhere else: this client runs the boot
  // /auth/me, and the router pins the app to the splash until it settles. With
  // Dio's default (no timeout) an unreachable or wedged backend left the app on
  // a spinner indefinitely. The backend's own DB connect timeout is 60s, so a
  // request can legitimately stall for a while — hence a receive timeout well
  // clear of the connect one, rather than a single short deadline.
  Dio get _dio => Dio(BaseOptions(
        baseUrl: AppConfig.apiRoot,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
      ));

  @override
  AuthState build() {
    _restore();
    return const AuthState(initializing: true);
  }

  Future<void> _restore() async {
    String? token;
    try {
      token = await _storage.read(key: _kTokenKey);
    } catch (_) {
      token = null;
    }
    if (token == null) {
      if (_devLogin.contains(':')) {
        final i = _devLogin.indexOf(':');
        try {
          await login(_devLogin.substring(0, i), _devLogin.substring(i + 1));
          return;
        } catch (_) {/* fall through to logged out */}
      }
      state = AuthState.loggedOut;
      return;
    }
    try {
      final me = await _fetchMe(token);
      state = AuthState(token: token, user: me);
    } on ApiException catch (e) {
      // Only a token the server actively rejected means the session is over.
      // Anything else — server down, timeout, DNS — is a transient failure, so
      // keep the token and surface a retryable error rather than silently
      // dumping the user at the login screen with no explanation.
      if (e.statusCode == 401 || e.statusCode == 403) {
        try {
          await _storage.delete(key: _kTokenKey);
        } catch (_) {/* ignore */}
        state = AuthState.loggedOut;
      } else {
        state = AuthState(token: token, restoreError: e.message);
      }
    } catch (e) {
      // A malformed /auth/me payload lands here. Nothing to retry against, but
      // it must still not leave the app initializing forever.
      state = AuthState(token: token, restoreError: 'Unexpected response from the server: $e');
    }
  }

  /// Re-run the boot restore after a failure — the splash's "Try again".
  Future<void> retryRestore() async {
    if (state.initializing) return;
    state = const AuthState(initializing: true);
    await _restore();
  }

  Future<CurrentUser> _fetchMe(String token) => guard(() async {
        final res = await _dio.get<Map<String, dynamic>>(
          '/auth/me',
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        );
        return CurrentUser.fromJson(res.data!);
      });

  /// Authenticate; throws [ApiException] on bad credentials or network error.
  Future<void> login(String username, String password) async {
    await guard(() async {
      final res = await _dio.post<Map<String, dynamic>>(
        '/auth/login',
        data: {'username': username, 'password': password},
      );
      final tokens = TokenResponse.fromJson(res.data!);
      final me = await _fetchMe(tokens.accessToken);
      state = AuthState(token: tokens.accessToken, user: me);
      // Persisting is best-effort: flutter_secure_storage needs a secure
      // context (https or localhost). Over plain-http LAN it throws
      // "Unsupported operation" — the session still works, it just won't
      // survive a reload.
      try {
        await _storage.write(key: _kTokenKey, value: tokens.accessToken);
      } catch (_) {/* in-memory session only */}
    });
  }

  Future<void> logout() async {
    try {
      await _storage.delete(key: _kTokenKey);
    } catch (_) {/* nothing to clear */}
    state = AuthState.loggedOut;
  }
}

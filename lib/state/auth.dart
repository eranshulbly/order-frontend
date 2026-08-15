import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/session_cache.dart';
import '../core/token_store.dart';
import '../models/models.dart';
import 'cached_providers.dart';
import 'catalog_cache.dart';

/// Immutable auth state. Logged out == tokens are null.
class AuthState {
  final bool initializing; // true while we restore a persisted session on boot
  final TokenPair? tokens;
  final CurrentUser? user;

  /// Why restoring the session failed, when it failed for a reason that is not
  /// "this session is over" — the server was unreachable, or took too long. The
  /// tokens are deliberately kept in that case so a retry can recover.
  final String? restoreError;

  /// True when [user] came from the on-disk cache because the network could not
  /// be reached, rather than from a live `/auth/me`. The session is usable — the
  /// rep keeps working — but permissions may be as stale as their last sync, so
  /// the UI can say so.
  final bool fromCache;

  const AuthState({
    this.initializing = false,
    this.tokens,
    this.user,
    this.restoreError,
    this.fromCache = false,
  });

  bool get isAuthed => tokens != null && user != null;

  /// The bearer token for outbound requests. Kept as a named getter because
  /// screens reference it directly to build authenticated image URLs.
  String? get token => tokens?.accessToken;

  static const loggedOut = AuthState();
}

/// Refresh this far ahead of expiry rather than waiting for a 401.
///
/// A token with seconds left passes an is-expired check and is then rejected by
/// the time a slow upload actually arrives, costing a wasted round trip on the
/// worst possible link. Sized to comfortably cover a large photo upload on a weak
/// connection.
const _refreshLeadTime = Duration(minutes: 5);

/// Dev convenience: when built with --dart-define=DEV_LOGIN=user:pass, a fresh
/// (token-less) session auto-authenticates with those credentials. Empty in
/// normal builds, so production is unaffected.
const _devLogin = String.fromEnvironment('DEV_LOGIN');

/// Holds the session. On construction it restores any persisted token pair and
/// re-validates it against /auth/me; an actively rejected session drops to logged
/// out, while an unreachable server falls back to the cached profile.
final authProvider = NotifierProvider<AuthNotifier, AuthState>(AuthNotifier.new);

class AuthNotifier extends Notifier<AuthState> {
  TokenStore get _store => ref.read(tokenStoreProvider);
  SessionCache get _cache => ref.read(sessionCacheProvider);

  /// The refresh in progress, if any.
  ///
  /// Refresh tokens rotate single-use server-side, so two concurrent refreshes
  /// would race: the first rotates the token, the second presents the now-revoked
  /// one and is rejected — logging out a perfectly good session. On app resume a
  /// handful of providers refetch at once and would do exactly that, so every
  /// caller shares one in-flight attempt.
  Future<bool>? _refreshInFlight;

  // A bare Dio (no interceptor) for auth calls. Using the shared client would be
  // circular: its interceptor asks this notifier for a token, and on a 401 asks
  // it to refresh — which would re-enter through the same interceptor.
  //
  // The timeouts matter more here than anywhere else: this client runs the boot
  // /auth/me, and the router pins the app to the splash until it settles. With
  // Dio's default (no timeout) an unreachable or wedged backend left the app on
  // a spinner indefinitely. The backend's own DB connect timeout is 60s, so a
  // request can legitimately stall for a while — hence a receive timeout well
  // clear of the connect one, rather than a single short deadline.
  Dio get _dio => Dio(BaseOptions(
        baseUrl: ref.read(apiRootProvider),
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
      ));

  /// The boot restore, kept so callers can await it instead of polling [state].
  Future<void>? _restoreInFlight;

  /// Completes once the boot restore has settled, successfully or not.
  ///
  /// The app expresses this through the splash, which the router pins every route
  /// to while `initializing`. Tests need the same guarantee without a widget tree.
  Future<void> get whenRestored => _restoreInFlight ?? Future<void>.value();

  @override
  AuthState build() {
    _restoreInFlight = _restore();
    return const AuthState(initializing: true);
  }

  // -- boot -----------------------------------------------------------------

  Future<void> _restore() async {
    final pair = await _store.read();
    if (pair == null) {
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

    // Expired or nearly so — renew before spending a round trip on a call that
    // would only 401. A rep who has not opened the app since yesterday is always
    // in this branch, since access tokens live 30 minutes.
    var current = pair;
    if (current.isExpiringWithin(_refreshLeadTime)) {
      final result = await _rotate(current);
      if (result.pair == null) {
        // The server refusing the token means the session is genuinely over.
        // Being unable to ask does not — keep it and fall back to the cache.
        if (result.rejected) {
          await _endSession();
        } else {
          await _restoreFromCache(current, result.error);
        }
        return;
      }
      current = result.pair!;
    }

    try {
      final me = await _fetchMe(current.accessToken);
      state = AuthState(tokens: current, user: me);
      await _cache.writeUser(me);
    } on ApiException catch (e) {
      // Only a session the server actively rejected is over. Anything else —
      // server down, timeout, DNS — is transient, so keep the tokens and fall
      // back to the cached profile rather than dumping the rep at a login screen
      // they cannot get past without signal.
      if (e.statusCode == 401 || e.statusCode == 403) {
        await _endSession();
      } else {
        await _restoreFromCache(current, e.message);
      }
    } catch (e) {
      // A malformed /auth/me payload lands here. Nothing to retry against, but it
      // must still not leave the app initializing forever.
      await _restoreFromCache(current, 'Unexpected response from the server: $e');
    }
  }

  /// Bring the session up from disk when the network could not confirm it.
  ///
  /// With a cached profile the rep carries on working offline; without one there
  /// is nothing to route on, so the splash shows [error] and offers a retry.
  Future<void> _restoreFromCache(TokenPair pair, String? error) async {
    final cached = await _cache.readUser();
    state = cached == null
        ? AuthState(tokens: pair, restoreError: error)
        : AuthState(tokens: pair, user: cached, fromCache: true);
  }

  /// Re-run the boot restore after a failure — the splash's "Try again".
  ///
  /// Awaits an attempt already in progress rather than returning straight away:
  /// the old early-return let a caller continue while the session was still
  /// half-settled, so `isAuthed` could be read as false purely because the first
  /// restore had not finished yet.
  Future<void> retryRestore() async {
    if (state.initializing) {
      await whenRestored;
      return;
    }
    state = const AuthState(initializing: true);
    _restoreInFlight = _restore();
    await _restoreInFlight;
  }

  Future<CurrentUser> _fetchMe(String accessToken) => guard(() async {
        final res = await _dio.get<Map<String, dynamic>>(
          '/auth/me',
          options: Options(headers: {'Authorization': 'Bearer $accessToken'}),
        );
        return CurrentUser.fromJson(res.data!);
      });

  // -- refresh --------------------------------------------------------------

  /// Exchange a refresh token for a new pair.
  ///
  /// Returned rather than stashed on the notifier: boot and the request
  /// interceptor can both be rotating at once, and shared mutable fields would
  /// let one path read the other's verdict and end a live session.
  ///
  /// [rejected] separates "the server refused this token" (the session is over)
  /// from "we could not ask" (keep it; try again later). Does not touch [state] —
  /// callers decide what failure means in their context.
  Future<({TokenPair? pair, bool rejected, String? error})> _rotate(
      TokenPair pair) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/auth/refresh',
        data: {'refresh_token': pair.refreshToken},
      );
      final next = TokenResponse.fromJson(res.data!);
      final renewed = TokenPair(
        accessToken: next.accessToken,
        refreshToken: next.refreshToken,
      );
      // Persist before returning: the token just spent is already revoked
      // server-side, so losing the new pair here would strand the session.
      await _store.write(renewed);
      return (pair: renewed, rejected: false, error: null);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      return (
        pair: null,
        rejected: status == 401 || status == 403 || status == 422,
        error: ApiException.fromDio(e).message,
      );
    } catch (e) {
      return (pair: null, rejected: false, error: '$e');
    }
  }

  /// Refresh now, sharing one attempt across concurrent callers.
  ///
  /// Returns true when the session holds a usable access token afterwards. A
  /// server-rejected refresh ends the session; an unreachable server leaves it
  /// intact so the caller can surface a network error and retry later.
  Future<bool> refreshAccessToken() {
    return _refreshInFlight ??=
        _doRefresh().whenComplete(() => _refreshInFlight = null);
  }

  Future<bool> _doRefresh() async {
    final pair = state.tokens;
    if (pair == null) return false;

    final result = await _rotate(pair);
    if (result.pair != null) {
      state = AuthState(
        tokens: result.pair,
        user: state.user,
        fromCache: state.fromCache,
      );
      return true;
    }
    if (result.rejected) await _endSession();
    return false;
  }

  /// Renew ahead of expiry if needed. Cheap and synchronous when the token has
  /// life left, so request interceptors can call it unconditionally.
  Future<void> ensureFreshAccessToken() async {
    final pair = state.tokens;
    if (pair == null) return;
    if (!pair.isExpiringWithin(_refreshLeadTime)) return;
    await refreshAccessToken();
  }

  // -- login / logout -------------------------------------------------------

  /// Authenticate; throws [ApiException] on bad credentials or network error.
  Future<void> login(String username, String password) async {
    await guard(() async {
      final res = await _dio.post<Map<String, dynamic>>(
        '/auth/login',
        data: {'username': username, 'password': password},
      );
      final issued = TokenResponse.fromJson(res.data!);
      final pair = TokenPair(
        accessToken: issued.accessToken,
        refreshToken: issued.refreshToken,
      );
      final me = await _fetchMe(pair.accessToken);
      state = AuthState(tokens: pair, user: me);
      await _store.write(pair);
      await _cache.writeUser(me);
    });
  }

  /// End the session locally and, best-effort, revoke the refresh token server-
  /// side so it cannot be replayed for the remainder of its 14-day life.
  Future<void> logout() async {
    final pair = state.tokens;
    if (pair != null) {
      try {
        await _dio.post(
          '/auth/logout',
          data: {'refresh_token': pair.refreshToken},
          options: Options(
            headers: {'Authorization': 'Bearer ${pair.accessToken}'},
            // A rep logging out with no signal must still get logged out locally.
            sendTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 5),
          ),
        );
      } catch (_) {
        // Offline, or an older backend without the route. The local session ends
        // regardless; the token expires on its own.
      }
    }
    await _endSession();
  }

  /// Tear down every trace of the session: tokens, cached profile and visit, and
  /// the locally held catalog and dealer book.
  ///
  /// The catalog goes too because it is company-scoped. Leaving it would show the
  /// next person to sign in on this handset the previous rep's dealers, and let
  /// them raise an order against one.
  Future<void> _endSession() async {
    final userId = state.user?.userId;
    await _store.clear();
    await _cache.clear(userId);
    await clearUserScopedCache(ref.read(catalogCacheProvider.future));
    state = AuthState.loggedOut;
  }
}

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The access + refresh pair, with the access token's expiry read out of the JWT
/// itself.
///
/// The backend rotates refresh tokens single-use (`rotate_refresh_token` in
/// api/modules/platform/user_auth/tokens.py), so the pair always travels
/// together: a refresh that succeeds invalidates the token that bought it, and
/// keeping a half-updated pair on disk would strand the session.
class TokenPair {
  const TokenPair({required this.accessToken, required this.refreshToken});

  final String accessToken;
  final String refreshToken;

  /// When the access token stops being accepted, or null if the JWT can't be
  /// read. Null is treated as "assume expired" by [isExpiringWithin] — a token we
  /// can't reason about should be refreshed rather than gambled on.
  DateTime? get accessExpiresAt => _expiryOf(accessToken);

  /// Whether the access token is already expired, or will be within [window].
  ///
  /// The window matters for slow links: a token with 20 seconds left will pass an
  /// `isExpired` check and then be rejected by the time a photo upload actually
  /// reaches the server, costing a full round trip to discover.
  bool isExpiringWithin(Duration window) {
    final exp = accessExpiresAt;
    if (exp == null) return true;
    return DateTime.now().toUtc().add(window).isAfter(exp);
  }

  @override
  String toString() => 'TokenPair(expires: $accessExpiresAt)';
}

/// Reads the `exp` claim without verifying the signature.
///
/// Verification is the server's job and the client has no key to do it with; all
/// this decides is *when to ask for a new token*, so a forged expiry would only
/// cost the holder an extra refresh. Returns null for anything unparseable, which
/// callers treat as expired.
DateTime? _expiryOf(String jwt) {
  try {
    final parts = jwt.split('.');
    if (parts.length != 3) return null;
    // base64url without padding is what JWT uses; normalize() restores it.
    final payload = json.decode(
      utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
    );
    if (payload is! Map) return null;
    final exp = payload['exp'];
    if (exp is! num) return null;
    return DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000, isUtc: true);
  } catch (_) {
    return null;
  }
}

/// Persists the token pair across cold starts.
///
/// Every operation is best-effort. flutter_secure_storage needs a secure context
/// and throws "Unsupported operation" on plain-http web, which the app already
/// tolerates by running an in-memory-only session; a throwing store must degrade
/// to that rather than take the app down.
///
/// Methods are overridable and the type is resolved through [tokenStoreProvider],
/// so tests can substitute an in-memory store — secure storage needs a platform
/// channel that does not exist under `flutter test`.
class TokenStore {
  const TokenStore([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;

  static const _accessKey = 'wms_access_token';
  static const _refreshKey = 'wms_refresh_token';

  /// Null when there is no complete pair on disk.
  ///
  /// Upgrade note: builds before refresh support stored only the access token
  /// under [_accessKey], so an existing session arrives here with no refresh
  /// partner and this returns null — one forced re-login at upgrade. That is
  /// deliberate. Such a token cannot be renewed and would die inside 30 minutes
  /// anyway; failing at launch, once, beats a rep discovering it mid-visit at a
  /// dealer with an order half-entered.
  Future<TokenPair?> read() async {
    try {
      final access = await _storage.read(key: _accessKey);
      final refresh = await _storage.read(key: _refreshKey);
      if (access == null || refresh == null) return null;
      return TokenPair(accessToken: access, refreshToken: refresh);
    } catch (_) {
      return null;
    }
  }

  /// Writes the refresh token first.
  ///
  /// If the process dies between the two writes, the next launch finds a refresh
  /// token with no access token and can recover by refreshing. The other order
  /// would leave an access token whose refresh partner is the *previous*,
  /// now-revoked one — unrecoverable, and it logs the rep out.
  Future<void> write(TokenPair pair) async {
    try {
      await _storage.write(key: _refreshKey, value: pair.refreshToken);
      await _storage.write(key: _accessKey, value: pair.accessToken);
    } catch (_) {
      // In-memory session only; the caller keeps the pair in state regardless.
    }
  }

  Future<void> clear() async {
    try {
      await _storage.delete(key: _accessKey);
      await _storage.delete(key: _refreshKey);
    } catch (_) {
      // Nothing to clear.
    }
  }
}

/// Indirection point for tests, which override this with an in-memory store.
final tokenStoreProvider = Provider<TokenStore>((ref) => const TokenStore());

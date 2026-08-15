import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_frontend/core/api_client.dart';
import 'package:order_frontend/core/session_cache.dart';
import 'package:order_frontend/core/token_store.dart';
import 'package:order_frontend/models/models.dart';
import 'package:order_frontend/state/auth.dart';

/// Access tokens live 30 minutes, so a rep working a full day crosses expiry
/// repeatedly. These tests pin the behaviour that makes that invisible: refresh
/// ahead of expiry, retry the request that lost the race, and — the subtle one —
/// never rotate twice concurrently, because the backend revokes a refresh token
/// as it spends it and the second attempt would end a healthy session.
void main() {
  /// A JWT with the given expiry. Unsigned-ish: only the payload is ever read
  /// client-side (signature verification is the server's job), so a real key is
  /// not needed to exercise the expiry logic.
  String jwt({required Duration expiresIn}) {
    String seg(Map<String, dynamic> m) =>
        base64Url.encode(utf8.encode(json.encode(m))).replaceAll('=', '');
    final exp = DateTime.now().toUtc().add(expiresIn).millisecondsSinceEpoch ~/ 1000;
    return '${seg({'alg': 'HS256'})}.${seg({'sub': '1', 'exp': exp})}.sig';
  }

  const meBody = {
    'user_id': 1,
    'username': 'rep',
    'permissions': ['order:write'],
    'roles': ['sales'],
    'warehouse_ids': null,
    'has_all_warehouses': true,
    'company_ids': null,
    'has_all_companies': true,
  };

  group('TokenPair expiry', () {
    test('reads exp out of the JWT', () {
      final pair = TokenPair(
        accessToken: jwt(expiresIn: const Duration(minutes: 30)),
        refreshToken: 'r',
      );
      expect(pair.accessExpiresAt, isNotNull);
      expect(pair.isExpiringWithin(const Duration(minutes: 5)), isFalse);
      expect(pair.isExpiringWithin(const Duration(minutes: 40)), isTrue);
    });

    test('an unreadable token is treated as expired, never as fresh', () {
      // The failure mode this guards: a garbled token silently regarded as valid
      // would never refresh, and every request would 401 forever.
      const pair = TokenPair(accessToken: 'not-a-jwt', refreshToken: 'r');
      expect(pair.accessExpiresAt, isNull);
      expect(pair.isExpiringWithin(Duration.zero), isTrue);
    });
  });

  group('refresh through the API client', () {
    late HttpServer server;
    late _StubBackend backend;
    late ProviderContainer container;

    setUp(() async {
      backend = _StubBackend();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      unawaited(server.forEach(backend.handle));

      container = ProviderContainer(overrides: [
        apiRootProvider.overrideWithValue('http://127.0.0.1:${server.port}'),
        tokenStoreProvider.overrideWithValue(_MemoryTokenStore()),
        sessionCacheProvider.overrideWithValue(_MemorySessionCache()),
      ]);
    });

    tearDown(() async {
      container.dispose();
      await server.close(force: true);
    });

    /// Puts the container into a signed-in state holding [access].
    Future<void> signIn(String access) async {
      final notifier = container.read(authProvider.notifier);
      // Let the boot restore finish against the empty store first, so the
      // deliberate restore below is not silently folded into it.
      await notifier.whenRestored;
      await container.read(tokenStoreProvider).write(
            TokenPair(accessToken: access, refreshToken: 'refresh-0'),
          );
      backend.refreshCount = 0;
      await notifier.retryRestore();
    }

    test('a token near expiry is renewed before the request goes out', () async {
      // 1 minute left is inside the 5-minute lead time.
      await signIn(jwt(expiresIn: const Duration(minutes: 1)));

      expect(container.read(authProvider).isAuthed, isTrue);
      // Boot itself refreshes the near-expiry token, so the count is already 1
      // and the /orders call below must not need another.
      final afterBoot = backend.refreshCount;
      expect(afterBoot, 1, reason: 'boot should renew a near-expiry token');

      await container.read(apiClientProvider).get<dynamic>('/orders');
      expect(backend.refreshCount, afterBoot,
          reason: 'a token renewed at boot must not be renewed again per request');
    });

    test('concurrent 401s rotate the refresh token exactly once', () async {
      final stale = jwt(expiresIn: const Duration(minutes: 30));
      await signIn(stale);
      // The token looks fresh to the client but the server refuses it — a
      // revoked session, or a clock skew. Every in-flight request 401s at once.
      backend.staleToken = stale;

      final dio = container.read(apiClientProvider);
      final responses = await Future.wait([
        dio.get<dynamic>('/orders'),
        dio.get<dynamic>('/catalog/skus'),
        dio.get<dynamic>('/auth/dealers'),
        dio.get<dynamic>('/inventory/stock'),
      ]);

      expect(responses.every((r) => r.statusCode == 200), isTrue,
          reason: 'each request should be retried and succeed');
      // The whole point: four 401s, one rotation. Rotating four times would
      // present an already-revoked token and log the rep out.
      expect(backend.refreshCount, 1);
    });

    test('a multipart body survives the retry with its bytes intact', () async {
      // A FormData stream is consumed as it is sent. Replaying the same instance
      // uploads nothing, which would store a zero-byte order photo and look like
      // a success.
      final stale = jwt(expiresIn: const Duration(minutes: 30));
      await signIn(stale);
      backend.staleToken = stale;

      final form = FormData.fromMap({
        'dealer_id': 7,
        'photo': MultipartFile.fromBytes(
          List<int>.filled(2048, 42),
          filename: 'order.jpg',
        ),
      });

      final res = await container
          .read(apiClientProvider)
          .post<dynamic>('/orders/photo', data: form);

      expect(res.statusCode, 200);
      expect(backend.lastUploadBytes, greaterThan(2000),
          reason: 'the retried upload must carry the photo, not an empty body');
    });

    test('a rejected refresh ends the session', () async {
      final stale = jwt(expiresIn: const Duration(minutes: 30));
      await signIn(stale);
      backend.staleToken = stale;
      backend.rejectRefresh = true;

      await expectLater(
        container.read(apiClientProvider).get<dynamic>('/orders'),
        throwsA(isA<DioException>()),
      );
      expect(container.read(authProvider).isAuthed, isFalse,
          reason: 'a refresh token the server refuses means the session is over');
    });

    test('an unreachable server keeps the session and reports the failure',
        () async {
      // Restore with an expired token against a dead port: the session must
      // survive on the cached profile rather than dumping the rep at login,
      // which they could not get past without signal.
      final cache = _MemorySessionCache();
      await cache.writeUser(CurrentUser.fromJson(Map.of(meBody)));

      final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = dead.port;
      await dead.close(force: true);

      final offline = ProviderContainer(overrides: [
        apiRootProvider.overrideWithValue('http://127.0.0.1:$deadPort'),
        tokenStoreProvider.overrideWithValue(_MemoryTokenStore(
          TokenPair(
            accessToken: jwt(expiresIn: const Duration(minutes: -1)),
            refreshToken: 'refresh-0',
          ),
        )),
        sessionCacheProvider.overrideWithValue(cache),
      ]);
      addTearDown(offline.dispose);

      // The store is seeded before the container is built, so the boot restore
      // is the one under test — just wait for it.
      await offline.read(authProvider.notifier).whenRestored;

      final state = offline.read(authProvider);
      expect(state.isAuthed, isTrue, reason: 'the rep keeps working offline');
      expect(state.fromCache, isTrue);
      expect(state.user!.username, 'rep');
    });
  });
}

/// A minimal stand-in for /api/v1: login, refresh, me, and a catch-all that
/// needs a bearer token.
class _StubBackend {
  int refreshCount = 0;
  bool rejectRefresh = false;

  /// The one access token treated as expired. Every other token — in particular
  /// anything minted by /auth/refresh — is accepted, which is what a real server
  /// does and what makes the retry meaningful.
  String? staleToken;

  int lastUploadBytes = 0;

  Future<void> handle(HttpRequest req) async {
    final path = req.uri.path;

    if (path.endsWith('/auth/refresh')) {
      refreshCount++;
      if (rejectRefresh) return _json(req, 401, {'detail': 'Refresh token invalid'});
      // Rotation: every refresh mints a distinct pair, as the backend does.
      return _json(req, 200, {
        'access_token': _freshAccess(),
        'refresh_token': 'refresh-$refreshCount',
        'token_type': 'bearer',
      });
    }

    final auth = req.headers.value('authorization') ?? '';
    if (path.endsWith('/auth/me')) {
      if (auth.isEmpty) return _json(req, 401, {'detail': 'Not authenticated'});
      return _json(req, 200, const {
        'user_id': 1,
        'username': 'rep',
        'permissions': ['order:write'],
        'roles': ['sales'],
        'warehouse_ids': null,
        'has_all_warehouses': true,
        'company_ids': null,
        'has_all_companies': true,
      });
    }

    final token = auth.replaceFirst('Bearer ', '');
    if (staleToken != null && token == staleToken) {
      return _json(req, 401, {'detail': 'Invalid or expired token'});
    }

    if (req.method == 'POST') {
      lastUploadBytes = (await req.fold<List<int>>(<int>[], (a, b) => a..addAll(b))).length;
    } else {
      await req.drain<void>();
    }
    return _json(req, 200, {'ok': true});
  }

  String _freshAccess() {
    String seg(Map<String, dynamic> m) =>
        base64Url.encode(utf8.encode(json.encode(m))).replaceAll('=', '');
    final exp =
        DateTime.now().toUtc().add(const Duration(minutes: 30)).millisecondsSinceEpoch ~/ 1000;
    return '${seg({'alg': 'HS256'})}.${seg({'sub': '1', 'exp': exp})}.r$refreshCount';
  }

  Future<void> _json(HttpRequest req, int status, Object body) async {
    if (req.method == 'POST' && req.uri.path.endsWith('/auth/refresh')) {
      await req.drain<void>();
    }
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(json.encode(body));
    await req.response.close();
  }
}

class _MemoryTokenStore implements TokenStore {
  _MemoryTokenStore([this._pair]);
  TokenPair? _pair;

  @override
  Future<TokenPair?> read() async => _pair;

  @override
  Future<void> write(TokenPair pair) async => _pair = pair;

  @override
  Future<void> clear() async => _pair = null;
}

class _MemorySessionCache implements SessionCache {
  CurrentUser? _user;
  final _visits = <int, DealerVisit?>{};

  @override
  Future<void> writeUser(CurrentUser user) async => _user = user;

  @override
  Future<CurrentUser?> readUser() async => _user;

  @override
  Future<void> writeVisit(int userId, DealerVisit? visit) async {
    if (visit == null || !visit.isActive) {
      _visits.remove(userId);
    } else {
      _visits[userId] = visit;
    }
  }

  @override
  Future<DealerVisit?> readVisit(int userId) async => _visits[userId];

  @override
  Future<void> clear(int? userId) async {
    _user = null;
    if (userId != null) _visits.remove(userId);
  }
}

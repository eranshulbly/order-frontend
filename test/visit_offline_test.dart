import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_frontend/core/api_client.dart';
import 'package:order_frontend/core/session_cache.dart';
import 'package:order_frontend/core/token_store.dart';
import 'package:order_frontend/models/models.dart';
import 'package:order_frontend/state/auth.dart';
import 'package:order_frontend/core/local_db.dart';
import 'package:order_frontend/state/outbox.dart';
import 'package:order_frontend/state/visit.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The lockout these tests exist to prevent:
///
/// `/visits/active` failing was treated as "not checked in". The router then
/// forced a salesperson to the check-in screen, where checking in called the same
/// unreachable server and failed too — so a rep on a weak link could not reach the
/// order flow at all. Not a degraded experience: a total block, before they ever
/// saw a product.
///
/// The rule is that only an answer from the server may change where a rep stands.
/// Silence falls back to what was last known.
void main() {
  // The outbox lives in sqflite, and check-out now queues through it. The FFI
  // backend runs the same SQLite in-process, so the queue is exercised for real
  // rather than against a fake that could drift from it.
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  const visitJson = {
    'visit_id': 55,
    'dealer_id': 7,
    'dealer_name': 'Sharma Auto Parts',
    'status': 'active',
    'check_in_at': '2026-08-15T10:30:00',
    'check_out_at': null,
    'notes': null,
  };

  /// A salesperson: `order:read` without `order:read_all` is what routes a user
  /// through the check-in flow.
  const salespersonJson = {
    'user_id': 1,
    'username': 'rep',
    'permissions': ['order:read', 'order:write'],
    'roles': ['sales'],
    'warehouse_ids': null,
    'has_all_warehouses': true,
    'company_ids': null,
    'has_all_companies': true,
  };

  String accessToken() {
    String seg(Map<String, dynamic> m) =>
        base64Url.encode(utf8.encode(json.encode(m))).replaceAll('=', '');
    final exp =
        DateTime.now().toUtc().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
    return '${seg({'alg': 'HS256'})}.${seg({'sub': '1', 'exp': exp})}.sig';
  }

  /// A container wired to [port] with a signed-in salesperson already restored.
  Future<ProviderContainer> containerAt(int port, SessionCache cache,
      {LocalDb? db}) async {
    final c = ProviderContainer(overrides: [
      apiRootProvider.overrideWithValue('http://127.0.0.1:$port'),
      if (db != null) localDbProvider.overrideWith((ref) async => db),
      tokenStoreProvider.overrideWithValue(
        _MemoryTokenStore(TokenPair(accessToken: accessToken(), refreshToken: 'r')),
      ),
      sessionCacheProvider.overrideWithValue(cache),
    ]);
    await c.read(authProvider.notifier).whenRestored;
    return c;
  }

  test('a checked-in rep whose server is unreachable stays checked in', () async {
    // Seed the cache the way a successful check-in earlier in the day would.
    final cache = _MemorySessionCache();
    await cache.writeUser(CurrentUser.fromJson(Map.of(salespersonJson)));
    await cache.writeVisit(1, DealerVisit.fromJson(Map.of(visitJson)));

    final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = dead.port;
    await dead.close(force: true);

    final container = await containerAt(deadPort, cache);
    addTearDown(container.dispose);

    // Reading .notifier builds the provider, which starts the restore.
    await container.read(visitProvider.notifier).whenRestored;

    final visit = container.read(visitProvider);
    expect(visit.isCheckedIn, isTrue,
        reason: 'an unreachable server must not check a rep out');
    expect(visit.fromCache, isTrue);
    expect(visit.active!.dealerId, 7);
    expect(visit.isKnown, isTrue, reason: 'the cache answered, so the state is known');
  });

  test('check-out on a dead link queues and releases the rep', () async {
    // The bug this covers: check-out was the one visit action with no offline
    // path, so a weak signal surfaced as "Cannot reach the server" and left the
    // rep checked in — and the router holds them on the dealer session screen
    // while a visit is active, so they were trapped at that dealer until the
    // link came back.
    final cache = _MemorySessionCache();
    await cache.writeUser(CurrentUser.fromJson(Map.of(salespersonJson)));
    await cache.writeVisit(1, DealerVisit.fromJson(Map.of(visitJson)));

    final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = dead.port;
    await dead.close(force: true);

    final db = await LocalDb.open(path: inMemoryDatabasePath);
    addTearDown(db.close);
    final container = await containerAt(deadPort, cache, db: db);
    addTearDown(container.dispose);
    await container.read(visitProvider.notifier).whenRestored;
    expect(container.read(visitProvider).isCheckedIn, isTrue);

    await container.read(visitProvider.notifier).checkOut(
          latitude: 28.6,
          longitude: 77.2,
          accuracyM: 8,
        );

    expect(container.read(visitProvider).isCheckedIn, isFalse,
        reason: 'the rep must be released even though the server was unreachable');

    final store = await container.read(outboxStoreProvider.future);
    final queued = await store.pending(1);
    expect(queued.map((i) => i.kind), contains(OutboxKind.visitCheckOut),
        reason: 'the check-out has to be queued, not dropped');
  });

  test('an unreachable server with nothing cached reports unknown, not checked out',
      () async {
    final cache = _MemorySessionCache();
    await cache.writeUser(CurrentUser.fromJson(Map.of(salespersonJson)));

    final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = dead.port;
    await dead.close(force: true);

    final container = await containerAt(deadPort, cache);
    addTearDown(container.dispose);

    await container.read(visitProvider.notifier).whenRestored;

    final visit = container.read(visitProvider);
    expect(visit.isCheckedIn, isFalse);
    // The distinction that matters: the app must know it does not know, so the
    // check-in screen can offer a retry instead of presenting a dead form.
    expect(visit.isKnown, isFalse);
    expect(visit.restoreError, isNotNull);
  });

  test('the server saying "checked out" clears the cached visit', () async {
    // The mirror image: a real answer is authoritative and must overwrite the
    // cache, or a rep who checked out on another device stays stuck in a visit.
    final cache = _MemorySessionCache();
    await cache.writeUser(CurrentUser.fromJson(Map.of(salespersonJson)));
    await cache.writeVisit(1, DealerVisit.fromJson(Map.of(visitJson)));

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    unawaited(server.forEach((req) async {
      await req.drain<void>();
      final body = req.uri.path.endsWith('/visits/active')
          ? {'active': null}
          : salespersonJson;
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(json.encode(body));
      await req.response.close();
    }));

    final container = await containerAt(server.port, cache);
    addTearDown(container.dispose);

    await container.read(visitProvider.notifier).whenRestored;

    expect(container.read(visitProvider).isCheckedIn, isFalse);
    expect(await cache.readVisit(1), isNull,
        reason: 'a real check-out must not leave a resumable visit on disk');
  });

  test('a 4xx is a real answer and checks the rep out', () async {
    // A server that says "no" is not the same as a server that says nothing.
    final cache = _MemorySessionCache();
    await cache.writeUser(CurrentUser.fromJson(Map.of(salespersonJson)));
    await cache.writeVisit(1, DealerVisit.fromJson(Map.of(visitJson)));

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    unawaited(server.forEach((req) async {
      await req.drain<void>();
      final isVisit = req.uri.path.endsWith('/visits/active');
      req.response
        ..statusCode = isVisit ? 403 : 200
        ..headers.contentType = ContentType.json
        ..write(json.encode(isVisit ? {'detail': 'forbidden'} : salespersonJson));
      await req.response.close();
    }));

    final container = await containerAt(server.port, cache);
    addTearDown(container.dispose);

    await container.read(visitProvider.notifier).whenRestored;

    final visit = container.read(visitProvider);
    expect(visit.isCheckedIn, isFalse);
    expect(visit.isKnown, isTrue, reason: '403 is an answer, not silence');
    expect(await cache.readVisit(1), isNull);
  });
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
  final _visits = <int, DealerVisit>{};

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

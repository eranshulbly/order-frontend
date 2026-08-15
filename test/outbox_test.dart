import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_frontend/core/api_client.dart';
import 'package:order_frontend/core/local_db.dart';
import 'package:order_frontend/core/session_cache.dart';
import 'package:order_frontend/core/token_store.dart';
import 'package:order_frontend/models/models.dart';
import 'package:order_frontend/state/auth.dart';
import 'package:order_frontend/state/outbox.dart';
import 'package:order_frontend/state/outbox_drainer.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The outbox exists so that submitting an order is a local, always-successful
/// act, and delivery is a separate problem the app solves on its own.
///
/// Two failure modes it must never have:
///
///  * **Losing work.** Nothing is deleted until the server has it, and an entry
///    that cannot be sent ends up in front of a person rather than in a log.
///  * **Duplicating work.** Every attempt carries the same idempotency key, so a
///    reply lost in transit is replayed by the server rather than re-executed.
///    Without that, automatic retry is a machine for creating double orders.
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  const userJson = {
    'user_id': 1,
    'username': 'rep',
    'permissions': ['order:write'],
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

  Map<String, dynamic> orderPayload() => {
        'dealer_id': 7,
        'dealer_name': 'Sharma Auto Parts',
        'latitude': 28.6,
        'longitude': 77.2,
        'location_accuracy_m': 12.0,
        'items': [
          {'sku_code': 'P-100', 'quantity_requested': 3},
        ],
      };

  Future<LocalDb> memoryDb() => LocalDb.open(path: inMemoryDatabasePath);

  Future<ProviderContainer> containerAt(int port, LocalDb db) async {
    final cache = _MemorySessionCache();
    await cache.writeUser(CurrentUser.fromJson(Map.of(userJson)));
    final c = ProviderContainer(overrides: [
      apiRootProvider.overrideWithValue('http://127.0.0.1:$port'),
      localDbProvider.overrideWith((ref) async => db),
      tokenStoreProvider.overrideWithValue(
        _MemoryTokenStore(TokenPair(accessToken: accessToken(), refreshToken: 'r')),
      ),
      sessionCacheProvider.overrideWithValue(cache),
    ]);
    await c.read(authProvider.notifier).whenRestored;
    return c;
  }

  group('store', () {
    test('a queued order is immediately due and counted as pending', () async {
      final db = await memoryDb();
      addTearDown(db.close);
      final store = OutboxStore(db);

      final key = await store.enqueue(
          kind: OutboxKind.orderCreate, payload: orderPayload());

      expect(key, isNotEmpty);
      expect(await store.pendingCount(1), 1);
      final due = await store.due(1);
      expect(due.single.kind, OutboxKind.orderCreate);
      expect(due.single.idemKey, key);
      expect(due.single.payload['dealer_id'], 7);
    });

    test('each entry gets its own key', () async {
      final db = await memoryDb();
      addTearDown(db.close);
      final store = OutboxStore(db);

      final a = await store.enqueue(
          kind: OutboxKind.orderCreate, payload: orderPayload());
      final b = await store.enqueue(
          kind: OutboxKind.orderCreate, payload: orderPayload());

      // Two genuinely separate orders must not share a key, or the server would
      // treat the second as a replay of the first and silently drop it.
      expect(a, isNot(b));
    });

    test('a deferred entry backs off and stops being due', () async {
      final db = await memoryDb();
      addTearDown(db.close);
      final store = OutboxStore(db);
      await store.enqueue(kind: OutboxKind.orderCreate, payload: orderPayload());

      final item = (await store.due(1)).single;
      await store.deferAfterFailure(item, 'no signal');

      expect(await store.due(1), isEmpty, reason: 'the next attempt is scheduled');
      expect(await store.pendingCount(1), 1, reason: 'but it is still queued');
    });

    test('a failed entry leaves the queue but is never discarded', () async {
      final db = await memoryDb();
      addTearDown(db.close);
      final store = OutboxStore(db);
      await store.enqueue(kind: OutboxKind.orderCreate, payload: orderPayload());

      final item = (await store.due(1)).single;
      await store.markFailed(item.id, 'dealer is inactive');

      expect(await store.pendingCount(1), 0);
      final failed = await store.failed(1);
      expect(failed.single.lastError, 'dealer is inactive');
      // Losing a rep's order silently would be the worst outcome available, so a
      // dead entry stays visible until a person decides.
      expect(failed.single.describe, contains('Sharma Auto Parts'));
    });

    test("one rep never sees or sends another rep's queued work", () async {
      // A shared handset can hold two reps' queues. Sending rep 2's order under
      // rep 1's token would attribute the visit, the location and the commission
      // to the wrong person.
      final db = await memoryDb();
      addTearDown(db.close);
      final store = OutboxStore(db);

      await store.enqueue(
          kind: OutboxKind.orderCreate, payload: orderPayload(), userId: 1);
      await store.enqueue(
          kind: OutboxKind.orderCreate, payload: orderPayload(), userId: 2);

      expect(await store.pendingCount(1), 1);
      expect((await store.due(1)).single.userId, 1);
      expect((await store.due(2)).single.userId, 2);
    });

    test('work queued before ownership was recorded stays sendable', () async {
      // Rows written by an older build carry no user_id. Stranding them forever
      // would be worse than sending them under whoever is signed in.
      final db = await memoryDb();
      addTearDown(db.close);
      final store = OutboxStore(db);
      await store.enqueue(kind: OutboxKind.orderCreate, payload: orderPayload());

      expect(await store.pendingCount(7), 1);
    });

    test('retrying a failed entry keeps its original key', () async {
      final db = await memoryDb();
      addTearDown(db.close);
      final store = OutboxStore(db);
      final key = await store.enqueue(
          kind: OutboxKind.orderCreate, payload: orderPayload());

      final item = (await store.due(1)).single;
      await store.markFailed(item.id, 'boom');
      await store.retry(item.id);

      // The key must survive. If an earlier attempt did land, this replays that
      // response instead of raising a second order.
      expect((await store.due(1)).single.idemKey, key);
    });
  });

  group('drainer', () {
    test('a delivered order leaves the queue and sends its key', () async {
      final db = await memoryDb();
      addTearDown(db.close);
      await OutboxStore(db)
          .enqueue(kind: OutboxKind.orderCreate, payload: orderPayload());

      final seenKeys = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      unawaited(server.forEach((req) async {
        await req.drain<void>();
        if (req.uri.path.endsWith('/orders')) {
          final k = req.headers.value('idempotency-key');
          if (k != null) seenKeys.add(k);
        }
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(json.encode(req.uri.path.endsWith('/auth/me')
              ? userJson
              : {
                  'order_id': 1,
                  'order_number': 'ORD-000001',
                  'dealer_id': 7,
                  'created_by': 1,
                  'status': 'submitted',
                  'items': <dynamic>[],
                }));
        await req.response.close();
      }));

      final container = await containerAt(server.port, db);
      addTearDown(container.dispose);

      final result = await container.read(outboxDrainerProvider).drain();

      expect(result.sent, 1);
      expect(await OutboxStore(db).pendingCount(1), 0);
      expect(seenKeys, hasLength(1),
          reason: 'the request must carry the idempotency key');
    });

    test('an unreachable server defers rather than failing the order', () async {
      // The everyday case: a rep inside a shop. This must never consume the
      // order — it is simply not time to send it yet.
      final db = await memoryDb();
      addTearDown(db.close);
      await OutboxStore(db)
          .enqueue(kind: OutboxKind.orderCreate, payload: orderPayload());

      final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = dead.port;
      await dead.close(force: true);

      final container = await containerAt(deadPort, db);
      addTearDown(container.dispose);

      final result = await container.read(outboxDrainerProvider).drain();

      expect(result.sent, 0);
      expect(result.failed, 0, reason: 'no signal is not a failed order');
      expect(await OutboxStore(db).pendingCount(1), 1);
    });

    test('a 4xx stops the retries and surfaces the order for a person', () async {
      // A dealer gone inactive, a permission withdrawn. Retrying cannot fix it,
      // so it must stop retrying AND become visible rather than looping forever.
      final db = await memoryDb();
      addTearDown(db.close);
      await OutboxStore(db)
          .enqueue(kind: OutboxKind.orderCreate, payload: orderPayload());

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      unawaited(server.forEach((req) async {
        await req.drain<void>();
        final isMe = req.uri.path.endsWith('/auth/me');
        req.response
          ..statusCode = isMe ? 200 : 422
          ..headers.contentType = ContentType.json
          ..write(json.encode(isMe ? userJson : {'detail': 'dealer is inactive'}));
        await req.response.close();
      }));

      final container = await containerAt(server.port, db);
      addTearDown(container.dispose);

      final result = await container.read(outboxDrainerProvider).drain();

      expect(result.failed, 1);
      final failed = await OutboxStore(db).failed(1);
      expect(failed.single.lastError, contains('dealer is inactive'));
    });

    test('a 5xx defers, because the server may simply be restarting', () async {
      final db = await memoryDb();
      addTearDown(db.close);
      await OutboxStore(db)
          .enqueue(kind: OutboxKind.orderCreate, payload: orderPayload());

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      unawaited(server.forEach((req) async {
        await req.drain<void>();
        final isMe = req.uri.path.endsWith('/auth/me');
        req.response
          ..statusCode = isMe ? 200 : 503
          ..headers.contentType = ContentType.json
          ..write(json.encode(isMe ? userJson : {'detail': 'unavailable'}));
        await req.response.close();
      }));

      final container = await containerAt(server.port, db);
      addTearDown(container.dispose);

      final result = await container.read(outboxDrainerProvider).drain();

      expect(result.deferred, 1);
      expect(result.failed, 0);
      expect(await OutboxStore(db).pendingCount(1), 1);
    });

    test('going offline stops the pass instead of burning the whole queue',
        () async {
      // Three orders and no signal. Attempting all three would advance every
      // backoff counter for one piece of information — that there is no network —
      // and push them all further out for no reason.
      final db = await memoryDb();
      addTearDown(db.close);
      final store = OutboxStore(db);
      for (var i = 0; i < 3; i++) {
        await store.enqueue(kind: OutboxKind.orderCreate, payload: orderPayload());
      }

      final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = dead.port;
      await dead.close(force: true);

      final container = await containerAt(deadPort, db);
      addTearDown(container.dispose);

      await container.read(outboxDrainerProvider).drain();

      final rows = await db.raw.query('outbox', orderBy: 'id');
      expect(rows.first['attempts'], 1);
      expect(rows[1]['attempts'], 0,
          reason: 'the pass stopped at the first offline failure');
      expect(rows[2]['attempts'], 0);
    });

    test('a signed-out session sends nothing', () async {
      // Draining under no session, or the wrong one, would attribute a rep's work
      // to whoever happens to be signed in.
      final db = await memoryDb();
      addTearDown(db.close);
      await OutboxStore(db)
          .enqueue(kind: OutboxKind.orderCreate, payload: orderPayload());

      final container = ProviderContainer(overrides: [
        apiRootProvider.overrideWithValue('http://127.0.0.1:1'),
        localDbProvider.overrideWith((ref) async => db),
        tokenStoreProvider.overrideWithValue(_MemoryTokenStore()),
        sessionCacheProvider.overrideWithValue(_MemorySessionCache()),
      ]);
      addTearDown(container.dispose);
      await container.read(authProvider.notifier).whenRestored;

      final result = await container.read(outboxDrainerProvider).drain();

      expect(result.sent, 0);
      expect(await OutboxStore(db).pendingCount(1), 1,
          reason: 'the work is kept for when someone is signed in');
    });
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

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
import 'package:order_frontend/state/catalog_cache.dart';
import 'package:order_frontend/state/repositories.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The original complaint, in one sentence: the product list would not load on a
/// weak connection.
///
/// The cause was that opening the catalog *blocked* on a ~480KB download behind a
/// 30-second timeout — a request a field link cannot finish, so the screen showed
/// a spinner and then an error. These tests pin the fix: the catalog is served
/// from SQLite, and the network only ever improves it.
void main() {
  setUpAll(() {
    // Same SQLite, run in-process instead of over a platform channel.
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  const skuJson = [
    {'sku_code': 'P-100', 'name': 'Brake Shoe', 'uom': 'Pcs.', 'is_active': true},
    {'sku_code': 'P-200', 'name': 'Clutch Plate', 'uom': 'Pcs.', 'is_active': true},
  ];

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

  /// A fresh in-memory database per test, so one test's catalog cannot leak into
  /// the next.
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

  test('the catalog schema and round-trip survive a write/read cycle', () async {
    final db = await memoryDb();
    addTearDown(db.close);
    final cache = CatalogCache(db);

    await cache.writeSkus(
        skuJson.map((j) => Sku.fromJson(Map.of(j))).toList());

    final read = await cache.readSkus();
    expect(read.map((s) => s.skuCode), ['P-100', 'P-200']);
    expect(read.first.name, 'Brake Shoe');
    expect(await cache.syncedAt('skus'), isNotNull);
  });

  test('a rewrite replaces the working set rather than merging into it', () async {
    // The working set is whatever the server currently considers relevant, so a
    // part that drops out of it must vanish locally too. Merging would leave a
    // rep able to order a part head office has retired.
    final db = await memoryDb();
    addTearDown(db.close);
    final cache = CatalogCache(db);

    await cache.writeSkus(skuJson.map((j) => Sku.fromJson(Map.of(j))).toList());
    await cache.writeSkus([Sku.fromJson(Map.of(skuJson.first))]);

    final read = await cache.readSkus();
    expect(read.map((s) => s.skuCode), ['P-100']);
  });

  test('the pack ladder survives the cache', () async {
    // The failure this guards is silent and expensive. Cadila products cannot be
    // ordered as loose pieces: the rep picks CASE, and the app multiplies by the
    // server's factor to reach the priced unit. If the cache drops the ladder,
    // a cold start serves products that look ordinary, the picker stops offering
    // packs, and "2 cases" leaves the phone as 2 strips instead of 3,960 — on the
    // offline path only, where nobody would think to look.
    final db = await memoryDb();
    addTearDown(db.close);
    final cache = CatalogCache(db);

    await cache.writeSkus([
      Sku.fromJson(const {
        'sku_code': 'CAD-1',
        'name': 'Tablet Strip',
        'is_active': true,
        'price_uom': 'strip',
        'order_units': [
          {'code': 'BOX', 'label': '10T', 'qty_in_price_uom': 10},
          {'code': 'CASE', 'label': '30X10T', 'qty_in_price_uom': 1980},
        ],
      }),
    ]);

    final read = (await cache.readSkus()).single;
    expect(read.hasPackChoice, isTrue,
        reason: 'a cached Cadila product must still offer packs');
    expect(read.priceUom, 'strip');
    expect(read.orderUnits.map((u) => u.code), ['BOX', 'CASE']);
    // The factor is the whole point — it is what the quantity is multiplied by.
    expect(read.orderUnits.last.qtyInPriceUom, 1980);
    expect(read.orderUnits.first.display, 'BOX (10T)');
  });

  test('a product with no ladder round-trips as having none', () async {
    // Every Hero part is in this state, so it must be the quiet default rather
    // than something that throws or invents an empty pack.
    final db = await memoryDb();
    addTearDown(db.close);
    final cache = CatalogCache(db);
    await cache.writeSkus([Sku.fromJson(Map.of(skuJson.first))]);

    final read = (await cache.readSkus()).single;
    expect(read.hasPackChoice, isFalse);
    expect(read.orderUnits, isEmpty);
    expect(read.priceUom, isNull);
  });

  test('local search matches on both name and part code', () async {
    final db = await memoryDb();
    addTearDown(db.close);
    final cache = CatalogCache(db);
    await cache.writeSkus(skuJson.map((j) => Sku.fromJson(Map.of(j))).toList());

    expect((await cache.searchSkus('clutch')).single.skuCode, 'P-200');
    // Reps read part numbers off shelf labels, so code search matters as much.
    expect((await cache.searchSkus('P-1')).single.skuCode, 'P-100');
    expect(await cache.searchSkus('nothing-like-this'), isEmpty);
  });

  test('a cached catalog is served with the server unreachable', () async {
    // The heart of it. Previously this combination — data on the device, no
    // network — produced an error screen.
    final db = await memoryDb();
    addTearDown(db.close);
    await CatalogCache(db)
        .writeSkus(skuJson.map((j) => Sku.fromJson(Map.of(j))).toList());

    final dead = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = dead.port;
    await dead.close(force: true);

    final container = await containerAt(deadPort, db);
    addTearDown(container.dispose);

    final skus = await container.read(skusProvider.future);
    expect(skus.map((s) => s.skuCode), ['P-100', 'P-200'],
        reason: 'the catalog must open from disk with no network at all');
  });

  test('a background refresh failure leaves the cached catalog on screen',
      () async {
    // A silent refresh that fails must not replace usable data with a red error
    // box — that would be strictly worse than not refreshing.
    final db = await memoryDb();
    addTearDown(db.close);
    await CatalogCache(db)
        .writeSkus(skuJson.map((j) => Sku.fromJson(Map.of(j))).toList());

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    unawaited(server.forEach((req) async {
      await req.drain<void>();
      final isMe = req.uri.path.endsWith('/auth/me');
      req.response
        ..statusCode = isMe ? 200 : 500
        ..headers.contentType = ContentType.json
        ..write(json.encode(isMe ? userJson : {'detail': 'boom'}));
      await req.response.close();
    }));

    final container = await containerAt(server.port, db);
    addTearDown(container.dispose);

    await container.read(skusProvider.future);
    // Give the fire-and-forget refresh time to fail.
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final state = container.read(skusProvider);
    expect(state.hasError, isFalse,
        reason: 'a failed background refresh must not surface as an error');
    expect(state.value!.map((s) => s.skuCode), ['P-100', 'P-200']);
  });

  test('an empty cache falls back to the network and stores what it gets',
      () async {
    final db = await memoryDb();
    addTearDown(db.close);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    unawaited(server.forEach((req) async {
      await req.drain<void>();
      final isMe = req.uri.path.endsWith('/auth/me');
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(json.encode(isMe ? userJson : skuJson));
      await req.response.close();
    }));

    final container = await containerAt(server.port, db);
    addTearDown(container.dispose);

    final skus = await container.read(skusProvider.future);
    expect(skus.map((s) => s.skuCode), ['P-100', 'P-200']);
    // And it is now on disk, so the next cold start needs no network.
    expect((await CatalogCache(db).readSkus()).length, 2);
  });

  test('clearing drops every user-scoped table', () async {
    // Catalog and dealers are company-scoped; the next rep to sign in on this
    // handset must not inherit them.
    final db = await memoryDb();
    addTearDown(db.close);
    final cache = CatalogCache(db);
    await cache.writeSkus(skuJson.map((j) => Sku.fromJson(Map.of(j))).toList());
    await cache.writeCategories(
        [const Category(categoryId: 1, name: 'Brakes', isActive: true)]);

    await cache.clear();

    expect(await cache.readSkus(), isEmpty);
    expect(await cache.readCategories(), isEmpty);
    expect(await cache.syncedAt('skus'), isNull);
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

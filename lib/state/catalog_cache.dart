import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../core/local_db.dart';
import '../models/models.dart';

/// Local mirror of the reference data an order needs.
///
/// The rule everywhere below: **a read never waits on the network.** Screens get
/// whatever is on disk immediately, and a refresh runs behind them. That is the
/// difference between a catalog that opens in 30ms and one that times out — the
/// working set is ~480KB, which a field link cannot deliver inside any timeout
/// short enough to be worth having.
class CatalogCache {
  const CatalogCache(this._db);

  final LocalDb _db;
  Database get _raw => _db.raw;

  // -- SKUs -----------------------------------------------------------------

  Future<List<Sku>> readSkus() async {
    final rows = await _raw.query('skus', orderBy: 'name');
    return rows.map(_skuOf).toList();
  }

  /// Replaces the stored working set with [skus].
  ///
  /// Delete-then-insert inside one transaction rather than upsert: the working
  /// set is defined by what the server currently considers relevant, so a part
  /// that dropped out of it must disappear here too. A partial write would leave
  /// a catalog that is neither the old set nor the new one, hence the
  /// transaction.
  Future<void> writeSkus(List<Sku> skus) async {
    await _raw.transaction((txn) async {
      await txn.delete('skus');
      final batch = txn.batch();
      for (final s in skus) {
        batch.insert('skus', {
          'sku_code': s.skuCode,
          'name': s.name,
          'uom': s.uom,
          'category_id': s.categoryId,
          'price': s.price,
          'is_active': s.isActive ? 1 : 0,
          // The pack ladder. Stored whole as JSON because it is only ever read
          // with its SKU — and it must be stored at all, or an offline catalog
          // silently loses the ability to order in packs.
          'order_units': s.orderUnits.isEmpty
              ? null
              : json.encode([for (final u in s.orderUnits) u.toJson()]),
          'price_uom': s.priceUom,
          // Without these the offline catalog renders products the pricing flow
          // cannot value — the same failure shape as a missing ladder.
          'mrp': s.mrp,
          'rate': s.rate,
          'gst_rate': s.gstRate,
          'stock_qty': s.stockQty,
        });
      }
      await batch.commit(noResult: true);
    });
    await _touch('skus');
  }

  /// Substring search over the local set, mirroring what the catalog screen used
  /// to do in Dart over the whole list.
  ///
  /// Pushed into SQLite because it runs on every keystroke: over ~1.8k rows the
  /// in-memory filter allocated a new list each time and showed up as jank on the
  /// cheap handsets reps actually carry.
  Future<List<Sku>> searchSkus(String query, {int? categoryId, int limit = 200}) async {
    final conds = <String>['is_active = 1'];
    final args = <Object?>[];
    if (categoryId != null) {
      conds.add('category_id = ?');
      args.add(categoryId);
    }
    final q = query.trim();
    if (q.isNotEmpty) {
      conds.add('(name LIKE ? OR sku_code LIKE ?)');
      args..add('%$q%')..add('%$q%');
    }
    final rows = await _raw.query(
      'skus',
      where: conds.join(' AND '),
      whereArgs: args,
      orderBy: 'name',
      limit: limit,
    );
    return rows.map(_skuOf).toList();
  }

  // -- dealers --------------------------------------------------------------

  Future<List<Dealer>> readDealers() async {
    final rows = await _raw.query('dealers', orderBy: 'name');
    return rows.map(_dealerOf).toList();
  }

  Future<void> writeDealers(List<Dealer> dealers) async {
    await _raw.transaction((txn) async {
      await txn.delete('dealers');
      final batch = txn.batch();
      for (final d in dealers) {
        batch.insert('dealers', {
          'dealer_id': d.dealerId,
          'dealer_code': d.dealerCode,
          'name': d.name,
          'email': d.email,
          'phone': d.phone,
          'town': d.town,
          'status': d.status,
          'latitude': d.latitude,
          'longitude': d.longitude,
          'location_status': d.locationStatus,
        });
      }
      await batch.commit(noResult: true);
    });
    await _touch('dealers');
  }

  // -- categories -----------------------------------------------------------

  Future<List<Category>> readCategories() async {
    final rows = await _raw.query('categories', orderBy: 'name');
    return rows
        .map((r) => Category(
              categoryId: r['category_id'] as int,
              name: r['name'] as String,
              isActive: (r['is_active'] as int? ?? 1) == 1,
            ))
        .toList();
  }

  Future<void> writeCategories(List<Category> categories) async {
    await _raw.transaction((txn) async {
      await txn.delete('categories');
      final batch = txn.batch();
      for (final c in categories) {
        batch.insert('categories', {
          'category_id': c.categoryId,
          'name': c.name,
          'is_active': c.isActive ? 1 : 0,
        });
      }
      await batch.commit(noResult: true);
    });
    await _touch('categories');
  }

  // -- sync bookkeeping -----------------------------------------------------

  /// When [entity] was last successfully pulled, or null if never.
  Future<DateTime?> syncedAt(String entity) async {
    final rows = await _raw.query('sync_state',
        where: 'entity = ?', whereArgs: [entity], limit: 1);
    if (rows.isEmpty) return null;
    final raw = rows.first['synced_at'] as String?;
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<String?> etag(String entity) async {
    final rows = await _raw.query('sync_state',
        where: 'entity = ?', whereArgs: [entity], limit: 1);
    return rows.isEmpty ? null : rows.first['etag'] as String?;
  }

  Future<void> setEtag(String entity, String? value) async {
    await _raw.insert(
      'sync_state',
      {'entity': entity, 'etag': value, 'synced_at': DateTime.now().toIso8601String()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _touch(String entity) async {
    final existing = await etag(entity);
    await _raw.insert(
      'sync_state',
      {
        'entity': entity,
        'synced_at': DateTime.now().toIso8601String(),
        'etag': existing,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Drops everything user-scoped. Called on logout: the catalog and dealer book
  /// are company-scoped, so the next person to sign in on this handset must not
  /// inherit the previous rep's.
  Future<void> clear() async {
    await _raw.transaction((txn) async {
      await txn.delete('skus');
      await txn.delete('dealers');
      await txn.delete('categories');
      await txn.delete('sync_state');
    });
  }

  static Sku _skuOf(Map<String, Object?> r) => Sku(
        skuCode: r['sku_code'] as String,
        name: r['name'] as String,
        uom: r['uom'] as String?,
        categoryId: r['category_id'] as int?,
        price: (r['price'] as num?)?.toDouble(),
        isActive: (r['is_active'] as int? ?? 1) == 1,
        orderUnits: _orderUnitsOf(r['order_units']),
        priceUom: r['price_uom'] as String?,
        mrp: (r['mrp'] as num?)?.toDouble(),
        rate: (r['rate'] as num?)?.toDouble(),
        gstRate: (r['gst_rate'] as num?)?.toDouble(),
        stockQty: (r['stock_qty'] as num?)?.toDouble(),
      );

  /// Parses the stored ladder, falling back to "no packs" on anything malformed.
  ///
  /// An empty ladder is a legitimate state — a product with no packs has one —
  /// so a bad row degrades to a product ordered in pieces rather than throwing
  /// and taking the whole catalog read with it.
  static List<OrderUnit> _orderUnitsOf(Object? raw) {
    if (raw == null) return const [];
    try {
      final decoded = json.decode(raw as String);
      if (decoded is! List) return const [];
      return [
        for (final u in decoded) OrderUnit.fromJson(u as Map<String, dynamic>),
      ];
    } catch (_) {
      return const [];
    }
  }

  static Dealer _dealerOf(Map<String, Object?> r) => Dealer(
        dealerId: r['dealer_id'] as int,
        dealerCode: r['dealer_code'] as String?,
        name: r['name'] as String,
        email: r['email'] as String?,
        phone: r['phone'] as String?,
        town: r['town'] as String?,
        status: r['status'] as String,
        latitude: (r['latitude'] as num?)?.toDouble(),
        longitude: (r['longitude'] as num?)?.toDouble(),
        locationStatus: r['location_status'] as String? ?? 'stored',
      );
}

/// Resolves once the database is open. Null while it is still opening, so
/// callers can fall back to a network-only path on the very first frame rather
/// than blocking on disk.
final catalogCacheProvider = FutureProvider<CatalogCache>(
    (ref) async => CatalogCache(await ref.watch(localDbProvider.future)));

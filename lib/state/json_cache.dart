import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../core/api_client.dart';
import '../core/local_db.dart';

/// Last-response store for reads whose only offline requirement is "show me what
/// you had last time".
///
/// Dealer analytics, visit notes, the month summary, today's orders. None of them
/// is queried locally — each is read whole by one screen and replaced whole by
/// the next sync — so a purpose-built table per entity would be cost without
/// benefit.
///
/// The problem it solves: the dealer session, which a rep opens at every single
/// visit, made three independent network calls and rendered an error card for
/// each one that failed. On a weak link the screen was three failures stacked
/// where it should have been yesterday's numbers.
class JsonCache {
  const JsonCache(this._db);

  final LocalDb _db;
  Database get _raw => _db.raw;

  Future<void> write(String key, Object body) async {
    await _raw.insert(
      'json_cache',
      {
        'key': key,
        'body': json.encode(body),
        'fetched_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// The stored body, or null if nothing was ever cached under [key].
  ///
  /// Deliberately has no expiry. Stale analytics are worth something to a rep
  /// standing in a shop; an empty screen is worth nothing, and there is no
  /// fresher copy to offer them.
  Future<Object?> read(String key) async {
    final rows = await _raw
        .query('json_cache', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    try {
      return json.decode(rows.first['body'] as String);
    } catch (_) {
      // Written by an older build in a shape that no longer parses.
      return null;
    }
  }

  Future<DateTime?> fetchedAt(String key) async {
    final rows = await _raw.query('json_cache',
        columns: ['fetched_at'], where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return DateTime.tryParse(rows.first['fetched_at'] as String);
  }

  /// Drops everything. Called on logout — these bodies are one rep's dealers and
  /// one rep's numbers.
  Future<void> clear() async => _raw.delete('json_cache');
}

final jsonCacheProvider = FutureProvider<JsonCache>(
    (ref) async => JsonCache(await ref.watch(localDbProvider.future)));

/// Fetches [key] from the network, falling back to the last stored copy.
///
/// The shape every cached read in the app uses:
///
///  * network succeeds -> store it and return it
///  * network fails and something is cached -> return the cached copy
///  * network fails and nothing is cached -> rethrow, because there is genuinely
///    nothing to show and the screen should say so
///
/// Only transport failures fall back. A 403 is a real answer about what this rep
/// may see, and serving cached data past it would show them something they are no
/// longer entitled to.
Future<T> cachedRead<T>({
  required JsonCache cache,
  required String key,
  required Future<Object> Function() fetch,
  required T Function(Object json) parse,
}) async {
  try {
    final fresh = await fetch();
    await cache.write(key, fresh);
    return parse(fresh);
  } on ApiException catch (e) {
    if (e.statusCode != null) rethrow;
    final cached = await cache.read(key);
    if (cached == null) rethrow;
    return parse(cached);
  }
}

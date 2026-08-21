import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// The on-device database.
///
/// Holds the reference data an order needs — catalog, dealers, categories — plus
/// the outbox of writes waiting for a connection. Everything here exists so the
/// app can open, and let a rep work, with no network at all: the previous design
/// fetched all of it on every cold start, which on a field link simply did not
/// finish.
///
/// Deliberately not a cache of HTTP responses. Rows are stored in their parsed
/// shape and queried, because the order flow filters ~1.8k parts on every
/// keystroke and re-decoding JSON to do that would be slower than the network it
/// replaces.
class LocalDb {
  LocalDb._(this._db);

  final Database _db;
  Database get raw => _db;

  static const _fileName = 'wms_local.db';

  /// Bump when [_migrate] gains a step.
  static const _version = 5;

  static Future<LocalDb> open({String? path}) async {
    final dir = await getDatabasesPath();
    final db = await openDatabase(
      path ?? p.join(dir, _fileName),
      version: _version,
      onCreate: (db, version) => _migrate(db, 0, version),
      onUpgrade: (db, from, to) => _migrate(db, from, to),
      onConfigure: (db) async {
        // Off by default in SQLite and required by the outbox, which references
        // nothing today but will once attempts are journalled per item.
        await db.execute('PRAGMA foreign_keys = ON');
      },
    );
    return LocalDb._(db);
  }

  /// Applies every migration step above [from] up to [to].
  ///
  /// Written as a switch that falls through rather than one create block, so an
  /// installed app upgrades along exactly the same path a fresh install builds.
  static Future<void> _migrate(Database db, int from, int to) async {
    final batch = db.batch();

    if (from < 1) {
      // Catalog. `sku_code` is the natural key and what every other table and the
      // API refer to, so there is no surrogate id to keep in step.
      batch.execute('''
        CREATE TABLE skus (
          sku_code    TEXT PRIMARY KEY,
          name        TEXT NOT NULL,
          uom         TEXT,
          category_id INTEGER,
          price       REAL,
          is_active   INTEGER NOT NULL DEFAULT 1
        )
      ''');
      // The catalog step filters by name and by code on every keystroke. Without
      // these each keystroke is a full scan of the working set.
      batch.execute('CREATE INDEX idx_skus_name ON skus (name)');
      batch.execute('CREATE INDEX idx_skus_category ON skus (category_id)');

      batch.execute('''
        CREATE TABLE dealers (
          dealer_id       INTEGER PRIMARY KEY,
          dealer_code     TEXT,
          name            TEXT NOT NULL,
          email           TEXT,
          phone           TEXT,
          town            TEXT,
          status          TEXT NOT NULL,
          latitude        REAL,
          longitude       REAL,
          location_status TEXT NOT NULL DEFAULT 'stored'
        )
      ''');
      batch.execute('CREATE INDEX idx_dealers_name ON dealers (name)');

      batch.execute('''
        CREATE TABLE categories (
          category_id INTEGER PRIMARY KEY,
          name        TEXT NOT NULL,
          is_active   INTEGER NOT NULL DEFAULT 1
        )
      ''');

      // When each entity was last pulled, and the validator to send next time.
      // `etag` is what turns a daily catalog refresh into a 304 of a few hundred
      // bytes instead of half a megabyte.
      batch.execute('''
        CREATE TABLE sync_state (
          entity    TEXT PRIMARY KEY,
          synced_at TEXT,
          etag      TEXT
        )
      ''');

      // Writes waiting for a connection. `idem_key` is generated once, when the
      // rep hits submit, and reused for every attempt — it is what makes retrying
      // safe rather than a way to create duplicate orders.
      batch.execute('''
        CREATE TABLE outbox (
          id            INTEGER PRIMARY KEY AUTOINCREMENT,
          kind          TEXT NOT NULL,
          idem_key      TEXT NOT NULL UNIQUE,
          payload       TEXT NOT NULL,
          file_path     TEXT,
          status        TEXT NOT NULL DEFAULT 'pending',
          attempts      INTEGER NOT NULL DEFAULT 0,
          next_attempt_at TEXT,
          last_error    TEXT,
          created_at    TEXT NOT NULL,
          updated_at    TEXT NOT NULL,
          user_id       INTEGER
        )
      ''');
      // The drainer's only query: what is due, oldest first.
      batch.execute(
          'CREATE INDEX idx_outbox_due ON outbox (status, next_attempt_at)');
    }

    if (from < 2) {
      // A generic store for JSON responses whose only requirement is "show me
      // what you had last time" — dealer analytics, visit notes, the month
      // summary. Purpose-built tables would buy nothing: nothing queries inside
      // these, they are read whole by one screen and replaced whole by the next
      // sync.
      //
      // The dealer session was entirely network-gated: analytics, today's orders
      // and notes each rendered an error card of their own on a weak link, so the
      // screen a rep opens at every single visit was three failures stacked.
      batch.execute('''
        CREATE TABLE json_cache (
          key        TEXT PRIMARY KEY,
          body       TEXT NOT NULL,
          fetched_at TEXT NOT NULL
        )
      ''');
    }

    if (from < 3) {
      // The pack ladder, added for Cadila. A product there cannot be ordered as
      // loose pieces: the rep picks BOX or CASE and the app multiplies by the
      // server's factor to get the priced unit.
      //
      // These MUST be cached with the rest of the SKU. Without them a cold start
      // reads a catalog whose products have no ladder, the picker silently stops
      // offering packs, and a "2 cases" order goes out as 2 pieces — the 66x
      // error `_Line.pricedQty` exists to prevent, arriving only on the offline
      // path where nobody would think to look.
      //
      // order_units is JSON rather than a child table: it is read and written
      // whole with its SKU and never queried into.
      batch.execute('ALTER TABLE skus ADD COLUMN order_units TEXT');
      batch.execute('ALTER TABLE skus ADD COLUMN price_uom TEXT');
      // Existing rows were written before this column existed and are therefore
      // missing the ladder. Clearing the sync marker forces a full refetch rather
      // than leaving a rep on a catalog that quietly cannot do packs.
      batch.execute("DELETE FROM sync_state WHERE entity = 'skus'");
      batch.execute('DELETE FROM skus');
    }

    if (from < 4) {
      // Price and stock, added for the Cadila pack-and-price flow. That flow
      // values every line in the app — margin off cost, discount against MRP —
      // so without these a cached catalog can render the products but not price
      // a single one of them.
      //
      // Cached for the same reason as the ladder above: the rep prices the order
      // standing in the shop, which is exactly where the link is worst.
      batch.execute('ALTER TABLE skus ADD COLUMN mrp REAL');
      batch.execute('ALTER TABLE skus ADD COLUMN rate REAL');
      batch.execute('ALTER TABLE skus ADD COLUMN gst_rate REAL');
      batch.execute('ALTER TABLE skus ADD COLUMN stock_qty REAL');
      // Same reasoning as step 3: rows written before these columns existed carry
      // no price, and a silently unpriceable catalog is worse than a refetch.
      batch.execute("DELETE FROM sync_state WHERE entity = 'skus'");
      batch.execute('DELETE FROM skus');
    }

    if (from < 5) {
      // No schema change — a forced refetch.
      //
      // Until now the catalog endpoint never selected product_id, which is the key
      // it joins the packaging ladder and prices on. Every SKU therefore arrived
      // with an empty ladder, and got cached that way. The server is fixed, but a
      // rep already holding that cache would keep seeing one quantity box per
      // product until the next sync fell due, so the stale rows go now.
      batch.execute("DELETE FROM sync_state WHERE entity = 'skus'");
      batch.execute('DELETE FROM skus');
    }

    await batch.commit(noResult: true);
  }

  Future<void> close() => _db.close();
}

/// Opened once and shared. Overridden in tests with an in-memory database.
///
/// Async because opening touches the filesystem; callers that need it
/// synchronously should watch a provider that already awaited it.
final localDbProvider = FutureProvider<LocalDb>((ref) async {
  final db = await LocalDb.open();
  ref.onDispose(db.close);
  return db;
});

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../core/local_db.dart';

/// The queue of writes waiting for a connection.
///
/// Submitting no longer means "send this now and tell the rep if it fails". It
/// means "record this intent durably, then send it whenever the network allows".
/// The rep is never blocked by a link they cannot control, and an order taken in
/// a shop with no signal is not lost when they walk out.
///
/// The piece that makes it safe is [OutboxItem.idemKey]: generated **once**, when
/// the rep hits submit, and sent on every attempt. The server records it against
/// the response, so an attempt whose reply was lost is replayed rather than
/// re-executed. Retrying without that would be a machine for producing duplicate
/// orders.

/// What an entry does when it reaches the server. The value is persisted, so
/// renaming one strands rows already queued on a device.
enum OutboxKind {
  orderCreate('order.create'),
  orderPhoto('order.photo'),
  orderUpdate('order.update'),
  visitCheckIn('visit.check_in'),
  visitCheckOut('visit.check_out'),
  visitNotes('visit.notes'),
  dealerPropose('dealer.propose'),
  dealerLocationPhoto('dealer.location_photo');

  const OutboxKind(this.wire);
  final String wire;

  static OutboxKind? fromWire(String s) {
    for (final k in OutboxKind.values) {
      if (k.wire == s) return k;
    }
    return null;
  }
}

/// Where an entry stands.
enum OutboxStatus {
  /// Waiting for its next attempt.
  pending,

  /// Given up on. The server refused it in a way retrying cannot fix, so it needs
  /// a person. Surfaced in the "needs attention" tray rather than discarded —
  /// silently dropping a rep's order would be worse than any error message.
  failed,
}

class OutboxItem {
  const OutboxItem({
    required this.id,
    required this.kind,
    required this.idemKey,
    required this.payload,
    required this.status,
    required this.attempts,
    required this.createdAt,
    this.filePath,
    this.nextAttemptAt,
    this.lastError,
    this.userId,
  });

  final int id;
  final OutboxKind kind;
  final String idemKey;
  final Map<String, dynamic> payload;

  /// A photo on disk belonging to this entry, deleted once it lands.
  final String? filePath;

  final OutboxStatus status;
  final int attempts;
  final DateTime createdAt;
  final DateTime? nextAttemptAt;
  final String? lastError;
  final int? userId;

  /// What the rep sees in the pending list.
  String get describe => switch (kind) {
        OutboxKind.orderCreate => 'Order for ${payload['dealer_name'] ?? 'dealer'}',
        OutboxKind.orderPhoto => 'Paper order for ${payload['dealer_name'] ?? 'dealer'}',
        OutboxKind.orderUpdate => 'Change to order ${payload['order_id']}',
        OutboxKind.visitCheckIn => 'Check-in at ${payload['dealer_name'] ?? 'dealer'}',
        OutboxKind.visitCheckOut => 'Check-out from ${payload['dealer_name'] ?? 'dealer'}',
        OutboxKind.visitNotes => 'Visit note',
        OutboxKind.dealerPropose => 'New dealer: ${payload['name']}',
        OutboxKind.dealerLocationPhoto => 'Shop location photo',
      };

  static OutboxItem fromRow(Map<String, Object?> r) => OutboxItem(
        id: r['id'] as int,
        kind: OutboxKind.fromWire(r['kind'] as String) ?? OutboxKind.orderCreate,
        idemKey: r['idem_key'] as String,
        payload: json.decode(r['payload'] as String) as Map<String, dynamic>,
        filePath: r['file_path'] as String?,
        status: (r['status'] as String) == 'failed'
            ? OutboxStatus.failed
            : OutboxStatus.pending,
        attempts: r['attempts'] as int? ?? 0,
        createdAt: DateTime.parse(r['created_at'] as String),
        nextAttemptAt: (r['next_attempt_at'] as String?) == null
            ? null
            : DateTime.tryParse(r['next_attempt_at'] as String),
        lastError: r['last_error'] as String?,
        userId: r['user_id'] as int?,
      );
}

/// Backoff schedule, indexed by attempt count.
///
/// Front-loaded because most failures on a field link are a momentary dropout
/// that clears in seconds; the long tail exists so a phone left in a basement all
/// afternoon is not retrying every ten seconds and flattening the battery. The
/// last entry repeats once exhausted.
const _backoff = <Duration>[
  Duration(seconds: 5),
  Duration(seconds: 15),
  Duration(seconds: 45),
  Duration(minutes: 3),
  Duration(minutes: 10),
  Duration(minutes: 30),
  Duration(hours: 1),
];

/// After this many attempts an entry stops retrying on its own and waits for a
/// person. It is never deleted.
const _maxAttempts = 25;

class OutboxStore {
  OutboxStore(this._db);

  final LocalDb _db;
  Database get _raw => _db.raw;
  static const _uuid = Uuid();

  /// Queue an intent. Returns the entry's idempotency key, which is what makes
  /// every later attempt safe.
  Future<String> enqueue({
    required OutboxKind kind,
    required Map<String, dynamic> payload,
    String? filePath,
    int? userId,
  }) async {
    final key = _uuid.v4();
    final now = DateTime.now();
    await _raw.insert('outbox', {
      'kind': kind.wire,
      'idem_key': key,
      'payload': json.encode(payload),
      'file_path': filePath,
      'status': 'pending',
      'attempts': 0,
      // Due immediately: if there is signal, the rep should see it go while they
      // are still looking at the confirmation.
      'next_attempt_at': now.toIso8601String(),
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
      'user_id': userId,
    });
    return key;
  }

  /// Restricts a query to one rep's work.
  ///
  /// Entries are owned by whoever raised them, and a shared handset can hold two
  /// reps' queues at once. Sending one rep's order under another's token would
  /// attribute the visit, the location and the commission to the wrong person —
  /// so identity, not just "someone is signed in", decides what may go.
  ///
  /// Rows written before ownership was recorded have a null `user_id` and are
  /// visible to whoever is signed in; there is no better answer for them, and
  /// they are strictly better sent than stranded.
  static const _ownedBy = '(user_id IS NULL OR user_id = ?)';

  /// Entries due to be attempted now, oldest first.
  ///
  /// Order matters beyond fairness: a check-in must reach the server before the
  /// orders taken during that visit, or they arrive with no visit to belong to.
  /// Insertion order gives that for free.
  Future<List<OutboxItem>> due(int? userId, {int limit = 20}) async {
    final rows = await _raw.query(
      'outbox',
      where: "status = 'pending' AND $_ownedBy "
          'AND (next_attempt_at IS NULL OR next_attempt_at <= ?)',
      whereArgs: [userId, DateTime.now().toIso8601String()],
      orderBy: 'id',
      limit: limit,
    );
    return rows.map(OutboxItem.fromRow).toList();
  }

  /// Everything not yet delivered — what the pending badge counts.
  Future<List<OutboxItem>> pending(int? userId) async {
    final rows = await _raw.query('outbox',
        where: "status = 'pending' AND $_ownedBy",
        whereArgs: [userId],
        orderBy: 'id');
    return rows.map(OutboxItem.fromRow).toList();
  }

  /// Entries that gave up and need a person — the "needs attention" tray.
  Future<List<OutboxItem>> failed(int? userId) async {
    final rows = await _raw.query('outbox',
        where: "status = 'failed' AND $_ownedBy",
        whereArgs: [userId],
        orderBy: 'id');
    return rows.map(OutboxItem.fromRow).toList();
  }

  Future<int> pendingCount(int? userId) async {
    final r = await _raw.rawQuery(
      "SELECT COUNT(*) c FROM outbox WHERE status = 'pending' AND $_ownedBy",
      [userId],
    );
    return (r.first['c'] as int?) ?? 0;
  }

  Future<int> failedCount(int? userId) async {
    final r = await _raw.rawQuery(
      "SELECT COUNT(*) c FROM outbox WHERE status = 'failed' AND $_ownedBy",
      [userId],
    );
    return (r.first['c'] as int?) ?? 0;
  }

  /// Delivered. The row goes, and so does any photo it was carrying.
  Future<void> complete(int id) async {
    await _raw.delete('outbox', where: 'id = ?', whereArgs: [id]);
  }

  /// Merges [patch] into a queued entry's payload.
  ///
  /// Exists for the two-step photo order: the order is created first (a kilobyte
  /// of JSON, seconds on any link) and the image attached second. Writing the new
  /// order id back means a retry between the two steps resumes at the upload
  /// instead of raising a second order.
  Future<void> mergePayload(int id, Map<String, dynamic> patch) async {
    final rows = await _raw
        .query('outbox', columns: ['payload'], where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return;
    final payload = json.decode(rows.first['payload'] as String) as Map<String, dynamic>
      ..addAll(patch);
    await _raw.update(
      'outbox',
      {'payload': json.encode(payload), 'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// The attempt failed but is worth repeating. Schedules the next one.
  Future<void> deferAfterFailure(OutboxItem item, String error) async {
    final attempts = item.attempts + 1;
    final delay = _backoff[attempts.clamp(1, _backoff.length) - 1];
    await _raw.update(
      'outbox',
      {
        'attempts': attempts,
        'last_error': error,
        // Past the attempt ceiling it stops retrying by itself, but stays in the
        // queue for a person to look at.
        'status': attempts >= _maxAttempts ? 'failed' : 'pending',
        'next_attempt_at': DateTime.now().add(delay).toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [item.id],
    );
  }

  /// The server refused it in a way retrying cannot fix. Stop, and surface it.
  Future<void> markFailed(int id, String error) async {
    await _raw.update(
      'outbox',
      {
        'status': 'failed',
        'last_error': error,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Put a failed entry back in the queue — the rep tapping "try again" in the
  /// attention tray. The idempotency key is unchanged, so if an earlier attempt
  /// did in fact land, this replays that response instead of duplicating it.
  Future<void> retry(int id) async {
    await _raw.update(
      'outbox',
      {
        'status': 'pending',
        'attempts': 0,
        'last_error': null,
        'next_attempt_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Abandon an entry for good — the rep deciding a failed order should not be
  /// sent. Deliberately explicit; nothing else deletes an undelivered write.
  Future<void> discard(int id) async {
    await _raw.delete('outbox', where: 'id = ?', whereArgs: [id]);
  }

  /// Deliberately absent: there is no "clear the outbox on logout".
  ///
  /// The queue holds work a rep did in front of a dealer that has not reached the
  /// office. Logging out — including the involuntary kind, when a session expires
  /// — must never destroy it. Ownership filtering above is what keeps one rep's
  /// entries from being sent under another's credentials; the entries themselves
  /// simply wait for their owner to sign back in.
  ///
  /// Only [discard], driven by an explicit confirmation, removes undelivered work.
}

final outboxStoreProvider = FutureProvider<OutboxStore>(
    (ref) async => OutboxStore(await ref.watch(localDbProvider.future)));

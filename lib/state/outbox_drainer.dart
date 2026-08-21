import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/background_upload.dart';
import '../core/photo.dart';
import 'auth.dart';
import 'outbox.dart';
import 'repositories.dart';
import 'visit.dart';

/// Sends what the outbox is holding.
///
/// Runs when there is reason to think it will succeed — app start, the radio
/// coming back, the rep checking out of a dealer — rather than on a timer. A
/// phone with no signal retrying every few seconds costs battery and achieves
/// nothing; the OS already tells us when that changes.
///
/// One drain at a time. Two concurrent drains would take the same rows and send
/// them twice; the server's idempotency keys would catch that, but only after the
/// bytes had already gone up a link that cannot spare them.

/// Summary of a drain pass, for the UI and for tests.
class DrainResult {
  const DrainResult({this.sent = 0, this.deferred = 0, this.failed = 0});

  final int sent;
  final int deferred;
  final int failed;

  bool get didWork => sent > 0 || failed > 0;

  @override
  String toString() => 'DrainResult(sent: $sent, deferred: $deferred, failed: $failed)';
}

class OutboxDrainer {
  OutboxDrainer(this._ref);

  final Ref _ref;
  Future<DrainResult>? _inFlight;

  /// Drain now, sharing one pass with any caller that asks while it runs.
  Future<DrainResult> drain() {
    return _inFlight ??= _drain().whenComplete(() => _inFlight = null);
  }

  Future<DrainResult> _drain() async {
    // Nothing can be sent under a session we do not have, and draining one rep's
    // queue with another's token would attribute their work to the wrong person.
    if (!_ref.read(authProvider).isAuthed) return const DrainResult();

    final store = await _ref.read(outboxStoreProvider.future);
    final userId = _ref.read(authProvider).user?.userId;
    final items = await store.due(userId);
    if (items.isEmpty) return const DrainResult();

    var sent = 0, deferred = 0, failed = 0;
    for (final item in items) {
      // Strictly sequential. These are ordered by dependency — a check-in before
      // the orders raised during it — and a narrow uplink is not made faster by
      // several uploads competing for it.
      final outcome = await _send(item, store);
      switch (outcome) {
        case _Outcome.sent:
          sent++;
        case _Outcome.deferred:
          deferred++;
        case _Outcome.failed:
          failed++;
        case _Outcome.stop:
          // Offline. Everything behind this would fail identically, so stop
          // rather than burning through the whole queue's attempt counters.
          return DrainResult(sent: sent, deferred: deferred + 1, failed: failed);
      }
    }
    return DrainResult(sent: sent, deferred: deferred, failed: failed);
  }

  /// Ask Android to finish this entry's upload after the app closes.
  ///
  /// Only for entries whose remaining work is a single file POST to a known
  /// order — the worker is deliberately too thin to create anything. An entry
  /// still waiting to create its order stays with the Dart drainer.
  Future<void> _scheduleInBackground(OutboxItem item) async {
    final path = item.filePath;
    final orderId = (item.payload['order_id'] as num?)?.toInt();
    if (path == null || orderId == null) return;
    if (item.kind != OutboxKind.orderPhoto) return;

    final token = _ref.read(authProvider).token;
    if (token == null) return;

    await _ref.read(backgroundUploaderProvider).schedule(
          outboxId: item.id,
          url: '${_ref.read(apiRootProvider)}/orders/$orderId/photo',
          filePath: path,
          token: token,
          idemKey: item.idemKey,
        );
  }

  Future<_Outcome> _send(OutboxItem item, OutboxStore store) async {
    try {
      await _dispatch(item);
      await store.complete(item.id);
      // Beat the OS to it. The idempotency key would make a duplicate harmless,
      // but re-uploading a photo the server already has spends a rep's data for
      // nothing.
      await _ref.read(backgroundUploaderProvider).cancel(item.id);
      // The photo has landed; the local copy is now just occupying the device.
      if (item.filePath != null) {
        await discardPhoto(File(item.filePath!));
      }
      return _Outcome.sent;
    } on ApiException catch (e) {
      final status = e.statusCode;

      // No status means the request never reached a server — offline, DNS,
      // timeout. Always worth another go, and a signal that the rest of the queue
      // will fare no better right now.
      if (status == null) {
        await store.deferAfterFailure(item, e.message);
        // Hand any photo to the OS on the way out. This is the one case the
        // in-app drainer cannot cover: the rep pockets the phone, the app is
        // closed, and the signal returns half an hour later on the road.
        await _scheduleInBackground(item);
        return _Outcome.stop;
      }

      // 409 from the idempotency guard means an identical attempt is still being
      // processed. Backing off is exactly right.
      if (status == 409 || status == 408 || status == 429 || status >= 500) {
        await store.deferAfterFailure(item, e.message);
        return _Outcome.deferred;
      }

      // Any other 4xx is the server saying this request is wrong: a dealer gone
      // inactive, a permission withdrawn, a validation rule. Retrying cannot fix
      // it, so stop and put it where a person will see it.
      await store.markFailed(item.id, e.message);
      return _Outcome.failed;
    } catch (e) {
      // A bug in our own encoding, or a file that vanished. Not retryable, and
      // hiding it would lose the rep's work silently.
      await store.markFailed(item.id, '$e');
      return _Outcome.failed;
    }
  }

  /// Performs the request an entry describes.
  ///
  /// Every call passes `item.idemKey`, which is what lets this be retried without
  /// creating duplicates.
  Future<void> _dispatch(OutboxItem item) async {
    final orders = _ref.read(ordersRepoProvider);
    final dealers = _ref.read(dealersRepoProvider);
    final visits = _ref.read(visitsRepoProvider);
    final p = item.payload;

    // Provenance and capture time, forwarded verbatim from whatever the screen
    // recorded at submit. Captured then, not now: by the time this drains, the
    // rep may be an hour and twenty kilometres away, and the audit trail has to
    // describe where they actually were.
    final locationMeta = <String, dynamic>{
      for (final k in const [
        'location_source',
        'location_age_s',
        'location_is_mocked',
        'captured_at',
      ])
        if (p[k] != null) k: p[k],
    };

    switch (item.kind) {
      case OutboxKind.orderCreate:
        await orders.create(
          idempotencyKey: item.idemKey,
          dealerId: p['dealer_id'] as int,
          latitude: (p['latitude'] as num).toDouble(),
          longitude: (p['longitude'] as num).toDouble(),
          accuracyM: (p['location_accuracy_m'] as num?)?.toDouble(),
          locationMeta: locationMeta,
          notes: p['notes'] as String?,
          items: [
            for (final it in (p['items'] as List))
              (
                skuCode: it['sku_code'] as String,
                quantity: it['quantity_requested'] as int,
                // Carried through from the queued payload. An order raised before
                // this field existed simply has no key here, and goes up unpriced
                // exactly as it did when it was queued.
                netRate: (it['net_rate'] as num?)?.toDouble(),
              ),
          ],
        );

      case OutboxKind.orderPhoto:
        // Two steps, deliberately.
        //
        // As one multipart request the image dominated it, so a paper order took
        // minutes on a field uplink and failed whole if the link died. Sent
        // separately, the order itself is a kilobyte and lands in a second or
        // two — the rep gets their number immediately — and only the image is
        // left to make its own way up.
        //
        // The order id is written back to the queue entry between the steps, so
        // a retry in between resumes at the upload rather than raising a second
        // order. The idempotency key would catch a duplicate anyway; this avoids
        // spending the round trip to find that out.
        var orderId = (p['order_id'] as num?)?.toInt();
        if (orderId == null) {
          final created = await orders.createFromPhoto(
            idempotencyKey: item.idemKey,
            dealerId: p['dealer_id'] as int,
            latitude: (p['latitude'] as num).toDouble(),
            longitude: (p['longitude'] as num).toDouble(),
            accuracyM: (p['location_accuracy_m'] as num?)?.toDouble(),
            locationMeta: locationMeta,
            notes: p['notes'] as String?,
          );
          orderId = created.orderId;
          final store = await _ref.read(outboxStoreProvider.future);
          await store.mergePayload(item.id, {'order_id': orderId});
        }
        if (item.filePath != null) {
          await orders.attachPhoto(orderId, item.filePath!);
        }

      case OutboxKind.orderUpdate:
        await orders.update(
          p['order_id'] as int,
          idempotencyKey: item.idemKey,
          notes: p['notes'] as String?,
          dealerId: p['dealer_id'] as int?,
          items: (p['items'] as List?)
              ?.map((it) => (
                    skuCode: it['sku_code'] as String,
                    quantity: it['quantity_requested'] as int
                  ))
              .toList(),
        );

      case OutboxKind.visitCheckIn:
        await visits.checkIn(
          idempotencyKey: item.idemKey,
          dealerId: p['dealer_id'] as int,
          latitude: (p['latitude'] as num).toDouble(),
          longitude: (p['longitude'] as num).toDouble(),
          accuracyM: (p['location_accuracy_m'] as num?)?.toDouble(),
        );

      case OutboxKind.visitCheckOut:
        await visits.checkOut(
          latitude: (p['latitude'] as num).toDouble(),
          longitude: (p['longitude'] as num).toDouble(),
          accuracyM: (p['location_accuracy_m'] as num?)?.toDouble(),
        );

      case OutboxKind.visitNotes:
        await visits.saveNotes(p['visit_id'] as int, p['notes'] as String? ?? '');

      case OutboxKind.dealerPropose:
        await dealers.proposeDealer(
          idempotencyKey: item.idemKey,
          name: p['name'] as String,
          photoPath: item.filePath!,
          latitude: (p['latitude'] as num).toDouble(),
          longitude: (p['longitude'] as num).toDouble(),
          accuracyM: (p['accuracy_m'] as num?)?.toDouble(),
        );

      case OutboxKind.dealerLocationPhoto:
        await dealers.submitLocationPhoto(
          idempotencyKey: item.idemKey,
          dealerId: p['dealer_id'] as int,
          photoPath: item.filePath!,
          latitude: (p['latitude'] as num).toDouble(),
          longitude: (p['longitude'] as num).toDouble(),
          accuracyM: (p['accuracy_m'] as num?)?.toDouble(),
          note: p['note'] as String?,
        );
    }
  }
}

enum _Outcome { sent, deferred, failed, stop }

final outboxDrainerProvider = Provider<OutboxDrainer>((ref) => OutboxDrainer(ref));

/// Drains whenever the device regains a connection.
///
/// The single highest-value trigger: a rep walks out of a shop, the radio
/// reattaches, and the morning's orders go up without anyone touching the phone.
///
/// Everything here is wrapped, and the failure is swallowed on purpose. This is a
/// convenience — the queue also drains on launch, at check-out, and on demand —
/// so a platform channel that misbehaves on some handset must degrade to "drains
/// slightly later" and never to an app that will not start. It is initialised off
/// the first frame for the same reason.
final outboxAutoDrainProvider = Provider<StreamSubscription<dynamic>?>((ref) {
  try {
    final sub = Connectivity().onConnectivityChanged.listen(
      (results) {
        final online = results.any((r) => r != ConnectivityResult.none);
        if (online) ref.read(outboxDrainerProvider).drain().ignore();
      },
      onError: (_) {
        // A stream error must not propagate into the zone and kill the app.
      },
      cancelOnError: false,
    );
    ref.onDispose(sub.cancel);
    return sub;
  } catch (_) {
    return null;
  }
});

/// How many writes are waiting. Watched by the home-screen badge, so a rep can
/// always see that something is still to go.
final pendingCountProvider = FutureProvider<int>((ref) async {
  final store = await ref.watch(outboxStoreProvider.future);
  return store.pendingCount(ref.watch(authProvider).user?.userId);
});

/// Entries that gave up and need a person.
final failedOutboxProvider = FutureProvider<List<OutboxItem>>((ref) async {
  final store = await ref.watch(outboxStoreProvider.future);
  return store.failed(ref.watch(authProvider).user?.userId);
});

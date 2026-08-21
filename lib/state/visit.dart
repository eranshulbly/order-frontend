import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/session_cache.dart';
import '../models/models.dart';
import 'auth.dart';
import 'json_cache.dart';
import 'outbox.dart';
import 'outbox_drainer.dart';

/// REST calls for the dealer check-in / check-out flow.
class VisitsRepo {
  VisitsRepo(this._dio);
  final Dio _dio;

  /// The caller's current active visit, or null if not checked in.
  Future<DealerVisit?> active() => guard(() async {
        final res = await _dio.get<Map<String, dynamic>>('/visits/active');
        final a = res.data?['active'];
        return a == null ? null : DealerVisit.fromJson(a as Map<String, dynamic>);
      });

  Future<DealerVisit> checkIn({
    required int dealerId,
    required double latitude,
    required double longitude,
    double? accuracyM,
    String? idempotencyKey,
  }) =>
      guard(() async {
        final res = await _dio.post<Map<String, dynamic>>(
          '/visits/check-in',
          options: idempotencyKey == null
              ? null
              : Options(headers: {'Idempotency-Key': idempotencyKey}),
          data: {
            'dealer_id': dealerId,
            'latitude': latitude,
            'longitude': longitude,
            'location_accuracy_m': ?accuracyM,
          },
        );
        return DealerVisit.fromJson(res.data!);
      });

  Future<DealerVisit> checkOut({
    required double latitude,
    required double longitude,
    double? accuracyM,
  }) =>
      guard(() async {
        final res = await _dio.post<Map<String, dynamic>>('/visits/check-out', data: {
          'latitude': latitude,
          'longitude': longitude,
          'location_accuracy_m': ?accuracyM,
        });
        return DealerVisit.fromJson(res.data!);
      });

  /// Replaces the note on one visit. A visit holds a single note, so this is an
  /// edit — writing again doesn't add a second entry to the dealer's history.
  /// An empty string clears it. Only the rep who made the visit may write it.
  Future<DealerVisit> saveNotes(int visitId, String notes) => guard(() async {
        final res = await _dio.put<Map<String, dynamic>>(
          '/visits/$visitId/notes',
          data: {'notes': notes},
        );
        return DealerVisit.fromJson(res.data!);
      });

  /// Every note written about a dealer, newest visit first — including other
  /// reps', since what one learned at a shop is worth having on the next visit.
  Future<List<VisitNote>> dealerNotes(int dealerId) async =>
      (await dealerNotesJson(dealerId) as List)
          .map((e) => VisitNote.fromJson(e as Map<String, dynamic>))
          .toList();

  /// Raw JSON, so [cachedRead] stores what the server sent and parses it the same
  /// way whether it came from the network or from disk.
  Future<Object> dealerNotesJson(int dealerId) => guard(() async {
        final res =
            await _dio.get<List<dynamic>>('/visits/dealer/$dealerId/notes');
        return res.data ?? const <dynamic>[];
      });
}

final visitsRepoProvider = Provider((ref) => VisitsRepo(ref.watch(apiClientProvider)));

/// The dealer's note history, for the Notes tab. Invalidated after a save so the
/// list picks up what was just written.
///
/// Cached: what a previous rep learned at this shop is exactly the thing you want
/// on arriving, and arriving is when the signal is worst.
final dealerNotesProvider =
    FutureProvider.family<List<VisitNote>, int>((ref, dealerId) async {
  final cache = await ref.watch(jsonCacheProvider.future);
  return cachedRead(
    cache: cache,
    key: 'visits.notes.$dealerId',
    fetch: () => ref.read(visitsRepoProvider).dealerNotesJson(dealerId),
    parse: (j) => (j as List)
        .map((e) => VisitNote.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
});

/// Session state for the current dealer visit. `initializing` is true while the
/// active visit is being restored on login, so the router can hold on a splash
/// rather than flashing the check-in screen.
class VisitState {
  final bool initializing;
  final DealerVisit? active;

  /// True when [active] came from the on-disk cache because `/visits/active`
  /// could not be reached. The rep carries on with the visit they were already
  /// on; the session screen can note that it is working from cache.
  final bool fromCache;

  /// Set when the visit could not be determined at all — no answer from the
  /// server and nothing cached. Distinct from "checked out", which is a fact.
  /// Conflating the two is what previously stranded reps: a failed fetch read as
  /// "not checked in", the router forced the check-in screen, and the check-in
  /// call failed for the same reason, with no way forward.
  final String? restoreError;

  const VisitState({
    this.initializing = false,
    this.active,
    this.fromCache = false,
    this.restoreError,
  });

  bool get isCheckedIn => active != null && active!.isActive;

  /// Whether the app knows where this rep stands. False only when the fetch
  /// failed and there was nothing cached to fall back on.
  bool get isKnown => restoreError == null;

  VisitState copyWith({bool? initializing, DealerVisit? active, bool clearActive = false}) =>
      VisitState(
        initializing: initializing ?? this.initializing,
        active: clearActive ? null : (active ?? this.active),
        fromCache: clearActive ? false : fromCache,
      );
}

/// Holds the salesperson's active dealer visit. Fetches it when a salesperson
/// signs in; check-in / check-out mutate it and, through the router's refresh,
/// move the app between the check-in home and the dealer session.
final visitProvider = NotifierProvider<VisitNotifier, VisitState>(VisitNotifier.new);

class VisitNotifier extends Notifier<VisitState> {
  VisitsRepo get _repo => ref.read(visitsRepoProvider);

  /// The restore in progress, so callers can await it rather than poll [state].
  Future<void>? _restoreInFlight;

  /// Completes once the visit lookup has settled. The router expresses the same
  /// wait by holding on the splash while `initializing`.
  Future<void> get whenRestored => _restoreInFlight ?? Future<void>.value();

  @override
  VisitState build() {
    // Re-fetch whenever the signed-in user changes (login, logout, switch).
    ref.listen(authProvider.select((s) => s.user?.userId),
        (_, _) => _restoreInFlight = _restore());
    _restoreInFlight = _restore();
    return const VisitState(initializing: true);
  }

  Future<void> _restore() async {
    final user = ref.read(authProvider).user;
    // Only salespeople have visits; everyone else is never "checked in".
    if (user == null || !user.isSalesperson) {
      state = const VisitState();
      return;
    }
    state = const VisitState(initializing: true);
    // Resolved before the first await: a logout can dispose this notifier while
    // the fetch is in flight, and reading Ref afterwards throws.
    final cache = ref.read(sessionCacheProvider);
    final userId = user.userId;

    try {
      final active = await _repo.active();
      if (!ref.mounted) return;
      state = VisitState(active: active);
      // The server is authoritative, so mirror whatever it said — including
      // "checked out", which must clear the cache rather than leave a visit the
      // rep has already left.
      await cache.writeVisit(userId, active);
    } on ApiException catch (e) {
      if (!ref.mounted) return;
      // A server that answered "you are not authorised" is a real answer; a
      // server that never answered is not. Only the latter may fall back.
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        state = const VisitState();
        await cache.writeVisit(userId, null);
        return;
      }
      state = await _fromCache(cache, userId, e.message);
    } catch (e) {
      if (!ref.mounted) return;
      state = await _fromCache(cache, userId, '$e');
    }
  }

  /// Fall back to the last visit written to disk. Without one the state is
  /// genuinely unknown, which the router and check-in screen surface rather than
  /// silently treating as "checked out".
  Future<VisitState> _fromCache(
      SessionCache cache, int userId, String error) async {
    final cached = await cache.readVisit(userId);
    return cached == null
        ? VisitState(restoreError: error)
        : VisitState(active: cached, fromCache: true);
  }

  /// Re-run the restore after a failure — the check-in screen's "Try again".
  Future<void> retryRestore() => _restoreInFlight = _restore();

  /// Start a visit.
  ///
  /// Tries the server first, because a real `visit_id` lets everything else
  /// behave normally. When that fails for want of a connection the visit starts
  /// **locally** and is queued: previously the rep was simply stuck on the
  /// check-in screen, unable to reach the order flow at all, which made a weak
  /// signal a total block rather than an inconvenience.
  ///
  /// A locally-started visit carries a negative id so nothing mistakes it for a
  /// server one; the queued check-in reconciles it on arrival.
  Future<void> checkIn({
    required int dealerId,
    required double latitude,
    required double longitude,
    double? accuracyM,
    String? dealerName,
  }) async {
    try {
      final v = await _repo.checkIn(
        dealerId: dealerId,
        latitude: latitude,
        longitude: longitude,
        accuracyM: accuracyM,
      );
      state = VisitState(active: v);
      await _cacheVisit(v);
      return;
    } on ApiException catch (e) {
      // A refusal is a real answer — the dealer is inactive, or out of scope, or
      // another visit is already open. Queueing that would only defer the same
      // rejection, so it surfaces now.
      if (e.statusCode != null) rethrow;
    }

    final store = await ref.read(outboxStoreProvider.future);
    await store.enqueue(
      kind: OutboxKind.visitCheckIn,
      userId: ref.read(authProvider).user?.userId,
      payload: {
        'dealer_id': dealerId,
        'dealer_name': dealerName,
        'latitude': latitude,
        'longitude': longitude,
        'location_accuracy_m': accuracyM,
      },
    );

    final local = DealerVisit(
      visitId: -DateTime.now().millisecondsSinceEpoch ~/ 1000,
      dealerId: dealerId,
      dealerName: dealerName,
      status: 'active',
      checkInAt: DateTime.now(),
    );
    state = VisitState(active: local, fromCache: true);
    await _cacheVisit(local);
  }

  /// End the visit.
  ///
  /// Drains the outbox first. This is the highest-value moment to do it in the
  /// whole app: every visit ends here, the rep is holding the phone with the app
  /// open, and they have usually just stepped outside — which is often where the
  /// signal comes back. Catching the morning's orders here means the background
  /// machinery never has to.
  ///
  /// Best-effort and non-blocking: still no signal simply means the queue keeps
  /// them, and check-out itself must not be held hostage to it.
  Future<void> checkOut({
    required double latitude,
    required double longitude,
    double? accuracyM,
  }) async {
    try {
      await ref.read(outboxDrainerProvider).drain();
    } catch (_) {
      // The queue survives; nothing here is worth failing a check-out over.
    }
    try {
      await _repo.checkOut(
          latitude: latitude, longitude: longitude, accuracyM: accuracyM);
      state = const VisitState();
      await _cacheVisit(null);
      return;
    } on ApiException catch (e) {
      // A refusal is a real answer — no visit open, or not this rep's — and
      // queueing it would only defer the same rejection. A *network* failure is
      // not an answer at all.
      if (e.statusCode != null) rethrow;
    }

    // Queued, exactly as check-in and notes are.
    //
    // This was the one visit action with no offline path: it called the repo
    // unguarded, so a weak signal surfaced as "Cannot reach the server" and the
    // rep stayed checked in. The router holds them on the dealer session screen
    // while a visit is active, so a failed check-out did not merely fail — it
    // trapped them at that dealer, unable to move to the next one, for as long
    // as the link stayed down. Which is precisely the situation the outbox
    // exists for, and precisely where a rep is standing when it happens.
    //
    // The server resolves the open visit from the token rather than an id in the
    // body, so a check-out queued behind its own check-in still applies to the
    // right visit once both land, in insertion order.
    final store = await ref.read(outboxStoreProvider.future);
    await store.enqueue(
      kind: OutboxKind.visitCheckOut,
      userId: ref.read(authProvider).user?.userId,
      payload: {
        'dealer_name': state.active?.dealerName,
        'latitude': latitude,
        'longitude': longitude,
        'location_accuracy_m': accuracyM,
      },
    );

    // Optimistic: the rep is out of the shop and must be able to walk to the
    // next one. The queue carries the truth to the server when the link returns.
    state = const VisitState();
    await _cacheVisit(null);
  }

  /// Mirror the visit to disk so the next cold start on a dead link resumes it.
  Future<void> _cacheVisit(DealerVisit? visit) async {
    final userId = ref.read(authProvider).user?.userId;
    if (userId == null) return;
    await ref.read(sessionCacheProvider).writeVisit(userId, visit);
  }

  /// Writes the note for the visit in progress and keeps the in-memory visit in
  /// step, so the Notes tab reflects the save without a round trip.
  Future<void> saveNotes(String notes) async {
    final active = state.active;
    if (active == null) throw StateError('no active visit to write a note on');
    // Optimistic, then queued on failure. What a rep learned at a shop is worth
    // more than the round trip that carries it — losing a note because the
    // connection dropped is a straight deletion of their work.
    try {
      final updated = await _repo.saveNotes(active.visitId, notes);
      state = VisitState(active: updated);
      await _cacheVisit(updated);
      return;
    } on ApiException catch (e) {
      if (e.statusCode != null) rethrow;
    }

    // A locally-started visit has no server id yet, so its note has to wait for
    // the check-in ahead of it in the queue to come back with one. Queue order is
    // insertion order, so that ordering holds without extra bookkeeping.
    final store = await ref.read(outboxStoreProvider.future);
    await store.enqueue(
      kind: OutboxKind.visitNotes,
      userId: ref.read(authProvider).user?.userId,
      payload: {'visit_id': active.visitId, 'notes': notes},
    );
    final updated = active.copyWith(notes: notes);
    state = VisitState(active: updated, fromCache: true);
    await _cacheVisit(updated);
  }
}

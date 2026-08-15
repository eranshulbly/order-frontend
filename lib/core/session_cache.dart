import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// Last-known session state, held on disk so a dead network cannot erase it.
///
/// Two things in this app gate *routing* rather than just content: who is signed
/// in, and whether they are checked in to a dealer. Both were previously fetched
/// on every boot with no fallback, so a failed request was indistinguishable from
/// a real "no user" / "no visit" — and the router acted on that difference. A rep
/// on a weak link got bounced to the check-in screen and could not leave it.
///
/// Everything here is scoped by user id. A cache entry written for one rep must
/// never be read back for another, so a shared handset can't leak one rep's visit
/// into the next rep's session.
///
/// Non-secret by construction: profile and visit metadata only. Credentials live
/// in [TokenStore] on encrypted storage.
class SessionCache {
  const SessionCache();

  static const _userKey = 'wms_cached_user';
  static const _visitKeyPrefix = 'wms_cached_visit_';

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  // -- signed-in user -------------------------------------------------------

  Future<void> writeUser(CurrentUser user) async {
    try {
      final p = await _prefs;
      await p.setString(_userKey, json.encode(user.toJson()));
    } catch (_) {
      // Cache is an optimisation; never fail a login over it.
    }
  }

  Future<CurrentUser?> readUser() async {
    try {
      final raw = (await _prefs).getString(_userKey);
      if (raw == null) return null;
      final decoded = json.decode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return CurrentUser.fromJson(decoded);
    } catch (_) {
      // A shape written by an older build that no longer parses. Treat as absent
      // rather than propagating — the network path still works.
      return null;
    }
  }

  // -- active dealer visit --------------------------------------------------

  /// Records the visit in progress, or clears it when [visit] is null.
  ///
  /// Clearing must be explicit: it is what check-out means, and it is the only
  /// thing that may be read as "this rep is no longer at a dealer". A failed
  /// fetch must never reach this method.
  Future<void> writeVisit(int userId, DealerVisit? visit) async {
    try {
      final p = await _prefs;
      final key = '$_visitKeyPrefix$userId';
      if (visit == null || !visit.isActive) {
        await p.remove(key);
      } else {
        await p.setString(key, json.encode(visit.toJson()));
      }
    } catch (_) {
      // Best-effort.
    }
  }

  /// The visit this rep was last known to be on, or null if they were checked out
  /// (or nothing has been cached yet).
  Future<DealerVisit?> readVisit(int userId) async {
    try {
      final raw = (await _prefs).getString('$_visitKeyPrefix$userId');
      if (raw == null) return null;
      final decoded = json.decode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final visit = DealerVisit.fromJson(decoded);
      // A cached visit that is no longer 'active' is stale bookkeeping, not a
      // session to resume.
      return visit.isActive ? visit : null;
    } catch (_) {
      return null;
    }
  }

  // -- lifecycle ------------------------------------------------------------

  /// Drops everything cached for [userId] on logout.
  ///
  /// The user blob is global rather than per-user, so it goes too: leaving it
  /// would let the next person to open the app see the previous rep's name and
  /// permissions before the network answered.
  Future<void> clear(int? userId) async {
    try {
      final p = await _prefs;
      await p.remove(_userKey);
      if (userId != null) await p.remove('$_visitKeyPrefix$userId');
    } catch (_) {
      // Best-effort.
    }
  }
}

/// Indirection point for tests, which override this with an in-memory cache.
final sessionCacheProvider = Provider<SessionCache>((ref) => const SessionCache());

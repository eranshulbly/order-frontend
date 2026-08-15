import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/models.dart';
import 'auth.dart';
import 'catalog_cache.dart';
import 'repositories.dart';

/// Read-through providers: emit what is on disk immediately, then refresh behind
/// the screen.
///
/// This is the change that answers the original complaint. Before it, opening the
/// order flow meant waiting on a ~480KB catalog download gated by a 30s timeout —
/// a request a field link cannot finish, so the product step showed a spinner and
/// then an error. Now the first frame renders from SQLite in milliseconds and the
/// network is something that improves the data, never something that gates it.
///
/// Freshness policy: refresh in the background on every build, but never block on
/// it. A rep's catalog can be a day stale without anyone noticing; a catalog that
/// will not open costs a visit.

/// How stale local data may get before a build waits for the network rather than
/// rendering from disk.
///
/// Only reached when the cache is *empty* — a populated cache is always served
/// immediately regardless of age. This governs the very first sync on a new
/// install, where there is genuinely nothing to show.
const _maxStale = Duration(days: 7);

/// The catalog working set, served from disk.
///
/// Was: fetch 5000 rows, block the screen on it, error if it times out.
class SkusNotifier extends AsyncNotifier<List<Sku>> {
  @override
  Future<List<Sku>> build() async {
    // A logged-out session has no company scope, so there is nothing correct to
    // serve — and the cache belongs to whoever was signed in last.
    if (!ref.watch(authProvider.select((s) => s.isAuthed))) return const [];

    final cache = await ref.watch(catalogCacheProvider.future);
    final local = await cache.readSkus();

    if (local.isNotEmpty) {
      // Fire and forget: the screen already has data, and this only replaces it
      // if the fetch succeeds.
      unawaited(_refresh(cache));
      return local;
    }
    // Nothing cached — a first run, or a fresh install. Here the network is the
    // only source, so this one time the caller does wait.
    return _fetch(cache);
  }

  /// Syncs against the stored ETag.
  ///
  /// A 304 means the server confirmed nothing has changed, which costs a couple
  /// of hundred bytes instead of ~480KB. The stored rows are returned untouched —
  /// rewriting identical data would churn the database for nothing.
  Future<List<Sku>> _fetch(CatalogCache cache) async {
    final result = await ref
        .read(catalogRepoProvider)
        .syncWorkingSet(etag: await cache.etag('skus'));

    if (result.skus == null) {
      // Unchanged. Record that we checked, so "last synced" is honest.
      await cache.setEtag('skus', result.etag);
      return cache.readSkus();
    }
    await cache.writeSkus(result.skus!);
    await cache.setEtag('skus', result.etag);
    return result.skus!;
  }

  /// Background refresh. Failures are swallowed on purpose: the rep is already
  /// looking at a usable catalog, and replacing it with a red error box because a
  /// silent background fetch failed would be a straight downgrade.
  Future<void> _refresh(CatalogCache cache) async {
    try {
      final remote = await _fetch(cache);
      if (ref.mounted) state = AsyncData(remote);
    } catch (_) {
      // Keep serving what we have.
    }
  }

  /// Pull-to-refresh: this one surfaces its failure, because the rep asked.
  Future<void> refreshNow() async {
    final cache = await ref.read(catalogCacheProvider.future);
    state = await AsyncValue.guard(() => _fetch(cache));
  }
}

final skusProvider =
    AsyncNotifierProvider<SkusNotifier, List<Sku>>(SkusNotifier.new);

/// The dealer book, served from disk. Same policy as the catalog.
class DealersNotifier extends AsyncNotifier<List<Dealer>> {
  @override
  Future<List<Dealer>> build() async {
    if (!ref.watch(authProvider.select((s) => s.isAuthed))) return const [];

    final cache = await ref.watch(catalogCacheProvider.future);
    final local = await cache.readDealers();
    if (local.isNotEmpty) {
      unawaited(_refresh(cache));
      return local;
    }
    return _fetch(cache);
  }

  Future<List<Dealer>> _fetch(CatalogCache cache) async {
    final remote = await ref.read(dealersRepoProvider).list();
    await cache.writeDealers(remote);
    return remote;
  }

  Future<void> _refresh(CatalogCache cache) async {
    try {
      final remote = await _fetch(cache);
      if (ref.mounted) state = AsyncData(remote);
    } catch (_) {
      // Keep serving what we have.
    }
  }

  Future<void> refreshNow() async {
    final cache = await ref.read(catalogCacheProvider.future);
    state = await AsyncValue.guard(() => _fetch(cache));
  }
}

final dealersProvider =
    AsyncNotifierProvider<DealersNotifier, List<Dealer>>(DealersNotifier.new);

/// Categories. Small, and only used to build the filter chips, so a stale copy is
/// harmless and an absent one merely hides the selector.
class CategoriesNotifier extends AsyncNotifier<List<Category>> {
  @override
  Future<List<Category>> build() async {
    if (!ref.watch(authProvider.select((s) => s.isAuthed))) return const [];

    final cache = await ref.watch(catalogCacheProvider.future);
    final local = await cache.readCategories();
    if (local.isNotEmpty) {
      unawaited(_refresh(cache));
      return local;
    }
    // Unlike the catalog, an empty category list is a usable state — the picker
    // simply does not appear. So never block on it.
    unawaited(_refresh(cache));
    return const [];
  }

  Future<void> _refresh(CatalogCache cache) async {
    try {
      final remote = await ref.read(catalogRepoProvider).listCategories();
      await cache.writeCategories(remote);
      if (ref.mounted) state = AsyncData(remote);
    } catch (_) {
      // Chips stay hidden; the catalog is still fully usable without them.
    }
  }
}

final categoriesProvider =
    AsyncNotifierProvider<CategoriesNotifier, List<Category>>(
        CategoriesNotifier.new);

/// Whether the data on screen predates [_maxStale], for a "last synced" note.
///
/// Deliberately advisory. Nothing is withheld on the strength of it — a rep with
/// a week-old catalog is far better served by ordering from it than by being told
/// it is old and shown nothing.
final catalogAgeProvider = FutureProvider<Duration?>((ref) async {
  final cache = await ref.watch(catalogCacheProvider.future);
  final at = await cache.syncedAt('skus');
  return at == null ? null : DateTime.now().difference(at);
});

/// True when the catalog is old enough to be worth mentioning in the UI.
final catalogIsStaleProvider = Provider<bool>((ref) {
  final age = ref.watch(catalogAgeProvider).value;
  return age != null && age > _maxStale;
});

/// Wipes the locally held catalog and dealer book.
///
/// Both are company-scoped, so they belong to whoever was signed in — leaving
/// them would show the next person to use this handset the previous rep's dealers
/// and let them raise an order against one. Called when a session ends and when
/// the signed-in user changes.
///
/// Best-effort: a database that will not open is not a reason to block a logout,
/// and the providers all gate on `isAuthed` regardless.
///
/// Takes the resolved future rather than a ref, because it is called from both a
/// `Ref` (AuthNotifier) and a `WidgetRef` (the root listener) and those are
/// unrelated types. Callers pass `ref.read(catalogCacheProvider.future)`.
Future<void> clearUserScopedCache(Future<CatalogCache> cache) async {
  try {
    await (await cache).clear();
  } catch (_) {
    // Nothing readable to clear.
  }
}

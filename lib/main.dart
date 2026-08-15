import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/diagnostics.dart';
import 'core/theme.dart';
import 'router.dart';
import 'state/auth.dart';
import 'state/catalog_cache.dart';
import 'state/outbox_drainer.dart';
import 'state/repositories.dart';

void main() {
  // A release build that throws during startup shows the OS's "keeps stopping"
  // dialog and nothing else — no message, no log a rep could read out, and no way
  // to tell a bad build from a broken phone. These two handlers turn that into
  // something on screen that can be reported.
  //
  // They deliberately do not swallow the error: the app still fails, it just
  // fails legibly. Anything that must survive a failure is guarded at its own
  // call site instead.
  // Ships uncaught errors to a listener on the LAN. Inert unless the build
  // carries --dart-define=DIAG_URL, so production is unaffected.
  Diagnostics.install();
  Diagnostics.checkpoint('main() entered');

  FlutterError.onError = FlutterError.presentError;

  // In release Flutter replaces a failed widget with a bare grey box, which is
  // indistinguishable from a crash. Show the reason instead — a rep can read it
  // down the phone, which is the difference between a diagnosable report and
  // "the app doesn't work".
  ErrorWidget.builder = (details) => Directionality(
        textDirection: TextDirection.ltr,
        child: Container(
          color: const Color(0xFFF5F3ED),
          alignment: Alignment.center,
          padding: const EdgeInsets.all(24),
          child: Text(
            'OrderHub hit a problem starting up.\n\n${details.exception}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: Color(0xFF2B2D28)),
          ),
        ),
      );

  runZonedGuarded(
    () => runApp(const ProviderScope(child: WmsApp())),
    (error, stack) {
      Diagnostics.report(error, stack, context: 'runZonedGuarded');
      debugPrint('Uncaught: $error\n$stack');
    },
  );
}

/// Cached server data that belongs to whoever is signed in. All of it is
/// company-scoped, so it must be dropped when the user changes — otherwise the
/// next sign-in reuses the previous user's rows.
void _invalidateSessionData(WidgetRef ref) {
  ref.invalidate(ordersProvider);
  ref.invalidate(ordersFilteredProvider);
  ref.invalidate(skusProvider);
  ref.invalidate(categoriesProvider);
  ref.invalidate(warehousesProvider);
  ref.invalidate(stockProvider);
  ref.invalidate(dealersProvider);
  ref.invalidate(companiesProvider);
}

/// Start the catalog and dealer sync as soon as someone signs in, rather than
/// when a screen first needs them.
///
/// Both are served from SQLite now, so this is no longer a race against the first
/// tap — the screens have data either way. What it buys is the *refresh*
/// happening while the rep is still somewhere with signal, instead of at the
/// moment they open the catalog inside a shop.
/// Sequential on purpose.
///
/// Firing these together splits a narrow uplink between them, and on a bad link
/// both can miss their deadline where one after the other would have finished at
/// least the first. Priority order matters too: the queue goes first because it
/// holds work a rep has already done, then dealers (needed to raise anything at
/// all), then the catalog, which is the largest and the one already served from
/// disk while this runs.
Future<void> _warmSessionData(WidgetRef ref) async {
  await ref.read(outboxDrainerProvider).drain();
  await ref.read(dealersProvider.future);
  await ref.read(skusProvider.future);
}

class WmsApp extends ConsumerWidget {
  const WmsApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);

    // Riverpod caches FutureProvider results for the life of the process, so a
    // logout/login inside one app run would otherwise keep serving the previous
    // user's catalog, dealers and orders.
    ref.listen(authProvider.select((s) => s.user?.userId), (prev, next) {
      if (prev == next) return;
      // A *different* rep signing in on the same handset. Their predecessor's
      // catalog and dealer book are company-scoped and must not survive the
      // switch, so drop the local copy before anything reads it. Logout clears
      // it too (AuthNotifier._endSession); this covers the case where one
      // session replaces another without one.
      if (prev != null) {
        clearUserScopedCache(ref.read(catalogCacheProvider.future)).ignore();
      }
      _invalidateSessionData(ref);
      if (next != null) _warmSessionData(ref).ignore();
    });

    // The connectivity listener that drains the outbox when the radio
    // reattaches. Started after the first frame, not during build: it opens a
    // platform channel, and nothing that touches a plugin belongs on the path
    // between launching and showing something. It is a convenience — the queue
    // also drains on launch, at check-out and on demand — so it must never be
    // able to stop the app starting.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        ref.read(outboxAutoDrainProvider);
      } catch (_) {
        // Queue still drains by every other trigger.
      }
    });

    return MaterialApp.router(
      title: 'OrderHub',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(),
      routerConfig: router,
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme.dart';
import 'router.dart';
import 'state/auth.dart';
import 'state/repositories.dart';

void main() {
  runApp(const ProviderScope(child: WmsApp()));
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

/// Start the catalog and dealer fetches as soon as someone signs in, instead of
/// when a screen first needs them. Both are small (the catalog working set is
/// ~480KB) and every order flow depends on them, so warming here removes the
/// first-tap race where a screen reads "not loaded yet" as "nothing exists".
void _warmSessionData(WidgetRef ref) {
  ref.read(skusProvider.future).ignore();
  ref.read(dealersProvider.future).ignore();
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
      if (prev != next) {
        _invalidateSessionData(ref);
        if (next != null) _warmSessionData(ref);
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

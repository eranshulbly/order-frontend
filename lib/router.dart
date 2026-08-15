import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'screens/app_shell.dart';
import 'screens/checkin_screen.dart';
import 'screens/dealer_session_screen.dart';
import 'screens/login_screen.dart';
import 'screens/orders_screen.dart';
import 'screens/sales_home_screen.dart';
import 'screens/splash_screen.dart';
import 'state/auth.dart';
import 'state/visit.dart';

/// Bridges Riverpod auth AND visit changes into a Listenable go_router can
/// refresh on, so check-in / check-out move the app between screens.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(Ref ref) {
    ref.listen(authProvider, (_, _) => notifyListeners());
    ref.listen(visitProvider, (_, _) => notifyListeners());
  }
}

/// The top-level destinations, in nav order. Orders is the whole app today;
/// the shell hides its navigation while there is only one entry here.
const tabs = [
  (path: '/orders', label: 'Orders', icon: 'receipt'),
];

/// Where an authenticated user lands, and where stale deep links redirect to.
const homePath = '/orders';

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthRefresh(ref);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (context, state) {
      final auth = ref.read(authProvider);
      final loc = state.matchedLocation;

      if (auth.initializing) return loc == '/splash' ? null : '/splash';

      // The session couldn't be verified because the server didn't answer. Hold
      // on the splash — it renders the reason plus retry / sign-out — rather
      // than bouncing to login, which would look like the session had expired.
      if (auth.restoreError != null) return loc == '/splash' ? null : '/splash';

      final atLogin = loc == '/login';
      if (!auth.isAuthed) return atLogin ? null : '/login';

      // Field-sales reps get the cut-down order-taking app and nothing else.
      // Their token has no order:read, so the full shell's screens would 403.
      final salesOnly = auth.user?.isSalesOnly ?? false;
      if (salesOnly) return loc == '/sales' ? null : '/sales';
      if (loc == '/sales') return homePath;

      // Salespeople work through the dealer check-in flow: not checked in →
      // the check-in home; checked in → the dealer session. Admin/managers skip
      // all this and go straight to the order book.
      if (auth.user?.isSalesperson ?? false) {
        final visit = ref.read(visitProvider);
        if (visit.initializing) return loc == '/splash' ? null : '/splash';
        // A visit restored from cache is as good as a fetched one — that is the
        // whole point of caching it, and it keeps a rep on a dead link working
        // through the visit they are already on.
        //
        // When the visit is genuinely unknown (no answer, nothing cached) the
        // check-in screen is still the right destination: it is the only place
        // that can resolve the state, and it renders the failure with a retry.
        // It must never be reached by mistaking a failed fetch for a check-out.
        if (!visit.isCheckedIn) return loc == '/checkin' ? null : '/checkin';
        return loc == '/session' ? null : '/session';
      }

      // Authed admin: bounce away from splash/login/salesperson screens.
      if (atLogin || loc == '/splash' || loc == '/checkin' || loc == '/session') {
        return homePath;
      }
      // Retired tabs (/overview, /stock, ...) — send old links home.
      if (!tabs.any((t) => t.path == loc)) return homePath;
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/sales', builder: (_, _) => const SalesHomeScreen()),
      GoRoute(path: '/checkin', builder: (_, _) => const CheckInScreen()),
      GoRoute(path: '/session', builder: (_, _) => const DealerSessionScreen()),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: '/orders', builder: (_, _) => const OrdersScreen())],
          ),
        ],
      ),
    ],
  );
});

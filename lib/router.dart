import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'screens/app_shell.dart';
import 'screens/dealers_screen.dart';
import 'screens/login_screen.dart';
import 'screens/orders_screen.dart';
import 'screens/overview_screen.dart';
import 'screens/products_screen.dart';
import 'screens/splash_screen.dart';
import 'screens/stock_screen.dart';
import 'screens/warehouses_screen.dart';
import 'state/auth.dart';

/// Bridges Riverpod auth changes into a Listenable go_router can refresh on.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(Ref ref) {
    ref.listen(authProvider, (_, __) => notifyListeners());
  }
}

/// The 6 top-level destinations, in nav order.
const tabs = [
  (path: '/overview', label: 'Overview', icon: 'dashboard'),
  (path: '/orders', label: 'Orders', icon: 'receipt'),
  (path: '/stock', label: 'Stock', icon: 'inventory'),
  (path: '/products', label: 'Products', icon: 'sell'),
  (path: '/dealers', label: 'Dealers', icon: 'handshake'),
  (path: '/warehouses', label: 'Warehouses', icon: 'warehouse'),
];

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

      final atLogin = loc == '/login';
      if (!auth.isAuthed) return atLogin ? null : '/login';

      // Authed: bounce away from splash/login into the app.
      if (atLogin || loc == '/splash') return '/overview';
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, __) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: '/overview', builder: (_, __) => const OverviewScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/orders', builder: (_, __) => const OrdersScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/stock', builder: (_, __) => const StockScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/products', builder: (_, __) => const ProductsScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/dealers', builder: (_, __) => const DealersScreen())],
          ),
          StatefulShellBranch(
            routes: [GoRoute(path: '/warehouses', builder: (_, __) => const WarehousesScreen())],
          ),
        ],
      ),
    ],
  );
});

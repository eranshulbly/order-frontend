import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme.dart';
import '../router.dart';
import '../state/auth.dart';
import '../widgets/common.dart';

IconData _iconFor(String key) => switch (key) {
      'dashboard' => Icons.dashboard_outlined,
      'receipt' => Icons.receipt_long_outlined,
      'inventory' => Icons.inventory_2_outlined,
      'sell' => Icons.sell_outlined,
      'handshake' => Icons.handshake_outlined,
      'warehouse' => Icons.warehouse_outlined,
      _ => Icons.circle_outlined,
    };

/// The authenticated app frame: a top bar plus adaptive navigation — a
/// NavigationRail on wide screens (web/tablet) and a bottom NavigationBar on
/// narrow ones (phones). The body is the go_router StatefulNavigationShell.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.navigationShell});
  final StatefulNavigationShell navigationShell;

  void _go(int index) =>
      navigationShell.goBranch(index, initialLocation: index == navigationShell.currentIndex);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = isWide(context);
    final user = ref.watch(authProvider).user;

    final appBar = AppBar(
      titleSpacing: 16,
      title: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration:
                BoxDecoration(color: AppTheme.primary, borderRadius: BorderRadius.circular(8)),
            alignment: Alignment.center,
            child: const Text('O',
                style: TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
          ),
          const SizedBox(width: 10),
          const Text('OrderHub',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        ],
      ),
      actions: [
        if (user != null)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Center(
              child: Text(user.username, style: const TextStyle(color: Color(0xFF76796F))),
            ),
          ),
        IconButton(
          tooltip: 'Log out',
          icon: const Icon(Icons.logout),
          onPressed: () => ref.read(authProvider.notifier).logout(),
        ),
        const SizedBox(width: 4),
      ],
    );

    // Single destination: no rail, no drawer — the tab bar would be noise.
    if (tabs.length < 2) {
      return Scaffold(appBar: appBar, body: navigationShell);
    }

    if (wide) {
      return Scaffold(
        appBar: appBar,
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: navigationShell.currentIndex,
              onDestinationSelected: _go,
              labelType: NavigationRailLabelType.all,
              groupAlignment: -0.9,
              destinations: [
                for (final t in tabs)
                  NavigationRailDestination(
                    icon: Icon(_iconFor(t.icon)),
                    label: Text(t.label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: navigationShell),
          ],
        ),
      );
    }

    // Narrow (phones): a collapsible hamburger drawer instead of a bottom bar,
    // so the whole screen height is available to the content.
    return Scaffold(
      appBar: appBar,
      drawer: NavigationDrawer(
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: (i) {
          Navigator.of(context).pop(); // close the drawer
          _go(i);
        },
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(28, 20, 16, 10),
            child: Text(
              'MENU',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: Color(0xFF76796F),
              ),
            ),
          ),
          for (final t in tabs)
            NavigationDrawerDestination(
              icon: Icon(_iconFor(t.icon)),
              label: Text(t.label),
            ),
        ],
      ),
      body: navigationShell,
    );
  }
}

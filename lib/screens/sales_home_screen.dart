import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../state/auth.dart';
import '../state/repositories.dart';
import '../widgets/outbox_banner.dart';
import 'pick_products_flow.dart';

/// The whole app for a field-sales rep: capture a dealer order, nothing else.
/// Sales users have no order:read / inventory-write permissions server-side, so
/// this screen deliberately shows no order book, stock or admin surface.
class SalesHomeScreen extends ConsumerWidget {
  const SalesHomeScreen({super.key});

  Future<void> _newOrder(BuildContext context, WidgetRef ref) async {
    final submitted = await Navigator.of(context).push<bool>(
      // Routed, not hardcoded: this entry point bypassed the flow choice
      // entirely, so a pack-and-price rep arriving here got the standard flow
      // no matter what their company is set to.
      MaterialPageRoute(builder: (_) => const PickProductsFlow()),
    );
    if (submitted == true && context.mounted) {
      // Refresh reference data so the next order sees current stock.
      ref.invalidate(stockProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider).user;

    return Scaffold(
      backgroundColor: AppTheme.canvas,
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                  color: AppTheme.primary, borderRadius: BorderRadius.circular(8)),
              alignment: Alignment.center,
              child: const Text('E',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
            ),
            const SizedBox(width: 10),
            const Text('OrderHub — Take Order',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout),
            onPressed: () => ref.read(authProvider.notifier).logout(),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Anything still to send, and anything that gave up. Renders
                // nothing when the queue is empty, which is the normal case.
                const OutboxBanner(),
                Container(
                  width: 78,
                  height: 78,
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.10),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.receipt_long_outlined,
                      color: AppTheme.primary, size: 38),
                ),
                const SizedBox(height: 20),
                Text(
                  'Hello${user?.username != null ? ', ${user!.username}' : ''}',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Capture a dealer order. Pick the dealer, add products, and '
                  'submit — the office confirms quantities after review.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, color: Color(0xFF4A4D48)),
                ),
                const SizedBox(height: 26),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => _newOrder(context, ref),
                    icon: const Icon(Icons.add),
                    label: const Text('New order'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      textStyle: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

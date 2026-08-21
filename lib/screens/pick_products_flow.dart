import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../models/models.dart';
import '../state/repositories.dart';
import 'cadila_order_flow.dart';
import 'create_order_flow.dart';

/// Chooses which "pick products" flow to open, and WAITS for the answer.
///
/// This exists because deciding at tap time was wrong. The caller used to do a one-shot
/// `ref.read(actingCompanyProvider)`, but the salesperson path — check in, open a dealer,
/// raise an order — never subscribes to `companiesProvider` anywhere. So at the moment of
/// the tap the companies call had not been made, `.value` was null, and a Cadila rep was
/// silently handed the standard flow: no packs, no pricing, quantities captured in the
/// wrong unit. It looked like the flag was ignored; the flag had simply not arrived yet.
///
/// A read cannot wait, so the decision moved into a widget that can. Watching also means
/// the choice self-corrects if the grant changes mid-session.
///
/// Deliberately the ONLY thing this file does. The two flows stay separate screens with
/// separate code; this routes between them and holds no order state of its own.
class PickProductsFlow extends ConsumerWidget {
  const PickProductsFlow({super.key, this.presetDealer});

  final Dealer? presetDealer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(companiesProvider).when(
          loading: () => const _Waiting(),
          // Not a silent fallback. Which flow opens decides what a line MEANS — 2 in the
          // pack flow is two cases, 2 in the standard flow is two strips — so guessing
          // wrong writes a wrong order rather than showing a wrong screen. Better to ask
          // for a retry than to capture something nobody can tell apart afterwards.
          error: (e, _) => _CannotDecide(
            onRetry: () => ref.invalidate(companiesProvider),
          ),
          data: (companies) {
            // Same rule as the backend's `_caller_company`: one grant is the answer,
            // several (or company:all) has no single answer and keeps the default.
            final acting = companies.length == 1 ? companies.first : null;
            return acting?.pricesInApp == true
                ? CadilaOrderFlow(presetDealer: presetDealer)
                : CreateOrderFlow(presetDealer: presetDealer);
          },
        );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppTheme.canvas,
        appBar: AppBar(title: const Text('Add products')),
        body: const Center(child: CircularProgressIndicator()),
      );
}

class _CannotDecide extends StatelessWidget {
  const _CannotDecide({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppTheme.canvas,
        appBar: AppBar(title: const Text('Add products')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.wifi_off_outlined,
                    size: 34, color: AppTheme.amber),
                const SizedBox(height: 14),
                const Text(
                  "Couldn't load your company settings, so the order screen can't "
                  'open yet. Connect once and it will work offline afterwards.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, height: 1.4, color: AppTheme.muted),
                ),
                const SizedBox(height: 18),
                FilledButton(onPressed: onRetry, child: const Text('Try again')),
              ],
            ),
          ),
        ),
      );
}

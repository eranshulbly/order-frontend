import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/location.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/repositories.dart';
import '../state/visit.dart';
import '../widgets/analytics.dart';
import '../widgets/common.dart';
import 'orders_screen.dart';

/// What a salesperson sees while checked in at a dealer: the dealer they're
/// visiting, a check-out control, this dealer's orders, and a New order button
/// preset to this dealer. Checking out returns them to the check-in home.
class DealerSessionScreen extends ConsumerStatefulWidget {
  const DealerSessionScreen({super.key});

  @override
  ConsumerState<DealerSessionScreen> createState() => _DealerSessionScreenState();
}

class _DealerSessionScreenState extends ConsumerState<DealerSessionScreen> {
  bool _checkingOut = false;

  Dealer? _dealerFor(int dealerId) {
    for (final d in ref.read(dealersProvider).value ?? const <Dealer>[]) {
      if (d.dealerId == dealerId) return d;
    }
    return null;
  }

  Future<void> _showLocationBlocked(LocationException e) async {
    final canOpenSettings = e.reason == LocationFailure.deniedForever ||
        e.reason == LocationFailure.serviceDisabled;
    final retry = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Location required'),
        content: Text(e.message),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          if (canOpenSettings)
            TextButton(
              onPressed: () {
                locationService.openSettingsFor(e.reason);
                Navigator.of(ctx).pop(false);
              },
              child: const Text('Open settings'),
            ),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Try again')),
        ],
      ),
    );
    if (retry == true && mounted) await _checkOut();
  }

  Future<void> _checkOut() async {
    setState(() => _checkingOut = true);
    final Fix fix;
    try {
      fix = await locationService.current();
    } on LocationException catch (e) {
      if (mounted) {
        setState(() => _checkingOut = false);
        await _showLocationBlocked(e);
      }
      return;
    }
    try {
      await ref.read(visitProvider.notifier).checkOut(
            latitude: fix.latitude, longitude: fix.longitude, accuracyM: fix.accuracyM);
      // Router redirect returns to the check-in home on the state change.
    } catch (e) {
      if (mounted) {
        setState(() => _checkingOut = false);
        showSnack(context, '$e', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final visit = ref.watch(visitProvider).active;
    // Router keeps this screen only while checked in; guard against the brief
    // frame where the visit has cleared but the route hasn't switched yet.
    if (visit == null) return const Scaffold(body: SizedBox.shrink());

    final ordersAsync = ref.watch(dealerOrdersProvider(visit.dealerId));

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('Dealer visit',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final d = _dealerFor(visit.dealerId);
          if (d == null) return;
          openNewOrder(context, ref, presetDealer: d);
          // Refresh today's list when they come back from raising an order.
          ref.invalidate(dealerOrdersProvider(visit.dealerId));
        },
        icon: const Icon(Icons.add),
        label: const Text('New order'),
      ),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(dealerOrdersProvider(visit.dealerId)),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            _CheckedInCard(
              visit: visit,
              busy: _checkingOut,
              onCheckOut: _checkOut,
            ),
            const SizedBox(height: 16),
            // This dealer's month target achievement + part suggestions.
            ref.watch(dealerAnalyticsProvider(visit.dealerId)).when(
                  loading: () => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (_, _) => const SizedBox.shrink(),
                  data: (a) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AchievementCard(title: 'This dealer this month', summary: a.summary),
                      if (a.grow.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        const SectionLabel('GROW — SELL MORE OF WHAT THEY BUY'),
                        const SizedBox(height: 8),
                        for (final g in groupSuggestions(a.grow))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: SuggestionGroupCard(group: g, grow: true),
                          ),
                      ],
                      if (a.newOpportunity.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        const SectionLabel('NEW OPPORTUNITIES — PEERS BUY, THEY DON’T'),
                        const SizedBox(height: 8),
                        for (final g in groupSuggestions(a.newOpportunity))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: SuggestionGroupCard(group: g, grow: false),
                          ),
                      ],
                    ],
                  ),
                ),
            const SizedBox(height: 16),
            const SectionLabel("TODAY'S ORDERS AT THIS DEALER"),
            const SizedBox(height: 8),
            AsyncValueView<List<OrderListItem>>(
              value: ordersAsync,
              onRetry: () => ref.invalidate(dealerOrdersProvider(visit.dealerId)),
              builder: (orders) {
                if (orders.isEmpty) {
                  return const Card(
                      child: EmptyState('No orders raised here today yet.'));
                }
                return Column(
                  children: [
                    for (final o in orders)
                      OrderCard(
                        order: o,
                        dealer: visit.dealerName ?? 'Dealer #${o.dealerId}',
                        warehouse: null,
                        onTap: () => openOrderDetail(context, ref, o.orderId),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 80), // clear the FAB
          ],
        ),
      ),
    );
  }
}

/// The "you are checked in" header with the dealer, since-time, and check-out.
class _CheckedInCard extends StatelessWidget {
  const _CheckedInCard(
      {required this.visit, required this.busy, required this.onCheckOut});
  final DealerVisit visit;
  final bool busy;
  final VoidCallback onCheckOut;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle, color: AppTheme.green, size: 20),
                const SizedBox(width: 8),
                const Text('CHECKED IN',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                        color: AppTheme.green)),
                const Spacer(),
                if (visit.checkInAt != null)
                  Text('since ${Fmt.time(visit.checkInAt)}',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
              ],
            ),
            const SizedBox(height: 8),
            Text(visit.dealerName ?? 'Dealer #${visit.dealerId}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: busy ? null : onCheckOut,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
                foregroundColor: AppTheme.red,
                side: const BorderSide(color: AppTheme.red),
              ),
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.red))
                  : const Icon(Icons.logout),
              label: Text(busy ? 'Checking out…' : 'Check out'),
            ),
          ],
        ),
      ),
    );
  }
}

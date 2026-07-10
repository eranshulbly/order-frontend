import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

class OverviewScreen extends ConsumerWidget {
  const OverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ordersAsync = ref.watch(ordersProvider);
    final stock = ref.watch(stockProvider).value ?? const [];
    final skus = ref.watch(skusProvider).value ?? const [];
    final dealers = ref.watch(dealersProvider).value ?? const [];
    final dealerMap = ref.watch(dealerMapProvider);
    final whMap = ref.watch(warehouseMapProvider);

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(ordersProvider);
        ref.invalidate(stockProvider);
        ref.invalidate(skusProvider);
        ref.invalidate(dealersProvider);
      },
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const PageHeader(title: 'Overview', subtitle: 'Business at a glance'),
                  AsyncValueView<List<OrderListItem>>(
                    value: ordersAsync,
                    onRetry: () => ref.invalidate(ordersProvider),
                    builder: (orders) {
                      final pending =
                          orders.where((o) => o.status == 'submitted').length;
                      final totalUnits =
                          stock.fold<int>(0, (s, r) => s + r.quantity);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 14,
                            runSpacing: 14,
                            children: [
                              _kpi('Open Orders', '${orders.length}',
                                  accent: AppTheme.primary),
                              _kpi('Pending Approval', '$pending',
                                  accent: AppTheme.amber),
                              _kpi('Products', '${skus.length}'),
                              _kpi('Stock Units', Fmt.number(totalUnits)),
                              _kpi('Dealers', '${dealers.length}'),
                            ],
                          ),
                          const SizedBox(height: 24),
                          Card(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Text('Recent orders',
                                      style: TextStyle(fontWeight: FontWeight.w600)),
                                ),
                                const Divider(height: 1),
                                if (orders.isEmpty)
                                  const EmptyState('No orders yet.')
                                else
                                  ...orders.take(8).map((o) => ListTile(
                                        title: Text(o.orderNumber,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w600)),
                                        subtitle: Text(
                                          '${dealerMap[o.dealerId]?.name ?? 'Dealer #${o.dealerId}'}'
                                          ' · ${o.warehouseId == null ? 'No warehouse' : (whMap[o.warehouseId]?.name ?? 'WH #${o.warehouseId}')}',
                                        ),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            StatusBadge(o.status),
                                            const SizedBox(width: 8),
                                            Text(Fmt.date(o.createdAt),
                                                style: const TextStyle(
                                                    color: Color(0xFF6B7280),
                                                    fontSize: 12)),
                                          ],
                                        ),
                                        onTap: () => context.go('/orders'),
                                      )),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kpi(String label, String value, {Color? accent}) => SizedBox(
        width: 180,
        child: KpiCard(label: label, value: value, accent: accent),
      );
}

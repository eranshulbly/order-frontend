import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/auth.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

class _Metric {
  const _Metric(this.label, this.value, this.icon, this.color);
  final String label;
  final String value;
  final IconData icon;
  final Color color;
}

class OverviewScreen extends ConsumerWidget {
  const OverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ordersAsync = ref.watch(ordersProvider);
    final stock = ref.watch(stockProvider).value ?? const [];
    final skus = ref.watch(skusProvider).value ?? const [];
    final dealers = ref.watch(dealersProvider).value ?? const [];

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
                  const _CompanyScopeBanner(),
                  AsyncValueView<List<OrderListItem>>(
                    value: ordersAsync,
                    onRetry: () => ref.invalidate(ordersProvider),
                    builder: (orders) {
                      final pending =
                          orders.where((o) => o.status == 'submitted').length;
                      final totalUnits = stock.fold<int>(0, (s, r) => s + r.quantity);
                      final metrics = [
                        _Metric('Open orders', '${orders.length}',
                            Icons.receipt_long_outlined, AppTheme.primary),
                        _Metric('Pending', '$pending',
                            Icons.pending_actions_outlined, AppTheme.amber),
                        _Metric('Products', '${skus.length}', Icons.sell_outlined,
                            const Color(0xFF0EA5E9)),
                        _Metric('Stock', Fmt.number(totalUnits),
                            Icons.inventory_2_outlined, AppTheme.green),
                        _Metric('Dealers', '${dealers.length}',
                            Icons.handshake_outlined, const Color(0xFF7C3AED)),
                      ];
                      return _MetricsGrid(metrics);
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
}

/// Names the companies this session is scoped to. Users with `company:all` see
/// everything, so the banner says so rather than listing every row.
class _CompanyScopeBanner extends ConsumerWidget {
  const _CompanyScopeBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider).user;
    final companies = ref.watch(companiesProvider).value;
    if (user == null || companies == null) return const SizedBox.shrink();

    final label = user.hasAllCompanies
        ? 'All companies'
        : (companies.isEmpty
            ? 'No company assigned — ask an admin for access'
            : companies.map((c) => c.name).join(' · '));
    final muted = !user.hasAllCompanies && companies.isEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.business_outlined,
                  size: 18, color: muted ? AppTheme.amber : AppTheme.primary),
              const SizedBox(width: 10),
              const Text(
                'SHOWING',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
                  color: Color(0xFF6B7280),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: muted ? AppTheme.amber : const Color(0xFF111827),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Responsive metric grid — 2 columns on phones, more on wider screens, each
/// tile filling its share of the width.
class _MetricsGrid extends StatelessWidget {
  const _MetricsGrid(this.metrics);
  final List<_Metric> metrics;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final cols = w < 480 ? 2 : (w < 760 ? 3 : 5);
        const gap = 12.0;
        final itemW = (w - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final m in metrics) SizedBox(width: itemW, child: _MetricCard(m)),
          ],
        );
      },
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard(this.m);
  final _Metric m;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: m.color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(m.icon, color: m.color, size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    m.value,
                    style: TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w700, color: m.color),
                  ),
                  Text(
                    m.label.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.3,
                      color: Color(0xFF6B7280),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

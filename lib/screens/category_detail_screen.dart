import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../widgets/analytics.dart';
import '../widgets/common.dart';
import '../widgets/paper.dart';
import 'orders_screen.dart';

/// One row of the dealer visit's category list, and the subject of this screen:
/// a category's REAL month sales, the money target for it, and — for the two
/// categories the API computes suggestions for — that category's real unit
/// targets and opportunities.
///
/// Only Parts and Pro Parts carry [stats] — the target sheet and the peer-spend
/// opportunities. Every other category is sales against its own money target,
/// with no unit-level detail behind it.
class CategoryLine {
  const CategoryLine({
    required this.category,
    required this.sales,
    required this.target,
    this.categoryId,
    this.stats,
  });

  final String category;
  final int? categoryId;
  final double sales;

  /// This category's own money target for the month. 0 when the dealer carries
  /// none, which reads as "no target set" rather than 0% achieved.
  final double target;
  final CategoryStats? stats;

  double? get pct => target > 0 ? sales / target * 100 : null;

  /// The category's whole target sheet from the API — part groups for the PG
  /// scheme, whole schemes otherwise, hit or not. Empty for every non-parts
  /// category, which carries no targets at all.
  List<PartSuggestion> get openTargets => stats?.grow ?? const [];

  /// The top products comparable dealers spend on that this dealer doesn't buy,
  /// ranked and capped by the API. Products, not targeted units.
  List<PartSuggestion> get peerOpportunities => stats?.newOpportunity ?? const [];
}

/// A category drilled into from the dealer visit: how it stands against target
/// this month, the parts behind that target, and where the growth is.
class CategoryDetailScreen extends ConsumerWidget {
  const CategoryDetailScreen({
    super.key,
    required this.line,
    required this.dealer,
    required this.dealerName,
    this.month,
  });

  final CategoryLine line;

  /// Null when the dealer list hasn't loaded — the add-to-order action is then
  /// disabled rather than opening a flow with no dealer.
  final Dealer? dealer;
  final String dealerName;
  final String? month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(titleSpacing: 16, title: const Text('CATEGORY')),
      bottomNavigationBar: ActionBar(
        children: [
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            child: const Text('Back to overview'),
          ),
          FilledButton(
            onPressed: dealer == null
                ? null
                : () => openNewOrder(context, ref, presetDealer: dealer),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            child: Text('Add ${line.category.toLowerCase()} to order'),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(line.category,
                    style: const TextStyle(
                        fontSize: 19, fontWeight: FontWeight.w600, height: 1.22)),
                const SizedBox(height: 3),
                Text(
                  month == null ? dealerName : '$dealerName · $month',
                  style: const TextStyle(fontSize: 12.5, color: AppTheme.muted),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
              children: [
                _summary(),
                const SizedBox(height: 22),
                ..._targets(),
                const SizedBox(height: 22),
                ..._opportunities(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Sales against this category's own money target for the month.
  Widget _summary() {
    final pct = line.pct;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(
                    month == null
                        ? line.category.toUpperCase()
                        : '$month · ${line.category}'.toUpperCase(),
                    style: AppTheme.eyebrow(),
                  ),
                ),
                Text(
                  pct == null ? '—' : '${_trim(pct)}%',
                  style: AppTheme.mono(
                      size: 26, weight: FontWeight.w600, color: AppTheme.pctColor(pct)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TrackBar(pct: pct),
            const SizedBox(height: 11),
            Row(
              children: [
                Expanded(child: _figure('Sales', Fmt.rupees(line.sales))),
                Expanded(
                  child: _figure(
                    'Target',
                    line.target > 0 ? Fmt.rupees(line.target) : 'No target set',
                    alignEnd: true,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _figure(String label, String value,
      {bool alignEnd = false, Widget? trailing}) {
    final align = alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    return Column(
      crossAxisAlignment: align,
      children: [
        Text(label, style: const TextStyle(fontSize: 11.5, color: AppTheme.muted)),
        const SizedBox(height: 3),
        Row(
          mainAxisAlignment:
              alignEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            if (trailing != null && alignEnd) ...[trailing, const SizedBox(width: 6)],
            Flexible(
              child: Text(value,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.mono(size: 17, color: AppTheme.ink)),
            ),
            if (trailing != null && !alignEnd) ...[const SizedBox(width: 6), trailing],
          ],
        ),
      ],
    );
  }

  /// The dealer's target sheet for this category, at the level each scheme is
  /// targeted: one row per scheme, and PG — targeted per part group — as a single
  /// row expanding to its part groups.
  ///
  /// Quantity targets only exist where this period's schemes cover the category,
  /// so a category can hold a money target and still have no unit rows.
  List<Widget> _targets() {
    final units = line.openTargets;
    if (units.isEmpty) {
      return [
        const SectionHead('Targets'),
        const Card(child: EmptyState('No targets')),
      ];
    }
    return [
      const SectionHead('Targets', caption: 'This month vs target'),
      SchemeUnitList(units: units),
    ];
  }

  /// The products comparable dealers spend most on that this dealer doesn't buy —
  /// the API's `new_opportunity` list, already ranked by peer spend over the
  /// 6-month window and capped at ten. Independent of the targets above: these
  /// qualify on what peers buy, not on any target.
  ///
  /// The API computes these for Parts and Pro Parts only; a category it doesn't
  /// cover says so rather than showing an invented list.
  List<Widget> _opportunities() {
    if (line.stats == null) {
      return [
        const SectionHead('Opportunities'),
        Card(
          child: EmptyState(
              'Peer comparison isn\'t computed for ${line.category.toLowerCase()} yet.'),
        ),
      ];
    }
    final products = line.peerOpportunities;
    if (products.isEmpty) {
      return [
        const SectionHead('Opportunities'),
        Card(
            child: EmptyState(
                'Nothing comparable dealers buy in ${line.category.toLowerCase()} '
                'is missing from this dealer.')),
      ];
    }
    return [
      SectionHead('Opportunities',
          caption: 'Top ${products.length} by peer spend, 6 months'),
      PeerProductList(products: products),
    ];
  }

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
}

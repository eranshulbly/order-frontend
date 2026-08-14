import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import 'paper.dart';

/// A month target-achievement card: the % big, a progress bar, and sales vs
/// target underneath. Used by the check-in home for the exec's own month.
/// [SalesSummary.pct] null / no target shows a muted "no target set".
///
/// On a company that sets no targets ([SalesSummary.hasTargets] false) the whole
/// achievement half is dropped and the card states the month's total on its own.
/// An em-dash percentage over an empty bar would read as "you have achieved
/// nothing" — or as figures that failed to load — where the truth is that there
/// is nothing to achieve against.
class AchievementCard extends StatelessWidget {
  const AchievementCard({super.key, required this.title, required this.summary});
  final String title;
  final SalesSummary summary;

  @override
  Widget build(BuildContext context) {
    if (!summary.hasTargets) return _salesOnly();

    final pct = summary.pct;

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
                    [title, if (summary.month != null) summary.month!]
                        .join(' · ')
                        .toUpperCase(),
                    style: AppTheme.eyebrow(),
                  ),
                ),
                Text(
                  pct == null ? '—' : '${_trim(pct)}%',
                  style: AppTheme.mono(
                      size: 26,
                      weight: FontWeight.w600,
                      color: AppTheme.pctColor(pct)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TrackBar(pct: pct),
            const SizedBox(height: 11),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _figure('Sales', Fmt.rupees(summary.sales)),
                _figure(
                    'Target',
                    summary.target > 0 ? Fmt.rupees(summary.target) : 'No target set',
                    alignEnd: true),
              ],
            ),
            if (summary.dataThrough != null) ...[
              const SizedBox(height: 13),
              const Divider(height: 1, color: AppTheme.ruleSoft),
              const SizedBox(height: 10),
              _DataThrough(summary.dataThrough!),
            ],
          ],
        ),
      ),
    );
  }

  /// The no-targets card: the month's figure, and nothing implying a denominator.
  /// Keeps the data-currency footnote, which matters more here than on the target
  /// card — this total moves only when invoices are uploaded.
  Widget _salesOnly() => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [title, if (summary.month != null) summary.month!]
                    .join(' · ')
                    .toUpperCase(),
                style: AppTheme.eyebrow(),
              ),
              const SizedBox(height: 8),
              Text(Fmt.rupees(summary.sales),
                  style: AppTheme.mono(
                      size: 26, weight: FontWeight.w600, color: AppTheme.ink)),
              if (summary.dataThrough != null) ...[
                const SizedBox(height: 13),
                const Divider(height: 1, color: AppTheme.ruleSoft),
                const SizedBox(height: 10),
                _DataThrough(summary.dataThrough!),
              ],
            ],
          ),
        ),
      );

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  Widget _figure(String label, String value, {bool alignEnd = false}) => Column(
        crossAxisAlignment:
            alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11.5, color: AppTheme.muted)),
          const SizedBox(height: 3),
          Text(value, style: AppTheme.mono(size: 17, color: AppTheme.ink)),
        ],
      );
}

/// The targeted units of one category, at the level each scheme is tracked.
///
/// Targets live per (part group, scheme), but the level a target is MEASURED at
/// depends on the scheme: `PG` is targeted per PART GROUP, every other scheme
/// (Basket 1, Basket 2, …) at SCHEME level. So a scheme is one row and one
/// figure, while PG — being many part-group targets — collapses into a single
/// row carrying the combined progress, expandable to the part groups beneath it.
/// PG is the only expandable row here, because it is the only unit that has
/// anything underneath.
///
/// Every unit the dealer carries a target for appears here, hit or not — the
/// list is the whole target sheet, not the open half of it.
class SchemeUnitList extends StatelessWidget {
  const SchemeUnitList({super.key, required this.units});

  /// One [PartSuggestion] per targeted unit, as the API returns them.
  final List<PartSuggestion> units;

  static bool _isPg(PartSuggestion u) => (u.scheme ?? '').toUpperCase() == 'PG';

  /// A scheme unit carries its scheme name; a PG child row is named by its part
  /// group. Falls back through the other labels the API might have filled.
  static String _label(PartSuggestion u) {
    final scheme = (u.scheme ?? '').trim();
    if (scheme.isNotEmpty && scheme.toUpperCase() != 'PG') return scheme;
    final group = (u.partGroup ?? '').trim();
    if (group.isNotEmpty) return group;
    return u.description ?? u.itemCode;
  }

  @override
  Widget build(BuildContext context) {
    final pg = [for (final u in units) if (_isPg(u)) u];
    // Widest gap first, matching the order the API sorts its lists by.
    final schemes = [for (final u in units) if (!_isPg(u)) u]
      ..sort((a, b) => b.groupGap.compareTo(a.groupGap));

    return PaperList(
      children: [
        if (pg.isNotEmpty) _PgUnitTile(units: pg),
        for (final u in schemes)
          PaperRow(child: _UnitLine(name: _label(u), unit: u)),
      ],
    );
  }
}

/// One unit's line: its name and its progress against target.
class _UnitLine extends StatelessWidget {
  const _UnitLine({required this.name, required this.unit, this.indent = false});
  final String name;
  final PartSuggestion unit;
  final bool indent;

  @override
  Widget build(BuildContext context) {
    final pct = unit.groupPct;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        if (indent) const SizedBox(width: 14),
        Expanded(
          child: Text(name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: indent ? 13 : 13.5,
                  color: indent ? AppTheme.ink2 : AppTheme.ink)),
        ),
        const SizedBox(width: 10),
        // Sold against target, no percentage: the two numbers are the answer, and
        // a third figure derived from them only adds noise to a list. The
        // achievement colour rides on them, so a unit that is far behind — or
        // already done — reads at a glance.
        Text('${Fmt.number(unit.groupSold)} / ${Fmt.number(unit.groupTarget)}',
            style: AppTheme.mono(size: 13.5, color: AppTheme.pctColor(pct))),
      ],
    );
  }
}

/// The PG scheme as one row: combined progress across its part groups, expanding
/// to each part group's own target. Every other scheme is a single target and
/// stays a plain row.
class _PgUnitTile extends StatefulWidget {
  const _PgUnitTile({required this.units});
  final List<PartSuggestion> units;

  @override
  State<_PgUnitTile> createState() => _PgUnitTileState();
}

class _PgUnitTileState extends State<_PgUnitTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final units = [...widget.units]
      ..sort((a, b) => b.groupGap.compareTo(a.groupGap));
    final sold = units.fold<double>(0, (a, u) => a + u.groupSold);
    final target = units.fold<double>(0, (a, u) => a + u.groupTarget);
    final pct = target > 0 ? sold / target * 100 : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PaperRow(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    const Text('PG',
                        style: TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w500)),
                    const SizedBox(width: 8),
                    Text(
                        '${units.length} ${units.length == 1 ? 'part group' : 'part groups'}',
                        style: const TextStyle(fontSize: 11.5, color: AppTheme.muted)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text('${Fmt.number(sold)} / ${Fmt.number(target)}',
                  style: AppTheme.mono(size: 13.5, color: AppTheme.pctColor(pct))),
              Icon(_expanded ? Icons.expand_less : Icons.expand_more,
                  size: 18, color: AppTheme.chevron),
            ],
          ),
        ),
        if (_expanded)
          for (final u in units) ...[
            const Divider(height: 1, color: AppTheme.ruleSoft),
            ColoredBox(
              color: AppTheme.paperSoft,
              child: PaperRow(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: _UnitLine(
                    name: SchemeUnitList._label(u), unit: u, indent: true),
              ),
            ),
          ],
      ],
    );
  }
}

/// The products comparable dealers spend most on that this dealer doesn't buy —
/// the API's `new_opportunity` list, already ranked and capped at ten.
///
/// These are PRODUCTS, not targeted units, so there is nothing to expand and no
/// target to measure against. Each row carries the peer spend that ranked it and
/// how many comparable dealers are behind that spend — one dealer buying heavily
/// is a different pitch from six of them buying steadily.
class PeerProductList extends StatelessWidget {
  const PeerProductList({super.key, required this.products});
  final List<PartSuggestion> products;

  @override
  Widget build(BuildContext context) {
    return PaperList(
      children: [
        for (final p in products)
          PaperRow(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.description ?? p.itemCode,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5)),
                      const SizedBox(height: 3),
                      Text(
                        [
                          p.itemCode,
                          if ((p.peerDealers ?? 0) > 0)
                            '${p.peerDealers} ${p.peerDealers == 1 ? 'dealer' : 'dealers'}',
                        ].where((s) => s.isNotEmpty).join(' · '),
                        style: const TextStyle(fontSize: 11.5, color: AppTheme.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(Fmt.rupees(p.peerAmount ?? 0),
                        style: AppTheme.mono(size: 13.5, color: AppTheme.teal)),
                    const SizedBox(height: 3),
                    Text('${Fmt.number(p.peerQty ?? 0)} qty',
                        style: AppTheme.mono(size: 11.5, color: AppTheme.muted)),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// "Sales data through 23 Jul 2026" — how current the backend's sales figures
/// are, as an inline footnote to the figures above it. Sales arrive by batch
/// import, so this normally trails today; once it falls two or more days behind
/// it turns amber and says how far, so a rep doesn't read a part-month figure as
/// up to the minute. The full-bleed banner form is [DataLagBanner].
class _DataThrough extends StatelessWidget {
  const _DataThrough(this.through);
  final DateTime through;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    // Whole calendar days between the last sale date and today.
    final lag = DateTime(now.year, now.month, now.day)
        .difference(DateTime(through.year, through.month, through.day))
        .inDays;
    final stale = lag >= 2;

    return NoteLine(
      stale
          ? 'Sales data through ${Fmt.date(through)} · $lag days behind'
          : 'Sales data through ${Fmt.date(through)}',
      icon: stale ? Icons.warning_amber_rounded : Icons.history,
      color: stale ? AppTheme.watch : AppTheme.muted,
    );
  }
}

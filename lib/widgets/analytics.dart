import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';

/// A month target-achievement card: the % big, a progress bar, and sales vs
/// target underneath. Used for both the exec (check-in home) and the dealer
/// (session). [pct] null / no target shows a muted "no target set".
class AchievementCard extends StatelessWidget {
  const AchievementCard({super.key, required this.title, required this.summary});
  final String title;
  final SalesSummary summary;

  Color _color(double? pct) {
    if (pct == null) return const Color(0xFF94A3B8);
    if (pct >= 100) return AppTheme.green;
    if (pct >= 60) return AppTheme.amber;
    return AppTheme.red;
  }

  @override
  Widget build(BuildContext context) {
    final pct = summary.pct;
    final color = _color(pct);
    final frac = pct == null ? 0.0 : (pct / 100).clamp(0.0, 1.0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title.toUpperCase(),
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                              color: Color(0xFF6B7280))),
                      if (summary.month != null)
                        Text(summary.month!,
                            style: const TextStyle(
                                fontSize: 12, color: Color(0xFF94A3B8))),
                    ],
                  ),
                ),
                Text(
                  pct == null ? '—' : '${_trim(pct)}%',
                  style: TextStyle(
                      fontSize: 26, fontWeight: FontWeight.w800, color: color),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: frac,
                minHeight: 8,
                backgroundColor: const Color(0xFFEDF0F4),
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _kv('Sales', Fmt.money(summary.sales)),
                _kv('Target',
                    summary.target > 0 ? Fmt.money(summary.target) : 'No target set',
                    alignEnd: true),
              ],
            ),
            if (summary.dataThrough != null) ...[
              const SizedBox(height: 12),
              const Divider(height: 1, thickness: 1, color: Color(0xFFEEF0F3)),
              const SizedBox(height: 8),
              _DataThrough(summary.dataThrough!),
            ],
          ],
        ),
      ),
    );
  }

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  Widget _kv(String label, String value, {bool alignEnd = false}) => Column(
        crossAxisAlignment:
            alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF6B7280))),
          const SizedBox(height: 2),
          Text(value,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        ],
      );
}

/// "Sales data through 23 Jul 2026" — how current the backend's sales figures
/// are. Sales arrive by batch import, so this normally trails today; once it
/// falls two or more days behind it turns amber and says how far, so a rep
/// doesn't read a part-month figure as up-to-the-minute.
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
    final color = stale ? AppTheme.amber : const Color(0xFF94A3B8);

    return Row(
      children: [
        Icon(stale ? Icons.warning_amber_rounded : Icons.history,
            size: 14, color: color),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            stale
                ? 'Sales data through ${Fmt.date(through)} · $lag days behind'
                : 'Sales data through ${Fmt.date(through)}',
            style: TextStyle(fontSize: 11.5, color: color),
          ),
        ),
      ],
    );
  }
}

/// One card's worth of suggestions, keyed by [schemeKey] — see [groupSuggestions].
///
/// A card may span several part groups (a Basket/Ancillary scheme does), and the
/// API reports sold/target per PART GROUP, repeating that group's figures on
/// every part in it. So the card's totals are summed over the DISTINCT part
/// groups it contains, not over [parts] — summing per part would multiply each
/// group's target by its part count.
class SuggestionGroup {
  SuggestionGroup(this.schemeKey, this.name, PartSuggestion head)
      : parts = [head] {
    _heads[head.partGroup ?? ''] = head;
  }

  final String schemeKey;
  final String name;
  final List<PartSuggestion> parts;

  /// One representative part per distinct part group — the carrier of that
  /// group's shared sold/target/last-6m figures.
  final Map<String, PartSuggestion> _heads = {};

  void _add(PartSuggestion p) {
    parts.add(p);
    _heads.putIfAbsent(p.partGroup ?? '', () => p);
  }

  double _sum(double Function(PartSuggestion) f) =>
      _heads.values.fold(0.0, (a, h) => a + f(h));

  double get groupSold => _sum((h) => h.groupSold);
  double get groupTarget => _sum((h) => h.groupTarget);
  double get groupGap => _sum((h) => h.groupGap);
  double get groupLast6m => _sum((h) => h.groupLast6m);

  /// Recomputed from the card's own totals rather than taken from any one part,
  /// since a multi-group card has no single meaningful pct.
  double? get groupPct =>
      groupTarget <= 0 ? null : groupSold / groupTarget * 100;

  /// How many part groups this card rolls up; >1 only for Basket/Ancillary-style
  /// schemes. The card uses this to caption what the totals cover.
  int get partGroupCount => _heads.length;
}

/// Groups suggestions into cards: one card per SCHEME, except scheme 'PG', which
/// is targeted at part-group level and so gets one card per PART GROUP. Parts
/// with no scheme fall back to part-group carding.
///
/// The API's ordering (hardest-behind first) is preserved by first appearance.
/// Note this regroups presentation only — which parts are suggested, and the
/// per-part-group targets behind them, are still decided by the backend.
List<SuggestionGroup> groupSuggestions(List<PartSuggestion> parts) {
  final byKey = <String, SuggestionGroup>{};
  final order = <SuggestionGroup>[];
  for (final p in parts) {
    final scheme = p.scheme?.trim() ?? '';
    final byPartGroup = scheme.isEmpty || scheme.toUpperCase() == 'PG';
    final key = byPartGroup ? 'pg:${p.partGroup ?? ''}' : 'sc:$scheme';
    final name =
        byPartGroup ? (p.partGroup ?? 'Other parts') : scheme;

    final g = byKey[key];
    if (g == null) {
      final ng = SuggestionGroup(key, name, p);
      byKey[key] = ng;
      order.add(ng);
    } else {
      g._add(p);
    }
  }
  return order;
}

/// A collapsible card for one scheme (or one part group, when the scheme is
/// 'PG'). Collapsed (the default) shows the name and qty sold vs target. Tapping
/// expands it, pivot-table style, to list the parts with their quantity sold
/// this month and over the prior 6 months (for GROW), or last-6-months qty and
/// how many other dealers buy it (for a new opportunity).
class SuggestionGroupCard extends StatefulWidget {
  const SuggestionGroupCard({super.key, required this.group, required this.grow});
  final SuggestionGroup group;
  final bool grow;

  @override
  State<SuggestionGroupCard> createState() => _SuggestionGroupCardState();
}

class _SuggestionGroupCardState extends State<SuggestionGroupCard> {
  bool _expanded = false;

  static const double _colW = 68;
  static const _muted = Color(0xFF9AA3B2);

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    final grow = widget.grow;

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Collapsed header — tap to expand/collapse.
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 13, 12, 13),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(g.name.toUpperCase(),
                            style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.2)),
                        const SizedBox(height: 3),
                        Text(
                            'Sold ${Fmt.number(g.groupSold)}    ·    Target ${Fmt.number(g.groupTarget)}',
                            style: const TextStyle(
                                fontSize: 13, color: Color(0xFF6B7280))),
                        // A scheme card totals several part groups, and only the
                        // ones this dealer is behind on reach the app — say so,
                        // so the figures aren't read as the whole scheme.
                        if (g.partGroupCount > 1) ...[
                          const SizedBox(height: 2),
                          Text(
                              '${g.partGroupCount} part groups behind target',
                              style: const TextStyle(
                                  fontSize: 11.5, color: _muted)),
                        ],
                      ],
                    ),
                  ),
                  Icon(_expanded ? Icons.expand_less : Icons.expand_more,
                      color: _muted),
                ],
              ),
            ),
          ),
          // Expanded pivot — one row per part. GROW shows two number columns;
          // a new opportunity shows only the peer dealer count.
          if (_expanded) ...[
            const Divider(height: 1, thickness: 1, color: Color(0xFFEEF0F3)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Column(
                children: [
                  Row(
                    children: [
                      const Expanded(child: _HeadCell('Part', left: true)),
                      for (final label
                          in grow ? const ['This mo', 'Last 6 mo'] : const ['Dealers'])
                        SizedBox(width: _colW, child: _HeadCell(label)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  for (final p in g.parts) _pivotRow(p, grow),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _pivotRow(PartSuggestion p, bool grow) {
    final name = (p.description == null || p.description!.isEmpty)
        ? p.itemCode
        : p.description!;
    // Must stay aligned with the header labels built above.
    final values = grow
        ? [Fmt.number(p.dealerQty ?? 0), Fmt.number(p.dealerLast6m)]
        : ['${p.peerDealers ?? 0}'];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: Text(name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
          for (final v in values)
            SizedBox(
                width: _colW,
                child: Text(v,
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700))),
        ],
      ),
    );
  }
}

class _HeadCell extends StatelessWidget {
  const _HeadCell(this.text, {this.left = false});
  final String text;
  final bool left;

  @override
  Widget build(BuildContext context) => Text(text,
      textAlign: left ? TextAlign.left : TextAlign.right,
      style: const TextStyle(
          fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF9AA3B2)));
}

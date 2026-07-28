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

/// The suggestions grouped by part group, preserving the API's ordering (which
/// already clusters a group's parts together, hardest-behind group first). The
/// group's progress is identical for every part in it, so it belongs on the
/// group — not repeated on each row.
class SuggestionGroup {
  SuggestionGroup(this.head) : parts = [head];
  final PartSuggestion head; // carries the shared group stats
  final List<PartSuggestion> parts;
  String get name => head.partGroup ?? 'Other parts';
}

List<SuggestionGroup> groupSuggestions(List<PartSuggestion> parts) {
  final byGroup = <String, SuggestionGroup>{};
  final order = <SuggestionGroup>[];
  for (final p in parts) {
    final key = p.partGroup ?? '';
    final g = byGroup[key];
    if (g == null) {
      final ng = SuggestionGroup(p);
      byGroup[key] = ng;
      order.add(ng);
    } else {
      g.parts.add(p);
    }
  }
  return order;
}

/// A collapsible part-group card. Collapsed (the default) shows just the group
/// name and its qty sold vs target. Tapping expands it, pivot-table style, to
/// list the parts with their quantity sold this month and over the prior 6
/// months (for GROW), or last-6-months qty and how many other dealers buy it
/// (for a new opportunity).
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
    final h = g.head;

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
                            'Sold ${Fmt.number(h.groupSold)}    ·    Target ${Fmt.number(h.groupTarget)}',
                            style: const TextStyle(
                                fontSize: 13, color: Color(0xFF6B7280))),
                      ],
                    ),
                  ),
                  Icon(_expanded ? Icons.expand_less : Icons.expand_more,
                      color: _muted),
                ],
              ),
            ),
          ),
          // Expanded pivot — one row per part, two number columns.
          if (_expanded) ...[
            const Divider(height: 1, thickness: 1, color: Color(0xFFEEF0F3)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Column(
                children: [
                  Row(
                    children: [
                      const Expanded(child: _HeadCell('Part', left: true)),
                      SizedBox(
                          width: _colW,
                          child: _HeadCell(grow ? 'This mo' : 'Last 6 mo')),
                      SizedBox(
                          width: _colW,
                          child: _HeadCell(grow ? 'Last 6 mo' : 'Dealers')),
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
    final String c1 =
        grow ? Fmt.number(p.dealerQty ?? 0) : Fmt.number(p.dealerLast6m);
    final String c2 =
        grow ? Fmt.number(p.dealerLast6m) : '${p.peerDealers ?? 0}';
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
          SizedBox(
              width: _colW,
              child: Text(c1,
                  textAlign: TextAlign.right,
                  style:
                      const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
          SizedBox(
              width: _colW,
              child: Text(c2,
                  textAlign: TextAlign.right,
                  style:
                      const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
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

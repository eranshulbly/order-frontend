import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';

/// The paper-and-ink primitives the dealer-visit screens are built from: section
/// headings, hairline-divided lists, achievement bars, chips and inline notes.
/// Everything here is presentational — no data fetching, no business rules — so
/// the screens read as composition.

/// A small uppercase section heading with an optional right-hand caption
/// ("BY CATEGORY … August 2026").
class SectionHead extends StatelessWidget {
  const SectionHead(this.title, {super.key, this.caption, this.trailing});
  final String title;
  final String? caption;

  /// Rendered after [caption] — a [Pill], usually.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: Text(title.toUpperCase(), style: AppTheme.eyebrow())),
          if (caption != null)
            Flexible(
              child: Text(caption!,
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 11, color: AppTheme.muted)),
            ),
          if (trailing != null) ...[const SizedBox(width: 6), trailing!],
        ],
      ),
    );
  }
}

/// A card holding rows separated by hairline rules — the dense list that replaces
/// a stack of cards once a screen has more than a handful of items.
class PaperList extends StatelessWidget {
  const PaperList({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: AppTheme.ruleSoft),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// The achievement bar. [pct] null (no target) leaves an empty track rather than
/// a full or zero bar, since neither would be true.
class TrackBar extends StatelessWidget {
  const TrackBar({super.key, required this.pct, this.height = 5});
  final double? pct;
  final double height;

  @override
  Widget build(BuildContext context) {
    final frac = pct == null ? 0.0 : (pct! / 100).clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: LinearProgressIndicator(
        value: frac,
        minHeight: height,
        backgroundColor: AppTheme.ruleSoft,
        valueColor: AlwaysStoppedAnimation(AppTheme.pctColor(pct)),
      ),
    );
  }
}

/// A tinted uppercase chip.
class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.bg = AppTheme.tealBg, this.fg = AppTheme.teal});
  final String text;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(5)),
        child: Text(text.toUpperCase(),
            style: AppTheme.eyebrow(size: 10.5, color: fg)
                .copyWith(letterSpacing: 0.85)),
      );
}

/// A caveat under a figure — why it might not mean what it appears to.
class NoteLine extends StatelessWidget {
  const NoteLine(this.text,
      {super.key, this.icon = Icons.warning_amber_rounded, this.color = AppTheme.watch});
  final String text;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 7),
          Expanded(
            child: Text(text,
                style: TextStyle(fontSize: 11, height: 1.4, color: color)),
          ),
        ],
      );
}

/// How current the Busy sales figures are, as a full-bleed banner above the
/// numbers they qualify. Sales arrive by batch import, so this normally trails
/// today; two or more days behind and it says how far, so a rep doesn't read a
/// part-month figure as up to the minute.
class DataLagBanner extends StatelessWidget {
  const DataLagBanner(this.through, {super.key});
  final DateTime through;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final lag = DateTime(now.year, now.month, now.day)
        .difference(DateTime(through.year, through.month, through.day))
        .inDays;
    final stale = lag >= 2;

    return Container(
      width: double.infinity,
      color: stale ? AppTheme.watchBg : AppTheme.paperSoft,
      padding: const EdgeInsets.fromLTRB(16, 9, 16, 9),
      child: NoteLine(
        stale
            ? 'Sales data through ${Fmt.date(through)} · $lag days behind. '
                "Anything billed since then isn't counted yet."
            : 'Sales data through ${Fmt.date(through)}.',
        icon: stale ? Icons.warning_amber_rounded : Icons.history,
        color: stale ? AppTheme.watch : AppTheme.muted,
      ),
    );
  }
}

/// The bottom bar of a working screen: one or two full-width actions on their own
/// rule-separated strip, so nothing ever floats over the content it acts on.
class ActionBar extends StatelessWidget {
  const ActionBar({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.paper,
        border: Border(top: BorderSide(color: AppTheme.rule)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Row(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(width: 9),
                Expanded(child: children[i]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A tappable row in a [PaperList], with the standard press feedback and the
/// chevron that says it leads somewhere.
class PaperRow extends StatelessWidget {
  const PaperRow({super.key, required this.child, this.onTap, this.padding});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final body = Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: child,
    );
    if (onTap == null) return body;
    return InkWell(onTap: onTap, splashColor: AppTheme.ruleSoft, child: body);
  }
}

/// The chevron glyph used on tappable rows.
class RowChevron extends StatelessWidget {
  const RowChevron({super.key});
  @override
  Widget build(BuildContext context) =>
      const Icon(Icons.chevron_right, size: 18, color: AppTheme.chevron);
}

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import 'paper.dart';

/// The signed-in exec's invoiced total for the month, on the check-in home.
/// Just the figure and how current it is — there is no target to measure against.
class AchievementCard extends StatelessWidget {
  const AchievementCard({super.key, required this.title, required this.summary});
  final String title;
  final SalesSummary summary;

  @override
  Widget build(BuildContext context) => Card(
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
}

/// "Sales data through 23 Jul 2026" — how current the backend's figures are, as
/// an inline footnote to the figure above it. Invoices arrive by upload, so this
/// normally trails today; once it falls two or more days behind it turns amber
/// and says how far, so a rep doesn't read a part-month figure as up to the
/// minute. The full-bleed banner form is [DataLagBanner].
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

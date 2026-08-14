import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/location.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/repositories.dart';
import '../state/visit.dart';
import '../widgets/common.dart';
import '../widgets/paper.dart';
import 'category_detail_screen.dart';
import 'orders_screen.dart';

/// What a salesperson sees while checked in at a dealer.
///
/// One dealer, three panes: Overview (how every category stands against target
/// this month, drilling into one), Orders (what was booked here today), and
/// Notes (what past visits recorded). The dealer identity and the check-out
/// control stay pinned above the tabs, and New order sits in a bottom action bar
/// rather than floating over the numbers it acts on.
class DealerSessionScreen extends ConsumerStatefulWidget {
  const DealerSessionScreen({super.key});

  @override
  ConsumerState<DealerSessionScreen> createState() => _DealerSessionScreenState();
}

class _DealerSessionScreenState extends ConsumerState<DealerSessionScreen>
    with SingleTickerProviderStateMixin {
  bool _checkingOut = false;
  late final TabController _tabs = TabController(length: 3, vsync: this);

  /// Redraws the "checked in 11:59 AM · 24 min" strip as the visit runs on.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _tabs.dispose();
    super.dispose();
  }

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

  void _newOrder(int dealerId) {
    final d = _dealerFor(dealerId);
    if (d == null) {
      showSnack(context, 'Dealer details are still loading', isError: true);
      return;
    }
    openNewOrder(context, ref, presetDealer: d);
    // Refresh today's list when they come back from raising an order.
    ref.invalidate(dealerOrdersProvider(dealerId));
  }

  @override
  Widget build(BuildContext context) {
    final visit = ref.watch(visitProvider).active;
    // Router keeps this screen only while checked in; guard against the brief
    // frame where the visit has cleared but the route hasn't switched yet.
    if (visit == null) return const Scaffold(body: SizedBox.shrink());

    final dealer = _dealerFor(visit.dealerId);
    final name = visit.dealerName ?? dealer?.name ?? 'Dealer #${visit.dealerId}';
    final town = dealer?.town;
    final meta = [
      if (dealer != null) dealer.displayCode,
      if (town != null && town.isNotEmpty) town,
    ].join(' · ');

    return Scaffold(
      // App-bar titles are set in the small tracked label style, so they read as
      // a location marker above the dealer's name rather than competing with it.
      appBar: AppBar(titleSpacing: 16, title: const Text('DEALER VISIT')),
      bottomNavigationBar: ActionBar(
        children: [
          FilledButton(
            onPressed: () => _newOrder(visit.dealerId),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
            child: const Text('New order'),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    style: const TextStyle(
                        fontSize: 19, fontWeight: FontWeight.w600, height: 1.22)),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(meta,
                      style: const TextStyle(fontSize: 12.5, color: AppTheme.muted)),
                ],
                const SizedBox(height: 10),
                _CheckedInStrip(
                    visit: visit, busy: _checkingOut, onCheckOut: _checkOut),
              ],
            ),
          ),
          TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelPadding: const EdgeInsets.only(right: 22),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            tabs: const [Tab(text: 'Overview'), Tab(text: 'Orders'), Tab(text: 'Notes')],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _overview(visit.dealerId, name, dealer),
                _orders(visit),
                _notes(visit),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Overview ──────────────────────────────────────────────────────────────

  /// Every category this dealer buys or carries a target for, measured against
  /// that category's own money target. Categories are the whole of this pane —
  /// the dealer's overall target is just their sum, so a card restating it would
  /// only repeat what the rows already say.
  Widget _overview(int dealerId, String dealerName, Dealer? dealer) {
    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(dealerAnalyticsProvider(dealerId)),
      child: ref.watch(dealerAnalyticsProvider(dealerId)).when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    children: [
                      Text('$e', textAlign: TextAlign.center),
                      const SizedBox(height: 14),
                      OutlinedButton(
                        onPressed: () =>
                            ref.invalidate(dealerAnalyticsProvider(dealerId)),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            data: (a) {
              final lines = _categoryLines(a);
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 20),
                children: [
                  if (a.dataThrough != null) DataLagBanner(a.dataThrough!),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // A company that sets no targets has no category sheet to
                        // show — only what this dealer has been invoiced this
                        // month, with nothing beneath it to drill into.
                        if (!a.hasTargets) ...[
                          SectionHead('This month', caption: a.month),
                          _DealerTotal(a.sales ?? 0),
                        ] else ...[
                          SectionHead('By category', caption: a.month),
                          if (lines.isEmpty)
                            const Card(
                                child: EmptyState('No sales recorded for this dealer.'))
                          else
                            PaperList(
                              children: [
                                for (final l in lines)
                                  _CategoryRow(
                                    line: l,
                                    onTap: () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => CategoryDetailScreen(
                                          line: l,
                                          dealer: dealer,
                                          dealerName: dealerName,
                                          month: a.month,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                        const SizedBox(height: 22),
                        ..._lastVisitNote(dealerId),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
    );
  }

  /// One row per category the dealer buys. The two categories the API computes
  /// targets and suggestions for (Parts, Pro Parts) come first and carry their
  /// real [CategoryStats]; the rest come from the same payload's category
  /// distribution, biggest first, with sales only.
  List<CategoryLine> _categoryLines(DealerAnalytics a) {
    final lines = [
      for (final c in a.categories)
        CategoryLine(
          category: c.category,
          categoryId: c.categoryId,
          sales: c.sales,
          target: c.target,
          stats: c,
        ),
    ];
    final seen = {for (final c in a.categories) c.category};
    for (final s in a.categorySales) {
      if (seen.contains(s.category)) continue;
      lines.add(CategoryLine(
        category: s.category,
        categoryId: s.categoryId,
        sales: s.thisMonth,
        target: s.target,
      ));
    }
    return lines;
  }

  // ── Orders ────────────────────────────────────────────────────────────────

  /// The orders raised at this dealer today. Order values and line counts aren't
  /// on the list endpoint, so a row carries only what it can stand behind: the
  /// number, when it was raised, and where it has got to.
  Widget _orders(DealerVisit visit) {
    final ordersAsync = ref.watch(dealerOrdersProvider(visit.dealerId));
    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(dealerOrdersProvider(visit.dealerId)),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
        children: [
          SectionHead("Today's orders", caption: Fmt.date(DateTime.now())),
          AsyncValueView<List<OrderListItem>>(
            value: ordersAsync,
            onRetry: () => ref.invalidate(dealerOrdersProvider(visit.dealerId)),
            builder: (orders) {
              if (orders.isEmpty) {
                return const Card(
                    child: EmptyState('Nothing booked at this dealer today.'));
              }
              return PaperList(
                children: [
                  for (final o in orders)
                    PaperRow(
                      onTap: () => openOrderDetail(context, ref, o.orderId),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(o.displayNumber, style: AppTheme.mono(size: 13.5)),
                                const SizedBox(height: 3),
                                Text(
                                  [
                                    if (o.createdAt != null) Fmt.time(o.createdAt),
                                    if (o.companyName != null) o.companyName!,
                                  ].join(' · '),
                                  style: const TextStyle(
                                      fontSize: 11.5, color: AppTheme.muted),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          StatusBadge(o.status),
                          const SizedBox(width: 2),
                          const RowChevron(),
                        ],
                      ),
                    ),
                  ColoredBox(
                    color: AppTheme.paperSoft,
                    child: PaperRow(
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text('Booked today',
                                style: TextStyle(
                                    fontSize: 13.5, fontWeight: FontWeight.w500)),
                          ),
                          Text(
                              '${orders.length} ${orders.length == 1 ? 'order' : 'orders'}',
                              style: AppTheme.mono(size: 13.5)),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  // ── Notes ─────────────────────────────────────────────────────────────────

  /// The note for this visit, then what earlier visits recorded. Notes are the
  /// one thing here a rep writes rather than reads, so the composer lives in
  /// this pane and nowhere else — the bottom bar stays for New order.
  Widget _notes(DealerVisit visit) {
    final notesAsync = ref.watch(dealerNotesProvider(visit.dealerId));
    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(dealerNotesProvider(visit.dealerId)),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
        children: [
          const SectionHead('This visit'),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    visit.hasNotes
                        ? visit.notes!
                        : 'Nothing noted yet. Write down what the dealer asked '
                            'for, complained about, or promised — the next visit '
                            'here starts from it.',
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.5,
                      color: visit.hasNotes ? AppTheme.ink : AppTheme.muted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => _composeNote(visit),
                    icon: Icon(visit.hasNotes ? Icons.edit_outlined : Icons.add,
                        size: 17),
                    label: Text(visit.hasNotes ? 'Edit note' : 'Take a note'),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(42)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          const SectionHead('Earlier visits', caption: 'Newest first'),
          AsyncValueView<List<VisitNote>>(
            value: notesAsync,
            onRetry: () => ref.invalidate(dealerNotesProvider(visit.dealerId)),
            builder: (notes) {
              // The visit in progress is shown above, so it isn't repeated here.
              final earlier =
                  notes.where((n) => n.visitId != visit.visitId).toList();
              if (earlier.isEmpty) {
                return const Card(
                    child: EmptyState('No notes from earlier visits here.'));
              }
              return PaperList(children: [
                for (final n in earlier)
                  _NoteRow(
                    note: n,
                    // A rep can correct their own past note; other reps' notes
                    // are read-only, which is also what the API enforces.
                    onEdit: n.isMine ? () => _editNote(n) : null,
                  ),
              ]);
            },
          ),
        ],
      ),
    );
  }

  /// The Overview's "Last visit" block — the newest note from a previous visit,
  /// so a rep walking in sees what was left behind without opening Notes.
  List<Widget> _lastVisitNote(int dealerId) {
    final visit = ref.read(visitProvider).active;
    final notes = ref.watch(dealerNotesProvider(dealerId)).value ?? const [];
    final previous =
        notes.where((n) => n.visitId != visit?.visitId).toList();
    if (previous.isEmpty) return const [];
    final last = previous.first;
    return [
      SectionHead('Last visit', caption: Fmt.date(last.visitedAt)),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 13, 15, 14),
          child: Text(last.notes,
              style: const TextStyle(
                  fontSize: 13, height: 1.55, color: AppTheme.ink2)),
        ),
      ),
    ];
  }

  /// Writes the note for the visit in progress. One note per visit, so this
  /// opens with whatever is already there and replaces it.
  Future<void> _composeNote(DealerVisit visit) async {
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _NoteComposer(initial: visit.notes ?? ''),
    );
    if (text == null || !mounted) return;
    try {
      await ref.read(visitProvider.notifier).saveNotes(text);
      ref.invalidate(dealerNotesProvider(visit.dealerId));
      if (mounted) {
        showSnack(context, text.trim().isEmpty ? 'Note cleared' : 'Note saved');
      }
    } catch (e) {
      if (mounted) showSnack(context, '$e', isError: true);
    }
  }

  /// Corrects a note left on one of this rep's earlier visits here. It writes to
  /// that visit, not the one in progress, so the history stays in date order.
  Future<void> _editNote(VisitNote note) async {
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _NoteComposer(initial: note.notes),
    );
    if (text == null || !mounted) return;
    try {
      await ref.read(visitsRepoProvider).saveNotes(note.visitId, text);
      ref.invalidate(dealerNotesProvider(note.dealerId));
      if (mounted) {
        showSnack(context, text.trim().isEmpty ? 'Note cleared' : 'Note updated');
      }
    } catch (e) {
      if (mounted) showSnack(context, '$e', isError: true);
    }
  }
}

/// The note composer — a plain full-width text area and one Save. Returns the
/// text to the caller, or null if the rep backed out.
class _NoteComposer extends StatefulWidget {
  const _NoteComposer({required this.initial});
  final String initial;

  @override
  State<_NoteComposer> createState() => _NoteComposerState();
}

class _NoteComposerState extends State<_NoteComposer> {
  late final TextEditingController _c = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Padding(
      // Sits above the keyboard rather than behind it.
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: SectionHead('Visit note',
                  caption: 'Shared with the team'),
            ),
            TextField(
              controller: _c,
              autofocus: true,
              maxLines: 6,
              minLines: 4,
              maxLength: 4000,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                hintText: 'What happened at this visit?',
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style:
                        OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(_c.text),
                    style:
                        FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                    child: const Text('Save note'),
                  ),
                ),
              ],
            ),
            SizedBox(height: media.padding.bottom),
          ],
        ),
      ),
    );
  }
}

/// What this dealer has been invoiced this month, for a company that sets no
/// targets. Deliberately not a [_CategoryRow]: there is no target behind the
/// figure, and nothing underneath it to open.
class _DealerTotal extends StatelessWidget {
  const _DealerTotal(this.sales);
  final double sales;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 16, 15, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(Fmt.rupees(sales),
                  style: AppTheme.mono(
                      size: 24, weight: FontWeight.w600, color: AppTheme.ink)),
              const SizedBox(height: 4),
              const Text('invoiced to this dealer',
                  style: TextStyle(fontSize: 12.5, color: AppTheme.muted)),
            ],
          ),
        ),
      );
}

/// One category's standing for the month: sales, target and the achievement bar.
/// Tapping opens [CategoryDetailScreen].
class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.line, required this.onTap});
  final CategoryLine line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pct = line.pct;
    return PaperRow(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(line.category,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500)),
              ),
              const SizedBox(width: 10),
              Text(Fmt.rupees(line.sales), style: AppTheme.mono(size: 14.5)),
              const RowChevron(),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text('Target ${Fmt.rupees(line.target)}',
                    style: AppTheme.mono(size: 11.5, color: AppTheme.muted)),
              ),
              if (pct != null)
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                      text: '${_trim(pct)}%',
                      style: AppTheme.mono(size: 11.5, color: AppTheme.pctColor(pct)),
                    ),
                    const TextSpan(
                      text: ' achieved',
                      style: TextStyle(fontSize: 11.5, color: AppTheme.muted),
                    ),
                  ]),
                ),
            ],
          ),
          const SizedBox(height: 9),
          TrackBar(pct: pct, height: 3),
        ],
      ),
    );
  }

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
}

/// One note from the dealer's history: when it was written, by whom, and the
/// text. Its own visit's note is editable; other reps' are read-only.
class _NoteRow extends StatelessWidget {
  const _NoteRow({required this.note, this.onEdit});
  final VisitNote note;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    return PaperRow(
      onTap: onEdit,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(Fmt.date(note.visitedAt),
                  style: AppTheme.mono(size: 11.5, color: AppTheme.muted)),
              if (note.author != null) ...[
                const Text(' · ',
                    style: TextStyle(fontSize: 11.5, color: AppTheme.muted)),
                Expanded(
                  child: Text(note.author!,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, color: AppTheme.muted)),
                ),
              ] else
                const Spacer(),
              if (onEdit != null)
                const Icon(Icons.edit_outlined, size: 15, color: AppTheme.chevron),
            ],
          ),
          const SizedBox(height: 5),
          Text(note.notes, style: const TextStyle(fontSize: 13.5, height: 1.5)),
        ],
      ),
    );
  }
}

/// "Checked in 11:59 AM · 24 min", with the way out of the visit.
class _CheckedInStrip extends StatelessWidget {
  const _CheckedInStrip(
      {required this.visit, required this.busy, required this.onCheckOut});
  final DealerVisit visit;
  final bool busy;
  final VoidCallback onCheckOut;

  /// How long the rep has been in the shop, coarsely — nobody needs seconds.
  static String _elapsed(DateTime? from) {
    if (from == null) return '';
    final m = DateTime.now().difference(from.toLocal()).inMinutes;
    if (m < 1) return 'just now';
    if (m < 60) return '$m min';
    return '${m ~/ 60}h ${m % 60}m';
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = _elapsed(visit.checkInAt);
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.okBg,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration:
                const BoxDecoration(color: AppTheme.ok, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              [
                if (visit.checkInAt != null)
                  'Checked in ${Fmt.time(visit.checkInAt)}'
                else
                  'Checked in',
                if (elapsed.isNotEmpty) elapsed,
              ].join(' · '),
              style: const TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.ok),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: busy ? null : onCheckOut,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.ok,
              backgroundColor: Colors.transparent,
              side: const BorderSide(color: Color(0x592F6B3D)),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
            child: busy
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child:
                        CircularProgressIndicator(strokeWidth: 2, color: AppTheme.ok))
                : const Text('Check out'),
          ),
        ],
      ),
    );
  }
}

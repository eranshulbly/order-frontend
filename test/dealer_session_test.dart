import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_frontend/core/theme.dart';
import 'package:order_frontend/models/models.dart';
import 'package:order_frontend/screens/dealer_session_screen.dart';
import 'package:order_frontend/state/repositories.dart';
import 'package:order_frontend/state/visit.dart';

/// The dealer visit: the Overview pane's category list, and the Notes pane —
/// which is the one place in the app a rep writes rather than reads.

const _dealerId = 7;
const _visitId = 5;

class _FakeVisit extends VisitNotifier {
  // Overriding build() keeps the real notifier from calling the visits API.
  @override
  VisitState build() => VisitState(
        active: DealerVisit(
          visitId: _visitId,
          dealerId: _dealerId,
          dealerName: 'Aakash Auto Service',
          status: 'active',
          checkInAt: DateTime.now().subtract(const Duration(minutes: 12)),
        ),
      );
}

/// Records what the screen tried to save, and answers as the API would.
class _FakeVisitsRepo extends VisitsRepo {
  _FakeVisitsRepo() : super(Dio());
  String? saved;

  @override
  Future<DealerVisit> saveNotes(int visitId, String notes) async {
    saved = notes;
    return DealerVisit(
      visitId: visitId,
      dealerId: _dealerId,
      status: 'active',
      checkInAt: DateTime.now(),
      notes: notes,
    );
  }
}

final _analytics = DealerAnalytics(
  month: 'August 2026',
  target: 150000,
  dataThrough: DateTime.now().subtract(const Duration(days: 10)),
  categories: const [
    CategoryStats(category: 'Parts', sales: 84200, target: 275111, pct: 30.6),
    CategoryStats(category: 'Pro Parts', sales: 0, target: 44111, pct: 0),
  ],
  categorySales: const [
    CategorySale(category: 'Parts', thisMonth: 84200, last6m: 400000, target: 275111),
    CategorySale(category: 'Oils', thisMonth: 28000, last6m: 150000, target: 3600),
    CategorySale(category: 'Batteries', thisMonth: 9800, last6m: 40000),
  ],
);

final _earlierNote = VisitNote(
  visitId: 3,
  dealerId: _dealerId,
  notes: 'Asked for 15 days credit on pro parts.',
  visitedAt: DateTime(2026, 7, 24),
  author: 'ramesh',
);

/// What an invoices-mode company sends back: this dealer's month total, and no
/// targets or categories to break it down by.
final _invoicedOnly = DealerAnalytics(
  month: 'August 2026',
  target: 0,
  sales: 124500,
  hasTargets: false,
  dataThrough: DateTime.now().subtract(const Duration(days: 10)),
);

/// The dealer book is cache-backed now, so it is a notifier rather than a plain
/// future. This screen never reads it, so an empty list is enough — it only has
/// to stop the real one reaching for SQLite under `flutter test`.
class _FakeDealers extends DealersNotifier {
  @override
  Future<List<Dealer>> build() async => const <Dealer>[];
}

// ignore: library_private_types_in_public_api — a test helper, not an API.
Future<_FakeVisitsRepo> pumpSession(
  WidgetTester tester, {
  List<VisitNote> notes = const [],
  DealerAnalytics? analytics,
}) async {
  final repo = _FakeVisitsRepo();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        visitProvider.overrideWith(_FakeVisit.new),
        visitsRepoProvider.overrideWithValue(repo),
        dealersProvider.overrideWith(_FakeDealers.new),
        // `analytics ?? _analytics` keeps the invoices-mode test able to swap in
        // a targetless payload; the notifier form is what the cache-backed
        // dealersProvider now requires.
        dealerAnalyticsProvider.overrideWith((ref, id) => analytics ?? _analytics),
        dealerOrdersProvider.overrideWith((ref, id) => const <OrderListItem>[]),
        dealerNotesProvider.overrideWith((ref, id) => notes),
      ],
      child: MaterialApp(theme: AppTheme.build(), home: const DealerSessionScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  testWidgets('overview lists every category with its month sales', (tester) async {
    await pumpSession(tester);

    expect(find.text('Aakash Auto Service'), findsOneWidget);
    expect(find.textContaining('Checked in'), findsOneWidget);

    // Categories are the whole pane — no whole-dealer summary tile above them.
    expect(find.text('Dealer target'), findsNothing);
    expect(find.text('Sales'), findsNothing);

    // Each row carries its OWN money target.
    expect(find.text('Target ₹2,75,111'), findsOneWidget);
    expect(find.text('Target ₹44,111'), findsOneWidget);
    expect(find.text('Target ₹3,600'), findsOneWidget);

    // Targeted parts categories first, then the sales-only ones.
    for (final c in ['Parts', 'Pro Parts', 'Oils', 'Batteries']) {
      expect(find.text(c), findsOneWidget, reason: '$c row missing');
    }
    expect(find.text('₹84,200'), findsWidgets);

    // Import lag is stated wherever month figures are shown.
    expect(find.textContaining('days behind'), findsOneWidget);
  });

  testWidgets('a company with no targets shows the total, not a category sheet',
      (tester) async {
    await pumpSession(tester, analytics: _invoicedOnly, notes: [_earlierNote]);

    // The month's invoiced total is the whole pane.
    expect(find.text('THIS MONTH'), findsOneWidget);
    expect(find.text('₹1,24,500'), findsOneWidget);
    expect(find.text('invoiced to this dealer'), findsOneWidget);

    // Nothing target- or category-shaped survives: no category heading, no
    // per-category rows, and nothing naming a target the company never set.
    expect(find.text('By category'), findsNothing);
    expect(find.textContaining('Target'), findsNothing);
    for (final c in ['Parts', 'Pro Parts', 'Oils', 'Batteries']) {
      expect(find.text(c), findsNothing, reason: '$c should not be listed');
    }

    // The visit log is not analytics, and stays.
    expect(find.text('LAST VISIT'), findsOneWidget);
  });

  testWidgets('overview surfaces the last visit note', (tester) async {
    await pumpSession(tester, notes: [_earlierNote]);

    expect(find.text('LAST VISIT'), findsOneWidget);
    expect(find.text(_earlierNote.notes), findsOneWidget);
  });

  testWidgets('overview omits the last-visit block when no note exists',
      (tester) async {
    await pumpSession(tester);

    expect(find.text('LAST VISIT'), findsNothing);
  });

  testWidgets('notes tab prompts for a note when this visit has none',
      (tester) async {
    await pumpSession(tester, notes: [_earlierNote]);
    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();

    expect(find.text('THIS VISIT'), findsOneWidget);
    expect(find.text('Take a note'), findsOneWidget);

    // Earlier visits are listed with their author, and aren't editable here —
    // this note belongs to another rep.
    expect(find.text('ramesh'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
  });

  testWidgets('writing a note sends it to the API and confirms', (tester) async {
    final repo = await pumpSession(tester);
    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Take a note'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Wants a display rack.');
    await tester.tap(find.text('Save note'));
    await tester.pumpAndSettle();

    expect(repo.saved, 'Wants a display rack.');
    expect(find.text('Note saved'), findsOneWidget);
  });

  testWidgets('an empty order list says so rather than showing a total',
      (tester) async {
    await pumpSession(tester);

    await tester.tap(find.text('Orders'));
    await tester.pumpAndSettle();

    expect(find.text('Nothing booked at this dealer today.'), findsOneWidget);
    expect(find.text('Booked today'), findsNothing);
  });
}

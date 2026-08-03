import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wms_v2_frontend/core/theme.dart';
import 'package:wms_v2_frontend/models/models.dart';
import 'package:wms_v2_frontend/screens/category_detail_screen.dart';

/// Targets are the dealer's whole target sheet, shown at the level each scheme
/// is TARGETED: a scheme (Basket 1, …) is one row and one figure, while PG —
/// targeted per part group — collapses into a single row that expands to its
/// part groups. PG is the only expandable row, because it is the only one with
/// anything underneath.
///
/// Opportunities are something else entirely: the top PRODUCTS comparable
/// dealers spend on that this dealer doesn't buy. No targets, no expanding.

Widget host(Widget child) => ProviderScope(
      child: MaterialApp(theme: AppTheme.build(), home: child),
    );

PartSuggestion unit(
  String name, {
  required String scheme,
  double sold = 0,
  double target = 0,
  int? peers,
}) =>
    PartSuggestion(
      itemCode: '',
      partGroup: name,
      scheme: scheme,
      groupSold: sold,
      groupTarget: target,
      groupGap: target - sold,
      groupPct: target > 0 ? sold / target * 100 : null,
      peerDealers: peers,
    );

PartSuggestion product(
  String code,
  String name, {
  double amount = 0,
  double qty = 0,
  int peers = 0,
}) =>
    PartSuggestion(
      itemCode: code,
      description: name,
      groupSold: 0,
      groupTarget: 0,
      groupGap: 0,
      peerDealers: peers,
      peerQty: qty,
      peerAmount: amount,
    );

CategoryLine partsLine({
  List<PartSuggestion> grow = const [],
  List<PartSuggestion> newOpportunity = const [],
}) =>
    CategoryLine(
      category: 'Parts',
      sales: 84200,
      target: 110000,
      stats: CategoryStats(
        category: 'Parts',
        sales: 84200,
        target: 110000,
        grow: grow,
        newOpportunity: newOpportunity,
      ),
    );

Future<void> pumpCategory(WidgetTester tester, CategoryLine line) async {
  await tester.pumpWidget(host(CategoryDetailScreen(
    line: line,
    dealer: null,
    dealerName: 'Aakash Auto Service',
    month: 'August 2026',
  )));
  await tester.pumpAndSettle();
}

/// Opportunities sit below the targets, off the bottom of the test viewport.
Future<void> scrollDown(WidgetTester tester) async {
  await tester.drag(find.byType(ListView), const Offset(0, -400));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('schemes are one row each; PG rolls its part groups into one',
      (tester) async {
    await pumpCategory(
      tester,
      partsLine(grow: [
        unit('Oil seals', scheme: 'PG', sold: 12, target: 20),
        unit('Cables', scheme: 'PG', sold: 8, target: 30),
        unit('Basket 1', scheme: 'Basket 1', sold: 5, target: 40),
      ]),
    );

    // Basket 1 stands on its own, at scheme level.
    expect(find.text('Basket 1'), findsOneWidget);
    expect(find.text('5 / 40'), findsOneWidget);

    // The two PG part groups are summed into one row and hidden until expanded.
    expect(find.text('PG'), findsOneWidget);
    expect(find.text('2 part groups'), findsOneWidget);
    expect(find.text('20 / 50'), findsOneWidget);
    expect(find.text('Oil seals'), findsNothing);

    await tester.tap(find.text('PG'));
    await tester.pumpAndSettle();

    expect(find.text('Oil seals'), findsOneWidget);
    expect(find.text('12 / 20'), findsOneWidget);
    expect(find.text('Cables'), findsOneWidget);

    // Sold against target is the whole story — no percentage on a target row.
    // (The only % on the screen is the category's own achievement, up top.)
    expect(find.textContaining('%'), findsOneWidget);
    expect(find.text('76.5%'), findsOneWidget);
  });

  testWidgets('only PG expands — a scheme row has no expander', (tester) async {
    await pumpCategory(
      tester,
      partsLine(grow: [unit('Basket 1', scheme: 'Basket 1', sold: 5, target: 40)]),
    );

    expect(find.byIcon(Icons.expand_more), findsNothing);
    expect(find.text('PG'), findsNothing);
  });

  testWidgets('opportunities are peer-spend products, not units or reasons',
      (tester) async {
    await pumpCategory(
      tester,
      partsLine(newOpportunity: [
        product('14401AAD00099S', 'CAM CHAIN', amount: 241000, qty: 2491, peers: 36),
        product('33K111S', 'PISTON RING KIT', amount: 95000, qty: 229, peers: 24),
      ]),
    );
    await scrollDown(tester);

    expect(find.text('CAM CHAIN'), findsOneWidget);
    // Ranked and captioned by what peers spent, which is what ordered the list.
    expect(find.text('Top 2 by peer spend, 6 months'), findsOneWidget);
    expect(find.text('₹2,41,000'), findsOneWidget);
    expect(find.text('14401AAD00099S · 36 dealers'), findsOneWidget);
    expect(find.text('2,491 qty'), findsOneWidget);

    // A product answers to no target, so nothing here expands or shows one.
    expect(find.byIcon(Icons.expand_more), findsNothing);
    expect(find.textContaining('target '), findsNothing);
    // The placeholder reason buckets don't apply to a category with real data.
    expect(find.text('Never stocked'), findsNothing);
  });

  testWidgets('a category the API has no detail for says so, invents nothing',
      (tester) async {
    // Tyres carries a real money target but no schemes and no peer comparison.
    const line = CategoryLine(category: 'Tyres', sales: 0, target: 12000);
    await pumpCategory(tester, line);

    // The real target still shows on the summary.
    expect(find.text('₹12,000'), findsOneWidget);

    await scrollDown(tester);
    expect(find.text('No targets'), findsOneWidget);
    expect(find.textContaining("Peer comparison isn't computed for tyres"),
        findsOneWidget);
  });

  testWidgets('a parts category with no peer gap says so', (tester) async {
    await pumpCategory(tester, partsLine());

    // 84,200 of 110,000 — one decimal, since it isn't a whole percent.
    expect(find.text('76.5%'), findsOneWidget);

    await scrollDown(tester);
    expect(find.textContaining('is missing from this dealer'), findsOneWidget);
  });
}

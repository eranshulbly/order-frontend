import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_frontend/core/theme.dart';
import 'package:order_frontend/models/models.dart';
import 'package:order_frontend/screens/cadila_order_flow.dart';
import 'package:order_frontend/state/cached_providers.dart';
import 'package:order_frontend/state/repositories.dart';

const _dealer = Dealer(dealerId: 1, name: 'Rathi Medical Agency', status: 'active');

const _tablet = Sku(
  skuCode: 'TBA485S',
  name: 'ACENEXT MR TAB',
  isActive: true,
  priceUom: 'STRIP',
  mrp: 65.48,
  rate: 41.90,
  orderUnits: [
    OrderUnit(code: 'BOX', label: '20X10T', qtyInPriceUom: 20),
    OrderUnit(code: 'CASE', qtyInPriceUom: 800),
  ],
);

class _FakeSkus extends SkusNotifier {
  _FakeSkus(this.skus);
  final List<Sku> skus;
  @override
  Future<List<Sku>> build() async => skus;
}

class _FakeDealers extends DealersNotifier {
  @override
  Future<List<Dealer>> build() async => const <Dealer>[_dealer];
}

class _FakeCategories extends CategoriesNotifier {
  @override
  Future<List<Category>> build() async => const <Category>[];
}

Future<void> pump(WidgetTester tester) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        skusProvider.overrideWith(() => _FakeSkus(const [_tablet])),
        dealersProvider.overrideWith(_FakeDealers.new),
        categoriesProvider.overrideWith(_FakeCategories.new),
      ],
      child: MaterialApp(
        theme: AppTheme.build(),
        home: const CadilaOrderFlow(presetDealer: _dealer),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Add one BOX and move to the cart & pricing step.
Future<void> addOneAndOpenCart(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.add).first); // + on the first pack (BOX)
  await tester.pumpAndSettle();
  await tester.tap(find.text('Go to cart · price it'));
  await tester.pumpAndSettle();
}

/// The margin currently shown in the per-line field.
String lineMarginText(WidgetTester tester) {
  final field = tester.widget<TextField>(
    find.descendant(
      of: find.byType(TextField),
      matching: find.byType(TextField),
    ).first,
  );
  return field.controller?.text ?? '';
}

void main() {
  testWidgets('tapping an order-margin preset applies on the FIRST tap',
      (tester) async {
    await pump(tester);
    await addOneAndOpenCart(tester);

    // Default margin is 10%: net rate = 41.90 * 1.10 = 46.09.
    expect(find.textContaining('46.09'), findsOneWidget,
        reason: 'cart should open at the 10% default');

    // One tap on the 12% preset. Net rate should become 41.90 * 1.12 = 46.93.
    await tester.tap(find.text('12%'));
    await tester.pumpAndSettle();

    expect(find.textContaining('46.93'), findsOneWidget,
        reason: '12% should apply on the first tap');
    expect(find.textContaining('46.09'), findsNothing,
        reason: 'the 10% rate should be gone after one tap');
  });

  testWidgets('preset applies on first tap even with a margin field focused',
      (tester) async {
    await pump(tester);
    await addOneAndOpenCart(tester);

    // Focus the per-line margin field first (opens the keyboard on a device).
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('12%'));
    await tester.pumpAndSettle();

    expect(find.textContaining('46.93'), findsOneWidget,
        reason: '12% should apply on the first tap, focus or not');
  });

  testWidgets('order preset overrides a per-line margin on the first tap',
      (tester) async {
    await pump(tester);
    await addOneAndOpenCart(tester);

    // Give the line its own margin first: type 6 into the per-line field.
    await tester.enterText(find.byType(TextField).first, '6');
    await tester.pumpAndSettle();
    // 41.90 * 1.06 = 44.41
    expect(find.textContaining('44.41'), findsOneWidget);

    // Now the order-wide 12% — one tap should clear the override and re-price.
    await tester.tap(find.text('12%'));
    await tester.pumpAndSettle();
    expect(find.textContaining('46.93'), findsOneWidget,
        reason: 'the order preset should win on the first tap');
  });

  testWidgets('switching from one preset to another applies on the first tap',
      (tester) async {
    await pump(tester);
    await addOneAndOpenCart(tester);

    await tester.tap(find.text('6%'));
    await tester.pumpAndSettle();
    expect(find.textContaining('44.41'), findsOneWidget); // 41.90 * 1.06

    await tester.tap(find.text('12%'));
    await tester.pumpAndSettle();
    expect(find.textContaining('46.93'), findsOneWidget, // 41.90 * 1.12
        reason: 'the second preset should apply on its first tap');
  });

  testWidgets('a typed custom margin, then a preset, applies on the first tap',
      (tester) async {
    await pump(tester);
    await addOneAndOpenCart(tester);

    // Type a custom order margin in the "Set" field.
    await tester.enterText(find.widgetWithText(TextFormField, 'Set').first, '15');
    await tester.pumpAndSettle();
    expect(find.textContaining('48.18'), findsOneWidget); // 41.90 * 1.15

    await tester.tap(find.text('8%'));
    await tester.pumpAndSettle();
    expect(find.textContaining('45.25'), findsOneWidget, // 41.90 * 1.08
        reason: 'the preset should replace the custom value on the first tap');
  });
}

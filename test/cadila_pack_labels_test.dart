import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_frontend/core/theme.dart';
import 'package:order_frontend/models/models.dart';
import 'package:order_frontend/screens/cadila_order_flow.dart';
import 'package:order_frontend/state/cached_providers.dart';
import 'package:order_frontend/state/repositories.dart';

/// How a pack is described on the product card.
///
/// The supplier's own wording ('20X10T') is a packing code, not information: it
/// means twenty strips of ten tablets, which is precisely the decoding the ladder
/// already does. So the card states the content in the unit the product is sold
/// in instead, and these tests pin that phrasing.

const _dealer = Dealer(
  dealerId: 1,
  name: 'Rathi Medical Agency',
  status: 'active',
);

/// A tablet: the box holds twenty strips, so the count is what matters.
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

/// A syrup: the box holds exactly one bottle, so the SIZE is what matters and the
/// label carries it. "1 BOX = 1 bottle" would be true and useless.
const _syrup = Sku(
  skuCode: 'LQA45AM',
  name: 'ADD APP SYRUP',
  isActive: true,
  priceUom: 'BOTTLE',
  mrp: 105,
  rate: 68.25,
  orderUnits: [
    OrderUnit(code: 'BOX', label: '200 ML', qtyInPriceUom: 1),
    OrderUnit(code: 'CASE', qtyInPriceUom: 60),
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

Future<void> pumpCatalog(WidgetTester tester, List<Sku> skus) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        skusProvider.overrideWith(() => _FakeSkus(skus)),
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

void main() {
  testWidgets('a pack of many states how many, in the selling unit',
      (tester) async {
    await pumpCatalog(tester, [_tablet]);

    expect(find.text('1 BOX = 20 strips'), findsOneWidget);
    expect(find.text('1 CASE = 800 strips'), findsOneWidget);

    // The supplier's packing code is not shown anywhere.
    expect(find.textContaining('20X10T'), findsNothing);
  });

  testWidgets('a pack of one states its size, which the label carries',
      (tester) async {
    await pumpCatalog(tester, [_syrup]);

    expect(find.text('1 BOX = 200 ML'), findsOneWidget);
    expect(find.text('1 CASE = 60 bottles'), findsOneWidget);

    // "1 bottle" would be the literal truth and tell a rep nothing.
    expect(find.text('1 BOX = 1 bottle'), findsNothing);
  });

  testWidgets('the product string is not shown on the card', (tester) async {
    await pumpCatalog(tester, [_tablet]);

    expect(find.text('ACENEXT MR TAB'), findsOneWidget);
    expect(find.textContaining('TBA485S'), findsNothing);
  });

  testWidgets('the unit reads as a word, not an identifier', (tester) async {
    await pumpCatalog(tester, [_tablet]);

    // price_uom arrives upper case from the ladder; printed raw it shouts and
    // pluralises into 'STRIPs'.
    expect(find.textContaining('STRIPs'), findsNothing);
    expect(find.textContaining('/ strip'), findsOneWidget);
  });
}

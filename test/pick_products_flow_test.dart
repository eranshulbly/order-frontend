import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_frontend/core/theme.dart';
import 'package:order_frontend/models/models.dart';
import 'package:order_frontend/screens/cadila_order_flow.dart';
import 'package:order_frontend/screens/create_order_flow.dart';
import 'package:order_frontend/screens/pick_products_flow.dart';
import 'package:order_frontend/state/cached_providers.dart';
import 'package:order_frontend/state/repositories.dart';

/// Which order flow opens, and — the part that actually broke — what happens while
/// the company grant is still loading.
///
/// The original dispatch read the grant once, at tap time. On the check-in path
/// nothing had ever subscribed to companiesProvider, so the read always came back
/// empty and a pack-and-price rep silently got the standard flow. Nothing threw;
/// the wrong screen just opened, and a quantity meant to be cases was captured as
/// strips. These tests pin the waiting behaviour, not just the happy path.

const _cadila = Company(
  companyId: 3,
  name: 'Cadila',
  orderFlowMode: 'packs_priced',
);

const _hero = Company(companyId: 1, name: 'Hero');

class _FakeDealers extends DealersNotifier {
  @override
  Future<List<Dealer>> build() async => const <Dealer>[];
}

class _FakeSkus extends SkusNotifier {
  @override
  Future<List<Sku>> build() async => const <Sku>[];
}

class _FakeCategories extends CategoriesNotifier {
  @override
  Future<List<Category>> build() async => const <Category>[];
}

Future<void> pumpFlow(
  WidgetTester tester, {
  required Future<List<Company>> companies,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        companiesProvider.overrideWith((ref) => companies),
        dealersProvider.overrideWith(_FakeDealers.new),
        skusProvider.overrideWith(_FakeSkus.new),
        categoriesProvider.overrideWith(_FakeCategories.new),
      ],
      child: MaterialApp(theme: AppTheme.build(), home: const PickProductsFlow()),
    ),
  );
}

void main() {
  testWidgets('a packs_priced company opens the pack-and-price flow',
      (tester) async {
    await pumpFlow(tester,
        companies: Future.value([_cadila]));
    await tester.pumpAndSettle();

    expect(find.byType(CadilaOrderFlow), findsOneWidget);
    expect(find.byType(CreateOrderFlow), findsNothing);
  });

  testWidgets('a standard company opens the original flow, unchanged',
      (tester) async {
    await pumpFlow(tester,
        companies: Future.value([_hero]));
    // Not pumpAndSettle: CreateOrderFlow.initState warms up the location
    // service, leaving a 20s geolocator timeout timer that never settles
    // under the test clock. Pump past it so no timer is left pending.
    await tester.pump();
    await tester.pump(const Duration(seconds: 21));

    expect(find.byType(CreateOrderFlow), findsOneWidget);
    expect(find.byType(CadilaOrderFlow), findsNothing);
  });

  testWidgets('while the grant is loading it waits, and opens NEITHER flow',
      (tester) async {
    // The regression. A pending grant must not resolve to "standard" by default —
    // that is exactly how a Cadila rep ended up in the wrong screen.
    final never = Completer<List<Company>>();
    await pumpFlow(tester,
        companies: never.future);
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(CreateOrderFlow), findsNothing);
    expect(find.byType(CadilaOrderFlow), findsNothing);
  });

  testWidgets('the right flow opens once a slow grant finally arrives',
      (tester) async {
    final late = Completer<List<Company>>();
    await pumpFlow(tester,
        companies: late.future);
    await tester.pump();
    expect(find.byType(CadilaOrderFlow), findsNothing);

    late.complete([_cadila]);
    await tester.pumpAndSettle();

    expect(find.byType(CadilaOrderFlow), findsOneWidget);
  });

  testWidgets('several grants keep the default flow rather than guessing',
      (tester) async {
    await pumpFlow(tester,
        companies: Future.value([_hero, _cadila]));
    await tester.pump();
    await tester.pump(const Duration(seconds: 21));

    expect(find.byType(CreateOrderFlow), findsOneWidget);
    expect(find.byType(CadilaOrderFlow), findsNothing);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_frontend/core/theme.dart';
import 'package:order_frontend/models/models.dart';
import 'package:order_frontend/widgets/analytics.dart';
import 'package:order_frontend/widgets/paper.dart';

/// The check-in home's month card. It has two shapes, and which one it draws is
/// the company's to decide: one measures the month against a target, the other
/// has no target to measure against and must not imply one.

Future<void> pumpCard(WidgetTester tester, SalesSummary summary) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(),
      home: Scaffold(
        body: AchievementCard(title: 'My sales this month', summary: summary),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a company with targets shows the achievement against them',
      (tester) async {
    await pumpCard(
      tester,
      SalesSummary(
        month: 'August 2026',
        sales: 680000,
        target: 1000000,
        pct: 68,
        dataThrough: DateTime(2026, 8, 3),
      ),
    );

    expect(find.text('68%'), findsOneWidget);
    expect(find.text('Sales'), findsOneWidget);
    expect(find.text('Target'), findsOneWidget);
    expect(find.text('₹10,00,000'), findsOneWidget);
  });

  testWidgets('a company with no targets states the total and nothing else',
      (tester) async {
    await pumpCard(
      tester,
      SalesSummary(
        month: 'August 2026',
        sales: 680000,
        target: 0,
        hasTargets: false,
        dataThrough: DateTime(2026, 8, 3),
      ),
    );

    expect(find.text('MY SALES THIS MONTH · AUGUST 2026'), findsOneWidget);
    expect(find.text('₹6,80,000'), findsOneWidget);

    // No denominator, and no placeholder standing in for one — an em dash where
    // the percentage goes reads as a figure that failed to load.
    expect(find.text('Target'), findsNothing);
    expect(find.text('No target set'), findsNothing);
    expect(find.text('—'), findsNothing);
    expect(find.byType(TrackBar), findsNothing);
  });
}

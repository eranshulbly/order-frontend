import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_frontend/core/theme.dart';
import 'package:order_frontend/models/models.dart';
import 'package:order_frontend/widgets/analytics.dart';

/// The check-in home's month card: the exec's invoiced total for the month, and
/// nothing implying a target to measure it against.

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
  testWidgets('states the invoiced total and nothing else', (tester) async {
    await pumpCard(
      tester,
      SalesSummary(
        month: 'August 2026',
        sales: 680000,
        dataThrough: DateTime(2026, 8, 3),
      ),
    );

    expect(find.text('MY SALES THIS MONTH · AUGUST 2026'), findsOneWidget);
    expect(find.text('₹6,80,000'), findsOneWidget);

    // No target, no denominator, no placeholder — there is nothing to measure
    // the total against.
    expect(find.text('Target'), findsNothing);
    expect(find.text('No target set'), findsNothing);
    expect(find.text('—'), findsNothing);
  });
}

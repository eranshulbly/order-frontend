import 'package:flutter_test/flutter_test.dart';
import 'package:wms_v2_frontend/models/models.dart';
import 'package:wms_v2_frontend/widgets/analytics.dart';

/// A part in [group] (with that group's shared target figures) under [scheme].
PartSuggestion part(
  String code, {
  required String group,
  String? scheme,
  double sold = 0,
  double target = 0,
  double last6m = 0,
}) =>
    PartSuggestion(
      itemCode: code,
      partGroup: group,
      scheme: scheme,
      groupSold: sold,
      groupTarget: target,
      groupGap: target - sold,
      groupLast6m: last6m,
    );

void main() {
  test('scheme PG cards by part group, one card each', () {
    final groups = groupSuggestions([
      part('a', group: 'Clutch', scheme: 'PG', sold: 2, target: 10),
      part('b', group: 'Clutch', scheme: 'PG', sold: 2, target: 10),
      part('c', group: 'Spark Plug', scheme: 'PG', sold: 1, target: 4),
    ]);

    expect(groups.map((g) => g.name), ['Clutch', 'Spark Plug']);
    // Two parts share one group: the target counts ONCE, not twice.
    expect(groups[0].groupTarget, 10);
    expect(groups[0].groupSold, 2);
    expect(groups[0].parts.length, 2);
    expect(groups[0].partGroupCount, 1);
  });

  test('non-PG scheme merges its part groups into a single card', () {
    final groups = groupSuggestions([
      part('a', group: 'Ball Bearing', scheme: 'Basket 1', sold: 3, target: 10),
      part('b', group: 'Ball Bearing', scheme: 'Basket 1', sold: 3, target: 10),
      part('c', group: 'Belt', scheme: 'Basket 1', sold: 5, target: 20),
    ]);

    expect(groups.length, 1);
    expect(groups.single.name, 'Basket 1');
    expect(groups.single.partGroupCount, 2);
    // Summed over DISTINCT part groups: 10 + 20, not 10 + 10 + 20.
    expect(groups.single.groupTarget, 30);
    expect(groups.single.groupSold, 8);
    expect(groups.single.groupGap, 22);
    expect(groups.single.parts.length, 3);
  });

  test('pct is recomputed from card totals', () {
    final g = groupSuggestions([
      part('a', group: 'Ball Bearing', scheme: 'Basket 1', sold: 5, target: 10),
      part('b', group: 'Belt', scheme: 'Basket 1', sold: 5, target: 30),
    ]).single;
    expect(g.groupPct, 25.0); // 10 / 40
  });

  test('zero target yields null pct rather than dividing by zero', () {
    final g = groupSuggestions([
      part('a', group: 'Belt', scheme: 'Basket 1', sold: 0, target: 0),
    ]).single;
    expect(g.groupPct, isNull);
  });

  test('PG and non-PG schemes coexist, API order preserved', () {
    final groups = groupSuggestions([
      part('a', group: 'Ball Bearing', scheme: 'Basket 1', sold: 1, target: 9),
      part('b', group: 'Clutch', scheme: 'PG', sold: 2, target: 8),
      part('c', group: 'Belt', scheme: 'Basket 1', sold: 1, target: 5),
    ]);
    // Basket 1 keeps first-appearance position even though 'c' arrives last.
    expect(groups.map((g) => g.name), ['Basket 1', 'Clutch']);
    expect(groups[0].groupTarget, 14);
  });

  test('missing scheme falls back to part-group carding', () {
    final groups = groupSuggestions([
      part('a', group: 'Clutch', sold: 1, target: 5),
      part('b', group: 'Clutch', scheme: '  ', sold: 1, target: 5),
    ]);
    expect(groups.single.name, 'Clutch');
    expect(groups.single.groupTarget, 5);
  });

  test('null part group and null scheme land in one Other parts card', () {
    final groups = groupSuggestions([
      PartSuggestion(
          itemCode: 'x', groupSold: 0, groupTarget: 3, groupGap: 3),
    ]);
    expect(groups.single.name, 'Other parts');
  });

  test('scheme match is case insensitive for PG', () {
    final groups = groupSuggestions([
      part('a', group: 'Clutch', scheme: 'pg', sold: 1, target: 5),
    ]);
    expect(groups.single.name, 'Clutch');
  });
}

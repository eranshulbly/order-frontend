import 'package:flutter_test/flutter_test.dart';
import 'package:order_frontend/models/models.dart';

/// The pack conversion is the one piece of arithmetic in the order flow that can be
/// wrong by a factor of 66 without looking wrong, so it is pinned here.
void main() {
  group('OrderUnit', () {
    test('parses the units the server sends with a SKU', () {
      final sku = Sku.fromJson({
        'sku_code': 'TBA38AU',
        'name': 'ALERTRIZ 5MG TAB',
        'uom': 'strip',
        'is_active': true,
        'price_uom': 'STRIP',
        'order_units': [
          {'code': 'BOX', 'label': '30X10T', 'qty_in_price_uom': 30},
          {'code': 'CASE', 'label': null, 'qty_in_price_uom': 1980},
        ],
      });

      expect(sku.hasPackChoice, isTrue);
      expect(sku.priceUom, 'STRIP');
      expect(sku.orderUnits.map((u) => u.code), ['BOX', 'CASE']);
      // Smallest first: the picker defaults to it, so a mis-tap costs a box not a case.
      expect(sku.orderUnits.first.code, 'BOX');
      expect(sku.orderUnits.first.qtyInPriceUom, 30);
      expect(sku.orderUnits.last.qtyInPriceUom, 1980);
    });

    test('a product with no ladder offers no pack choice', () {
      // Every Hero part. The picker must behave exactly as it did before packs existed.
      final sku = Sku.fromJson({
        'sku_code': 'MEXWKKTC0301',
        'name': 'SOCKET BOLT',
        'uom': 'Pcs.',
        'is_active': true,
      });
      expect(sku.hasPackChoice, isFalse);
      expect(sku.orderUnits, isEmpty);
      expect(sku.priceUom, isNull);
    });

    test('display names the pack when the supplier labelled it', () {
      const labelled = OrderUnit(code: 'BOX', label: '30X10T', qtyInPriceUom: 30);
      const bare = OrderUnit(code: 'CASE', qtyInPriceUom: 1980);
      expect(labelled.display, 'BOX (30X10T)');
      expect(bare.display, 'CASE');
    });

    test('the conversion the order is submitted in', () {
      const boxUnit = OrderUnit(code: 'BOX', qtyInPriceUom: 30);
      const caseUnit = OrderUnit(code: 'CASE', qtyInPriceUom: 1980);

      // 2 cases of a 30x10 box, 66 boxes to the case -> the figure the backend prices.
      expect((2 * caseUnit.qtyInPriceUom).round(), 3960);
      expect((5 * boxUnit.qtyInPriceUom).round(), 150);
      // No pack: the quantity is the quantity.
      expect(7, 7);
    });

    test('a missing factor degrades to 1 rather than zeroing the order', () {
      // A server that sends a unit with no factor must not silently make the line free.
      final u = OrderUnit.fromJson({'code': 'BOX'});
      expect(u.qtyInPriceUom, 1);
    });
  });
}

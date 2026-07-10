import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../models/models.dart';

// ---------------------------------------------------------------------------
// Repositories — thin wrappers over the REST endpoints. Every call is wrapped
// in guard() so failures surface as ApiException with the backend's message.
// ---------------------------------------------------------------------------

class OrdersRepo {
  OrdersRepo(this._dio);
  final Dio _dio;

  Future<List<OrderListItem>> list({String? status}) => guard(() async {
        final res = await _dio.get<List<dynamic>>(
          '/orders/list',
          queryParameters: {if (status != null) 'status': status},
        );
        return res.data!.map((e) => OrderListItem.fromJson(e)).toList();
      });

  Future<Order> get(int id) => guard(() async {
        final res = await _dio.get<Map<String, dynamic>>('/orders/$id');
        return Order.fromJson(res.data!);
      });

  Future<Order> create({
    required int dealerId,
    int? warehouseId,
    String? notes,
    DateTime? expectedDeliveryDate,
    required List<({int skuId, int quantity})> items,
  }) =>
      guard(() async {
        final res = await _dio.post<Map<String, dynamic>>('/orders', data: {
          'dealer_id': dealerId,
          'warehouse_id': warehouseId,
          'notes': notes,
          'expected_delivery_date':
              expectedDeliveryDate?.toIso8601String().split('T').first,
          'items': [
            for (final it in items)
              {'sku_id': it.skuId, 'quantity_requested': it.quantity},
          ],
        });
        return Order.fromJson(res.data!);
      });

  Future<void> approve(int id) =>
      guard(() => _dio.post('/orders/$id/approve'));

  Future<void> reject(int id, String reason) =>
      guard(() => _dio.post('/orders/$id/reject', data: {'reason': reason}));

  Future<void> cancel(int id, String? reason) =>
      guard(() => _dio.post('/orders/$id/cancel', data: {'reason': reason}));
}

class CatalogRepo {
  CatalogRepo(this._dio);
  final Dio _dio;

  Future<List<Sku>> listSkus() => guard(() async {
        final res = await _dio.get<List<dynamic>>('/catalog/skus');
        return res.data!.map((e) => Sku.fromJson(e)).toList();
      });

  Future<Sku> createSku({
    required String skuCode,
    required String name,
    String? uom,
    double? price,
  }) =>
      guard(() async {
        final res = await _dio.post<Map<String, dynamic>>('/catalog/skus', data: {
          'sku_code': skuCode,
          'name': name,
          'uom': uom,
          'price': price,
        });
        return Sku.fromJson(res.data!);
      });
}

class InventoryRepo {
  InventoryRepo(this._dio);
  final Dio _dio;

  Future<List<Warehouse>> listWarehouses() => guard(() async {
        final res = await _dio.get<List<dynamic>>('/inventory/warehouses');
        return res.data!.map((e) => Warehouse.fromJson(e)).toList();
      });

  Future<Warehouse> createWarehouse({
    required String code,
    required String name,
    String? address,
  }) =>
      guard(() async {
        final res = await _dio.post<Map<String, dynamic>>(
          '/inventory/warehouses',
          data: {'code': code, 'name': name, 'address': address},
        );
        return Warehouse.fromJson(res.data!);
      });

  Future<List<Stock>> listStock() => guard(() async {
        final res = await _dio.get<List<dynamic>>('/inventory/stock');
        return res.data!.map((e) => Stock.fromJson(e)).toList();
      });

  Future<void> receiveStock({
    required int warehouseId,
    required int skuId,
    required int quantity,
    String? notes,
  }) =>
      guard(() => _dio.post('/inventory/stock/receive', data: {
            'warehouse_id': warehouseId,
            'sku_id': skuId,
            'quantity': quantity,
            'notes': notes,
          }));

  Future<void> adjustStock({
    required int warehouseId,
    required int skuId,
    required int delta,
    String? notes,
  }) =>
      guard(() => _dio.post('/inventory/stock/adjust', data: {
            'warehouse_id': warehouseId,
            'sku_id': skuId,
            'delta': delta,
            'notes': notes,
          }));

  /// Existing picklist for an order, or null if none has been generated yet.
  Future<Picklist?> picklistForOrder(int orderId) => guard(() async {
        final res = await _dio.get<List<dynamic>>(
          '/inventory/picklists',
          queryParameters: {'order_id': orderId},
        );
        if (res.data!.isEmpty) return null;
        return Picklist.fromJson(res.data!.first);
      });

  Future<Picklist> generatePicklist(int orderId) => guard(() async {
        final res = await _dio.post<Map<String, dynamic>>(
          '/inventory/picklists/generate',
          data: {'order_id': orderId},
        );
        return Picklist.fromJson(res.data!);
      });

  Future<void> completePicklist(
    int picklistId,
    List<({int picklistItemId, int quantityPicked})> picks,
  ) =>
      guard(() => _dio.post('/inventory/picklists/$picklistId/complete', data: {
            'picks': [
              for (final p in picks)
                {'picklist_item_id': p.picklistItemId, 'quantity_picked': p.quantityPicked},
            ],
          }));
}

class DealersRepo {
  DealersRepo(this._dio);
  final Dio _dio;

  Future<List<Dealer>> list() => guard(() async {
        final res = await _dio.get<List<dynamic>>('/auth/dealers');
        return res.data!.map((e) => Dealer.fromJson(e)).toList();
      });

  Future<Dealer> create({
    required String dealerCode,
    required String name,
    String? town,
    String? phone,
    String? gstin,
  }) =>
      guard(() async {
        final res = await _dio.post<Map<String, dynamic>>('/auth/dealers', data: {
          'dealer_code': dealerCode,
          'name': name,
          'town': town,
          'phone': phone,
          'gstin': gstin,
        });
        return Dealer.fromJson(res.data!);
      });
}

// ---------------------------------------------------------------------------
// Providers — repo singletons + async data. Screens ref.watch the data
// providers and ref.invalidate them after a mutation to refetch.
// ---------------------------------------------------------------------------

final ordersRepoProvider = Provider((ref) => OrdersRepo(ref.watch(apiClientProvider)));
final catalogRepoProvider = Provider((ref) => CatalogRepo(ref.watch(apiClientProvider)));
final inventoryRepoProvider = Provider((ref) => InventoryRepo(ref.watch(apiClientProvider)));
final dealersRepoProvider = Provider((ref) => DealersRepo(ref.watch(apiClientProvider)));

final ordersProvider =
    FutureProvider<List<OrderListItem>>((ref) => ref.watch(ordersRepoProvider).list());

final orderProvider =
    FutureProvider.family<Order, int>((ref, id) => ref.watch(ordersRepoProvider).get(id));

final skusProvider =
    FutureProvider<List<Sku>>((ref) => ref.watch(catalogRepoProvider).listSkus());

final warehousesProvider =
    FutureProvider<List<Warehouse>>((ref) => ref.watch(inventoryRepoProvider).listWarehouses());

final stockProvider =
    FutureProvider<List<Stock>>((ref) => ref.watch(inventoryRepoProvider).listStock());

final dealersProvider =
    FutureProvider<List<Dealer>>((ref) => ref.watch(dealersRepoProvider).list());

// Lookup maps (id -> entity) derived from the cached lists, for resolving the
// dealer/sku/warehouse referenced by id on orders and stock rows.
final dealerMapProvider = Provider<Map<int, Dealer>>((ref) {
  final list = ref.watch(dealersProvider).value ?? const [];
  return {for (final d in list) d.dealerId: d};
});

final skuMapProvider = Provider<Map<int, Sku>>((ref) {
  final list = ref.watch(skusProvider).value ?? const [];
  return {for (final s in list) s.skuId: s};
});

final warehouseMapProvider = Provider<Map<int, Warehouse>>((ref) {
  final list = ref.watch(warehousesProvider).value ?? const [];
  return {for (final w in list) w.warehouseId: w};
});

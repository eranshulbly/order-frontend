import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/network_policy.dart';
import '../models/models.dart';
import 'auth.dart';
// Imported as well as re-exported: an export does not bring the names into this
// library's own scope, and the lookup maps below read them.
import 'cached_providers.dart';
import 'json_cache.dart';

// Catalog, dealer and category providers are cache-backed; see cached_providers.dart.
// The notifier types come along so tests can substitute them — overriding an
// AsyncNotifierProvider needs the class, not just a value.
export 'cached_providers.dart'
    show
        skusProvider,
        dealersProvider,
        categoriesProvider,
        catalogAgeProvider,
        catalogIsStaleProvider,
        clearUserScopedCache,
        SkusNotifier,
        DealersNotifier,
        CategoriesNotifier;

// ---------------------------------------------------------------------------
// Repositories — thin wrappers over the REST endpoints. Every call is wrapped
// in guard() so failures surface as ApiException with the backend's message.
// ---------------------------------------------------------------------------

/// Header carrying the idempotency key. The server records it against the
/// response, so an attempt whose reply was lost replays rather than re-executes —
/// which is what makes the outbox's automatic retries safe instead of a machine
/// for producing duplicate orders.
Options? _idem(String? key) =>
    key == null ? null : Options(headers: {'Idempotency-Key': key});

/// Options for a write that carries a file.
///
/// Tagged as an upload so the policy interceptor lifts the wall-clock send
/// deadline: a photo climbing a 40kbps uplink takes minutes, and a 30-second
/// ceiling guarantees it can never land however many times it is retried.
Options _upload(String? key) => Options(
      headers: key == null ? null : {'Idempotency-Key': key},
    ).classified(RequestClass.upload);

class OrdersRepo {
  OrdersRepo(this._dio);
  final Dio _dio;

  Future<List<OrderListItem>> list({
    String? status,
    int? dealerId,
    int? warehouseId,
    String? skuCode,
    DateTime? dateFrom,
    DateTime? dateTo,
    int? companyId,
    int? createdBy,
    /// The endpoint's own default is 50. Stated explicitly so the page size is
    /// visible at the call site rather than being a property of the server, and
    /// so it can be lowered for a field build without a deploy.
    int limit = 50,
    int offset = 0,
  }) =>
      guard(() async {
        String d(DateTime x) => x.toIso8601String().split('T').first;
        final res = await _dio.get<List<dynamic>>(
          '/orders/list',
          queryParameters: {
            'limit': limit,
            'offset': offset,
            'status': ?status,
            'dealer_id': ?dealerId,
            'warehouse_id': ?warehouseId,
            'sku_code': ?skuCode,
            'date_from': ?(dateFrom == null ? null : d(dateFrom)),
            'date_to': ?(dateTo == null ? null : d(dateTo)),
            'company_id': ?companyId,
            'created_by': ?createdBy,
          },
        );
        return res.data!.map((e) => OrderListItem.fromJson(e)).toList();
      });

  Future<Order> get(int id) => guard(() async {
        final res = await _dio.get<Map<String, dynamic>>('/orders/$id');
        return Order.fromJson(res.data!);
      });

  Future<FulfillmentPreview> fulfillment(int id) => guard(() async {
        final res = await _dio.get<Map<String, dynamic>>('/orders/$id/fulfillment');
        return FulfillmentPreview.fromJson(res.data!);
      });

  /// Raise an order. [latitude]/[longitude] are where the rep was standing and
  /// are mandatory — the API rejects the order without them (422).
  Future<Order> create({
    required int dealerId,
    required double latitude,
    required double longitude,
    double? accuracyM,
    int? warehouseId,
    String? notes,
    DateTime? expectedDeliveryDate,
    String? idempotencyKey,
    /// Where the fix came from, how old it was, and whether the OS flagged it as
    /// mocked. Sent so the server can tell a live reading from a cached one —
    /// which it previously could not, on any order ever raised.
    Map<String, dynamic> locationMeta = const {},
    /// `netRate` is the rate agreed with the dealer, per PRICED unit, from a flow
    /// that quotes one. Null everywhere else — the standard flow prices nothing,
    /// and the server records that absence rather than inventing a zero.
    required List<({String skuCode, int quantity, double? netRate})> items,
  }) =>
      guard(() async {
        final res = await _dio.post<Map<String, dynamic>>(
          '/orders',
          options: _idem(idempotencyKey),
          data: {
            'dealer_id': dealerId,
            'warehouse_id': warehouseId,
            'notes': notes,
            'latitude': latitude,
            'longitude': longitude,
            'location_accuracy_m': accuracyM,
            ...locationMeta,
            'expected_delivery_date':
                expectedDeliveryDate?.toIso8601String().split('T').first,
            // `quantity` is already in the product's PRICED unit — the caller converted the
            // rep's "2 cases" with the factor the server sent alongside the SKU. Sending
            // cases would mean every downstream reader (picking, the DMS file, stock) had to
            // know the pack to interpret the number, and one that didn't would be out by 66x.
            'items': [
              for (final it in items)
                {
                  'sku_code': it.skuCode,
                  'quantity_requested': it.quantity,
                  if (it.netRate != null) 'net_rate': it.netRate,
                },
            ],
          },
        );
        return Order.fromJson(res.data!);
      });

  /// Attach the image to a photo order already created by [createFromPhoto].
  ///
  /// The second half of the split: the order exists and the rep already has its
  /// number, so this can take as long as the link needs without anyone waiting on
  /// it. Reuses the same endpoint the back office uses to replace a photo, which
  /// accepts an attachment while the order is still `submitted`.
  Future<Order> attachPhoto(int orderId, String photoPath) => guard(() async {
        final form = FormData.fromMap({
          'photo': await MultipartFile.fromFile(photoPath),
        });
        final res = await _dio.post<Map<String, dynamic>>(
          '/orders/$orderId/photo',
          data: form,
          options: _upload(null),
        );
        return Order.fromJson(res.data!);
      });

  /// Capture a paper order. Creates the order in `submitted` with no line items —
  /// the back office transcribes it later.
  ///
  /// [photoPath] is optional: omitting it creates the order alone, so the image
  /// can follow via [attachPhoto] rather than holding the order hostage to a
  /// multi-minute upload.
  Future<Order> createFromPhoto({
    required int dealerId,
    String? photoPath,
    required double latitude,
    required double longitude,
    double? accuracyM,
    String? notes,
    String? idempotencyKey,
    Map<String, dynamic> locationMeta = const {},
  }) =>
      guard(() async {
        final form = FormData.fromMap({
          'dealer_id': dealerId,
          'latitude': latitude,
          'longitude': longitude,
          'location_accuracy_m': ?accuracyM,
          // Multipart carries everything as strings, so booleans and numbers are
          // stringified here rather than relying on FormData's own coercion.
          for (final e in locationMeta.entries)
            if (e.value != null) e.key: '${e.value}',
          if (notes != null && notes.isNotEmpty) 'notes': notes,
          if (photoPath != null) 'photo': await MultipartFile.fromFile(photoPath),
        });
        final res = await _dio.post<Map<String, dynamic>>(
          '/orders/photo',
          data: form,
          // Only a long transfer when it actually carries the image. Without one
          // this is a kilobyte and should fail fast like any other small write.
          options: photoPath == null
              ? _idem(idempotencyKey)?.classified(RequestClass.interactive)
              : _upload(idempotencyKey),
        );
        return Order.fromJson(res.data!);
      });

  /// Amend an order still awaiting approval. The API refuses (409) once the
  /// order has been approved, rejected or picked. [dealerId] reassigns the
  /// order — used to fix a mis-selected dealer on a captured photo order.
  Future<Order> update(
    int id, {
    List<({String skuCode, int quantity})>? items,
    String? notes,
    int? dealerId,
    String? idempotencyKey,
  }) =>
      guard(() async {
        final res = await _dio.patch<Map<String, dynamic>>(
          '/orders/$id',
          options: _idem(idempotencyKey),
          data: {
            if (items != null)
              'items': [
                for (final it in items)
                  {'sku_code': it.skuCode, 'quantity_requested': it.quantity},
              ],
            'notes': ?notes,
            'dealer_id': ?dealerId,
          },
        );
        return Order.fromJson(res.data!);
      });

  /// Replace the photo on a captured paper order. Allowed only while the order
  /// is still `submitted`, i.e. before approval (the API returns 409 otherwise).
  Future<Order> replacePhoto(int id, String photoPath) => guard(() async {
        final form = FormData.fromMap({
          'photo': await MultipartFile.fromFile(photoPath),
        });
        final res = await _dio.post<Map<String, dynamic>>('/orders/$id/photo', data: form);
        return Order.fromJson(res.data!);
      });

  Future<void> approve(int id) =>
      guard(() => _dio.post('/orders/$id/approve'));

  Future<void> reject(int id, String reason) =>
      guard(() => _dio.post('/orders/$id/reject', data: {'reason': reason}));
}

class CatalogRepo {
  CatalogRepo(this._dio);
  final Dio _dio;

  /// [workingSet] limits the result to parts a rep actually deals with (sold in
  /// the last 6 months, or in this month's target groups) — ~1.8k rows the app
  /// can hold and search locally. [q] searches the whole catalog server-side,
  /// for the long tail outside that set. The endpoint defaults to 100 rows, so
  /// [limit] must be passed explicitly for anything larger.
  /// Fetches the working set, or reports that it has not changed.
  ///
  /// [etag] is whatever the last successful sync returned. When the server agrees
  /// nothing has moved it answers 304 with no body — a couple of hundred bytes
  /// instead of ~480KB — and `skus` comes back null, meaning "keep what you have".
  ///
  /// This is the largest single saving available on a field link: the set only
  /// really turns over when the month's target groups change, but the app was
  /// re-downloading it on every launch.
  Future<({List<Sku>? skus, String? etag})> syncWorkingSet({
    String? etag,
    int limit = 5000,
  }) =>
      guard(() async {
        final res = await _dio.get<List<dynamic>>(
          '/catalog/skus',
          options: Options(
            headers: etag == null ? null : {'If-None-Match': etag},
            // 304 is a success here, not a failure to be thrown.
            validateStatus: (s) => s != null && (s == 304 || (s >= 200 && s < 300)),
          ).classified(RequestClass.sync),
          queryParameters: {
            'active_only': 'true',
            'working_set': 'true',
            'limit': limit,
          },
        );
        final nextEtag = res.headers.value('etag') ?? etag;
        if (res.statusCode == 304) {
          return (skus: null, etag: nextEtag);
        }
        return (
          skus: (res.data ?? const []).map((e) => Sku.fromJson(e)).toList(),
          etag: nextEtag,
        );
      });

  Future<List<Sku>> listSkus({
    bool workingSet = false,
    String? q,
    int limit = 100,
  }) =>
      guard(() async {
        final res = await _dio.get<List<dynamic>>(
          '/catalog/skus',
          // A first sync moves ~480KB; on a field link that legitimately takes
          // minutes, and the interactive timeout would guarantee it never lands.
          options: Options().classified(RequestClass.sync),
          queryParameters: {
          'active_only': 'true',
          'limit': limit,
          if (workingSet) 'working_set': 'true',
          if (q != null && q.isNotEmpty) 'q': q,
        });
        return res.data!.map((e) => Sku.fromJson(e)).toList();
      });

  Future<List<Category>> listCategories() => guard(() async {
        final res = await _dio.get<List<dynamic>>('/catalog/categories');
        return res.data!.map((e) => Category.fromJson(e)).toList();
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

  /// Bin- and batch-level stock rows.
  ///
  /// [limit] must be passed explicitly: the endpoint defaults to 200 rows, and
  /// since callers sum these by SKU to decide "in stock" vs "out of stock", the
  /// default silently answered that question from an arbitrary alphabetical
  /// slice — most parts read as out of stock regardless of the warehouse.
  ///
  /// Rows are per bin *and* batch, so this is far larger than the SKU count. The
  /// right long-term fix is a server-side aggregate (sum on-hand per SKU), which
  /// would also cut the payload by an order of magnitude on a field link; until
  /// that exists, ask for enough rows to be correct.
  Future<List<Stock>> listStock({int limit = 5000}) => guard(() async {
        final res = await _dio.get<List<dynamic>>(
          '/inventory/stock',
          queryParameters: {'limit': limit},
        );
        return res.data!.map((e) => Stock.fromJson(e)).toList();
      });

  Future<void> receiveStock({
    required int warehouseId,
    required String skuCode,
    required int quantity,
    String? notes,
  }) =>
      guard(() => _dio.post('/inventory/stock/receive', data: {
            'warehouse_id': warehouseId,
            'sku_code': skuCode,
            'quantity': quantity,
            'notes': notes,
          }));

  Future<void> adjustStock({
    required int warehouseId,
    required String skuCode,
    required int delta,
    String? notes,
  }) =>
      guard(() => _dio.post('/inventory/stock/adjust', data: {
            'warehouse_id': warehouseId,
            'sku_code': skuCode,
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

  /// Propose a NEW dealer from the field: name + a shopfront photo + the device's
  /// GPS fix. The backend creates it INACTIVE and sends it for admin approval; on
  /// approval it becomes active and joins the rep's book. Returns the new (pending)
  /// dealer's id.
  Future<int> proposeDealer({
    required String name,
    required String photoPath,
    required double latitude,
    required double longitude,
    double? accuracyM,
    String? idempotencyKey,
  }) =>
      guard(() async {
        final form = FormData.fromMap({
          'name': name,
          'latitude': latitude,
          'longitude': longitude,
          'accuracy_m': ?accuracyM,
          'photo': await MultipartFile.fromFile(photoPath),
        });
        final res = await _dio.post<Map<String, dynamic>>(
          '/dealers',
          data: form,
          options: _upload(idempotencyKey),
        );
        return (res.data?['dealer_id'] as num?)?.toInt() ?? 0;
      });

  /// Submit a proof-of-location photo for a dealer with no coordinates on file.
  /// The photo goes to an admin for approval; on approval the coordinates are
  /// written to the dealer and the image is deleted. The API refuses (409) if
  /// the dealer already has a location or a submission already awaits review.
  Future<void> submitLocationPhoto({
    required int dealerId,
    required String photoPath,
    required double latitude,
    required double longitude,
    double? accuracyM,
    String? note,
    String? idempotencyKey,
  }) =>
      guard(() async {
        final form = FormData.fromMap({
          'latitude': latitude,
          'longitude': longitude,
          'accuracy_m': ?accuracyM,
          if (note != null && note.isNotEmpty) 'note': note,
          'photo': await MultipartFile.fromFile(photoPath),
        });
        await _dio.post<Map<String, dynamic>>(
          '/dealers/$dealerId/location-photo',
          data: form,
          options: _upload(idempotencyKey),
        );
      });
}

/// The companies the signed-in user may see. The backend scopes this to their
/// grants, so it doubles as "which companies is this session showing?".
class CompaniesRepo {
  CompaniesRepo(this._dio);
  final Dio _dio;

  Future<List<Company>> list() => guard(() async {
        final res = await _dio.get<List<dynamic>>('/companies');
        return res.data!.map((e) => Company.fromJson(e)).toList();
      });
}

/// User accounts. Admin-only (the API 403s without user:read); used to build the
/// salesperson order filter.
class UsersRepo {
  UsersRepo(this._dio);
  final Dio _dio;

  Future<List<AppUser>> list() => guard(() async {
        final res = await _dio.get<List<dynamic>>('/auth/users');
        return res.data!.map((e) => AppUser.fromJson(e)).toList();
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
final companiesRepoProvider = Provider((ref) => CompaniesRepo(ref.watch(apiClientProvider)));
final usersRepoProvider = Provider((ref) => UsersRepo(ref.watch(apiClientProvider)));

/// Sales analytics for the signed-in salesperson and the dealer they visit.
class AnalyticsRepo {
  AnalyticsRepo(this._dio);
  final Dio _dio;

  /// This month's target achievement for the signed-in sales executive.
  Future<SalesSummary> mySummary() async =>
      SalesSummary.fromJson(await mySummaryJson() as Map<String, dynamic>);

  /// A dealer's month stats plus part suggestions.
  Future<DealerAnalytics> dealer(int dealerId) async =>
      DealerAnalytics.fromJson(await dealerJson(dealerId) as Map<String, dynamic>);

  // The raw-JSON variants exist so [cachedRead] can store exactly what the server
  // sent and parse it identically whether it came from the network or from disk.
  // Caching parsed objects instead would need a second serialiser per model, and
  // the two would drift.

  Future<Object> mySummaryJson() => guard(() async {
        final res = await _dio.get<Map<String, dynamic>>('/analytics/my-summary');
        return res.data!;
      });

  Future<Object> dealerJson(int dealerId) => guard(() async {
        final res =
            await _dio.get<Map<String, dynamic>>('/analytics/dealer/$dealerId');
        return res.data!;
      });
}

final analyticsRepoProvider = Provider((ref) => AnalyticsRepo(ref.watch(apiClientProvider)));

/// The signed-in exec's month target achievement (check-in home).
///
/// Cached: this is the first thing on the check-in screen, and a rep who cannot
/// see their own numbers because the shop has no signal is being told nothing
/// useful. Last month-to-date is close enough to act on.
final mySummaryProvider = FutureProvider<SalesSummary>((ref) async {
  final cache = await ref.watch(jsonCacheProvider.future);
  return cachedRead(
    cache: cache,
    key: 'analytics.my_summary',
    fetch: () => ref.read(analyticsRepoProvider).mySummaryJson(),
    parse: (j) => SalesSummary.fromJson(j as Map<String, dynamic>),
  );
});

/// A dealer's month stats + suggestions (dealer session).
///
/// Cached per dealer. The suggestions in particular are what a rep opens this
/// screen for while standing at the counter.
final dealerAnalyticsProvider =
    FutureProvider.family<DealerAnalytics, int>((ref, dealerId) async {
  final cache = await ref.watch(jsonCacheProvider.future);
  return cachedRead(
    cache: cache,
    key: 'analytics.dealer.$dealerId',
    fetch: () => ref.read(analyticsRepoProvider).dealerJson(dealerId),
    parse: (j) => DealerAnalytics.fromJson(j as Map<String, dynamic>),
  );
});

// Unfiltered — used by the Overview dashboard.
final ordersProvider =
    FutureProvider<List<OrderListItem>>((ref) => ref.watch(ordersRepoProvider).list());

final orderProvider =
    FutureProvider.family<Order, int>((ref, id) => ref.watch(ordersRepoProvider).get(id));

final orderFulfillmentProvider = FutureProvider.family<FulfillmentPreview, int>(
    (ref, id) => ref.watch(ordersRepoProvider).fulfillment(id));

/// Active filter selections for the Orders page.
class OrderFilters {
  final String? status;
  final int? dealerId;
  final int? warehouseId;
  final String? skuCode;
  final DateTime? from;
  final DateTime? to;
  final int? companyId; // admin: filter to one company
  final int? createdBy; // admin: filter to one salesperson

  const OrderFilters({
    this.status,
    this.dealerId,
    this.warehouseId,
    this.skuCode,
    this.from,
    this.to,
    this.companyId,
    this.createdBy,
  });

  bool get isEmpty =>
      status == null &&
      dealerId == null &&
      warehouseId == null &&
      skuCode == null &&
      from == null &&
      to == null &&
      companyId == null &&
      createdBy == null;

  static const _keep = Object();
  OrderFilters copyWith({
    Object? status = _keep,
    Object? dealerId = _keep,
    Object? warehouseId = _keep,
    Object? skuCode = _keep,
    Object? from = _keep,
    Object? to = _keep,
    Object? companyId = _keep,
    Object? createdBy = _keep,
  }) =>
      OrderFilters(
        status: status == _keep ? this.status : status as String?,
        dealerId: dealerId == _keep ? this.dealerId : dealerId as int?,
        warehouseId: warehouseId == _keep ? this.warehouseId : warehouseId as int?,
        skuCode: skuCode == _keep ? this.skuCode : skuCode as String?,
        from: from == _keep ? this.from : from as DateTime?,
        to: to == _keep ? this.to : to as DateTime?,
        companyId: companyId == _keep ? this.companyId : companyId as int?,
        createdBy: createdBy == _keep ? this.createdBy : createdBy as int?,
      );
}

class OrderFiltersNotifier extends Notifier<OrderFilters> {
  @override
  OrderFilters build() => const OrderFilters();

  void setStatus(String? v) => state = state.copyWith(status: v);
  void setDealer(int? v) => state = state.copyWith(dealerId: v);
  void setWarehouse(int? v) => state = state.copyWith(warehouseId: v);
  void setSku(String? v) => state = state.copyWith(skuCode: v);
  void setCompany(int? v) => state = state.copyWith(companyId: v);
  void setCreatedBy(int? v) => state = state.copyWith(createdBy: v);
  void setDateRange(DateTime? from, DateTime? to) =>
      state = state.copyWith(from: from, to: to);
  void clear() => state = const OrderFilters();
}

final orderFiltersProvider =
    NotifierProvider<OrderFiltersNotifier, OrderFilters>(OrderFiltersNotifier.new);

/// Orders filtered by the current [orderFiltersProvider] selections (Orders page).
final ordersFilteredProvider = FutureProvider<List<OrderListItem>>((ref) {
  final f = ref.watch(orderFiltersProvider);
  return ref.watch(ordersRepoProvider).list(
        status: f.status,
        dealerId: f.dealerId,
        warehouseId: f.warehouseId,
        skuCode: f.skuCode,
        dateFrom: f.from,
        dateTo: f.to,
        companyId: f.companyId,
        createdBy: f.createdBy,
      );
});

/// `skusProvider`, `dealersProvider` and `categoriesProvider` now live in
/// cached_providers.dart, which serves them from SQLite and refreshes behind the
/// screen. Re-exported here so the many `import 'state/repositories.dart'` call
/// sites keep resolving them.
///
/// They kept their names on purpose: `ref.watch(skusProvider)` and
/// `ref.invalidate(skusProvider)` behave as before, except that a rebuild now
/// reads disk first instead of blocking on a 480KB download that a field link
/// cannot finish.

/// Whole-catalog search, for parts outside the working set. Keyed on the query;
/// callers should debounce before changing the key so each keystroke doesn't
/// fire a request. Empty/short queries resolve to nothing rather than pulling
/// the catalog down.
final skuSearchProvider =
    FutureProvider.family<List<Sku>, String>((ref, query) async {
  final q = query.trim();
  if (q.length < 2) return const <Sku>[];
  return ref.watch(catalogRepoProvider).listSkus(q: q, limit: 50);
});

final warehousesProvider =
    FutureProvider<List<Warehouse>>((ref) => ref.watch(inventoryRepoProvider).listWarehouses());

final stockProvider =
    FutureProvider<List<Stock>>((ref) => ref.watch(inventoryRepoProvider).listStock());

final companiesProvider =
    FutureProvider<List<Company>>((ref) => ref.watch(companiesRepoProvider).list());

/// The company whose conventions the UI follows, or null when there isn't one.
///
/// A field rep is granted exactly one company, so that grant is the answer.
/// Anyone holding several (or `company:all`) has no single answer — an admin
/// looking at every company at once shouldn't have the screen silently adopt
/// one of their conventions — so those callers get null and the defaults stand.
/// Mirrors `_caller_company` on the backend, deliberately.
final actingCompanyProvider = Provider<Company?>((ref) {
  final companies = ref.watch(companiesProvider).value ?? const <Company>[];
  return companies.length == 1 ? companies.first : null;
});

/// Orders raised **today** for a single dealer — used by the dealer check-in
/// session. The backend already scopes a salesperson to their own orders +
/// company; the date bounds narrow it to the current day's visit.
final dealerOrdersProvider =
    FutureProvider.family<List<OrderListItem>, int>((ref, dealerId) {
  final today = DateTime.now();
  return ref.watch(ordersRepoProvider).list(
        dealerId: dealerId,
        dateFrom: today,
        dateTo: today,
      );
});

/// Salespeople for the admin order filter. Only users who can see others' orders
/// (order:read_all) may read the user list, so anyone else gets an empty list
/// rather than a 403.
final usersProvider = FutureProvider<List<AppUser>>((ref) {
  final user = ref.watch(authProvider).user;
  if (user == null || !user.can('order:read_all')) return Future.value(const []);
  return ref.watch(usersRepoProvider).list();
});

// Lookup maps (id -> entity) derived from the cached lists, for resolving the
// dealer/sku/warehouse referenced by id on orders and stock rows.
final dealerMapProvider = Provider<Map<int, Dealer>>((ref) {
  final list = ref.watch(dealersProvider).value ?? const [];
  return {for (final d in list) d.dealerId: d};
});

final skuMapProvider = Provider<Map<String, Sku>>((ref) {
  final list = ref.watch(skusProvider).value ?? const [];
  return {for (final s in list) s.skuCode: s};
});

final warehouseMapProvider = Provider<Map<int, Warehouse>>((ref) {
  final list = ref.watch(warehousesProvider).value ?? const [];
  return {for (final w in list) w.warehouseId: w};
});

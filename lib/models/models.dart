/// Dart mirrors of the backend Pydantic response schemas. Field names match the
/// JSON keys exactly (snake_case) so `fromJson` is a direct map read.
library;

double? _toDouble(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

int _toInt(dynamic v) => v is num ? v.toInt() : int.parse(v.toString());

/// Parse a backend timestamp. The API stores and returns times in local wall
/// time (single-timezone deployment; see the backend's timeutil.now_local), so
/// a zone-less value is already local — parse it as-is.
DateTime? _toDate(dynamic v) => v == null ? null : DateTime.parse(v.toString());

// ---------------------------------------------------------------------------
// Auth
// ---------------------------------------------------------------------------

class TokenResponse {
  final String accessToken;
  final String refreshToken;
  const TokenResponse({required this.accessToken, required this.refreshToken});

  factory TokenResponse.fromJson(Map<String, dynamic> j) => TokenResponse(
        accessToken: j['access_token'] as String,
        refreshToken: j['refresh_token'] as String,
      );
}

class CurrentUser {
  final int userId;
  final String username;
  final List<String> permissions;
  final List<String> roles;
  final List<int>? warehouseIds; // null => access to all warehouses
  final bool hasAllWarehouses;
  final List<int>? companyIds; // null => access to all companies
  final bool hasAllCompanies;

  const CurrentUser({
    required this.userId,
    required this.username,
    required this.permissions,
    this.roles = const [],
    required this.warehouseIds,
    required this.hasAllWarehouses,
    this.companyIds,
    this.hasAllCompanies = false,
  });

  factory CurrentUser.fromJson(Map<String, dynamic> j) => CurrentUser(
        userId: _toInt(j['user_id']),
        username: j['username'] as String,
        permissions:
            (j['permissions'] as List? ?? const []).map((e) => e.toString()).toList(),
        roles: (j['roles'] as List? ?? const []).map((e) => e.toString()).toList(),
        warehouseIds: (j['warehouse_ids'] as List?)?.map(_toInt).toList(),
        hasAllWarehouses: j['has_all_warehouses'] as bool? ?? false,
        companyIds: (j['company_ids'] as List?)?.map(_toInt).toList(),
        hasAllCompanies: j['has_all_companies'] as bool? ?? false,
      );

  /// Mirrors `/auth/me` exactly so a cached copy round-trips back through
  /// [CurrentUser.fromJson]. One shape means the offline path can never drift
  /// from the online one — there is only ever a single parser to keep correct.
  Map<String, dynamic> toJson() => {
        'user_id': userId,
        'username': username,
        'permissions': permissions,
        'roles': roles,
        'warehouse_ids': warehouseIds,
        'has_all_warehouses': hasAllWarehouses,
        'company_ids': companyIds,
        'has_all_companies': hasAllCompanies,
      };

  bool can(String permission) => permissions.contains(permission);

  bool hasRole(String role) => roles.contains(role);

  /// A field-sales rep: can capture orders but can't read the order book. Such
  /// a user gets the cut-down order-taking app instead of the full WMS shell.
  bool get isSalesOnly =>
      can('order:write') && !can('order:read') && !can('user:manage');

  /// A company salesperson who visits dealers: reads/raises their own orders but
  /// doesn't oversee the whole order book. These users go through the dealer
  /// check-in / check-out flow. Admin/managers (order:read_all) do not.
  bool get isSalesperson => can('order:read') && !can('order:read_all');
}

/// This month's invoiced total for the signed-in sales exec.
class SalesSummary {
  final String? month;
  final double sales;

  /// Latest invoice date loaded at the backend. Invoices arrive by upload, so
  /// this normally trails today — surfaced so a rep knows how current the figure
  /// is rather than assuming it includes today.
  final DateTime? dataThrough;

  const SalesSummary({
    this.month,
    required this.sales,
    this.dataThrough,
  });

  factory SalesSummary.fromJson(Map<String, dynamic> j) => SalesSummary(
        month: j['month'] as String?,
        sales: _toDouble(j['sales']) ?? 0,
        dataThrough: DateTime.tryParse((j['data_through'] ?? '') as String),
      );
}

/// A dealer's month stats for the dealer session: the total invoiced to this
/// dealer this month.
class DealerAnalytics {
  final String? month;
  final DateTime? dataThrough;
  final double sales;

  const DealerAnalytics({
    this.month,
    this.dataThrough,
    required this.sales,
  });

  factory DealerAnalytics.fromJson(Map<String, dynamic> j) => DealerAnalytics(
        month: j['month'] as String?,
        dataThrough: DateTime.tryParse((j['data_through'] ?? '') as String),
        sales: _toDouble(j['sales']) ?? 0,
      );
}

/// An in-progress or completed dealer visit. `active` means checked in, not yet
/// checked out.
class DealerVisit {
  final int visitId;
  final int dealerId;
  final String? dealerName;
  final String status; // 'active' | 'checked_out'
  final DateTime? checkInAt;
  final DateTime? checkOutAt;

  /// What the rep wrote about this visit. One note per visit — editing replaces
  /// it rather than appending, so a visit contributes at most one entry to the
  /// dealer's note history.
  final String? notes;

  const DealerVisit({
    required this.visitId,
    required this.dealerId,
    this.dealerName,
    required this.status,
    this.checkInAt,
    this.checkOutAt,
    this.notes,
  });

  bool get isActive => status == 'active';

  bool get hasNotes => (notes ?? '').trim().isNotEmpty;

  DealerVisit copyWith({String? notes}) => DealerVisit(
        visitId: visitId,
        dealerId: dealerId,
        dealerName: dealerName,
        status: status,
        checkInAt: checkInAt,
        checkOutAt: checkOutAt,
        notes: notes ?? this.notes,
      );

  factory DealerVisit.fromJson(Map<String, dynamic> j) => DealerVisit(
        visitId: _toInt(j['visit_id']),
        dealerId: _toInt(j['dealer_id']),
        dealerName: j['dealer_name'] as String?,
        status: j['status'] as String? ?? 'active',
        checkInAt: _toDate(j['check_in_at']),
        checkOutAt: _toDate(j['check_out_at']),
        notes: j['notes'] as String?,
      );

  /// Mirrors `/visits/active` so a cached visit round-trips through
  /// [DealerVisit.fromJson]. Timestamps go out in the same zone-less local form
  /// the backend emits (see `_toDate`), so a cached visit and a fetched one parse
  /// identically rather than differing by the device's UTC offset.
  Map<String, dynamic> toJson() => {
        'visit_id': visitId,
        'dealer_id': dealerId,
        'dealer_name': dealerName,
        'status': status,
        'check_in_at': checkInAt?.toIso8601String(),
        'check_out_at': checkOutAt?.toIso8601String(),
        'notes': notes,
      };
}

/// One dealer's note from a past (or the current) visit, as the Notes tab lists
/// them. Notes are shared across the team, so [author] says who wrote it and
/// [isMine] says whether this rep may edit it.
class VisitNote {
  final int visitId;
  final int dealerId;
  final DateTime? visitedAt;
  final String notes;
  final String? author;
  final bool isMine;

  const VisitNote({
    required this.visitId,
    required this.dealerId,
    required this.notes,
    this.visitedAt,
    this.author,
    this.isMine = false,
  });

  factory VisitNote.fromJson(Map<String, dynamic> j) => VisitNote(
        visitId: _toInt(j['visit_id']),
        dealerId: _toInt(j['dealer_id']),
        notes: (j['notes'] ?? '') as String,
        visitedAt: _toDate(j['check_in_at']),
        author: j['author'] as String?,
        isMine: j['is_mine'] as bool? ?? false,
      );
}

/// A company the signed-in user is allowed to see. Orders are scoped to these.
class Company {
  final int companyId;
  final String name;

  const Company({
    required this.companyId,
    required this.name,
  });

  factory Company.fromJson(Map<String, dynamic> j) => Company(
        companyId: _toInt(j['company_id']),
        name: j['name'] as String,
      );
}

/// A user account, used to populate the admin salesperson filter.
class AppUser {
  final int userId;
  final String username;
  final String? role;

  const AppUser({required this.userId, required this.username, this.role});

  factory AppUser.fromJson(Map<String, dynamic> j) => AppUser(
        userId: _toInt(j['user_id']),
        username: j['username'] as String,
        role: j['role'] as String?,
      );
}

/// A file attached to an order — today, the photo of a paper order.
class OrderAttachment {
  final int attachmentId;
  final String? mimeType;
  final int? sizeBytes;
  /// Path relative to the API root, e.g. /orders/23/photo/1.
  final String url;

  const OrderAttachment({
    required this.attachmentId,
    required this.url,
    this.mimeType,
    this.sizeBytes,
  });

  factory OrderAttachment.fromJson(Map<String, dynamic> j) => OrderAttachment(
        attachmentId: _toInt(j['attachment_id']),
        url: j['url'] as String,
        mimeType: j['mime_type'] as String?,
        sizeBytes: j['size_bytes'] == null ? null : _toInt(j['size_bytes']),
      );
}

class Dealer {
  final int dealerId;
  // Null on legacy rows that predate the dealer_code column. Prefer
  // [displayCode] when showing it.
  final String? dealerCode;
  final String name;
  final String? email;
  final String? phone;
  final String? town;
  final String status;
  final double? latitude;
  final double? longitude;

  /// 'stored' — coordinates on file; 'pending' — a capture awaits admin
  /// approval; 'missing' — offer the rep the location-capture action.
  final String locationStatus;

  const Dealer({
    required this.dealerId,
    this.dealerCode,
    required this.name,
    this.email,
    this.phone,
    this.town,
    required this.status,
    this.latitude,
    this.longitude,
    this.locationStatus = 'stored',
  });

  bool get needsLocation => locationStatus == 'missing';
  bool get locationPending => locationStatus == 'pending';

  /// What to render wherever a dealer code is shown.
  String get displayCode => dealerCode ?? 'DLR-$dealerId';

  factory Dealer.fromJson(Map<String, dynamic> j) => Dealer(
        dealerId: _toInt(j['dealer_id']),
        dealerCode: j['dealer_code'] as String?,
        name: j['name'] as String,
        email: j['email'] as String?,
        phone: j['phone'] as String?,
        town: j['town'] as String?,
        status: j['status'] as String,
        latitude: _toDouble(j['latitude']),
        longitude: _toDouble(j['longitude']),
        // Older builds of the API don't send this; assume 'stored' so the
        // capture action stays hidden rather than prompting for every dealer.
        locationStatus: (j['location_status'] as String?) ?? 'stored',
      );
}

// ---------------------------------------------------------------------------
// Catalog
// ---------------------------------------------------------------------------

/// One rung of a product's packaging ladder that may be ordered in — a box, a case.
///
/// Which units these are is decided per PRODUCT by the server: a tablet comes back with
/// BOX and CASE and no piece-level rung, a product with no packaging comes back with none
/// at all. The app renders what it is given, so a new ladder needs no app release.
class OrderUnit {
  final String code; // 'BOX' | 'CASE' | …
  final String? label; // '30X10T' — the supplier's own pack wording, when it has one

  /// How many priced units (strips, pieces) one of these is. The order is submitted in
  /// priced units, so this is the multiplier — and it comes from the server so the
  /// conversion has one definition rather than one per client.
  final double qtyInPriceUom;

  const OrderUnit({required this.code, this.label, required this.qtyInPriceUom});

  factory OrderUnit.fromJson(Map<String, dynamic> j) => OrderUnit(
        code: j['code'] as String,
        label: j['label'] as String?,
        qtyInPriceUom: _toDouble(j['qty_in_price_uom']) ?? 1,
      );

  /// Mirrors the API shape so the pack ladder survives a round trip through the
  /// local catalog cache. Without this a cold start loses the ladder, the picker
  /// stops offering packs, and quantities go out in pieces instead of the priced
  /// unit — the 66x error `_Line.pricedQty` exists to prevent.
  Map<String, dynamic> toJson() => {
        'code': code,
        'label': label,
        'qty_in_price_uom': qtyInPriceUom,
      };

  /// 'CASE (30X10T)' when the supplier named the pack, else just 'CASE'.
  String get display => label == null || label!.isEmpty ? code : '$code ($label)';
}

class Sku {
  final String skuCode; // primary key / identity
  final String name;
  final String? uom;
  final int? categoryId;
  final double? price;
  final bool isActive;

  /// Empty for a product with no packaging ladder. The picker reads that as "one
  /// implicit unit".
  final List<OrderUnit> orderUnits;

  /// The unit the price is quoted per ('strip'), which is also the unit the order is
  /// submitted in. Null when the product has no ladder.
  final String? priceUom;

  /// Maximum retail price, per priced unit. Null where nobody has priced the product, and
  /// the pricing flow must say so rather than show a zero.
  final double? mrp;

  /// What one priced unit costs us, net of any credit note. The basis a margin is
  /// applied to; it is NOT what the dealer pays, which is [mrp]-relative and set per
  /// order line by the rep.
  final double? rate;

  final double? gstRate;

  /// Sellable quantity in the priced unit, summed across batches and bins.
  final double? stockQty;

  const Sku({
    required this.skuCode,
    required this.name,
    this.uom,
    this.categoryId,
    this.price,
    required this.isActive,
    this.orderUnits = const [],
    this.priceUom,
    this.mrp,
    this.rate,
    this.gstRate,
    this.stockQty,
  });

  /// True when the rep must choose a pack — Cadila's products cannot be ordered as
  /// loose pieces, so there is a real decision to make before a quantity means anything.
  bool get hasPackChoice => orderUnits.isNotEmpty;

  /// Whether a line for this product can be valued at all. A product nobody has priced
  /// can still be ordered — the office prices it later — but the app must not invent a
  /// number for it.
  bool get isPriced => rate != null && mrp != null && mrp! > 0;

  factory Sku.fromJson(Map<String, dynamic> j) => Sku(
        skuCode: j['sku_code'] as String,
        name: j['name'] as String,
        uom: j['uom'] as String?,
        categoryId: j['category_id'] == null ? null : _toInt(j['category_id']),
        price: _toDouble(j['price']),
        isActive: j['is_active'] as bool? ?? true,
        orderUnits: [
          for (final u in (j['order_units'] as List? ?? const []))
            OrderUnit.fromJson(u as Map<String, dynamic>),
        ],
        priceUom: j['price_uom'] as String?,
        mrp: _toDouble(j['mrp']),
        rate: _toDouble(j['rate']),
        gstRate: _toDouble(j['gst_rate']),
        stockQty: _toDouble(j['stock_qty']),
      );
}

class Category {
  final int categoryId;
  final String name;
  final bool isActive;

  const Category({required this.categoryId, required this.name, required this.isActive});

  factory Category.fromJson(Map<String, dynamic> j) => Category(
        categoryId: _toInt(j['category_id']),
        name: j['name'] as String,
        isActive: j['is_active'] as bool? ?? true,
      );
}

// ---------------------------------------------------------------------------
// Inventory
// ---------------------------------------------------------------------------

class Warehouse {
  final int warehouseId;
  final String code;
  final String name;
  final String? address;
  final bool isActive;

  const Warehouse({
    required this.warehouseId,
    required this.code,
    required this.name,
    this.address,
    required this.isActive,
  });

  factory Warehouse.fromJson(Map<String, dynamic> j) => Warehouse(
        warehouseId: _toInt(j['warehouse_id']),
        code: j['code'] as String,
        name: j['name'] as String,
        address: j['address'] as String?,
        isActive: j['is_active'] as bool? ?? true,
      );
}

class Stock {
  final int stockId;
  final int warehouseId;
  final String skuCode;
  final int quantity;

  const Stock({
    required this.stockId,
    required this.warehouseId,
    required this.skuCode,
    required this.quantity,
  });

  factory Stock.fromJson(Map<String, dynamic> j) => Stock(
        stockId: _toInt(j['stock_id']),
        warehouseId: _toInt(j['warehouse_id']),
        skuCode: j['sku_code'] as String,
        quantity: _toInt(j['quantity']),
      );
}

class PicklistItem {
  final int picklistItemId;
  final String skuCode;
  final String? productName;
  final int quantityToPick;
  final int quantityPicked;
  final String status;

  const PicklistItem({
    required this.picklistItemId,
    required this.skuCode,
    this.productName,
    required this.quantityToPick,
    required this.quantityPicked,
    required this.status,
  });

  factory PicklistItem.fromJson(Map<String, dynamic> j) => PicklistItem(
        picklistItemId: _toInt(j['picklist_item_id']),
        skuCode: j['sku_code'] as String,
        productName: j['product_name'] as String?,
        quantityToPick: _toInt(j['quantity_to_pick']),
        quantityPicked: _toInt(j['quantity_picked']),
        status: j['status'] as String,
      );
}

class Picklist {
  final int picklistId;
  final int orderId;
  final int warehouseId;
  final String status;
  final List<PicklistItem> items;

  const Picklist({
    required this.picklistId,
    required this.orderId,
    required this.warehouseId,
    required this.status,
    required this.items,
  });

  factory Picklist.fromJson(Map<String, dynamic> j) => Picklist(
        picklistId: _toInt(j['picklist_id']),
        orderId: _toInt(j['order_id']),
        warehouseId: _toInt(j['warehouse_id']),
        status: j['status'] as String,
        items: (j['items'] as List? ?? const [])
            .map((e) => PicklistItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

// ---------------------------------------------------------------------------
// Orders
// ---------------------------------------------------------------------------

class OrderListItem {
  final int orderId;
  // Null on legacy rows that predate the order_number column. Prefer
  // [displayNumber] when showing it.
  final String? orderNumber;
  final int dealerId;
  final String status;
  final int? warehouseId;
  final DateTime? createdAt;
  final int? companyId;
  final String? companyName;

  const OrderListItem({
    required this.orderId,
    this.orderNumber,
    required this.dealerId,
    required this.status,
    this.warehouseId,
    this.createdAt,
    this.companyId,
    this.companyName,
  });

  /// What to render wherever an order number is shown.
  String get displayNumber => orderNumber ?? 'ORD-${orderId.toString().padLeft(6, '0')}';

  factory OrderListItem.fromJson(Map<String, dynamic> j) => OrderListItem(
        orderId: _toInt(j['order_id']),
        orderNumber: j['order_number'] as String?,
        dealerId: _toInt(j['dealer_id']),
        status: j['status'] as String,
        warehouseId: j['warehouse_id'] == null ? null : _toInt(j['warehouse_id']),
        createdAt: _toDate(j['created_at']),
        companyId: j['company_id'] == null ? null : _toInt(j['company_id']),
        companyName: j['company_name'] as String?,
      );
}

class OrderItem {
  final int orderItemId;
  final String skuCode;
  final String? productName;
  final String? uom;
  final int quantityRequested;
  final int? quantityFulfilled;
  final String status;

  const OrderItem({
    required this.orderItemId,
    required this.skuCode,
    this.productName,
    this.uom,
    required this.quantityRequested,
    this.quantityFulfilled,
    required this.status,
  });

  factory OrderItem.fromJson(Map<String, dynamic> j) => OrderItem(
        orderItemId: _toInt(j['order_item_id']),
        skuCode: j['sku_code'] as String,
        productName: j['product_name'] as String?,
        uom: j['uom'] as String?,
        quantityRequested: _toInt(j['quantity_requested']),
        quantityFulfilled:
            j['quantity_fulfilled'] == null ? null : _toInt(j['quantity_fulfilled']),
        // Submitted orders have no fulfilment status; tolerate a null/absent value
        // rather than crashing the detail view.
        status: j['status'] as String? ?? 'pending',
      );
}

class FulfillmentItem {
  final String skuCode;
  final String? productName;
  final String? uom;
  final int quantityRequested;
  final int? available; // on-hand at the order's warehouse; null if no warehouse
  final bool? fulfillable;

  const FulfillmentItem({
    required this.skuCode,
    this.productName,
    this.uom,
    required this.quantityRequested,
    this.available,
    this.fulfillable,
  });

  factory FulfillmentItem.fromJson(Map<String, dynamic> j) => FulfillmentItem(
        skuCode: j['sku_code'] as String,
        productName: j['product_name'] as String?,
        uom: j['uom'] as String?,
        quantityRequested: _toInt(j['quantity_requested']),
        available: j['available'] == null ? null : _toInt(j['available']),
        fulfillable: j['fulfillable'] as bool?,
      );
}

class FulfillmentPreview {
  final int orderId;
  final int? warehouseId;
  final bool canFulfillAll;
  final List<FulfillmentItem> items;

  const FulfillmentPreview({
    required this.orderId,
    required this.warehouseId,
    required this.canFulfillAll,
    required this.items,
  });

  factory FulfillmentPreview.fromJson(Map<String, dynamic> j) => FulfillmentPreview(
        orderId: _toInt(j['order_id']),
        warehouseId: j['warehouse_id'] == null ? null : _toInt(j['warehouse_id']),
        canFulfillAll: j['can_fulfill_all'] as bool? ?? false,
        items: (j['items'] as List? ?? const [])
            .map((e) => FulfillmentItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, FulfillmentItem> get bySku => {for (final it in items) it.skuCode: it};
}

class Order {
  final int orderId;
  // Null on legacy rows that predate the order_number column. Prefer
  // [displayNumber] when showing it.
  final String? orderNumber;
  final int dealerId;
  final int createdBy;
  final int? warehouseId;
  final String status;
  final String? rejectionReason;
  final String? notes;
  final DateTime? expectedDeliveryDate;
  final DateTime? createdAt;
  final List<OrderItem> items;
  // Where the order was raised. Null on orders predating capture, and on web uploads.
  final double? latitude;
  final double? longitude;
  final double? locationAccuracyM;
  // Metres between where the order was raised and the dealer's shop. Null when
  // either the order or the dealer has no coordinates.
  final double? distanceFromDealerM;
  final List<OrderAttachment> attachments;

  final int? companyId;
  final String? companyName;

  const Order({
    required this.orderId,
    this.orderNumber,
    this.companyId,
    this.companyName,
    required this.dealerId,
    required this.createdBy,
    this.warehouseId,
    required this.status,
    this.rejectionReason,
    this.notes,
    this.expectedDeliveryDate,
    this.createdAt,
    required this.items,
    this.latitude,
    this.longitude,
    this.locationAccuracyM,
    this.distanceFromDealerM,
    this.attachments = const [],
  });

  /// True when this order carries a captured position.
  bool get hasLocation => latitude != null && longitude != null;

  /// The rep-to-dealer distance, human-formatted (e.g. "240 m" / "1.8 km"),
  /// or null when it can't be computed.
  String? get distanceFromDealerLabel {
    final d = distanceFromDealerM;
    if (d == null) return null;
    return d < 1000 ? '${d.round()} m' : '${(d / 1000).toStringAsFixed(d < 10000 ? 1 : 0)} km';
  }

  /// A photographed paper order that hasn't been transcribed yet: it carries an
  /// image but no line items, so the back office still needs to enter products.
  bool get needsLineEntry => attachments.isNotEmpty && items.isEmpty;

  /// What to render wherever an order number is shown.
  String get displayNumber => orderNumber ?? 'ORD-${orderId.toString().padLeft(6, '0')}';

  factory Order.fromJson(Map<String, dynamic> j) => Order(
        orderId: _toInt(j['order_id']),
        orderNumber: j['order_number'] as String?,
        companyId: j['company_id'] == null ? null : _toInt(j['company_id']),
        companyName: j['company_name'] as String?,
        dealerId: _toInt(j['dealer_id']),
        createdBy: _toInt(j['created_by']),
        warehouseId: j['warehouse_id'] == null ? null : _toInt(j['warehouse_id']),
        status: j['status'] as String,
        rejectionReason: j['rejection_reason'] as String?,
        notes: j['notes'] as String?,
        expectedDeliveryDate: _toDate(j['expected_delivery_date']),
        createdAt: _toDate(j['created_at']),
        items: (j['items'] as List? ?? const [])
            .map((e) => OrderItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        latitude: _toDouble(j['latitude']),
        longitude: _toDouble(j['longitude']),
        locationAccuracyM: _toDouble(j['location_accuracy_m']),
        distanceFromDealerM: _toDouble(j['distance_from_dealer_m']),
        attachments: (j['attachments'] as List? ?? const [])
            .map((e) => OrderAttachment.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

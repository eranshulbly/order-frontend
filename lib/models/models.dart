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

/// This month's target achievement — the signed-in sales exec, or a dealer.
/// [pct] is null when there is no target to measure against.
class SalesSummary {
  final String? month;
  final double sales;
  final double target;
  final double? pct;

  /// Latest sale date loaded at the backend. Sales are imported in batches, so
  /// this normally trails today — surfaced so a rep knows how current the
  /// figures are rather than assuming they include today.
  final DateTime? dataThrough;

  const SalesSummary({
    this.month,
    required this.sales,
    required this.target,
    this.pct,
    this.dataThrough,
  });

  factory SalesSummary.fromJson(Map<String, dynamic> j) => SalesSummary(
        month: j['month'] as String?,
        sales: _toDouble(j['sales']) ?? 0,
        target: _toDouble(j['target']) ?? 0,
        pct: _toDouble(j['pct']),
        dataThrough: DateTime.tryParse((j['data_through'] ?? '') as String),
      );
}

/// A suggested part for a dealer visit. Progress shown is the dealer's own
/// part-group quantity target (group_*), which is what makes a part eligible —
/// a part surfaces only when this dealer is behind that group's target.
/// [dealerQty]/[groupLast6m] apply to "grow" (dealer already buys it);
/// [peerDealers]/[peerQty] apply to "new opportunity" (peers buy it, they don't).
class PartSuggestion {
  final String itemCode;
  final String? description;
  final String? partGroup;
  final String? scheme; // commercial scheme; 'PG' = targeted at part-group level
  final double groupSold; // dealer's qty in this part-group this month
  final double groupTarget; // dealer's target_qty for this group
  final double groupGap; // target − sold (how far behind)
  final double? groupPct; // group progress %
  final double groupLast6m; // dealer's qty in this group over the prior 6 months
  final double? dealerQty; // grow: units of this part the dealer buys this month
  final double dealerLast6m; // this part's qty for the dealer over the prior 6 months
  final int? peerDealers; // new: peer dealers buying this part
  final double? peerQty; // new: peers' total qty of this part

  const PartSuggestion({
    required this.itemCode,
    this.description,
    this.partGroup,
    this.scheme,
    required this.groupSold,
    required this.groupTarget,
    required this.groupGap,
    this.groupPct,
    this.groupLast6m = 0,
    this.dealerQty,
    this.dealerLast6m = 0,
    this.peerDealers,
    this.peerQty,
  });

  factory PartSuggestion.fromJson(Map<String, dynamic> j) => PartSuggestion(
        itemCode: j['item_code'].toString(),
        description: j['description'] as String?,
        partGroup: j['part_group'] as String?,
        scheme: j['scheme'] as String?,
        groupSold: _toDouble(j['group_sold']) ?? 0,
        groupTarget: _toDouble(j['group_target']) ?? 0,
        groupGap: _toDouble(j['group_gap']) ?? 0,
        groupPct: _toDouble(j['group_pct']),
        groupLast6m: _toDouble(j['group_last6m']) ?? 0,
        dealerQty: _toDouble(j['dealer_qty']),
        dealerLast6m: _toDouble(j['dealer_last6m']) ?? 0,
        peerDealers: j['peer_dealers'] == null ? null : _toInt(j['peer_dealers']),
        peerQty: _toDouble(j['peer_qty']),
      );
}

/// A dealer's month stats plus its part suggestions, for the dealer session.
class DealerAnalytics {
  final SalesSummary summary;
  final List<PartSuggestion> grow;
  final List<PartSuggestion> newOpportunity;

  const DealerAnalytics({
    required this.summary,
    required this.grow,
    required this.newOpportunity,
  });

  factory DealerAnalytics.fromJson(Map<String, dynamic> j) => DealerAnalytics(
        summary: SalesSummary.fromJson(j),
        grow: (j['grow'] as List? ?? const [])
            .map((e) => PartSuggestion.fromJson(e as Map<String, dynamic>))
            .toList(),
        newOpportunity: (j['new_opportunity'] as List? ?? const [])
            .map((e) => PartSuggestion.fromJson(e as Map<String, dynamic>))
            .toList(),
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

  const DealerVisit({
    required this.visitId,
    required this.dealerId,
    this.dealerName,
    required this.status,
    this.checkInAt,
    this.checkOutAt,
  });

  bool get isActive => status == 'active';

  factory DealerVisit.fromJson(Map<String, dynamic> j) => DealerVisit(
        visitId: _toInt(j['visit_id']),
        dealerId: _toInt(j['dealer_id']),
        dealerName: j['dealer_name'] as String?,
        status: j['status'] as String? ?? 'active',
        checkInAt: _toDate(j['check_in_at']),
        checkOutAt: _toDate(j['check_out_at']),
      );
}

/// A company the signed-in user is allowed to see. Orders are scoped to these;
/// a user with `company:all` gets every row instead.
class Company {
  final int companyId;
  final String name;
  /// 'photo'    — reps photograph a paper order.
  /// 'itemised' — reps pick dealer and products in the app.
  final String orderCaptureMode;

  const Company({
    required this.companyId,
    required this.name,
    this.orderCaptureMode = 'itemised',
  });

  bool get capturesByPhoto => orderCaptureMode == 'photo';

  factory Company.fromJson(Map<String, dynamic> j) => Company(
        companyId: _toInt(j['company_id']),
        name: j['name'] as String,
        orderCaptureMode: j['order_capture_mode'] as String? ?? 'itemised',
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

class Sku {
  final String skuCode; // primary key / identity
  final String name;
  final String? uom;
  final int? categoryId;
  final double? price;
  final bool isActive;

  const Sku({
    required this.skuCode,
    required this.name,
    this.uom,
    this.categoryId,
    this.price,
    required this.isActive,
  });

  factory Sku.fromJson(Map<String, dynamic> j) => Sku(
        skuCode: j['sku_code'] as String,
        name: j['name'] as String,
        uom: j['uom'] as String?,
        categoryId: j['category_id'] == null ? null : _toInt(j['category_id']),
        price: _toDouble(j['price']),
        isActive: j['is_active'] as bool? ?? true,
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

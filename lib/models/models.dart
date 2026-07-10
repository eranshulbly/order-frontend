/// Dart mirrors of the backend Pydantic response schemas. Field names match the
/// JSON keys exactly (snake_case) so `fromJson` is a direct map read.
library;

double? _toDouble(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

int _toInt(dynamic v) => v is num ? v.toInt() : int.parse(v.toString());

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
  final List<int>? warehouseIds; // null => access to all warehouses
  final bool hasAllWarehouses;

  const CurrentUser({
    required this.userId,
    required this.username,
    required this.permissions,
    required this.warehouseIds,
    required this.hasAllWarehouses,
  });

  factory CurrentUser.fromJson(Map<String, dynamic> j) => CurrentUser(
        userId: _toInt(j['user_id']),
        username: j['username'] as String,
        permissions:
            (j['permissions'] as List? ?? const []).map((e) => e.toString()).toList(),
        warehouseIds: (j['warehouse_ids'] as List?)?.map(_toInt).toList(),
        hasAllWarehouses: j['has_all_warehouses'] as bool? ?? false,
      );

  bool can(String permission) => permissions.contains(permission);
}

class Dealer {
  final int dealerId;
  final String dealerCode;
  final String name;
  final String? email;
  final String? phone;
  final String? town;
  final String status;

  const Dealer({
    required this.dealerId,
    required this.dealerCode,
    required this.name,
    this.email,
    this.phone,
    this.town,
    required this.status,
  });

  factory Dealer.fromJson(Map<String, dynamic> j) => Dealer(
        dealerId: _toInt(j['dealer_id']),
        dealerCode: j['dealer_code'] as String,
        name: j['name'] as String,
        email: j['email'] as String?,
        phone: j['phone'] as String?,
        town: j['town'] as String?,
        status: j['status'] as String,
      );
}

// ---------------------------------------------------------------------------
// Catalog
// ---------------------------------------------------------------------------

class Sku {
  final int skuId;
  final String skuCode;
  final String name;
  final String? uom;
  final int? categoryId;
  final double? price;
  final bool isActive;

  const Sku({
    required this.skuId,
    required this.skuCode,
    required this.name,
    this.uom,
    this.categoryId,
    this.price,
    required this.isActive,
  });

  factory Sku.fromJson(Map<String, dynamic> j) => Sku(
        skuId: _toInt(j['sku_id']),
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
  final int skuId;
  final int quantity;

  const Stock({
    required this.stockId,
    required this.warehouseId,
    required this.skuId,
    required this.quantity,
  });

  factory Stock.fromJson(Map<String, dynamic> j) => Stock(
        stockId: _toInt(j['stock_id']),
        warehouseId: _toInt(j['warehouse_id']),
        skuId: _toInt(j['sku_id']),
        quantity: _toInt(j['quantity']),
      );
}

class PicklistItem {
  final int picklistItemId;
  final int skuId;
  final String? skuCode;
  final String? productName;
  final int quantityToPick;
  final int quantityPicked;
  final String status;

  const PicklistItem({
    required this.picklistItemId,
    required this.skuId,
    this.skuCode,
    this.productName,
    required this.quantityToPick,
    required this.quantityPicked,
    required this.status,
  });

  factory PicklistItem.fromJson(Map<String, dynamic> j) => PicklistItem(
        picklistItemId: _toInt(j['picklist_item_id']),
        skuId: _toInt(j['sku_id']),
        skuCode: j['sku_code'] as String?,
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
  final String orderNumber;
  final int dealerId;
  final String status;
  final int? warehouseId;
  final DateTime? createdAt;

  const OrderListItem({
    required this.orderId,
    required this.orderNumber,
    required this.dealerId,
    required this.status,
    this.warehouseId,
    this.createdAt,
  });

  factory OrderListItem.fromJson(Map<String, dynamic> j) => OrderListItem(
        orderId: _toInt(j['order_id']),
        orderNumber: j['order_number'] as String,
        dealerId: _toInt(j['dealer_id']),
        status: j['status'] as String,
        warehouseId: j['warehouse_id'] == null ? null : _toInt(j['warehouse_id']),
        createdAt: _toDate(j['created_at']),
      );
}

class OrderItem {
  final int orderItemId;
  final int skuId;
  final String? skuCode;
  final String? productName;
  final String? uom;
  final int quantityRequested;
  final int? quantityFulfilled;
  final String status;

  const OrderItem({
    required this.orderItemId,
    required this.skuId,
    this.skuCode,
    this.productName,
    this.uom,
    required this.quantityRequested,
    this.quantityFulfilled,
    required this.status,
  });

  factory OrderItem.fromJson(Map<String, dynamic> j) => OrderItem(
        orderItemId: _toInt(j['order_item_id']),
        skuId: _toInt(j['sku_id']),
        skuCode: j['sku_code'] as String?,
        productName: j['product_name'] as String?,
        uom: j['uom'] as String?,
        quantityRequested: _toInt(j['quantity_requested']),
        quantityFulfilled:
            j['quantity_fulfilled'] == null ? null : _toInt(j['quantity_fulfilled']),
        status: j['status'] as String,
      );
}

class Order {
  final int orderId;
  final String orderNumber;
  final int dealerId;
  final int createdBy;
  final int? warehouseId;
  final String status;
  final String? rejectionReason;
  final String? notes;
  final DateTime? expectedDeliveryDate;
  final DateTime? createdAt;
  final List<OrderItem> items;

  const Order({
    required this.orderId,
    required this.orderNumber,
    required this.dealerId,
    required this.createdBy,
    this.warehouseId,
    required this.status,
    this.rejectionReason,
    this.notes,
    this.expectedDeliveryDate,
    this.createdAt,
    required this.items,
  });

  factory Order.fromJson(Map<String, dynamic> j) => Order(
        orderId: _toInt(j['order_id']),
        orderNumber: j['order_number'] as String,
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
      );
}

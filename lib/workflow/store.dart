import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/repositories.dart';
import 'models.dart';

/// On-hand per SKU, summed across warehouses (from the real inventory API).
final onHandBySkuProvider = Provider<Map<String, int>>((ref) {
  final stock = ref.watch(stockProvider).value ?? const [];
  final m = <String, int>{};
  for (final s in stock) {
    m[s.skuCode] = (m[s.skuCode] ?? 0) + s.quantity;
  }
  return m;
});

class WorkflowState {
  final List<WfOrder> orders;
  final Map<String, int> committed; // skuCode -> units committed by confirmed orders
  final int seq;

  const WorkflowState({required this.orders, required this.committed, required this.seq});

  WorkflowState copyWith({List<WfOrder>? orders, Map<String, int>? committed, int? seq}) =>
      WorkflowState(
        orders: orders ?? this.orders,
        committed: committed ?? this.committed,
        seq: seq ?? this.seq,
      );
}

/// The order lifecycle + stock commitment, held client-side.
///
/// The wireframe's rule: a Pending order reserves nothing; stock is committed
/// only at Confirm, so Available = on-hand − committed.
class WorkflowNotifier extends Notifier<WorkflowState> {
  @override
  WorkflowState build() {
    // Seed a couple of pending requests so the approver queue isn't empty.
    // Dealer ids / sku codes match the backend seed data.
    final now = DateTime.now();
    return WorkflowState(
      seq: 4822,
      committed: const {},
      orders: [
        WfOrder(
          id: 'ORD-4821',
          dealerId: 3,
          status: WfStatus.pending,
          createdAt: now.subtract(const Duration(minutes: 22)),
          lines: [
            WfLine(skuCode: 'SKU-CEM-50', requested: 60),
            WfLine(skuCode: 'SKU-STL-12', requested: 40),
            WfLine(skuCode: 'SKU-PLY-18', requested: 15),
          ],
        ),
        WfOrder(
          id: 'ORD-4820',
          dealerId: 1,
          status: WfStatus.pending,
          createdAt: now.subtract(const Duration(minutes: 48)),
          lines: [
            WfLine(skuCode: 'SKU-BRK-RED', requested: 50),
            WfLine(skuCode: 'SKU-SND-TON', requested: 8),
          ],
        ),
      ],
    );
  }

  int available(String skuCode) {
    final onHand = ref.read(onHandBySkuProvider)[skuCode] ?? 0;
    return onHand - (state.committed[skuCode] ?? 0);
  }

  /// Capture a new request (cart is skuCode → qty). Returns the new order id.
  String createOrder(int dealerId, Map<String, int> cart) {
    final id = 'ORD-${state.seq}';
    final order = WfOrder(
      id: id,
      dealerId: dealerId,
      status: WfStatus.pending,
      createdAt: DateTime.now(),
      lines: [
        for (final e in cart.entries) WfLine(skuCode: e.key, requested: e.value),
      ],
    );
    state = state.copyWith(orders: [order, ...state.orders], seq: state.seq + 1);
    return id;
  }

  WfOrder _order(String id) => state.orders.firstWhere((o) => o.id == id);

  /// Confirm: set each line's confirmed qty and commit that stock.
  void confirm(String id, Map<String, int> confirmedBySku, String? reason) {
    final o = _order(id);
    final committed = {...state.committed};
    for (final l in o.lines) {
      final c = (confirmedBySku[l.skuCode] ?? 0).clamp(0, l.requested);
      l.confirmed = c;
      committed[l.skuCode] = (committed[l.skuCode] ?? 0) + c;
    }
    o.status = WfStatus.confirmed;
    o.reason = reason;
    state = state.copyWith(orders: [...state.orders], committed: committed);
  }

  void hold(String id, String? reason) {
    _order(id)
      ..status = WfStatus.onHold
      ..reason = reason;
    state = state.copyWith(orders: [...state.orders]);
  }

  void decline(String id, String? reason) {
    _order(id)
      ..status = WfStatus.declined
      ..reason = reason;
    state = state.copyWith(orders: [...state.orders]);
  }

  /// On-hold → back to Pending once the blocker clears.
  void release(String id) {
    _order(id).status = WfStatus.pending;
    state = state.copyWith(orders: [...state.orders]);
  }
}

final workflowProvider =
    NotifierProvider<WorkflowNotifier, WorkflowState>(WorkflowNotifier.new);

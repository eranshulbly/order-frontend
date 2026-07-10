import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

class OrdersScreen extends ConsumerWidget {
  const OrdersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ordersAsync = ref.watch(ordersProvider);
    final dealerMap = ref.watch(dealerMapProvider);
    final whMap = ref.watch(warehouseMapProvider);

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PageHeader(
                  title: 'Orders',
                  subtitle: 'Dealer orders and their approval status',
                  action: FilledButton.icon(
                    onPressed: () => _openNewOrder(context, ref),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New order'),
                  ),
                ),
                Card(
                  child: AsyncValueView<List<OrderListItem>>(
                    value: ordersAsync,
                    onRetry: () => ref.invalidate(ordersProvider),
                    builder: (orders) {
                      if (orders.isEmpty) {
                        return const EmptyState(
                            'No orders yet. Tap “New order” to create one.');
                      }
                      return Column(
                        children: [
                          for (final o in orders) ...[
                            ListTile(
                              title: Text(o.orderNumber,
                                  style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text(
                                '${dealerMap[o.dealerId]?.name ?? 'Dealer #${o.dealerId}'}'
                                ' · ${o.warehouseId == null ? 'No warehouse' : (whMap[o.warehouseId]?.name ?? 'WH #${o.warehouseId}')}'
                                ' · ${Fmt.date(o.createdAt)}',
                              ),
                              trailing: StatusBadge(o.status),
                              onTap: () => _openOrderDetail(context, ref, o.orderId),
                            ),
                            if (o != orders.last) const Divider(height: 1),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// New order
// ---------------------------------------------------------------------------

void _openNewOrder(BuildContext context, WidgetRef ref) {
  final dealers = ref.read(dealersProvider).value ?? const [];
  final skus =
      (ref.read(skusProvider).value ?? const <Sku>[]).where((s) => s.isActive).toList();
  if (dealers.isEmpty || skus.isEmpty) {
    showSnack(context, 'Add a dealer and a product first', isError: true);
    return;
  }
  showDialog(context: context, builder: (_) => const _NewOrderDialog());
}

class _NewOrderDialog extends ConsumerStatefulWidget {
  const _NewOrderDialog();
  @override
  ConsumerState<_NewOrderDialog> createState() => _NewOrderDialogState();
}

class _LineDraft {
  int? skuId;
  final qty = TextEditingController(text: '1');
}

class _NewOrderDialogState extends ConsumerState<_NewOrderDialog> {
  int? _dealerId;
  int? _warehouseId;
  DateTime? _deliveryDate;
  final _notes = TextEditingController();
  final List<_LineDraft> _lines = [_LineDraft()];
  bool _busy = false;

  @override
  void dispose() {
    _notes.dispose();
    for (final l in _lines) {
      l.qty.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final items = <({int skuId, int quantity})>[];
    final seen = <int>{};
    for (final l in _lines) {
      final qty = int.tryParse(l.qty.text) ?? 0;
      if (l.skuId == null || qty <= 0) continue;
      if (!seen.add(l.skuId!)) {
        showSnack(context, 'Duplicate product in items', isError: true);
        return;
      }
      items.add((skuId: l.skuId!, quantity: qty));
    }
    if (_dealerId == null) {
      showSnack(context, 'Choose a dealer', isError: true);
      return;
    }
    if (items.isEmpty) {
      showSnack(context, 'Add at least one item', isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(ordersRepoProvider).create(
            dealerId: _dealerId!,
            warehouseId: _warehouseId,
            expectedDeliveryDate: _deliveryDate,
            notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
            items: items,
          );
      ref.invalidate(ordersProvider);
      if (mounted) {
        Navigator.of(context).pop();
        showSnack(context, 'Order created');
      }
    } catch (e) {
      if (mounted) showSnack(context, '$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _deliveryDate ?? now,
      firstDate: now,
      lastDate: DateTime(now.year + 2),
    );
    if (picked != null) setState(() => _deliveryDate = picked);
  }

  // Running totals shown in the items header.
  int get _lineCount => _lines.where((l) => l.skuId != null).length;
  int get _totalUnits => _lines.fold(0, (sum, l) {
        if (l.skuId == null) return sum;
        return sum + (int.tryParse(l.qty.text) ?? 0);
      });

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 820;

    if (!wide) {
      // Phones: a full-screen page, single scrolling column.
      return Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.close),
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
            ),
            title: const Text('New order'),
            actions: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: FilledButton(
                  onPressed: _busy ? null : _save,
                  child: _busy ? _spinner() : const Text('Create'),
                ),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              ..._detailsFields(),
              const SizedBox(height: 20),
              _itemsHeader(),
              const SizedBox(height: 8),
              ..._itemRows(),
              _addItemButton(),
            ],
          ),
        ),
      );
    }

    // Wide screens: a large two-pane dialog. Details stay fixed on the left;
    // only the items list on the right scrolls.
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: (size.width - 48).clamp(0.0, 1040.0),
        height: (size.height - 48).clamp(0.0, 720.0),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 12, 18),
              child: Row(
                children: [
                  const Text('New order',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Left: order details.
                  SizedBox(
                    width: 340,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _detailsFields(),
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  // Right: line items (own scroll area).
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _itemsHeader(),
                          const SizedBox(height: 12),
                          Expanded(
                            child: ListView(
                              children: [
                                ..._itemRows(),
                                const SizedBox(height: 4),
                                _addItemButton(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _busy ? null : _save,
                    child: _busy ? _spinner() : const Text('Create order'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _spinner() => const SizedBox(
      width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white));

  // Order-detail fields (dealer, warehouse, delivery date, notes), shared by
  // both layouts.
  List<Widget> _detailsFields() {
    final dealers = ref.watch(dealersProvider).value ?? const [];
    final warehouses = ref.watch(warehousesProvider).value ?? const [];
    return [
      DropdownButtonFormField<int>(
        initialValue: _dealerId,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Dealer'),
        items: [
          for (final d in dealers) DropdownMenuItem(value: d.dealerId, child: Text(d.name)),
        ],
        onChanged: (v) => setState(() => _dealerId = v),
      ),
      const SizedBox(height: 14),
      DropdownButtonFormField<int?>(
        initialValue: _warehouseId,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Warehouse (optional)'),
        items: [
          const DropdownMenuItem(value: null, child: Text('None')),
          for (final w in warehouses)
            DropdownMenuItem(value: w.warehouseId, child: Text(w.name)),
        ],
        onChanged: (v) => setState(() => _warehouseId = v),
      ),
      const SizedBox(height: 14),
      InkWell(
        onTap: _pickDate,
        borderRadius: BorderRadius.circular(9),
        child: InputDecorator(
          decoration: const InputDecoration(labelText: 'Expected delivery (optional)'),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _deliveryDate == null ? 'Select a date' : Fmt.date(_deliveryDate),
                  style: TextStyle(
                      color: _deliveryDate == null ? const Color(0xFF9AA0AA) : null),
                ),
              ),
              if (_deliveryDate != null)
                InkWell(
                  onTap: () => setState(() => _deliveryDate = null),
                  child: const Icon(Icons.clear, size: 18, color: Color(0xFF6B7280)),
                )
              else
                const Icon(Icons.calendar_today_outlined,
                    size: 18, color: Color(0xFF6B7280)),
            ],
          ),
        ),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: _notes,
        minLines: 3,
        maxLines: 5,
        decoration: const InputDecoration(
          labelText: 'Notes (optional)',
          alignLabelWithHint: true,
        ),
      ),
    ];
  }

  Widget _itemsHeader() {
    return Row(
      children: [
        const Text('ITEMS',
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF6B7280),
                letterSpacing: 0.4)),
        const Spacer(),
        Text(
          '$_lineCount ${_lineCount == 1 ? 'item' : 'items'} · ${Fmt.number(_totalUnits)} units',
          style: const TextStyle(color: Color(0xFF6B7280), fontSize: 12),
        ),
      ],
    );
  }

  List<Widget> _itemRows() {
    final skus =
        (ref.watch(skusProvider).value ?? const <Sku>[]).where((s) => s.isActive).toList();
    return [
      for (final line in _lines)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: line.skuId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Product'),
                  items: [
                    for (final s in skus)
                      DropdownMenuItem(
                        value: s.skuId,
                        child: Text('${s.name}  ·  ${s.skuCode}',
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setState(() => line.skuId = v),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 96,
                child: TextField(
                  controller: line.qty,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.right,
                  onChanged: (_) => setState(() {}), // refresh the units total
                  decoration: const InputDecoration(labelText: 'Qty'),
                ),
              ),
              IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close, color: AppTheme.red),
                onPressed: _lines.length == 1
                    ? null
                    : () => setState(() => _lines.remove(line)),
              ),
            ],
          ),
        ),
    ];
  }

  Widget _addItemButton() => Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => setState(() => _lines.add(_LineDraft())),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add item'),
        ),
      );
}

// ---------------------------------------------------------------------------
// Order detail + actions
// ---------------------------------------------------------------------------

void _openOrderDetail(BuildContext context, WidgetRef ref, int orderId) {
  showDialog(context: context, builder: (_) => _OrderDetailDialog(orderId: orderId));
}

class _OrderDetailDialog extends ConsumerWidget {
  const _OrderDetailDialog({required this.orderId});
  final int orderId;

  Future<void> _act(BuildContext context, WidgetRef ref, Future<void> Function() action,
      String okMessage) async {
    try {
      await action();
      ref.invalidate(ordersProvider);
      ref.invalidate(orderProvider(orderId));
      if (context.mounted) {
        Navigator.of(context).pop();
        showSnack(context, okMessage);
      }
    } catch (e) {
      if (context.mounted) showSnack(context, '$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(orderProvider(orderId));
    final dealerMap = ref.watch(dealerMapProvider);
    final whMap = ref.watch(warehouseMapProvider);
    final repo = ref.read(ordersRepoProvider);

    return AlertDialog(
      title: async.maybeWhen(
        data: (o) => Text('Order ${o.orderNumber}'),
        orElse: () => const Text('Order'),
      ),
      content: SizedBox(
        width: 460,
        child: AsyncValueView<Order>(
          value: async,
          onRetry: () => ref.invalidate(orderProvider(orderId)),
          builder: (o) {
            final showFulfilled =
                o.status == 'fulfilled' || o.status == 'partially_fulfilled';
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _kv('Dealer', dealerMap[o.dealerId]?.name ?? 'Dealer #${o.dealerId}'),
                  _kv(
                      'Warehouse',
                      o.warehouseId == null
                          ? '—'
                          : (whMap[o.warehouseId]?.name ?? 'WH #${o.warehouseId}')),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Status', style: TextStyle(color: Color(0xFF6B7280))),
                        StatusBadge(o.status),
                      ],
                    ),
                  ),
                  if (o.notes != null) _kv('Notes', o.notes!),
                  if (o.rejectionReason != null) _kv('Rejection', o.rejectionReason!),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      showFulfilled ? 'LINE ITEMS (picked / ordered)' : 'LINE ITEMS',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF6B7280),
                          letterSpacing: 0.4),
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final it in o.items)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(it.productName ?? 'SKU #${it.skuId}'),
                                Text(it.skuCode ?? '#${it.skuId}',
                                    style: const TextStyle(
                                        color: Color(0xFF6B7280), fontSize: 12)),
                              ],
                            ),
                          ),
                          Text(
                            showFulfilled
                                ? '${Fmt.number(it.quantityFulfilled ?? 0)} / ${Fmt.number(it.quantityRequested)} ${it.uom ?? ''}'
                                : '${Fmt.number(it.quantityRequested)} ${it.uom ?? ''}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
      actions: async.maybeWhen(
        data: (o) => [
          if (o.status == 'submitted') ...[
            TextButton(
              style: TextButton.styleFrom(foregroundColor: AppTheme.red),
              onPressed: () async {
                final reason = await _promptReason(context, 'Reason for rejection');
                if (reason == null || !context.mounted) return;
                await _act(context, ref, () => repo.reject(o.orderId, reason),
                    'Order rejected');
              },
              child: const Text('Reject'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.green),
              onPressed: () =>
                  _act(context, ref, () => repo.approve(o.orderId), 'Order approved'),
              child: const Text('Approve'),
            ),
          ],
          if (o.status == 'approved')
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.green),
              onPressed: () {
                Navigator.of(context).pop();
                showDialog(context: context, builder: (_) => _FulfilDialog(order: o));
              },
              child: const Text('Fulfil order'),
            ),
          if (o.status == 'submitted' || o.status == 'approved')
            TextButton(
              onPressed: () async {
                final ok = await _confirm(context, 'Cancel this order?');
                if (!ok || !context.mounted) return;
                await _act(context, ref, () => repo.cancel(o.orderId, null),
                    'Order cancelled');
              },
              child: const Text('Cancel order'),
            ),
          TextButton(
              onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
        ],
        orElse: () => [
          TextButton(
              onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(k, style: const TextStyle(color: Color(0xFF6B7280))),
            const SizedBox(width: 16),
            Flexible(child: Text(v, textAlign: TextAlign.right)),
          ],
        ),
      );
}

// ---------------------------------------------------------------------------
// Fulfil (picklist) flow
// ---------------------------------------------------------------------------

class _FulfilDialog extends ConsumerStatefulWidget {
  const _FulfilDialog({required this.order});
  final Order order;
  @override
  ConsumerState<_FulfilDialog> createState() => _FulfilDialogState();
}

class _FulfilDialogState extends ConsumerState<_FulfilDialog> {
  Picklist? _picklist;
  final Map<int, TextEditingController> _picks = {};
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(inventoryRepoProvider);
    try {
      var pl = await repo.picklistForOrder(widget.order.orderId);
      pl ??= await repo.generatePicklist(widget.order.orderId);
      for (final it in pl.items) {
        _picks[it.picklistItemId] =
            TextEditingController(text: '${it.quantityToPick}');
      }
      setState(() {
        _picklist = pl;
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    for (final c in _picks.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _confirmPick() async {
    final pl = _picklist!;
    final picks = <({int picklistItemId, int quantityPicked})>[
      for (final it in pl.items)
        (
          picklistItemId: it.picklistItemId,
          quantityPicked: int.tryParse(_picks[it.picklistItemId]!.text) ?? 0,
        ),
    ];
    setState(() => _busy = true);
    try {
      await ref.read(inventoryRepoProvider).completePicklist(pl.picklistId, picks);
      ref.invalidate(ordersProvider);
      ref.invalidate(orderProvider(widget.order.orderId));
      ref.invalidate(stockProvider);
      if (mounted) {
        Navigator.of(context).pop();
        showSnack(context, 'Order fulfilled');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showSnack(context, '$e', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Fulfil ${widget.order.orderNumber}'),
      content: SizedBox(
        width: 460,
        child: _loading
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()))
            : _error != null
                ? Text(_error!, style: const TextStyle(color: AppTheme.red))
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Enter how many units were actually picked. Picking draws '
                          'these down from stock. Short picks mark the order '
                          'partially fulfilled.',
                          style: TextStyle(color: Color(0xFF6B7280)),
                        ),
                        const SizedBox(height: 12),
                        for (final it in _picklist!.items)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(it.productName ?? 'SKU #${it.skuId}'),
                                      Text(
                                        '${it.skuCode ?? '#${it.skuId}'} · need ${Fmt.number(it.quantityToPick)}',
                                        style: const TextStyle(
                                            color: Color(0xFF6B7280), fontSize: 12),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 90,
                                  child: TextField(
                                    controller: _picks[it.picklistItemId],
                                    keyboardType: TextInputType.number,
                                    decoration:
                                        const InputDecoration(labelText: 'Picked'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppTheme.green),
          onPressed: (_loading || _error != null || _busy) ? null : _confirmPick,
          child: _busy
              ? const SizedBox(
                  width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Confirm pick & fulfil'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Small prompt helpers
// ---------------------------------------------------------------------------

Future<String?> _promptReason(BuildContext context, String title) async {
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'Reason'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, controller.text.trim()),
          child: const Text('Confirm'),
        ),
      ],
    ),
  );
  controller.dispose();
  return (result == null || result.isEmpty) ? (result == null ? null : 'No reason given') : result;
}

Future<bool> _confirm(BuildContext context, String message) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes')),
      ],
    ),
  );
  return ok ?? false;
}

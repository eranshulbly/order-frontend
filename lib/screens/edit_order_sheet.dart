import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/auth.dart';
import '../state/outbox.dart';
import '../state/outbox_drainer.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

/// Amend an order that is still awaiting approval: change quantities, drop
/// lines, add SKUs, edit the note.
///
/// Only reachable while the order is `submitted`. Once someone approves,
/// rejects or starts picking it, the API refuses the edit (409) — the caller
/// hides the entry point, and [_save] surfaces the error if it races.
class EditOrderSheet extends ConsumerStatefulWidget {
  const EditOrderSheet({super.key, required this.order});
  final Order order;

  @override
  ConsumerState<EditOrderSheet> createState() => _EditOrderSheetState();
}

class _EditOrderSheetState extends ConsumerState<EditOrderSheet> {
  late final Map<String, int> _qty = {
    for (final i in widget.order.items) i.skuCode: i.quantityRequested,
  };
  late final Map<String, String> _names = {
    for (final i in widget.order.items) i.skuCode: i.productName ?? i.skuCode,
  };
  late final TextEditingController _notes =
      TextEditingController(text: widget.order.notes ?? '');
  final _search = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _notes.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_qty.isEmpty) {
      setState(() => _error = 'An order needs at least one product.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final items = [
      for (final e in _qty.entries) (skuCode: e.key, quantity: e.value),
    ];
    try {
      await ref.read(ordersRepoProvider).update(
            widget.order.orderId,
            items: items,
            notes: _notes.text.trim(),
          );
      ref.invalidate(orderProvider(widget.order.orderId));
      ref.invalidate(ordersProvider);
      ref.invalidate(ordersFilteredProvider);
      if (mounted) Navigator.of(context).pop(true);
      return;
    } on ApiException catch (e) {
      // A refusal is final: the API rejects an amend once the order has been
      // approved or picked, and queueing that would only defer the same 409.
      if (e.statusCode != null) {
        if (mounted) {
          setState(() {
            _saving = false;
            _error = e.message;
          });
        }
        return;
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e';
        });
      }
      return;
    }

    // No answer from the server. Transcribing a paper order is careful work —
    // losing it to a dropped connection would mean doing it all again — so it
    // goes in the queue instead.
    try {
      final store = await ref.read(outboxStoreProvider.future);
      await store.enqueue(
        kind: OutboxKind.orderUpdate,
        userId: ref.read(authProvider).user?.userId,
        payload: {
          'order_id': widget.order.orderId,
          'notes': _notes.text.trim(),
          'items': [
            for (final it in items)
              {'sku_code': it.skuCode, 'quantity_requested': it.quantity},
          ],
        },
      );
      await ref.read(outboxDrainerProvider).drain();
      ref.invalidate(pendingCountProvider);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save these changes on this device: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Already company-scoped by the API, so this is the catalogue this user may order.
    final skus = ref.watch(skusProvider).value ?? const <Sku>[];
    final q = _search.text.trim().toLowerCase();
    final available = skus
        .where((s) => !_qty.containsKey(s.skuCode))
        .where((s) =>
            q.isEmpty ||
            s.name.toLowerCase().contains(q) ||
            s.skuCode.toLowerCase().contains(q))
        .take(20)
        .toList();

    return AlertDialog(
      title: Text('Edit ${widget.order.displayNumber}'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const SectionLabel('Products'),
              if (_qty.isEmpty)
                const Card(child: EmptyState('No products — add at least one.'))
              else
                for (final sku in _qty.keys.toList())
                  _EditLine(
                    skuCode: sku,
                    name: _names[sku] ?? sku,
                    qty: _qty[sku]!,
                    onChanged: (v) => setState(() {
                      if (v <= 0) {
                        _qty.remove(sku);
                      } else {
                        _qty[sku] = v;
                      }
                    }),
                    onRemove: () => setState(() => _qty.remove(sku)),
                  ),
              const SizedBox(height: 14),
              const SectionLabel('Add a product'),
              TextField(
                controller: _search,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search, size: 18),
                  hintText: 'Search products or code',
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              if (available.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('Nothing else to add.',
                      style: TextStyle(fontSize: 12.5, color: Color(0xFF76796F))),
                )
              else
                for (final s in available)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.name, style: const TextStyle(fontSize: 14)),
                    subtitle: Text(s.skuCode,
                        style: const TextStyle(fontSize: 12, color: Color(0xFF76796F))),
                    trailing: TextButton(
                      onPressed: () => setState(() {
                        _qty[s.skuCode] = 1;
                        _names[s.skuCode] = s.name;
                        _search.clear();
                      }),
                      child: const Text('Add'),
                    ),
                  ),
              const SizedBox(height: 14),
              const SectionLabel('Notes'),
              TextField(
                controller: _notes,
                maxLines: 2,
                decoration: const InputDecoration(
                  hintText: 'Optional note for the warehouse',
                  isDense: true,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!,
                    style: const TextStyle(color: AppTheme.red, fontSize: 12.5)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save changes'),
        ),
      ],
    );
  }
}

class _EditLine extends StatelessWidget {
  const _EditLine({
    required this.skuCode,
    required this.name,
    required this.qty,
    required this.onChanged,
    required this.onRemove,
  });

  final String skuCode;
  final String name;
  final int qty;
  final ValueChanged<int> onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                Text(skuCode,
                    style: const TextStyle(fontSize: 12, color: Color(0xFF76796F))),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.remove_circle_outline, size: 20),
            onPressed: qty > 1 ? () => onChanged(qty - 1) : null,
          ),
          SizedBox(
            width: 28,
            child: Text('$qty',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          ),
          IconButton(
            icon: const Icon(Icons.add_circle_outline, size: 20),
            onPressed: () => onChanged(qty + 1),
          ),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.delete_outline, size: 20, color: AppTheme.red),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

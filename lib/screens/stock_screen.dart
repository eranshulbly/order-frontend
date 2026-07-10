import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

class StockScreen extends ConsumerWidget {
  const StockScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stockAsync = ref.watch(stockProvider);
    final skuMap = ref.watch(skuMapProvider);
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
                  title: 'Stock',
                  subtitle: 'On-hand inventory by product and warehouse',
                  action: Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: () => _openMovement(context, ref, receive: false),
                        child: const Text('Adjust'),
                      ),
                      FilledButton.icon(
                        onPressed: () => _openMovement(context, ref, receive: true),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Receive stock'),
                      ),
                    ],
                  ),
                ),
                Card(
                  child: AsyncValueView<List<Stock>>(
                    value: stockAsync,
                    onRetry: () => ref.invalidate(stockProvider),
                    builder: (rows) {
                      if (rows.isEmpty) {
                        return const EmptyState(
                            'No stock yet. Tap “Receive stock” to record a delivery.');
                      }
                      return Column(
                        children: [
                          for (final s in rows) ...[
                            ListTile(
                              title: Text(skuMap[s.skuId]?.name ?? 'SKU #${s.skuId}'),
                              subtitle: Text(
                                '${skuMap[s.skuId]?.skuCode ?? '#${s.skuId}'}'
                                ' · ${whMap[s.warehouseId]?.name ?? 'WH #${s.warehouseId}'}',
                              ),
                              trailing: Text(
                                Fmt.number(s.quantity),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 16),
                              ),
                            ),
                            if (s != rows.last) const Divider(height: 1),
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

void _openMovement(BuildContext context, WidgetRef ref, {required bool receive}) {
  final skus = ref.read(skusProvider).value ?? const [];
  final warehouses = ref.read(warehousesProvider).value ?? const [];
  if (skus.isEmpty || warehouses.isEmpty) {
    showSnack(context, 'Add a product and warehouse first', isError: true);
    return;
  }
  showDialog(context: context, builder: (_) => _MovementDialog(receive: receive));
}

class _MovementDialog extends ConsumerStatefulWidget {
  const _MovementDialog({required this.receive});
  final bool receive;
  @override
  ConsumerState<_MovementDialog> createState() => _MovementDialogState();
}

class _MovementDialogState extends ConsumerState<_MovementDialog> {
  int? _warehouseId;
  int? _skuId;
  final _qty = TextEditingController();
  final _notes = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _qty.text = widget.receive ? '1' : '0';
  }

  @override
  void dispose() {
    _qty.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_warehouseId == null || _skuId == null) {
      showSnack(context, 'Choose a warehouse and product', isError: true);
      return;
    }
    final qty = int.tryParse(_qty.text);
    if (qty == null || (widget.receive && qty <= 0)) {
      showSnack(context, 'Enter a valid quantity', isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final repo = ref.read(inventoryRepoProvider);
      final notes = _notes.text.trim().isEmpty ? null : _notes.text.trim();
      if (widget.receive) {
        await repo.receiveStock(
            warehouseId: _warehouseId!, skuId: _skuId!, quantity: qty, notes: notes);
      } else {
        await repo.adjustStock(
            warehouseId: _warehouseId!, skuId: _skuId!, delta: qty, notes: notes);
      }
      ref.invalidate(stockProvider);
      if (mounted) {
        Navigator.of(context).pop();
        showSnack(context, 'Stock updated');
      }
    } catch (e) {
      if (mounted) showSnack(context, '$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final skus = ref.watch(skusProvider).value ?? const [];
    final warehouses = ref.watch(warehousesProvider).value ?? const [];
    final receive = widget.receive;
    return AlertDialog(
      title: Text(receive ? 'Receive stock' : 'Adjust stock'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<int>(
                initialValue: _warehouseId,
                decoration: const InputDecoration(labelText: 'Warehouse'),
                items: [
                  for (final w in warehouses)
                    DropdownMenuItem(value: w.warehouseId, child: Text(w.name)),
                ],
                onChanged: (v) => setState(() => _warehouseId = v),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: _skuId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Product'),
                items: [
                  for (final s in skus)
                    DropdownMenuItem(value: s.skuId, child: Text(s.name)),
                ],
                onChanged: (v) => setState(() => _skuId = v),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _qty,
                keyboardType: const TextInputType.numberWithOptions(signed: true),
                decoration: InputDecoration(
                    labelText: receive ? 'Quantity received' : 'Adjustment (+/-)'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _notes,
                decoration: const InputDecoration(labelText: 'Notes (optional)'),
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
          style: receive
              ? FilledButton.styleFrom(backgroundColor: AppTheme.green)
              : null,
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(
                  width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(receive ? 'Receive' : 'Apply adjustment'),
        ),
      ],
    );
  }
}

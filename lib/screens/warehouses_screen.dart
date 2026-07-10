import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/models.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

class WarehousesScreen extends ConsumerWidget {
  const WarehousesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(warehousesProvider);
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
                  title: 'Warehouses',
                  subtitle: 'Your storage locations',
                  action: FilledButton.icon(
                    onPressed: () => showDialog(
                        context: context, builder: (_) => const _NewWarehouseDialog()),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New warehouse'),
                  ),
                ),
                Card(
                  child: AsyncValueView<List<Warehouse>>(
                    value: async,
                    onRetry: () => ref.invalidate(warehousesProvider),
                    builder: (whs) {
                      if (whs.isEmpty) return const EmptyState('No warehouses yet.');
                      return Column(
                        children: [
                          for (final w in whs) ...[
                            ListTile(
                              title: Text(w.name),
                              subtitle: Text('${w.code} · ${w.address ?? '—'}'),
                              trailing: StatusBadge(w.isActive ? 'active' : 'inactive'),
                            ),
                            if (w != whs.last) const Divider(height: 1),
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

class _NewWarehouseDialog extends ConsumerStatefulWidget {
  const _NewWarehouseDialog();
  @override
  ConsumerState<_NewWarehouseDialog> createState() => _NewWarehouseDialogState();
}

class _NewWarehouseDialogState extends ConsumerState<_NewWarehouseDialog> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _address = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final code = _code.text.trim();
    final name = _name.text.trim();
    if (code.isEmpty || name.isEmpty) {
      showSnack(context, 'Code and name are required', isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(inventoryRepoProvider).createWarehouse(
            code: code,
            name: name,
            address: _address.text.trim().isEmpty ? null : _address.text.trim(),
          );
      ref.invalidate(warehousesProvider);
      if (mounted) {
        Navigator.of(context).pop();
        showSnack(context, 'Warehouse created');
      }
    } catch (e) {
      if (mounted) showSnack(context, '$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New warehouse'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
                controller: _code, decoration: const InputDecoration(labelText: 'Code')),
            const SizedBox(height: 12),
            TextField(
                controller: _name, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: 12),
            TextField(
                controller: _address,
                decoration: const InputDecoration(labelText: 'Address (optional)')),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(
                  width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Create warehouse'),
        ),
      ],
    );
  }
}

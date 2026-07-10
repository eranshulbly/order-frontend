import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../models/models.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

class ProductsScreen extends ConsumerWidget {
  const ProductsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(skusProvider);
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
                  title: 'Products',
                  subtitle: 'Parts catalogue (SKUs)',
                  action: FilledButton.icon(
                    onPressed: () =>
                        showDialog(context: context, builder: (_) => const _NewProductDialog()),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New product'),
                  ),
                ),
                Card(
                  child: AsyncValueView<List<Sku>>(
                    value: async,
                    onRetry: () => ref.invalidate(skusProvider),
                    builder: (skus) {
                      if (skus.isEmpty) return const EmptyState('No products yet.');
                      return Column(
                        children: [
                          for (final s in skus) ...[
                            ListTile(
                              title: Text(s.name),
                              subtitle: Text(
                                  '${s.skuCode} · ${s.uom ?? '—'} · ${Fmt.money(s.price)}'),
                              trailing: StatusBadge(s.isActive ? 'active' : 'inactive'),
                            ),
                            if (s != skus.last) const Divider(height: 1),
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

class _NewProductDialog extends ConsumerStatefulWidget {
  const _NewProductDialog();
  @override
  ConsumerState<_NewProductDialog> createState() => _NewProductDialogState();
}

class _NewProductDialogState extends ConsumerState<_NewProductDialog> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _uom = TextEditingController();
  final _price = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _uom.dispose();
    _price.dispose();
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
      await ref.read(catalogRepoProvider).createSku(
            skuCode: code,
            name: name,
            uom: _uom.text.trim().isEmpty ? null : _uom.text.trim(),
            price: _price.text.trim().isEmpty ? null : double.tryParse(_price.text.trim()),
          );
      ref.invalidate(skusProvider);
      if (mounted) {
        Navigator.of(context).pop();
        showSnack(context, 'Product created');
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
      title: const Text('New product'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
                controller: _code,
                decoration: const InputDecoration(labelText: 'SKU code')),
            const SizedBox(height: 12),
            TextField(
                controller: _name, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                      controller: _uom,
                      decoration:
                          const InputDecoration(labelText: 'Unit (pcs / box)')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _price,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Price (₹)'),
                  ),
                ),
              ],
            ),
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
              : const Text('Create product'),
        ),
      ],
    );
  }
}

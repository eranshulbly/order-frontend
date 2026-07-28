import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/models.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

class DealersScreen extends ConsumerWidget {
  const DealersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(dealersProvider);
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
                  title: 'Dealers',
                  subtitle: 'Customers you supply to',
                  action: FilledButton.icon(
                    onPressed: () =>
                        showDialog(context: context, builder: (_) => const _NewDealerDialog()),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New dealer'),
                  ),
                ),
                Card(
                  child: AsyncValueView<List<Dealer>>(
                    value: async,
                    onRetry: () => ref.invalidate(dealersProvider),
                    builder: (dealers) {
                      if (dealers.isEmpty) return const EmptyState('No dealers yet.');
                      return Column(
                        children: [
                          for (final d in dealers) ...[
                            ListTile(
                              title: Text(d.name),
                              subtitle: Text('${d.displayCode} · ${d.town ?? '—'}'),
                              trailing: StatusBadge(d.status),
                            ),
                            if (d != dealers.last) const Divider(height: 1),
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

class _NewDealerDialog extends ConsumerStatefulWidget {
  const _NewDealerDialog();
  @override
  ConsumerState<_NewDealerDialog> createState() => _NewDealerDialogState();
}

class _NewDealerDialogState extends ConsumerState<_NewDealerDialog> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _town = TextEditingController();
  final _phone = TextEditingController();
  final _gstin = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _town.dispose();
    _phone.dispose();
    _gstin.dispose();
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
      await ref.read(dealersRepoProvider).create(
            dealerCode: code,
            name: name,
            town: _town.text.trim().isEmpty ? null : _town.text.trim(),
            phone: _phone.text.trim().isEmpty ? null : _phone.text.trim(),
            gstin: _gstin.text.trim().isEmpty ? null : _gstin.text.trim(),
          );
      ref.invalidate(dealersProvider);
      if (mounted) {
        Navigator.of(context).pop();
        showSnack(context, 'Dealer created');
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
      title: const Text('New dealer'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                      controller: _code,
                      decoration: const InputDecoration(labelText: 'Dealer code')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                      controller: _town,
                      decoration: const InputDecoration(labelText: 'Town')),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
                controller: _name, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                      controller: _phone,
                      decoration: const InputDecoration(labelText: 'Phone')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                      controller: _gstin,
                      decoration: const InputDecoration(labelText: 'GSTIN')),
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
              : const Text('Create dealer'),
        ),
      ],
    );
  }
}

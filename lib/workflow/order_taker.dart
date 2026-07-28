import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../models/models.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';
import 'store.dart';

/// Launch the rep's order-capture flow (dealer → catalog → cart → submit).
void openOrderTaker(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const OrderTakerFlow()),
  );
}

class OrderTakerFlow extends ConsumerStatefulWidget {
  const OrderTakerFlow({super.key});
  @override
  ConsumerState<OrderTakerFlow> createState() => _OrderTakerFlowState();
}

enum _Step { dealer, catalog, cart, done }

class _OrderTakerFlowState extends ConsumerState<OrderTakerFlow> {
  _Step _step = _Step.dealer;
  Dealer? _dealer;
  final Map<String, int> _cart = {}; // skuCode -> qty
  String _dq = '';
  String _pq = '';
  int? _catId;
  String _submittedId = '';

  int get _cartUnits => _cart.values.fold(0, (a, b) => a + b);

  void _back() {
    setState(() {
      if (_step == _Step.catalog) {
        _step = _Step.dealer;
      } else if (_step == _Step.cart) {
        _step = _Step.catalog;
      } else {
        Navigator.of(context).pop();
      }
    });
  }

  bool _inStock(String skuCode) => ref.read(workflowProvider.notifier).available(skuCode) > 0;

  @override
  Widget build(BuildContext context) {
    final (title, sub) = switch (_step) {
      _Step.dealer => ('Select dealer', null),
      _Step.catalog => ('Add products', _dealer?.name),
      _Step.cart => ('Cart', _dealer?.name),
      _Step.done => ('Request submitted', null),
    };

    return Scaffold(
      appBar: AppBar(
        leading: _step == _Step.done
            ? null
            : IconButton(icon: const Icon(Icons.arrow_back), onPressed: _back),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (sub != null)
              Text(sub,
                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                  overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
      body: switch (_step) {
        _Step.dealer => _dealerStep(),
        _Step.catalog => _catalogStep(),
        _Step.cart => _cartStep(),
        _Step.done => _doneStep(),
      },
      bottomNavigationBar: _bottomBar(),
    );
  }

  // Centered, width-capped scrolling page (outer ListView keeps a bounded
  // height so inner content lays out correctly).
  Widget _page(List<Widget> children) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
            ),
          ),
        ],
      );

  // ---- dealer ----
  Widget _dealerStep() {
    final dealers = ref.watch(dealersProvider).value ?? const [];
    final q = _dq.toLowerCase();
    final list = _dq.isEmpty
        ? dealers
        : dealers
            .where((d) =>
                d.name.toLowerCase().contains(q) ||
                (d.town ?? '').toLowerCase().contains(q))
            .toList();
    return _page([
        TextField(
          decoration: const InputDecoration(
            hintText: 'Search dealer by name or area',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (v) => setState(() => _dq = v),
        ),
        const SizedBox(height: 12),
        Text(_dq.isEmpty ? 'All dealers' : '${list.length} result(s)',
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 12)),
        const SizedBox(height: 8),
        for (final d in list)
          Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: AppTheme.primary.withValues(alpha: 0.1),
                child: Text(_initials(d.name),
                    style: const TextStyle(
                        color: AppTheme.primary, fontWeight: FontWeight.w600, fontSize: 12)),
              ),
              title: Text(d.name),
              subtitle: Text(d.town ?? '—'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => setState(() {
                _dealer = d;
                _step = _Step.catalog;
                _pq = '';
                _catId = null;
              }),
            ),
          ),
        if (list.isEmpty) const EmptyState('No dealer found'),
      ],
    );
  }

  // ---- catalog ----
  Widget _catalogStep() {
    final skus =
        (ref.watch(skusProvider).value ?? const <Sku>[]).where((s) => s.isActive).toList();
    final categories = ref.watch(categoriesProvider).value ?? const [];
    ref.watch(workflowProvider); // rebuild when committed/available changes
    final q = _pq.toLowerCase();
    final list = skus.where((s) {
      if (_catId != null && s.categoryId != _catId) return false;
      if (q.isEmpty) return true;
      return s.name.toLowerCase().contains(q) || s.skuCode.toLowerCase().contains(q);
    }).toList();

    return _page([
        TextField(
          decoration: const InputDecoration(
            hintText: 'Search products or code',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (v) => setState(() => _pq = v),
        ),
        const SizedBox(height: 12),
        SearchableDropdown<int?>(
          label: 'Category',
          value: _catId,
          onSelected: (v) => setState(() => _catId = v),
          entries: [
            const DropdownMenuEntry<int?>(value: null, label: 'All categories'),
            for (final c in categories)
              DropdownMenuEntry<int?>(value: c.categoryId, label: c.name),
          ],
        ),
        const SizedBox(height: 12),
        Text('${list.length} product(s)',
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 12)),
        const SizedBox(height: 4),
        for (final s in list) _productCard(s),
        if (list.isEmpty) const EmptyState('No products match'),
      ],
    );
  }

  Widget _productCard(Sku s) {
    final q = _cart[s.skuCode] ?? 0;
    final inStock = _inStock(s.skuCode);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('${s.skuCode} · per ${s.uom ?? 'unit'}',
                      style: const TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                  const SizedBox(height: 8),
                  StatusBadge(inStock ? 'active' : 'submitted',
                      label: inStock ? 'In stock' : 'Out of stock'),
                ],
              ),
            ),
            const SizedBox(width: 8),
            q > 0
                ? _Stepper(
                    value: q,
                    onChanged: (v) => setState(() {
                      if (v <= 0) {
                        _cart.remove(s.skuCode);
                      } else {
                        _cart[s.skuCode] = v;
                      }
                    }),
                  )
                : OutlinedButton(
                    onPressed: () => setState(() => _cart[s.skuCode] = 1),
                    child: const Text('Add'),
                  ),
          ],
        ),
      ),
    );
  }

  // ---- cart ----
  Widget _cartStep() {
    final inStock = <String>[];
    final outStock = <String>[];
    for (final code in _cart.keys) {
      (_inStock(code) ? inStock : outStock).add(code);
    }
    if (_cart.isEmpty) {
      return const EmptyState('Cart is empty');
    }
    final skuMap = ref.watch(skuMapProvider);
    Widget section(String title, List<String> codes, Color color, IconData icon) {
      if (codes.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Text('$title (${codes.length})',
                  style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13)),
            ]),
          ),
          for (final code in codes)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(skuMap[code]?.name ?? code,
                                  style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text(code,
                                  style: const TextStyle(
                                      color: Color(0xFF64748B), fontSize: 12)),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, color: AppTheme.red),
                          onPressed: () => setState(() => _cart.remove(code)),
                        ),
                      ],
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: _Stepper(
                        value: _cart[code]!,
                        onChanged: (v) => setState(() {
                          if (v <= 0) {
                            _cart.remove(code);
                          } else {
                            _cart[code] = v;
                          }
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    }

    return _page([
        section('In stock', inStock, AppTheme.green, Icons.check_circle),
        section('Out of stock', outStock, AppTheme.amber, Icons.schedule),
      ],
    );
  }

  // ---- done ----
  Widget _doneStep() {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          CircleAvatar(
            radius: 32,
            backgroundColor: AppTheme.primary.withValues(alpha: 0.1),
            child: const Icon(Icons.check, color: AppTheme.primary, size: 32),
          ),
          const SizedBox(height: 18),
          const Text('Request received',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('${_dealer?.name} · $_submittedId',
              style: const TextStyle(color: Color(0xFF64748B))),
          const SizedBox(height: 10),
          const StatusBadge('submitted', label: 'Pending'),
          const SizedBox(height: 20),
          Card(
            child: const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'We’ll confirm quantities and dispatch after review. You’ll be told '
                'of any cut or held line, with the reason.',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
              ),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  // ---- bottom bar per step ----
  Widget? _bottomBar() {
    if (_step == _Step.catalog && _cartUnits > 0) {
      return _bar(
        FilledButton.icon(
          onPressed: () => setState(() => _step = _Step.cart),
          icon: const Icon(Icons.shopping_cart_outlined, size: 18),
          label: Text('View cart · $_cartUnits item${_cartUnits == 1 ? '' : 's'}'),
        ),
      );
    }
    if (_step == _Step.cart && _cart.isNotEmpty) {
      final lines = _cart.length;
      return _bar(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('$lines line${lines == 1 ? '' : 's'}',
                    style: const TextStyle(color: Color(0xFF64748B), fontSize: 13)),
                Text('$_cartUnits unit${_cartUnits == 1 ? '' : 's'}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => setState(() => _step = _Step.catalog),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add more'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(onPressed: _submit, child: const Text('Submit request')),
              ),
            ]),
          ],
        ),
      );
    }
    return null;
  }

  Widget _bar(Widget child) => SafeArea(
        minimum: const EdgeInsets.all(12),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SizedBox(width: double.infinity, child: child),
          ),
        ),
      );

  void _submit() {
    _submittedId = ref.read(workflowProvider.notifier).createOrder(_dealer!.dealerId, {..._cart});
    setState(() => _step = _Step.done);
  }
}

String _initials(String n) =>
    n.split(' ').where((w) => w.isNotEmpty).map((w) => w[0]).take(2).join();

/// Compact −/qty/+ stepper.
class _Stepper extends StatelessWidget {
  const _Stepper({required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFcbd5e1)),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove, size: 16),
            onPressed: () => onChanged(value - 1),
          ),
          SizedBox(
            width: 28,
            child: Text('$value',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add, size: 16),
            onPressed: () => onChanged(value + 1),
          ),
        ],
      ),
    );
  }
}

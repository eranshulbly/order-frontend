import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';
import 'models.dart';
import 'order_taker.dart';
import 'store.dart';

String _age(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 60) return '${d.inMinutes} min';
  return '${d.inHours} h ${(d.inMinutes % 60).toString().padLeft(2, '0')} m';
}

/// The order approvals workspace — this is the "Orders" area of the app.
class ApproverHome extends ConsumerStatefulWidget {
  const ApproverHome({super.key});
  @override
  ConsumerState<ApproverHome> createState() => _ApproverHomeState();
}

class _ApproverHomeState extends ConsumerState<ApproverHome> {
  String _filter = 'All';

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(workflowProvider);
    final dealerMap = ref.watch(dealerMapProvider);

    bool matches(WfOrder o) => switch (_filter) {
          'Pending' => o.status == WfStatus.pending,
          'On hold' => o.status == WfStatus.onHold,
          _ => true,
        };
    final orders = state.orders.where(matches).toList();

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PageHeader(
                  title: 'Order approvals',
                  subtitle: 'Review requests and confirm what to fulfil per line',
                  action: FilledButton.icon(
                    onPressed: () => openOrderTaker(context),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New order'),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final f in ['All', 'Pending', 'On hold'])
                      ChoiceChip(
                        label: Text(f),
                        selected: _filter == f,
                        onSelected: (_) => setState(() => _filter = f),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                if (orders.isEmpty)
                  const Card(child: EmptyState('Nothing here'))
                else
                  for (final o in orders)
                    Card(
                      child: ListTile(
                        title: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(o.id,
                                style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                    color: Color(0xFF64748B))),
                            StatusBadge(o.status.badgeKey, label: o.status.label),
                          ],
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(dealerMap[o.dealerId]?.name ?? 'Dealer #${o.dealerId}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 15,
                                      color: Color(0xFF0F172A))),
                              const SizedBox(height: 2),
                              Text(
                                '${o.lines.length} lines · ${o.requestedUnits} units · ${_age(o.createdAt)}'
                                '${o.status == WfStatus.confirmed ? ' · ${o.fillPct}% filled' : ''}'
                                '${o.reason != null && o.status == WfStatus.onHold ? ' · ${o.reason}' : ''}',
                                style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => ApproverDetail(orderId: o.id)),
                        ),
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

class ApproverDetail extends ConsumerStatefulWidget {
  const ApproverDetail({super.key, required this.orderId});
  final String orderId;
  @override
  ConsumerState<ApproverDetail> createState() => _ApproverDetailState();
}

class _ApproverDetailState extends ConsumerState<ApproverDetail> {
  final Map<String, int> _confirm = {};
  final _reason = TextEditingController();
  bool _init = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  int _available(String code) => ref.read(workflowProvider.notifier).available(code);

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(workflowProvider);
    final order = store.orders.firstWhere((o) => o.id == widget.orderId);
    final dealer = ref.watch(dealerMapProvider)[order.dealerId];
    final skuMap = ref.watch(skuMapProvider);
    final decided = order.status != WfStatus.pending && order.status != WfStatus.onHold;

    // Default each confirm to min(requested, available).
    if (!_init) {
      for (final l in order.lines) {
        _confirm[l.skuCode] =
            l.confirmed ?? l.requested.clamp(0, _available(l.skuCode).clamp(0, l.requested));
      }
      _init = true;
    }

    final confirmingUnits = order.lines.fold(0, (a, l) => a + (_confirm[l.skuCode] ?? 0));
    final fill = order.requestedUnits == 0
        ? 0
        : (confirmingUnits / order.requestedUnits * 100).round();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(order.id, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            Text(dealer?.name ?? 'Dealer #${order.dealerId}',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
          ],
        ),
        actions: [Center(child: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: StatusBadge(order.status.badgeKey, label: order.status.label),
        ))],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    color: const Color(0xFFF8FAFC),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          _kv('Requested', '${order.requestedUnits} units'),
                          _kv('Confirming', '$confirmingUnits units', bold: true),
                          _kv('Fill', '$fill%', bold: true),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final l in order.lines)
                    _lineCard(l, skuMap[l.skuCode]?.name ?? l.skuCode,
                        skuMap[l.skuCode]?.uom, decided),
                  if (!decided) ...[
                    const SizedBox(height: 4),
                    TextField(
                      controller: _reason,
                      decoration: const InputDecoration(
                        labelText: 'Reason to dealer (on cut / hold)',
                      ),
                    ),
                  ],
                  if (decided && order.reason != null && order.reason!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('Reason: ${order.reason}',
                        style: const TextStyle(color: Color(0xFF64748B))),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: decided ? null : _actions(order, confirmingUnits),
    );
  }

  Widget _lineCard(WfLine l, String name, String? uom, bool decided) {
    final avail = _available(l.skuCode);
    final conf = _confirm[l.skuCode] ?? l.confirmed ?? 0;
    final short = l.requested - conf;
    final availColor = avail <= 0
        ? AppTheme.red
        : (avail < l.requested ? AppTheme.amber : const Color(0xFF64748B));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('${l.skuCode} · per ${uom ?? 'unit'}',
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 12)),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    children: [
                      Text('Req ', style: _muted),
                      Text('${l.requested}', style: _strong),
                      Text(' · Avail ', style: _muted),
                      Text('$avail', style: _strong.copyWith(color: availColor)),
                      if (decided && short > 0)
                        Text(' · −$short', style: TextStyle(color: AppTheme.amber)),
                    ],
                  ),
                ),
                if (decided)
                  Text('$conf', style: const TextStyle(fontWeight: FontWeight.w700))
                else
                  _ConfInput(
                    value: conf,
                    max: avail.clamp(0, l.requested),
                    onChanged: (v) => setState(() => _confirm[l.skuCode] = v),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _actions(WfOrder order, int confirming) {
    final n = ref.read(workflowProvider.notifier);
    return SafeArea(
      minimum: const EdgeInsets.all(12),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: AppTheme.green),
                  onPressed: () {
                    n.confirm(order.id, _confirm, _reason.text.trim().isEmpty ? null : _reason.text.trim());
                    Navigator.of(context).pop();
                    showSnack(context, '${order.id} confirmed · $confirming/${order.requestedUnits} units');
                  },
                  child: Text(confirming < order.requestedUnits
                      ? 'Confirm $confirming of ${order.requestedUnits}'
                      : 'Confirm order'),
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(foregroundColor: AppTheme.amber),
                    onPressed: () => _withReason(context, 'Put on hold', (r) {
                      n.hold(order.id, r);
                      Navigator.of(context).pop();
                      showSnack(context, '${order.id} put on hold');
                    }),
                    child: const Text('Hold'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(foregroundColor: AppTheme.red),
                    onPressed: () => _withReason(context, 'Decline order', (r) {
                      n.decline(order.id, r);
                      Navigator.of(context).pop();
                      showSnack(context, '${order.id} declined');
                    }),
                    child: const Text('Decline'),
                  ),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _withReason(
      BuildContext context, String title, void Function(String?) done) async {
    final c = TextEditingController(text: _reason.text);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Reason to dealer (optional)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('OK')),
        ],
      ),
    );
    c.dispose();
    if (r != null) done(r.isEmpty ? null : r);
  }

  Widget _kv(String k, String v, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: const TextStyle(color: Color(0xFF64748B), fontSize: 13)),
            Text(v,
                style: TextStyle(
                    fontWeight: bold ? FontWeight.w700 : FontWeight.w500, fontSize: 13)),
          ],
        ),
      );
}

const _muted = TextStyle(color: Color(0xFF64748B), fontSize: 13);
const _strong = TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.w700, fontSize: 13);

/// Confirm-quantity control: −/value/+ clamped to [0, max].
class _ConfInput extends StatelessWidget {
  const _ConfInput({required this.value, required this.max, required this.onChanged});
  final int value;
  final int max;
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
            onPressed: value > 0 ? () => onChanged(value - 1) : null,
          ),
          SizedBox(
            width: 34,
            child: Text('$value',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add, size: 16),
            onPressed: value < max ? () => onChanged(value + 1) : null,
          ),
        ],
      ),
    );
  }
}

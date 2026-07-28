import 'package:flutter/material.dart';

import '../core/theme.dart';

void showLifecycleSheet(BuildContext context) {
  showModalBottomSheet(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _LifecycleSheet(),
  );
}

class _LifecycleSheet extends StatelessWidget {
  const _LifecycleSheet();

  @override
  Widget build(BuildContext context) {
    Widget node(Color border, String who, String title, String desc) => Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: border),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(who.toUpperCase(),
                  style: const TextStyle(
                      fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF94A3B8))),
              const SizedBox(height: 4),
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              const SizedBox(height: 2),
              Text(desc, style: const TextStyle(color: Color(0xFF64748B), fontSize: 12.5)),
            ],
          ),
        );
    const arrow = Icon(Icons.arrow_downward, color: Color(0xFF94A3B8));

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Order lifecycle',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  const Text(
                      'How a request moves from Pending to a decision — and why parallel orders stay safe.',
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
                  const SizedBox(height: 16),
                  node(const Color(0xFFE2E8F0), 'Person', 'Pending',
                      'Rep submits the request. Nothing promised; it waits in the approver’s queue.'),
                  const Center(child: arrow),
                  const SizedBox(height: 10),
                  node(AppTheme.green, 'Person', 'Confirmed',
                      'Approved. If some lines are cut, the confirmed numbers show it. Stock is committed here.'),
                  node(AppTheme.amber, 'Person', 'On hold',
                      'Parked on purpose — usually balance or awaiting stock. Returns to Pending when cleared.'),
                  node(AppTheme.red, 'Person', 'Declined',
                      'Not this cycle. May be re-submitted later.'),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Why parallel orders are safe',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                        SizedBox(height: 6),
                        Text(
                          'A Pending order reserves no stock, so any number of reps can capture at '
                          'once without clashing. Stock is only committed at Confirmed, where '
                          'Available (on-hand minus committed) drops. That one boundary keeps '
                          'concurrent ordering safe and the dealer’s expectation honest.',
                          style: TextStyle(color: Color(0xFF334155), fontSize: 12.5, height: 1.45),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/background_upload.dart';
import '../core/theme.dart';
import '../state/outbox.dart';
import '../state/outbox_drainer.dart';

/// Makes the queue visible.
///
/// Queuing work silently would be a worse bargain than the failures it replaces:
/// a rep who cannot tell whether an order left the phone has no way to answer a
/// dealer asking about it. So two things are always on screen when they apply —
/// how much is still to send, and anything that has given up and needs a person.
///
/// Nothing here is modal, because neither state blocks the rep from working.
class OutboxBanner extends ConsumerWidget {
  const OutboxBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(pendingCountProvider).value ?? 0;
    final failed = ref.watch(failedOutboxProvider).value ?? const <OutboxItem>[];

    if (pending == 0 && failed.isEmpty) return const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Failures come first: they are the only part that needs a decision.
        if (failed.isNotEmpty) _AttentionCard(items: failed),
        if (pending > 0) ...[
          _PendingCard(count: pending),
          // Only shown when something is actually waiting. Telling a rep about
          // battery settings when their queue is empty is noise; telling them
          // while an order is stuck is the explanation they need.
          const _BackgroundSendingWarning(),
        ],
      ],
    );
  }
}

/// Warns when the OS will not let queued work run with the app closed.
///
/// On Xiaomi, Vivo, Oppo and Realme handsets — most of an Indian field fleet —
/// background delivery silently never runs until someone grants autostart by
/// hand. Without this the rep sees only that their orders are not arriving.
class _BackgroundSendingWarning extends ConsumerWidget {
  const _BackgroundSendingWarning();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(backgroundSendingStatusProvider).value;
    if (status == null || status.isHealthy) return const SizedBox.shrink();

    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      color: const Color(0xFFFDF6E3),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            const Icon(Icons.battery_alert, size: 20, color: Color(0xFF8A6D1F)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Background sending is blocked',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    status.needsAutostart
                        ? 'On ${status.manufacturer} phones, allow Autostart and turn '
                            'off battery saving for OrderHub so orders send while '
                            'the app is closed.'
                        : 'Turn off battery optimisation for OrderHub so orders '
                            'send while the app is closed.',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF8A6D1F)),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: openBatterySettings,
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF8A6D1F),
              ),
              child: const Text('Fix'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingCard extends ConsumerWidget {
  const _PendingCard({required this.count});
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      color: const Color(0xFFF5F3ED),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            const Icon(Icons.schedule_send, size: 20, color: AppTheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$count ${count == 1 ? 'item' : 'items'} waiting to send',
                    style: const TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  // The reassurance is the point: a rep who thinks something is
                  // stuck will re-enter the order, and then there are two.
                  const Text(
                    'These send by themselves once you have signal.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF76796F)),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () async {
                await ref.read(outboxDrainerProvider).drain();
                ref.invalidate(pendingCountProvider);
                ref.invalidate(failedOutboxProvider);
              },
              child: const Text('Send now'),
            ),
          ],
        ),
      ),
    );
  }
}

class _AttentionCard extends ConsumerWidget {
  const _AttentionCard({required this.items});
  final List<OutboxItem> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      color: const Color(0xFFFDF1EE),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.error_outline, size: 20, color: AppTheme.red),
                const SizedBox(width: 10),
                Text(
                  '${items.length} ${items.length == 1 ? 'item needs' : 'items need'} your attention',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final item in items) _FailedRow(item: item),
          ],
        ),
      ),
    );
  }
}

class _FailedRow extends ConsumerWidget {
  const _FailedRow({required this.item});
  final OutboxItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> refresh() async {
      ref.invalidate(pendingCountProvider);
      ref.invalidate(failedOutboxProvider);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item.describe,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          if (item.lastError != null)
            Text(
              // The server's own words. A rep can often act on "dealer is
              // inactive"; they can do nothing at all with "error".
              item.lastError!,
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF76796F)),
            ),
          Row(
            children: [
              TextButton(
                onPressed: () async {
                  final store = await ref.read(outboxStoreProvider.future);
                  // Same idempotency key as before, so if an earlier attempt did
                  // land this replays that response rather than duplicating.
                  await store.retry(item.id);
                  await ref.read(outboxDrainerProvider).drain();
                  await refresh();
                },
                child: const Text('Try again'),
              ),
              TextButton(
                onPressed: () => _confirmDiscard(context, ref, refresh),
                style: TextButton.styleFrom(foregroundColor: AppTheme.red),
                child: const Text('Discard'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Discarding destroys work the rep did in front of a dealer, so it is the one
  /// action here that asks first.
  Future<void> _confirmDiscard(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() refresh,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard this?'),
        content: Text(
          '${item.describe} has not reached the office and will be deleted from '
          'this phone. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.red),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final store = await ref.read(outboxStoreProvider.future);
    await store.discard(item.id);
    await refresh();
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/location.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/auth.dart';
import '../state/repositories.dart';
import '../state/visit.dart';
import '../widgets/analytics.dart';
import '../widgets/common.dart';

/// Home screen for a salesperson who is not currently checked in: pick the
/// dealer you've reached and check in. Location is captured with the check-in.
/// On success the visit state changes and the router moves you into the dealer
/// session automatically.
class CheckInScreen extends ConsumerStatefulWidget {
  const CheckInScreen({super.key});

  @override
  ConsumerState<CheckInScreen> createState() => _CheckInScreenState();
}

class _CheckInScreenState extends ConsumerState<CheckInScreen> {
  int? _dealerId;
  bool _busy = false;

  Future<void> _showLocationBlocked(LocationException e) async {
    final canOpenSettings = e.reason == LocationFailure.deniedForever ||
        e.reason == LocationFailure.serviceDisabled;
    final retry = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Location required'),
        content: Text(e.message),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          if (canOpenSettings)
            TextButton(
              onPressed: () {
                locationService.openSettingsFor(e.reason);
                Navigator.of(ctx).pop(false);
              },
              child: const Text('Open settings'),
            ),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Try again')),
        ],
      ),
    );
    if (retry == true && mounted) await _checkIn();
  }

  Future<void> _checkIn() async {
    if (_dealerId == null) return;
    setState(() => _busy = true);

    final Fix fix;
    try {
      fix = await locationService.current();
    } on LocationException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        await _showLocationBlocked(e);
      }
      return;
    }

    try {
      await ref.read(visitProvider.notifier).checkIn(
            dealerId: _dealerId!,
            latitude: fix.latitude,
            longitude: fix.longitude,
            accuracyM: fix.accuracyM,
          );
      // Router redirect moves us into the dealer session on the state change.
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showSnack(context, '$e', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;
    final dealers = ref.watch(dealersProvider).value ?? const <Dealer>[];

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                  color: AppTheme.primary, borderRadius: BorderRadius.circular(8)),
              alignment: Alignment.center,
              child: const Text('O',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
            ),
            const SizedBox(width: 10),
            const Text('OrderHub',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ],
        ),
        actions: [
          if (user != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(user.username,
                    style: const TextStyle(color: Color(0xFF6B7280))),
              ),
            ),
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout),
            onPressed: () => ref.read(authProvider.notifier).logout(),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // This month's target achievement for the signed-in exec.
                ref.watch(mySummaryProvider).maybeWhen(
                      data: (s) => Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: AchievementCard(title: 'My sales this month', summary: s),
                      ),
                      orElse: () => const SizedBox.shrink(),
                    ),
                Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.pin_drop_outlined, color: AppTheme.primary),
                        SizedBox(width: 10),
                        Text('Check in to a dealer',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Select the dealer you have reached to start your visit.',
                      style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
                    ),
                    const SizedBox(height: 20),
                    PickerField<int?>(
                      label: 'Dealer',
                      value: _dealerId,
                      placeholder: 'Select dealer',
                      searchable: true,
                      icon: Icons.handshake_outlined,
                      options: [
                        for (final d in dealers)
                          PickerOption<int?>(d.dealerId, d.name, subtitle: d.displayCode),
                      ],
                      onSelected: (v) => setState(() => _dealerId = v),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: (_dealerId == null || _busy) ? null : _checkIn,
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      icon: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.login),
                      label: Text(_busy ? 'Checking in…' : 'Check in'),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Your location and time are recorded at check-in.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                    ),
                  ],
                ),
              ),
            ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

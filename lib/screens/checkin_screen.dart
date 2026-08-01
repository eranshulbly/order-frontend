import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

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
  bool _capturingLocation = false;

  /// Photograph the dealer's shopfront and send it, with the device's GPS fix,
  /// for admin approval. Camera only — a gallery pick could be any old photo
  /// taken anywhere, which defeats the point of proving where the shop is.
  Future<void> _captureDealerLocation(Dealer dealer) async {
    setState(() => _capturingLocation = true);
    try {
      final shot = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (shot == null) return; // cancelled at the camera

      final Fix fix;
      try {
        fix = await locationService.current();
      } on LocationException catch (e) {
        if (mounted) await _showLocationBlocked(e, retry: false);
        return;
      }

      await ref.read(dealersRepoProvider).submitLocationPhoto(
            dealerId: dealer.dealerId,
            photoPath: shot.path,
            latitude: fix.latitude,
            longitude: fix.longitude,
            accuracyM: fix.accuracyM,
          );
      // Reflect the new 'pending' status without a manual refresh.
      ref.invalidate(dealersProvider);
      if (mounted) {
        showSnack(context, 'Location sent for admin approval.');
      }
    } catch (e) {
      if (mounted) showSnack(context, '$e', isError: true);
    } finally {
      if (mounted) setState(() => _capturingLocation = false);
    }
  }

  /// [retry] re-runs check-in on "Try again"; the location-capture path passes
  /// false, since retrying there would need a fresh photo too.
  Future<void> _showLocationBlocked(LocationException e, {bool retry = true}) async {
    final canOpenSettings = e.reason == LocationFailure.deniedForever ||
        e.reason == LocationFailure.serviceDisabled;
    final again = await showDialog<bool>(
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
    if (retry && again == true && mounted) await _checkIn();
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

  /// Nothing to prompt for once coordinates are on file.
  bool _locationKnown(Dealer d) => d.locationStatus == 'stored';

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;
    final dealersAsync = ref.watch(dealersProvider);
    final dealers = dealersAsync.value ?? const <Dealer>[];
    Dealer? found;
    for (final d in dealers) {
      if (d.dealerId == _dealerId) found = d;
    }
    // final, so it stays promoted inside the callback below.
    final selected = found;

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
                    // The picker alone can't distinguish "still loading" from
                    // "your account has no dealers" from "the request failed" —
                    // all three render as an empty list. Say which it is.
                    if (dealers.isEmpty)
                      _DealerListNote(
                        state: dealersAsync,
                        onRetry: () => ref.invalidate(dealersProvider),
                      ),
                    // Only for dealers the backend has no coordinates for.
                    if (selected != null && !_locationKnown(selected)) ...[
                      const SizedBox(height: 14),
                      _LocationPrompt(
                        dealer: selected,
                        busy: _capturingLocation,
                        onCapture: () => _captureDealerLocation(selected),
                      ),
                    ],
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

/// Explains an empty dealer picker: still loading, genuinely empty, or failed.
/// Without this a rep sees a picker they can't use and no reason why.
class _DealerListNote extends StatelessWidget {
  const _DealerListNote({required this.state, required this.onRetry});

  final AsyncValue<List<Dealer>> state;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final (icon, text, color, canRetry) = switch (state) {
      AsyncValue(hasError: true, :final error) => (
          Icons.error_outline,
          '$error',
          AppTheme.red,
          true,
        ),
      AsyncValue(isLoading: true) => (
          Icons.hourglass_top,
          'Loading dealers…',
          const Color(0xFF6B7280),
          false,
        ),
      _ => (
          Icons.info_outline,
          'No dealers are assigned to you yet. Ask an admin to add dealers to '
              'your account.',
          AppTheme.amber,
          true,
        ),
    };

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 12.5, height: 1.35, color: Color(0xFF6B7280)),
            ),
          ),
          if (canRetry)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Retry', style: TextStyle(fontSize: 12.5)),
            ),
        ],
      ),
    );
  }
}

/// Shown under the dealer picker when the backend holds no coordinates for the
/// selected dealer: invites the rep to photograph the shopfront so an admin can
/// approve it as that dealer's location. Once submitted it shows the pending
/// state instead, so a rep doesn't send the same dealer twice.
class _LocationPrompt extends StatelessWidget {
  const _LocationPrompt({
    required this.dealer,
    required this.busy,
    required this.onCapture,
  });

  final Dealer dealer;
  final bool busy;
  final VoidCallback onCapture;

  @override
  Widget build(BuildContext context) {
    final pending = dealer.locationPending;
    final color = pending ? AppTheme.green : AppTheme.amber;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(pending ? Icons.hourglass_top : Icons.wrong_location_outlined,
                  size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  pending
                      ? 'Location sent — waiting for admin approval.'
                      : "This dealer's location isn't recorded yet.",
                  style: const TextStyle(fontSize: 12.5, height: 1.35),
                ),
              ),
            ],
          ),
          if (!pending) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: busy ? null : onCapture,
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(42)),
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.add_a_photo_outlined, size: 18),
              label: Text(busy ? 'Sending…' : 'Capture location photo'),
            ),
            const SizedBox(height: 6),
            const Text(
              'Photograph the shopfront. Your GPS position is attached and sent '
              'for approval.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: Color(0xFF6B7280)),
            ),
          ],
        ],
      ),
    );
  }
}

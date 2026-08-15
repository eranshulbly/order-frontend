import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../core/geo_stamp.dart';
import '../core/location.dart';
import '../core/photo.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/auth.dart';
import '../state/outbox.dart';
import '../state/outbox_drainer.dart';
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

  /// The worst fix accepted as proof of a shop's position. A GPS fix outdoors is
  /// typically under 20 m; anything past this is a network or cell-tower guess,
  /// which is not something to write into a dealer record permanently.
  static const double _locationProofAccuracyM = 200;

  /// Photograph the dealer's shopfront and send it, with the device's GPS fix,
  /// for admin approval. Camera only — a gallery pick could be any old photo
  /// taken anywhere, which defeats the point of proving where the shop is — and
  /// the fix is stamped into the image before it goes.
  Future<void> _captureDealerLocation(Dealer dealer) async {
    setState(() => _capturingLocation = true);
    try {
      final shot = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 2400,
      );
      if (shot == null) return; // cancelled at the camera

      // A live fix only, and not a rough one: whatever comes back here is what
      // an admin will approve as this shop's permanent coordinates.
      final Fix fix;
      try {
        fix = await locationService.current(
          allowLastKnown: false,
          maxAccuracyM: _locationProofAccuracyM,
        );
      } on LocationException catch (e) {
        if (mounted) await _showLocationBlocked(e, retry: false);
        return;
      }

      // Burn the fix into the photo, so the image is evidence on its own rather
      // than a picture with claims attached to it.
      final stamped = await stampPhotoWithLocation(
        photoPath: shot.path,
        fix: fix,
        dealerName: dealer.name,
      );

      // Move it into app-owned storage before queueing. The stamped file sits
      // beside the picker's temp copy, which Android may reclaim at any point —
      // fine when the upload was immediate, fatal now that it can wait hours.
      //
      // Archive tier: this is evidence an admin will approve as a shop's
      // permanent coordinates, so it keeps its resolution and colour. The stamp
      // panel has to stay readable at a glance.
      final prepared =
          await preparePhoto(stamped.path, tier: PhotoTier.archive);

      final store = await ref.read(outboxStoreProvider.future);
      await store.enqueue(
        kind: OutboxKind.dealerLocationPhoto,
        userId: ref.read(authProvider).user?.userId,
        filePath: prepared.file.path,
        payload: {
          'dealer_id': dealer.dealerId,
          'name': dealer.name,
          'latitude': fix.latitude,
          'longitude': fix.longitude,
          'accuracy_m': fix.accuracyM,
        },
      );
      final result = await ref.read(outboxDrainerProvider).drain();

      // Reflect the new 'pending' status without a manual refresh.
      ref.invalidate(dealersProvider);
      ref.invalidate(pendingCountProvider);
      if (mounted) {
        showSnack(
          context,
          result.sent > 0
              ? 'Location sent for admin approval.'
              : 'Location saved — it will send once you have signal.',
        );
      }
    } catch (e) {
      if (mounted) showSnack(context, '$e', isError: true);
    } finally {
      if (mounted) setState(() => _capturingLocation = false);
    }
  }

  /// Open the "add a new dealer" sheet. On a successful submission the dealer
  /// list is refreshed (the new one stays hidden until approved) and the rep is
  /// told it's gone for approval.
  Future<void> _showAddDealer() async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _AddDealerSheet(),
    );
    if (created == true) {
      ref.invalidate(dealersProvider);
      if (mounted) showSnack(context, 'New dealer sent for admin approval.');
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

    // Captured before the await: an offline check-in has no server response to
    // name the dealer from, and the pending list has to say which shop it was.
    final selectedDealerName = (ref.read(dealersProvider).value ?? const <Dealer>[])
        .where((d) => d.dealerId == _dealerId)
        .map((d) => d.name)
        .firstOrNull;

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
            dealerName: selectedDealerName,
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
                    style: const TextStyle(color: Color(0xFF76796F))),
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
                      style: TextStyle(fontSize: 13, color: Color(0xFF76796F)),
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
                      style: TextStyle(fontSize: 12, color: Color(0xFF76796F)),
                    ),
                    const SizedBox(height: 12),
                    const Divider(height: 1, color: Color(0xFFEBE8E1)),
                    const SizedBox(height: 4),
                    // Reached a dealer that isn't on the list? Propose it here; it
                    // goes to an admin for approval before it can be checked into.
                    TextButton.icon(
                      onPressed: _busy ? null : _showAddDealer,
                      icon: const Icon(Icons.add_business_outlined, size: 18),
                      label: const Text('Dealer not listed? Add a new dealer'),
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
          const Color(0xFF76796F),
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
              style: const TextStyle(fontSize: 12.5, height: 1.35, color: Color(0xFF76796F)),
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
              style: TextStyle(fontSize: 11.5, color: Color(0xFF76796F)),
            ),
          ],
        ],
      ),
    );
  }
}

/// Bottom sheet for proposing a new dealer from the field: a name and a shopfront
/// photo (camera only, so it's genuine proof of place). On submit it captures the
/// device's GPS fix and sends all three for admin approval; the dealer is created
/// inactive and stays hidden until an admin approves it. Pops `true` on success.
class _AddDealerSheet extends ConsumerStatefulWidget {
  const _AddDealerSheet();

  @override
  ConsumerState<_AddDealerSheet> createState() => _AddDealerSheetState();
}

class _AddDealerSheetState extends ConsumerState<_AddDealerSheet> {
  final _name = TextEditingController();
  String? _photoPath;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _takePhoto() async {
    try {
      final shot = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 2400,
      );
      if (shot == null) return;
      // Into app-owned storage immediately: this photo may sit in the queue for
      // hours, and the picker's own copy lives somewhere Android can reclaim.
      // Archive tier — a shopfront an admin has to recognise, not a text scan.
      final prepared = await preparePhoto(shot.path, tier: PhotoTier.archive);
      if (mounted) setState(() => _photoPath = prepared.file.path);
    } catch (e) {
      if (mounted) showSnack(context, '$e', isError: true);
    }
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    if (name.length < 2) {
      showSnack(context, 'Enter the dealer name.', isError: true);
      return;
    }
    if (_photoPath == null) {
      showSnack(context, 'Take a photo of the shopfront.', isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final Fix fix;
      try {
        fix = await locationService.current();
      } on LocationException catch (e) {
        if (mounted) {
          setState(() => _busy = false);
          showSnack(context, e.message, isError: true);
        }
        return;
      }
      // Queued rather than sent. A rep proposing a dealer is standing outside an
      // unfamiliar shop — often exactly where signal is worst — and losing the
      // name and photo to a failed request means going back another day.
      final store = await ref.read(outboxStoreProvider.future);
      await store.enqueue(
        kind: OutboxKind.dealerPropose,
        userId: ref.read(authProvider).user?.userId,
        filePath: _photoPath,
        payload: {
          'name': name,
          'latitude': fix.latitude,
          'longitude': fix.longitude,
          'accuracy_m': fix.accuracyM,
        },
      );
      await ref.read(outboxDrainerProvider).drain();
      ref.invalidate(pendingCountProvider);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showSnack(context, '$e', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasPhoto = _photoPath != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 4, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.add_business_outlined, color: AppTheme.primary),
              SizedBox(width: 10),
              Text('Add a new dealer',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'The dealer is created inactive and sent to an admin for approval. '
            'It appears in your list once approved.',
            style: TextStyle(fontSize: 13, color: Color(0xFF76796F)),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Dealer name',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _busy ? null : _takePhoto,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              foregroundColor: hasPhoto ? AppTheme.green : null,
              side: hasPhoto ? const BorderSide(color: AppTheme.green) : null,
            ),
            icon: Icon(hasPhoto ? Icons.check_circle : Icons.photo_camera_outlined),
            label:
                Text(hasPhoto ? 'Photo captured — retake' : 'Take shopfront photo'),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.send_outlined),
            label: Text(_busy ? 'Sending…' : 'Send for approval'),
          ),
          const SizedBox(height: 6),
          const Text(
            'Your GPS location is captured when you send.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Color(0xFF76796F)),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../core/location.dart';
import '../core/photo.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/auth.dart';
import '../state/outbox.dart';
import '../state/outbox_drainer.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

/// Capture flow for companies whose reps take orders on paper.
///
/// Pick the dealer, photograph (or upload) the sheet, submit. The order is
/// created with no line items in `submitted`; the back office transcribes
/// it later. Location is mandatory, as it is for itemised orders.
class PhotoOrderFlow extends ConsumerStatefulWidget {
  const PhotoOrderFlow({super.key, this.presetDealer});

  /// When set (during a dealer check-in), the dealer is fixed to this one.
  final Dealer? presetDealer;

  @override
  ConsumerState<PhotoOrderFlow> createState() => _PhotoOrderFlowState();
}

class _PhotoOrderFlowState extends ConsumerState<PhotoOrderFlow> {
  final _picker = ImagePicker();
  final _notes = TextEditingController();
  late Dealer? _dealer = widget.presetDealer;
  PreparedPhoto? _photo;
  bool _submitting = false;

  /// Set once the order is safely in the outbox; [_delivered] says whether it
  /// also reached the server before this screen appeared. Either way the rep is
  /// finished and has nothing further to do.
  bool _queued = false;
  bool _delivered = false;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    try {
      // Capture near-full resolution and let preparePhoto do the reducing: it
      // knows the legibility floor for handwriting, and image_picker's own
      // resize would have already thrown away detail before we got a say.
      final shot = await _picker.pickImage(source: source, maxWidth: 2400);
      if (shot == null) return;

      // Prepare immediately rather than at submit. Two reasons: the file lands
      // in app-owned storage before Android can reclaim the picker's cache
      // entry, and the rep sees the size they are about to send while they can
      // still retake it.
      final prepared = await preparePhoto(shot.path);
      if (mounted) setState(() => _photo = prepared);
    } catch (e) {
      if (mounted) showSnack(context, 'Could not open the camera: $e', isError: true);
    }
  }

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
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          if (canOpenSettings)
            TextButton(
              onPressed: () {
                locationService.openSettingsFor(e.reason);
                Navigator.of(ctx).pop(false);
              },
              child: const Text('Open settings'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Try again'),
          ),
        ],
      ),
    );
    if (retry == true && mounted) await _submit();
  }

  Future<void> _submit() async {
    if (_dealer == null || _photo == null) return;
    setState(() => _submitting = true);

    final Fix fix;
    try {
      fix = await locationService.current();
    } on LocationException catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        await _showLocationBlocked(e);
      }
      return;
    }

    // Queued, not sent. A paper order is the case that most needs this: it
    // carries an image, so it is the slowest thing the app uploads and the most
    // likely to be interrupted. The photo already lives in app-owned storage, so
    // the queue can hold a reference to it for as long as it takes.
    try {
      final store = await ref.read(outboxStoreProvider.future);
      await store.enqueue(
        kind: OutboxKind.orderPhoto,
        userId: ref.read(authProvider).user?.userId,
        filePath: _photo!.file.path,
        payload: {
          'dealer_id': _dealer!.dealerId,
          'dealer_name': _dealer!.name,
          'latitude': fix.latitude,
          'longitude': fix.longitude,
          'location_accuracy_m': fix.accuracyM,
          // See create_order_flow: provenance and capture time travel with the
          // coordinates so a deferred order can still be audited honestly.
          'location_source': fix.source.name,
          'location_age_s': fix.age.inSeconds,
          'location_is_mocked': fix.isMocked,
          'captured_at': DateTime.now().toIso8601String(),
          if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
        },
      );

      final result = await ref.read(outboxDrainerProvider).drain();

      ref.invalidate(ordersProvider);
      ref.invalidate(ordersFilteredProvider);
      ref.invalidate(pendingCountProvider);
      if (mounted) {
        setState(() {
          _queued = true;
          _delivered = result.sent > 0;
        });
      }
    } catch (e) {
      // The queue write itself failed — a full disk. Unlike a network failure,
      // this genuinely means nothing was recorded, so the rep must know.
      if (mounted) {
        setState(() => _submitting = false);
        showSnack(context, 'Could not save the order on this device: $e',
            isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_queued) return _success();

    final dealers = ref.watch(dealersProvider).value ?? const <Dealer>[];
    final ready = _dealer != null && _photo != null && !_submitting;

    return Scaffold(
      appBar: AppBar(title: const Text('CAPTURE PAPER ORDER')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Dealer is fixed during a check-in; only offer the picker otherwise.
          if (widget.presetDealer == null) ...[
            const SectionLabel('Dealer'),
            PickerField<Dealer?>(
              label: 'Dealer',
              value: _dealer,
              placeholder: 'Select dealer',
              searchable: true,
              icon: Icons.handshake_outlined,
              options: [
                for (final d in dealers)
                  PickerOption<Dealer?>(d, d.name, subtitle: d.displayCode),
              ],
              onSelected: (d) => setState(() => _dealer = d),
            ),
            const SizedBox(height: 20),
          ],
          const SectionLabel('Photo of the order'),
          _photoBox(),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _submitting ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('Take photo'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _submitting ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('Upload'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const SectionLabel('Notes (optional)'),
          TextField(
            controller: _notes,
            maxLines: 2,
            decoration: const InputDecoration(
              hintText: 'Anything the back office should know',
              isDense: true,
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: ready ? _submit : null,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: _submitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Text('Submit order'),
          ),
          const SizedBox(height: 8),
          const Text(
            'Your location is recorded with the order.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Color(0xFF76796F)),
          ),
        ],
      ),
    );
  }

  Widget _photoBox() {
    if (_photo == null) {
      return Container(
        height: 180,
        decoration: BoxDecoration(
          color: const Color(0xFFEBE8E1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFEBE8E1)),
        ),
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.receipt_long_outlined, size: 34, color: Color(0xFF9A9C92)),
              SizedBox(height: 8),
              Text('No photo yet',
                  style: TextStyle(fontSize: 13, color: Color(0xFF76796F))),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          alignment: Alignment.topRight,
          children: [
            GestureDetector(
              // Checking legibility is the whole reason to look at this photo, and
              // a 240px-tall thumbnail cannot answer it. Tapping opens a zoomable
              // full view so the rep can confirm the quantities are readable
              // before they walk away from the counter.
              onTap: () => showDialog<void>(
                context: context,
                builder: (_) => Dialog(
                  insetPadding: const EdgeInsets.all(12),
                  child: InteractiveViewer(
                    maxScale: 6,
                    child: Image.file(_photo!.file),
                  ),
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.file(
                  _photo!.file,
                  height: 240,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(6),
              child: CircleAvatar(
                backgroundColor: Colors.black54,
                radius: 16,
                child: IconButton(
                  iconSize: 16,
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: _submitting ? null : _discard,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        // The warning that matters most. Unreadable order photos are almost
        // always blurred or badly lit, not over-compressed — and the only moment
        // it can be fixed for free is now, while the rep is still standing in
        // front of the sheet. Once they leave it costs a phone call and a second
        // visit.
        if (_photo!.looksBlurry)
          Container(
            margin: const EdgeInsets.only(top: 2),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFFDF6E3),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(Icons.blur_on, size: 18, color: Color(0xFF8A6D1F)),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'This looks blurry. Tap the photo to check you can read the '
                    'quantities — retake it now if not.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF8A6D1F)),
                  ),
                ),
                TextButton(
                  onPressed: _submitting
                      ? null
                      : () {
                          _discard();
                          _pick(ImageSource.camera);
                        },
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: const Color(0xFF8A6D1F),
                  ),
                  child: const Text('Retake', style: TextStyle(fontSize: 12.5)),
                ),
              ],
            ),
          ),
        // Reps work on metered connections and know what a slow send feels like.
        // Showing the size while they can still retake it turns "why is this
        // taking so long" into a decision they get to make.
        Text(
          'Ready to send · ${_photo!.bytes ~/ 1024} KB',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11.5, color: Color(0xFF76796F)),
        ),
      ],
    );
  }

  /// Drop a rejected capture from disk as well as from state, so retakes do not
  /// accumulate in app storage.
  void _discard() {
    final previous = _photo;
    setState(() => _photo = null);
    if (previous != null) discardPhoto(previous.file);
  }

  Widget _success() {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_delivered ? Icons.check_circle : Icons.schedule_send,
                  size: 56, color: AppTheme.green),
              const SizedBox(height: 14),
              Text(_delivered ? 'Order captured' : 'Order saved',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                _delivered
                    ? '${_dealer?.name ?? ''} · awaiting entry by the back office'
                    : '${_dealer?.name ?? ''} · the photo will send by itself '
                        'once you have a connection',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: Color(0xFF76796F)),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../core/location.dart';
import '../core/theme.dart';
import '../models/models.dart';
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
  XFile? _photo;
  Order? _created;
  bool _submitting = false;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    try {
      // Downscale on the device: full-resolution phone photos are ~5MB and the
      // paper only has to be legible.
      final shot = await _picker.pickImage(
        source: source,
        maxWidth: 2000,
        imageQuality: 85,
      );
      if (shot != null) setState(() => _photo = shot);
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

    try {
      final order = await ref.read(ordersRepoProvider).createFromPhoto(
            dealerId: _dealer!.dealerId,
            photoPath: _photo!.path,
            latitude: fix.latitude,
            longitude: fix.longitude,
            accuracyM: fix.accuracyM,
            notes: _notes.text.trim(),
          );
      ref.invalidate(ordersProvider);
      ref.invalidate(ordersFilteredProvider);
      if (mounted) setState(() => _created = order);
    } catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        showSnack(context, '$e', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_created != null) return _success();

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
    return Stack(
      alignment: Alignment.topRight,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.file(
            File(_photo!.path),
            height: 240,
            width: double.infinity,
            fit: BoxFit.cover,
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
              onPressed: _submitting ? null : () => setState(() => _photo = null),
            ),
          ),
        ),
      ],
    );
  }

  Widget _success() {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle, size: 56, color: AppTheme.green),
              const SizedBox(height: 14),
              Text('Order ${_created!.displayNumber} captured',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                '${_dealer?.name ?? ''} · awaiting entry by the back office',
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

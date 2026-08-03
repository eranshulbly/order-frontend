import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../core/api_client.dart';
import '../core/config.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/auth.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

/// Fix a captured paper order before the back office enters it: change the
/// dealer, edit the note, or retake the photo. Reachable only while the order
/// is still `submitted` (before approval); the API refuses afterwards.
class EditPhotoOrderSheet extends ConsumerStatefulWidget {
  const EditPhotoOrderSheet({super.key, required this.order});
  final Order order;

  @override
  ConsumerState<EditPhotoOrderSheet> createState() => _EditPhotoOrderSheetState();
}

class _EditPhotoOrderSheetState extends ConsumerState<EditPhotoOrderSheet> {
  final _picker = ImagePicker();
  late final TextEditingController _notes =
      TextEditingController(text: widget.order.notes ?? '');
  late int? _dealerId = widget.order.dealerId;
  XFile? _newPhoto;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _retake(ImageSource source) async {
    try {
      final shot = await _picker.pickImage(
        source: source,
        maxWidth: 2000,
        imageQuality: 85,
      );
      if (shot != null) setState(() => _newPhoto = shot);
    } catch (e) {
      setState(() => _error = 'Could not open the camera: $e');
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repo = ref.read(ordersRepoProvider);
      // Fields first, then the photo (separate multipart call), so a note/dealer
      // change still lands even if there is no new photo.
      await repo.update(
        widget.order.orderId,
        notes: _notes.text.trim(),
        dealerId: _dealerId != widget.order.dealerId ? _dealerId : null,
      );
      if (_newPhoto != null) {
        await repo.replacePhoto(widget.order.orderId, _newPhoto!.path);
      }
      ref.invalidate(orderProvider(widget.order.orderId));
      ref.invalidate(ordersProvider);
      ref.invalidate(ordersFilteredProvider);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e is ApiException ? e.message : '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dealers = ref.watch(dealersProvider).value ?? const <Dealer>[];
    final token = ref.watch(authProvider).token;

    return AlertDialog(
      title: Text('Edit ${widget.order.displayNumber}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const SectionLabel('Dealer'),
              PickerField<int?>(
                label: 'Dealer',
                value: _dealerId,
                searchable: true,
                icon: Icons.handshake_outlined,
                options: [
                  for (final d in dealers)
                    PickerOption<int?>(d.dealerId, d.name, subtitle: d.displayCode),
                ],
                onSelected: (v) => setState(() => _dealerId = v),
              ),
              const SizedBox(height: 16),
              const SectionLabel('Photo'),
              const SizedBox(height: 6),
              _photoPreview(token),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _saving ? null : () => _retake(ImageSource.camera),
                      icon: const Icon(Icons.photo_camera_outlined, size: 18),
                      label: const Text('Retake'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _saving ? null : () => _retake(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_outlined, size: 18),
                      label: const Text('Upload'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const SectionLabel('Notes'),
              TextField(
                controller: _notes,
                maxLines: 2,
                decoration: const InputDecoration(
                  hintText: 'Anything the back office should know',
                  isDense: true,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!,
                    style: const TextStyle(color: AppTheme.red, fontSize: 12.5)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save changes'),
        ),
      ],
    );
  }

  Widget _photoPreview(String? token) {
    if (_newPhoto != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.file(File(_newPhoto!.path),
            height: 180, width: double.infinity, fit: BoxFit.cover),
      );
    }
    final existing =
        widget.order.attachments.isNotEmpty ? widget.order.attachments.first : null;
    if (existing != null && token != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.network(
          '${AppConfig.apiRoot}${existing.url}',
          headers: {'Authorization': 'Bearer $token'},
          height: 180,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _placeholder('Photo unavailable'),
        ),
      );
    }
    return _placeholder('No photo');
  }

  Widget _placeholder(String text) => Container(
        height: 120,
        decoration: BoxDecoration(
          color: const Color(0xFFEBE8E1),
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Text(text,
            style: const TextStyle(fontSize: 12.5, color: Color(0xFF76796F))),
      );
}

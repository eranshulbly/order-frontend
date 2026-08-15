import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';

import 'location.dart';

/// Burns the capture's coordinates, accuracy and time onto a photo.
///
/// A dealer-location submission is evidence: an admin looking at it has to be
/// able to judge where the rep was standing. A bare photo can't carry that —
/// `image_picker` re-encodes what the camera produced, which strips the EXIF GPS
/// tags along the way, so the coordinates would otherwise travel only as
/// separate form fields that the image itself says nothing about.
///
/// Stamping puts them in the frame, the way a GPS-camera app does: the photo and
/// the claim about it can no longer be separated.

/// The lines rendered into the stamp panel, largest first.
class _StampJob {
  const _StampJob(this.bytes, this.title, this.coords, this.meta);
  final Uint8List bytes;
  final String title; // dealer name
  final String coords; // lat / long
  final String meta; // accuracy + timestamp
}

/// Writes [photoPath] back out with the stamp burned in, and returns the new
/// file. Re-encoded as JPEG at quality 85: a stamped PNG of a 1600px photo runs
/// to several megabytes, which is a poor thing to ask of a rep on mobile data.
///
/// [at] defaults to now; pass it to keep the stamp deterministic in tests.
Future<File> stampPhotoWithLocation({
  required String photoPath,
  required Fix fix,
  required String dealerName,
  DateTime? at,
}) async {
  final when = at ?? DateTime.now();
  final job = _StampJob(
    await File(photoPath).readAsBytes(),
    dealerName,
    _coordText(fix),
    _metaText(fix, when),
  );
  // Decoding and re-encoding a 1600px JPEG in pure Dart takes long enough to
  // drop frames, so it runs off the UI isolate.
  final stamped = await compute(_renderGeoStamp, job);
  final out = File('$photoPath.stamped.jpg');
  await out.writeAsBytes(stamped);
  return out;
}

/// "28.615320°N, 77.209150°E" — six decimals is ~10cm, past which the fix's own
/// accuracy is the limit anyway.
String _coordText(Fix fix) {
  final ns = fix.latitude >= 0 ? 'N' : 'S';
  final ew = fix.longitude >= 0 ? 'E' : 'W';
  return '${fix.latitude.abs().toStringAsFixed(6)}°$ns  '
      '${fix.longitude.abs().toStringAsFixed(6)}°$ew';
}

String _metaText(Fix fix, DateTime when) {
  final stamp = DateFormat('d MMM yyyy · h:mm a').format(when);
  final acc = fix.accuracyM;
  return acc == null ? stamp : '±${acc.round()} m  ·  $stamp';
}

/// The isolate body. Top-level so it can be handed to [compute].
Uint8List _renderGeoStamp(_StampJob job) {
  // decodeImage sniffs the format by trying decoders in turn, and a truncated or
  // unexpected file makes one of them throw rather than decline — so failure
  // here means "send the original", never a lost capture. The coordinates still
  // travel as form fields; only the stamp is missing.
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(job.bytes);
  } catch (_) {
    return job.bytes;
  }
  if (decoded == null) return job.bytes;
  // Orientation lives in EXIF on most phone cameras; bake it in first so the
  // stamp doesn't end up sideways.
  final photo = img.bakeOrientation(decoded);

  // The panel is sized off the image, so the stamp reads the same on any camera.
  final pad = (photo.width * 0.022).round().clamp(8, 40);
  final big = photo.width >= 1200 ? img.arial48 : img.arial24;
  final small = photo.width >= 1200 ? img.arial24 : img.arial14;
  final lineGap = (pad * 0.35).round();
  final panelH = big.lineHeight + small.lineHeight * 2 + lineGap * 2 + pad * 2;
  final top = photo.height - panelH;

  // A translucent black band rather than a solid one: the shopfront behind it
  // stays legible, which matters when the panel covers a shutter or signboard.
  img.fillRect(
    photo,
    x1: 0,
    y1: top,
    x2: photo.width,
    y2: photo.height,
    color: img.ColorRgba8(0, 0, 0, 165),
  );

  var y = top + pad;
  img.drawString(photo, job.title,
      font: big, x: pad, y: y, color: img.ColorRgb8(255, 255, 255));
  y += big.lineHeight + lineGap;
  img.drawString(photo, job.coords,
      font: small, x: pad, y: y, color: img.ColorRgb8(255, 255, 255));
  y += small.lineHeight + lineGap;
  img.drawString(photo, job.meta,
      font: small, x: pad, y: y, color: img.ColorRgb8(215, 215, 215));

  // q75 rather than q85. This is a shopfront, not handwriting: there is no text
  // to preserve except the stamp panel this function just drew at full contrast
  // over a flat background, which survives compression far better than pen on
  // paper. The saving goes straight into the upload a rep makes while standing
  // outside the shop.
  return img.encodeJpg(photo, quality: 75);
}

/// Test seam: builds the job the isolate receives.
@visibleForTesting
Uint8List stampBytesForTest({
  required Uint8List bytes,
  required Fix fix,
  required String dealerName,
  required DateTime at,
}) =>
    _renderGeoStamp(
        _StampJob(bytes, dealerName, _coordText(fix), _metaText(fix, at)));

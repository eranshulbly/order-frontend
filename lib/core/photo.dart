/// Turns a freshly captured photo into something a rep on a field link can
/// actually send.
///
/// Two problems are solved here, and they are separate:
///
///  * **Durability.** image_picker hands back a file in an OS cache directory
///    that Android may reclaim whenever it likes. That is harmless when the
///    upload happens straight away and fatal once it is queued, so every capture
///    is copied somewhere the app owns before anything else touches it.
///
///  * **Size.** A 2000px q85 JPEG off a phone camera runs 0.8-1.5MB. At a typical
///    40kbps field uplink that is three to five minutes in one unresumable POST.
///
/// On the size question, resolution and quality are *not* interchangeable, which
/// is the trap:
///
///  * JPEG quality degrades text far faster than it degrades scenery. Handwriting
///    is sharp dark-on-light edges — exactly the high-frequency detail the DCT
///    smears into ringing. Below roughly q70 a handwritten `3` starts reading as
///    an `8`, which on an order sheet is a wrong quantity shipped. q75 is the
///    floor here, not an arbitrary default.
///
///  * Resolution decides whether a digit is legible at all. An A5 order pad at
///    1200px is about 205 DPI and 5mm handwriting lands ~40px tall — comfortable.
///    A4 at the same width is ~145 DPI, and if the rep frames the desk around the
///    sheet it drops further.
///
/// So the compression comes from neither: it comes from **grayscale**. Order
/// sheets carry no colour information, and dropping both chroma planes takes
/// 30-40% off with no legibility cost at all — blue ink still reads as dark grey.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// How the prepared image is intended to be used.
enum PhotoTier {
  /// Goes up first and is what the back office transcribes from. Small enough to
  /// clear a bad link in seconds.
  preview,

  /// Full-fidelity copy for the record, uploaded in the background when the
  /// connection allows.
  archive,
}

/// Longest-edge pixels and JPEG quality per tier.
///
/// Preview stays well above the legibility floor because a photo too poor to read
/// is not a smaller upload, it is a wasted visit and a phone call to the rep.
const _spec = {
  PhotoTier.preview: (maxEdge: 1200, quality: 75, grayscale: true),
  PhotoTier.archive: (maxEdge: 2400, quality: 85, grayscale: false),
};

/// A prepared image on disk, plus what it cost and how sharp it is.
class PreparedPhoto {
  const PreparedPhoto({
    required this.file,
    required this.bytes,
    required this.tier,
    required this.sharpness,
  });

  final File file;
  final int bytes;
  final PhotoTier tier;

  /// Variance of the Laplacian over the image. Higher is sharper; see
  /// [kBlurThreshold].
  final double sharpness;

  /// Whether this looks too blurred to transcribe.
  bool get looksBlurry => sharpness < kBlurThreshold;
}

/// Below this, a photo of a handwritten sheet is usually not readable.
///
/// Variance of the Laplacian is the standard cheap sharpness measure: the
/// Laplacian responds to edges, and a blurred image has few strong ones, so its
/// variance collapses. The threshold is empirical and deliberately lenient —
/// warning a rep about a photo that turns out fine costs them one glance, while
/// failing to warn costs a phone call and a second visit.
const double kBlurThreshold = 120.0;

/// Copies [sourcePath] into app-owned storage and re-encodes it for [tier].
///
/// The returned file is the caller's to upload and to delete once it has landed.
/// Never throws for image reasons: if the bytes cannot be decoded the original is
/// preserved verbatim, because a large photo that uploads slowly beats no record
/// of the order at all.
Future<PreparedPhoto> preparePhoto(
  String sourcePath, {
  PhotoTier tier = PhotoTier.preview,
}) async {
  final source = File(sourcePath);
  final bytes = await source.readAsBytes();

  // Decoding and re-encoding a multi-megapixel JPEG in pure Dart takes long
  // enough to drop frames, so it runs off the UI isolate. Sharpness is measured
  // in the same pass, on the already-decoded image, rather than paying for a
  // second decode.
  final result = await compute(_encodeForTier, (bytes: bytes, tier: tier));

  final dir = await _photoDir();
  final name = '${DateTime.now().microsecondsSinceEpoch}_${tier.name}.jpg';
  final out = File('${dir.path}/$name');
  await out.writeAsBytes(result.bytes, flush: true);

  return PreparedPhoto(
    file: out,
    bytes: result.bytes.length,
    tier: tier,
    sharpness: result.sharpness,
  );
}

/// App-owned directory for captures awaiting upload.
///
/// Under the documents directory rather than a cache one precisely because the
/// OS must not be free to delete it: a queued order photo has to survive until it
/// reaches the server, however many hours that takes.
Future<Directory> _photoDir() async {
  final base = await getApplicationDocumentsDirectory();
  final dir = Directory('${base.path}/order_photos');
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

/// Isolate body. Top-level so it can be handed to [compute].
({Uint8List bytes, double sharpness}) _encodeForTier(
    ({Uint8List bytes, PhotoTier tier}) job) {
  final spec = _spec[job.tier]!;

  // decodeImage sniffs the format by trying decoders in turn, and a truncated or
  // unexpected file makes one of them throw rather than decline — so a failure
  // here returns the original. The capture is never lost to a codec.
  //
  // An undecodable image reports infinite sharpness: we cannot judge it, and
  // warning a rep about a photo we failed to read would be noise they can do
  // nothing with.
  img.Image? decoded;
  try {
    decoded = img.decodeImage(job.bytes);
  } catch (_) {
    return (bytes: job.bytes, sharpness: double.infinity);
  }
  if (decoded == null) {
    return (bytes: job.bytes, sharpness: double.infinity);
  }

  // Orientation lives in EXIF on most phone cameras. Bake it in before resizing,
  // or a portrait sheet gets its long edge measured as its short one and is
  // scaled to the wrong size.
  var image = img.bakeOrientation(decoded);

  final longest = image.width > image.height ? image.width : image.height;
  if (longest > spec.maxEdge) {
    final landscape = image.width >= image.height;
    image = img.copyResize(
      image,
      width: landscape ? spec.maxEdge : null,
      height: landscape ? null : spec.maxEdge,
      // Text survives averaging far better than it survives nearest-neighbour,
      // which aliases thin pen strokes into broken dashes.
      interpolation: img.Interpolation.average,
    );
  }

  if (spec.grayscale) image = img.grayscale(image);

  // Measured after resizing, so the number means the same thing regardless of
  // which camera took the photo — a 48MP sensor and a 5MP one produce comparable
  // scores for equally readable handwriting.
  final sharpness = _laplacianVariance(image);

  return (bytes: img.encodeJpg(image, quality: spec.quality), sharpness: sharpness);
}

/// Variance of the Laplacian — a cheap, well-established sharpness measure.
///
/// The 4-neighbour Laplacian responds to intensity changes; a sharp image has
/// many strong edges and therefore high variance, while a blurred one has few and
/// its variance collapses. Absolute values are meaningless, but the threshold
/// between "readable handwriting" and "not" is stable enough to act on.
///
/// Sampled on a grid rather than every pixel: this runs on cheap handsets right
/// after a capture, and a few thousand samples give the same answer as a million
/// for a fraction of the work.
double _laplacianVariance(img.Image image) {
  const targetSamples = 40000;
  final total = image.width * image.height;
  final step = (total <= targetSamples)
      ? 1
      : (image.width / (image.width * targetSamples / total)).ceil().clamp(1, 16);

  var n = 0;
  var sum = 0.0;
  var sumSq = 0.0;

  // Borders are skipped: the kernel needs all four neighbours.
  for (var y = 1; y < image.height - 1; y += step) {
    for (var x = 1; x < image.width - 1; x += step) {
      final lap = image.getPixel(x - 1, y).luminance +
          image.getPixel(x + 1, y).luminance +
          image.getPixel(x, y - 1).luminance +
          image.getPixel(x, y + 1).luminance -
          4 * image.getPixel(x, y).luminance;
      n++;
      sum += lap;
      sumSq += lap * lap;
    }
  }

  if (n < 2) return double.infinity; // too small to judge
  final mean = sum / n;
  return (sumSq / n) - (mean * mean);
}

/// Deletes a prepared file once it is safely uploaded. Missing is fine — this is
/// idempotent so a retried cleanup cannot fail.
Future<void> discardPhoto(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } catch (_) {
    // Storage that refuses the delete is not worth failing an upload over; the
    // file is bounded in size and will go with the app's data.
  }
}

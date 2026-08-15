import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:order_frontend/core/photo.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// What makes an order photo useless in practice is blur, shadow and framing —
/// not compression. These pin the two things the pipeline promises: the preview
/// tier is genuinely small, and a blurred capture is caught while the rep is
/// still standing in front of the sheet and can retake it for free.
void main() {
  late Directory tmp;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = Directory.systemTemp.createTempSync('photo_test');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
  });

  tearDownAll(() => tmp.deleteSync(recursive: true));

  /// A synthetic "order sheet": white paper with hard black rules, which is what
  /// pen on paper looks like to an edge detector.
  img.Image sheet({int width = 1600, int height = 2000}) {
    final page = img.Image(width: width, height: height);
    img.fill(page, color: img.ColorRgb8(255, 255, 255));
    for (var y = 100; y < height - 100; y += 60) {
      img.fillRect(page,
          x1: 80, y1: y, x2: width - 80, y2: y + 6,
          color: img.ColorRgb8(20, 20, 20));
    }
    for (var x = 80; x < width - 80; x += 240) {
      img.fillRect(page,
          x1: x, y1: 100, x2: x + 5, y2: height - 100,
          color: img.ColorRgb8(20, 20, 20));
    }
    return page;
  }

  Future<File> writeJpeg(img.Image image, String name) async {
    final f = File('${tmp.path}/$name');
    await f.writeAsBytes(img.encodeJpg(image, quality: 92));
    return f;
  }

  test('the preview tier is small enough to clear a field link', () async {
    final src = await writeJpeg(sheet(), 'sharp.jpg');
    final prepared = await preparePhoto(src.path);

    // The original is ~megabyte-scale; the preview has to be a small fraction of
    // it or the whole exercise is pointless.
    expect(prepared.bytes, lessThan(250 * 1024));
    expect(await prepared.file.exists(), isTrue);
  });

  test('the preview is stored where the OS cannot reclaim it', () async {
    // image_picker returns a file in a cache directory Android empties at will.
    // A queued upload that finds its photo gone is work silently destroyed.
    final src = await writeJpeg(sheet(), 'durable.jpg');
    final prepared = await preparePhoto(src.path);
    expect(prepared.file.path, contains('order_photos'));
  });

  test('a sharp sheet is not flagged', () async {
    final src = await writeJpeg(sheet(), 'crisp.jpg');
    final prepared = await preparePhoto(src.path);

    expect(prepared.looksBlurry, isFalse,
        reason: 'a readable sheet scored ${prepared.sharpness}');
  });

  test('a blurred sheet is flagged before the rep leaves the shop', () async {
    // Gaussian blur is what a shaky hand or a missed focus actually does to the
    // image, and it is precisely what collapses Laplacian variance.
    final blurred = img.gaussianBlur(sheet(), radius: 6);
    final src = await writeJpeg(blurred, 'blurred.jpg');
    final prepared = await preparePhoto(src.path);

    expect(prepared.looksBlurry, isTrue,
        reason: 'a blurred sheet scored ${prepared.sharpness}, '
            'threshold is $kBlurThreshold');
  });

  test('sharp scores comfortably above blurred, not marginally', () async {
    // The threshold is only useful if the two populations are well separated; a
    // narrow margin would make the warning fire at random on real photos.
    final sharp = await preparePhoto((await writeJpeg(sheet(), 'a.jpg')).path);
    final blurred = await preparePhoto(
        (await writeJpeg(img.gaussianBlur(sheet(), radius: 6), 'b.jpg')).path);

    expect(sharp.sharpness, greaterThan(blurred.sharpness * 3));
  });

  test('the archive tier keeps more detail than the preview', () async {
    final src = await writeJpeg(sheet(), 'tiers.jpg');
    final preview = await preparePhoto(src.path);
    final archive = await preparePhoto(src.path, tier: PhotoTier.archive);

    // Archive exists for the record and for anything needing to be re-read later,
    // so it must not be the same picture under a different name.
    expect(archive.bytes, greaterThan(preview.bytes));
  });

  test('an undecodable file is passed through rather than lost', () async {
    // A truncated capture is still the only record of that order. Failing the
    // codec must not fail the order.
    final junk = File('${tmp.path}/junk.jpg');
    await junk.writeAsBytes(List<int>.filled(512, 7));

    final prepared = await preparePhoto(junk.path);
    expect(await prepared.file.exists(), isTrue);
    expect(prepared.looksBlurry, isFalse,
        reason: 'an image we could not read must not be reported as blurry');
  });
}

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

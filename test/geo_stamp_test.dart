import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:order_frontend/core/geo_stamp.dart';
import 'package:order_frontend/core/location.dart';

/// The stamp is what makes a location submission evidence rather than a photo
/// with claims attached, so these check the pixels actually change: the panel is
/// drawn, the image survives re-encoding, and nothing about the original frame
/// is lost.

img.Image plainPhoto({int width = 1600, int height = 1200}) {
  final photo = img.Image(width: width, height: height);
  // A flat mid-grey, so any drawing over it is unmistakable.
  img.fill(photo, color: img.ColorRgb8(128, 128, 128));
  return photo;
}

void main() {
  // A live GPS reading. Proof-of-location capture refuses a cached position, so
  // this is the only provenance a real stamp is ever built from.
  const fix = (
    latitude: 28.6153201,
    longitude: 77.2091502,
    accuracyM: 8.4,
    source: FixSource.gps,
    age: Duration.zero,
    isMocked: false,
  );
  final at = DateTime(2026, 8, 2, 16, 12);

  test('the stamp darkens a band at the foot of the photo, nothing above it',
      () {
    final original = plainPhoto();
    final out = stampBytesForTest(
      bytes: img.encodeJpg(original, quality: 92),
      fix: fix,
      dealerName: 'Aakash Auto Service',
      at: at,
    );

    final stamped = img.decodeImage(out)!;
    expect(stamped.width, original.width);
    expect(stamped.height, original.height);

    // The top of the frame — the shopfront — is untouched.
    final top = stamped.getPixel(20, 20);
    expect(top.r, closeTo(128, 6), reason: 'photo above the panel was altered');

    // The bottom band is visibly darker than the photo it sits on.
    final inPanel = stamped.getPixel(20, stamped.height - 20);
    expect(inPanel.r, lessThan(90), reason: 'no panel drawn at the foot');
  });

  test('white text is drawn into the panel', () {
    final out = stampBytesForTest(
      bytes: img.encodeJpg(plainPhoto(), quality: 92),
      fix: fix,
      dealerName: 'Aakash Auto Service',
      at: at,
    );
    final stamped = img.decodeImage(out)!;

    // Somewhere in the panel there must be near-white pixels — the glyphs. A
    // panel with no text would be uniformly dark.
    var bright = 0;
    for (var y = stamped.height - 160; y < stamped.height; y++) {
      for (var x = 0; x < stamped.width; x++) {
        if (stamped.getPixel(x, y).r > 200) bright++;
      }
    }
    expect(bright, greaterThan(200), reason: 'panel appears to hold no text');
  });

  test('an undecodable file is passed through rather than failing the capture',
      () {
    final junk = img.encodeJpg(plainPhoto(width: 4, height: 4));
    final notAnImage = junk.sublist(0, 3); // truncated — decode returns null
    final out = stampBytesForTest(
      bytes: notAnImage,
      fix: fix,
      dealerName: 'Aakash Auto Service',
      at: at,
    );
    expect(out, notAnImage);
  });
}

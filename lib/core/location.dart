import 'package:geolocator/geolocator.dart';

/// Why a location fix could not be obtained. Each maps to a distinct thing the
/// user has to do, so the UI can tell them precisely rather than "failed".
enum LocationFailure {
  serviceDisabled, // device location/GPS is switched off
  denied, // permission refused this time; can be asked again
  deniedForever, // refused permanently; only Settings can undo it
  unavailable, // permission fine, but no fix (indoors, timeout, hardware)
}

class LocationException implements Exception {
  const LocationException(this.reason, this.message);
  final LocationFailure reason;
  final String message;

  @override
  String toString() => message;
}

/// Where a fix came from.
///
/// This distinction is currently invisible in the data, and it matters: a
/// `lastKnown` fix can be hours old and from another town, but it was sent to the
/// server as though the rep were standing there. Nothing downstream could tell
/// the two apart, so an order audited against a stale position looked exactly
/// like one audited against a live one.
///
/// It matters more once orders are queued, because a client-asserted coordinate
/// arriving an hour later deserves more scrutiny than one arriving instantly.
enum FixSource {
  /// A live reading from the GPS hardware.
  gps,

  /// The position the OS happened to be holding. Better than nothing for letting
  /// a rep work indoors, but not evidence of where they were.
  lastKnown,
}

/// A single position fix, ready to attach to an order.
///
/// [age] is how old the underlying reading was when captured — near zero for a
/// live fix, potentially hours for a cached one. [isMocked] is Android's own flag
/// for a position supplied by a mock-location app.
typedef Fix = ({
  double latitude,
  double longitude,
  double? accuracyM,
  FixSource source,
  Duration age,
  bool isMocked,
});

/// Reads the device's current position, requesting permission if needed.
///
/// Throws [LocationException] rather than returning null so callers must handle
/// the failure — orders may not be raised without a location.
class LocationService {
  const LocationService();

  /// [allowLastKnown] false refuses the cached-position fallback and any fix
  /// worse than [maxAccuracyM]. Proof-of-location capture passes false: a fix
  /// the phone happens to be holding from another town, or a cell-tower guess a
  /// kilometre wide, is worse than no submission at all — it would be approved
  /// and written to the dealer as fact. Check-in and orders keep the fallback,
  /// where a rough position beats blocking the work.
  Future<Fix> current({
    Duration timeout = const Duration(seconds: 12),
    bool allowLastKnown = true,
    double maxAccuracyM = double.infinity,
  }) async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationException(
        LocationFailure.serviceDisabled,
        'Location is switched off on this device. Turn it on to place an order.',
      );
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw const LocationException(
        LocationFailure.deniedForever,
        'Location permission is blocked. Enable it in Settings to place an order.',
      );
    }
    if (permission == LocationPermission.denied) {
      throw const LocationException(
        LocationFailure.denied,
        'Location permission is needed to place an order.',
      );
    }

    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: timeout,
        ),
      );
      if (p.accuracy > maxAccuracyM) {
        throw LocationException(
          LocationFailure.unavailable,
          'This fix is only accurate to about ${p.accuracy.round()} m — too rough '
          "to record as the shop's location. Step outside and try again.",
        );
      }
      return _fixOf(p, FixSource.gps);
    } on LocationException {
      rethrow; // the accuracy refusal above, not a fix failure
    } catch (_) {
      // Timed out or no fix — common indoors. Fall back to the last known
      // position before giving up, so a warehouse basement isn't a dead end.
      // The fallback is recorded as such rather than passed off as a live
      // reading; the caller sends it either way, but the server can now see the
      // difference.
      final last = allowLastKnown ? await Geolocator.getLastKnownPosition() : null;
      if (last != null && last.accuracy <= maxAccuracyM) {
        return _fixOf(last, FixSource.lastKnown);
      }
      throw const LocationException(
        LocationFailure.unavailable,
        "Couldn't get a location fix. Move somewhere with a clearer signal and try again.",
      );
    }
  }

  /// Builds a [Fix] from a platform position, carrying the provenance with it.
  ///
  /// `timestamp` is when the OS took the reading, not when we asked, which is
  /// exactly what makes a cached position detectable: a live fix ages by
  /// milliseconds, a stale one by hours. Clamped at zero because a device whose
  /// clock has drifted forward would otherwise report a negative age.
  static Fix _fixOf(Position p, FixSource source) {
    final age = DateTime.now().toUtc().difference(p.timestamp.toUtc());
    return (
      latitude: p.latitude,
      longitude: p.longitude,
      accuracyM: p.accuracy,
      source: source,
      age: age.isNegative ? Duration.zero : age,
      isMocked: p.isMocked,
    );
  }

  /// Asks the OS to start acquiring a position, without waiting for one.
  ///
  /// A cold GPS fix takes several seconds, and [current] previously spent all of
  /// them at submit — after the rep had already finished the order, and before
  /// the upload had even begun. Calling this when a flow opens means the radio
  /// has usually settled by the time it is needed, so submit is instant.
  ///
  /// Deliberately silent: a failure here is not an error, it just means [current]
  /// does the work later exactly as before.
  void warmUp() {
    Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 20),
      ),
    ).ignore();
  }

  /// Opens the OS screen the user needs to fix [reason].
  Future<void> openSettingsFor(LocationFailure reason) =>
      reason == LocationFailure.serviceDisabled
          ? Geolocator.openLocationSettings()
          : Geolocator.openAppSettings();
}

const locationService = LocationService();

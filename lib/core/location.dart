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

/// A single position fix, ready to attach to an order.
typedef Fix = ({double latitude, double longitude, double? accuracyM});

/// Reads the device's current position, requesting permission if needed.
///
/// Throws [LocationException] rather than returning null so callers must handle
/// the failure — orders may not be raised without a location.
class LocationService {
  const LocationService();

  Future<Fix> current({Duration timeout = const Duration(seconds: 12)}) async {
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
      return (latitude: p.latitude, longitude: p.longitude, accuracyM: p.accuracy);
    } catch (_) {
      // Timed out or no fix — common indoors. Fall back to the last known
      // position before giving up, so a warehouse basement isn't a dead end.
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) {
        return (
          latitude: last.latitude,
          longitude: last.longitude,
          accuracyM: last.accuracy
        );
      }
      throw const LocationException(
        LocationFailure.unavailable,
        "Couldn't get a location fix. Move somewhere with a clearer signal and try again.",
      );
    }
  }

  /// Opens the OS screen the user needs to fix [reason].
  Future<void> openSettingsFor(LocationFailure reason) =>
      reason == LocationFailure.serviceDisabled
          ? Geolocator.openLocationSettings()
          : Geolocator.openAppSettings();
}

const locationService = LocationService();

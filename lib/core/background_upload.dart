import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Hands a queued photo upload to Android's WorkManager.
///
/// The Dart drainer only runs while the app is alive. A rep who captures an order
/// in a shop with no signal and then pockets the phone would otherwise have it
/// wait until they next open the app. WorkManager sends it when the radio
/// returns, with the app closed and across a reboot.
///
/// Strictly an optimisation layered on the outbox, never the mechanism of record.
/// The queue is still the source of truth, still drains on foreground, on
/// connectivity, and at check-out; this only shortens the wait in the one case
/// none of those cover.
///
/// Android only. iOS is not a target here, and the equivalent (a background
/// URLSession) has a different enough contract that pretending otherwise would be
/// worse than not offering it.
class BackgroundUploader {
  const BackgroundUploader();

  static const _channel = MethodChannel('com.ebco.order_frontend/uploads');

  bool get isSupported => !kIsWebOrNotAndroid;

  static bool get kIsWebOrNotAndroid {
    try {
      return !Platform.isAndroid;
    } catch (_) {
      // Platform throws on web, where there is no background execution anyway.
      return true;
    }
  }

  /// Schedule [filePath] to be POSTed to [url] once there is a connection.
  ///
  /// [outboxId] names the job, so re-scheduling the same queue row cannot start a
  /// second transfer. [idemKey] is the same key the in-app drainer would send, so
  /// whichever of the two arrives first, the other is replayed rather than
  /// duplicated.
  ///
  /// Best-effort: a device or OS that refuses simply leaves the work to the
  /// in-app drainer.
  Future<void> schedule({
    required int outboxId,
    required String url,
    required String filePath,
    required String token,
    String? idemKey,
    String field = 'photo',
  }) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('enqueueUpload', {
        'outboxId': outboxId,
        'url': url,
        'filePath': filePath,
        'token': token,
        'idemKey': idemKey,
        'field': field,
      });
    } on PlatformException {
      // Nothing to do: the outbox still holds the work.
    } on MissingPluginException {
      // Running on a build without the native side wired up.
    }
  }

  /// Cancel a scheduled job because the in-app drainer delivered it first.
  ///
  /// Not doing this would be harmless — the idempotency key makes a second
  /// attempt a replay — but it would spend a rep's data uploading a photo the
  /// server already has.
  Future<void> cancel(int outboxId) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('cancelUpload', {'outboxId': outboxId});
    } on PlatformException {
      // Ignored.
    } on MissingPluginException {
      // Ignored.
    }
  }
}

final backgroundUploaderProvider =
    Provider<BackgroundUploader>((ref) => const BackgroundUploader());

/// Whether the OS will let queued work run with the app closed.
class BackgroundSendingStatus {
  const BackgroundSendingStatus({
    required this.batteryOptimised,
    required this.manufacturer,
    required this.needsAutostart,
  });

  /// True when the OS is free to defer this app's background work indefinitely.
  final bool batteryOptimised;

  final String manufacturer;

  /// True on vendors that add a separate "autostart" grant no API can read or
  /// request — Xiaomi, Vivo, Oppo, Realme and relatives. On those handsets
  /// background delivery does not work until a person toggles it by hand, and
  /// nothing in the app can detect whether they have.
  final bool needsAutostart;

  /// Whether background delivery is likely to work as intended.
  bool get isHealthy => !batteryOptimised && !needsAutostart;

  static const unknown = BackgroundSendingStatus(
    batteryOptimised: false,
    manufacturer: 'unknown',
    needsAutostart: false,
  );
}

/// Reads the OS's disposition toward this app's background work.
///
/// Worth surfacing in settings: when a rep's orders stop arriving, this turns a
/// mystery into a ten-second diagnosis over the phone. On the vendors that need a
/// manual autostart grant — most of an Indian field fleet — it is the difference
/// between background delivery working and quietly never running at all.
final backgroundSendingStatusProvider =
    FutureProvider<BackgroundSendingStatus>((ref) async {
  if (BackgroundUploader.kIsWebOrNotAndroid) {
    return BackgroundSendingStatus.unknown;
  }
  try {
    const channel = MethodChannel('com.ebco.order_frontend/uploads');
    final raw = await channel.invokeMapMethod<String, dynamic>(
      'backgroundSendingStatus',
    );
    if (raw == null) return BackgroundSendingStatus.unknown;
    return BackgroundSendingStatus(
      batteryOptimised: raw['batteryOptimised'] as bool? ?? false,
      manufacturer: raw['manufacturer'] as String? ?? 'unknown',
      needsAutostart: raw['needsAutostart'] as bool? ?? false,
    );
  } catch (_) {
    return BackgroundSendingStatus.unknown;
  }
});

/// Sends the rep to the OS screen where battery and autostart are configured.
Future<void> openBatterySettings() async {
  if (BackgroundUploader.kIsWebOrNotAndroid) return;
  try {
    const channel = MethodChannel('com.ebco.order_frontend/uploads');
    await channel.invokeMethod<void>('openBatterySettings');
  } catch (_) {
    // Nothing to do; the queue still drains whenever the app is open.
  }
}

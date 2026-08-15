import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Ships uncaught errors to a listener on the local network.
///
/// Exists because a release APK that dies on launch gives you nothing: the OS
/// shows "keeps stopping", there is no log a rep can read out, and reproducing it
/// needs the exact handset. This lets the phone report its own crash to a machine
/// on the same WiFi, so the stack trace arrives without a cable or adb pairing.
///
/// **Inert unless built with `--dart-define=DIAG_URL=...`.** A production build
/// carries this code but never sends anything, so there is no privacy or
/// bandwidth cost to shipping it and no separate build variant to keep in step.
///
/// Deliberately dependency-free (`dart:io` HttpClient, not Dio): it has to work
/// when the thing that is broken might be the network stack, the DI graph, or a
/// plugin that failed to register.
class Diagnostics {
  Diagnostics._();

  /// Where to POST reports, e.g. `http://192.168.0.123:8000/report`.
  static const _url = String.fromEnvironment('DIAG_URL');

  static bool get enabled => _url.isNotEmpty;

  /// Installs handlers for every way an error can escape.
  ///
  /// Three separate channels, because Flutter routes them differently and a crash
  /// on startup can arrive through any of them:
  ///  - [FlutterError.onError]      framework/build errors
  ///  - [PlatformDispatcher.onError] uncaught async errors from the engine
  ///  - the [runZonedGuarded] handler the caller wires to [report]
  static void install() {
    if (!enabled) return;

    final priorFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      report(details.exception, details.stack, context: 'FlutterError');
      priorFlutterError?.call(details);
    };

    PlatformDispatcher.instance.onError = (error, stack) {
      report(error, stack, context: 'PlatformDispatcher');
      return false; // still let it surface normally
    };
  }

  /// Sends one report. Never throws and never blocks anything that matters.
  static void report(Object error, StackTrace? stack, {String context = ''}) {
    if (!enabled) return;
    unawaited(_send({
      'context': context,
      'error': error.toString(),
      'stack': stack?.toString() ?? '',
      'platform': Platform.operatingSystem,
      'osVersion': Platform.operatingSystemVersion,
      'at': DateTime.now().toIso8601String(),
    }));
  }

  /// A plain "I got this far" marker, for narrowing down where startup dies when
  /// the failure is a hard native crash that no Dart handler can catch.
  static void checkpoint(String name) {
    if (!enabled) return;
    unawaited(_send({'context': 'checkpoint', 'error': name, 'stack': ''}));
  }

  static Future<void> _send(Map<String, dynamic> body) async {
    try {
      final client = HttpClient()
        // The listener is on the same LAN; if it cannot be reached quickly it is
        // not there at all, and waiting would just delay the crash we are trying
        // to observe.
        ..connectionTimeout = const Duration(seconds: 3);
      final req = await client.postUrl(Uri.parse(_url));
      req.headers.contentType = ContentType.json;
      req.write(json.encode(body));
      final res = await req.close().timeout(const Duration(seconds: 5));
      await res.drain<void>();
      client.close();
    } catch (_) {
      // Reporting must never become the failure. Silence is correct here.
    }
  }
}

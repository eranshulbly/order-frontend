/// How the app behaves on a link that is slow rather than absent.
///
/// The old policy was a single 30-second receive timeout for everything. That is
/// simultaneously too short and too long:
///
///  * Too short for a transfer that is *working*. A photo climbing a 40kbps
///    uplink needs minutes. Killing it at 30 seconds guarantees it can never
///    succeed, and the retry starts from zero and fails the same way.
///  * Too long for a small request against a wedged server, where the rep waits
///    half a minute to learn nothing.
///
/// So requests are classified, and the long ones are policed by *progress* rather
/// than by the clock: a transfer is abandoned only when it stops moving. That is
/// the distinction that matters in the field — slow is fine, stalled is not.
library;

import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';

/// Timeout profile for a class of request.
enum RequestClass {
  /// Small JSON. Fails fast, because waiting achieves nothing.
  interactive,

  /// A bulk read — the catalog, the dealer book. Allowed to take real time, since
  /// there is no smaller version to fall back to on a first sync.
  sync,

  /// A body going up: a photo. Bounded by stalls, not by duration.
  upload,
}

/// Extra key under which a request's class travels.
const kRequestClass = '__wms_request_class';

/// No bytes for this long and the transfer is considered dead.
///
/// Generous enough to ride out a cell handover or a lift, short enough that a
/// genuinely broken connection is not held open for minutes.
const kStallTimeout = Duration(seconds: 45);

extension RequestClassOptions on Options {
  /// Tags a request so [NetworkPolicyInterceptor] can time it appropriately.
  Options classified(RequestClass c) => copyWith(
        extra: {...?extra, kRequestClass: c},
      );
}

/// Applies the per-class timeouts.
class NetworkPolicyInterceptor extends Interceptor {
  const NetworkPolicyInterceptor();

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final cls = options.extra[kRequestClass] as RequestClass? ??
        // Untagged requests are the small ones — every screen's ordinary reads.
        RequestClass.interactive;

    switch (cls) {
      case RequestClass.interactive:
        options
          ..connectTimeout = const Duration(seconds: 15)
          ..receiveTimeout = const Duration(seconds: 30);
      case RequestClass.sync:
        options
          ..connectTimeout = const Duration(seconds: 15)
          // A first catalog sync on 2G legitimately runs into minutes. The
          // stall watchdog, not this, is what stops a dead one hanging forever.
          ..receiveTimeout = const Duration(minutes: 5);
      case RequestClass.upload:
        options
          ..connectTimeout = const Duration(seconds: 20)
          // Deliberately unbounded in wall-clock terms. A photo that is still
          // moving must never be killed for taking a long time; withStallGuard
          // ends it the moment it stops.
          ..sendTimeout = null
          ..receiveTimeout = const Duration(minutes: 5);
    }
    handler.next(options);
  }
}

/// Runs a transfer that is cancelled only if it stops making progress.
///
/// [start] receives a [CancelToken] and a progress callback it must wire to
/// Dio's `onSendProgress` / `onReceiveProgress`. Every reported byte resets the
/// watchdog; [stall] of silence cancels the request.
///
/// This is the mechanism that lets an upload take four minutes on a bad link and
/// still be abandoned within a minute of the link actually dying.
Future<T> withStallGuard<T>(
  Future<T> Function(CancelToken token, void Function(int, int) onProgress) start, {
  Duration stall = kStallTimeout,
}) async {
  final token = CancelToken();
  Timer? watchdog;

  void arm() {
    watchdog?.cancel();
    watchdog = Timer(stall, () {
      if (!token.isCancelled) {
        token.cancel('no data for ${stall.inSeconds}s');
      }
    });
  }

  // Armed before the first byte so a connection that opens and then says nothing
  // is caught too.
  arm();
  try {
    return await start(token, (_, _) => arm());
  } finally {
    watchdog?.cancel();
  }
}

// A global concurrency cap belongs here in principle — on a narrow link six
// parallel requests each get a sixth of the bandwidth and can all miss their
// deadline, where two at a time would have finished four. It is NOT implemented
// as an interceptor, deliberately:
//
// Dio's ErrorInterceptorHandler.resolve() completes a request without running
// the response-interceptor chain, which is exactly the path _AuthInterceptor
// takes when it replays a request after refreshing the token. A limiter that
// acquires in onRequest and releases in onResponse/onError therefore leaks a slot
// on every refreshed request and eventually deadlocks the whole client — a far
// worse failure than the contention it set out to fix.
//
// Callers that fan out are throttled at the call site instead (see
// _warmSessionData in main.dart). Doing it properly here needs a wrapper around
// the Dio instance rather than an interceptor.

/// Retries requests that failed for reasons that might not recur.
///
/// Deliberately narrow. It retries transport failures and the server saying "not
/// now"; it never retries a 4xx, because the request itself is wrong and sending
/// it again just wastes a field rep's bandwidth.
///
/// Writes are covered by the outbox instead, which owns their retries and their
/// idempotency keys. This exists for reads, where a single dropped packet used to
/// mean an error card on screen.
class RetryInterceptor extends Interceptor {
  const RetryInterceptor({this.maxAttempts = 3});

  final int maxAttempts;

  static const _attemptKey = '__wms_retry_attempt';

  /// Full jitter: the delay is a random point in [0, backoff], not the backoff
  /// itself. Several requests failing together — which is the normal case when a
  /// connection drops — otherwise all retry at the same instant and collide
  /// again.
  static Duration _delayFor(int attempt, Random rng) {
    final ceiling = Duration(milliseconds: 400 * (1 << attempt));
    return Duration(milliseconds: rng.nextInt(ceiling.inMilliseconds + 1));
  }

  bool _worthRetrying(DioException e) {
    // A cancellation is a decision — the stall guard, or a screen being closed.
    // Retrying it would undo that decision.
    if (e.type == DioExceptionType.cancel) return false;

    final status = e.response?.statusCode;
    if (status == null) {
      // Never reached a server: offline, DNS, connect or receive timeout.
      return true;
    }
    // 408 request timeout, 429 too many requests, 5xx server-side.
    return status == 408 || status == 429 || status >= 500;
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;

    // GET only. A POST may have been executed before the response was lost, and
    // replaying it without an idempotency key is how duplicate orders happen.
    if (options.method.toUpperCase() != 'GET' || !_worthRetrying(err)) {
      return handler.next(err);
    }

    final attempt = (options.extra[_attemptKey] as int? ?? 0) + 1;
    if (attempt >= maxAttempts) return handler.next(err);

    await Future<void>.delayed(_delayFor(attempt, Random()));

    options.extra[_attemptKey] = attempt;
    try {
      handler.resolve(await Dio().fetch<dynamic>(options));
    } on DioException catch (e) {
      handler.next(e);
    }
  }
}

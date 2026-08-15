import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_frontend/core/network_policy.dart';

/// The policy these tests pin: **slow is fine, stalled is not.**
///
/// A single 30-second deadline for everything was both too short (a photo on a
/// 40kbps uplink can never finish, so no number of retries helps) and too long (a
/// wedged server holds a rep for half a minute to tell them nothing). Requests are
/// classified instead, and long transfers are judged by whether bytes are still
/// moving.
void main() {
  group('timeout profiles', () {
    /// Captures the options an interceptor produced, without a network.
    RequestOptions applyPolicy(RequestClass? cls) {
      final options = RequestOptions(
        path: '/x',
        extra: cls == null ? {} : {kRequestClass: cls},
      );
      const NetworkPolicyInterceptor().onRequest(
        options,
        RequestInterceptorHandler(),
      );
      return options;
    }

    test('untagged requests get the fast interactive deadline', () {
      // Every ordinary screen read. Waiting longer than this achieves nothing.
      final o = applyPolicy(null);
      expect(o.receiveTimeout, const Duration(seconds: 30));
    });

    test('a sync is allowed minutes, because there is no smaller version', () {
      // A first catalog sync moves ~480KB. Under the interactive deadline it
      // could never complete on a field link — which is the original bug.
      final o = applyPolicy(RequestClass.sync);
      expect(o.receiveTimeout, greaterThan(const Duration(minutes: 1)));
    });

    test('an upload has no send deadline at all', () {
      // The key one. A transfer that is still moving must never be killed for
      // taking a long time; withStallGuard ends it when it stops.
      final o = applyPolicy(RequestClass.upload);
      expect(o.sendTimeout, isNull);
    });
  });

  group('stall guard', () {
    test('cancels a transfer that stops moving', () async {
      final started = DateTime.now();
      Object? thrown;
      try {
        await withStallGuard(
          stall: const Duration(milliseconds: 200),
          (token, onProgress) async {
            // Never reports progress — the shape of a connection that opened and
            // then died mid-body.
            final completer = Completer<void>();
            token.whenCancel.then((_) => completer.completeError(
                DioException.requestCancelled(
                    requestOptions: RequestOptions(path: '/x'), reason: null)));
            return completer.future;
          },
        );
      } catch (e) {
        thrown = e;
      }

      expect(thrown, isNotNull);
      expect(DateTime.now().difference(started),
          lessThan(const Duration(seconds: 2)));
    });

    test('a slow but progressing transfer is left alone', () async {
      // The case the old wall-clock timeout got wrong: this runs well past the
      // stall window, but never goes quiet, so it must be allowed to finish.
      final result = await withStallGuard(
        stall: const Duration(milliseconds: 150),
        (token, onProgress) async {
          for (var i = 0; i < 8; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 60));
            onProgress(i, 8); // a trickle, but a trickle is enough
          }
          return 'done';
        },
      );
      expect(result, 'done');
    });
  });

  group('retry', () {
    late HttpServer server;
    var attempts = 0;

    setUp(() async {
      attempts = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    });

    tearDown(() => server.close(force: true));

    Dio clientFor() => Dio(BaseOptions(baseUrl: 'http://127.0.0.1:${server.port}'))
      ..interceptors.add(const RetryInterceptor());

    test('a 503 is retried and succeeds on the second attempt', () async {
      unawaited(server.forEach((req) async {
        await req.drain<void>();
        attempts++;
        req.response
          ..statusCode = attempts == 1 ? 503 : 200
          ..headers.contentType = ContentType.json
          ..write(json.encode({'ok': true}));
        await req.response.close();
      }));

      final res = await clientFor().get<dynamic>('/orders');
      expect(res.statusCode, 200);
      expect(attempts, 2);
    });

    test('a 4xx is never retried', () async {
      // The request itself is wrong. Sending it again just spends a field rep's
      // bandwidth to get the same answer.
      unawaited(server.forEach((req) async {
        await req.drain<void>();
        attempts++;
        req.response
          ..statusCode = 422
          ..headers.contentType = ContentType.json
          ..write(json.encode({'detail': 'bad'}));
        await req.response.close();
      }));

      await expectLater(
        clientFor().get<dynamic>('/orders'),
        throwsA(isA<DioException>()),
      );
      expect(attempts, 1);
    });

    test('a POST is never retried, whatever the failure', () async {
      // A write may have been executed before its response was lost. Replaying it
      // here would create duplicates; writes are retried by the outbox instead,
      // which carries an idempotency key.
      unawaited(server.forEach((req) async {
        await req.drain<void>();
        attempts++;
        req.response
          ..statusCode = 503
          ..headers.contentType = ContentType.json
          ..write(json.encode({'detail': 'unavailable'}));
        await req.response.close();
      }));

      await expectLater(
        clientFor().post<dynamic>('/orders', data: {'x': 1}),
        throwsA(isA<DioException>()),
      );
      expect(attempts, 1);
    });

    test('retries are bounded', () async {
      unawaited(server.forEach((req) async {
        await req.drain<void>();
        attempts++;
        req.response
          ..statusCode = 500
          ..headers.contentType = ContentType.json
          ..write(json.encode({'detail': 'boom'}));
        await req.response.close();
      }));

      await expectLater(
        clientFor().get<dynamic>('/orders'),
        throwsA(isA<DioException>()),
      );
      // A server that is genuinely down must not be hammered.
      expect(attempts, lessThanOrEqualTo(3));
    });
  });
}

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wms_v2_frontend/core/api_client.dart';

/// The boot /auth/me call gates the whole app: the router holds every route on
/// the splash until it settles. These tests pin the two ways it can stall — a
/// server that never accepts, and one that accepts but never answers — to a
/// bounded failure with a message worth showing, rather than an endless spinner.
void main() {
  // Deliberately short so the suite stays fast; the app itself uses 15s/30s.
  const opts = (connect: Duration(milliseconds: 400), receive: Duration(seconds: 2));

  Dio clientFor(String baseUrl) => Dio(BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: opts.connect,
        receiveTimeout: opts.receive,
      ));

  test('a server that accepts but never responds fails with a readable message', () async {
    // Accept connections and then do nothing — this is what a Flask worker
    // blocked on an unreachable database looks like from the phone.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stalled = <HttpRequest>[];
    server.listen(stalled.add); // never responds, never closes

    final dio = clientFor('http://127.0.0.1:${server.port}');

    final sw = Stopwatch()..start();
    Object? thrown;
    try {
      await guard(() => dio.get<Map<String, dynamic>>('/auth/me'));
    } catch (e) {
      thrown = e;
    }
    sw.stop();

    expect(thrown, isA<ApiException>(),
        reason: 'a stalled server must surface as a normal API error');
    expect(sw.elapsed, lessThan(const Duration(seconds: 10)),
        reason: 'the call must give up on its own rather than hang');
    // The point of the message: it must not be Dio's raw duration dump.
    final message = (thrown! as ApiException).message;
    expect(message, contains('did not respond in time'));
    expect(message, isNot(contains('0:00:')));

    await server.close(force: true);
  });

  test('an unreachable server reports that it cannot be reached', () async {
    // Bind and immediately release, so the port is almost certainly closed.
    final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = probe.port;
    await probe.close(force: true);

    final dio = clientFor('http://127.0.0.1:$deadPort');

    Object? thrown;
    try {
      await guard(() => dio.get<Map<String, dynamic>>('/auth/me'));
    } catch (e) {
      thrown = e;
    }

    expect(thrown, isA<ApiException>());
    expect((thrown! as ApiException).message, contains('Cannot reach the server'));
  });
}

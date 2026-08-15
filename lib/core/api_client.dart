import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/auth.dart';
import 'config.dart';
import 'network_policy.dart';

/// A normalized API error carrying the backend's `detail` message and the HTTP
/// status, so the UI can show something meaningful (and repos can branch on it).
class ApiException implements Exception {
  final int? statusCode;
  final String message;
  const ApiException(this.message, {this.statusCode});

  factory ApiException.fromDio(DioException e) {
    final res = e.response;
    String message;
    final data = res?.data;
    if (data is Map && data['detail'] != null) {
      final detail = data['detail'];
      message = detail is String ? detail : detail.toString();
    } else if (e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout) {
      message = 'Cannot reach the server. Is the backend running at '
          '${AppConfig.apiBaseUrl}?';
    } else if (e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      // The server accepted the connection but didn't finish answering. Usually
      // its database is unreachable — that stalls a request far longer than a
      // phone should wait. Dio's own message here is a raw duration dump, so
      // replace it with something a rep in the field can act on.
      message = 'The server at ${AppConfig.apiBaseUrl} accepted the connection '
          'but did not respond in time. It may be starting up, or its database '
          'may be unavailable.';
    } else {
      message = res?.statusCode != null ? 'HTTP ${res!.statusCode}' : (e.message ?? 'Request failed');
    }
    return ApiException(message, statusCode: res?.statusCode);
  }

  @override
  String toString() => message;
}

/// Runs a Dio call and re-throws any [DioException] as an [ApiException].
Future<T> guard<T>(Future<T> Function() fn) async {
  try {
    return await fn();
  } on DioException catch (e) {
    throw ApiException.fromDio(e);
  }
}

/// Where the API lives. A provider rather than a direct [AppConfig] read so tests
/// can point the whole stack — shared client and auth calls alike — at a local
/// stub server.
final apiRootProvider = Provider<String>((ref) => AppConfig.apiRoot);

/// Marks a request that has already been retried after a token refresh, so a
/// server that keeps answering 401 cannot drive an unbounded retry loop.
const _retriedKey = '__wms_retried';

/// Holds a replayable copy of a multipart body (see [_AuthInterceptor.onRequest]).
const _formDataKey = '__wms_form_data';

/// Attaches the bearer token, keeps it fresh, and transparently retries a request
/// that lost its race with token expiry.
///
/// Access tokens live 30 minutes, so a rep working a full day crosses that
/// boundary repeatedly. Without this every crossing surfaced as a failed order or
/// an empty product list.
class _AuthInterceptor extends Interceptor {
  _AuthInterceptor(this._ref);

  final Ref _ref;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    // Renew ahead of expiry rather than spending a round trip discovering it.
    // No-op when the token has life left, and shared with every other caller.
    await _ref.read(authProvider.notifier).ensureFreshAccessToken();

    final token = _ref.read(authProvider).token;
    if (token != null) {
      options.headers['Authorization'] = 'Bearer $token';
    }

    // A FormData's byte stream is consumed as it is sent, so the instance on
    // `options` cannot be replayed — retrying with it would upload an empty body
    // and silently store a zero-byte photo. Stash a pristine clone now, while it
    // is still unread, for onError to use.
    final data = options.data;
    if (data is FormData && options.extra[_formDataKey] == null) {
      options.extra[_formDataKey] = data.clone();
    }

    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final options = err.requestOptions;
    if (err.response?.statusCode != 401 || options.extra[_retriedKey] == true) {
      return handler.next(err);
    }

    // Concurrent 401s all land here; refreshAccessToken() collapses them into a
    // single rotation, which matters because the backend revokes a refresh token
    // as it spends it.
    final refreshed = await _ref.read(authProvider.notifier).refreshAccessToken();
    if (!refreshed) return handler.next(err);

    final token = _ref.read(authProvider).token;
    if (token == null) return handler.next(err);

    options
      ..extra[_retriedKey] = true
      ..headers['Authorization'] = 'Bearer $token';

    final replay = options.extra[_formDataKey];
    if (replay is FormData) {
      options.data = replay;
      // Leave a fresh clone behind so this body stays replayable if a later
      // interceptor or caller retries again.
      options.extra[_formDataKey] = replay.clone();
    }

    try {
      // A bare client: re-entering this interceptor would refresh a second time
      // for a request that already carries a current token. RequestOptions
      // already holds the full URL, headers and timeouts.
      handler.resolve(await Dio().fetch<dynamic>(options));
    } on DioException catch (e) {
      handler.next(e);
    }
  }
}

/// The shared Dio instance. The interceptor attaches the current bearer token
/// (read live from auth state) so a fresh login/logout is reflected on the very
/// next request without rebuilding the client.
final apiClientProvider = Provider<Dio>((ref) {
  final dio = Dio(
    BaseOptions(
      baseUrl: ref.watch(apiRootProvider),
      // Defaults only. NetworkPolicyInterceptor replaces these per request, so a
      // catalog sync is not held to the same clock as a status poll.
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      contentType: 'application/json',
    ),
  );
  // Order matters. Policy sets the timeouts before anything is sent; auth then
  // attaches the token; retry sits outermost so it sees a failure only after the
  // auth interceptor has had its one chance to refresh and replay.
  dio.interceptors
    ..add(const NetworkPolicyInterceptor())
    ..add(_AuthInterceptor(ref))
    ..add(const RetryInterceptor());
  return dio;
});

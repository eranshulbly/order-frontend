import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/auth.dart';
import 'config.dart';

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

/// The shared Dio instance. The request interceptor attaches the current bearer
/// token (read live from auth state) so a fresh login/logout is reflected on the
/// very next request without rebuilding the client.
final apiClientProvider = Provider<Dio>((ref) {
  final dio = Dio(
    BaseOptions(
      baseUrl: AppConfig.apiRoot,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      contentType: 'application/json',
    ),
  );
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        final token = ref.read(authProvider).token;
        if (token != null) {
          options.headers['Authorization'] = 'Bearer $token';
        }
        handler.next(options);
      },
    ),
  );
  return dio;
});

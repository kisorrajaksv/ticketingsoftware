import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../storage/auth_storage.dart';

class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  factory ApiException.fromDio(DioException error) {
    final status = error.response?.statusCode;
    final data = error.response?.data;
    if (data is Map && (data['error'] != null || data['message'] != null)) {
      return ApiException(
        (data['error'] ?? data['message']).toString(),
        statusCode: status,
      );
    }
    if (status == 404) {
      return const ApiException(
        'Requested endpoint was not found (404). Please verify the backend server.',
        statusCode: 404,
      );
    }
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout) {
      return ApiException(
        'Server request timed out. Please verify network connectivity.',
        statusCode: status,
      );
    }
    if (error.type == DioExceptionType.connectionError) {
      return ApiException(
        'Unable to reach the backend server at ${AppConfig.restBaseUrl}.',
        statusCode: status,
      );
    }
    return ApiException(
      error.message ?? 'Unexpected network error.',
      statusCode: status,
    );
  }

  @override
  String toString() => message;
}

class DioClient {
  DioClient({
    required String? Function() getToken,
    required VoidCallback onUnauthorized,
  }) : dio = Dio(
          BaseOptions(
            baseUrl: AppConfig.restBaseUrl,
            connectTimeout: AppConfig.connectTimeout,
            receiveTimeout: AppConfig.receiveTimeout,
            headers: const {'Content-Type': 'application/json'},
          ),
        ) {
    if (kIsWeb) {
      dio.httpClientAdapter = _WebHttpClientAdapter();
    }
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final token = getToken();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          handler.next(options);
        },
        onError: (error, handler) {
          if (error.response?.statusCode == 401) {
            final path = error.requestOptions.path;
            if (!path.contains('/login') && !path.contains('/forgot-password')) {
              onUnauthorized();
            }
          }
          handler.next(error);
        },
      ),
    );
  }

  final Dio dio;

  static ApiException parseError(Object error) {
    if (error is ApiException) return error;
    if (error is DioException) return ApiException.fromDio(error);
    return ApiException(error.toString());
  }
}

final dioClientProvider = Provider<DioClient>((ref) {
  return DioClient(
    getToken: () => ref.read(authProvider).token,
    onUnauthorized: () => ref.read(authProvider.notifier).logout(),
  );
});

/// Uses `package:http` on Web to avoid `dio_web_adapter` DDC `LegacyJavaScriptObject`
/// cast errors on `XMLHttpRequest` `JSArrayBuffer` responses.
class _WebHttpClientAdapter implements HttpClientAdapter {
  final http.Client _client = http.Client();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final req = http.Request(options.method, options.uri);
    options.headers.forEach((k, v) {
      if (v != null) req.headers[k] = v.toString();
    });
    if (requestStream != null) {
      final chunks = await requestStream.toList();
      req.bodyBytes = chunks.expand((x) => x).toList();
    }
    final streamed = await _client.send(req);
    final bytes = await streamed.stream.toBytes();
    final headers = <String, List<String>>{};
    streamed.headers.forEach((k, v) {
      headers[k.toLowerCase()] = [v];
    });
    return ResponseBody.fromBytes(
      bytes,
      streamed.statusCode,
      headers: headers,
      statusMessage: streamed.reasonPhrase,
      isRedirect: streamed.isRedirect,
    );
  }

  @override
  void close({bool force = false}) {
    _client.close();
  }
}

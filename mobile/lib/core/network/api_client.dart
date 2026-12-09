import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/config/app_config.dart';
import 'package:routewise/core/logging/app_logger.dart';

const String debugQuotaOverrideHeader = 'X-RouteWise-Debug-Quota-Override';

/// Holds the active verified Firebase ID token (null in Guest Mode).
final authTokenProvider = StateProvider<String?>((ref) => null);

/// Builds a configured [Dio] instance targeting the RouteWise FastAPI backend.
Dio createApiDio(AppConfig config, {String? Function()? getAuthToken}) {
  final logger = const AppLogger('Http');
  final dio = Dio(
    BaseOptions(
      baseUrl: config.apiBaseUrl,
      connectTimeout: config.requestTimeout,
      receiveTimeout: config.requestTimeout,
      sendTimeout: config.requestTimeout,
      headers: <String, Object>{
        'Accept': 'application/json',
        if (kDebugMode && config.debugQuotaOverride)
          debugQuotaOverrideHeader: 'true',
      },
    ),
  );

  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        final token = getAuthToken?.call();
        if (token != null &&
            token.isNotEmpty &&
            !options.headers.containsKey('Authorization')) {
          options.headers['Authorization'] = 'Bearer $token';
        }
        logger.info('${options.method} ${options.path}');
        handler.next(options);
      },
      onResponse: (response, handler) {
        logger.info(
          '${response.requestOptions.method} ${response.requestOptions.path} -> ${response.statusCode}',
        );
        handler.next(response);
      },
      onError: (error, handler) {
        logger.warning(
          '${error.requestOptions.method} ${error.requestOptions.path} failed (${error.type.name})',
        );
        handler.next(error);
      },
    ),
  );

  return dio;
}

final apiDioProvider = Provider<Dio>((ref) {
  final config = ref.watch(appConfigProvider);
  final dio = createApiDio(
    config,
    getAuthToken: () => ref.read(authTokenProvider),
  );
  ref.onDispose(dio.close);
  return dio;
});

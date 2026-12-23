import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_provider.dart';
import '../config/app_config.dart';
import 'api_error.dart';

/// Parsed response from `GET /v1/health` matching backend `HealthResponse`.
class HealthStatus {
  const HealthStatus({
    required this.status,
    required this.appName,
    required this.version,
    required this.environment,
    required this.database,
    required this.databaseEngine,
    required this.googleMapsConfigured,
    required this.googleNavigationSdkEnabled,
    this.requestId,
  });

  final String status;
  final String appName;
  final String version;
  final String environment;
  final String database;
  final String databaseEngine;
  final bool googleMapsConfigured;
  final bool googleNavigationSdkEnabled;
  final String? requestId;

  bool get isHealthy => status == 'ok' && database == 'ok';

  factory HealthStatus.fromJson(
    Map<String, dynamic> json, {
    String? requestId,
  }) {
    return HealthStatus(
      status: (json['status'] as String?) ?? 'unknown',
      appName: (json['app_name'] as String?) ?? 'RouteWise v2',
      version: (json['version'] as String?) ?? 'unknown',
      environment: (json['environment'] as String?) ?? 'unknown',
      database: (json['database'] as String?) ?? 'unknown',
      databaseEngine: (json['database_engine'] as String?) ?? 'unknown',
      googleMapsConfigured: (json['google_maps_configured'] as bool?) ?? false,
      googleNavigationSdkEnabled:
          (json['google_navigation_sdk_enabled'] as bool?) ?? false,
      requestId: requestId ?? (json['request_id'] as String?),
    );
  }
}

/// Central HTTP client for all RouteWise v2 backend requests.
///
/// Automatically attaches `X-RouteWise-Client-Id` for guest isolation and
/// `Authorization: Bearer <token>` whenever the user is signed in.
class RouteWiseApiClient {
  RouteWiseApiClient({
    required this.dio,
    required Future<String> Function() resolveClientId,
    required String? Function() resolveBearerToken,
  }) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          options.headers['Accept'] = 'application/json';
          final clientId = await resolveClientId();
          if (clientId.isNotEmpty) {
            options.headers['X-RouteWise-Client-Id'] = clientId;
          }
          final bearerToken = resolveBearerToken();
          if (bearerToken != null && bearerToken.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $bearerToken';
          } else {
            options.headers.remove('Authorization');
          }
          handler.next(options);
        },
      ),
    );
  }

  final Dio dio;

  /// Probes `GET /v1/health`. Accepts both HTTP 200 (healthy) and HTTP 503
  /// (degraded database) when the structured health payload is returned.
  Future<HealthStatus> checkHealth() async {
    try {
      final response = await dio.get<Map<String, dynamic>>(
        '/v1/health',
        options: Options(
          validateStatus: (status) => status == 200 || status == 503,
        ),
      );
      final payload = response.data;
      if (payload is Map<String, dynamic> && payload.containsKey('status')) {
        return HealthStatus.fromJson(
          payload,
          requestId: response.headers.value('x-request-id'),
        );
      }
      throw ApiError(
        errorCode: 'invalid_health_response',
        message: 'Received an unexpected health response from the server.',
        statusCode: response.statusCode,
        isRetryable: true,
      );
    } on DioException catch (error) {
      throw ApiError.fromDioException(error);
    }
  }

  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    return _requestJson(
      () => dio.get<dynamic>(path, queryParameters: queryParameters),
    );
  }

  Future<Map<String, dynamic>> postJson(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    return _requestJson(() => dio.post<dynamic>(path, data: body));
  }

  Future<Map<String, dynamic>> putJson(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    return _requestJson(() => dio.put<dynamic>(path, data: body));
  }

  Future<Map<String, dynamic>> deleteJson(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    return _requestJson(
      () => dio.delete<dynamic>(path, queryParameters: queryParameters),
    );
  }

  Future<Map<String, dynamic>> _requestJson(
    Future<Response<dynamic>> Function() send,
  ) async {
    try {
      final response = await send();
      final data = response.data;
      if (data is Map<String, dynamic>) {
        return data;
      }
      throw ApiError(
        errorCode: 'invalid_response_format',
        message: 'Expected a JSON object from the server.',
        statusCode: response.statusCode,
        isRetryable: false,
      );
    } on DioException catch (error) {
      throw ApiError.fromDioException(error);
    }
  }
}

/// Base Dio provider configured from `AppConfig`. Can be overridden in tests
/// with a custom `HttpClientAdapter`.
final dioProvider = Provider<Dio>((ref) {
  final config = ref.watch(appConfigProvider);
  return Dio(
    BaseOptions(
      baseUrl: config.apiBaseUrl,
      connectTimeout: config.connectTimeout,
      receiveTimeout: config.receiveTimeout,
      contentType: 'application/json',
    ),
  );
});

/// Authoritative Riverpod provider for the backend API client.
final apiClientProvider = Provider<RouteWiseApiClient>((ref) {
  final dio = ref.watch(dioProvider);
  return RouteWiseApiClient(
    dio: dio,
    resolveClientId: () => ref.read(authProvider.notifier).ensureInitialized(),
    resolveBearerToken: () {
      final auth = ref.read(authProvider);
      return auth.isAuthenticated ? auth.idToken : null;
    },
  );
});

/// Live health probe provider for `GET /v1/health`.
final backendHealthProvider = FutureProvider<HealthStatus>((ref) {
  final client = ref.watch(apiClientProvider);
  return client.checkHealth();
});

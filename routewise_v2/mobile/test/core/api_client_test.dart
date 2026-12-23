import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:routewise_v2/core/auth/auth_provider.dart';
import 'package:routewise_v2/core/config/app_config.dart';
import 'package:routewise_v2/core/network/api_client.dart';
import 'package:routewise_v2/core/network/api_error.dart';
import 'package:routewise_v2/core/network/client_id_store.dart';

typedef _StubResponder = Future<ResponseBody> Function(RequestOptions options);

class _FakeHttpClientAdapter implements HttpClientAdapter {
  _FakeHttpClientAdapter(this._responder);

  final _StubResponder _responder;
  final List<RequestOptions> capturedRequests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    capturedRequests.add(options);
    return _responder(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(
  Map<String, dynamic> body,
  int statusCode, {
  Map<String, List<String>> extraHeaders = const {},
}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...extraHeaders,
    },
  );
}

void main() {
  group('RouteWiseApiClient', () {
    test(
      'attaches X-RouteWise-Client-Id in guest mode and Bearer when signed in',
      () async {
        final adapter = _FakeHttpClientAdapter((options) async {
          return _jsonResponse(
            {
              'status': 'ok',
              'app_name': 'RouteWise v2',
              'version': '0.1.0',
              'environment': 'development',
              'database': 'ok',
              'database_engine': 'sqlite',
              'google_maps_configured': true,
              'google_navigation_sdk_enabled': false,
            },
            200,
            extraHeaders: {
              'x-request-id': ['req-123'],
            },
          );
        });

        final dio = Dio(BaseOptions(baseUrl: 'https://api.routewise.test'))
          ..httpClientAdapter = adapter;

        final container = ProviderContainer(
          overrides: [
            appConfigProvider.overrideWithValue(
              const AppConfig(
                environment: AppEnvironment.development,
                apiBaseUrl: 'https://api.routewise.test',
                isReleaseMode: false,
              ),
            ),
            clientIdStoreProvider.overrideWithValue(
              InMemoryClientIdStore(initialId: 'guest-device-001'),
            ),
            dioProvider.overrideWithValue(dio),
          ],
        );
        addTearDown(container.dispose);

        final client = container.read(apiClientProvider);

        // 1) Guest request sends client ID and NO Authorization header.
        final health = await client.checkHealth();
        expect(health.isHealthy, isTrue);
        expect(health.appName, 'RouteWise v2');
        expect(health.databaseEngine, 'sqlite');
        expect(health.googleMapsConfigured, isTrue);
        expect(health.googleNavigationSdkEnabled, isFalse);
        expect(health.requestId, 'req-123');
        expect(
          adapter.capturedRequests.last.headers['X-RouteWise-Client-Id'],
          'guest-device-001',
        );
        expect(
          adapter.capturedRequests.last.headers.containsKey('Authorization'),
          isFalse,
        );

        // 2) Authenticated request sends Bearer header.
        container
            .read(authProvider.notifier)
            .setAuthenticated(
              userId: 'firebase-uid-9',
              idToken: 'fake-id-token-abc',
              displayName: 'Test Traveler',
            );
        await client.checkHealth();
        expect(
          adapter.capturedRequests.last.headers['Authorization'],
          'Bearer fake-id-token-abc',
        );

        // 3) Signing out removes Bearer header cleanly.
        await container.read(authProvider.notifier).signOut();
        await client.checkHealth();
        expect(
          adapter.capturedRequests.last.headers.containsKey('Authorization'),
          isFalse,
        );
      },
    );

    test('parses HTTP 503 degraded health payload without crashing', () async {
      final adapter = _FakeHttpClientAdapter((options) async {
        return _jsonResponse({
          'status': 'degraded',
          'app_name': 'RouteWise v2',
          'version': '0.1.0',
          'environment': 'production',
          'database': 'unavailable',
          'database_engine': 'postgresql',
          'google_maps_configured': true,
          'google_navigation_sdk_enabled': false,
        }, 503);
      });

      final dio = Dio(BaseOptions(baseUrl: 'https://api.routewise.test'))
        ..httpClientAdapter = adapter;

      final client = RouteWiseApiClient(
        dio: dio,
        resolveClientId: () async => 'guest-503',
        resolveBearerToken: () => null,
      );

      final health = await client.checkHealth();
      expect(health.isHealthy, isFalse);
      expect(health.status, 'degraded');
      expect(health.database, 'unavailable');
    });

    test(
      'parses backend ErrorResponse JSON into structured ApiError',
      () async {
        final adapter = _FakeHttpClientAdapter((options) async {
          return _jsonResponse({
            'error_code': 'unauthorized',
            'message': 'Firebase ID token has expired.',
            'request_id': 'req-401',
            'details': {'reason': 'expired'},
          }, 401);
        });

        final dio = Dio(BaseOptions(baseUrl: 'https://api.routewise.test'))
          ..httpClientAdapter = adapter;

        final client = RouteWiseApiClient(
          dio: dio,
          resolveClientId: () async => 'guest-401',
          resolveBearerToken: () => 'expired-token',
        );

        await expectLater(
          () => client.getJson('/v1/account/me'),
          throwsA(
            isA<ApiError>()
                .having((e) => e.errorCode, 'errorCode', 'unauthorized')
                .having((e) => e.statusCode, 'statusCode', 401)
                .having((e) => e.requestId, 'requestId', 'req-401')
                .having((e) => e.isRetryable, 'isRetryable', isFalse),
          ),
        );
      },
    );

    test('maps network timeout DioException into retryable ApiError', () {
      final dioError = DioException(
        requestOptions: RequestOptions(path: '/v1/health'),
        type: DioExceptionType.receiveTimeout,
      );

      final parsed = ApiError.fromDioException(dioError);
      expect(parsed.errorCode, 'request_timeout');
      expect(parsed.isNetworkError, isTrue);
      expect(parsed.isRetryable, isTrue);
    });
  });
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/data/repositories/health_repository.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => _handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  group('HealthRepository', () {
    test('parses valid GET /api/v1/health payload', () async {
      final dio = Dio(BaseOptions(baseUrl: 'http://10.0.2.2:8000'));
      dio.httpClientAdapter = _StubAdapter((options) async {
        expect(options.path, '/api/v1/health');
        final body = jsonEncode(<String, dynamic>{
          'status': 'ok',
          'app': 'RouteWise',
          'version': '0.1.0',
          'environment': 'development',
          'database': 'ok',
          'providers': <String, dynamic>{
            'places': <String, dynamic>{
              'name': 'geoapify',
              'api_key_configured': false,
              'enabled': true,
            },
            'routing': <String, dynamic>{
              'name': 'ors',
              'api_key_configured': false,
              'enabled': true,
            },
          },
          'flags': <String, dynamic>{
            'overpass_dev_fallback_enabled': false,
            'google_adapter_enabled': false,
            'debug_quota_override_enabled': true,
          },
        });
        return ResponseBody.fromString(
          body,
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>[Headers.jsonContentType],
          },
        );
      });

      final repo = HealthRepository(dio);
      final health = await repo.fetchHealth();

      expect(health.isHealthy, isTrue);
      expect(health.app, 'RouteWise');
      expect(health.version, '0.1.0');
      expect(health.providers['places']?.name, 'geoapify');
      expect(health.providers['places']?.apiKeyConfigured, isFalse);
      expect(health.flags['google_adapter_enabled'], isFalse);
    });

    test('throws BackendException on HTTP 503', () async {
      final dio = Dio(BaseOptions(baseUrl: 'http://10.0.2.2:8000'));
      dio.httpClientAdapter = _StubAdapter((_) async {
        final body = jsonEncode(<String, dynamic>{
          'detail': 'Database temporarily unavailable.',
          'reason': 'database_error',
        });
        return ResponseBody.fromString(
          body,
          503,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>[Headers.jsonContentType],
          },
        );
      });

      final repo = HealthRepository(dio);
      await expectLater(
        repo.fetchHealth(),
        throwsA(
          isA<BackendException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.code, 'code', 'database_error'),
        ),
      );
    });
  });
}

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:routewise/core/config/app_config.dart';
import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/logging/app_logger.dart';

void main() {
  group('AppConfig', () {
    test(
      'uses Android emulator localhost and OpenFreeMap style by default',
      () {
        final config = AppConfig.fromEnvironment();
        expect(config.apiBaseUrl, 'http://10.0.2.2:8000');
        expect(
          config.mapStyleUrl,
          'https://tiles.openfreemap.org/styles/liberty',
        );
        expect(config.isDevelopment, isTrue);
        expect(config.requestTimeout.inSeconds, 10);
      },
    );

    test('accepts valid HTTPS API URL in production/release and strips trailing slash', () {
      final config = AppConfig.fromValues(
        rawBaseUrl: 'https://api.routewise.example.com/',
        environment: 'production',
        isReleaseBuild: true,
        quotaOverride: true,
      );
      expect(config.apiBaseUrl, 'https://api.routewise.example.com');
      expect(config.isDevelopment, isFalse);
      expect(config.debugQuotaOverride, isFalse);
    });

    test('rejects localhost, emulator addresses, and cleartext HTTP in production/release builds', () {
      for (final badUrl in const [
        'http://10.0.2.2:8000',
        'https://10.0.2.2:8000',
        'https://localhost:8000',
        'https://127.0.0.1:8000',
        'https://0.0.0.0:8000',
        'http://api.routewise.example.com',
        '',
      ]) {
        expect(
          () => AppConfig.fromValues(
            rawBaseUrl: badUrl,
            environment: 'production',
            isReleaseBuild: true,
          ),
          throwsStateError,
          reason: 'Expected $badUrl to be rejected in production builds',
        );
      }
    });

    test(
      'accepts valid HTTPS API URL in production/release and strips trailing slash',
      () {
        final config = AppConfig.fromValues(
          rawBaseUrl: 'https://api.routewise.example.com/',
          environment: 'production',
          isReleaseBuild: true,
          quotaOverride: true,
        );
        expect(config.apiBaseUrl, 'https://api.routewise.example.com');
        expect(config.isDevelopment, isFalse);
        expect(config.debugQuotaOverride, isFalse);
      },
    );

    test(
      'rejects localhost, emulator addresses, and cleartext HTTP in production/release builds',
      () {
        for (final badUrl in const [
          'http://10.0.2.2:8000',
          'https://10.0.2.2:8000',
          'https://localhost:8000',
          'https://127.0.0.1:8000',
          'https://0.0.0.0:8000',
          'http://api.routewise.example.com',
          '',
        ]) {
          expect(
            () => AppConfig.fromValues(
              rawBaseUrl: badUrl,
              environment: 'production',
              isReleaseBuild: true,
            ),
            throwsStateError,
            reason: 'Expected $badUrl to be rejected in production builds',
          );
        }
      },
    );
  });

  group('AppLogger.redact', () {
    test('strips bearer tokens, api keys, and precise coordinates', () {
      const raw =
          'GET /places?apiKey=secret999 Authorization: Bearer jwt.part.sig '
          'latitude=10.060123 longitude=76.628912 pair 9.93123,76.26731';
      final cleaned = AppLogger.redact(raw);
      expect(cleaned, isNot(contains('secret999')));
      expect(cleaned, isNot(contains('jwt.part.sig')));
      expect(cleaned, isNot(contains('10.060123')));
      expect(cleaned, isNot(contains('76.628912')));
      expect(cleaned, isNot(contains('9.93123')));
      expect(cleaned, contains('[REDACTED_SECRET]'));
      expect(cleaned, contains('[REDACTED_COORD]'));
    });
  });

  group('mapDioException', () {
    test('maps timeout to NetworkException', () {
      final err = DioException(
        requestOptions: RequestOptions(path: '/api/v1/health'),
        type: DioExceptionType.connectionTimeout,
      );
      final mapped = mapDioException(err);
      expect(mapped, isA<NetworkException>());
      expect(mapped.code, 'timeout');
    });

    test('maps structured backend 429 ErrorResponse to BackendException', () {
      final req = RequestOptions(path: '/api/v1/health');
      final err = DioException(
        requestOptions: req,
        type: DioExceptionType.badResponse,
        response: Response<Map<String, dynamic>>(
          requestOptions: req,
          statusCode: 429,
          data: <String, dynamic>{
            'detail': 'Provider request limit reached',
            'reason': 'provider_quota',
            'retry_after_seconds': 60,
          },
        ),
      );
      final mapped = mapDioException(err);
      expect(mapped, isA<BackendException>());
      expect(mapped.statusCode, 429);
      expect(mapped.code, 'provider_quota');
      expect(mapped.retryAfterSeconds, 60);
      expect(mapped.userMessage, 'Provider request limit reached');
    });
  });
}

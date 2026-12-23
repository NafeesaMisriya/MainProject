import 'package:flutter_test/flutter_test.dart';
import 'package:routewise_v2/core/config/app_config.dart';

void main() {
  group('AppConfig.fromEnvironment', () {
    test('defaults to Android emulator localhost in development mode', () {
      final config = AppConfig.fromEnvironment(
        rawBaseUrl: '',
        rawEnvironment: '',
        isReleaseMode: false,
      );

      expect(config.environment, AppEnvironment.development);
      expect(config.apiBaseUrl, AppConfig.defaultDevelopmentApiBaseUrl);
      expect(config.isReleaseMode, isFalse);
    });

    test('strips trailing slash from valid HTTPS production URL', () {
      final config = AppConfig.fromEnvironment(
        rawBaseUrl: 'https://api.routewise.example/',
        rawEnvironment: 'production',
        isReleaseMode: true,
      );

      expect(config.environment, AppEnvironment.production);
      expect(config.apiBaseUrl, 'https://api.routewise.example');
      expect(config.isReleaseMode, isTrue);
    });

    test('rejects missing API_BASE_URL in release mode', () {
      expect(
        () => AppConfig.fromEnvironment(
          rawBaseUrl: '',
          rawEnvironment: 'production',
          isReleaseMode: true,
        ),
        throwsStateError,
      );
    });

    test('rejects HTTP URL in release or production mode', () {
      expect(
        () => AppConfig.fromEnvironment(
          rawBaseUrl: 'http://10.0.2.2:8000',
          rawEnvironment: 'production',
          isReleaseMode: true,
        ),
        throwsStateError,
      );
      expect(
        () => AppConfig.fromEnvironment(
          rawBaseUrl: 'http://api.routewise.example',
          rawEnvironment: 'production',
          isReleaseMode: false,
        ),
        throwsStateError,
      );
    });

    test('rejects local loopback hosts in production mode even over HTTPS', () {
      expect(
        () => AppConfig.fromEnvironment(
          rawBaseUrl: 'https://localhost:8000',
          rawEnvironment: 'production',
          isReleaseMode: true,
        ),
        throwsStateError,
      );
      expect(
        () => AppConfig.fromEnvironment(
          rawBaseUrl: 'https://10.0.2.2:8000',
          rawEnvironment: 'production',
          isReleaseMode: true,
        ),
        throwsStateError,
      );
    });

    test('rejects unsupported APP_ENV values and non-http schemes', () {
      expect(
        () => AppConfig.fromEnvironment(
          rawBaseUrl: 'https://api.routewise.example',
          rawEnvironment: 'qa-invalid',
          isReleaseMode: false,
        ),
        throwsStateError,
      );
      expect(
        () => AppConfig.fromEnvironment(
          rawBaseUrl: 'ftp://api.routewise.example',
          rawEnvironment: 'development',
          isReleaseMode: false,
        ),
        throwsStateError,
      );
    });
  });
}

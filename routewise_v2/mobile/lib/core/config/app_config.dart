import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Deployment environment for the RouteWise v2 Flutter client.
enum AppEnvironment {
  development,
  staging,
  production;

  static AppEnvironment parse(String raw, {required bool isReleaseMode}) {
    final normalized = raw.trim().toLowerCase();
    switch (normalized) {
      case 'prod':
      case 'production':
        return AppEnvironment.production;
      case 'stage':
      case 'staging':
        return AppEnvironment.staging;
      case 'dev':
      case 'development':
        return AppEnvironment.development;
      case '':
        return isReleaseMode
            ? AppEnvironment.production
            : AppEnvironment.development;
      default:
        throw StateError(
          'Unsupported APP_ENV "$raw". Expected development, staging, or production.',
        );
    }
  }
}

/// Immutable environment configuration for the RouteWise v2 Flutter client.
///
/// Enforces strict HTTPS backend URLs in release and production builds so a
/// misconfigured build can never ship pointing at localhost or 10.0.2.2.
class AppConfig {
  const AppConfig({
    required this.environment,
    required this.apiBaseUrl,
    required this.isReleaseMode,
    this.connectTimeout = const Duration(seconds: 10),
    this.receiveTimeout = const Duration(seconds: 15),
  });

  static const String defaultDevelopmentApiBaseUrl = 'http://10.0.2.2:8000';

  static const String _envApiBaseUrl = String.fromEnvironment('API_BASE_URL');
  static const String _envAppEnv = String.fromEnvironment('APP_ENV');

  static const Set<String> _blockedProductionHosts = {
    'localhost',
    '127.0.0.1',
    '0.0.0.0',
    '10.0.2.2',
    '::1',
  };

  final AppEnvironment environment;
  final String apiBaseUrl;
  final bool isReleaseMode;
  final Duration connectTimeout;
  final Duration receiveTimeout;

  factory AppConfig.fromEnvironment({
    String? rawBaseUrl,
    String? rawEnvironment,
    bool? isReleaseMode,
  }) {
    final release = isReleaseMode ?? kReleaseMode;
    final env = AppEnvironment.parse(
      rawEnvironment ?? _envAppEnv,
      isReleaseMode: release,
    );
    final configuredUrl = (rawBaseUrl ?? _envApiBaseUrl).trim();
    final requiresHttps = release || env == AppEnvironment.production;

    final candidate = configuredUrl.isNotEmpty
        ? configuredUrl
        : (requiresHttps ? '' : defaultDevelopmentApiBaseUrl);

    final validated = _validateAndNormalizeBaseUrl(
      candidate,
      requiresHttps: requiresHttps,
    );

    return AppConfig(
      environment: env,
      apiBaseUrl: validated,
      isReleaseMode: release,
    );
  }

  static String _validateAndNormalizeBaseUrl(
    String raw, {
    required bool requiresHttps,
  }) {
    if (raw.isEmpty) {
      throw StateError(
        'Production/release builds require an HTTPS --dart-define=API_BASE_URL.',
      );
    }

    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasScheme || uri.host.trim().isEmpty) {
      throw StateError('Invalid API_BASE_URL "$raw": expected a full URL.');
    }

    final scheme = uri.scheme.toLowerCase();
    if (requiresHttps) {
      if (scheme != 'https') {
        throw StateError(
          'Production/release builds require an HTTPS --dart-define=API_BASE_URL '
          '(got "$raw").',
        );
      }
      if (_blockedProductionHosts.contains(uri.host.toLowerCase())) {
        throw StateError(
          'Production/release builds cannot target local host "${uri.host}".',
        );
      }
    } else if (scheme != 'http' && scheme != 'https') {
      throw StateError(
        'API_BASE_URL must use http or https scheme (got "$raw").',
      );
    }

    final trimmed = raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
    return trimmed;
  }

  @override
  String toString() =>
      'AppConfig(environment: ${environment.name}, apiBaseUrl: $apiBaseUrl, '
      'isReleaseMode: $isReleaseMode)';
}

/// Authoritative Riverpod provider for validated application configuration.
final appConfigProvider = Provider<AppConfig>(
  (ref) => AppConfig.fromEnvironment(),
);

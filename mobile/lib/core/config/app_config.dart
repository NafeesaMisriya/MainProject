import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Environment-driven application configuration for RouteWise.
///
/// Override at build/run time via `--dart-define`:
/// - `API_BASE_URL` (default in dev: `http://10.0.2.2:8000`; REQUIRED HTTPS URL in release/production)
/// - `MAP_STYLE_URL` (default: OpenFreeMap Liberty vector style)
/// - `APP_ENV` (default: `development`; set `production` for release builds)
/// - `DEBUG_QUOTA_OVERRIDE` (default: `false`; only honored by backend in dev+debug)
@immutable
class AppConfig {
  const AppConfig({
    required this.apiBaseUrl,
    required this.mapStyleUrl,
    required this.environment,
    required this.requestTimeout,
    required this.debugQuotaOverride,
  });

  factory AppConfig.fromEnvironment() {
    const rawBaseUrl = String.fromEnvironment(
      'API_BASE_URL',
      defaultValue: defaultEmulatorBaseUrl,
    );
    const rawMapStyleUrl = String.fromEnvironment(
      'MAP_STYLE_URL',
      defaultValue: defaultMapStyleUrl,
    );
    const env = String.fromEnvironment('APP_ENV', defaultValue: 'development');
    const timeoutSeconds = int.fromEnvironment(
      'API_TIMEOUT_SECONDS',
      defaultValue: 10,
    );
    const quotaOverride = bool.fromEnvironment(
      'DEBUG_QUOTA_OVERRIDE',
      defaultValue: false,
    );

    return AppConfig.fromValues(
      rawBaseUrl: rawBaseUrl,
      rawMapStyleUrl: rawMapStyleUrl,
      environment: env,
      timeoutSeconds: timeoutSeconds,
      quotaOverride: quotaOverride,
      isReleaseBuild: kReleaseMode,
    );
  }

  /// Testable factory enforcing that production/release builds never use
  /// localhost, emulator addresses (`10.0.2.2`), or cleartext HTTP.
  factory AppConfig.fromValues({
    required String rawBaseUrl,
    String rawMapStyleUrl = defaultMapStyleUrl,
    String environment = 'development',
    int timeoutSeconds = 10,
    bool quotaOverride = false,
    bool isReleaseBuild = false,
  }) {
    final trimmed = rawBaseUrl.trim();
    final normalizedBaseUrl = trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
    final isProd = isReleaseBuild || environment.toLowerCase() == 'production';

    if (isProd) {
      validateProductionApiUrl(normalizedBaseUrl);
    }

    return AppConfig(
      apiBaseUrl: normalizedBaseUrl,
      mapStyleUrl: rawMapStyleUrl,
      environment: environment,
      requestTimeout: Duration(
        seconds: timeoutSeconds > 0 ? timeoutSeconds : 10,
      ),
      debugQuotaOverride: !isProd && kDebugMode && quotaOverride,
    );
  }

  static const Set<String> _forbiddenProdHosts = <String>{
    'localhost',
    '127.0.0.1',
    '10.0.2.2',
    '10.0.3.2',
    '0.0.0.0',
    '::1',
  };

  /// Validates that a production/release API URL uses HTTPS and a non-local host.
  static void validateProductionApiUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty) {
      throw StateError(
        'Production/release builds require an HTTPS --dart-define=API_BASE_URL (got "$url").',
      );
    }
    final host = uri.host.toLowerCase();
    if (_forbiddenProdHosts.contains(host) || host.endsWith('.local')) {
      throw StateError(
        'Production/release builds must not target localhost or emulator address "$host".',
      );
    }
  }

  static const String defaultEmulatorBaseUrl = 'http://10.0.2.2:8000';
  static const String defaultMapStyleUrl =
      'https://tiles.openfreemap.org/styles/liberty';
  static const String mapAttributionShort =
      '© OpenFreeMap · © OpenMapTiles · © OpenStreetMap contributors';
  static const String osmCopyrightUrl =
      'https://www.openstreetmap.org/copyright';

  final String apiBaseUrl;
  final String mapStyleUrl;
  final String environment;
  final Duration requestTimeout;
  final bool debugQuotaOverride;

  bool get isDevelopment => environment.toLowerCase() == 'development';
}

final appConfigProvider = Provider<AppConfig>((ref) {
  return AppConfig.fromEnvironment();
});

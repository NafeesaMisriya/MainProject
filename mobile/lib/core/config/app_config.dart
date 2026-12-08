import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Environment-driven application configuration for RouteWise.
///
/// Override at build/run time via `--dart-define`:
/// - `API_BASE_URL` (default: `http://10.0.2.2:8000` for Android emulator host access)
/// - `MAP_STYLE_URL` (default: OpenFreeMap Liberty vector style)
/// - `APP_ENV` (default: `development`)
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

    final normalizedBaseUrl = rawBaseUrl.endsWith('/')
        ? rawBaseUrl.substring(0, rawBaseUrl.length - 1)
        : rawBaseUrl;

    return AppConfig(
      apiBaseUrl: normalizedBaseUrl,
      mapStyleUrl: rawMapStyleUrl,
      environment: env,
      requestTimeout: Duration(
        seconds: timeoutSeconds > 0 ? timeoutSeconds : 10,
      ),
      debugQuotaOverride: kDebugMode && quotaOverride,
    );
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

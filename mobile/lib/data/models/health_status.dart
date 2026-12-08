import 'package:flutter/foundation.dart';

/// Non-secret provider status returned by `GET /api/v1/health`.
@immutable
class ProviderHealthInfo {
  const ProviderHealthInfo({
    required this.name,
    required this.apiKeyConfigured,
    required this.enabled,
  });

  factory ProviderHealthInfo.fromJson(Map<String, dynamic> json) {
    return ProviderHealthInfo(
      name: (json['name'] as String?) ?? 'unknown',
      apiKeyConfigured: (json['api_key_configured'] as bool?) ?? false,
      enabled: (json['enabled'] as bool?) ?? false,
    );
  }

  final String name;
  final bool apiKeyConfigured;
  final bool enabled;
}

/// Typed representation of the FastAPI `GET /api/v1/health` payload.
@immutable
class HealthStatus {
  const HealthStatus({
    required this.status,
    required this.app,
    required this.version,
    required this.environment,
    required this.database,
    required this.providers,
    required this.flags,
  });

  factory HealthStatus.fromJson(Map<String, dynamic> json) {
    final rawProviders = json['providers'];
    final parsedProviders = <String, ProviderHealthInfo>{};
    if (rawProviders is Map<String, dynamic>) {
      for (final entry in rawProviders.entries) {
        if (entry.value is Map<String, dynamic>) {
          parsedProviders[entry.key] = ProviderHealthInfo.fromJson(
            entry.value as Map<String, dynamic>,
          );
        }
      }
    }

    final rawFlags = json['flags'];
    final parsedFlags = <String, bool>{};
    if (rawFlags is Map<String, dynamic>) {
      for (final entry in rawFlags.entries) {
        if (entry.value is bool) {
          parsedFlags[entry.key] = entry.value as bool;
        }
      }
    }

    return HealthStatus(
      status: (json['status'] as String?) ?? 'unknown',
      app: (json['app'] as String?) ?? 'RouteWise',
      version: (json['version'] as String?) ?? '0.0.0',
      environment: (json['environment'] as String?) ?? 'unknown',
      database: (json['database'] as String?) ?? 'unknown',
      providers: Map.unmodifiable(parsedProviders),
      flags: Map.unmodifiable(parsedFlags),
    );
  }

  final String status;
  final String app;
  final String version;
  final String environment;
  final String database;
  final Map<String, ProviderHealthInfo> providers;
  final Map<String, bool> flags;

  bool get isHealthy => status == 'ok' && database == 'ok';
}

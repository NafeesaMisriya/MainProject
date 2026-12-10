import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/core/config/app_config.dart';
import 'package:routewise/core/logging/app_logger.dart';

const String debugQuotaOverrideHeader = 'X-RouteWise-Debug-Quota-Override';
const String clientIdHeader = 'X-RouteWise-Client-Id';
const String _clientIdPrefKey = 'routewise_device_client_id';

/// Holds the active verified Firebase ID token (null in Guest Mode).
final authTokenProvider = StateProvider<String?>((ref) => null);

/// Generates a compact, stable per-install guest client ID so devices do not
/// collide on the backend's fallback `"guest:local-guest"` quota bucket.
String generateClientId({Random? random, DateTime? now}) {
  final rng = random ?? Random.secure();
  final ts = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch
      .toRadixString(36);
  final suffix = List<String>.generate(
    10,
    (_) => rng.nextInt(36).toRadixString(36),
  ).join();
  return 'rw-$ts-$suffix';
}

/// Resolves and persists a per-device client ID in SharedPreferences (lazy).
class DeviceClientIdStore {
  String? _cached;
  Future<String>? _pending;

  Future<String> getOrCreate() {
    if (_cached != null) return Future<String>.value(_cached!);
    return _pending ??= _loadOrGenerate();
  }

  Future<String> _loadOrGenerate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getString(_clientIdPrefKey)?.trim();
      if (existing != null && existing.isNotEmpty) {
        _cached = existing;
        return existing;
      }
      final created = generateClientId();
      await prefs.setString(_clientIdPrefKey, created);
      _cached = created;
      return created;
    } catch (_) {
      // Fallback to in-memory per-session ID if SharedPreferences is unavailable.
      _cached ??= generateClientId();
      return _cached!;
    }
  }
}

final deviceClientIdStoreProvider = Provider<DeviceClientIdStore>((ref) {
  return DeviceClientIdStore();
});

/// Builds a configured [Dio] instance targeting the RouteWise FastAPI backend.
Dio createApiDio(
  AppConfig config, {
  String? Function()? getAuthToken,
  Future<String> Function()? getClientId,
}) {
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
      onRequest: (options, handler) async {
        final token = getAuthToken?.call();
        if (token != null &&
            token.isNotEmpty &&
            !options.headers.containsKey('Authorization')) {
          options.headers['Authorization'] = 'Bearer $token';
        }
        if (getClientId != null &&
            !options.headers.containsKey(clientIdHeader)) {
          final cid = await getClientId();
          if (cid.isNotEmpty) {
            options.headers[clientIdHeader] = cid;
          }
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
  final clientIdStore = ref.watch(deviceClientIdStoreProvider);
  final dio = createApiDio(
    config,
    getAuthToken: () => ref.read(authTokenProvider),
    getClientId: clientIdStore.getOrCreate,
  );
  ref.onDispose(dio.close);
  return dio;
});

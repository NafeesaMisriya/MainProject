import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/network/api_client.dart';
import 'package:routewise/data/models/health_status.dart';

/// Repository for checking FastAPI backend health (`GET /api/v1/health`).
class HealthRepository {
  const HealthRepository(this._dio);

  final Dio _dio;

  Future<HealthStatus> fetchHealth() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>('/api/v1/health');
      final data = response.data;
      if (data == null) {
        throw const BackendException(
          userMessage: 'Backend returned an empty health response.',
          code: 'empty_response',
        );
      }
      return HealthStatus.fromJson(data);
    } on DioException catch (error) {
      throw mapDioException(error);
    } on AppException {
      rethrow;
    } catch (_) {
      throw const BackendException(
        userMessage: 'Failed to parse backend health response.',
        code: 'parse_error',
      );
    }
  }
}

final healthRepositoryProvider = Provider<HealthRepository>((ref) {
  return HealthRepository(ref.watch(apiDioProvider));
});

import 'package:dio/dio.dart';

/// Base typed exception for RouteWise mobile errors.
abstract class AppException implements Exception {
  const AppException({
    required this.userMessage,
    required this.code,
    this.statusCode,
    this.retryAfterSeconds,
  });

  final String userMessage;
  final String code;
  final int? statusCode;
  final int? retryAfterSeconds;

  @override
  String toString() => 'AppException($code, status=$statusCode): $userMessage';
}

/// Network reachability or timeout error.
class NetworkException extends AppException {
  const NetworkException({
    required super.userMessage,
    super.code = 'network_error',
  });
}

/// Backend HTTP or payload parsing error.
class BackendException extends AppException {
  const BackendException({
    required super.userMessage,
    required super.code,
    super.statusCode,
    super.retryAfterSeconds,
  });
}

/// Maps Dio errors into safe, user-facing [AppException] instances.
AppException mapDioException(DioException error) {
  switch (error.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.transformTimeout:
      return const NetworkException(
        userMessage:
            'Backend request timed out. Check that the server is running.',
        code: 'timeout',
      );
    case DioExceptionType.connectionError:
      return const NetworkException(
        userMessage: 'Unable to reach the RouteWise backend.',
        code: 'connection_error',
      );
    case DioExceptionType.badResponse:
      final status = error.response?.statusCode;
      final data = error.response?.data;
      String reason = 'http_error';
      String detail =
          'Backend returned an error (HTTP ${status ?? 'unknown'}).';
      int? retryAfter;
      if (data is Map<String, dynamic>) {
        if (data['reason'] is String && (data['reason'] as String).isNotEmpty) {
          reason = data['reason'] as String;
        }
        if (data['detail'] is String && (data['detail'] as String).isNotEmpty) {
          detail = data['detail'] as String;
        }
        if (data['retry_after_seconds'] is int) {
          retryAfter = data['retry_after_seconds'] as int;
        }
      }
      return BackendException(
        userMessage: detail,
        code: reason,
        statusCode: status,
        retryAfterSeconds: retryAfter,
      );
    case DioExceptionType.cancel:
      return const NetworkException(
        userMessage: 'Request was cancelled.',
        code: 'cancelled',
      );
    case DioExceptionType.badCertificate:
      return const NetworkException(
        userMessage: 'Secure connection to the server could not be verified.',
        code: 'bad_certificate',
      );
    case DioExceptionType.unknown:
      return const NetworkException(
        userMessage: 'Unexpected network error while contacting the backend.',
        code: 'unknown_network_error',
      );
  }
}

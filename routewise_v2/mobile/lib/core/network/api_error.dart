import 'package:dio/dio.dart';

/// Canonical client-side representation of backend `ErrorResponse` envelopes
/// and transport failures.
class ApiError implements Exception {
  const ApiError({
    required this.errorCode,
    required this.message,
    this.statusCode,
    this.requestId,
    this.details,
    this.isNetworkError = false,
    this.isRetryable = false,
  });

  final String errorCode;
  final String message;
  final int? statusCode;
  final String? requestId;
  final Map<String, dynamic>? details;
  final bool isNetworkError;
  final bool isRetryable;

  factory ApiError.fromJson(Map<String, dynamic> json, {int? statusCode}) {
    final code = (json['error_code'] as String?)?.trim();
    final msg = (json['message'] as String?)?.trim();
    final reqId = (json['request_id'] as String?)?.trim();
    final rawDetails = json['details'];
    final parsedDetails = rawDetails is Map<String, dynamic>
        ? rawDetails
        : null;
    final retryable =
        statusCode == null ||
        statusCode == 408 ||
        statusCode == 429 ||
        statusCode >= 500;

    return ApiError(
      errorCode: (code != null && code.isNotEmpty) ? code : 'api_error',
      message: (msg != null && msg.isNotEmpty)
          ? msg
          : 'The server could not complete this request.',
      statusCode: statusCode,
      requestId: reqId,
      details: parsedDetails,
      isRetryable: retryable,
    );
  }

  factory ApiError.fromDioException(DioException error) {
    final response = error.response;
    final statusCode = response?.statusCode;
    final data = response?.data;

    if (data is Map<String, dynamic> &&
        (data.containsKey('error_code') || data.containsKey('message'))) {
      return ApiError.fromJson(data, statusCode: statusCode);
    }

    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return const ApiError(
          errorCode: 'request_timeout',
          message: 'The request timed out. Please check your connection.',
          isNetworkError: true,
          isRetryable: true,
        );
      case DioExceptionType.connectionError:
        return const ApiError(
          errorCode: 'network_unavailable',
          message: 'Unable to reach the RouteWise server right now.',
          isNetworkError: true,
          isRetryable: true,
        );
      case DioExceptionType.cancel:
        return const ApiError(
          errorCode: 'request_cancelled',
          message: 'The request was cancelled.',
          isRetryable: false,
        );
      case DioExceptionType.badCertificate:
        return const ApiError(
          errorCode: 'tls_error',
          message: 'Secure connection verification failed.',
          isNetworkError: true,
          isRetryable: false,
        );
      case DioExceptionType.badResponse:
        return ApiError(
          errorCode: 'http_${statusCode ?? 0}',
          message: _defaultMessageForStatus(statusCode),
          statusCode: statusCode,
          isRetryable: statusCode == null || statusCode >= 500,
        );
      case DioExceptionType.unknown:
        return const ApiError(
          errorCode: 'unexpected_network_error',
          message: 'An unexpected network error occurred.',
          isNetworkError: true,
          isRetryable: true,
        );
    }
  }

  static String _defaultMessageForStatus(int? statusCode) {
    if (statusCode == null) {
      return 'Unable to complete the request.';
    }
    if (statusCode == 401) {
      return 'Your session could not be verified. Please sign in again.';
    }
    if (statusCode == 403) {
      return 'You do not have permission to access this resource.';
    }
    if (statusCode == 404) {
      return 'The requested resource was not found.';
    }
    if (statusCode == 429) {
      return 'Request limit reached. Please try again shortly.';
    }
    if (statusCode >= 500) {
      return 'The RouteWise service is temporarily unavailable.';
    }
    return 'Request failed with status $statusCode.';
  }

  String get userMessage => message;

  @override
  String toString() =>
      'ApiError(errorCode: $errorCode, statusCode: $statusCode, '
      'requestId: $requestId, message: $message)';
}

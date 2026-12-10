import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/network/api_client.dart';
import 'package:routewise/data/models/journey_models.dart';
import 'package:routewise/data/models/route_models.dart';

class JourneyRepository {
  JourneyRepository(this._dio);

  final Dio _dio;

  Future<JourneyResponse> startJourney({
    required RoutePoint origin,
    required JourneyDestination destination,
    String mode = 'destination',
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/journeys',
        data: <String, dynamic>{
          'origin': origin.toJson(),
          'destination': destination.toJson(),
          'mode': mode,
        },
      );
      return JourneyResponse.fromJson(res.data ?? const {});
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }

  Future<JourneyResponse> addStop({
    required String journeyId,
    required String placeId,
    required String name,
    required RoutePoint location,
    required RoutePoint currentLocation,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/journeys/$journeyId/stops',
        data: <String, dynamic>{
          'place_id': placeId,
          'name': name,
          'location': location.toJson(),
          'current_location': currentLocation.toJson(),
        },
      );
      return JourneyResponse.fromJson(res.data ?? const {});
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }

  Future<JourneyResponse> completeStop({
    required String journeyId,
    required String stopId,
    required RoutePoint currentLocation,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/journeys/$journeyId/stops/$stopId/complete',
        data: <String, dynamic>{'current_location': currentLocation.toJson()},
      );
      return JourneyResponse.fromJson(res.data ?? const {});
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }

  Future<JourneyResponse> skipStop({
    required String journeyId,
    required String stopId,
    required RoutePoint currentLocation,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/journeys/$journeyId/stops/$stopId/skip',
        data: <String, dynamic>{'current_location': currentLocation.toJson()},
      );
      return JourneyResponse.fromJson(res.data ?? const {});
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }

  Future<JourneyResponse> removeStop({
    required String journeyId,
    required String stopId,
    required RoutePoint currentLocation,
  }) async {
    try {
      final res = await _dio.delete<Map<String, dynamic>>(
        '/api/v1/journeys/$journeyId/stops/$stopId',
        queryParameters: <String, dynamic>{
          'lat': currentLocation.latitude,
          'lng': currentLocation.longitude,
        },
      );
      return JourneyResponse.fromJson(res.data ?? const {});
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }

  Future<JourneyResponse> reorderStops({
    required String journeyId,
    required List<String> stopIds,
    required RoutePoint currentLocation,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/journeys/$journeyId/stops/reorder',
        data: <String, dynamic>{
          'stop_ids': stopIds,
          'current_location': currentLocation.toJson(),
        },
      );
      return JourneyResponse.fromJson(res.data ?? const {});
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }

  Future<JourneyResponse> reroute({
    required String journeyId,
    required RoutePoint currentLocation,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/journeys/$journeyId/reroute',
        data: <String, dynamic>{'current_location': currentLocation.toJson()},
      );
      return JourneyResponse.fromJson(res.data ?? const {});
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }

  Future<JourneyResponse> clearJourney(String journeyId) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/journeys/$journeyId/clear',
      );
      return JourneyResponse.fromJson(res.data ?? const {});
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }
}

final journeyRepositoryProvider = Provider<JourneyRepository>((ref) {
  return JourneyRepository(ref.watch(apiDioProvider));
});

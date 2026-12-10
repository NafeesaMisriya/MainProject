import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/network/api_client.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/models/user_preferences.dart';

/// Repository for destination geocoding and route-aware corridor recommendations.
class DestinationRepository {
  const DestinationRepository(this._dio);

  final Dio _dio;

  Future<List<GeocodeCandidate>> searchDestinations(
    String query, {
    double? biasLat,
    double? biasLng,
    int limit = 5,
  }) async {
    final cleaned = query.trim();
    if (cleaned.length < 3) return const [];
    try {
      final response = await _dio.get<List<dynamic>>(
        '/api/v1/geocoding/search',
        queryParameters: <String, dynamic>{
          'q': cleaned,
          'lat': ?biasLat,
          'lng': ?biasLng,
          'limit': limit,
        },
      );
      final data = response.data ?? const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(GeocodeCandidate.fromJson)
          .toList();
    } on DioException catch (error) {
      throw mapDioException(error);
    } catch (_) {
      throw const BackendException(
        userMessage: 'Failed to parse destination search results.',
        code: 'parse_error',
      );
    }
  }

  static List<Map<String, double>> _downsampleGeometry(
    List<RoutePoint> points, {
    int maxPoints = 80,
  }) {
    if (points.length <= maxPoints) {
      return points.map((p) => p.toJson()).toList(growable: false);
    }
    final sampled = <Map<String, double>>[];
    final step = (points.length - 1) / (maxPoints - 1);
    for (var i = 0; i < maxPoints; i++) {
      final idx = (i * step).round().clamp(0, points.length - 1);
      sampled.add(points[idx].toJson());
    }
    return sampled;
  }

  Future<RecommendationFeed> fetchRouteRecommendations({
    required double originLat,
    required double originLng,
    required GeocodeCandidate destination,
    required UserPreferences preferences,
    String? focusCategory,
    String? tripPurpose,
    int maxDetourMinutes = 15,
    List<String> previouslyShownIds = const [],
    int limit = 15,
    List<RoutePoint>? routeGeometry,
    String? routeId,
    bool excludePassed = true,
  }) async {
    try {
      final validGeom = routeGeometry
          ?.where((p) => p.isValidCoordinate)
          .toList(growable: false);
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/v1/recommendations/route',
        data: <String, dynamic>{
          'current_location': <String, double>{
            'latitude': originLat,
            'longitude': originLng,
          },
          'destination': <String, double>{
            'latitude': destination.location.latitude,
            'longitude': destination.location.longitude,
          },
          'destination_name': destination.name,
          if (validGeom != null && validGeom.length >= 2)
            'route_geometry': _downsampleGeometry(validGeom),
          'route_id': ?routeId,
          'exclude_passed': excludePassed,
          'categories': preferences.categories,
          'focus_category': ?focusCategory,
          'trip_purpose': ?tripPurpose,
          'local_hour': DateTime.now().hour,
          'max_detour_minutes': maxDetourMinutes,
          'preferences': preferences.toJson(),
          'previously_shown_place_ids': previouslyShownIds,
          'limit': limit,
        },
      );
      final data = response.data;
      if (data == null) {
        throw const BackendException(
          userMessage: 'Backend returned an empty route response.',
          code: 'empty_response',
        );
      }
      return RecommendationFeed.fromJson(data);
    } on DioException catch (error) {
      throw mapDioException(error);
    } on AppException {
      rethrow;
    } catch (_) {
      throw const BackendException(
        userMessage: 'Unable to parse route recommendations.',
        code: 'parse_error',
      );
    }
  }

  Future<RouteAlternativesResult> fetchRouteAlternatives({
    required double originLat,
    required double originLng,
    required GeocodeCandidate destination,
    List<RoutePoint> intermediates = const [],
    RouteOptionsModel options = const RouteOptionsModel(),
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/v1/routes/alternatives',
        data: <String, dynamic>{
          'origin': <String, double>{
            'latitude': originLat,
            'longitude': originLng,
          },
          'destination': <String, double>{
            'latitude': destination.location.latitude,
            'longitude': destination.location.longitude,
          },
          if (intermediates.isNotEmpty)
            'intermediates': intermediates
                .where((p) => p.isValidCoordinate)
                .map((p) => p.toJson())
                .toList(growable: false),
          'options': options.toJson(),
        },
      );
      final data = response.data;
      if (data == null) {
        return const RouteAlternativesResult(
          limitedMode: true,
          limitedReason: 'empty_response',
        );
      }
      return RouteAlternativesResult.fromJson(data);
    } on DioException catch (error) {
      throw mapDioException(error);
    } catch (_) {
      throw const BackendException(
        userMessage: 'Unable to load route alternatives.',
        code: 'parse_error',
      );
    }
  }
}

final destinationRepositoryProvider = Provider<DestinationRepository>((ref) {
  return DestinationRepository(ref.watch(apiDioProvider));
});

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/logging/app_logger.dart';
import 'package:routewise/core/network/api_client.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/user_preferences.dart';

/// Repository for Explore recommendations, feedback learning, and offline last-good feed cache.
class RecommendationRepository {
  RecommendationRepository(this._dio, {Future<SharedPreferences>? prefsFuture})
    : _prefsFuture = prefsFuture ?? SharedPreferences.getInstance();

  static const String _lastFeedCacheKey = 'routewise_last_good_explore_feed_v1';
  static const _logger = AppLogger('RecommendationRepo');

  final Dio _dio;
  final Future<SharedPreferences> _prefsFuture;

  Future<RecommendationFeed> fetchExplore({
    required double latitude,
    required double longitude,
    required UserPreferences preferences,
    String? focusCategory,
    String? tripPurpose,
    String? contextPreset,
    List<String> previouslyShownIds = const [],
    int limit = 15,
    bool isMore = false,
  }) async {
    final endpoint = isMore
        ? '/api/v1/recommendations/more'
        : '/api/v1/recommendations/explore';
    final body = <String, dynamic>{
      'current_location': <String, double>{
        'latitude': latitude,
        'longitude': longitude,
      },
      'radius_meters': preferences.preferredRadiusMeters,
      'categories': preferences.categories,
      'focus_category': ?focusCategory,
      'trip_purpose': ?tripPurpose,
      'context_preset': ?contextPreset,
      'local_hour': DateTime.now().hour,
      'preferences': preferences.toJson(),
      'previously_shown_place_ids': previouslyShownIds,
      'limit': limit,
    };

    try {
      final response = await _dio.post<Map<String, dynamic>>(
        endpoint,
        data: body,
      );
      final data = response.data;
      if (data == null) {
        throw const BackendException(
          userMessage: 'Backend returned an empty recommendation feed.',
          code: 'empty_response',
        );
      }
      final feed = RecommendationFeed.fromJson(data);
      if (feed.recommendations.isNotEmpty) {
        await _cacheLastGoodFeed(feed);
      }
      return feed;
    } on DioException catch (error) {
      throw mapDioException(error);
    } on AppException {
      rethrow;
    } catch (_) {
      throw const BackendException(
        userMessage: 'Unable to parse recommendation feed.',
        code: 'parse_error',
      );
    }
  }

  Future<void> _cacheLastGoodFeed(RecommendationFeed feed) async {
    try {
      final prefs = await _prefsFuture;
      await prefs.setString(_lastFeedCacheKey, jsonEncode(feed.toJson()));
    } catch (_) {
      _logger.warning('Failed to persist last-good feed cache.');
    }
  }

  Future<RecommendationFeed?> loadLastGoodFeed() async {
    try {
      final prefs = await _prefsFuture;
      final raw = prefs.getString(_lastFeedCacheKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return RecommendationFeed.fromJson(decoded);
      }
    } catch (_) {
      _logger.warning('Corrupted cached feed ignored.');
    }
    return null;
  }

  Future<void> recordFeedback({
    required CanonicalPlace place,
    required String action,
    String collection = 'saved',
  }) async {
    try {
      await _dio.post<Map<String, dynamic>>(
        '/api/v1/feedback/recommendations',
        data: <String, dynamic>{
          'place_id': place.placeId,
          'category': place.category,
          'action': action,
          'provider': place.provider,
          'collection': collection,
        },
      );
    } on DioException catch (error) {
      _logger.warning('Feedback sync failed (${error.type.name}).');
    }
  }

  Future<void> clearDismissed() async {
    try {
      await _dio.delete<Map<String, dynamic>>('/api/v1/feedback/dismissed');
    } on DioException catch (error) {
      _logger.warning('Clear dismissed sync failed (${error.type.name}).');
    }
  }
}

final recommendationRepositoryProvider = Provider<RecommendationRepository>((
  ref,
) {
  return RecommendationRepository(ref.watch(apiDioProvider));
});

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../map/models/map_models.dart';
import 'travel_models.dart';

/// Single authoritative repository communicating with all RouteWise v2 `/v1/*` APIs.
class TravelRepository {
  const TravelRepository(this._apiClient);

  final RouteWiseApiClient _apiClient;

  Future<UserPreferencesModel> fetchPreferences() async {
    final json = await _apiClient.getJson('/v1/preferences');
    return UserPreferencesModel.fromJson(json);
  }

  Future<UserPreferencesModel> updatePreferences(
    UserPreferencesModel prefs,
  ) async {
    final json = await _apiClient.putJson(
      '/v1/preferences',
      body: prefs.toJson(),
    );
    return UserPreferencesModel.fromJson(json);
  }

  Future<InterestProfileModel> fetchInterestProfile() async {
    final json = await _apiClient.getJson('/v1/interests/profile');
    return InterestProfileModel.fromJson(json);
  }

  Future<InterestProfileModel> updateInterestProfile({
    bool? personalisationEnabled,
    List<Map<String, dynamic>>? interests,
  }) async {
    final body = <String, dynamic>{};
    if (personalisationEnabled != null) {
      body['personalisation_enabled'] = personalisationEnabled;
    }
    if (interests != null) {
      body['interests'] = interests;
    }
    final json = await _apiClient.putJson('/v1/interests/profile', body: body);
    return InterestProfileModel.fromJson(json);
  }

  Future<void> deleteInterestData({String scope = 'all'}) async {
    await _apiClient.deleteJson(
      '/v1/interests/data',
      queryParameters: {'scope': scope},
    );
  }

  Future<List<AutocompleteSuggestionModel>> autocompletePlaces({
    required String query,
    double? latitude,
    double? longitude,
    String? sessionToken,
  }) async {
    final json = await _apiClient.getJson(
      '/v1/places/autocomplete',
      queryParameters: {
        'q': query,
        'lat': ?latitude,
        'lng': ?longitude,
        'session_token': ?sessionToken,
      },
    );
    final raw = json['suggestions'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(AutocompleteSuggestionModel.fromJson)
        .toList(growable: false);
  }

  Future<PlaceModel> fetchPlaceDetails(
    String placeId, {
    bool enriched = true,
  }) async {
    final json = await _apiClient.getJson(
      '/v1/places/$placeId',
      queryParameters: {'enriched': enriched},
    );
    return PlaceModel.fromJson(json);
  }

  Future<List<RouteAlternativeModel>> computeRoutes({
    required MapPoint origin,
    required MapPoint destination,
    List<MapPoint> intermediates = const [],
    bool computeAlternatives = true,
    bool avoidTolls = false,
    bool avoidHighways = false,
  }) async {
    final json = await _apiClient.postJson(
      '/v1/routes/compute',
      body: {
        'origin': {'latitude': origin.latitude, 'longitude': origin.longitude},
        'destination': {
          'latitude': destination.latitude,
          'longitude': destination.longitude,
        },
        'intermediates': [
          for (final pt in intermediates)
            {'latitude': pt.latitude, 'longitude': pt.longitude},
        ],
        'compute_alternatives': computeAlternatives,
        'avoid_tolls': avoidTolls,
        'avoid_highways': avoidHighways,
      },
    );
    final raw = json['routes'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(RouteAlternativeModel.fromJson)
        .toList(growable: false);
  }

  Future<DiscoveryResponseModel> fetchRecommendations({
    required double latitude,
    required double longitude,
    required String mode,
    String movementState = 'stationary',
    String? focusCategory,
    String? dietaryFilter,
    String? encodedPolyline,
    double? destinationLat,
    double? destinationLng,
    int? baseRouteDistanceMeters,
    int? baseRouteDurationSeconds,
    int? localHour,
    double? headingDeg,
    double? speedMps,
    String? currentlySelectedPlaceId,
    List<String> recentAnnouncedCategories = const [],
  }) async {
    final json = await _apiClient.postJson(
      '/v1/recommendations/personalized',
      body: {
        'latitude': latitude,
        'longitude': longitude,
        'mode': mode,
        'movement_state': movementState,
        'focus_category': ?focusCategory,
        'dietary_filter': ?dietaryFilter,
        'encoded_polyline': ?encodedPolyline,
        'destination_lat': ?destinationLat,
        'destination_lng': ?destinationLng,
        'base_route_distance_meters': ?baseRouteDistanceMeters,
        'base_route_duration_seconds': ?baseRouteDurationSeconds,
        'local_hour': ?localHour,
        'heading_deg': ?headingDeg,
        'speed_mps': ?speedMps,
        'currently_selected_place_id': ?currentlySelectedPlaceId,
        'recent_announced_categories': recentAnnouncedCategories,
      },
    );
    return DiscoveryResponseModel.fromJson(json);
  }

  Future<void> recordFeedback({
    required String placeId,
    required String category,
    String? subcategory,
    required String feedbackType,
  }) async {
    await _apiClient.postJson(
      '/v1/recommendations/feedback',
      body: {
        'place_id': placeId,
        'category': category,
        'subcategory': ?subcategory,
        'feedback_type': feedbackType,
      },
    );
  }

  Future<SavedPlaceModel> savePlace({
    required String placeId,
    required String label,
    required String category,
    String? note,
  }) async {
    final json = await _apiClient.postJson(
      '/v1/saved-places',
      body: {
        'place_id': placeId,
        'label': label,
        'category': category,
        'note': ?note,
      },
    );
    return SavedPlaceModel.fromJson(json);
  }

  Future<void> deleteSavedPlace(String placeId) async {
    await _apiClient.deleteJson('/v1/saved-places/$placeId');
  }

  Future<JourneyModel> startJourney({
    required MapPoint origin,
    required PlaceModel destination,
    List<PlaceModel> initialStops = const [],
    RouteAlternativeModel? initialRoute,
  }) async {
    final json = await _apiClient.postJson(
      '/v1/journeys',
      body: {
        'origin_lat': origin.latitude,
        'origin_lng': origin.longitude,
        'destination_place_id': destination.placeId,
        'destination_name': destination.name,
        'destination_lat': destination.latitude,
        'destination_lng': destination.longitude,
        'initial_stops': [
          for (final stop in initialStops)
            {
              'place_id': stop.placeId,
              'name': stop.name,
              'category': stop.primaryType ?? 'unmapped',
              'latitude': stop.latitude,
              'longitude': stop.longitude,
            },
        ],
        if (initialRoute != null) ...{
          'initial_polyline': initialRoute.encodedPolyline,
          'initial_distance_meters': initialRoute.distanceMeters,
          'initial_duration_seconds': initialRoute.durationSeconds,
        },
      },
    );
    return JourneyModel.fromJson(json);
  }

  Future<JourneyModel> addJourneyStop({
    required String journeyId,
    required PlaceModel stop,
    required String category,
    MapPoint? currentLocation,
  }) async {
    final json = await _apiClient.postJson(
      '/v1/journeys/$journeyId/stops',
      body: {
        'place_id': stop.placeId,
        'name': stop.name,
        'category': category,
        'latitude': stop.latitude,
        'longitude': stop.longitude,
        if (currentLocation != null) ...{
          'current_lat': currentLocation.latitude,
          'current_lng': currentLocation.longitude,
        },
      },
    );
    return JourneyModel.fromJson(json);
  }

  Future<JourneyModel> completeStop({
    required String journeyId,
    required String stopId,
    MapPoint? currentLocation,
  }) async {
    final json = await _apiClient.postJson(
      '/v1/journeys/$journeyId/stops/$stopId/complete',
      body: {
        if (currentLocation != null) ...{
          'current_lat': currentLocation.latitude,
          'current_lng': currentLocation.longitude,
        },
      },
    );
    return JourneyModel.fromJson(json);
  }

  Future<JourneyModel> skipStop({
    required String journeyId,
    required String stopId,
    MapPoint? currentLocation,
  }) async {
    final json = await _apiClient.postJson(
      '/v1/journeys/$journeyId/stops/$stopId/skip',
      body: {
        if (currentLocation != null) ...{
          'current_lat': currentLocation.latitude,
          'current_lng': currentLocation.longitude,
        },
      },
    );
    return JourneyModel.fromJson(json);
  }

  Future<JourneyModel> removeStop({
    required String journeyId,
    required String stopId,
  }) async {
    final json = await _apiClient.deleteJson(
      '/v1/journeys/$journeyId/stops/$stopId',
    );
    return JourneyModel.fromJson(json);
  }

  Future<JourneyModel> clearJourney(String journeyId) async {
    final json = await _apiClient.postJson('/v1/journeys/$journeyId/clear');
    return JourneyModel.fromJson(json);
  }
}

final travelRepositoryProvider = Provider<TravelRepository>((ref) {
  return TravelRepository(ref.watch(apiClientProvider));
});

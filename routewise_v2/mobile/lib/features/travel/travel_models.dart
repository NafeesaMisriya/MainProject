import '../map/models/map_models.dart';

/// User preferences & onboarding state synced with `/v1/preferences`.
class UserPreferencesModel {
  const UserPreferencesModel({
    this.preferredCategories = const [
      'food',
      'cafes',
      'travel',
      'nature',
      'fuel',
    ],
    this.excludedCategories = const [],
    this.preferredCuisines = const [],
    this.dietaryRestrictions = const [],
    this.strictDietary = false,
    this.maxPriceLevel,
    this.preferredRadiusMeters = 5000,
    this.maxDetourMinutes = 15,
    this.maxDetourMeters = 5000,
    this.personalisationEnabled = true,
    this.proactiveVoiceEnabled = true,
    this.onboardingCompleted = false,
  });

  final List<String> preferredCategories;
  final List<String> excludedCategories;
  final List<String> preferredCuisines;
  final List<String> dietaryRestrictions;
  final bool strictDietary;
  final int? maxPriceLevel;
  final int preferredRadiusMeters;
  final int maxDetourMinutes;
  final int maxDetourMeters;
  final bool personalisationEnabled;
  final bool proactiveVoiceEnabled;
  final bool onboardingCompleted;

  factory UserPreferencesModel.fromJson(Map<String, dynamic> json) {
    return UserPreferencesModel(
      preferredCategories: _stringList(json['preferred_categories']),
      excludedCategories: _stringList(json['excluded_categories']),
      preferredCuisines: _stringList(json['preferred_cuisines']),
      dietaryRestrictions: _stringList(json['dietary_restrictions']),
      strictDietary: (json['strict_dietary'] as bool?) ?? false,
      maxPriceLevel: json['max_price_level'] as int?,
      preferredRadiusMeters: (json['preferred_radius_meters'] as int?) ?? 5000,
      maxDetourMinutes: (json['max_detour_minutes'] as int?) ?? 15,
      maxDetourMeters: (json['max_detour_meters'] as int?) ?? 5000,
      personalisationEnabled:
          (json['personalisation_enabled'] as bool?) ?? true,
      proactiveVoiceEnabled: (json['proactive_voice_enabled'] as bool?) ?? true,
      onboardingCompleted: (json['onboarding_completed'] as bool?) ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'preferred_categories': preferredCategories,
    'excluded_categories': excludedCategories,
    'preferred_cuisines': preferredCuisines,
    'dietary_restrictions': dietaryRestrictions,
    'strict_dietary': strictDietary,
    'max_price_level': maxPriceLevel,
    'preferred_radius_meters': preferredRadiusMeters,
    'max_detour_minutes': maxDetourMinutes,
    'max_detour_meters': maxDetourMeters,
    'personalisation_enabled': personalisationEnabled,
    'proactive_voice_enabled': proactiveVoiceEnabled,
    'onboarding_completed': onboardingCompleted,
  };

  UserPreferencesModel copyWith({
    List<String>? preferredCategories,
    List<String>? excludedCategories,
    List<String>? preferredCuisines,
    List<String>? dietaryRestrictions,
    bool? strictDietary,
    int? maxPriceLevel,
    bool clearMaxPriceLevel = false,
    int? preferredRadiusMeters,
    int? maxDetourMinutes,
    int? maxDetourMeters,
    bool? personalisationEnabled,
    bool? proactiveVoiceEnabled,
    bool? onboardingCompleted,
  }) {
    return UserPreferencesModel(
      preferredCategories: preferredCategories ?? this.preferredCategories,
      excludedCategories: excludedCategories ?? this.excludedCategories,
      preferredCuisines: preferredCuisines ?? this.preferredCuisines,
      dietaryRestrictions: dietaryRestrictions ?? this.dietaryRestrictions,
      strictDietary: strictDietary ?? this.strictDietary,
      maxPriceLevel: clearMaxPriceLevel
          ? null
          : (maxPriceLevel ?? this.maxPriceLevel),
      preferredRadiusMeters:
          preferredRadiusMeters ?? this.preferredRadiusMeters,
      maxDetourMinutes: maxDetourMinutes ?? this.maxDetourMinutes,
      maxDetourMeters: maxDetourMeters ?? this.maxDetourMeters,
      personalisationEnabled:
          personalisationEnabled ?? this.personalisationEnabled,
      proactiveVoiceEnabled:
          proactiveVoiceEnabled ?? this.proactiveVoiceEnabled,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
    );
  }
}

class InterestNodeModel {
  const InterestNodeModel({
    required this.category,
    this.subcategory,
    required this.score,
    required this.confidence,
    required this.sources,
    required this.active,
  });

  final String category;
  final String? subcategory;
  final double score;
  final double confidence;
  final List<String> sources;
  final bool active;

  factory InterestNodeModel.fromJson(Map<String, dynamic> json) {
    return InterestNodeModel(
      category: (json['category'] as String?) ?? 'unmapped',
      subcategory: json['subcategory'] as String?,
      score: ((json['score'] as num?) ?? 0).toDouble(),
      confidence: ((json['confidence'] as num?) ?? 0).toDouble(),
      sources: _stringList(json['sources']),
      active: (json['active'] as bool?) ?? true,
    );
  }
}

class InterestProfileModel {
  const InterestProfileModel({
    required this.personalisationEnabled,
    required this.status,
    required this.profileConfidence,
    required this.nodes,
    required this.availableTaxonomy,
  });

  final bool personalisationEnabled;
  final String status;
  final double profileConfidence;
  final List<InterestNodeModel> nodes;
  final Map<String, List<String>> availableTaxonomy;

  factory InterestProfileModel.fromJson(Map<String, dynamic> json) {
    final rawNodes = json['nodes'] as List<dynamic>? ?? const [];
    final rawTax =
        json['available_taxonomy'] as Map<String, dynamic>? ?? const {};
    return InterestProfileModel(
      personalisationEnabled:
          (json['personalisation_enabled'] as bool?) ?? true,
      status: (json['status'] as String?) ?? 'empty',
      profileConfidence: ((json['profile_confidence'] as num?) ?? 0).toDouble(),
      nodes: rawNodes
          .whereType<Map<String, dynamic>>()
          .map(InterestNodeModel.fromJson)
          .toList(growable: false),
      availableTaxonomy: {
        for (final entry in rawTax.entries) entry.key: _stringList(entry.value),
      },
    );
  }
}

class AutocompleteSuggestionModel {
  const AutocompleteSuggestionModel({
    required this.placeId,
    required this.mainText,
    this.secondaryText,
    required this.fullText,
  });

  final String placeId;
  final String mainText;
  final String? secondaryText;
  final String fullText;

  factory AutocompleteSuggestionModel.fromJson(Map<String, dynamic> json) {
    return AutocompleteSuggestionModel(
      placeId: (json['place_id'] as String?) ?? '',
      mainText: (json['main_text'] as String?) ?? '',
      secondaryText: json['secondary_text'] as String?,
      fullText: (json['full_text'] as String?) ?? '',
    );
  }
}

/// Normalized Google Place returned by backend (missing fields remain null).
class PlaceModel {
  const PlaceModel({
    required this.placeId,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.primaryType,
    this.providerTypes = const [],
    this.formattedAddress,
    this.businessStatus,
    this.rating,
    this.reviewCount,
    this.priceLevel,
    this.openNow,
    this.openingHoursText = const [],
    this.cuisineTags = const [],
    this.dietaryTags = const [],
  });

  final String placeId;
  final String name;
  final double latitude;
  final double longitude;
  final String? primaryType;
  final List<String> providerTypes;
  final String? formattedAddress;
  final String? businessStatus;
  final double? rating;
  final int? reviewCount;
  final int? priceLevel;
  final bool? openNow;
  final List<String> openingHoursText;
  final List<String> cuisineTags;
  final List<String> dietaryTags;

  MapPoint get point => MapPoint(latitude: latitude, longitude: longitude);

  factory PlaceModel.fromJson(Map<String, dynamic> json) {
    return PlaceModel(
      placeId: (json['place_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      latitude: ((json['latitude'] as num?) ?? 0).toDouble(),
      longitude: ((json['longitude'] as num?) ?? 0).toDouble(),
      primaryType: json['primary_type'] as String?,
      providerTypes: _stringList(json['provider_types']),
      formattedAddress: json['formatted_address'] as String?,
      businessStatus: json['business_status'] as String?,
      rating: (json['rating'] as num?)?.toDouble(),
      reviewCount: json['review_count'] as int?,
      priceLevel: json['price_level'] as int?,
      openNow: json['open_now'] as bool?,
      openingHoursText: _stringList(json['opening_hours_text']),
      cuisineTags: _stringList(json['cuisine_tags']),
      dietaryTags: _stringList(json['dietary_tags']),
    );
  }
}

class RouteStepModel {
  const RouteStepModel({
    required this.instruction,
    this.maneuver,
    required this.distanceMeters,
    required this.durationSeconds,
  });

  final String instruction;
  final String? maneuver;
  final int distanceMeters;
  final int durationSeconds;

  factory RouteStepModel.fromJson(Map<String, dynamic> json) {
    return RouteStepModel(
      instruction: (json['instruction'] as String?) ?? 'Continue along route',
      maneuver: json['maneuver'] as String?,
      distanceMeters: (json['distance_meters'] as int?) ?? 0,
      durationSeconds: (json['duration_seconds'] as int?) ?? 0,
    );
  }
}

class RouteAlternativeModel {
  const RouteAlternativeModel({
    required this.routeId,
    required this.encodedPolyline,
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
    this.staticDurationSeconds,
    this.steps = const [],
    this.isSelected = false,
    this.summaryLabel = 'Recommended route',
    this.trafficDataSource = 'static',
  });

  final String routeId;
  final String encodedPolyline;
  final List<MapPoint> points;
  final int distanceMeters;
  final int durationSeconds;
  final int? staticDurationSeconds;
  final List<RouteStepModel> steps;
  final bool isSelected;
  final String summaryLabel;
  final String trafficDataSource;

  factory RouteAlternativeModel.fromJson(Map<String, dynamic> json) {
    final rawPts = json['points'] as List<dynamic>? ?? const [];
    final rawSteps = json['steps'] as List<dynamic>? ?? const [];
    return RouteAlternativeModel(
      routeId: (json['route_id'] as String?) ?? 'route_0',
      encodedPolyline: (json['encoded_polyline'] as String?) ?? '',
      points: rawPts
          .whereType<Map<String, dynamic>>()
          .map(
            (p) => MapPoint(
              latitude: ((p['latitude'] as num?) ?? 0).toDouble(),
              longitude: ((p['longitude'] as num?) ?? 0).toDouble(),
            ),
          )
          .toList(growable: false),
      distanceMeters: (json['distance_meters'] as int?) ?? 0,
      durationSeconds: (json['duration_seconds'] as int?) ?? 0,
      staticDurationSeconds: json['static_duration_seconds'] as int?,
      steps: rawSteps
          .whereType<Map<String, dynamic>>()
          .map(RouteStepModel.fromJson)
          .toList(growable: false),
      isSelected: (json['is_selected'] as bool?) ?? false,
      summaryLabel: (json['summary_label'] as String?) ?? 'Recommended route',
      trafficDataSource: (json['traffic_data_source'] as String?) ?? 'static',
    );
  }
}

class RecommendationItemModel {
  const RecommendationItemModel({
    required this.place,
    required this.canonicalCategory,
    this.canonicalSubcategory,
    required this.unmapped,
    this.gpsDistanceMeters,
    this.alongRouteMeters,
    this.detourDistanceMeters,
    this.detourDurationSeconds,
    required this.finalScore,
    required this.baseScore,
    required this.explanation,
    this.matchedInterests = const [],
    this.eligibleForAnnouncement = false,
  });

  final PlaceModel place;
  final String canonicalCategory;
  final String? canonicalSubcategory;
  final bool unmapped;
  final double? gpsDistanceMeters;
  final double? alongRouteMeters;
  final int? detourDistanceMeters;
  final int? detourDurationSeconds;
  final double finalScore;
  final double baseScore;
  final String explanation;
  final List<String> matchedInterests;
  final bool eligibleForAnnouncement;

  factory RecommendationItemModel.fromJson(Map<String, dynamic> json) {
    final breakdown = json['breakdown'] as Map<String, dynamic>? ?? const {};
    return RecommendationItemModel(
      place: PlaceModel.fromJson(
        (json['place'] as Map<String, dynamic>?) ?? const {},
      ),
      canonicalCategory: (json['canonical_category'] as String?) ?? 'unmapped',
      canonicalSubcategory: json['canonical_subcategory'] as String?,
      unmapped: (json['unmapped'] as bool?) ?? false,
      gpsDistanceMeters: (json['gps_distance_meters'] as num?)?.toDouble(),
      alongRouteMeters: (json['along_route_meters'] as num?)?.toDouble(),
      detourDistanceMeters: json['detour_distance_meters'] as int?,
      detourDurationSeconds: json['detour_duration_seconds'] as int?,
      finalScore: ((breakdown['final_score'] as num?) ?? 0).toDouble(),
      baseScore: ((breakdown['base_score'] as num?) ?? 0).toDouble(),
      explanation: (json['explanation'] as String?) ?? '',
      matchedInterests: _stringList(json['matched_interests']),
      eligibleForAnnouncement:
          (json['eligible_for_announcement'] as bool?) ?? false,
    );
  }
}

class DiscoveryResponseModel {
  const DiscoveryResponseModel({
    required this.mode,
    required this.outcome,
    required this.recommendations,
    this.bestRecommendation,
    this.limitedMode = false,
    this.notice,
    this.detourMethod,
  });

  final String mode;
  final String outcome;
  final List<RecommendationItemModel> recommendations;
  final RecommendationItemModel? bestRecommendation;
  final bool limitedMode;
  final String? notice;
  final String? detourMethod;

  factory DiscoveryResponseModel.fromJson(Map<String, dynamic> json) {
    final decision = json['decision'] as Map<String, dynamic>? ?? const {};
    final rawRecs = decision['recommendations'] as List<dynamic>? ?? const [];
    final rawBest = decision['best_recommendation'];
    return DiscoveryResponseModel(
      mode: (decision['mode'] as String?) ?? 'explore',
      outcome: (decision['outcome'] as String?) ?? 'none',
      recommendations: rawRecs
          .whereType<Map<String, dynamic>>()
          .map(RecommendationItemModel.fromJson)
          .toList(growable: false),
      bestRecommendation: rawBest is Map<String, dynamic>
          ? RecommendationItemModel.fromJson(rawBest)
          : null,
      limitedMode: (json['limited_mode'] as bool?) ?? false,
      notice: json['notice'] as String?,
      detourMethod: json['detour_method'] as String?,
    );
  }
}

class JourneyTargetModel {
  const JourneyTargetModel({
    required this.type,
    this.stopId,
    this.placeId,
    required this.name,
    required this.latitude,
    required this.longitude,
  });

  final String type;
  final String? stopId;
  final String? placeId;
  final String name;
  final double latitude;
  final double longitude;

  MapPoint get point => MapPoint(latitude: latitude, longitude: longitude);

  factory JourneyTargetModel.fromJson(Map<String, dynamic> json) {
    return JourneyTargetModel(
      type: (json['type'] as String?) ?? 'destination',
      stopId: json['stop_id'] as String?,
      placeId: json['place_id'] as String?,
      name: (json['name'] as String?) ?? '',
      latitude: ((json['latitude'] as num?) ?? 0).toDouble(),
      longitude: ((json['longitude'] as num?) ?? 0).toDouble(),
    );
  }
}

class JourneyStopModel {
  const JourneyStopModel({
    required this.id,
    required this.placeId,
    required this.name,
    required this.category,
    required this.latitude,
    required this.longitude,
    required this.position,
    required this.status,
  });

  final String id;
  final String placeId;
  final String name;
  final String category;
  final double latitude;
  final double longitude;
  final int position;
  final String status;

  MapPoint get point => MapPoint(latitude: latitude, longitude: longitude);

  factory JourneyStopModel.fromJson(Map<String, dynamic> json) {
    return JourneyStopModel(
      id: (json['id'] as String?) ?? '',
      placeId: (json['place_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      category: (json['category'] as String?) ?? 'unmapped',
      latitude: ((json['latitude'] as num?) ?? 0).toDouble(),
      longitude: ((json['longitude'] as num?) ?? 0).toDouble(),
      position: (json['position'] as int?) ?? 0,
      status: (json['status'] as String?) ?? 'pending',
    );
  }
}

class JourneyModel {
  const JourneyModel({
    required this.id,
    required this.status,
    required this.originLat,
    required this.originLng,
    required this.originalDestination,
    required this.activeTarget,
    required this.stops,
    required this.completedStopIds,
    required this.skippedStopIds,
    this.lastValidPolyline,
    this.lastValidDistanceMeters,
    this.lastValidDurationSeconds,
    this.route,
  });

  final String id;
  final String status;
  final double originLat;
  final double originLng;
  final JourneyTargetModel originalDestination;
  final JourneyTargetModel activeTarget;
  final List<JourneyStopModel> stops;
  final List<String> completedStopIds;
  final List<String> skippedStopIds;
  final String? lastValidPolyline;
  final int? lastValidDistanceMeters;
  final int? lastValidDurationSeconds;
  final RouteAlternativeModel? route;

  factory JourneyModel.fromJson(Map<String, dynamic> json) {
    final rawStops = json['stops'] as List<dynamic>? ?? const [];
    final rawRoute = json['route'];
    return JourneyModel(
      id: (json['id'] as String?) ?? '',
      status: (json['status'] as String?) ?? 'active',
      originLat: ((json['origin_lat'] as num?) ?? 0).toDouble(),
      originLng: ((json['origin_lng'] as num?) ?? 0).toDouble(),
      originalDestination: JourneyTargetModel.fromJson(
        (json['original_destination'] as Map<String, dynamic>?) ?? const {},
      ),
      activeTarget: JourneyTargetModel.fromJson(
        (json['active_target'] as Map<String, dynamic>?) ?? const {},
      ),
      stops: rawStops
          .whereType<Map<String, dynamic>>()
          .map(JourneyStopModel.fromJson)
          .toList(growable: false),
      completedStopIds: _stringList(json['completed_stop_ids']),
      skippedStopIds: _stringList(json['skipped_stop_ids']),
      lastValidPolyline: json['last_valid_polyline'] as String?,
      lastValidDistanceMeters: json['last_valid_distance_meters'] as int?,
      lastValidDurationSeconds: json['last_valid_duration_seconds'] as int?,
      route: rawRoute is Map<String, dynamic>
          ? RouteAlternativeModel.fromJson(rawRoute)
          : null,
    );
  }
}

class SavedPlaceModel {
  const SavedPlaceModel({
    required this.id,
    required this.placeId,
    required this.label,
    required this.category,
    this.note,
  });

  final String id;
  final String placeId;
  final String label;
  final String category;
  final String? note;

  factory SavedPlaceModel.fromJson(Map<String, dynamic> json) {
    return SavedPlaceModel(
      id: (json['id'] as String?) ?? '',
      placeId: (json['place_id'] as String?) ?? '',
      label: (json['label'] as String?) ?? '',
      category: (json['category'] as String?) ?? 'unmapped',
      note: json['note'] as String?,
    );
  }
}

List<String> _stringList(dynamic raw) {
  if (raw is! List) return const [];
  return raw.whereType<String>().toList(growable: false);
}

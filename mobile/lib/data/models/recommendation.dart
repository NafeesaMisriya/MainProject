import 'package:flutter/foundation.dart';

import 'package:routewise/data/models/route_models.dart';

/// Provider-agnostic place model; unavailable open-data fields remain null.
@immutable
class CanonicalPlace {
  const CanonicalPlace({
    required this.placeId,
    required this.provider,
    required this.name,
    required this.category,
    required this.latitude,
    required this.longitude,
    required this.attribution,
    this.address,
    this.distanceMeters,
    this.rating,
    this.reviewCount,
    this.priceLevel,
    this.openingHoursText,
    this.openNow,
    this.phone,
    this.website,
    this.photoUrl,
    this.highlights = const [],
    this.cuisineSpecialities = const [],
    this.dietaryTags = const [],
    this.popularDishes = const [],
  });

  factory CanonicalPlace.fromJson(Map<String, dynamic> json) {
    final loc = json['location'] as Map<String, dynamic>? ?? const {};
    List<String> strList(Object? raw) => raw is List
        ? raw.whereType<String>().where((s) => s.trim().isNotEmpty).toList()
        : const <String>[];
    return CanonicalPlace(
      placeId: (json['place_id'] as String?) ?? '',
      provider: (json['provider'] as String?) ?? 'unknown',
      name: (json['name'] as String?) ?? 'Unnamed place',
      category: (json['category'] as String?) ?? 'other',
      latitude: (loc['latitude'] as num?)?.toDouble() ?? 0.0,
      longitude: (loc['longitude'] as num?)?.toDouble() ?? 0.0,
      address: json['address'] as String?,
      distanceMeters: (json['distance_meters'] as num?)?.toDouble(),
      rating: (json['rating'] as num?)?.toDouble(),
      reviewCount: (json['review_count'] as num?)?.toInt(),
      priceLevel: (json['price_level'] as num?)?.toInt(),
      openingHoursText: json['opening_hours_text'] as String?,
      openNow: json['open_now'] as bool?,
      phone: json['phone'] as String?,
      website: json['website'] as String?,
      photoUrl: json['photo_url'] as String?,
      highlights: strList(json['highlights']),
      cuisineSpecialities: strList(json['cuisine_specialities']),
      dietaryTags: strList(json['dietary_tags']),
      popularDishes: strList(json['popular_dishes']),
      attribution: (json['attribution'] as String?) ?? '',
    );
  }

  final String placeId;
  final String provider;
  final String name;
  final String category;
  final double latitude;
  final double longitude;
  final String? address;
  final double? distanceMeters;
  final double? rating;
  final int? reviewCount;
  final int? priceLevel;
  final String? openingHoursText;
  final bool? openNow;
  final String? phone;
  final String? website;
  final String? photoUrl;
  final List<String> highlights;
  final List<String> cuisineSpecialities;
  final List<String> dietaryTags;
  final List<String> popularDishes;
  final String attribution;

  String? get budgetLabel {
    final level = priceLevel;
    if (level == null) return null;
    if (level <= 1) return 'Budget-friendly';
    if (level == 2) return 'Moderate budget';
    return 'Premium';
  }

  String get formattedDistance {
    final d = distanceMeters;
    if (d == null) return 'Distance unavailable';
    if (d < 1000) return '~${d.round()} m (straight-line)';
    return '~${(d / 1000.0).toStringAsFixed(1)} km (straight-line)';
  }

  String get ratingLabel {
    final r = rating;
    if (r == null) return 'Rating unavailable';
    final count = reviewCount;
    return count != null
        ? '${r.toStringAsFixed(1)} ($count)'
        : r.toStringAsFixed(1);
  }

  String get hoursLabel {
    if (openNow == true) {
      return openingHoursText != null ? 'Open · $openingHoursText' : 'Open now';
    }
    if (openNow == false) {
      return openingHoursText != null ? 'Closed · $openingHoursText' : 'Closed';
    }
    return openingHoursText ?? 'Hours unavailable';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'place_id': placeId,
    'provider': provider,
    'name': name,
    'category': category,
    'location': <String, double>{'latitude': latitude, 'longitude': longitude},
    'address': address,
    'distance_meters': distanceMeters,
    'rating': rating,
    'review_count': reviewCount,
    'price_level': priceLevel,
    'opening_hours_text': openingHoursText,
    'open_now': openNow,
    'phone': phone,
    'website': website,
    'photo_url': photoUrl,
    'highlights': highlights,
    'cuisine_specialities': cuisineSpecialities,
    'dietary_tags': dietaryTags,
    'popular_dishes': popularDishes,
    'attribution': attribution,
  };
}

@immutable
class ScoreComponent {
  const ScoreComponent({
    required this.factor,
    required this.weight,
    required this.value,
  });

  factory ScoreComponent.fromJson(Map<String, dynamic> json) {
    return ScoreComponent(
      factor: (json['factor'] as String?) ?? '',
      weight: (json['weight'] as num?)?.toDouble() ?? 0.0,
      value: (json['value'] as num?)?.toDouble() ?? 0.0,
    );
  }

  final String factor;
  final double weight;
  final double value;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'factor': factor,
    'weight': weight,
    'value': value,
  };
}

@immutable
class RecommendationItem {
  const RecommendationItem({
    required this.place,
    required this.score,
    required this.reasons,
    this.scoreBreakdown = const [],
    this.distanceFromCurrentGpsM,
    this.distanceAlongRouteM,
    this.detourMinutes,
    this.detourDistanceMeters,
  });

  factory RecommendationItem.fromJson(Map<String, dynamic> json) {
    final rawReasons = json['reasons'];
    final reasons = rawReasons is List
        ? rawReasons.whereType<String>().toList()
        : <String>[];
    final rawBreakdown = json['score_breakdown'];
    final breakdown = rawBreakdown is List
        ? rawBreakdown
              .whereType<Map<String, dynamic>>()
              .map(ScoreComponent.fromJson)
              .toList()
        : <ScoreComponent>[];
    final place = CanonicalPlace.fromJson(
      json['place'] as Map<String, dynamic>? ?? const {},
    );
    final detourM =
        (json['detour_distance_m'] as num?)?.toDouble() ??
        (json['detour_distance_meters'] as num?)?.toDouble();

    return RecommendationItem(
      place: place,
      score: (json['score'] as num?)?.toDouble() ?? 0.0,
      reasons: reasons,
      scoreBreakdown: breakdown,
      distanceFromCurrentGpsM:
          (json['distance_from_current_gps_m'] as num?)?.toDouble() ??
          place.distanceMeters,
      distanceAlongRouteM: (json['distance_along_route_m'] as num?)?.toDouble(),
      detourMinutes: (json['detour_minutes'] as num?)?.toDouble(),
      detourDistanceMeters: detourM,
    );
  }

  final CanonicalPlace place;
  final double score;
  final List<String> reasons;
  final List<ScoreComponent> scoreBreakdown;
  final double? distanceFromCurrentGpsM;
  final double? distanceAlongRouteM;
  final double? detourMinutes;
  final double? detourDistanceMeters;

  double? get effectiveGpsDistanceMeters =>
      distanceFromCurrentGpsM ?? place.distanceMeters;

  String? get detourPreviewLabel {
    final min = detourMinutes;
    final meters = detourDistanceMeters;
    if (min == null || meters == null) return null;
    final km = (meters / 1000.0).toStringAsFixed(1);
    return '+${min.round()} min · +$km km detour';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'place': place.toJson(),
    'score': score,
    'reasons': reasons,
    'score_breakdown': scoreBreakdown.map((e) => e.toJson()).toList(),
    'distance_from_current_gps_m': distanceFromCurrentGpsM,
    'distance_along_route_m': distanceAlongRouteM,
    'detour_minutes': detourMinutes,
    'detour_distance_meters': detourDistanceMeters,
    'detour_distance_m': detourDistanceMeters,
  };
}

@immutable
class RecommendationFeed {
  const RecommendationFeed({
    required this.mode,
    required this.generatedAt,
    required this.recommendations,
    required this.limitedMode,
    this.limitedReason,
    this.route,
    required this.providerUsed,
    required this.attribution,
  });

  factory RecommendationFeed.fromJson(Map<String, dynamic> json) {
    final rawRecs = json['recommendations'];
    final recs = rawRecs is List
        ? rawRecs
              .whereType<Map<String, dynamic>>()
              .map(RecommendationItem.fromJson)
              .toList()
        : <RecommendationItem>[];
    final rawRoute = json['route'];
    return RecommendationFeed(
      mode: (json['mode'] as String?) ?? 'explore',
      generatedAt:
          DateTime.tryParse((json['generated_at'] as String?) ?? '') ??
          DateTime.now().toUtc(),
      recommendations: recs,
      route: rawRoute is Map<String, dynamic>
          ? RoutePlan.fromJson(rawRoute)
          : null,
      limitedMode: (json['limited_mode'] as bool?) ?? false,
      limitedReason: json['limited_reason'] as String?,
      providerUsed: (json['provider_used'] as String?) ?? 'unknown',
      attribution: (json['attribution'] as String?) ?? '',
    );
  }

  final String mode;
  final DateTime generatedAt;
  final List<RecommendationItem> recommendations;
  final RoutePlan? route;
  final bool limitedMode;
  final String? limitedReason;
  final String providerUsed;
  final String attribution;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'mode': mode,
    'generated_at': generatedAt.toIso8601String(),
    'recommendations': recommendations.map((e) => e.toJson()).toList(),
    'limited_mode': limitedMode,
    'limited_reason': limitedReason,
    'provider_used': providerUsed,
    'attribution': attribution,
  };
}

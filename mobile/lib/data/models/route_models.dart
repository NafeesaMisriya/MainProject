import 'package:flutter/foundation.dart';

/// Provider-agnostic coordinate pair.
@immutable
class RoutePoint {
  const RoutePoint({required this.latitude, required this.longitude});

  factory RoutePoint.fromJson(Map<String, dynamic> json) {
    return RoutePoint(
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0.0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0.0,
    );
  }

  final double latitude;
  final double longitude;

  bool get isValidCoordinate =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90.0 &&
      latitude <= 90.0 &&
      longitude >= -180.0 &&
      longitude <= 180.0;

  Map<String, double> toJson() => <String, double>{
    'latitude': latitude,
    'longitude': longitude,
  };
}

/// Provider-agnostic geocoded destination candidate.
@immutable
class GeocodeCandidate {
  const GeocodeCandidate({
    required this.placeId,
    required this.provider,
    required this.name,
    required this.location,
    required this.attribution,
    this.formattedAddress,
    this.country,
    this.region,
  });

  factory GeocodeCandidate.fromJson(Map<String, dynamic> json) {
    return GeocodeCandidate(
      placeId: (json['place_id'] as String?) ?? '',
      provider: (json['provider'] as String?) ?? 'unknown',
      name: (json['name'] as String?) ?? '',
      formattedAddress: json['formatted_address'] as String?,
      location: RoutePoint.fromJson(
        json['location'] as Map<String, dynamic>? ?? const {},
      ),
      country: json['country'] as String?,
      region: json['region'] as String?,
      attribution: (json['attribution'] as String?) ?? '',
    );
  }

  final String placeId;
  final String provider;
  final String name;
  final String? formattedAddress;
  final RoutePoint location;
  final String? country;
  final String? region;
  final String attribution;
}

/// User-configurable zero-cost routing preferences and road avoidances.
@immutable
class RouteOptionsModel {
  const RouteOptionsModel({
    this.preference = 'fastest',
    this.avoidTolls = false,
    this.avoidHighways = false,
    this.avoidFerries = false,
    this.includeAlternatives = true,
  });

  final String preference; // 'fastest' | 'shortest' | 'easiest'
  final bool avoidTolls;
  final bool avoidHighways;
  final bool avoidFerries;
  final bool includeAlternatives;

  RouteOptionsModel copyWith({
    String? preference,
    bool? avoidTolls,
    bool? avoidHighways,
    bool? avoidFerries,
    bool? includeAlternatives,
  }) {
    return RouteOptionsModel(
      preference: preference ?? this.preference,
      avoidTolls: avoidTolls ?? this.avoidTolls,
      avoidHighways: avoidHighways ?? this.avoidHighways,
      avoidFerries: avoidFerries ?? this.avoidFerries,
      includeAlternatives: includeAlternatives ?? this.includeAlternatives,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'preference': preference,
    'avoid_tolls': avoidTolls,
    'avoid_highways': avoidHighways,
    'avoid_ferries': avoidFerries,
    'include_alternatives': includeAlternatives,
  };
}

/// Advisory turn/maneuver step from routing provider with geometry indices.
@immutable
class RouteStep {
  const RouteStep({
    required this.instruction,
    required this.distanceMeters,
    required this.durationSeconds,
    this.maneuverType,
    this.roadName,
    this.startPointIndex,
    this.endPointIndex,
  });

  factory RouteStep.fromJson(Map<String, dynamic> json) {
    return RouteStep(
      instruction: (json['instruction'] as String?) ?? 'Continue',
      distanceMeters: (json['distance_meters'] as num?)?.toDouble() ?? 0.0,
      durationSeconds: (json['duration_seconds'] as num?)?.toDouble() ?? 0.0,
      maneuverType: json['maneuver_type'] as String?,
      roadName: json['road_name'] as String?,
      startPointIndex: (json['start_point_index'] as num?)?.toInt(),
      endPointIndex: (json['end_point_index'] as num?)?.toInt(),
    );
  }

  final String instruction;
  final double distanceMeters;
  final double durationSeconds;
  final String? maneuverType;
  final String? roadName;
  final int? startPointIndex;
  final int? endPointIndex;
}

/// Normalized route geometry, turn-by-turn steps, and honest metadata.
@immutable
class RoutePlan {
  const RoutePlan({
    this.routeId = 'route-0',
    this.label = 'Fastest',
    required this.provider,
    required this.geometryPoints,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.steps,
    required this.attribution,
    this.hasTolls,
    this.hasHighways,
    this.maneuverCount = 0,
    this.complexityScore,
    this.trafficDataSource = 'static_estimate',
    this.isAdvisory = true,
  });

  factory RoutePlan.fromJson(Map<String, dynamic> json) {
    final rawPoints = json['geometry_points'];
    final points = rawPoints is List
        ? rawPoints
              .whereType<Map<String, dynamic>>()
              .map(RoutePoint.fromJson)
              .toList()
        : <RoutePoint>[];
    final rawSteps = json['steps'];
    final steps = rawSteps is List
        ? rawSteps
              .whereType<Map<String, dynamic>>()
              .map(RouteStep.fromJson)
              .toList()
        : <RouteStep>[];

    return RoutePlan(
      routeId: (json['route_id'] as String?) ?? 'route-0',
      label: (json['label'] as String?) ?? 'Fastest',
      provider: (json['provider'] as String?) ?? 'unknown',
      geometryPoints: points,
      distanceMeters: (json['distance_meters'] as num?)?.toDouble() ?? 0.0,
      durationSeconds: (json['duration_seconds'] as num?)?.toDouble() ?? 0.0,
      steps: steps,
      hasTolls: json['has_tolls'] as bool?,
      hasHighways: json['has_highways'] as bool?,
      maneuverCount: (json['maneuver_count'] as num?)?.toInt() ?? steps.length,
      complexityScore: (json['complexity_score'] as num?)?.toDouble(),
      trafficDataSource:
          (json['traffic_data_source'] as String?) ?? 'static_estimate',
      attribution: (json['attribution'] as String?) ?? '',
      isAdvisory: (json['is_advisory'] as bool?) ?? true,
    );
  }

  final String routeId;
  final String label;
  final String provider;
  final List<RoutePoint> geometryPoints;
  final double distanceMeters;
  final double durationSeconds;
  final List<RouteStep> steps;
  final bool? hasTolls;
  final bool? hasHighways;
  final int maneuverCount;
  final double? complexityScore;
  final String trafficDataSource;
  final String attribution;
  final bool isAdvisory;

  List<RoutePoint> get validGeometryPoints => geometryPoints
      .where((pt) => pt.isValidCoordinate)
      .toList(growable: false);

  bool get hasUsableGeometry => validGeometryPoints.length >= 2;

  String get formattedDistance => formatDistanceMeters(distanceMeters);

  String get formattedDuration => formatDurationSeconds(durationSeconds);

  String get trafficSourceLabel {
    switch (trafficDataSource) {
      case 'live':
        return 'Live traffic';
      case 'approximated':
        return 'Approx. traffic';
      case 'static_estimate':
        return 'Static estimate';
      default:
        return 'Traffic unavailable';
    }
  }

  String get tollLabel {
    if (hasTolls == true) return 'Tolls';
    if (hasTolls == false) return 'No tolls';
    return 'Tolls unknown';
  }
}

/// Response model for `/api/v1/routes/alternatives`.
@immutable
class RouteAlternativesResult {
  const RouteAlternativesResult({
    this.selectedRoute,
    this.alternatives = const [],
    this.limitedMode = false,
    this.limitedReason,
    this.providerUsed = '',
    this.attribution = '',
  });

  factory RouteAlternativesResult.fromJson(Map<String, dynamic> json) {
    final rawAlts = json['alternatives'];
    final alts = rawAlts is List
        ? rawAlts
              .whereType<Map<String, dynamic>>()
              .map(RoutePlan.fromJson)
              .toList()
        : <RoutePlan>[];
    final rawSelected = json['selected_route'];
    return RouteAlternativesResult(
      selectedRoute: rawSelected is Map<String, dynamic>
          ? RoutePlan.fromJson(rawSelected)
          : (alts.isNotEmpty ? alts.first : null),
      alternatives: alts,
      limitedMode: (json['limited_mode'] as bool?) ?? false,
      limitedReason: json['limited_reason'] as String?,
      providerUsed: (json['provider_used'] as String?) ?? '',
      attribution: (json['attribution'] as String?) ?? '',
    );
  }

  final RoutePlan? selectedRoute;
  final List<RoutePlan> alternatives;
  final bool limitedMode;
  final String? limitedReason;
  final String providerUsed;
  final String attribution;
}

String formatDistanceMeters(double meters) {
  if (!meters.isFinite || meters < 0) return '—';
  if (meters < 1000) return '${meters.round()} m';
  return '${(meters / 1000.0).toStringAsFixed(1)} km';
}

String formatDurationSeconds(double seconds) {
  if (!seconds.isFinite || seconds < 0) return '—';
  final totalMin = (seconds / 60.0).round();
  if (totalMin < 1) return '<1 min';
  if (totalMin < 60) return '~$totalMin min';
  final hours = totalMin ~/ 60;
  final mins = totalMin % 60;
  return mins == 0 ? '~${hours}h' : '~${hours}h ${mins}m';
}

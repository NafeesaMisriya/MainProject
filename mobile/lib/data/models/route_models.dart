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

/// Advisory turn/maneuver step from routing provider.
@immutable
class RouteStep {
  const RouteStep({
    required this.instruction,
    required this.distanceMeters,
    required this.durationSeconds,
    this.maneuverType,
  });

  factory RouteStep.fromJson(Map<String, dynamic> json) {
    return RouteStep(
      instruction: (json['instruction'] as String?) ?? 'Continue',
      distanceMeters: (json['distance_meters'] as num?)?.toDouble() ?? 0.0,
      durationSeconds: (json['duration_seconds'] as num?)?.toDouble() ?? 0.0,
      maneuverType: json['maneuver_type'] as String?,
    );
  }

  final String instruction;
  final double distanceMeters;
  final double durationSeconds;
  final String? maneuverType;
}

/// Normalized route geometry and summary returned by `/api/v1/recommendations/route`.
@immutable
class RoutePlan {
  const RoutePlan({
    required this.provider,
    required this.geometryPoints,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.steps,
    required this.attribution,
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
      provider: (json['provider'] as String?) ?? 'unknown',
      geometryPoints: points,
      distanceMeters: (json['distance_meters'] as num?)?.toDouble() ?? 0.0,
      durationSeconds: (json['duration_seconds'] as num?)?.toDouble() ?? 0.0,
      steps: steps,
      attribution: (json['attribution'] as String?) ?? '',
      isAdvisory: (json['is_advisory'] as bool?) ?? true,
    );
  }

  final String provider;
  final List<RoutePoint> geometryPoints;
  final double distanceMeters;
  final double durationSeconds;
  final List<RouteStep> steps;
  final String attribution;
  final bool isAdvisory;

  List<RoutePoint> get validGeometryPoints => geometryPoints
      .where((pt) => pt.isValidCoordinate)
      .toList(growable: false);

  bool get hasUsableGeometry => validGeometryPoints.length >= 2;

  String get formattedDistance => formatDistanceMeters(distanceMeters);

  String get formattedDuration => formatDurationSeconds(durationSeconds);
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

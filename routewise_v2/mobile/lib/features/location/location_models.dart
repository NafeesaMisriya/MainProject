import 'dart:math' as math;

import '../map/models/map_models.dart';

/// Current runtime availability of device GPS / location services.
enum LocationAvailability {
  unknown,
  loading,
  ready,
  permissionDenied,
  permissionPermanentlyDenied,
  serviceDisabled,
  stale,
  error,
}

/// Movement classification used by recommendation look-ahead & heading logic.
enum MovementStatus { stationary, moving, uncertain }

/// Validated GPS reading with accuracy, speed, heading, and timestamp.
class LocationFix {
  const LocationFix({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.timestamp,
    this.speedMps,
    this.headingDegrees,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime timestamp;
  final double? speedMps;
  final double? headingDegrees;

  MapPoint get point => MapPoint(latitude: latitude, longitude: longitude);

  bool get hasValidCoordinates =>
      latitude >= -90.0 &&
      latitude <= 90.0 &&
      longitude >= -180.0 &&
      longitude <= 180.0 &&
      !(latitude == 0.0 && longitude == 0.0);

  bool isFreshAt(
    DateTime now, {
    Duration maxAge = const Duration(seconds: 20),
  }) {
    return now.difference(timestamp).abs() <= maxAge;
  }

  bool isAcceptable({
    DateTime? now,
    double maxAccuracyMeters = 50.0,
    Duration maxAge = const Duration(seconds: 20),
  }) {
    if (!hasValidCoordinates) return false;
    if (accuracyMeters > maxAccuracyMeters) return false;
    return isFreshAt(now ?? DateTime.now().toUtc(), maxAge: maxAge);
  }
}

/// Immutable Riverpod state for device location tracking.
class LocationState {
  const LocationState({
    this.availability = LocationAvailability.unknown,
    this.currentFix,
    this.movementStatus = MovementStatus.uncertain,
    this.lastSignificantFix,
    this.errorMessage,
  });

  final LocationAvailability availability;
  final LocationFix? currentFix;
  final MovementStatus movementStatus;
  final LocationFix? lastSignificantFix;
  final String? errorMessage;

  bool get hasUsableFix =>
      currentFix != null && currentFix!.hasValidCoordinates;

  bool get isPermissionGranted =>
      availability == LocationAvailability.ready ||
      availability == LocationAvailability.stale ||
      hasUsableFix;

  LocationState copyWith({
    LocationAvailability? availability,
    LocationFix? currentFix,
    MovementStatus? movementStatus,
    LocationFix? lastSignificantFix,
    String? errorMessage,
    bool clearError = false,
  }) {
    return LocationState(
      availability: availability ?? this.availability,
      currentFix: currentFix ?? this.currentFix,
      movementStatus: movementStatus ?? this.movementStatus,
      lastSignificantFix: lastSignificantFix ?? this.lastSignificantFix,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Domain-guarded Haversine distance in meters (`R_E = 6,371,008.8 m`).
double haversineDistanceMeters(
  double lat1,
  double lng1,
  double lat2,
  double lng2,
) {
  const earthRadius = 6371008.8;
  final phi1 = lat1 * math.pi / 180.0;
  final phi2 = lat2 * math.pi / 180.0;
  final dPhi = (lat2 - lat1) * math.pi / 180.0;
  final dLambda = (lng2 - lng1) * math.pi / 180.0;
  final a =
      math.sin(dPhi / 2) * math.sin(dPhi / 2) +
      math.cos(phi1) *
          math.cos(phi2) *
          math.sin(dLambda / 2) *
          math.sin(dLambda / 2);
  final clamped = a.clamp(0.0, 1.0);
  return 2.0 * earthRadius * math.asin(math.sqrt(clamped));
}

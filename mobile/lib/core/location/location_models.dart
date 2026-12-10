import 'package:flutter/foundation.dart';

/// Foreground location permission states.
enum LocationPermissionState { granted, denied, deniedForever }

/// Explicit location lifecycle states (every non-ready state has a recovery path).
enum LocationStatus {
  checking,
  permissionDenied,
  permissionDeniedForever,
  serviceDisabled,
  unavailable,
  ready,
}

/// Real device GPS fix; never fabricated when location is unavailable.
@immutable
class UserLocation {
  const UserLocation({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.timestamp,
    this.isApproximate = false,
    this.speedMps,
    this.speedAccuracyMps,
    this.headingDegrees,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime timestamp;
  final bool isApproximate;

  /// Raw GPS speed in m/s from device sensor (null or negative if unavailable).
  final double? speedMps;

  /// Estimated speed accuracy in m/s (null if not reported by platform).
  final double? speedAccuracyMps;

  /// Heading in degrees [0, 360) if available.
  final double? headingDegrees;

  bool get isValidCoordinate =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90.0 &&
      latitude <= 90.0 &&
      longitude >= -180.0 &&
      longitude <= 180.0;

  /// Reliable speed in km/h, or null when GPS accuracy/speed reading is unreliable.
  double? get reliableSpeedKmh {
    final s = speedMps;
    if (s == null || !s.isFinite || s < 0) return null;
    if (isApproximate || accuracyMeters > 50.0) return null;
    final sAcc = speedAccuracyMps;
    if (sAcc != null && sAcc.isFinite && sAcc > 5.0) return null;
    // Suppress tiny stationary GPS drift (< 0.5 m/s ~ 1.8 km/h) -> 0 km/h.
    if (s < 0.5) return 0.0;
    return s * 3.6;
  }

  bool isStaleAt(
    DateTime now, {
    Duration threshold = const Duration(minutes: 5),
  }) {
    return now.difference(timestamp) > threshold;
  }
}

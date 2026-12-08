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
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime timestamp;
  final bool isApproximate;

  bool isStaleAt(
    DateTime now, {
    Duration threshold = const Duration(minutes: 5),
  }) {
    return now.difference(timestamp) > threshold;
  }
}


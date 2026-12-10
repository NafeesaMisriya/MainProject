import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import 'package:routewise/core/location/location_models.dart';

/// Abstract foreground location service interface for clean mocking in tests.
abstract class LocationService {
  Future<bool> isLocationServiceEnabled();
  Future<LocationPermissionState> checkPermission();
  Future<LocationPermissionState> requestPermission();
  Future<UserLocation> getCurrentPosition();
  Stream<UserLocation> positionStream({int distanceFilterMeters = 50});
  Future<bool> openAppSettings();
  Future<bool> openLocationSettings();
}

/// Concrete foreground-only [LocationService] powered by `geolocator`.
class GeolocatorLocationService implements LocationService {
  const GeolocatorLocationService();

  static const double _approximateAccuracyThresholdMeters = 100.0;

  LocationPermissionState _mapPermission(LocationPermission permission) {
    switch (permission) {
      case LocationPermission.always:
      case LocationPermission.whileInUse:
        return LocationPermissionState.granted;
      case LocationPermission.deniedForever:
        return LocationPermissionState.deniedForever;
      case LocationPermission.denied:
      case LocationPermission.unableToDetermine:
        return LocationPermissionState.denied;
    }
  }

  UserLocation _mapPosition(
    Position position, {
    required bool reducedAccuracy,
  }) {
    final approx =
        reducedAccuracy ||
        position.accuracy > _approximateAccuracyThresholdMeters;
    return UserLocation(
      latitude: position.latitude,
      longitude: position.longitude,
      accuracyMeters: position.accuracy,
      timestamp: position.timestamp,
      isApproximate: approx,
      speedMps: position.speed >= 0 ? position.speed : null,
      speedAccuracyMps: position.speedAccuracy >= 0
          ? position.speedAccuracy
          : null,
      headingDegrees: position.heading >= 0 ? position.heading : null,
    );
  }

  Future<bool> _isReducedAccuracy() async {
    try {
      final status = await Geolocator.getLocationAccuracy();
      return status == LocationAccuracyStatus.reduced;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isLocationServiceEnabled() {
    return Geolocator.isLocationServiceEnabled();
  }

  @override
  Future<LocationPermissionState> checkPermission() async {
    final perm = await Geolocator.checkPermission();
    return _mapPermission(perm);
  }

  @override
  Future<LocationPermissionState> requestPermission() async {
    final perm = await Geolocator.requestPermission();
    return _mapPermission(perm);
  }

  @override
  Future<UserLocation> getCurrentPosition() async {
    final reduced = await _isReducedAccuracy();
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 12),
      ),
    );
    return _mapPosition(position, reducedAccuracy: reduced);
  }

  @override
  Stream<UserLocation> positionStream({int distanceFilterMeters = 50}) {
    final settings = LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: distanceFilterMeters,
    );
    return Geolocator.getPositionStream(locationSettings: settings).map(
      (pos) => _mapPosition(
        pos,
        reducedAccuracy: pos.accuracy > _approximateAccuracyThresholdMeters,
      ),
    );
  }

  @override
  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  @override
  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();
}

final locationServiceProvider = Provider<LocationService>((ref) {
  return const GeolocatorLocationService();
});

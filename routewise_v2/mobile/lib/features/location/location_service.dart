import 'dart:async';

import 'package:geolocator/geolocator.dart';

import '../../../core/permissions/permission_service.dart';
import 'location_models.dart';

/// Platform-agnostic location service interface (mockable in tests).
abstract interface class LocationService {
  Future<bool> isLocationServiceEnabled();
  Future<AppPermissionStatus> checkLocationPermission();
  Future<AppPermissionStatus> requestLocationPermission();
  Future<LocationFix?> getCurrentLocation();
  Stream<LocationFix> getLocationStream();
  Future<bool> openLocationSettings();
  Future<bool> openAppSettings();
}

/// Production `LocationService` backed by `geolocator`.
class GeolocatorLocationService implements LocationService {
  const GeolocatorLocationService();

  @override
  Future<bool> isLocationServiceEnabled() {
    return Geolocator.isLocationServiceEnabled();
  }

  @override
  Future<AppPermissionStatus> checkLocationPermission() async {
    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) {
      return AppPermissionStatus.serviceDisabled;
    }
    final permission = await Geolocator.checkPermission();
    return _mapPermission(permission);
  }

  @override
  Future<AppPermissionStatus> requestLocationPermission() async {
    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) {
      return AppPermissionStatus.serviceDisabled;
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    return _mapPermission(permission);
  }

  @override
  Future<LocationFix?> getCurrentLocation() async {
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 12),
      ),
    );
    return _fromPosition(position);
  }

  @override
  Stream<LocationFix> getLocationStream() {
    return Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
      ),
    ).map(_fromPosition);
  }

  @override
  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();

  @override
  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  static AppPermissionStatus _mapPermission(LocationPermission permission) {
    switch (permission) {
      case LocationPermission.always:
      case LocationPermission.whileInUse:
        return AppPermissionStatus.granted;
      case LocationPermission.denied:
        return AppPermissionStatus.denied;
      case LocationPermission.deniedForever:
        return AppPermissionStatus.permanentlyDenied;
      case LocationPermission.unableToDetermine:
        return AppPermissionStatus.unknown;
    }
  }

  static LocationFix _fromPosition(Position pos) {
    return LocationFix(
      latitude: pos.latitude,
      longitude: pos.longitude,
      accuracyMeters: pos.accuracy,
      speedMps: pos.speed >= 0 ? pos.speed : null,
      headingDegrees: pos.heading >= 0 ? pos.heading : null,
      timestamp: pos.timestamp.toUtc(),
    );
  }
}

/// Bridges `LocationService` into the shared core `PermissionService` contract.
class RouteWisePermissionService implements PermissionService {
  const RouteWisePermissionService(this._locationService);

  final LocationService _locationService;

  @override
  Future<AppPermissionStatus> check(AppPermission permission) async {
    if (permission == AppPermission.locationForeground) {
      return _locationService.checkLocationPermission();
    }
    return AppPermissionStatus.denied;
  }

  @override
  Future<AppPermissionStatus> request(AppPermission permission) async {
    if (permission == AppPermission.locationForeground) {
      return _locationService.requestLocationPermission();
    }
    return AppPermissionStatus.denied;
  }

  @override
  Future<bool> openAppSettings() => _locationService.openAppSettings();
}

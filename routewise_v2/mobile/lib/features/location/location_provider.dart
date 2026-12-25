import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/permissions/permission_service.dart';
import 'location_models.dart';
import 'location_service.dart';

/// Authoritative location service provider (overrideable in tests).
final locationServiceProvider = Provider<LocationService>(
  (ref) => const GeolocatorLocationService(),
);

/// Riverpod controller managing foreground GPS permissions, live tracking,
/// accuracy/teleport/stale validation, and meaningful-movement filtering.
class LocationController extends Notifier<LocationState> {
  static const double maxTeleportSpeedMps = 55.0;
  static const double movingSpeedThresholdMps = 2.5;
  static const double significantMoveMeters = 150.0;

  StreamSubscription<LocationFix>? _subscription;

  @override
  LocationState build() {
    ref.onDispose(() {
      _subscription?.cancel();
      _subscription = null;
    });
    return const LocationState();
  }

  /// Requests foreground permission if needed, fetches initial GPS fix, and
  /// starts live tracking without ever crashing on denial or disabled GPS.
  Future<void> initializeAndTrack({bool requestPermission = true}) async {
    final service = ref.read(locationServiceProvider);
    state = state.copyWith(
      availability: LocationAvailability.loading,
      clearError: true,
    );

    try {
      final enabled = await service.isLocationServiceEnabled();
      if (!enabled) {
        state = state.copyWith(
          availability: LocationAvailability.serviceDisabled,
          errorMessage:
              'Location services (GPS) are turned off on this device.',
        );
        return;
      }

      final status = requestPermission
          ? await service.requestLocationPermission()
          : await service.checkLocationPermission();

      if (status == AppPermissionStatus.serviceDisabled) {
        state = state.copyWith(
          availability: LocationAvailability.serviceDisabled,
          errorMessage: 'Please turn on GPS to discover nearby places.',
        );
        return;
      }
      if (status == AppPermissionStatus.permanentlyDenied) {
        state = state.copyWith(
          availability: LocationAvailability.permissionPermanentlyDenied,
          errorMessage: 'Location permission is blocked. Open system settings to allow it.',
        );
        return;
      }
      if (!status.isGranted) {
        state = state.copyWith(
          availability: LocationAvailability.permissionDenied,
          errorMessage: 'Location permission is needed for automatic Explore recommendations.',
        );
        return;
      }

      final initialFix = await service.getCurrentLocation();
      if (initialFix != null) {
        _ingestFix(initialFix);
      } else {
        state = state.copyWith(
          availability: LocationAvailability.stale,
          errorMessage: 'Waiting for a valid GPS fix…',
        );
      }

      await _subscription?.cancel();
      _subscription = service.getLocationStream().listen(
        _ingestFix,
        onError: (_) {
          state = state.copyWith(
            availability: state.hasUsableFix
                ? LocationAvailability.stale
                : LocationAvailability.error,
            errorMessage: 'GPS signal temporarily interrupted.',
          );
        },
      );
    } catch (_) {
      state = state.copyWith(
        availability: LocationAvailability.error,
        errorMessage: 'Unable to read location right now.',
      );
    }
  }

  /// Validates an incoming GPS fix (coordinates, teleport guard, movement state).
  void _ingestFix(LocationFix fix) {
    if (!fix.hasValidCoordinates) {
      return;
    }

    final prev = state.currentFix;
    if (prev != null) {
      final dtSec =
          fix.timestamp.difference(prev.timestamp).inMilliseconds.abs() /
          1000.0;
      final distM = haversineDistanceMeters(
        prev.latitude,
        prev.longitude,
        fix.latitude,
        fix.longitude,
      );
      // Reject implausible GPS teleport spikes (> 55 m/s)
      if (dtSec >= 0.5 && (distM / dtSec) > maxTeleportSpeedMps) {
        return;
      }
    }

    final speed = fix.speedMps ?? 0.0;
    final movement = speed >= movingSpeedThresholdMps
        ? MovementStatus.moving
        : (fix.accuracyMeters <= 50.0
              ? MovementStatus.stationary
              : MovementStatus.uncertain);

    final lastSig = state.lastSignificantFix;
    final isSignificant =
        lastSig == null ||
        haversineDistanceMeters(
              lastSig.latitude,
              lastSig.longitude,
              fix.latitude,
              fix.longitude,
            ) >=
            significantMoveMeters;

    final availability = fix.accuracyMeters <= 100.0
        ? LocationAvailability.ready
        : LocationAvailability.stale;

    state = state.copyWith(
      availability: availability,
      currentFix: fix,
      movementStatus: movement,
      lastSignificantFix: isSignificant ? fix : lastSig,
      clearError: true,
    );
  }

  /// Exposed for tests or manual single-fix refresh.
  void ingestExternalFix(LocationFix fix) => _ingestFix(fix);

  Future<void> openLocationSettings() async {
    try {
      await ref.read(locationServiceProvider).openLocationSettings();
    } catch (_) {}
  }

  Future<void> openAppSettings() async {
    try {
      await ref.read(locationServiceProvider).openAppSettings();
    } catch (_) {}
  }
}

/// Authoritative Riverpod provider for live GPS location state.
final locationProvider = NotifierProvider<LocationController, LocationState>(
  LocationController.new,
);

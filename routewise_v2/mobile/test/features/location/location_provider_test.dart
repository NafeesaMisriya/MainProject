import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:routewise_v2/core/permissions/permission_service.dart';
import 'package:routewise_v2/features/location/location_models.dart';
import 'package:routewise_v2/features/location/location_provider.dart';
import 'package:routewise_v2/features/location/location_service.dart';

class _FakeLocationService implements LocationService {
  _FakeLocationService({
    this.serviceEnabled = true,
    this.permission = AppPermissionStatus.granted,
    this.initialFix,
  });

  final bool serviceEnabled;
  final AppPermissionStatus permission;
  final LocationFix? initialFix;
  final StreamController<LocationFix> streamController =
      StreamController<LocationFix>.broadcast();

  @override
  Future<AppPermissionStatus> checkLocationPermission() async => permission;

  @override
  Future<LocationFix?> getCurrentLocation() async => initialFix;

  @override
  Stream<LocationFix> getLocationStream() => streamController.stream;

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<bool> openAppSettings() async => true;

  @override
  Future<bool> openLocationSettings() async => true;

  @override
  Future<AppPermissionStatus> requestLocationPermission() async => permission;
}

void main() {
  group('LocationController', () {
    test(
      'handles GPS disabled and permission denied cleanly without crashing',
      () async {
        final disabledSvc = _FakeLocationService(serviceEnabled: false);
        final c1 = ProviderContainer(
          overrides: [locationServiceProvider.overrideWithValue(disabledSvc)],
        );
        addTearDown(c1.dispose);

        await c1.read(locationProvider.notifier).initializeAndTrack();
        expect(
          c1.read(locationProvider).availability,
          LocationAvailability.serviceDisabled,
        );

        final deniedSvc = _FakeLocationService(
          permission: AppPermissionStatus.denied,
        );
        final c2 = ProviderContainer(
          overrides: [locationServiceProvider.overrideWithValue(deniedSvc)],
        );
        addTearDown(c2.dispose);

        await c2.read(locationProvider.notifier).initializeAndTrack();
        expect(
          c2.read(locationProvider).availability,
          LocationAvailability.permissionDenied,
        );
      },
    );

    test('validates fixes, filters teleport spikes, and tracks significant moves', () async {
      final t0 = DateTime.utc(2026, 12, 25, 10, 0, 0);
      final svc = _FakeLocationService(
        initialFix: LocationFix(
          latitude: 9.9312,
          longitude: 76.2673,
          accuracyMeters: 12.0,
          speedMps: 0.4,
          timestamp: t0,
        ),
      );
      final container = ProviderContainer(
        overrides: [locationServiceProvider.overrideWithValue(svc)],
      );
      addTearDown(() {
        svc.streamController.close();
        container.dispose();
      });

      await container.read(locationProvider.notifier).initializeAndTrack();
      final state1 = container.read(locationProvider);
      expect(state1.availability, LocationAvailability.ready);
      expect(state1.movementStatus, MovementStatus.stationary);

      // Teleport spike (100 km in 1 second -> > 55 m/s) MUST be ignored!
      svc.streamController.add(
        LocationFix(
          latitude: 10.9000,
          longitude: 76.2673,
          accuracyMeters: 10.0,
          speedMps: 5.0,
          timestamp: t0.add(const Duration(seconds: 1)),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(locationProvider).currentFix!.latitude,
        closeTo(9.9312, 1e-4),
      );

      // Legitimate driving move (~400 m in 30 s) updates fix and movementStatus
      svc.streamController.add(
        LocationFix(
          latitude: 9.9350,
          longitude: 76.2673,
          accuracyMeters: 10.0,
          speedMps: 12.0,
          headingDegrees: 0.0,
          timestamp: t0.add(const Duration(seconds: 30)),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final state2 = container.read(locationProvider);
      expect(state2.currentFix!.latitude, closeTo(9.9350, 1e-4));
      expect(state2.movementStatus, MovementStatus.moving);
      expect(state2.lastSignificantFix!.latitude, closeTo(9.9350, 1e-4));
    });
  });
}

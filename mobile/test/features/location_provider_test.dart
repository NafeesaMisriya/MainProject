import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/location/location_service.dart';
import 'package:routewise/features/location/providers/location_provider.dart';

class FakeLocationService implements LocationService {
  FakeLocationService({
    this.serviceEnabled = true,
    this.permission = LocationPermissionState.granted,
    this.requestResult,
    this.currentFix,
    this.throwOnGetCurrent = false,
  });

  bool serviceEnabled;
  LocationPermissionState permission;
  LocationPermissionState? requestResult;
  UserLocation? currentFix;
  bool throwOnGetCurrent;
  bool openedAppSettings = false;
  bool openedLocationSettings = false;
  final StreamController<UserLocation> streamController =
      StreamController<UserLocation>.broadcast();

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationPermissionState> checkPermission() async => permission;

  @override
  Future<LocationPermissionState> requestPermission() async {
    permission = requestResult ?? permission;
    return permission;
  }

  @override
  Future<UserLocation> getCurrentPosition() async {
    if (throwOnGetCurrent || currentFix == null) {
      throw TimeoutException('No GPS fix');
    }
    return currentFix!;
  }

  @override
  Stream<UserLocation> positionStream({int distanceFilterMeters = 50}) =>
      streamController.stream;

  @override
  Future<bool> openAppSettings() async {
    openedAppSettings = true;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    openedLocationSettings = true;
    return true;
  }
}

void main() {
  test(
    'reports serviceDisabled when GPS is off without fabricating location',
    () async {
      final service = FakeLocationService(serviceEnabled: false);
      final notifier = LocationNotifier(service);
      await notifier.initialize();

      expect(notifier.state.status, LocationStatus.serviceDisabled);
      expect(notifier.state.location, isNull);
      await notifier.openLocationSettings();
      expect(service.openedLocationSettings, isTrue);
      notifier.dispose();
    },
  );

  test(
    'reports permissionDenied and permissionDeniedForever accurately',
    () async {
      final service = FakeLocationService(
        permission: LocationPermissionState.denied,
        requestResult: LocationPermissionState.deniedForever,
      );
      final notifier = LocationNotifier(service);
      await notifier.initialize(promptIfDenied: false);
      expect(notifier.state.status, LocationStatus.permissionDenied);
      expect(notifier.state.location, isNull);

      await notifier.requestPermissionAndFetch();
      expect(notifier.state.status, LocationStatus.permissionDeniedForever);
      await notifier.openAppSettings();
      expect(service.openedAppSettings, isTrue);
      notifier.dispose();
    },
  );

  test('reports unavailable when fix times out', () async {
    final service = FakeLocationService(throwOnGetCurrent: true);
    final notifier = LocationNotifier(service);
    await notifier.initialize();
    expect(notifier.state.status, LocationStatus.unavailable);
    expect(notifier.state.location, isNull);
    notifier.dispose();
  });

  test('detects approximate and stale fixes honestly', () async {
    final fixedNow = DateTime.utc(2026, 12, 9, 10, 0);
    final service = FakeLocationService(
      currentFix: UserLocation(
        latitude: 10.0,
        longitude: 76.0,
        accuracyMeters: 250.0,
        timestamp: fixedNow.subtract(const Duration(minutes: 10)),
        isApproximate: true,
      ),
    );
    final notifier = LocationNotifier(service, clock: () => fixedNow);
    await notifier.initialize();

    expect(notifier.state.status, LocationStatus.ready);
    expect(notifier.state.location?.isApproximate, isTrue);
    expect(notifier.state.isStale, isTrue);
    notifier.dispose();
  });
}

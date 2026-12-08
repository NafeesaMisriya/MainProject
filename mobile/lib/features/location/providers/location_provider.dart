import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/location/location_service.dart';
import 'package:routewise/core/logging/app_logger.dart';

@immutable
class LocationState {
  const LocationState({
    this.status = LocationStatus.checking,
    this.location,
    this.errorMessage,
    this.isStale = false,
  });

  final LocationStatus status;
  final UserLocation? location;
  final String? errorMessage;
  final bool isStale;

  bool get hasPermission =>
      status == LocationStatus.ready ||
      status == LocationStatus.unavailable ||
      status == LocationStatus.serviceDisabled;

  String get statusLabel {
    switch (status) {
      case LocationStatus.checking:
        return 'Checking location...';
      case LocationStatus.permissionDenied:
        return 'Permission required';
      case LocationStatus.permissionDeniedForever:
        return 'Permission permanently denied';
      case LocationStatus.serviceDisabled:
        return 'Location services off';
      case LocationStatus.unavailable:
        return 'Location fix unavailable';
      case LocationStatus.ready:
        if (location?.isApproximate ?? false) {
          return 'Approximate location active';
        }
        return isStale ? 'Location fix may be stale' : 'Location active';
    }
  }

  LocationState copyWith({
    LocationStatus? status,
    UserLocation? location,
    bool clearLocation = false,
    String? errorMessage,
    bool clearError = false,
    bool? isStale,
  }) {
    return LocationState(
      status: status ?? this.status,
      location: clearLocation ? null : (location ?? this.location),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isStale: isStale ?? this.isStale,
    );
  }
}

class LocationNotifier extends StateNotifier<LocationState> {
  LocationNotifier(this._service, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      super(const LocationState());

  final LocationService _service;
  final DateTime Function() _clock;
  static const _logger = AppLogger('Location');
  StreamSubscription<UserLocation>? _subscription;

  Future<void> initialize({bool promptIfDenied = false}) async {
    state = state.copyWith(status: LocationStatus.checking, clearError: true);

    final enabled = await _service.isLocationServiceEnabled();
    if (!enabled) {
      _logger.warning('Location services are disabled.');
      if (!mounted) return;
      state = state.copyWith(
        status: LocationStatus.serviceDisabled,
        errorMessage: 'Turn on device Location (GPS) to show your position.',
      );
      return;
    }

    var permission = await _service.checkPermission();
    if (permission == LocationPermissionState.denied && promptIfDenied) {
      permission = await _service.requestPermission();
    }

    if (!mounted) return;
    if (permission == LocationPermissionState.denied) {
      state = state.copyWith(
        status: LocationStatus.permissionDenied,
        errorMessage: 'RouteWise needs foreground location permission to center the map on your position.',
      );
      return;
    }
    if (permission == LocationPermissionState.deniedForever) {
      state = state.copyWith(
        status: LocationStatus.permissionDeniedForever,
        errorMessage: 'Location permission is permanently denied. Enable it in Android App Settings.',
      );
      return;
    }

    await _fetchFixAndSubscribe();
  }

  Future<void> requestPermissionAndFetch() async {
    await initialize(promptIfDenied: true);
  }

  Future<void> refreshLocation() async {
    await initialize(promptIfDenied: false);
  }

  Future<void> _fetchFixAndSubscribe() async {
    try {
      final fix = await _service.getCurrentPosition();
      if (!mounted) return;
      final stale = fix.isStaleAt(_clock());
      _logger.info(
        'Foreground location fix acquired (approx=${fix.isApproximate}, stale=$stale).',
      );
      state = state.copyWith(
        status: LocationStatus.ready,
        location: fix,
        isStale: stale,
        clearError: true,
      );
      _startForegroundStream();
    } catch (error) {
      _logger.warning('Unable to obtain current GPS fix: ${error.runtimeType}');
      if (!mounted) return;
      state = state.copyWith(
        status: LocationStatus.unavailable,
        errorMessage: 'Could not obtain a GPS fix yet. Check signal or emulator location and retry.',
      );
    }
  }

  void _startForegroundStream() {
    _subscription?.cancel();
    _subscription = _service
        .positionStream(distanceFilterMeters: 50)
        .listen(
          (fix) {
            if (!mounted) return;
            state = state.copyWith(
              status: LocationStatus.ready,
              location: fix,
              isStale: fix.isStaleAt(_clock()),
              clearError: true,
            );
          },
          onError: (Object error) {
            _logger.warning('Location stream warning: ${error.runtimeType}');
          },
        );
  }

  Future<void> openAppSettings() async {
    await _service.openAppSettings();
  }

  Future<void> openLocationSettings() async {
    await _service.openLocationSettings();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

final locationProvider = StateNotifierProvider<LocationNotifier, LocationState>(
  (ref) {
    return LocationNotifier(ref.watch(locationServiceProvider));
  },
);

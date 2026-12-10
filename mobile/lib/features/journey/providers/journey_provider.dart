import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/logging/app_logger.dart';
import 'package:routewise/core/navigation/navigation_handoff_service.dart';
import 'package:routewise/data/models/journey_models.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/repositories/journey_repository.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';

/// Explicit navigation lifecycle states.
enum NavigationStatus {
  noDestination,
  calculating,
  routeAvailable,
  routeUnavailable,
  navigating,
  recalculating,
  destinationReached,
}

/// Result of projecting a GPS point onto a route polyline.
@immutable
class RouteProgressMetrics {
  const RouteProgressMetrics({
    required this.distanceFromRouteMeters,
    required this.remainingDistanceMeters,
    required this.remainingDurationSeconds,
    required this.progressFraction,
  });

  final double distanceFromRouteMeters;
  final double remainingDistanceMeters;
  final double remainingDurationSeconds;
  final double progressFraction;
}

/// Projects [point] onto [polyline] using equirectangular segment projection
/// and computes true perpendicular distance, remaining distance, remaining ETA,
/// and [0.0..1.0] route progress.
RouteProgressMetrics projectLocationOntoRoute(
  RoutePoint point,
  List<RoutePoint> polyline, {
  required double totalDistanceMeters,
  required double totalDurationSeconds,
}) {
  if (polyline.length < 2) {
    return RouteProgressMetrics(
      distanceFromRouteMeters: double.infinity,
      remainingDistanceMeters: totalDistanceMeters,
      remainingDurationSeconds: totalDurationSeconds,
      progressFraction: 0.0,
    );
  }

  final segLengths = <double>[];
  var polyTotal = 0.0;
  for (var i = 0; i < polyline.length - 1; i++) {
    final segLen = haversineDistanceMeters(
      polyline[i].latitude,
      polyline[i].longitude,
      polyline[i + 1].latitude,
      polyline[i + 1].longitude,
    );
    segLengths.add(segLen);
    polyTotal += segLen;
  }

  var bestDist = double.infinity;
  var bestTraveled = 0.0;
  var cumBefore = 0.0;

  final cosLat = cos(point.latitude * pi / 180.0);
  const metersPerDegLat = 111320.0;
  final metersPerDegLng = metersPerDegLat * cosLat;

  for (var i = 0; i < polyline.length - 1; i++) {
    final a = polyline[i];
    final b = polyline[i + 1];
    final ax = (a.longitude - point.longitude) * metersPerDegLng;
    final ay = (a.latitude - point.latitude) * metersPerDegLat;
    final bx = (b.longitude - point.longitude) * metersPerDegLng;
    final by = (b.latitude - point.latitude) * metersPerDegLat;
    final dx = bx - ax;
    final dy = by - ay;
    final lenSq = dx * dx + dy * dy;
    final t = lenSq > 1e-9
        ? ((-(ax * dx + ay * dy)) / lenSq).clamp(0.0, 1.0)
        : 0.0;
    final px = ax + t * dx;
    final py = ay + t * dy;
    final dist = sqrt(px * px + py * py);
    if (dist < bestDist) {
      bestDist = dist;
      bestTraveled = cumBefore + t * segLengths[i];
    }
    cumBefore += segLengths[i];
  }

  final effectiveTotal = totalDistanceMeters > 0
      ? totalDistanceMeters
      : polyTotal;
  final progress = polyTotal > 0
      ? (bestTraveled / polyTotal).clamp(0.0, 1.0)
      : 0.0;
  final remainingDist = max(0.0, effectiveTotal * (1.0 - progress));
  final remainingDur = totalDurationSeconds > 0
      ? max(0.0, totalDurationSeconds * (1.0 - progress))
      : 0.0;

  return RouteProgressMetrics(
    distanceFromRouteMeters: bestDist,
    remainingDistanceMeters: remainingDist,
    remainingDurationSeconds: remainingDur,
    progressFraction: progress,
  );
}

/// Compute minimum distance in meters from [point] to [polyline] segments.
double minDistanceToPolylineMeters(
  RoutePoint point,
  List<RoutePoint> polyline,
) {
  if (polyline.isEmpty) return double.infinity;
  if (polyline.length == 1) {
    return haversineDistanceMeters(
      point.latitude,
      point.longitude,
      polyline.first.latitude,
      polyline.first.longitude,
    );
  }
  return projectLocationOntoRoute(
    point,
    polyline,
    totalDistanceMeters: 0,
    totalDurationSeconds: 0,
  ).distanceFromRouteMeters;
}

@immutable
class JourneyControllerState {
  const JourneyControllerState({
    this.journey,
    this.routePlan,
    this.currentStepIndex = 0,
    this.isLoading = false,
    this.isRerouting = false,
    this.limitedMode = false,
    this.limitedReason,
    this.errorMessage,
    this.offRouteDetected = false,
    this.arrivedStopNotice,
    this.remainingDistanceMeters,
    this.remainingDurationSeconds,
    this.estimatedArrivalTime,
    this.progressFraction = 0.0,
    this.currentSpeedKmh,
    this.destinationReached = false,
  });

  final JourneyState? journey;
  final RoutePlan? routePlan;
  final int currentStepIndex;
  final bool isLoading;
  final bool isRerouting;
  final bool limitedMode;
  final String? limitedReason;
  final String? errorMessage;
  final bool offRouteDetected;
  final String? arrivedStopNotice;
  final double? remainingDistanceMeters;
  final double? remainingDurationSeconds;
  final DateTime? estimatedArrivalTime;
  final double progressFraction;
  final double? currentSpeedKmh;
  final bool destinationReached;

  bool get isActive => journey != null && journey!.isActive;

  NavigationStatus get navigationStatus {
    if (!isActive) return NavigationStatus.noDestination;
    if (destinationReached) return NavigationStatus.destinationReached;
    if (isLoading) return NavigationStatus.calculating;
    if (isRerouting) return NavigationStatus.recalculating;
    if (routePlan == null || !routePlan!.hasUsableGeometry) {
      return NavigationStatus.routeUnavailable;
    }
    if (progressFraction > 0.01 ||
        (currentSpeedKmh != null && currentSpeedKmh! > 1.0)) {
      return NavigationStatus.navigating;
    }
    return NavigationStatus.routeAvailable;
  }

  RouteStep? get currentStep {
    final steps = routePlan?.steps ?? const [];
    if (steps.isEmpty) return null;
    final idx = min(currentStepIndex, steps.length - 1);
    return steps[idx];
  }

  JourneyControllerState copyWith({
    JourneyState? journey,
    bool clearJourney = false,
    RoutePlan? routePlan,
    bool clearRoutePlan = false,
    int? currentStepIndex,
    bool? isLoading,
    bool? isRerouting,
    bool? limitedMode,
    String? limitedReason,
    bool clearLimitedReason = false,
    String? errorMessage,
    bool clearError = false,
    bool? offRouteDetected,
    String? arrivedStopNotice,
    bool clearArrivedStopNotice = false,
    double? remainingDistanceMeters,
    bool clearRemainingMetrics = false,
    double? remainingDurationSeconds,
    DateTime? estimatedArrivalTime,
    double? progressFraction,
    double? currentSpeedKmh,
    bool clearSpeed = false,
    bool? destinationReached,
  }) {
    return JourneyControllerState(
      journey: clearJourney ? null : (journey ?? this.journey),
      routePlan: clearRoutePlan ? null : (routePlan ?? this.routePlan),
      currentStepIndex: currentStepIndex ?? this.currentStepIndex,
      isLoading: isLoading ?? this.isLoading,
      isRerouting: isRerouting ?? this.isRerouting,
      limitedMode: limitedMode ?? this.limitedMode,
      limitedReason: clearLimitedReason
          ? null
          : (limitedReason ?? this.limitedReason),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      offRouteDetected: offRouteDetected ?? this.offRouteDetected,
      arrivedStopNotice: clearArrivedStopNotice
          ? null
          : (arrivedStopNotice ?? this.arrivedStopNotice),
      remainingDistanceMeters: clearRemainingMetrics
          ? null
          : (remainingDistanceMeters ?? this.remainingDistanceMeters),
      remainingDurationSeconds: clearRemainingMetrics
          ? null
          : (remainingDurationSeconds ?? this.remainingDurationSeconds),
      estimatedArrivalTime: clearRemainingMetrics
          ? null
          : (estimatedArrivalTime ?? this.estimatedArrivalTime),
      progressFraction: clearRemainingMetrics
          ? 0.0
          : (progressFraction ?? this.progressFraction),
      currentSpeedKmh: clearSpeed
          ? null
          : (currentSpeedKmh ?? this.currentSpeedKmh),
      destinationReached: destinationReached ?? this.destinationReached,
    );
  }
}

class JourneyNotifier extends StateNotifier<JourneyControllerState> {
  JourneyNotifier(
    this._repository,
    this._handoffService, {
    DateTime Function()? clock,
    this.offRouteThresholdMeters = 120.0,
    this.stopArrivalRadiusMeters = 80.0,
    this.destinationArrivalRadiusMeters = 60.0,
    this.rerouteCooldown = const Duration(seconds: 30),
  }) : _clock = clock ?? DateTime.now,
       super(const JourneyControllerState());

  final JourneyRepository _repository;
  final NavigationHandoffService _handoffService;
  final DateTime Function() _clock;
  final double offRouteThresholdMeters;
  final double stopArrivalRadiusMeters;
  final double destinationArrivalRadiusMeters;
  final Duration rerouteCooldown;
  static const _logger = AppLogger('Journey');

  DateTime? _lastRerouteAt;

  JourneyControllerState _withInitialRouteMetrics(
    JourneyControllerState base,
    RoutePlan? route, {
    double? speedKmh,
  }) {
    if (route == null) return base;
    final now = _clock();
    return base.copyWith(
      routePlan: route,
      remainingDistanceMeters: route.distanceMeters,
      remainingDurationSeconds: route.durationSeconds,
      estimatedArrivalTime: route.durationSeconds > 0
          ? now.add(Duration(seconds: route.durationSeconds.round()))
          : null,
      progressFraction: 0.0,
      currentSpeedKmh: speedKmh,
      clearSpeed: speedKmh == null,
      destinationReached: false,
    );
  }

  /// Syncs a valid route already computed by [DestinationNotifier] if the
  /// active journey does not yet have a usable route.
  void syncRouteFromDestination(RoutePlan route) {
    if (!state.isActive || !route.hasUsableGeometry) return;
    if (state.routePlan != null && state.routePlan!.hasUsableGeometry) return;
    state = _withInitialRouteMetrics(
      state.copyWith(
        clearError: true,
        limitedMode: false,
        clearLimitedReason: true,
      ),
      route,
      speedKmh: state.currentSpeedKmh,
    );
  }

  Future<void> startJourney({
    required UserLocation origin,
    required JourneyDestination destination,
    String mode = 'destination',
  }) async {
    if (!origin.isValidCoordinate || !destination.location.isValidCoordinate) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Invalid origin or destination coordinates.',
      );
      return;
    }

    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearArrivedStopNotice: true,
      clearRemainingMetrics: true,
      offRouteDetected: false,
      destinationReached: false,
      currentStepIndex: 0,
      currentSpeedKmh: origin.reliableSpeedKmh,
      clearSpeed: origin.reliableSpeedKmh == null,
    );
    try {
      final res = await _repository.startJourney(
        origin: RoutePoint(
          latitude: origin.latitude,
          longitude: origin.longitude,
        ),
        destination: destination,
        mode: mode,
      );
      if (!mounted) return;
      final effectiveRoute = res.route ?? state.routePlan;
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          isLoading: false,
          limitedMode: res.limitedMode,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode,
        ),
        effectiveRoute,
        speedKmh: origin.reliableSpeedKmh,
      );
    } on AppException catch (e) {
      _logger.warning('Start journey failed: ${e.code}');
      if (!mounted) return;
      state = state.copyWith(isLoading: false, errorMessage: e.userMessage);
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not start journey.',
      );
    }
  }

  Future<void> retryRoute(UserLocation currentLocation) async {
    final active = state.journey;
    if (active == null || !active.isActive) return;
    if (!currentLocation.isValidCoordinate) return;
    await _reroute(
      active.journeyId,
      RoutePoint(
        latitude: currentLocation.latitude,
        longitude: currentLocation.longitude,
      ),
    );
  }

  /// Rule 5: Adding a recommendation during an active journey adds it as an
  /// intermediate stop without ever overwriting `originalDestination`.
  Future<void> addIntermediateStop({
    required CanonicalPlace place,
    required UserLocation currentLocation,
  }) async {
    final active = state.journey;
    if (active == null || !active.isActive) {
      // No active journey -> navigate directly to this Explore place.
      await startJourney(
        origin: currentLocation,
        destination: JourneyDestination(
          placeId: place.placeId,
          name: place.name,
          location: RoutePoint(
            latitude: place.latitude,
            longitude: place.longitude,
          ),
        ),
        mode: 'direct',
      );
      return;
    }

    state = state.copyWith(isRerouting: true, clearError: true);
    try {
      final res = await _repository.addStop(
        journeyId: active.journeyId,
        placeId: place.placeId,
        name: place.name,
        location: RoutePoint(
          latitude: place.latitude,
          longitude: place.longitude,
        ),
        currentLocation: RoutePoint(
          latitude: currentLocation.latitude,
          longitude: currentLocation.longitude,
        ),
      );
      if (!mounted) return;
      final effectiveRoute = res.route ?? state.routePlan;
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          currentStepIndex: 0,
          isRerouting: false,
          limitedMode: res.limitedMode,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode,
        ),
        effectiveRoute,
        speedKmh: currentLocation.reliableSpeedKmh,
      );
    } on AppException catch (e) {
      if (!mounted) return;
      state = state.copyWith(isRerouting: false, errorMessage: e.userMessage);
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(
        isRerouting: false,
        errorMessage: 'Could not add intermediate stop.',
      );
    }
  }

  Future<void> completeStop(String stopId, UserLocation currentLocation) async {
    final active = state.journey;
    if (active == null) return;
    state = state.copyWith(
      isRerouting: true,
      clearError: true,
      clearArrivedStopNotice: true,
    );
    try {
      final res = await _repository.completeStop(
        journeyId: active.journeyId,
        stopId: stopId,
        currentLocation: RoutePoint(
          latitude: currentLocation.latitude,
          longitude: currentLocation.longitude,
        ),
      );
      if (!mounted) return;
      final effectiveRoute = res.route ?? state.routePlan;
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          currentStepIndex: 0,
          isRerouting: false,
          limitedMode: res.limitedMode,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode,
        ),
        effectiveRoute,
        speedKmh: currentLocation.reliableSpeedKmh,
      );
    } on AppException catch (e) {
      if (!mounted) return;
      state = state.copyWith(isRerouting: false, errorMessage: e.userMessage);
    }
  }

  Future<void> skipStop(String stopId, UserLocation currentLocation) async {
    final active = state.journey;
    if (active == null) return;
    state = state.copyWith(
      isRerouting: true,
      clearError: true,
      clearArrivedStopNotice: true,
    );
    try {
      final res = await _repository.skipStop(
        journeyId: active.journeyId,
        stopId: stopId,
        currentLocation: RoutePoint(
          latitude: currentLocation.latitude,
          longitude: currentLocation.longitude,
        ),
      );
      if (!mounted) return;
      final effectiveRoute = res.route ?? state.routePlan;
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          currentStepIndex: 0,
          isRerouting: false,
          limitedMode: res.limitedMode,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode,
        ),
        effectiveRoute,
        speedKmh: currentLocation.reliableSpeedKmh,
      );
    } on AppException catch (e) {
      if (!mounted) return;
      state = state.copyWith(isRerouting: false, errorMessage: e.userMessage);
    }
  }

  Future<void> onLocationUpdate(UserLocation location) async {
    final active = state.journey;
    final route = state.routePlan;
    if (active == null || !active.isActive) return;

    final speedKmh = location.reliableSpeedKmh;
    final userPt = RoutePoint(
      latitude: location.latitude,
      longitude: location.longitude,
    );

    // 1. Check arrival proximity to active intermediate stop.
    String? arrivedNotice = state.arrivedStopNotice;
    if (active.hasIntermediateTarget && active.activeTarget != null) {
      final distToStop = haversineDistanceMeters(
        location.latitude,
        location.longitude,
        active.activeTarget!.location.latitude,
        active.activeTarget!.location.longitude,
      );
      if (distToStop <= stopArrivalRadiusMeters) {
        arrivedNotice =
            'Arrived near ${active.activeTarget!.name}. Mark stop done to continue to ${active.originalDestination.name}.';
      }
    }

    // 2. Check final destination arrival (only when no pending intermediate stops).
    final distToFinal = haversineDistanceMeters(
      location.latitude,
      location.longitude,
      active.originalDestination.location.latitude,
      active.originalDestination.location.longitude,
    );
    final reachedFinal =
        !active.hasIntermediateTarget &&
        distToFinal <= destinationArrivalRadiusMeters;

    if (reachedFinal) {
      state = state.copyWith(
        destinationReached: true,
        remainingDistanceMeters: 0.0,
        remainingDurationSeconds: 0.0,
        estimatedArrivalTime: _clock(),
        progressFraction: 1.0,
        currentSpeedKmh: speedKmh,
        clearSpeed: speedKmh == null,
        offRouteDetected: false,
        arrivedStopNotice: arrivedNotice,
      );
      return;
    }

    // 3. Project onto route polyline for live remaining distance, ETA, progress & off-route.
    if (route != null && route.hasUsableGeometry) {
      final metrics = projectLocationOntoRoute(
        userPt,
        route.validGeometryPoints,
        totalDistanceMeters: route.distanceMeters,
        totalDurationSeconds: route.durationSeconds,
      );
      final now = _clock();
      final eta = metrics.remainingDurationSeconds > 0
          ? now.add(Duration(seconds: metrics.remainingDurationSeconds.round()))
          : null;

      final isOffRoute =
          metrics.distanceFromRouteMeters > offRouteThresholdMeters;

      state = state.copyWith(
        remainingDistanceMeters: metrics.remainingDistanceMeters,
        remainingDurationSeconds: metrics.remainingDurationSeconds,
        estimatedArrivalTime: eta,
        progressFraction: metrics.progressFraction,
        currentSpeedKmh: speedKmh,
        clearSpeed: speedKmh == null,
        offRouteDetected: isOffRoute,
        arrivedStopNotice: arrivedNotice,
      );

      if (isOffRoute) {
        final canReroute =
            _lastRerouteAt == null ||
            now.difference(_lastRerouteAt!) >= rerouteCooldown;
        if (canReroute && !state.isRerouting) {
          _lastRerouteAt = now;
          await _reroute(active.journeyId, userPt);
        }
      }
    } else {
      state = state.copyWith(
        currentSpeedKmh: speedKmh,
        clearSpeed: speedKmh == null,
        arrivedStopNotice: arrivedNotice,
      );
    }
  }

  Future<void> _reroute(String journeyId, RoutePoint currentLocation) async {
    state = state.copyWith(isRerouting: true, clearError: true);
    try {
      final res = await _repository.reroute(
        journeyId: journeyId,
        currentLocation: currentLocation,
      );
      if (!mounted) return;
      // Rule 5: Preserve last valid route on failed/limited reroute!
      final effectiveRoute = res.route ?? state.routePlan;
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          currentStepIndex: 0,
          isRerouting: false,
          offRouteDetected: false,
          limitedMode: res.limitedMode,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode,
        ),
        effectiveRoute,
        speedKmh: state.currentSpeedKmh,
      );
    } on AppException catch (e) {
      if (!mounted) return;
      state = state.copyWith(isRerouting: false, errorMessage: e.userMessage);
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(isRerouting: false);
    }
  }

  void advanceStep() {
    final steps = state.routePlan?.steps ?? const [];
    if (steps.isEmpty) return;
    final next = min(state.currentStepIndex + 1, steps.length - 1);
    state = state.copyWith(currentStepIndex: next);
  }

  /// Rule 11: Optional user-triggered hand-off of ONLY the active leg to Google Maps.
  Future<bool> openActiveLegInGoogleMaps() async {
    final target =
        state.journey?.activeTarget ?? state.journey?.originalDestination;
    if (target == null) return false;
    return _handoffService.openLegInGoogleMaps(
      latitude: target.location.latitude,
      longitude: target.location.longitude,
      label: target.name,
    );
  }

  Future<void> clearJourney() async {
    final activeId = state.journey?.journeyId;
    state = const JourneyControllerState();
    if (activeId != null && activeId.isNotEmpty) {
      try {
        await _repository.clearJourney(activeId);
      } catch (_) {
        // Local clear already returned the user cleanly to Explore mode.
      }
    }
  }
}

final journeyProvider =
    StateNotifierProvider<JourneyNotifier, JourneyControllerState>((ref) {
      return JourneyNotifier(
        ref.watch(journeyRepositoryProvider),
        ref.watch(navigationHandoffServiceProvider),
      );
    });

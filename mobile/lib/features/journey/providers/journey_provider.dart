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

/// Significant journey lifecycle event used to drive spoken announcements & corridor refreshes.
enum JourneyEventType {
  navigationStarted,
  stopAdded,
  stopArrivedAutoContinued,
  stopCompleted,
  stopSkipped,
  stopRemoved,
  stopReordered,
  routeRecalculated,
  alternativeSelected,
}

@immutable
class JourneyEvent {
  const JourneyEvent({
    required this.id,
    required this.type,
    required this.announcement,
    this.refreshesCorridor = false,
  });

  final String id;
  final JourneyEventType type;
  final String announcement;
  final bool refreshesCorridor;
}

/// Result of projecting a GPS point onto a route polyline.
@immutable
class RouteProgressMetrics {
  const RouteProgressMetrics({
    required this.distanceFromRouteMeters,
    required this.remainingDistanceMeters,
    required this.remainingDurationSeconds,
    required this.progressFraction,
    this.projectedSegmentIndex = 0,
  });

  final double distanceFromRouteMeters;
  final double remainingDistanceMeters;
  final double remainingDurationSeconds;
  final double progressFraction;
  final int projectedSegmentIndex;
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
  var bestSegIndex = 0;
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
      bestSegIndex = i;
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
    projectedSegmentIndex: bestSegIndex,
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
    this.distanceToNextManeuverMeters,
    this.destinationReached = false,
    this.lastEvent,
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
  final double? distanceToNextManeuverMeters;
  final bool destinationReached;
  final JourneyEvent? lastEvent;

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
    double? distanceToNextManeuverMeters,
    bool? destinationReached,
    JourneyEvent? lastEvent,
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
      distanceToNextManeuverMeters: clearRemainingMetrics
          ? null
          : (distanceToNextManeuverMeters ?? this.distanceToNextManeuverMeters),
      destinationReached: destinationReached ?? this.destinationReached,
      lastEvent: lastEvent ?? this.lastEvent,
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
  final Set<String> _autoCompletedStopIds = <String>{};
  int _eventSeq = 0;

  JourneyEvent _emitEvent(
    JourneyEventType type,
    String announcement, {
    bool refreshesCorridor = false,
  }) {
    _eventSeq += 1;
    return JourneyEvent(
      id: 'jevt-$_eventSeq',
      type: type,
      announcement: announcement,
      refreshesCorridor: refreshesCorridor,
    );
  }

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
      distanceToNextManeuverMeters: route.steps.isNotEmpty
          ? route.steps.first.distanceMeters
          : null,
      destinationReached: false,
    );
  }

  /// Switches the active journey to a user-selected alternative route.
  void selectAlternativeRoute(RoutePlan route) {
    if (!route.hasUsableGeometry) return;
    state = _withInitialRouteMetrics(
      state.copyWith(
        currentStepIndex: 0,
        clearError: true,
        limitedMode: false,
        clearLimitedReason: true,
        lastEvent: _emitEvent(
          JourneyEventType.alternativeSelected,
          'Switched to ${route.label} route, ${route.formattedDistance}, ${route.formattedDuration}.',
          refreshesCorridor: true,
        ),
      ),
      route,
      speedKmh: state.currentSpeedKmh,
    );
  }

  static (int stepIndex, double? distToNextManeuver) _computeStepProgress(
    RoutePoint userPt,
    List<RoutePoint> polyline,
    List<RouteStep> steps,
    int projectedSegIndex,
    int fallbackStepIndex,
  ) {
    if (steps.isEmpty) return (0, null);
    var activeIdx = fallbackStepIndex.clamp(0, steps.length - 1);
    for (var i = 0; i < steps.length; i++) {
      final start = steps[i].startPointIndex;
      final end = steps[i].endPointIndex;
      if (start != null &&
          end != null &&
          ((projectedSegIndex >= start && projectedSegIndex < end) ||
              (start == end && projectedSegIndex == start))) {
        activeIdx = i;
        break;
      }
    }
    final activeStep = steps[activeIdx];
    final endIdx = activeStep.endPointIndex;
    if (endIdx != null && endIdx >= 0 && endIdx < polyline.length) {
      final target = polyline[endIdx];
      final dist = haversineDistanceMeters(
        userPt.latitude,
        userPt.longitude,
        target.latitude,
        target.longitude,
      );
      return (activeIdx, dist);
    }
    return (activeIdx, activeStep.distanceMeters);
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

  /// Resolves the active route with strict user-selection precedence:
  /// 1. User-selected preview [initialRoute] if it has usable geometry
  /// 2. Backend [backendRoute] if it has usable geometry
  /// 3. Existing [existingRoute] if it has usable geometry
  /// 4. Fallback to first non-null route (preserving existing unavailable/error handling)
  static RoutePlan? _selectEffectiveRoute({
    RoutePlan? initialRoute,
    RoutePlan? backendRoute,
    RoutePlan? existingRoute,
  }) {
    if (initialRoute != null && initialRoute.hasUsableGeometry) {
      return initialRoute;
    }
    if (backendRoute != null && backendRoute.hasUsableGeometry) {
      return backendRoute;
    }
    if (existingRoute != null && existingRoute.hasUsableGeometry) {
      return existingRoute;
    }
    return initialRoute ?? backendRoute ?? existingRoute;
  }

  Future<void> startJourney({
    required UserLocation origin,
    required JourneyDestination destination,
    String mode = 'destination',
    RoutePlan? initialRoute,
  }) async {
    if (!origin.isValidCoordinate || !destination.location.isValidCoordinate) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Invalid origin or destination coordinates.',
      );
      return;
    }

    final usableInitialRoute =
        initialRoute != null && initialRoute.hasUsableGeometry
        ? initialRoute
        : null;

    // Emit navigationStarted immediately when preview route is ready so voice begins without network delay.
    JourneyEvent? immediateStartEvent;
    if (usableInitialRoute != null) {
      final firstStep = usableInitialRoute.steps.isNotEmpty
          ? ' ${usableInitialRoute.steps.first.instruction}.'
          : '';
      immediateStartEvent = _emitEvent(
        JourneyEventType.navigationStarted,
        'Starting navigation to ${destination.name}, ${usableInitialRoute.formattedDistance}, ${usableInitialRoute.formattedDuration}.$firstStep',
      );
    }

    state = _withInitialRouteMetrics(
      state.copyWith(
        isLoading: true,
        clearError: true,
        clearArrivedStopNotice: true,
        clearRemainingMetrics: usableInitialRoute == null,
        offRouteDetected: false,
        destinationReached: false,
        currentStepIndex: 0,
        currentSpeedKmh: origin.reliableSpeedKmh,
        clearSpeed: origin.reliableSpeedKmh == null,
        routePlan: usableInitialRoute,
        lastEvent: immediateStartEvent,
      ),
      usableInitialRoute,
      speedKmh: origin.reliableSpeedKmh,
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
      final effectiveRoute = _selectEffectiveRoute(
        initialRoute: initialRoute,
        backendRoute: res.route,
        existingRoute: state.routePlan,
      );
      final hasUsableEffective =
          effectiveRoute != null && effectiveRoute.hasUsableGeometry;
      final firstStepText =
          hasUsableEffective && effectiveRoute.steps.isNotEmpty
          ? ' ${effectiveRoute.steps.first.instruction}.'
          : '';
      final startEvent = (immediateStartEvent == null && hasUsableEffective)
          ? _emitEvent(
              JourneyEventType.navigationStarted,
              'Starting navigation to ${destination.name}, ${effectiveRoute.formattedDistance}, ${effectiveRoute.formattedDuration}.$firstStepText',
            )
          : null;
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          isLoading: false,
          limitedMode: res.limitedMode && !hasUsableEffective,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode || hasUsableEffective,
          lastEvent: startEvent,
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
      final origName = res.journey.originalDestination.name;
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          currentStepIndex: 0,
          isRerouting: false,
          limitedMode: res.limitedMode,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode,
          lastEvent: _emitEvent(
            JourneyEventType.stopAdded,
            'Added ${place.name} as a stopover. Continuing to $origName afterward.',
            refreshesCorridor: true,
          ),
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

  Future<void> completeStop(
    String stopId,
    UserLocation currentLocation, {
    bool autoTriggered = false,
  }) async {
    final active = state.journey;
    if (active == null) return;
    final stopName =
        active.stops.where((s) => s.stopId == stopId).firstOrNull?.name ??
        'stopover';
    state = state.copyWith(
      isRerouting: true,
      clearError: true,
      clearArrivedStopNotice: !autoTriggered,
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
      final nextTargetName =
          res.journey.activeTarget?.name ??
          res.journey.originalDestination.name;
      final announcement = autoTriggered
          ? 'Reached stopover $stopName. Continuing navigation to $nextTargetName.'
          : 'Completed stopover $stopName. Continuing to $nextTargetName.';
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          currentStepIndex: 0,
          isRerouting: false,
          limitedMode: res.limitedMode,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode,
          arrivedStopNotice: autoTriggered
              ? 'Reached $stopName · Continuing to $nextTargetName'
              : null,
          clearArrivedStopNotice: !autoTriggered,
          lastEvent: _emitEvent(
            autoTriggered
                ? JourneyEventType.stopArrivedAutoContinued
                : JourneyEventType.stopCompleted,
            announcement,
            refreshesCorridor: true,
          ),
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
    final stopName =
        active.stops.where((s) => s.stopId == stopId).firstOrNull?.name ??
        'stopover';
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
      final nextTargetName =
          res.journey.activeTarget?.name ??
          res.journey.originalDestination.name;
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          currentStepIndex: 0,
          isRerouting: false,
          limitedMode: res.limitedMode,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode,
          lastEvent: _emitEvent(
            JourneyEventType.stopSkipped,
            'Skipped stopover $stopName. Continuing to $nextTargetName.',
            refreshesCorridor: true,
          ),
        ),
        effectiveRoute,
        speedKmh: currentLocation.reliableSpeedKmh,
      );
    } on AppException catch (e) {
      if (!mounted) return;
      state = state.copyWith(isRerouting: false, errorMessage: e.userMessage);
    }
  }

  Future<void> removeStop(String stopId, UserLocation currentLocation) async {
    final active = state.journey;
    if (active == null) return;
    final stopName =
        active.stops.where((s) => s.stopId == stopId).firstOrNull?.name ??
        'stopover';
    state = state.copyWith(
      isRerouting: true,
      clearError: true,
      clearArrivedStopNotice: true,
    );
    try {
      final res = await _repository.removeStop(
        journeyId: active.journeyId,
        stopId: stopId,
        currentLocation: RoutePoint(
          latitude: currentLocation.latitude,
          longitude: currentLocation.longitude,
        ),
      );
      if (!mounted) return;
      final effectiveRoute = res.route ?? state.routePlan;
      final nextTargetName =
          res.journey.activeTarget?.name ??
          res.journey.originalDestination.name;
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          currentStepIndex: 0,
          isRerouting: false,
          limitedMode: res.limitedMode,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode,
          lastEvent: _emitEvent(
            JourneyEventType.stopRemoved,
            'Removed stopover $stopName. Continuing to $nextTargetName.',
            refreshesCorridor: true,
          ),
        ),
        effectiveRoute,
        speedKmh: currentLocation.reliableSpeedKmh,
      );
    } on AppException catch (e) {
      if (!mounted) return;
      state = state.copyWith(isRerouting: false, errorMessage: e.userMessage);
    }
  }

  /// Reorders pending/active intermediate stops while preserving originalDestination (Rule 5).
  Future<void> reorderStops(
    List<String> stopIds,
    UserLocation currentLocation,
  ) async {
    final active = state.journey;
    if (active == null || stopIds.isEmpty) return;
    state = state.copyWith(isRerouting: true, clearError: true);
    try {
      final res = await _repository.reorderStops(
        journeyId: active.journeyId,
        stopIds: stopIds,
        currentLocation: RoutePoint(
          latitude: currentLocation.latitude,
          longitude: currentLocation.longitude,
        ),
      );
      if (!mounted) return;
      final effectiveRoute = res.route ?? state.routePlan;
      final nextTargetName =
          res.journey.activeTarget?.name ??
          res.journey.originalDestination.name;
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          currentStepIndex: 0,
          isRerouting: false,
          limitedMode: res.limitedMode,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode,
          lastEvent: _emitEvent(
            JourneyEventType.stopReordered,
            'Updated stop order. Next stop is $nextTargetName.',
            refreshesCorridor: true,
          ),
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

    // 1. Check arrival proximity to active intermediate stop -> auto-complete
    //    and automatically continue navigation toward next stop / original destination.
    String? arrivedNotice = state.arrivedStopNotice;
    if (active.hasIntermediateTarget && active.activeTarget != null) {
      final activeStop = active.remainingStops.firstOrNull;
      final distToStop = haversineDistanceMeters(
        location.latitude,
        location.longitude,
        active.activeTarget!.location.latitude,
        active.activeTarget!.location.longitude,
      );
      if (distToStop <= stopArrivalRadiusMeters &&
          activeStop != null &&
          !state.isRerouting &&
          _autoCompletedStopIds.add(activeStop.stopId)) {
        await completeStop(activeStop.stopId, location, autoTriggered: true);
        return;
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

      final (nextStepIdx, distToManeuver) = _computeStepProgress(
        userPt,
        route.validGeometryPoints,
        route.steps,
        metrics.projectedSegmentIndex,
        state.currentStepIndex,
      );

      state = state.copyWith(
        currentStepIndex: nextStepIdx,
        distanceToNextManeuverMeters: distToManeuver,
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
      final rerouteMsg = effectiveRoute != null
          ? 'Route recalculated. ${effectiveRoute.formattedDistance} and ${effectiveRoute.formattedDuration} remaining.'
          : 'Route recalculated.';
      state = _withInitialRouteMetrics(
        state.copyWith(
          journey: res.journey,
          currentStepIndex: 0,
          isRerouting: false,
          offRouteDetected: false,
          limitedMode: res.limitedMode,
          limitedReason: res.limitedReason,
          clearLimitedReason: !res.limitedMode,
          lastEvent: res.route != null
              ? _emitEvent(
                  JourneyEventType.routeRecalculated,
                  rerouteMsg,
                  refreshesCorridor: true,
                )
              : state.lastEvent,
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
    _autoCompletedStopIds.clear();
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

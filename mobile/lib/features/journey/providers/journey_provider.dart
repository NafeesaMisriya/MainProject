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

/// Compute minimum straight-line distance in meters from [point] to [polyline].
double minDistanceToPolylineMeters(
  RoutePoint point,
  List<RoutePoint> polyline,
) {
  if (polyline.isEmpty) return double.infinity;
  var best = double.infinity;
  for (final v in polyline) {
    final d = haversineDistanceMeters(
      point.latitude,
      point.longitude,
      v.latitude,
      v.longitude,
    );
    if (d < best) best = d;
  }
  return best;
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

  bool get isActive => journey != null && journey!.isActive;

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
    this.rerouteCooldown = const Duration(seconds: 30),
  }) : _clock = clock ?? DateTime.now,
       super(const JourneyControllerState());

  final JourneyRepository _repository;
  final NavigationHandoffService _handoffService;
  final DateTime Function() _clock;
  final double offRouteThresholdMeters;
  final double stopArrivalRadiusMeters;
  final Duration rerouteCooldown;
  static const _logger = AppLogger('Journey');

  DateTime? _lastRerouteAt;

  Future<void> startJourney({
    required UserLocation origin,
    required JourneyDestination destination,
    String mode = 'destination',
  }) async {
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearArrivedStopNotice: true,
      offRouteDetected: false,
      currentStepIndex: 0,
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
      state = state.copyWith(
        journey: res.journey,
        routePlan: res.route ?? state.routePlan,
        isLoading: false,
        limitedMode: res.limitedMode,
        limitedReason: res.limitedReason,
        clearLimitedReason: !res.limitedMode,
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
      state = state.copyWith(
        journey: res.journey,
        // Rule 5: preserve last valid route if new routing failed/limited.
        routePlan: res.route ?? state.routePlan,
        currentStepIndex: 0,
        isRerouting: false,
        limitedMode: res.limitedMode,
        limitedReason: res.limitedReason,
        clearLimitedReason: !res.limitedMode,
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
      state = state.copyWith(
        journey: res.journey,
        routePlan: res.route ?? state.routePlan,
        currentStepIndex: 0,
        isRerouting: false,
        limitedMode: res.limitedMode,
        limitedReason: res.limitedReason,
        clearLimitedReason: !res.limitedMode,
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
      state = state.copyWith(
        journey: res.journey,
        routePlan: res.route ?? state.routePlan,
        currentStepIndex: 0,
        isRerouting: false,
        limitedMode: res.limitedMode,
        limitedReason: res.limitedReason,
        clearLimitedReason: !res.limitedMode,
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

    final userPt = RoutePoint(
      latitude: location.latitude,
      longitude: location.longitude,
    );

    // 1. Check arrival proximity to active intermediate stop.
    if (active.hasIntermediateTarget && active.activeTarget != null) {
      final distToStop = haversineDistanceMeters(
        location.latitude,
        location.longitude,
        active.activeTarget!.location.latitude,
        active.activeTarget!.location.longitude,
      );
      if (distToStop <= stopArrivalRadiusMeters) {
        state = state.copyWith(
          arrivedStopNotice:
              'Arrived near ${active.activeTarget!.name}. Mark stop done to continue to ${active.originalDestination.name}.',
        );
      }
    }

    // 2. Check off-route deviation (> threshold) and trigger debounced reroute.
    if (route != null && route.geometryPoints.length >= 2) {
      final offDist = minDistanceToPolylineMeters(userPt, route.geometryPoints);
      if (offDist > offRouteThresholdMeters) {
        final now = _clock();
        final canReroute =
            _lastRerouteAt == null ||
            now.difference(_lastRerouteAt!) >= rerouteCooldown;
        state = state.copyWith(offRouteDetected: true);
        if (canReroute && !state.isRerouting) {
          _lastRerouteAt = now;
          await _reroute(active.journeyId, userPt);
        }
      } else if (state.offRouteDetected) {
        state = state.copyWith(offRouteDetected: false);
      }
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
      state = state.copyWith(
        journey: res.journey,
        routePlan: res.route ?? state.routePlan,
        currentStepIndex: 0,
        isRerouting: false,
        offRouteDetected: false,
        limitedMode: res.limitedMode,
        limitedReason: res.limitedReason,
        clearLimitedReason: !res.limitedMode,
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

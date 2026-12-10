import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/logging/app_logger.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/destination_repository.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';

@immutable
class DestinationState {
  const DestinationState({
    this.activeDestination,
    this.plannedStops = const [],
    this.routePlan,
    this.alternatives = const [],
    this.routeOptions = const RouteOptionsModel(),
    this.isLoadingAlternatives = false,
    this.items = const [],
    this.isLoading = false,
    this.isRefreshing = false,
    this.limitedMode = false,
    this.limitedReason,
    this.errorMessage,
    this.providerUsed = '',
    this.attribution = '',
    this.focusCategory,
    this.tripPurpose,
    this.selectedPlaceId,
    this.searchResults = const [],
    this.isSearching = false,
    this.searchError,
    this.lastFetchLocation,
    this.lastFetchAt,
  });

  final GeocodeCandidate? activeDestination;
  final List<CanonicalPlace> plannedStops;
  final RoutePlan? routePlan;
  final List<RoutePlan> alternatives;
  final RouteOptionsModel routeOptions;
  final bool isLoadingAlternatives;
  final List<RecommendationItem> items;
  final bool isLoading;
  final bool isRefreshing;
  final bool limitedMode;
  final String? limitedReason;
  final String? errorMessage;
  final String providerUsed;
  final String attribution;
  final String? focusCategory;
  final String? tripPurpose;
  final String? selectedPlaceId;
  final List<GeocodeCandidate> searchResults;
  final bool isSearching;
  final String? searchError;
  final UserLocation? lastFetchLocation;
  final DateTime? lastFetchAt;

  bool get isActive => activeDestination != null;
  bool get hasFocus => focusCategory != null || tripPurpose != null;

  RecommendationScope get scope => hasFocus
      ? RecommendationScope.temporaryCategoryFilter
      : RecommendationScope.defaultAllInterests;

  DestinationState copyWith({
    GeocodeCandidate? activeDestination,
    bool clearDestination = false,
    List<CanonicalPlace>? plannedStops,
    RoutePlan? routePlan,
    bool clearRoutePlan = false,
    List<RoutePlan>? alternatives,
    RouteOptionsModel? routeOptions,
    bool? isLoadingAlternatives,
    List<RecommendationItem>? items,
    bool? isLoading,
    bool? isRefreshing,
    bool? limitedMode,
    String? limitedReason,
    bool clearLimitedReason = false,
    String? errorMessage,
    bool clearError = false,
    String? providerUsed,
    String? attribution,
    String? focusCategory,
    bool clearFocusCategory = false,
    String? tripPurpose,
    bool clearTripPurpose = false,
    String? selectedPlaceId,
    bool clearSelectedPlace = false,
    List<GeocodeCandidate>? searchResults,
    bool? isSearching,
    String? searchError,
    bool clearSearchError = false,
    UserLocation? lastFetchLocation,
    DateTime? lastFetchAt,
  }) {
    return DestinationState(
      activeDestination: clearDestination
          ? null
          : (activeDestination ?? this.activeDestination),
      plannedStops: clearDestination
          ? const []
          : (plannedStops ?? this.plannedStops),
      routePlan: clearRoutePlan ? null : (routePlan ?? this.routePlan),
      alternatives: alternatives ?? this.alternatives,
      routeOptions: routeOptions ?? this.routeOptions,
      isLoadingAlternatives:
          isLoadingAlternatives ?? this.isLoadingAlternatives,
      items: items ?? this.items,
      isLoading: isLoading ?? this.isLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      limitedMode: limitedMode ?? this.limitedMode,
      limitedReason: clearLimitedReason
          ? null
          : (limitedReason ?? this.limitedReason),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      providerUsed: providerUsed ?? this.providerUsed,
      attribution: attribution ?? this.attribution,
      focusCategory: clearFocusCategory
          ? null
          : (focusCategory ?? this.focusCategory),
      tripPurpose: clearTripPurpose ? null : (tripPurpose ?? this.tripPurpose),
      selectedPlaceId: clearSelectedPlace
          ? null
          : (selectedPlaceId ?? this.selectedPlaceId),
      searchResults: searchResults ?? this.searchResults,
      isSearching: isSearching ?? this.isSearching,
      searchError: clearSearchError ? null : (searchError ?? this.searchError),
      lastFetchLocation: lastFetchLocation ?? this.lastFetchLocation,
      lastFetchAt: lastFetchAt ?? this.lastFetchAt,
    );
  }
}

class DestinationNotifier extends StateNotifier<DestinationState> {
  DestinationNotifier(
    this._repository, {
    DateTime Function()? clock,
    this.searchDebounce = const Duration(milliseconds: 500),
    this.routeRefreshThresholdMeters = 500.0,
    this.routeRefreshCooldown = const Duration(seconds: 120),
  }) : _clock = clock ?? DateTime.now,
       super(const DestinationState());

  final DestinationRepository _repository;
  final DateTime Function() _clock;
  final Duration searchDebounce;
  final double routeRefreshThresholdMeters;
  final Duration routeRefreshCooldown;
  static const _logger = AppLogger('Destination');

  Timer? _debounceTimer;
  UserLocation? _latestLocation;
  UserPreferences _latestPreferences = UserPreferences.defaults();
  int _feedRequestSeq = 0;
  int _altRequestSeq = 0;

  void onSearchQueryChanged(String query, {UserLocation? biasLocation}) {
    _debounceTimer?.cancel();
    final cleaned = query.trim();
    if (cleaned.length < 3) {
      state = state.copyWith(
        searchResults: const [],
        isSearching: false,
        clearSearchError: true,
      );
      return;
    }

    state = state.copyWith(isSearching: true, clearSearchError: true);
    _debounceTimer = Timer(searchDebounce, () async {
      await _executeSearch(cleaned, biasLocation: biasLocation);
    });
  }

  Future<void> _executeSearch(
    String query, {
    UserLocation? biasLocation,
  }) async {
    try {
      final results = await _repository.searchDestinations(
        query,
        biasLat: biasLocation?.latitude,
        biasLng: biasLocation?.longitude,
      );
      if (!mounted) return;
      state = state.copyWith(
        searchResults: results,
        isSearching: false,
        clearSearchError: true,
      );
    } on AppException catch (err) {
      if (!mounted) return;
      state = state.copyWith(
        searchResults: const [],
        isSearching: false,
        searchError: err.userMessage,
      );
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(
        searchResults: const [],
        isSearching: false,
        searchError: 'Could not search destinations.',
      );
    }
  }

  void clearSearchResults() {
    _debounceTimer?.cancel();
    state = state.copyWith(
      searchResults: const [],
      isSearching: false,
      clearSearchError: true,
    );
  }

  Future<void> setDestination(
    GeocodeCandidate destination,
    UserLocation currentLocation,
    UserPreferences preferences,
  ) async {
    if (!currentLocation.isValidCoordinate ||
        !destination.location.isValidCoordinate) {
      state = state.copyWith(
        errorMessage: 'Invalid origin or destination coordinates.',
      );
      return;
    }
    _latestLocation = currentLocation;
    _latestPreferences = preferences;
    state = state.copyWith(
      activeDestination: destination,
      plannedStops: const [],
      clearRoutePlan: true,
      alternatives: const [],
      searchResults: const [],
      isSearching: false,
      clearSearchError: true,
      clearFocusCategory: true,
      clearTripPurpose: true,
      clearError: true,
    );
    // Fetch route alternatives first so corridor recommendations reuse the exact
    // previewed route geometry without burning a second routing quota call.
    await fetchAlternatives();
    if (!mounted || state.activeDestination?.placeId != destination.placeId) {
      return;
    }
    final previewRoute = state.routePlan;
    await _fetchRouteFeed(
      destination,
      currentLocation,
      preferences,
      routeGeometry: previewRoute != null && previewRoute.hasUsableGeometry
          ? previewRoute.validGeometryPoints
          : null,
      routeId: previewRoute?.routeId,
    );
  }

  Future<void> fetchAlternatives({RouteOptionsModel? options}) async {
    final dest = state.activeDestination;
    final loc = _latestLocation;
    if (dest == null || loc == null) return;
    final effectiveOpts = options ?? state.routeOptions;
    state = state.copyWith(
      routeOptions: effectiveOpts,
      isLoadingAlternatives: true,
    );
    final reqSeq = ++_altRequestSeq;
    final intermediatePts = state.plannedStops
        .map((s) => RoutePoint(latitude: s.latitude, longitude: s.longitude))
        .toList(growable: false);
    try {
      final res = await _repository.fetchRouteAlternatives(
        originLat: loc.latitude,
        originLng: loc.longitude,
        destination: dest,
        intermediates: intermediatePts,
        options: effectiveOpts,
      );
      if (!mounted || reqSeq != _altRequestSeq) return;
      final prevRouteId = state.routePlan?.routeId;
      final nextRoute =
          (res.selectedRoute != null && res.selectedRoute!.hasUsableGeometry)
          ? res.selectedRoute
          : state.routePlan;
      state = state.copyWith(
        routePlan: nextRoute,
        alternatives: res.alternatives.isNotEmpty
            ? res.alternatives
            : (nextRoute != null ? [nextRoute] : state.alternatives),
        isLoadingAlternatives: false,
        clearError: res.selectedRoute != null,
      );
      // If route options/alternatives switched to a different route geometry, refresh corridor recommendations!
      if (nextRoute != null &&
          nextRoute.hasUsableGeometry &&
          (intermediatePts.isNotEmpty ||
              (prevRouteId != null && prevRouteId != nextRoute.routeId))) {
        await _fetchRouteFeed(
          dest,
          loc,
          _latestPreferences,
          routeGeometry: nextRoute.validGeometryPoints,
          routeId: nextRoute.routeId,
        );
      }
    } catch (_) {
      if (!mounted || reqSeq != _altRequestSeq) return;
      // Preserve last valid preview route & stops on failed recalculation.
      state = state.copyWith(
        isLoadingAlternatives: false,
        errorMessage: 'Could not recalculate preview route right now.',
      );
    }
  }

  /// Adds an intermediate stop to Route Preview ONLY without starting navigation.
  Future<void> addPlannedStop(CanonicalPlace place) async {
    if (!state.isActive) return;
    if (state.plannedStops.any((s) => s.placeId == place.placeId)) return;
    if (state.plannedStops.length >= 5) return;
    final updated = [...state.plannedStops, place];
    state = state.copyWith(plannedStops: updated, clearError: true);
    await fetchAlternatives();
  }

  /// Removes a planned intermediate stop from Route Preview and recalculates preview.
  Future<void> removePlannedStop(String placeId) async {
    if (!state.isActive) return;
    final updated = state.plannedStops
        .where((s) => s.placeId != placeId)
        .toList(growable: false);
    if (updated.length == state.plannedStops.length) return;
    state = state.copyWith(plannedStops: updated, clearError: true);
    await fetchAlternatives();
  }

  /// Moves a planned intermediate stop one position earlier in Route Preview.
  Future<void> movePlannedStopUp(String placeId) async {
    if (!state.isActive) return;
    final idx = state.plannedStops.indexWhere((s) => s.placeId == placeId);
    if (idx <= 0) return;
    final updated = List<CanonicalPlace>.from(state.plannedStops);
    final item = updated.removeAt(idx);
    updated.insert(idx - 1, item);
    state = state.copyWith(plannedStops: updated, clearError: true);
    await fetchAlternatives();
  }

  /// Selects an alternative route and immediately refreshes corridor recommendations
  /// against that exact route geometry so stale recommendations are never kept.
  void selectAlternative(
    RoutePlan route, {
    bool refreshRecommendations = true,
  }) {
    final changed = state.routePlan?.routeId != route.routeId;
    state = state.copyWith(routePlan: route);
    if (refreshRecommendations &&
        changed &&
        route.hasUsableGeometry &&
        state.activeDestination != null &&
        _latestLocation != null) {
      _fetchRouteFeed(
        state.activeDestination!,
        _latestLocation!,
        _latestPreferences,
        routeGeometry: route.validGeometryPoints,
        routeId: route.routeId,
      );
    }
  }

  /// Explicit clear returns cleanly to Explore Mode.
  void clearDestination() {
    _debounceTimer?.cancel();
    _feedRequestSeq += 1;
    _altRequestSeq += 1;
    state = const DestinationState();
  }

  Future<void> onLocationUpdate(
    UserLocation location,
    UserPreferences preferences, {
    RoutePlan? activeRoute,
  }) async {
    if (!location.isValidCoordinate) return;
    _latestLocation = location;
    _latestPreferences = preferences;
    final dest = state.activeDestination;
    if (dest == null) return;

    final effectiveRoute = activeRoute ?? state.routePlan;
    final routeGeom = effectiveRoute != null && effectiveRoute.hasUsableGeometry
        ? effectiveRoute.validGeometryPoints
        : null;

    final lastLoc = state.lastFetchLocation;
    final lastTime = state.lastFetchAt;
    if (lastLoc == null || lastTime == null) {
      await _fetchRouteFeed(
        dest,
        location,
        preferences,
        routeGeometry: routeGeom,
        routeId: effectiveRoute?.routeId,
      );
      return;
    }

    final moved = haversineDistanceMeters(
      lastLoc.latitude,
      lastLoc.longitude,
      location.latitude,
      location.longitude,
    );
    if (moved >= routeRefreshThresholdMeters &&
        _clock().difference(lastTime) >= routeRefreshCooldown) {
      await _fetchRouteFeed(
        dest,
        location,
        preferences,
        routeGeometry: routeGeom,
        routeId: effectiveRoute?.routeId,
      );
    }
  }

  Future<void> refreshManual({RoutePlan? activeRouteOverride}) async {
    final dest = state.activeDestination;
    final loc = _latestLocation;
    if (dest == null || loc == null) return;
    final effectiveRoute = activeRouteOverride ?? state.routePlan;
    final routeGeom = effectiveRoute != null && effectiveRoute.hasUsableGeometry
        ? effectiveRoute.validGeometryPoints
        : null;
    await _fetchRouteFeed(
      dest,
      loc,
      _latestPreferences,
      routeGeometry: routeGeom,
      routeId: effectiveRoute?.routeId,
    );
  }

  Future<void> onPreferencesChanged(UserPreferences preferences) async {
    _latestPreferences = preferences;
    if (!state.isActive) return;
    await refreshManual();
  }

  Future<void> applyFocusCategory(String? category) async {
    state = state.copyWith(
      focusCategory: category,
      clearFocusCategory: category == null,
      clearTripPurpose: true,
    );
    await refreshManual();
  }

  Future<void> applyTripPurpose(String? purpose) async {
    state = state.copyWith(
      tripPurpose: purpose,
      clearTripPurpose: purpose == null,
      clearFocusCategory: true,
    );
    await refreshManual();
  }

  Future<void> clearFocus() async {
    state = state.copyWith(clearFocusCategory: true, clearTripPurpose: true);
    await refreshManual();
  }

  void selectPlace(String? placeId) {
    state = state.copyWith(
      selectedPlaceId: placeId,
      clearSelectedPlace: placeId == null,
    );
  }

  Future<void> _fetchRouteFeed(
    GeocodeCandidate destination,
    UserLocation origin,
    UserPreferences preferences, {
    List<RoutePoint>? routeGeometry,
    String? routeId,
  }) async {
    final reqSeq = ++_feedRequestSeq;
    final hasExisting = state.items.isNotEmpty || state.routePlan != null;
    state = state.copyWith(
      isLoading: !hasExisting,
      isRefreshing: hasExisting,
      clearError: true,
    );

    try {
      final feed = await _repository.fetchRouteRecommendations(
        originLat: origin.latitude,
        originLng: origin.longitude,
        destination: destination,
        preferences: preferences,
        focusCategory: state.focusCategory,
        tripPurpose: state.tripPurpose,
        routeGeometry: routeGeometry,
        routeId: routeId,
        excludePassed: true,
      );
      // Drop stale responses when a newer route/preference/location request is active.
      if (!mounted || reqSeq != _feedRequestSeq) return;
      // Rule 5: Never destroy the last valid route (or user-chosen alternative) on feed refresh!
      final nextRoute =
          (state.routePlan != null && state.routePlan!.hasUsableGeometry)
          ? state.routePlan
          : (feed.route ?? state.routePlan);
      state = state.copyWith(
        routePlan: nextRoute,
        items: feed.recommendations.isNotEmpty || !feed.limitedMode
            ? feed.recommendations
            : state.items,
        isLoading: false,
        isRefreshing: false,
        limitedMode: feed.limitedMode,
        limitedReason: feed.limitedReason,
        clearLimitedReason: !feed.limitedMode,
        providerUsed: feed.providerUsed,
        attribution: feed.attribution,
        lastFetchLocation: origin,
        lastFetchAt: _clock(),
      );
    } on AppException catch (error) {
      _logger.warning('Route fetch failed: ${error.code}');
      if (!mounted || reqSeq != _feedRequestSeq) return;
      // Preserve last valid route & items on failure (Rule 5 & AC-15)
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        errorMessage: error.userMessage,
      );
    } catch (_) {
      if (!mounted || reqSeq != _feedRequestSeq) return;
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        errorMessage: 'Could not update route right now.',
      );
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }
}

final destinationProvider =
    StateNotifierProvider<DestinationNotifier, DestinationState>((ref) {
      return DestinationNotifier(ref.watch(destinationRepositoryProvider));
    });

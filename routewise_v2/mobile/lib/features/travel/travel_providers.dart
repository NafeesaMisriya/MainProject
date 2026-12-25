import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_error.dart';
import '../location/location_models.dart';
import '../location/location_provider.dart';
import 'travel_models.dart';
import 'travel_repository.dart';

/// Operating mode of the RouteWise travel session.
enum SessionMode { explore, routePreview, activeNavigation }

/// Authoritative Riverpod state combining Explore recommendations, Destination
/// route preview, active journey stopovers, and selected recommendation state.
class TravelSessionState {
  const TravelSessionState({
    this.mode = SessionMode.explore,
    this.recommendations = const [],
    this.bestRecommendation,
    this.selectionOutcome = 'none',
    this.selectedPlaceId,
    this.focusCategory,
    this.dietaryFilter,
    this.previewDestination,
    this.previewStops = const [],
    this.routeAlternatives = const [],
    this.selectedRouteId,
    this.activeJourney,
    this.savedPlaceIds = const {},
    this.isLoadingRecommendations = false,
    this.isLoadingRoute = false,
    this.limitedMode = false,
    this.noticeMessage,
    this.errorMessage,
  });

  final SessionMode mode;
  final List<RecommendationItemModel> recommendations;
  final RecommendationItemModel? bestRecommendation;
  final String selectionOutcome;
  final String? selectedPlaceId;
  final String? focusCategory;
  final String? dietaryFilter;
  final PlaceModel? previewDestination;
  final List<PlaceModel> previewStops;
  final List<RouteAlternativeModel> routeAlternatives;
  final String? selectedRouteId;
  final JourneyModel? activeJourney;
  final Set<String> savedPlaceIds;
  final bool isLoadingRecommendations;
  final bool isLoadingRoute;
  final bool limitedMode;
  final String? noticeMessage;
  final String? errorMessage;

  RouteAlternativeModel? get selectedRoute {
    if (routeAlternatives.isEmpty) return null;
    if (selectedRouteId != null) {
      for (final r in routeAlternatives) {
        if (r.routeId == selectedRouteId) return r;
      }
    }
    return routeAlternatives.first;
  }

  RecommendationItemModel? get selectedRecommendation {
    final targetId = selectedPlaceId;
    if (targetId == null) return null;
    for (final rec in recommendations) {
      if (rec.place.placeId == targetId) return rec;
    }
    return null;
  }

  TravelSessionState copyWith({
    SessionMode? mode,
    List<RecommendationItemModel>? recommendations,
    RecommendationItemModel? bestRecommendation,
    bool clearBestRecommendation = false,
    String? selectionOutcome,
    String? selectedPlaceId,
    bool clearSelectedPlace = false,
    String? focusCategory,
    bool clearFocusCategory = false,
    String? dietaryFilter,
    bool clearDietaryFilter = false,
    PlaceModel? previewDestination,
    bool clearPreviewDestination = false,
    List<PlaceModel>? previewStops,
    List<RouteAlternativeModel>? routeAlternatives,
    String? selectedRouteId,
    bool clearSelectedRoute = false,
    JourneyModel? activeJourney,
    bool clearActiveJourney = false,
    Set<String>? savedPlaceIds,
    bool? isLoadingRecommendations,
    bool? isLoadingRoute,
    bool? limitedMode,
    String? noticeMessage,
    bool clearNotice = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return TravelSessionState(
      mode: mode ?? this.mode,
      recommendations: recommendations ?? this.recommendations,
      bestRecommendation: clearBestRecommendation
          ? null
          : (bestRecommendation ?? this.bestRecommendation),
      selectionOutcome: selectionOutcome ?? this.selectionOutcome,
      selectedPlaceId: clearSelectedPlace
          ? null
          : (selectedPlaceId ?? this.selectedPlaceId),
      focusCategory: clearFocusCategory
          ? null
          : (focusCategory ?? this.focusCategory),
      dietaryFilter: clearDietaryFilter
          ? null
          : (dietaryFilter ?? this.dietaryFilter),
      previewDestination: clearPreviewDestination
          ? null
          : (previewDestination ?? this.previewDestination),
      previewStops: previewStops ?? this.previewStops,
      routeAlternatives: routeAlternatives ?? this.routeAlternatives,
      selectedRouteId: clearSelectedRoute
          ? null
          : (selectedRouteId ?? this.selectedRouteId),
      activeJourney: clearActiveJourney
          ? null
          : (activeJourney ?? this.activeJourney),
      savedPlaceIds: savedPlaceIds ?? this.savedPlaceIds,
      isLoadingRecommendations:
          isLoadingRecommendations ?? this.isLoadingRecommendations,
      isLoadingRoute: isLoadingRoute ?? this.isLoadingRoute,
      limitedMode: limitedMode ?? this.limitedMode,
      noticeMessage: clearNotice ? null : (noticeMessage ?? this.noticeMessage),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Manages user preferences & onboarding state.
class PreferencesController extends AsyncNotifier<UserPreferencesModel> {
  @override
  Future<UserPreferencesModel> build() async {
    try {
      return await ref.read(travelRepositoryProvider).fetchPreferences();
    } catch (_) {
      return const UserPreferencesModel();
    }
  }

  Future<void> save(UserPreferencesModel updated) async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => ref.read(travelRepositoryProvider).updatePreferences(updated),
    );
  }
}

final preferencesProvider =
    AsyncNotifierProvider<PreferencesController, UserPreferencesModel>(
      PreferencesController.new,
    );

/// Manages the "My Interests" profile screen & privacy deletion.
class InterestsController extends AsyncNotifier<InterestProfileModel> {
  @override
  Future<InterestProfileModel> build() {
    return ref.read(travelRepositoryProvider).fetchInterestProfile();
  }

  Future<void> togglePersonalisation(bool enabled) async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => ref
          .read(travelRepositoryProvider)
          .updateInterestProfile(personalisationEnabled: enabled),
    );
  }

  Future<void> setInterestActive({
    required String category,
    String? subcategory,
    required bool active,
  }) async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => ref
          .read(travelRepositoryProvider)
          .updateInterestProfile(
            interests: [
              {
                'category': category,
                'subcategory': ?subcategory,
                'active': active,
              },
            ],
          ),
    );
  }

  Future<void> deleteData({String scope = 'all'}) async {
    await ref.read(travelRepositoryProvider).deleteInterestData(scope: scope);
    ref.invalidateSelf();
  }
}

final interestsProvider =
    AsyncNotifierProvider<InterestsController, InterestProfileModel>(
      InterestsController.new,
    );

/// Coordinates Explore discovery, Destination route preview, active journey
/// stopovers, and feedback without duplicating backend ranking logic.
class TravelSessionController extends Notifier<TravelSessionState> {
  int _recSeq = 0;

  @override
  TravelSessionState build() => const TravelSessionState();

  /// Refreshes Explore or Destination recommendations from the authoritative
  /// backend using the latest valid GPS fix and active/preview route.
  Future<void> refreshRecommendations({
    LocationFix? fixOverride,
    String? focusCategory,
    bool clearFocusCategory = false,
    String? dietaryFilter,
    bool clearDietaryFilter = false,
  }) async {
    final fix = fixOverride ?? ref.read(locationProvider).currentFix;
    if (fix == null || !fix.hasValidCoordinates) {
      return;
    }

    final effectiveFocus = clearFocusCategory
        ? null
        : (focusCategory ?? state.focusCategory);
    final effectiveDiet = clearDietaryFilter
        ? null
        : (dietaryFilter ?? state.dietaryFilter);

    final seq = ++_recSeq;
    state = state.copyWith(
      isLoadingRecommendations: true,
      focusCategory: effectiveFocus,
      clearFocusCategory: effectiveFocus == null,
      dietaryFilter: effectiveDiet,
      clearDietaryFilter: effectiveDiet == null,
      clearError: true,
    );

    final route = state.selectedRoute;
    final modeStr = switch (state.mode) {
      SessionMode.explore => 'explore',
      SessionMode.routePreview => 'destination_preview',
      SessionMode.activeNavigation => 'destination_active',
    };
    final movement = ref.read(locationProvider).movementStatus;
    final destLat =
        state.activeJourney?.originalDestination.latitude ??
        state.previewDestination?.latitude;
    final destLng =
        state.activeJourney?.originalDestination.longitude ??
        state.previewDestination?.longitude;

    try {
      final res = await ref
          .read(travelRepositoryProvider)
          .fetchRecommendations(
            latitude: fix.latitude,
            longitude: fix.longitude,
            mode: modeStr,
            movementState: movement.name,
            focusCategory: effectiveFocus,
            dietaryFilter: effectiveDiet,
            encodedPolyline: route?.encodedPolyline,
            destinationLat: destLat,
            destinationLng: destLng,
            baseRouteDistanceMeters: route?.distanceMeters,
            baseRouteDurationSeconds: route?.durationSeconds,
            localHour: DateTime.now().hour,
            headingDeg: fix.headingDegrees,
            speedMps: fix.speedMps,
            currentlySelectedPlaceId: state.selectedPlaceId,
          );
      if (seq != _recSeq) return; // Stale async response discarded

      state = state.copyWith(
        recommendations: res.recommendations,
        bestRecommendation: res.bestRecommendation,
        clearBestRecommendation: res.bestRecommendation == null,
        selectionOutcome: res.outcome,
        isLoadingRecommendations: false,
        limitedMode: res.limitedMode,
        noticeMessage: res.notice,
        clearNotice: res.notice == null,
      );
    } on ApiError catch (err) {
      if (seq != _recSeq) return;
      state = state.copyWith(
        isLoadingRecommendations: false,
        errorMessage: err.userMessage,
      );
    } catch (_) {
      if (seq != _recSeq) return;
      state = state.copyWith(
        isLoadingRecommendations: false,
        errorMessage: 'Could not load recommendations right now.',
      );
    }
  }

  /// Calculates route + alternatives via Google Routes API and enters Route
  /// Preview without auto-starting navigation.
  Future<void> previewDestination(PlaceModel destination) async {
    final fix = ref.read(locationProvider).currentFix;
    if (fix == null || !fix.hasValidCoordinates) {
      state = state.copyWith(
        errorMessage:
            'Waiting for your GPS location before calculating a route.',
      );
      return;
    }

    state = state.copyWith(
      isLoadingRoute: true,
      previewDestination: destination,
      previewStops: const [],
      clearError: true,
    );

    try {
      final routes = await ref
          .read(travelRepositoryProvider)
          .computeRoutes(
            origin: fix.point,
            destination: destination.point,
            computeAlternatives: true,
          );
      if (routes.isEmpty) {
        state = state.copyWith(
          isLoadingRoute: false,
          errorMessage: 'No driving route found to ${destination.name}.',
        );
        return;
      }
      state = state.copyWith(
        mode: SessionMode.routePreview,
        routeAlternatives: routes,
        selectedRouteId: routes.first.routeId,
        isLoadingRoute: false,
        clearSelectedPlace: true,
      );
      await refreshRecommendations(fixOverride: fix);
    } on ApiError catch (err) {
      state = state.copyWith(
        isLoadingRoute: false,
        errorMessage: err.userMessage,
      );
    }
  }

  /// Selects an alternative route polyline and immediately refreshes route-aware recommendations.
  Future<void> selectRouteAlternative(String routeId) async {
    if (state.selectedRouteId == routeId) return;
    state = state.copyWith(selectedRouteId: routeId);
    await refreshRecommendations();
  }

  /// Adds an intermediate stop while staying in Route Preview (never auto-starts navigation!).
  Future<void> addPreviewStop(PlaceModel stop) async {
    final dest = state.previewDestination;
    final fix = ref.read(locationProvider).currentFix;
    if (dest == null || fix == null) return;

    final proposedStops = [...state.previewStops, stop];
    state = state.copyWith(isLoadingRoute: true, clearError: true);
    try {
      final routes = await ref
          .read(travelRepositoryProvider)
          .computeRoutes(
            origin: fix.point,
            destination: dest.point,
            intermediates: proposedStops
                .map((s) => s.point)
                .toList(growable: false),
            computeAlternatives: false,
          );
      if (routes.isEmpty) {
        state = state.copyWith(
          isLoadingRoute: false,
          errorMessage:
              'Unable to route via ${stop.name}; previous route kept.',
        );
        return;
      }
      state = state.copyWith(
        previewStops: proposedStops,
        routeAlternatives: routes,
        selectedRouteId: routes.first.routeId,
        isLoadingRoute: false,
      );
      await refreshRecommendations(fixOverride: fix);
    } on ApiError catch (err) {
      state = state.copyWith(
        isLoadingRoute: false,
        errorMessage: err.userMessage,
      );
    }
  }

  /// Starts an active journey on the backend preserving the exact selected preview route.
  Future<void> startActiveNavigation() async {
    final dest = state.previewDestination;
    final fix = ref.read(locationProvider).currentFix;
    if (dest == null || fix == null) return;

    final chosenRoute = state.selectedRoute;
    state = state.copyWith(isLoadingRoute: true, clearError: true);
    try {
      final journey = await ref
          .read(travelRepositoryProvider)
          .startJourney(
            origin: fix.point,
            destination: dest,
            initialStops: state.previewStops,
            initialRoute: chosenRoute,
          );
      final activeRoutes = chosenRoute != null
          ? [chosenRoute]
          : (journey.route != null
                ? [journey.route!]
                : state.routeAlternatives);
      state = state.copyWith(
        mode: SessionMode.activeNavigation,
        activeJourney: journey,
        routeAlternatives: activeRoutes,
        selectedRouteId: activeRoutes.isNotEmpty
            ? activeRoutes.first.routeId
            : null,
        isLoadingRoute: false,
      );
      await refreshRecommendations(fixOverride: fix);
    } on ApiError catch (err) {
      state = state.copyWith(
        isLoadingRoute: false,
        errorMessage: err.userMessage,
      );
    }
  }

  /// Confirmed stopover addition during Active Navigation (preserves original_destination).
  Future<void> addConfirmedStopToActiveJourney(
    PlaceModel place,
    String category,
  ) async {
    final journey = state.activeJourney;
    if (journey == null) {
      if (state.mode == SessionMode.routePreview) {
        await addPreviewStop(place);
      }
      return;
    }
    final fix = ref.read(locationProvider).currentFix;
    state = state.copyWith(isLoadingRoute: true, clearError: true);
    try {
      final updated = await ref
          .read(travelRepositoryProvider)
          .addJourneyStop(
            journeyId: journey.id,
            stop: place,
            category: category,
            currentLocation: fix?.point,
          );
      state = state.copyWith(
        activeJourney: updated,
        routeAlternatives: updated.route != null
            ? [updated.route!]
            : state.routeAlternatives,
        selectedRouteId: updated.route?.routeId ?? state.selectedRouteId,
        isLoadingRoute: false,
      );
      await refreshRecommendations();
    } on ApiError catch (err) {
      state = state.copyWith(
        isLoadingRoute: false,
        errorMessage: err.userMessage,
      );
    }
  }

  Future<void> completeActiveStop(String stopId) async {
    final journey = state.activeJourney;
    if (journey == null) return;
    final fix = ref.read(locationProvider).currentFix;
    try {
      final updated = await ref
          .read(travelRepositoryProvider)
          .completeStop(
            journeyId: journey.id,
            stopId: stopId,
            currentLocation: fix?.point,
          );
      state = state.copyWith(
        activeJourney: updated,
        routeAlternatives: updated.route != null
            ? [updated.route!]
            : state.routeAlternatives,
      );
      await refreshRecommendations();
    } on ApiError catch (err) {
      state = state.copyWith(errorMessage: err.userMessage);
    }
  }

  Future<void> skipActiveStop(String stopId) async {
    final journey = state.activeJourney;
    if (journey == null) return;
    final fix = ref.read(locationProvider).currentFix;
    try {
      final updated = await ref
          .read(travelRepositoryProvider)
          .skipStop(
            journeyId: journey.id,
            stopId: stopId,
            currentLocation: fix?.point,
          );
      state = state.copyWith(
        activeJourney: updated,
        routeAlternatives: updated.route != null
            ? [updated.route!]
            : state.routeAlternatives,
      );
      await refreshRecommendations();
    } on ApiError catch (err) {
      state = state.copyWith(errorMessage: err.userMessage);
    }
  }

  Future<void> removeActiveStop(String stopId) async {
    final journey = state.activeJourney;
    if (journey == null) return;
    try {
      final updated = await ref
          .read(travelRepositoryProvider)
          .removeStop(journeyId: journey.id, stopId: stopId);
      state = state.copyWith(
        activeJourney: updated,
        routeAlternatives: updated.route != null
            ? [updated.route!]
            : state.routeAlternatives,
      );
      await refreshRecommendations();
    } on ApiError catch (err) {
      state = state.copyWith(errorMessage: err.userMessage);
    }
  }

  Future<void> exitToExplore() async {
    final journey = state.activeJourney;
    if (journey != null) {
      try {
        await ref.read(travelRepositoryProvider).clearJourney(journey.id);
      } catch (_) {}
    }
    state = state.copyWith(
      mode: SessionMode.explore,
      clearPreviewDestination: true,
      previewStops: const [],
      routeAlternatives: const [],
      clearSelectedRoute: true,
      clearActiveJourney: true,
      clearSelectedPlace: true,
      clearError: true,
    );
    await refreshRecommendations();
  }

  void selectPlace(String? placeId) {
    state = state.copyWith(
      selectedPlaceId: placeId,
      clearSelectedPlace: placeId == null,
    );
  }

  Future<void> toggleSavePlace(RecommendationItemModel rec) async {
    final pid = rec.place.placeId;
    final updated = Set<String>.from(state.savedPlaceIds);
    try {
      if (updated.contains(pid)) {
        await ref.read(travelRepositoryProvider).deleteSavedPlace(pid);
        updated.remove(pid);
      } else {
        await ref
            .read(travelRepositoryProvider)
            .savePlace(
              placeId: pid,
              label: rec.place.name,
              category: rec.canonicalCategory,
            );
        updated.add(pid);
      }
      state = state.copyWith(savedPlaceIds: updated);
    } on ApiError catch (err) {
      state = state.copyWith(errorMessage: err.userMessage);
    }
  }

  Future<void> dismissRecommendation(RecommendationItemModel rec) async {
    try {
      await ref
          .read(travelRepositoryProvider)
          .recordFeedback(
            placeId: rec.place.placeId,
            category: rec.canonicalCategory,
            subcategory: rec.canonicalSubcategory,
            feedbackType: 'not_interested',
          );
      final remaining = state.recommendations
          .where((r) => r.place.placeId != rec.place.placeId)
          .toList(growable: false);
      state = state.copyWith(
        recommendations: remaining,
        clearSelectedPlace: state.selectedPlaceId == rec.place.placeId,
      );
    } on ApiError catch (err) {
      state = state.copyWith(errorMessage: err.userMessage);
    }
  }
}

final travelSessionProvider =
    NotifierProvider<TravelSessionController, TravelSessionState>(
      TravelSessionController.new,
    );

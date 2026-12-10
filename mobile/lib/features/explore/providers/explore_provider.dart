import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/logging/app_logger.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';

/// Straight-line Haversine distance in meters for movement-threshold gating.
double haversineDistanceMeters(
  double lat1,
  double lng1,
  double lat2,
  double lng2,
) {
  const earthRadiusM = 6371000.0;
  final dLat = (lat2 - lat1) * math.pi / 180.0;
  final dLng = (lng2 - lng1) * math.pi / 180.0;
  final rLat1 = lat1 * math.pi / 180.0;
  final rLat2 = lat2 * math.pi / 180.0;
  final h =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(rLat1) *
          math.cos(rLat2) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * earthRadiusM * math.asin(math.sqrt(h));
}

/// Explicit scope distinguishing all saved-interest discovery from a temporary filter.
enum RecommendationScope { defaultAllInterests, temporaryCategoryFilter }

@immutable
class ExploreState {
  const ExploreState({
    this.items = const [],
    this.isLoading = false,
    this.isRefreshing = false,
    this.limitedMode = false,
    this.limitedReason,
    this.isOfflineFallback = false,
    this.errorMessage,
    this.providerUsed = '',
    this.attribution = '',
    this.focusCategory,
    this.tripPurpose,
    this.selectedPlaceId,
    this.savedPlaceIds = const {},
    this.dismissedPlaceIds = const {},
    this.lastFetchLocation,
    this.lastFetchAt,
    this.fetchCount = 0,
  });

  final List<RecommendationItem> items;
  final bool isLoading;
  final bool isRefreshing;
  final bool limitedMode;
  final String? limitedReason;
  final bool isOfflineFallback;
  final String? errorMessage;
  final String providerUsed;
  final String attribution;
  final String? focusCategory;
  final String? tripPurpose;
  final String? selectedPlaceId;
  final Set<String> savedPlaceIds;
  final Set<String> dismissedPlaceIds;
  final UserLocation? lastFetchLocation;
  final DateTime? lastFetchAt;
  final int fetchCount;

  bool get hasFocus => focusCategory != null || tripPurpose != null;

  RecommendationScope get scope => hasFocus
      ? RecommendationScope.temporaryCategoryFilter
      : RecommendationScope.defaultAllInterests;

  List<RecommendationItem> get visibleItems => items
      .where((it) => !dismissedPlaceIds.contains(it.place.placeId))
      .toList(growable: false);

  ExploreState copyWith({
    List<RecommendationItem>? items,
    bool? isLoading,
    bool? isRefreshing,
    bool? limitedMode,
    String? limitedReason,
    bool clearLimitedReason = false,
    bool? isOfflineFallback,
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
    Set<String>? savedPlaceIds,
    Set<String>? dismissedPlaceIds,
    UserLocation? lastFetchLocation,
    DateTime? lastFetchAt,
    int? fetchCount,
  }) {
    return ExploreState(
      items: items ?? this.items,
      isLoading: isLoading ?? this.isLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      limitedMode: limitedMode ?? this.limitedMode,
      limitedReason: clearLimitedReason
          ? null
          : (limitedReason ?? this.limitedReason),
      isOfflineFallback: isOfflineFallback ?? this.isOfflineFallback,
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
      savedPlaceIds: savedPlaceIds ?? this.savedPlaceIds,
      dismissedPlaceIds: dismissedPlaceIds ?? this.dismissedPlaceIds,
      lastFetchLocation: lastFetchLocation ?? this.lastFetchLocation,
      lastFetchAt: lastFetchAt ?? this.lastFetchAt,
      fetchCount: fetchCount ?? this.fetchCount,
    );
  }
}

class ExploreNotifier extends StateNotifier<ExploreState> {
  ExploreNotifier(
    this._repository, {
    DateTime Function()? clock,
    this.movementThresholdMeters = 250.0,
    this.refreshCooldown = const Duration(seconds: 90),
  }) : _clock = clock ?? DateTime.now,
       super(const ExploreState());

  final RecommendationRepository _repository;
  final DateTime Function() _clock;
  final double movementThresholdMeters;
  final Duration refreshCooldown;
  static const _logger = AppLogger('Explore');

  UserLocation? _latestLocation;
  UserPreferences _latestPreferences = UserPreferences.defaults();
  int _requestSeq = 0;

  /// Proactive trigger: fetches immediately on first valid fix, then only when
  /// both movement threshold (>= 250m) and cooldown (>= 90s) are satisfied.
  Future<void> onLocationUpdate(
    UserLocation location,
    UserPreferences preferences,
  ) async {
    if (!location.isValidCoordinate) return;
    _latestLocation = location;
    _latestPreferences = preferences;

    final lastLoc = state.lastFetchLocation;
    final lastTime = state.lastFetchAt;
    if (lastLoc == null || lastTime == null) {
      await _fetchFeed(location, preferences);
      return;
    }

    final movedMeters = haversineDistanceMeters(
      lastLoc.latitude,
      lastLoc.longitude,
      location.latitude,
      location.longitude,
    );
    final elapsed = _clock().difference(lastTime);
    if (movedMeters >= movementThresholdMeters && elapsed >= refreshCooldown) {
      _logger.info(
        'Movement threshold reached (${movedMeters.round()}m); refreshing Explore feed.',
      );
      await _fetchFeed(location, preferences);
    }
  }

  Future<void> onPreferencesChanged(UserPreferences preferences) async {
    _latestPreferences = preferences;
    final loc = _latestLocation;
    if (loc != null) {
      await _fetchFeed(loc, preferences);
    }
  }

  Future<void> refreshManual() async {
    final loc = _latestLocation;
    if (loc == null) return;
    await _fetchFeed(loc, _latestPreferences);
  }

  Future<void> applyFocusCategory(String? category) async {
    state = state.copyWith(
      focusCategory: category,
      clearFocusCategory: category == null,
      clearTripPurpose: true,
    );
    final loc = _latestLocation;
    if (loc != null) {
      await _fetchFeed(loc, _latestPreferences);
    }
  }

  Future<void> applyTripPurpose(String? purpose) async {
    state = state.copyWith(
      tripPurpose: purpose,
      clearTripPurpose: purpose == null,
      clearFocusCategory: true,
    );
    final loc = _latestLocation;
    if (loc != null) {
      await _fetchFeed(loc, _latestPreferences);
    }
  }

  Future<void> clearFocus() async {
    state = state.copyWith(clearFocusCategory: true, clearTripPurpose: true);
    final loc = _latestLocation;
    if (loc != null) {
      await _fetchFeed(loc, _latestPreferences);
    }
  }

  Future<void> loadMore() async {
    final loc = _latestLocation;
    if (loc == null || state.isRefreshing) return;
    final shownIds = state.items.map((e) => e.place.placeId).toList();
    await _fetchFeed(
      loc,
      _latestPreferences,
      isMore: true,
      previouslyShownIds: shownIds,
    );
  }

  void selectPlace(String? placeId) {
    state = state.copyWith(
      selectedPlaceId: placeId,
      clearSelectedPlace: placeId == null,
    );
  }

  Future<void> savePlace(
    CanonicalPlace place, {
    String collection = 'saved',
  }) async {
    final updated = Set<String>.from(state.savedPlaceIds)..add(place.placeId);
    state = state.copyWith(savedPlaceIds: updated);
    await _repository.recordFeedback(
      place: place,
      action: collection == 'visited' ? 'visited' : 'saved',
      collection: collection,
    );
  }

  Future<void> dismissPlace(CanonicalPlace place) async {
    final updated = Set<String>.from(state.dismissedPlaceIds)
      ..add(place.placeId);
    state = state.copyWith(
      dismissedPlaceIds: updated,
      clearSelectedPlace: state.selectedPlaceId == place.placeId,
    );
    await _repository.recordFeedback(place: place, action: 'dismissed');
  }

  Future<void> clearDismissed() async {
    state = state.copyWith(dismissedPlaceIds: const {});
    await _repository.clearDismissed();
    await refreshManual();
  }

  Future<void> _fetchFeed(
    UserLocation location,
    UserPreferences preferences, {
    bool isMore = false,
    List<String> previouslyShownIds = const [],
  }) async {
    if (!location.isValidCoordinate) return;
    final reqSeq = ++_requestSeq;
    final hasExisting = state.items.isNotEmpty;
    state = state.copyWith(
      isLoading: !hasExisting,
      isRefreshing: hasExisting,
      clearError: true,
    );

    try {
      final feed = await _repository.fetchExplore(
        latitude: location.latitude,
        longitude: location.longitude,
        preferences: preferences,
        focusCategory: state.focusCategory,
        tripPurpose: state.tripPurpose,
        previouslyShownIds: previouslyShownIds,
        isMore: isMore,
      );
      // Drop stale responses when a newer location/preference/filter request was issued.
      if (!mounted || reqSeq != _requestSeq) return;

      // Preserve last-known-good or cached items when backend returns an empty
      // limited-mode (e.g. user_quota) response instead of wiping the feed.
      List<RecommendationItem> mergedItems;
      var usedCachedFallback = false;
      if (feed.limitedMode && feed.recommendations.isEmpty) {
        if (state.items.isNotEmpty) {
          mergedItems = state.items;
          usedCachedFallback = true;
        } else {
          final cached = await _repository.loadLastGoodFeed();
          if (!mounted || reqSeq != _requestSeq) return;
          if (cached != null && cached.recommendations.isNotEmpty) {
            mergedItems = cached.recommendations;
            usedCachedFallback = true;
          } else {
            mergedItems = const [];
          }
        }
      } else {
        mergedItems = isMore
            ? _mergeWithoutDuplicates(state.items, feed.recommendations)
            : feed.recommendations;
      }

      state = state.copyWith(
        items: mergedItems,
        isLoading: false,
        isRefreshing: false,
        limitedMode: feed.limitedMode,
        limitedReason: feed.limitedReason,
        clearLimitedReason: !feed.limitedMode,
        isOfflineFallback: usedCachedFallback && state.isOfflineFallback,
        clearError: true,
        providerUsed: feed.providerUsed,
        attribution: feed.attribution,
        lastFetchLocation: location,
        lastFetchAt: _clock(),
        fetchCount: state.fetchCount + 1,
      );
    } on AppException catch (error) {
      _logger.warning('Explore fetch failed: ${error.code}');
      if (!mounted || reqSeq != _requestSeq) return;
      await _applyOfflineFallback(error.userMessage);
    } catch (_) {
      if (!mounted || reqSeq != _requestSeq) return;
      await _applyOfflineFallback('Could not refresh recommendations.');
    }
  }

  Future<void> _applyOfflineFallback(String message) async {
    if (state.items.isNotEmpty) {
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        isOfflineFallback: true,
        errorMessage: message,
      );
      return;
    }
    final cached = await _repository.loadLastGoodFeed();
    if (!mounted) return;
    if (cached != null && cached.recommendations.isNotEmpty) {
      state = state.copyWith(
        items: cached.recommendations,
        isLoading: false,
        isRefreshing: false,
        isOfflineFallback: true,
        providerUsed: cached.providerUsed,
        attribution: cached.attribution,
        errorMessage: message,
      );
    } else {
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        isOfflineFallback: false,
        errorMessage: message,
      );
    }
  }

  static List<RecommendationItem> _mergeWithoutDuplicates(
    List<RecommendationItem> current,
    List<RecommendationItem> incoming,
  ) {
    final seen = current.map((e) => e.place.placeId).toSet();
    final combined = List<RecommendationItem>.from(current);
    for (final item in incoming) {
      if (seen.add(item.place.placeId)) {
        combined.add(item);
      }
    }
    return combined;
  }
}

final exploreProvider = StateNotifierProvider<ExploreNotifier, ExploreState>((
  ref,
) {
  return ExploreNotifier(ref.watch(recommendationRepositoryProvider));
});

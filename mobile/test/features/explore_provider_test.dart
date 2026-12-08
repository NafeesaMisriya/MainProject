import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';

class FakeRecommendationRepository extends RecommendationRepository {
  FakeRecommendationRepository(this._onFetch) : super(Dio());

  final Future<RecommendationFeed> Function({
    required double latitude,
    required double longitude,
    String? focusCategory,
    String? tripPurpose,
    bool isMore,
  })
  _onFetch;

  int fetchCalls = 0;
  final List<String> recordedActions = [];

  @override
  Future<RecommendationFeed> fetchExplore({
    required double latitude,
    required double longitude,
    required UserPreferences preferences,
    String? focusCategory,
    String? tripPurpose,
    String? contextPreset,
    List<String> previouslyShownIds = const [],
    int limit = 15,
    bool isMore = false,
  }) {
    fetchCalls++;
    return _onFetch(
      latitude: latitude,
      longitude: longitude,
      focusCategory: focusCategory,
      tripPurpose: tripPurpose,
      isMore: isMore,
    );
  }

  @override
  Future<void> recordFeedback({
    required CanonicalPlace place,
    required String action,
    String collection = 'saved',
  }) async {
    recordedActions.add('$action:${place.placeId}');
  }
}

RecommendationItem _sampleItem(String id, String name, String cat) {
  return RecommendationItem(
    place: CanonicalPlace(
      placeId: id,
      provider: 'geoapify',
      name: name,
      category: cat,
      latitude: 10.06,
      longitude: 76.62,
      distanceMeters: 450.0,
      attribution: 'Powered by Geoapify | © OpenStreetMap contributors',
    ),
    score: 0.84,
    reasons: const [
      'Matches your cafe preference',
      '~450 m away (straight-line)',
    ],
  );
}

void main() {
  test('proactively fetches on first location and respects movement threshold + cooldown', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    var now = DateTime.utc(2026, 12, 9, 10, 0);
    final repo = FakeRecommendationRepository(
      ({
        required double latitude,
        required double longitude,
        String? focusCategory,
        String? tripPurpose,
        bool isMore = false,
      }) async => RecommendationFeed(
        mode: 'explore',
        generatedAt: now,
        recommendations: [_sampleItem('p1', 'Riverside Cafe', 'cafe')],
        limitedMode: false,
        providerUsed: 'geoapify',
        attribution: 'Powered by Geoapify | © OpenStreetMap contributors',
      ),
    );

    final notifier = ExploreNotifier(repo, clock: () => now);
    final prefs = UserPreferences.defaults();
    final start = UserLocation(
      latitude: 10.06,
      longitude: 76.62,
      accuracyMeters: 15,
      timestamp: now,
    );

    // First fix -> immediate proactive fetch (AC-01 / AC-24)
    await notifier.onLocationUpdate(start, prefs);
    expect(repo.fetchCalls, 1);
    expect(notifier.state.visibleItems.length, 1);

    // Small move (<250m) -> no upstream refresh (AC-05)
    now = now.add(const Duration(seconds: 120));
    await notifier.onLocationUpdate(
      UserLocation(
        latitude: 10.0605,
        longitude: 76.6205,
        accuracyMeters: 15,
        timestamp: now,
      ),
      prefs,
    );
    expect(repo.fetchCalls, 1);

    // Large move (>=250m) after cooldown (>=90s) -> refreshes!
    await notifier.onLocationUpdate(
      UserLocation(
        latitude: 10.065,
        longitude: 76.625,
        accuracyMeters: 15,
        timestamp: now,
      ),
      prefs,
    );
    expect(repo.fetchCalls, 2);

    // Save & dismiss update state cleanly
    final place = notifier.state.visibleItems.first.place;
    await notifier.savePlace(place);
    expect(notifier.state.savedPlaceIds.contains('p1'), isTrue);
    await notifier.dismissPlace(place);
    expect(notifier.state.visibleItems, isEmpty);
    expect(repo.recordedActions, ['saved:p1', 'dismissed:p1']);
    notifier.dispose();
  });

  test('keeps last-good feed visible on offline/API error (AC-15)', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    var fail = false;
    final repo = FakeRecommendationRepository(({
      required double latitude,
      required double longitude,
      String? focusCategory,
      String? tripPurpose,
      bool isMore = false,
    }) async {
      if (fail) {
        throw const NetworkException(userMessage: 'No internet connection.');
      }
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: [_sampleItem('p1', 'Town Cafe', 'cafe')],
        limitedMode: false,
        providerUsed: 'geoapify',
        attribution: 'Powered by Geoapify',
      );
    });

    final notifier = ExploreNotifier(repo);
    await notifier.onLocationUpdate(
      UserLocation(
        latitude: 10.06,
        longitude: 76.62,
        accuracyMeters: 10,
        timestamp: DateTime.now(),
      ),
      UserPreferences.defaults(),
    );
    expect(notifier.state.visibleItems.length, 1);

    fail = true;
    await notifier.refreshManual();
    expect(notifier.state.visibleItems.length, 1);
    expect(notifier.state.isOfflineFallback, isTrue);
    notifier.dispose();
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/location/location_service.dart';
import 'package:routewise/core/navigation/navigation_handoff_service.dart';
import 'package:routewise/core/voice/voice_services.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/journey_repository.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';
import 'package:routewise/features/location/providers/location_provider.dart';
import 'package:routewise/features/preferences/providers/preferences_provider.dart';
import 'package:routewise/features/voice/providers/voice_provider.dart';

import 'explore_provider_test.dart';
import 'journey_provider_test.dart';
import 'location_provider_test.dart';
import 'voice_provider_test.dart';

void main() {
  test('AC-08, AC-16, AC-18, AC-20: Tell me about second one, voice alerts off silences TTS, low-confidence executes no action, and voice/touch share ExploreNotifier', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final fakeEngine = FakeVoiceEngineService();
    final fakeLocation = FakeLocationService(
      currentFix: UserLocation(
        latitude: 10.06,
        longitude: 76.62,
        accuracyMeters: 10.0,
        timestamp: DateTime.now(),
      ),
    );
    String? lastCategoryRequested;
    final fakeExploreRepo = FakeRecommendationRepository(({
      required double latitude,
      required double longitude,
      String? focusCategory,
      String? tripPurpose,
      bool isMore = false,
    }) async {
      lastCategoryRequested = focusCategory;
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: const [
          RecommendationItem(
            place: CanonicalPlace(
              placeId: 'p1',
              provider: 'local_fixture',
              name: 'First Tea Stall',
              category: 'cafe',
              latitude: 10.061,
              longitude: 76.621,
              distanceMeters: 200.0,
              attribution: 'Synthetic',
            ),
            score: 0.90,
            reasons: ['Matches your cafe preference'],
          ),
          RecommendationItem(
            place: CanonicalPlace(
              placeId: 'p2',
              provider: 'local_fixture',
              name: 'Second Spice Bistro',
              category: 'restaurant',
              latitude: 10.062,
              longitude: 76.622,
              distanceMeters: 450.0,
              attribution: 'Synthetic',
            ),
            score: 0.84,
            reasons: ['Popular local meal stop'],
          ),
        ],
        limitedMode: false,
        providerUsed: 'local_fixture',
        attribution: 'Synthetic',
      );
    });

    final container = ProviderContainer(
      overrides: [
        voiceEngineServiceProvider.overrideWithValue(fakeEngine),
        locationServiceProvider.overrideWithValue(fakeLocation),
        recommendationRepositoryProvider.overrideWithValue(fakeExploreRepo),
        journeyRepositoryProvider.overrideWithValue(FakeJourneyRepository()),
        navigationHandoffServiceProvider.overrideWithValue(
          FakeNavigationHandoffService(),
        ),
      ],
    );
    addTearDown(container.dispose);

    await container.read(locationProvider.notifier).initialize();
    final loc = container.read(locationProvider).location!;
    await container
        .read(exploreProvider.notifier)
        .onLocationUpdate(loc, UserPreferences.defaults());

    final voice = container.read(voiceProvider.notifier);

    // AC-08: "Tell me about the second one" resolves index 1 accurately
    await voice.submitUtterance('Tell me about the second one');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Second Spice Bistro'),
    );
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Popular local meal stop'),
    );

    // AC-18: Low-confidence transcript executes NO action
    lastCategoryRequested = null;
    await voice.submitUtterance('Find fuel stations', confidence: 0.25);
    expect(lastCategoryRequested, isNull);
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('repeat'),
    );

    // AC-20: Voice category request calls the SAME ExploreNotifier service as touch
    await voice.submitUtterance('Find fuel stations', confidence: 0.95);
    expect(lastCategoryRequested, 'fuel');
    expect(container.read(exploreProvider).focusCategory, 'fuel');

    // AC-16: Voice alerts off -> NO TTS spoken alerts
    fakeEngine.spokenTexts.clear();
    await container
        .read(preferencesProvider.notifier)
        .updatePreferences(
          UserPreferences.defaults().copyWith(voiceAlertsEnabled: false),
        );
    await voice.submitUtterance('Find cafes', confidence: 0.95);
    expect(fakeEngine.spokenTexts, isEmpty);
  });

  test('AC-21 & AC-22: preference change triggers refresh and Show more avoids repetition via previouslyShownIds', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    var callCount = 0;
    final fakeExploreRepo = FakeRecommendationRepository(({
      required double latitude,
      required double longitude,
      String? focusCategory,
      String? tripPurpose,
      bool isMore = false,
    }) async {
      callCount += 1;
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: [
          RecommendationItem(
            place: CanonicalPlace(
              placeId: isMore ? 'p-new-$callCount' : 'p-init-$callCount',
              provider: 'local_fixture',
              name: isMore ? 'New Place $callCount' : 'Initial Place',
              category: 'cafe',
              latitude: 10.061,
              longitude: 76.621,
              distanceMeters: 250.0,
              attribution: 'Synthetic',
            ),
            score: 0.85,
            reasons: const ['Matches preferences'],
          ),
        ],
        limitedMode: false,
        providerUsed: 'local_fixture',
        attribution: 'Synthetic',
      );
    });

    final notifier = ExploreNotifier(fakeExploreRepo);
    addTearDown(notifier.dispose);

    final loc = UserLocation(
      latitude: 10.06,
      longitude: 76.62,
      accuracyMeters: 10.0,
      timestamp: DateTime.now(),
    );

    await notifier.onLocationUpdate(loc, UserPreferences.defaults());
    expect(callCount, 1);

    // AC-21: Changing preferences refreshes the feed
    await notifier.onPreferencesChanged(
      UserPreferences.defaults().copyWith(categories: const ['fuel']),
    );
    expect(callCount, 2);

    // AC-22: Show more appends distinct results
    await notifier.loadMore();
    expect(callCount, 3);
    expect(notifier.state.items.map((e) => e.place.placeId).toSet().length, 2);
  });
}

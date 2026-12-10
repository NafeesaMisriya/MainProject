import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/location/location_service.dart';
import 'package:routewise/core/navigation/navigation_handoff_service.dart';
import 'package:routewise/core/voice/voice_services.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/journey_repository.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';
import 'package:routewise/features/location/providers/location_provider.dart';
import 'package:routewise/features/voice/domain/voice_intent_parser.dart';
import 'package:routewise/features/voice/providers/voice_provider.dart';

import 'destination_provider_test.dart';
import 'explore_provider_test.dart';
import 'journey_provider_test.dart';
import 'location_provider_test.dart';
import 'voice_provider_test.dart';

void main() {
  test('ExploreNotifier rejects invalid GPS and prevents stale concurrent response from overwriting newer results', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final firstCompleter = Completer<RecommendationFeed>();
    var callCount = 0;
    final repo = FakeRecommendationRepository(({
      required double latitude,
      required double longitude,
      String? focusCategory,
      String? tripPurpose,
      bool isMore = false,
    }) async {
      callCount += 1;
      if (callCount == 1) {
        return firstCompleter.future;
      }
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: const [
          RecommendationItem(
            place: CanonicalPlace(
              placeId: 'new-place',
              provider: 'geoapify',
              name: 'Fresh Veg Kitchen',
              category: 'restaurant',
              latitude: 10.07,
              longitude: 76.63,
              distanceMeters: 150.0,
              attribution: 'Geoapify',
            ),
            score: 0.92,
            reasons: ['Matches your restaurant preference'],
          ),
        ],
        limitedMode: false,
        providerUsed: 'geoapify',
        attribution: 'Geoapify',
      );
    });

    final notifier = ExploreNotifier(repo);
    addTearDown(notifier.dispose);

    // Invalid coordinates must never trigger a fetch.
    await notifier.onLocationUpdate(
      UserLocation(
        latitude: double.nan,
        longitude: 76.62,
        accuracyMeters: 10.0,
        timestamp: DateTime.now(),
      ),
      UserPreferences.defaults(),
    );
    expect(callCount, 0);

    final loc1 = UserLocation(
      latitude: 10.06,
      longitude: 76.62,
      accuracyMeters: 10.0,
      timestamp: DateTime.now(),
    );
    final slowFirst = notifier.onLocationUpdate(
      loc1,
      UserPreferences.defaults(),
    );
    // Newer preference change fires while first request is still in-flight.
    await notifier.onPreferencesChanged(
      UserPreferences.defaults().copyWith(categories: const ['restaurant']),
    );
    expect(notifier.state.items.first.place.placeId, 'new-place');

    // Now slow first request completes with stale data -> MUST be ignored!
    firstCompleter.complete(
      RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: const [
          RecommendationItem(
            place: CanonicalPlace(
              placeId: 'stale-place',
              provider: 'geoapify',
              name: 'Stale Cafe',
              category: 'cafe',
              latitude: 10.06,
              longitude: 76.62,
              distanceMeters: 200.0,
              attribution: 'Geoapify',
            ),
            score: 0.8,
            reasons: ['Old'],
          ),
        ],
        limitedMode: false,
        providerUsed: 'geoapify',
        attribution: 'Geoapify',
      ),
    );
    await slowFirst;
    expect(notifier.state.items.first.place.placeId, 'new-place');
  });

  test('Switching route alternative immediately refreshes corridor recommendations using selected route geometry', () async {
    final fetchedRouteIds = <String?>[];
    const routeA = RoutePlan(
      routeId: 'ors-0',
      label: 'Fastest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.06, longitude: 76.62),
        RoutePoint(latitude: 9.98, longitude: 76.30),
      ],
      distanceMeters: 50000.0,
      durationSeconds: 3000.0,
      steps: [],
      attribution: 'ORS',
    );
    const routeB = RoutePlan(
      routeId: 'ors-1',
      label: 'Shortest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.06, longitude: 76.62),
        RoutePoint(latitude: 10.05, longitude: 76.44),
        RoutePoint(latitude: 9.98, longitude: 76.30),
      ],
      distanceMeters: 48000.0,
      durationSeconds: 3200.0,
      steps: [],
      attribution: 'ORS',
    );

    final repo = _GeometryCapturingDestRepo(
      onRouteFetch: (routeId, geom) async {
        fetchedRouteIds.add(routeId);
        return RecommendationFeed(
          mode: 'destination',
          generatedAt: DateTime.now().toUtc(),
          recommendations: [
            RecommendationItem(
              place: CanonicalPlace(
                placeId: routeId == 'ors-1' ? 'northern-stop' : 'southern-stop',
                provider: 'geoapify',
                name: routeId == 'ors-1' ? 'Northern Diner' : 'Southern Cafe',
                category: 'restaurant',
                latitude: 10.05,
                longitude: 76.44,
                distanceMeters: 12000.0,
                attribution: 'Geoapify',
              ),
              score: 0.9,
              reasons: const ['Along selected route'],
              detourMinutes: 2.0,
              detourDistanceMeters: 500.0,
            ),
          ],
          limitedMode: false,
          providerUsed: 'ors+geoapify',
          attribution: 'ORS',
          route: routeId == 'ors-1' ? routeB : routeA,
        );
      },
      alternatives: const [routeA, routeB],
    );

    final notifier = DestinationNotifier(repo);
    addTearDown(notifier.dispose);

    await notifier.setDestination(
      const GeocodeCandidate(
        placeId: 'dest-kochi',
        provider: 'geoapify',
        name: 'Kochi',
        location: RoutePoint(latitude: 9.98, longitude: 76.30),
        attribution: 'Geoapify',
      ),
      UserLocation(
        latitude: 10.06,
        longitude: 76.62,
        accuracyMeters: 10.0,
        timestamp: DateTime.now(),
      ),
      UserPreferences.defaults(),
    );
    expect(notifier.state.items.first.place.placeId, 'southern-stop');

    // Switch to alternative route B -> immediately refreshes recommendations against routeB!
    notifier.selectAlternative(routeB);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(fetchedRouteIds, contains('ors-1'));
    expect(notifier.state.items.first.place.placeId, 'northern-stop');
  });

  test('Siri-like voice agent: unified recommendation query, detour follow-up, nearest petrol pump, inactivity pause, and Goodbye ends session', () async {
    const parser = VoiceIntentParser();
    final petrol = parser.parse('Find the nearest petrol pump');
    expect(petrol.type, VoiceIntentType.findCategory);
    expect(petrol.category, 'fuel');
    expect(
      parser.parse("What's interesting nearby?").type,
      VoiceIntentType.recommendGeneral,
    );
    expect(
      parser.parse('How much detour will that take?').type,
      VoiceIntentType.askDetourOrDistance,
    );
    expect(
      parser.parse('What about the second one?').type,
      VoiceIntentType.whyPlace,
    );
    expect(parser.parse('Goodbye').type, VoiceIntentType.endSession);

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
    final fakeExploreRepo = FakeRecommendationRepository(({
      required double latitude,
      required double longitude,
      String? focusCategory,
      String? tripPurpose,
      bool isMore = false,
    }) async {
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: const [
          RecommendationItem(
            place: CanonicalPlace(
              placeId: 'p-veg-1',
              provider: 'geoapify',
              name: 'Green Leaf Veg',
              category: 'restaurant',
              latitude: 10.061,
              longitude: 76.621,
              distanceMeters: 220.0,
              attribution: 'Geoapify',
            ),
            score: 0.94,
            reasons: ['Matches your restaurant preference'],
            detourMinutes: 2.0,
            detourDistanceMeters: 450.0,
          ),
        ],
        limitedMode: false,
        providerUsed: 'geoapify',
        attribution: 'Geoapify',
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
        voiceProvider.overrideWith(
          (ref) => VoiceNotifier(
            ref,
            fakeEngine,
            autoResumeDelay: const Duration(milliseconds: 10),
          ),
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
    await voice.beginVoiceInputSession();

    // 1. Unified recommendation query speaks the exact same Explore result with details
    await voice.submitUtterance("What's interesting nearby?");
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Green Leaf Veg'),
    );
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.speaking,
    );

    // 2. Follow-up detour question uses conversation context (lastMentionedPlaceId)
    await voice.submitUtterance('How much detour will that take?');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('+2 min'),
    );

    // 3. Two consecutive silence timeouts pause the session gracefully
    fakeEngine.onSttError?.call('No speech detected.', isTimeout: true);
    expect(container.read(voiceProvider).inputStatus, VoiceInputStatus.timeout);
    fakeEngine.onSttError?.call('No speech detected.', isTimeout: true);
    expect(container.read(voiceProvider).inputStatus, VoiceInputStatus.paused);

    // 4. "Goodbye" ends the continuous session and prevents auto-resume
    await voice.retryListening();
    final startsBeforeBye = fakeEngine.startListeningCalls;
    await voice.submitUtterance('Goodbye');
    expect(container.read(voiceProvider).isSessionOpen, isFalse);
    fakeEngine.onTtsStateChanged?.call(false);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(fakeEngine.startListeningCalls, startsBeforeBye);
  });
}

class _GeometryCapturingDestRepo extends FakeDestinationRepository {
  _GeometryCapturingDestRepo({
    required this.onRouteFetch,
    required this.alternatives,
  });

  final Future<RecommendationFeed> Function(
    String? routeId,
    List<RoutePoint>? geom,
  )
  onRouteFetch;
  final List<RoutePlan> alternatives;

  @override
  Future<RecommendationFeed> fetchRouteRecommendations({
    required double originLat,
    required double originLng,
    required GeocodeCandidate destination,
    required UserPreferences preferences,
    String? focusCategory,
    String? tripPurpose,
    int maxDetourMinutes = 15,
    int limit = 15,
    List<String> previouslyShownIds = const [],
    List<RoutePoint>? routeGeometry,
    String? routeId,
    bool excludePassed = true,
  }) {
    return onRouteFetch(routeId, routeGeometry);
  }

  @override
  Future<RouteAlternativesResult> fetchRouteAlternatives({
    required double originLat,
    required double originLng,
    required GeocodeCandidate destination,
    List<RoutePoint> intermediates = const [],
    RouteOptionsModel options = const RouteOptionsModel(),
  }) async {
    return RouteAlternativesResult(
      selectedRoute: alternatives.first,
      alternatives: alternatives,
      limitedMode: false,
      providerUsed: 'ors',
      attribution: 'ORS',
    );
  }
}

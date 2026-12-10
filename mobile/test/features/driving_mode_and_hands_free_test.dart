import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/app/app.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/location/location_service.dart';
import 'package:routewise/core/navigation/navigation_handoff_service.dart';
import 'package:routewise/core/voice/voice_services.dart';
import 'package:routewise/data/models/health_status.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/destination_repository.dart';
import 'package:routewise/data/repositories/health_repository.dart';
import 'package:routewise/data/repositories/journey_repository.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';
import 'package:routewise/features/location/providers/location_provider.dart';
import 'package:routewise/features/voice/providers/voice_provider.dart';

import 'destination_provider_test.dart';
import 'explore_provider_test.dart';
import 'journey_provider_test.dart';
import 'location_provider_test.dart';
import 'voice_provider_test.dart';

class _OkHealthRepo extends HealthRepository {
  _OkHealthRepo() : super(Dio());

  @override
  Future<HealthStatus> fetchHealth() async => const HealthStatus(
    status: 'ok',
    app: 'RouteWise',
    version: '0.1.0',
    environment: 'development',
    database: 'ok',
    providers: <String, ProviderHealthInfo>{},
    flags: <String, bool>{},
  );
}

void main() {
  testWidgets(
    'Phase 1 & 2 Driving Mode: hides route alternatives & Explore panel while driving, shows 1-3 compact pills, restores normal UI on exit',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'routewise_onboarding_completed': true,
      });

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
                placeId: 'e1',
                provider: 'geoapify',
                name: 'Explore Cafe',
                category: 'cafe',
                latitude: 10.061,
                longitude: 76.621,
                distanceMeters: 200,
                attribution: 'Geoapify',
              ),
              score: 0.9,
              reasons: ['Matches your cafe preference'],
            ),
          ],
          limitedMode: false,
          providerUsed: 'geoapify',
          attribution: 'Geoapify',
        );
      });

      const primaryRoute = RoutePlan(
        routeId: 'ors-0',
        label: 'Fastest',
        provider: 'ors',
        geometryPoints: [
          RoutePoint(latitude: 10.06, longitude: 76.62),
          RoutePoint(latitude: 10.09, longitude: 77.06),
        ],
        distanceMeters: 52000,
        durationSeconds: 3100,
        steps: [
          RouteStep(
            instruction: 'Continue east on NH 85',
            distanceMeters: 800,
            durationSeconds: 60,
          ),
        ],
        attribution: '© openrouteservice by HeiGIT',
      );
      const altRoute = RoutePlan(
        routeId: 'ors-1',
        label: 'Shortest',
        provider: 'ors',
        geometryPoints: [
          RoutePoint(latitude: 10.06, longitude: 76.62),
          RoutePoint(latitude: 10.08, longitude: 76.84),
          RoutePoint(latitude: 10.09, longitude: 77.06),
        ],
        distanceMeters: 48500,
        durationSeconds: 3400,
        steps: [],
        attribution: '© openrouteservice by HeiGIT',
      );

      final fakeDestRepo = FakeDestinationRepository(
        onSearch: (q) async => const [
          GeocodeCandidate(
            placeId: 'dest:munnar',
            provider: 'geoapify',
            name: 'Munnar Town',
            location: RoutePoint(latitude: 10.09, longitude: 77.06),
            attribution: 'Geoapify',
          ),
        ],
        onFetchAlternatives:
            ({
              required double originLat,
              required double originLng,
              required GeocodeCandidate destination,
              required RouteOptionsModel options,
            }) async => const RouteAlternativesResult(
              alternatives: [primaryRoute, altRoute],
              providerUsed: 'ors',
              attribution: '© openrouteservice by HeiGIT',
            ),
        onFetchRoute:
            ({
              required double originLat,
              required double originLng,
              required GeocodeCandidate destination,
              String? focusCategory,
              String? tripPurpose,
            }) async {
              return RecommendationFeed(
                mode: 'destination',
                generatedAt: DateTime.now().toUtc(),
                recommendations: const [
                  RecommendationItem(
                    place: CanonicalPlace(
                      placeId: 'd1',
                      provider: 'geoapify',
                      name: 'Hilltop Coffee',
                      category: 'cafe',
                      latitude: 10.065,
                      longitude: 76.64,
                      distanceMeters: 420,
                      attribution: 'Geoapify',
                    ),
                    score: 0.92,
                    reasons: ['Matches your cafe preference'],
                  ),
                  RecommendationItem(
                    place: CanonicalPlace(
                      placeId: 'd2',
                      provider: 'geoapify',
                      name: 'Valley Fuel',
                      category: 'fuel',
                      latitude: 10.068,
                      longitude: 76.65,
                      distanceMeters: 800,
                      attribution: 'Geoapify',
                    ),
                    score: 0.88,
                    reasons: ['Matches your fuel preference'],
                  ),
                  RecommendationItem(
                    place: CanonicalPlace(
                      placeId: 'd3',
                      provider: 'geoapify',
                      name: 'Spice Kitchen',
                      category: 'restaurant',
                      latitude: 10.070,
                      longitude: 76.66,
                      distanceMeters: 1100,
                      attribution: 'Geoapify',
                    ),
                    score: 0.85,
                    reasons: ['Matches your restaurant preference'],
                  ),
                  RecommendationItem(
                    place: CanonicalPlace(
                      placeId: 'd4',
                      provider: 'geoapify',
                      name: 'Fourth Place Hidden',
                      category: 'cafe',
                      latitude: 10.072,
                      longitude: 76.67,
                      distanceMeters: 1500,
                      attribution: 'Geoapify',
                    ),
                    score: 0.75,
                    reasons: ['Matches your cafe preference'],
                  ),
                ],
                route: primaryRoute,
                limitedMode: false,
                providerUsed: 'geoapify',
                attribution: 'Geoapify',
              );
            },
      );

      final fakeJourneyRepo = FakeJourneyRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthRepositoryProvider.overrideWithValue(_OkHealthRepo()),
            locationServiceProvider.overrideWithValue(fakeLocation),
            recommendationRepositoryProvider.overrideWithValue(fakeExploreRepo),
            destinationRepositoryProvider.overrideWithValue(fakeDestRepo),
            journeyRepositoryProvider.overrideWithValue(fakeJourneyRepo),
            navigationHandoffServiceProvider.overrideWithValue(
              FakeNavigationHandoffService(),
            ),
            voiceEngineServiceProvider.overrideWithValue(fakeEngine),
          ],
          child: RouteWiseApp(
            mapBuilder: (context, styleUrl, onStyleLoaded) => const ColoredBox(
              key: Key('stub_map_canvas'),
              color: Colors.teal,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Explore mode: ExploreBottomPanel is visible, DrivingRecommendationStrip is hidden
      expect(find.byKey(const Key('explore_bottom_panel')), findsOneWidget);
      expect(
        find.byKey(const Key('driving_recommendation_strip')),
        findsNothing,
      );

      // Search & select destination -> Route Preview shows alternatives + Start navigation
      await tester.enterText(
        find.byKey(const Key('destination_search_input')),
        'Munnar',
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Munnar Town').first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('start_navigation_button')), findsOneWidget);
      expect(find.byKey(const Key('explore_bottom_panel')), findsOneWidget);

      // Start navigation -> Dedicated Driving Mode!
      await tester.tap(find.byKey(const Key('start_navigation_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('journey_guidance_banner')), findsOneWidget);
      expect(find.byKey(const Key('navigation_bottom_bar')), findsOneWidget);
      // Hidden in Driving Mode: route alternatives, Fastest/Shortest/Easiest, External Maps, Explore panel
      expect(find.byKey(const Key('route_pref_fastest')), findsNothing);
      expect(find.byKey(const Key('route_alt_ors-1')), findsNothing);
      expect(
        find.byKey(const Key('open_leg_in_google_maps_button')),
        findsNothing,
      );
      expect(find.byKey(const Key('explore_bottom_panel')), findsNothing);
      // Compact 1-3 recommendation indicators shown (4th place capped out)
      expect(
        find.byKey(const Key('driving_recommendation_strip')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('driving_rec_pill_d1')), findsOneWidget);
      expect(find.byKey(const Key('driving_rec_pill_d2')), findsOneWidget);
      expect(find.byKey(const Key('driving_rec_pill_d3')), findsOneWidget);
      expect(find.byKey(const Key('driving_rec_pill_d4')), findsNothing);

      // Exit navigation -> confirms & restores normal Explore UI
      await tester.tap(find.byKey(const Key('nav_bottom_end_button')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('confirm_clear_destination_button')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('journey_guidance_banner')), findsNothing);
      expect(
        find.byKey(const Key('driving_recommendation_strip')),
        findsNothing,
      );
      expect(find.byKey(const Key('explore_bottom_panel')), findsOneWidget);
    },
  );

  test('Phase 4 Hands-Free Voice: auto-starts, mute TTS keeps listening, stop listening stops mic, proactive announcement asks follow-up without repeats', () async {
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
              placeId: 'hf-1',
              provider: 'geoapify',
              name: 'Misty Valley Cafe',
              category: 'cafe',
              latitude: 10.061,
              longitude: 76.621,
              distanceMeters: 280,
              attribution: 'Geoapify',
            ),
            score: 0.94,
            reasons: ['Matches your cafe preference'],
          ),
        ],
        limitedMode: false,
        providerUsed: 'geoapify',
        attribution: 'Geoapify',
      );
    });

    final container = ProviderContainer(
      overrides: [
        locationServiceProvider.overrideWithValue(fakeLocation),
        recommendationRepositoryProvider.overrideWithValue(fakeExploreRepo),
        destinationRepositoryProvider.overrideWithValue(
          FakeDestinationRepository(),
        ),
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

    // 1. Default hands-free session starts listening immediately
    await voice.startDefaultHandsFreeSession();
    expect(container.read(voiceProvider).handsFreeSessionActive, isTrue);
    expect(container.read(voiceProvider).isListening, isTrue);

    // 2. Proactive recommendation announces name, distance, reason, and follow-up; never repeats same place
    final announcedFirst = await voice.announceEligibleRecommendation(
      container.read(exploreProvider).visibleItems,
    );
    expect(announcedFirst, isTrue);
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Misty Valley Cafe'),
    );
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Would you like more details or to add it as a stop?'),
    );

    // Finishing TTS resumes listening automatically
    final startsBeforeResume = fakeEngine.startListeningCalls;
    fakeEngine.onTtsStateChanged?.call(false);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(fakeEngine.startListeningCalls, greaterThan(startsBeforeResume));

    // Duplicate announcement of same place is prevented
    final announcedAgain = await voice.announceEligibleRecommendation(
      container.read(exploreProvider).visibleItems,
    );
    expect(announcedAgain, isFalse);

    // 3. Muting TTS must NOT stop hands-free listening!
    await voice.submitUtterance('Mute voice');
    expect(container.read(voiceProvider).isMuted, isTrue);
    expect(container.read(voiceProvider).handsFreeSessionActive, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(container.read(voiceProvider).isListening, isTrue);

    // 4. "Stop listening" explicitly stops the microphone session
    final stopsBefore = fakeEngine.stopListeningCalls;
    await voice.submitUtterance('Stop listening');
    expect(container.read(voiceProvider).handsFreeSessionActive, isFalse);
    expect(container.read(voiceProvider).isListening, isFalse);
    expect(fakeEngine.stopListeningCalls, greaterThan(stopsBefore));

    // 5. "Resume listening" restarts it
    await voice.submitUtterance('Resume listening');
    expect(container.read(voiceProvider).handsFreeSessionActive, isTrue);
    expect(container.read(voiceProvider).isListening, isTrue);
  });

  test('Phase 3 & 4 Unified Voice Scope & Honest Place Details: temporary filter cleared by "Show all recommendations", real metadata spoken without fabrication', () async {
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
      const allItems = [
        RecommendationItem(
          place: CanonicalPlace(
            placeId: 'cafe-rich',
            provider: 'geoapify',
            name: 'Malabar Roast Cafe',
            category: 'cafe',
            latitude: 10.061,
            longitude: 76.621,
            distanceMeters: 450,
            rating: 4.4,
            reviewCount: 120,
            priceLevel: 1,
            openingHoursText: '07:00-21:00',
            highlights: ['Wi-Fi available', 'Outdoor seating'],
            cuisineSpecialities: ['South Indian', 'Filter Coffee'],
            dietaryTags: ['vegetarian'],
            popularDishes: [],
            attribution: 'Geoapify',
          ),
          score: 0.95,
          reasons: ['Matches your cafe preference'],
          distanceFromCurrentGpsM: 450,
        ),
        RecommendationItem(
          place: CanonicalPlace(
            placeId: 'fuel-1',
            provider: 'geoapify',
            name: 'Highway Fuel Station',
            category: 'fuel',
            latitude: 10.062,
            longitude: 76.625,
            distanceMeters: 620,
            attribution: 'Geoapify',
          ),
          score: 0.85,
          reasons: ['Matches your fuel preference'],
          distanceFromCurrentGpsM: 620,
        ),
      ];
      final filtered = focusCategory == null
          ? allItems
          : allItems.where((i) => i.place.category == focusCategory).toList();
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: filtered,
        limitedMode: false,
        providerUsed: 'geoapify',
        attribution: 'Geoapify',
      );
    });

    final container = ProviderContainer(
      overrides: [
        locationServiceProvider.overrideWithValue(fakeLocation),
        recommendationRepositoryProvider.overrideWithValue(fakeExploreRepo),
        destinationRepositoryProvider.overrideWithValue(
          FakeDestinationRepository(),
        ),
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

    // 1. Specific voice request temporarily narrows scope to cafes
    await voice.submitUtterance('Find cafes');
    expect(
      container.read(exploreProvider).scope,
      RecommendationScope.temporaryCategoryFilter,
    );
    expect(container.read(exploreProvider).visibleItems, hasLength(1));

    // 2. "Show all recommendations" clears temporary filter & restores ALL saved-interest categories!
    await voice.submitUtterance('Show all recommendations');
    expect(
      container.read(exploreProvider).scope,
      RecommendationScope.defaultAllInterests,
    );
    expect(container.read(exploreProvider).visibleItems, hasLength(2));
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Malabar Roast Cafe'),
    );

    // 3. Follow-up questions use real metadata & never fabricate missing dishes/ratings
    await voice.submitUtterance('What is the rating?');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('4.4 out of 5 based on 120 reviews'),
    );

    await voice.submitUtterance('What is the budget?');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('budget-friendly'),
    );

    await voice.submitUtterance('What are its highlights?');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Wi-Fi available'),
    );

    await voice.submitUtterance('What are the popular dishes?');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Popular dishes are not listed'),
    );
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Filter Coffee'),
    );
  });

  test('Phase 3 & 4 Unified Voice Scope & Honest Place Details: temporary filter cleared by "Show all recommendations", real metadata spoken without fabrication', () async {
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
      const allItems = [
        RecommendationItem(
          place: CanonicalPlace(
            placeId: 'cafe-rich',
            provider: 'geoapify',
            name: 'Malabar Roast Cafe',
            category: 'cafe',
            latitude: 10.061,
            longitude: 76.621,
            distanceMeters: 450,
            rating: 4.4,
            reviewCount: 120,
            priceLevel: 1,
            openingHoursText: '07:00-21:00',
            highlights: ['Wi-Fi available', 'Outdoor seating'],
            cuisineSpecialities: ['South Indian', 'Filter Coffee'],
            dietaryTags: ['vegetarian'],
            popularDishes: [],
            attribution: 'Geoapify',
          ),
          score: 0.95,
          reasons: ['Matches your cafe preference'],
          distanceFromCurrentGpsM: 450,
        ),
        RecommendationItem(
          place: CanonicalPlace(
            placeId: 'fuel-1',
            provider: 'geoapify',
            name: 'Highway Fuel Station',
            category: 'fuel',
            latitude: 10.062,
            longitude: 76.625,
            distanceMeters: 620,
            attribution: 'Geoapify',
          ),
          score: 0.85,
          reasons: ['Matches your fuel preference'],
          distanceFromCurrentGpsM: 620,
        ),
      ];
      final filtered = focusCategory == null
          ? allItems
          : allItems.where((i) => i.place.category == focusCategory).toList();
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: filtered,
        limitedMode: false,
        providerUsed: 'geoapify',
        attribution: 'Geoapify',
      );
    });

    final container = ProviderContainer(
      overrides: [
        locationServiceProvider.overrideWithValue(fakeLocation),
        recommendationRepositoryProvider.overrideWithValue(fakeExploreRepo),
        destinationRepositoryProvider.overrideWithValue(
          FakeDestinationRepository(),
        ),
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

    // 1. Specific voice request temporarily narrows scope to cafes
    await voice.submitUtterance('Find cafes');
    expect(
      container.read(exploreProvider).scope,
      RecommendationScope.temporaryCategoryFilter,
    );
    expect(container.read(exploreProvider).visibleItems, hasLength(1));

    // 2. "Show all recommendations" clears temporary filter & restores ALL saved-interest categories!
    await voice.submitUtterance('Show all recommendations');
    expect(
      container.read(exploreProvider).scope,
      RecommendationScope.defaultAllInterests,
    );
    expect(container.read(exploreProvider).visibleItems, hasLength(2));
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Malabar Roast Cafe'),
    );

    // 3. Follow-up questions use real metadata & never fabricate missing dishes/ratings
    await voice.submitUtterance('What is the rating?');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('4.4 out of 5 based on 120 reviews'),
    );

    await voice.submitUtterance('What is the budget?');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('budget-friendly'),
    );

    await voice.submitUtterance('What are its highlights?');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Wi-Fi available'),
    );

    await voice.submitUtterance('What are the popular dishes?');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Popular dishes are not listed'),
    );
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Filter Coffee'),
    );

    // 4. Proactive announcement preempts ambient-noise background hands-free mic (empty transcript)
    await voice.startDefaultHandsFreeSession();
    fakeEngine.onSttSpeechDetected
        ?.call(); // ambient noise with empty transcript
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.speechDetected,
    );
    voice.resetRecommendationCooldown();
    final spokeDuringAmbient = await voice.announceEligibleRecommendation(
      container.read(exploreProvider).visibleItems,
    );
    expect(spokeDuringAmbient, isTrue);
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Malabar Roast Cafe'),
    );

    // 5. Natural everyday synonyms & 0.42 confidence succeed (while 0.3 stays rejected)
    await voice.submitUtterance('I am starving', confidence: 0.42);
    expect(
      container.read(voiceProvider).lastAssistantReply,
      isNot(contains('not confident')),
    );
  });
}

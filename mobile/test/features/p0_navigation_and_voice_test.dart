import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/core/config/app_config.dart';
import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/network/api_client.dart';
import 'package:routewise/core/voice/voice_services.dart';
import 'package:routewise/data/models/journey_models.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:material_ui/material_ui.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';
import 'package:routewise/features/journey/presentation/journey_guidance_banner.dart';
import 'package:routewise/features/journey/providers/journey_provider.dart';
import 'package:routewise/features/voice/domain/voice_intent_parser.dart';
import 'package:routewise/features/voice/providers/voice_provider.dart';

import 'explore_provider_test.dart';
import 'journey_provider_test.dart';
import 'voice_provider_test.dart';

RecommendationItem _sampleRec(
  String id,
  String name, {
  String category = 'cafe',
  double distanceMeters = 450,
  double? detourMinutes,
  double? detourDistanceMeters,
}) {
  return RecommendationItem(
    place: CanonicalPlace(
      placeId: id,
      provider: 'geoapify',
      name: name,
      category: category,
      latitude: 10.07,
      longitude: 76.65,
      distanceMeters: distanceMeters,
      attribution: '© OpenStreetMap contributors',
    ),
    score: 0.88,
    reasons: const ['Matches your cafe preference'],
    detourMinutes: detourMinutes,
    detourDistanceMeters: detourDistanceMeters,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('UserLocation.reliableSpeedKmh filters poor accuracy and drift', () {
    final now = DateTime.utc(2026, 12, 10, 10, 0);

    final movingGood = UserLocation(
      latitude: 10.06,
      longitude: 76.62,
      accuracyMeters: 12.0,
      timestamp: now,
      speedMps: 10.0, // 36 km/h
      speedAccuracyMps: 1.5,
    );
    expect(movingGood.reliableSpeedKmh, closeTo(36.0, 0.01));

    final stationaryDrift = UserLocation(
      latitude: 10.06,
      longitude: 76.62,
      accuracyMeters: 10.0,
      timestamp: now,
      speedMps: 0.3,
    );
    expect(stationaryDrift.reliableSpeedKmh, 0.0);

    final poorAccuracy = UserLocation(
      latitude: 10.06,
      longitude: 76.62,
      accuracyMeters: 80.0,
      timestamp: now,
      speedMps: 12.0,
    );
    expect(poorAccuracy.reliableSpeedKmh, isNull);

    final poorSpeedAcc = UserLocation(
      latitude: 10.06,
      longitude: 76.62,
      accuracyMeters: 10.0,
      timestamp: now,
      speedMps: 12.0,
      speedAccuracyMps: 8.0,
    );
    expect(poorSpeedAcc.reliableSpeedKmh, isNull);
  });

  test('projectLocationOntoRoute & JourneyNotifier update remaining distance, ETA, progress, speed, and destinationReached', () async {
    final now = DateTime.utc(2026, 12, 10, 10, 0);
    final polyline = const [
      RoutePoint(latitude: 10.00, longitude: 76.00),
      RoutePoint(latitude: 10.00, longitude: 76.10),
    ];
    final midpoint = const RoutePoint(latitude: 10.00, longitude: 76.05);
    final metrics = projectLocationOntoRoute(
      midpoint,
      polyline,
      totalDistanceMeters: 10000.0,
      totalDurationSeconds: 1000.0,
    );
    expect(metrics.distanceFromRouteMeters, lessThan(20.0));
    expect(metrics.progressFraction, closeTo(0.5, 0.02));
    expect(metrics.remainingDistanceMeters, closeTo(5000.0, 200.0));
    expect(metrics.remainingDurationSeconds, closeTo(500.0, 20.0));

    final repo = FakeJourneyRepository();
    final handoff = FakeNavigationHandoffService();
    final notifier = JourneyNotifier(repo, handoff, clock: () => now);
    addTearDown(notifier.dispose);

    // Invalid coordinates must be rejected before calling repository
    await notifier.startJourney(
      origin: UserLocation(
        latitude: double.nan,
        longitude: 76.0,
        accuracyMeters: 10,
        timestamp: now,
      ),
      destination: const JourneyDestination(
        placeId: 'dest:1',
        name: 'Munnar',
        location: RoutePoint(latitude: 10.0, longitude: 76.1),
      ),
    );
    expect(notifier.state.errorMessage, isNotNull);
    expect(notifier.state.isActive, isFalse);

    // Start valid journey
    await notifier.startJourney(
      origin: UserLocation(
        latitude: 10.06,
        longitude: 76.62,
        accuracyMeters: 10,
        timestamp: now,
        speedMps: 10.0,
      ),
      destination: const JourneyDestination(
        placeId: 'dest:munnar',
        name: 'Munnar',
        location: RoutePoint(latitude: 10.09, longitude: 77.06),
      ),
    );
    expect(notifier.state.isActive, isTrue);
    expect(notifier.state.remainingDistanceMeters, isNotNull);
    expect(notifier.state.estimatedArrivalTime, isNotNull);
    expect(notifier.state.currentSpeedKmh, closeTo(36.0, 0.01));

    // Arrive at final destination (within 60m) -> destinationReached
    await notifier.onLocationUpdate(
      UserLocation(
        latitude: 10.09,
        longitude: 77.06,
        accuracyMeters: 8,
        timestamp: now.add(const Duration(minutes: 40)),
        speedMps: 0.2,
      ),
    );
    expect(notifier.state.destinationReached, isTrue);
    expect(
      notifier.state.navigationStatus,
      NavigationStatus.destinationReached,
    );
    expect(notifier.state.progressFraction, 1.0);
  });

  test('ExploreNotifier preserves existing recommendations on empty limited_mode (user_quota)', () async {
    var callNum = 0;
    final now = DateTime.utc(2026, 12, 10, 10, 0);
    final repo = FakeRecommendationRepository(({
      required latitude,
      required longitude,
      focusCategory,
      tripPurpose,
      isMore = false,
    }) async {
      callNum += 1;
      if (callNum == 1) {
        return RecommendationFeed(
          mode: 'explore',
          generatedAt: now,
          recommendations: [_sampleRec('p1', 'Kothamangalam Coffee')],
          limitedMode: false,
          providerUsed: 'geoapify',
          attribution: '© OpenStreetMap contributors',
        );
      }
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: now,
        recommendations: const [],
        limitedMode: true,
        limitedReason: 'user_quota',
        providerUsed: 'geoapify',
        attribution: '© OpenStreetMap contributors',
      );
    });

    final notifier = ExploreNotifier(repo);
    addTearDown(notifier.dispose);
    final loc = UserLocation(
      latitude: 10.06,
      longitude: 76.62,
      accuracyMeters: 12,
      timestamp: now,
    );
    await notifier.onLocationUpdate(loc, UserPreferences.defaults());
    expect(notifier.state.items, hasLength(1));

    // Second refresh hits user_quota -> MUST preserve previously loaded items!
    await notifier.refreshManual();
    expect(notifier.state.limitedMode, isTrue);
    expect(notifier.state.limitedReason, 'user_quota');
    expect(notifier.state.items, hasLength(1));
    expect(notifier.state.items.first.place.name, 'Kothamangalam Coffee');
  });

  test('VoiceNotifier auto-announces eligible recommendations with dedupe, cooldown, mute, and manual tap announce', () async {
    SharedPreferences.setMockInitialValues({});
    var currentTime = DateTime.utc(2026, 12, 10, 10, 0);
    final fakeEngine = FakeVoiceEngineService();
    final container = ProviderContainer(
      overrides: [
        voiceEngineServiceProvider.overrideWithValue(fakeEngine),
        voiceProvider.overrideWith(
          (ref) => VoiceNotifier(ref, fakeEngine, clock: () => currentTime),
        ),
      ],
    );
    addTearDown(container.dispose);

    final voice = container.read(voiceProvider.notifier);
    final item1 = _sampleRec(
      'p1',
      'Hilltop Cafe',
      detourMinutes: 3.0,
      detourDistanceMeters: 800.0,
    );
    final item2 = _sampleRec('p2', 'NH 85 Fuel', category: 'fuel');

    // 1. First eligible item is automatically announced
    final announced1 = await voice.announceEligibleRecommendation([
      item1,
      item2,
    ], isDestinationMode: true);
    expect(announced1, isTrue);
    expect(fakeEngine.spokenTexts, hasLength(1));
    expect(fakeEngine.spokenTexts.first, contains('Hilltop Cafe'));
    expect(fakeEngine.spokenTexts.first, contains('3 minutes extra'));
    expect(container.read(voiceProvider).lastMentionedPlaceId, 'p1');

    // Simulate TTS finished
    fakeEngine.onTtsStateChanged?.call(false);

    // 2. Immediate re-call is blocked by cooldown
    final blockedCooldown = await voice.announceEligibleRecommendation([
      item1,
      item2,
    ]);
    expect(blockedCooldown, isFalse);
    expect(fakeEngine.spokenTexts, hasLength(1));

    // 3. After cooldown (95s), p1 is deduplicated so p2 is announced instead
    currentTime = currentTime.add(const Duration(seconds: 95));
    final announced2 = await voice.announceEligibleRecommendation([
      item1,
      item2,
    ]);
    expect(announced2, isTrue);
    expect(fakeEngine.spokenTexts, hasLength(2));
    expect(fakeEngine.spokenTexts.last, contains('NH 85 Fuel'));
    fakeEngine.onTtsStateChanged?.call(false);

    // 4. Manual card tap announces selected place
    await voice.announceSelectedPlace(item1);
    expect(fakeEngine.spokenTexts, hasLength(3));
    expect(fakeEngine.spokenTexts.last, contains('Hilltop Cafe'));
    fakeEngine.onTtsStateChanged?.call(false);

    // 5. Mute suppresses announcements
    await voice.toggleMute();
    expect(container.read(voiceProvider).isMuted, isTrue);
    currentTime = currentTime.add(const Duration(seconds: 120));
    final mutedResult = await voice.announceEligibleRecommendation([
      _sampleRec('p3', 'Scenic Point'),
    ]);
    expect(mutedResult, isFalse);
    expect(fakeEngine.spokenTexts, hasLength(3));
  });

  test('VoiceIntentParser supports documented natural commands & DeviceClientIdStore attaches header', () async {
    const parser = VoiceIntentParser();
    expect(
      parser.parse('Show nearby places').type,
      VoiceIntentType.resetFilter,
    );
    expect(parser.parse('Find food').type, VoiceIntentType.findCategory);
    expect(parser.parse('Find food').category, 'restaurant');
    final tellMore = parser.parse('Tell me more');
    expect(tellMore.type, VoiceIntentType.whyPlace);
    expect(tellMore.usesDeicticReference, isTrue);
    expect(
      parser.parse('Navigate to this place').type,
      VoiceIntentType.addStopOrNavigate,
    );
    expect(parser.parse('Mute voice').type, VoiceIntentType.muteVoice);
    expect(parser.parse('Unmute voice').type, VoiceIntentType.unmuteVoice);

    // Verify per-device client ID header is automatically attached by Dio
    SharedPreferences.setMockInitialValues({});
    final store = DeviceClientIdStore();
    final id1 = await store.getOrCreate();
    final id2 = await store.getOrCreate();
    expect(id1, isNotEmpty);
    expect(id1, equals(id2));

    String? capturedHeader;
    final dio = createApiDio(
      AppConfig.fromValues(rawBaseUrl: 'http://10.0.2.2:8000'),
      getClientId: store.getOrCreate,
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          capturedHeader = options.headers[clientIdHeader] as String?;
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: <String, dynamic>{},
            ),
          );
        },
      ),
    );
    await dio.get<dynamic>('/api/v1/health');
    expect(capturedHeader, equals(id1));
  });

  test('Turn-by-turn progression, rich recommendation speech, stopover removal, and auto-continue after arrival', () async {
    final now = DateTime.utc(2026, 12, 10, 10, 0);
    final repo = FakeJourneyRepository();
    final handoff = FakeNavigationHandoffService();
    final notifier = JourneyNotifier(repo, handoff, clock: () => now);
    addTearDown(notifier.dispose);

    await notifier.startJourney(
      origin: UserLocation(
        latitude: 10.00,
        longitude: 76.00,
        accuracyMeters: 8,
        timestamp: now,
      ),
      destination: const JourneyDestination(
        placeId: 'dest:munnar',
        name: 'Munnar',
        location: RoutePoint(latitude: 10.00, longitude: 76.10),
      ),
    );

    // 1. Add stopover, then test explicit removeStop preserves originalDestination
    await notifier.addIntermediateStop(
      place: const CanonicalPlace(
        placeId: 'stop:temp',
        provider: 'geoapify',
        name: 'Temp Bakery',
        category: 'cafe',
        latitude: 10.00,
        longitude: 76.03,
        attribution: 'OSM',
      ),
      currentLocation: UserLocation(
        latitude: 10.00,
        longitude: 76.00,
        accuracyMeters: 8,
        timestamp: now,
      ),
    );
    expect(notifier.state.lastEvent?.type, JourneyEventType.stopAdded);
    final tempStopId = notifier.state.journey!.stops.first.stopId;
    await notifier.removeStop(
      tempStopId,
      UserLocation(
        latitude: 10.00,
        longitude: 76.00,
        accuracyMeters: 8,
        timestamp: now,
      ),
    );
    expect(notifier.state.journey!.stops, isEmpty);
    expect(notifier.state.journey!.originalDestination.placeId, 'dest:munnar');
    expect(notifier.state.lastEvent?.type, JourneyEventType.stopRemoved);

    // 2. Add stopover and simulate GPS arrival within 80m -> auto-completes and continues to Munnar!
    await notifier.addIntermediateStop(
      place: const CanonicalPlace(
        placeId: 'stop:tea',
        provider: 'geoapify',
        name: 'Tea Point',
        category: 'cafe',
        latitude: 10.00,
        longitude: 76.04,
        attribution: 'OSM',
      ),
      currentLocation: UserLocation(
        latitude: 10.00,
        longitude: 76.00,
        accuracyMeters: 8,
        timestamp: now,
      ),
    );
    expect(notifier.state.journey!.activeTarget?.placeId, 'stop:tea');

    await notifier.onLocationUpdate(
      UserLocation(
        latitude: 10.00,
        longitude: 76.04,
        accuracyMeters: 8,
        timestamp: now.add(const Duration(minutes: 4)),
        speedMps: 5.0,
      ),
    );
    expect(
      notifier.state.lastEvent?.type,
      JourneyEventType.stopArrivedAutoContinued,
    );
    expect(notifier.state.journey!.activeTarget?.placeId, 'dest:munnar');
    expect(notifier.state.journey!.originalDestination.placeId, 'dest:munnar');

    // 3. Step-indexed turn-by-turn progression + maneuver icons
    const altRoute = RoutePlan(
      routeId: 'ors-1',
      label: 'Easiest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.00, longitude: 76.00),
        RoutePoint(latitude: 10.00, longitude: 76.05),
        RoutePoint(latitude: 10.00, longitude: 76.10),
      ],
      distanceMeters: 11000,
      durationSeconds: 900,
      steps: [
        RouteStep(
          instruction: 'Turn right onto NH 85',
          distanceMeters: 5500,
          durationSeconds: 450,
          maneuverType: '1',
          startPointIndex: 0,
          endPointIndex: 1,
        ),
        RouteStep(
          instruction: 'Arrive at Munnar',
          distanceMeters: 5500,
          durationSeconds: 450,
          maneuverType: '10',
          startPointIndex: 1,
          endPointIndex: 2,
        ),
      ],
      hasTolls: false,
      trafficDataSource: 'static_estimate',
      attribution: '© openrouteservice',
    );
    notifier.selectAlternativeRoute(altRoute);
    expect(
      notifier.state.lastEvent?.type,
      JourneyEventType.alternativeSelected,
    );
    await notifier.onLocationUpdate(
      UserLocation(
        latitude: 10.00,
        longitude: 76.08,
        accuracyMeters: 8,
        timestamp: now.add(const Duration(minutes: 6)),
        speedMps: 15.0,
      ),
    );
    expect(notifier.state.currentStepIndex, 1);
    expect(notifier.state.distanceToNextManeuverMeters, lessThan(3000));
    expect(maneuverIconForType('0'), Icons.turn_left);
    expect(maneuverIconForType('1'), Icons.turn_right);
    expect(maneuverIconForType('7'), Icons.roundabout_left);
    expect(maneuverIconForType('10'), Icons.flag);

    // 4. Rich recommendation announcement includes name, category, distance, detour distance, extra time & reason
    final fakeEngine = FakeVoiceEngineService();
    final container = ProviderContainer(
      overrides: [
        voiceEngineServiceProvider.overrideWithValue(fakeEngine),
        voiceProvider.overrideWith(
          (ref) => VoiceNotifier(ref, fakeEngine, clock: () => now),
        ),
      ],
    );
    addTearDown(container.dispose);
    final voice = container.read(voiceProvider.notifier);

    final richText = voice.buildRecommendationAnnouncement(
      _sampleRec(
        'p-rich',
        'Spice Garden Cafe',
        category: 'cafe',
        distanceMeters: 1200,
        detourMinutes: 4.0,
        detourDistanceMeters: 850,
      ),
      isDestinationMode: true,
    );
    expect(richText, contains('Spice Garden Cafe'));
    expect(richText, contains('cafe'));
    expect(richText, contains('1.2 km'));
    expect(richText, contains('850 meters detour'));
    expect(richText, contains('4 minutes extra'));
    expect(richText, contains('Matches your cafe preference'));

    // 5. Spoken turn prompt preempts POI auto-announcement
    expect(
      await voice.announceTurnInstruction(
        stepKey: 'ors-1:0',
        instruction: 'Turn right onto NH 85',
        distanceMeters: 140,
      ),
      isTrue,
    );
    fakeEngine.onTtsStateChanged?.call(false);
    expect(
      await voice.announceEligibleRecommendation([
        _sampleRec('p-yield', 'Highway Cafe'),
      ]),
      isFalse,
    );
  });

  test('Turn-by-turn progression, rich recommendation speech, stopover removal, and auto-continue after arrival', () async {
    final now = DateTime.utc(2026, 12, 10, 10, 0);
    final repo = FakeJourneyRepository();
    final handoff = FakeNavigationHandoffService();
    final notifier = JourneyNotifier(repo, handoff, clock: () => now);
    addTearDown(notifier.dispose);

    await notifier.startJourney(
      origin: UserLocation(
        latitude: 10.00,
        longitude: 76.00,
        accuracyMeters: 8,
        timestamp: now,
      ),
      destination: const JourneyDestination(
        placeId: 'dest:munnar',
        name: 'Munnar',
        location: RoutePoint(latitude: 10.00, longitude: 76.10),
      ),
    );

    // 1. Add stopover, then test explicit removeStop preserves originalDestination
    await notifier.addIntermediateStop(
      place: const CanonicalPlace(
        placeId: 'stop:temp',
        provider: 'geoapify',
        name: 'Temp Bakery',
        category: 'cafe',
        latitude: 10.00,
        longitude: 76.03,
        attribution: 'OSM',
      ),
      currentLocation: UserLocation(
        latitude: 10.00,
        longitude: 76.00,
        accuracyMeters: 8,
        timestamp: now,
      ),
    );
    expect(notifier.state.lastEvent?.type, JourneyEventType.stopAdded);
    final tempStopId = notifier.state.journey!.stops.first.stopId;
    await notifier.removeStop(
      tempStopId,
      UserLocation(
        latitude: 10.00,
        longitude: 76.00,
        accuracyMeters: 8,
        timestamp: now,
      ),
    );
    expect(notifier.state.journey!.stops, isEmpty);
    expect(notifier.state.journey!.originalDestination.placeId, 'dest:munnar');
    expect(notifier.state.lastEvent?.type, JourneyEventType.stopRemoved);

    // 2. Add stopover and simulate GPS arrival within 80m -> auto-completes and continues to Munnar!
    await notifier.addIntermediateStop(
      place: const CanonicalPlace(
        placeId: 'stop:tea',
        provider: 'geoapify',
        name: 'Tea Point',
        category: 'cafe',
        latitude: 10.00,
        longitude: 76.04,
        attribution: 'OSM',
      ),
      currentLocation: UserLocation(
        latitude: 10.00,
        longitude: 76.00,
        accuracyMeters: 8,
        timestamp: now,
      ),
    );
    expect(notifier.state.journey!.activeTarget?.placeId, 'stop:tea');

    await notifier.onLocationUpdate(
      UserLocation(
        latitude: 10.00,
        longitude: 76.04,
        accuracyMeters: 8,
        timestamp: now.add(const Duration(minutes: 4)),
        speedMps: 5.0,
      ),
    );
    expect(
      notifier.state.lastEvent?.type,
      JourneyEventType.stopArrivedAutoContinued,
    );
    expect(notifier.state.journey!.activeTarget?.placeId, 'dest:munnar');
    expect(notifier.state.journey!.originalDestination.placeId, 'dest:munnar');

    // 3. Step-indexed turn-by-turn progression + maneuver icons
    const altRoute = RoutePlan(
      routeId: 'ors-1',
      label: 'Easiest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.00, longitude: 76.00),
        RoutePoint(latitude: 10.00, longitude: 76.05),
        RoutePoint(latitude: 10.00, longitude: 76.10),
      ],
      distanceMeters: 11000,
      durationSeconds: 900,
      steps: [
        RouteStep(
          instruction: 'Turn right onto NH 85',
          distanceMeters: 5500,
          durationSeconds: 450,
          maneuverType: '1',
          startPointIndex: 0,
          endPointIndex: 1,
        ),
        RouteStep(
          instruction: 'Arrive at Munnar',
          distanceMeters: 5500,
          durationSeconds: 450,
          maneuverType: '10',
          startPointIndex: 1,
          endPointIndex: 2,
        ),
      ],
      hasTolls: false,
      trafficDataSource: 'static_estimate',
      attribution: '© openrouteservice',
    );
    notifier.selectAlternativeRoute(altRoute);
    expect(
      notifier.state.lastEvent?.type,
      JourneyEventType.alternativeSelected,
    );
    await notifier.onLocationUpdate(
      UserLocation(
        latitude: 10.00,
        longitude: 76.08,
        accuracyMeters: 8,
        timestamp: now.add(const Duration(minutes: 6)),
        speedMps: 15.0,
      ),
    );
    expect(notifier.state.currentStepIndex, 1);
    expect(notifier.state.distanceToNextManeuverMeters, lessThan(3000));
    expect(maneuverIconForType('0'), Icons.turn_left);
    expect(maneuverIconForType('1'), Icons.turn_right);
    expect(maneuverIconForType('7'), Icons.roundabout_left);
    expect(maneuverIconForType('10'), Icons.flag);

    // 4. Rich recommendation announcement includes name, category, distance, detour distance, extra time & reason
    final fakeEngine = FakeVoiceEngineService();
    final container = ProviderContainer(
      overrides: [
        voiceEngineServiceProvider.overrideWithValue(fakeEngine),
        voiceProvider.overrideWith(
          (ref) => VoiceNotifier(ref, fakeEngine, clock: () => now),
        ),
      ],
    );
    addTearDown(container.dispose);
    final voice = container.read(voiceProvider.notifier);

    final richText = voice.buildRecommendationAnnouncement(
      _sampleRec(
        'p-rich',
        'Spice Garden Cafe',
        category: 'cafe',
        distanceMeters: 1200,
        detourMinutes: 4.0,
        detourDistanceMeters: 850,
      ),
      isDestinationMode: true,
    );
    expect(richText, contains('Spice Garden Cafe'));
    expect(richText, contains('cafe'));
    expect(richText, contains('1.2 km'));
    expect(richText, contains('850 meters detour'));
    expect(richText, contains('4 minutes extra'));
    expect(richText, contains('Matches your cafe preference'));

    // 5. Spoken turn prompt preempts POI auto-announcement
    expect(
      await voice.announceTurnInstruction(
        stepKey: 'ors-1:0',
        instruction: 'Turn right onto NH 85',
        distanceMeters: 140,
      ),
      isTrue,
    );
    fakeEngine.onTtsStateChanged?.call(false);
    expect(
      await voice.announceEligibleRecommendation([
        _sampleRec('p-yield', 'Highway Cafe'),
      ]),
      isFalse,
    );
  });
}

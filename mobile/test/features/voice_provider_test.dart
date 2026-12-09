import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:routewise/core/location/location_models.dart';
import 'package:routewise/core/location/location_service.dart';
import 'package:routewise/core/navigation/navigation_handoff_service.dart';
import 'package:routewise/core/voice/voice_services.dart';
import 'package:routewise/data/models/journey_models.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/data/models/route_models.dart';
import 'package:routewise/data/models/user_preferences.dart';
import 'package:routewise/data/repositories/journey_repository.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';
import 'package:routewise/features/journey/providers/journey_provider.dart';
import 'package:routewise/features/location/providers/location_provider.dart';
import 'package:routewise/features/voice/providers/voice_provider.dart';

import 'explore_provider_test.dart';
import 'journey_provider_test.dart';
import 'location_provider_test.dart';

class FakeVoiceEngineService implements VoiceEngineService {
  FakeVoiceEngineService({
    this.nextStartResult = (
      started: true,
      error: null,
      permanentlyDenied: false,
    ),
  });

  SttResultCallback? onSttResult;
  SttErrorCallback? onSttError;
  SttStoppedCallback? onSttStopped;
  TtsStateCallback? onTtsStateChanged;

  StartListeningResult nextStartResult;
  final List<String> spokenTexts = [];
  int stopSpeakingCalls = 0;
  int openAppSettingsCalls = 0;

  @override
  void setCallbacks({
    SttResultCallback? onSttResult,
    SttErrorCallback? onSttError,
    SttStoppedCallback? onSttStopped,
    TtsStateCallback? onTtsStateChanged,
  }) {
    this.onSttResult = onSttResult;
    this.onSttError = onSttError;
    this.onSttStopped = onSttStopped;
    this.onTtsStateChanged = onTtsStateChanged;
  }

  @override
  Future<StartListeningResult> startListening() async {
    return nextStartResult;
  }

  @override
  Future<void> stopListening() async {}

  @override
  Future<bool> speak(String text) async {
    spokenTexts.add(text);
    onTtsStateChanged?.call(true);
    return true;
  }

  @override
  Future<void> stopSpeaking() async {
    stopSpeakingCalls += 1;
    onTtsStateChanged?.call(false);
  }

  @override
  Future<bool> openAppSettings() async {
    openAppSettingsCalls += 1;
    return true;
  }
}

void main() {
  test('Rule 4 & 5: voice calls shared Explore/Journey services, asks clarification when ambiguous, resolves follow-up, preserves originalDestination, and stops speaking', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final fakeEngine = FakeVoiceEngineService();
    final fakeJourneyRepo = FakeJourneyRepository();
    final fakeHandoff = FakeNavigationHandoffService();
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
              placeId: 'p1',
              provider: 'local_fixture',
              name: 'Town Tea Corner',
              category: 'cafe',
              latitude: 10.061,
              longitude: 76.621,
              distanceMeters: 400.0,
              attribution: 'Synthetic',
            ),
            score: 0.90,
            reasons: ['Matches your cafe preference'],
          ),
          RecommendationItem(
            place: CanonicalPlace(
              placeId: 'p2',
              provider: 'local_fixture',
              name: 'Bridge Coffee House',
              category: 'cafe',
              latitude: 10.0605,
              longitude: 76.6205,
              distanceMeters: 180.0,
              attribution: 'Synthetic',
            ),
            score: 0.85,
            reasons: ['Close to your route'],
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
        journeyRepositoryProvider.overrideWithValue(fakeJourneyRepo),
        navigationHandoffServiceProvider.overrideWithValue(fakeHandoff),
      ],
    );
    addTearDown(container.dispose);

    // Initialize location, Explore feed, and an active journey to Munnar.
    await container.read(locationProvider.notifier).initialize();
    final loc = container.read(locationProvider).location!;
    await container
        .read(exploreProvider.notifier)
        .onLocationUpdate(loc, UserPreferences.defaults());
    await container
        .read(journeyProvider.notifier)
        .startJourney(
          origin: loc,
          destination: const JourneyDestination(
            placeId: 'dest:munnar',
            name: 'Munnar Town',
            location: RoutePoint(latitude: 10.09, longitude: 77.06),
          ),
        );

    final voice = container.read(voiceProvider.notifier);

    // 1. Ambiguous "add that one as a stop" with 2 items and no context -> asks clarification!
    await voice.submitUtterance('add that one as a stop');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Which place would you like?'),
    );
    expect(
      container.read(journeyProvider).journey!.stops,
      isEmpty, // Never guessed!
    );

    // 2. Follow-up clarification "the second one" -> adds Bridge Coffee House as intermediate stop!
    await voice.submitUtterance('the second one');
    final journey = container.read(journeyProvider).journey!;
    expect(journey.originalDestination.placeId, 'dest:munnar');
    expect(journey.activeTarget!.placeId, 'p2');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Your destination Munnar Town is unchanged'),
    );

    // 3. "something closer" selects closest place via shared ExploreNotifier
    await voice.submitUtterance('something closer');
    expect(container.read(exploreProvider).selectedPlaceId, 'p2');

    // 4. Stop speaking immediately silences TTS
    expect(container.read(voiceProvider).isSpeaking, isTrue);
    await voice.stopSpeaking();
    expect(container.read(voiceProvider).isSpeaking, isFalse);
    expect(fakeEngine.stopSpeakingCalls, greaterThanOrEqualTo(1));
  });

  test('Phase 6 hardening: confidence parsing, native low-confidence AC-18 rejection, background stop/resume, and permanent mic denial', () async {
    // 1. Confidence score validation
    expect(parseValidConfidence(null), isNull);
    expect(parseValidConfidence(-1.0), isNull);
    expect(parseValidConfidence(1.5), isNull);
    expect(parseValidConfidence(double.nan), isNull);
    expect(parseValidConfidence(double.infinity), isNull);
    expect(parseValidConfidence('bad'), isNull);
    expect(parseValidConfidence(0.0), 0.0);
    expect(parseValidConfidence(0.42), 0.42);
    expect(parseValidConfidence(1.0), 1.0);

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
    String? lastCategory;
    final fakeExploreRepo = FakeRecommendationRepository(({
      required double latitude,
      required double longitude,
      String? focusCategory,
      String? tripPurpose,
      bool isMore = false,
    }) async {
      lastCategory = focusCategory;
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: const [],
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

    final voice = container.read(voiceProvider.notifier);

    // 2. Native STT low-confidence callback rejects command end-to-end (AC-18)
    fakeEngine.onSttResult?.call('Find fuel stations', true, confidence: 0.3);
    await Future<void>.delayed(Duration.zero);
    expect(lastCategory, isNull);
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('repeat'),
    );

    // 3. Background lifecycle stop resets listening & speaking cleanly and allows resume
    await voice.toggleListening();
    expect(container.read(voiceProvider).isListening, isTrue);
    fakeEngine.onSttStopped?.call();
    fakeEngine.onTtsStateChanged?.call(false);
    expect(container.read(voiceProvider).isListening, isFalse);
    expect(container.read(voiceProvider).isSpeaking, isFalse);
    expect(container.read(voiceProvider).errorMessage, isNull);

    // Voice still works immediately on resume
    await voice.toggleListening();
    expect(container.read(voiceProvider).isListening, isTrue);
    await voice.toggleListening();

    // 4. Permanent microphone denial exposes Open App Settings recovery
    fakeEngine.nextStartResult = (
      started: false,
      error: 'Microphone permission is permanently denied.',
      permanentlyDenied: true,
    );
    await voice.toggleListening();
    expect(container.read(voiceProvider).isListening, isFalse);
    expect(container.read(voiceProvider).micPermanentlyDenied, isTrue);
    await voice.openAppSettings();
    expect(fakeEngine.openAppSettingsCalls, 1);
  });

  test('Phase 6 hardening: confidence parsing, native low-confidence AC-18 rejection, background stop/resume, and permanent mic denial', () async {
    // 1. Confidence score validation
    expect(parseValidConfidence(null), isNull);
    expect(parseValidConfidence(-1.0), isNull);
    expect(parseValidConfidence(1.5), isNull);
    expect(parseValidConfidence(double.nan), isNull);
    expect(parseValidConfidence(double.infinity), isNull);
    expect(parseValidConfidence('bad'), isNull);
    expect(parseValidConfidence(0.0), 0.0);
    expect(parseValidConfidence(0.42), 0.42);
    expect(parseValidConfidence(1.0), 1.0);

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
    String? lastCategory;
    final fakeExploreRepo = FakeRecommendationRepository(({
      required double latitude,
      required double longitude,
      String? focusCategory,
      String? tripPurpose,
      bool isMore = false,
    }) async {
      lastCategory = focusCategory;
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: const [],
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

    final voice = container.read(voiceProvider.notifier);

    // 2. Native STT low-confidence callback rejects command end-to-end (AC-18)
    fakeEngine.onSttResult?.call('Find fuel stations', true, confidence: 0.3);
    await Future<void>.delayed(Duration.zero);
    expect(lastCategory, isNull);
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('repeat'),
    );

    // 3. Background lifecycle stop resets listening & speaking cleanly and allows resume
    await voice.toggleListening();
    expect(container.read(voiceProvider).isListening, isTrue);
    fakeEngine.onSttStopped?.call();
    fakeEngine.onTtsStateChanged?.call(false);
    expect(container.read(voiceProvider).isListening, isFalse);
    expect(container.read(voiceProvider).isSpeaking, isFalse);
    expect(container.read(voiceProvider).errorMessage, isNull);

    // Voice still works immediately on resume
    await voice.toggleListening();
    expect(container.read(voiceProvider).isListening, isTrue);
    await voice.toggleListening();

    // 4. Permanent microphone denial exposes Open App Settings recovery
    fakeEngine.nextStartResult = (
      started: false,
      error: 'Microphone permission is permanently denied.',
      permanentlyDenied: true,
    );
    await voice.toggleListening();
    expect(container.read(voiceProvider).isListening, isFalse);
    expect(container.read(voiceProvider).micPermanentlyDenied, isTrue);
    await voice.openAppSettings();
    expect(fakeEngine.openAppSettingsCalls, 1);
  });
}

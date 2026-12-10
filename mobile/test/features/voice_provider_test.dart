import 'dart:async';

import 'package:dio/dio.dart';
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
import 'package:routewise/data/repositories/destination_repository.dart';
import 'package:routewise/data/repositories/journey_repository.dart';
import 'package:routewise/data/repositories/voice_repository.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';
import 'package:routewise/features/journey/providers/journey_provider.dart';
import 'package:routewise/features/location/providers/location_provider.dart';
import 'package:routewise/features/voice/providers/voice_provider.dart';

import 'destination_provider_test.dart';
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
  SttLifecycleCallback? onSttReady;
  SttLifecycleCallback? onSttSpeechDetected;
  SttLifecycleCallback? onSttProcessing;
  TtsStateCallback? onTtsStateChanged;

  StartListeningResult nextStartResult;
  Completer<StartListeningResult>? pendingStartCompleter;
  final List<String> spokenTexts = [];
  int startListeningCalls = 0;
  int stopListeningCalls = 0;
  int stopSpeakingCalls = 0;
  int openAppSettingsCalls = 0;

  @override
  void setCallbacks({
    SttResultCallback? onSttResult,
    SttErrorCallback? onSttError,
    SttStoppedCallback? onSttStopped,
    SttLifecycleCallback? onSttReady,
    SttLifecycleCallback? onSttSpeechDetected,
    SttLifecycleCallback? onSttProcessing,
    TtsStateCallback? onTtsStateChanged,
  }) {
    this.onSttResult = onSttResult;
    this.onSttError = onSttError;
    this.onSttStopped = onSttStopped;
    this.onSttReady = onSttReady;
    this.onSttSpeechDetected = onSttSpeechDetected;
    this.onSttProcessing = onSttProcessing;
    this.onTtsStateChanged = onTtsStateChanged;
  }

  @override
  Future<StartListeningResult> startListening() async {
    startListeningCalls += 1;
    final completer = pendingStartCompleter;
    if (completer != null) {
      pendingStartCompleter = null;
      return completer.future;
    }
    return nextStartResult;
  }

  @override
  Future<void> stopListening() async {
    stopListeningCalls += 1;
  }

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

  test('Automatic voice session: lifecycle states, duplicate prevention, TTS/STT coordination, timeout/retry, errors, and mic cleanup', () async {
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
    int exploreCategoryCalls = 0;
    final fakeExploreRepo = FakeRecommendationRepository(({
      required double latitude,
      required double longitude,
      String? focusCategory,
      String? tripPurpose,
      bool isMore = false,
    }) async {
      if (focusCategory == 'cafe') {
        exploreCategoryCalls += 1;
      }
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: const [
          RecommendationItem(
            place: CanonicalPlace(
              placeId: 'p-auto-1',
              provider: 'local_fixture',
              name: 'Auto Cafe',
              category: 'cafe',
              latitude: 10.061,
              longitude: 76.621,
              distanceMeters: 150.0,
              attribution: 'Synthetic',
            ),
            score: 0.9,
            reasons: ['Matches your cafe preference'],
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

    // 1. TTS/STT coordination: opening voice session stops active TTS immediately
    await voice.announceTurnInstruction(
      stepKey: 'r1:0',
      instruction: 'Turn left onto NH 85',
      distanceMeters: 120,
    );
    expect(container.read(voiceProvider).isSpeaking, isTrue);

    final startCompleter = Completer<StartListeningResult>();
    fakeEngine.pendingStartCompleter = startCompleter;
    final beginFuture = voice.beginVoiceInputSession();
    await Future<void>.delayed(Duration.zero);

    expect(fakeEngine.stopSpeakingCalls, greaterThanOrEqualTo(1));
    expect(container.read(voiceProvider).isSpeaking, isFalse);
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.initializing,
    );

    // While mic is initializing/active, proactive TTS & turn guidance must NOT interrupt!
    final blockedRec = await voice.announceEligibleRecommendation(
      container.read(exploreProvider).visibleItems,
    );
    expect(blockedRec, isFalse);
    final blockedTurn = await voice.announceTurnInstruction(
      stepKey: 'r1:1',
      instruction: 'Turn right',
      distanceMeters: 100,
    );
    expect(blockedTurn, isFalse);

    // Complete mic init -> listening -> speechDetected -> processing -> recognized
    startCompleter.complete((
      started: true,
      error: null,
      permanentlyDenied: false,
    ));
    await beginFuture;
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.listening,
    );
    expect(container.read(voiceProvider).isListening, isTrue);

    fakeEngine.onSttSpeechDetected?.call();
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.speechDetected,
    );

    fakeEngine.onSttResult?.call('Find', false);
    expect(container.read(voiceProvider).liveTranscript, 'Find');
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.speechDetected,
    );

    fakeEngine.onSttProcessing?.call();
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.processing,
    );

    // 2. Final result automatically processes AND duplicate final callback is ignored!
    fakeEngine.onSttResult?.call('Find cafes', true, confidence: 0.92);
    fakeEngine.onSttResult?.call('Find cafes', true, confidence: 0.92);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(exploreCategoryCalls, 1);
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.speaking,
    );
    fakeEngine.onTtsStateChanged?.call(false);
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.recognized,
    );
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Auto Cafe'),
    );

    // 3. Silence timeout -> timeout state -> retryListening resumes listening
    await voice.retryListening();
    fakeEngine.onSttError?.call(
      'No speech detected. Tap Retry to speak again.',
      isTimeout: true,
    );
    expect(container.read(voiceProvider).inputStatus, VoiceInputStatus.timeout);
    expect(container.read(voiceProvider).isListening, isFalse);

    await voice.retryListening();
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.listening,
    );
    expect(container.read(voiceProvider).isListening, isTrue);

    // 4. Recognition error -> error state
    fakeEngine.onSttError?.call(
      'Speech service network error.',
      isTimeout: false,
    );
    expect(container.read(voiceProvider).inputStatus, VoiceInputStatus.error);
    expect(
      container.read(voiceProvider).errorMessage,
      contains('network error'),
    );

    // 5. Permission denied (temporary) -> permissionDenied state
    fakeEngine.nextStartResult = (
      started: false,
      error: 'Microphone permission denied.',
      permanentlyDenied: false,
    );
    await voice.retryListening();
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.permissionDenied,
    );
    expect(container.read(voiceProvider).micPermanentlyDenied, isFalse);

    // 6. Session close releases microphone cleanly
    fakeEngine.nextStartResult = (
      started: true,
      error: null,
      permanentlyDenied: false,
    );
    await voice.retryListening();
    expect(container.read(voiceProvider).isListening, isTrue);
    final stopsBeforeClose = fakeEngine.stopListeningCalls;
    await voice.endVoiceInputSession();
    expect(fakeEngine.stopListeningCalls, greaterThan(stopsBeforeClose));
    expect(container.read(voiceProvider).isListening, isFalse);
    expect(container.read(voiceProvider).inputStatus, VoiceInputStatus.idle);
    expect(container.read(voiceProvider).isSessionOpen, isFalse);
  });

  test('Automatic voice session: lifecycle states, duplicate prevention, TTS/STT coordination, timeout/retry, errors, and mic cleanup', () async {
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
    int exploreCategoryCalls = 0;
    final fakeExploreRepo = FakeRecommendationRepository(({
      required double latitude,
      required double longitude,
      String? focusCategory,
      String? tripPurpose,
      bool isMore = false,
    }) async {
      if (focusCategory == 'cafe') {
        exploreCategoryCalls += 1;
      }
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: const [
          RecommendationItem(
            place: CanonicalPlace(
              placeId: 'p-auto-1',
              provider: 'local_fixture',
              name: 'Auto Cafe',
              category: 'cafe',
              latitude: 10.061,
              longitude: 76.621,
              distanceMeters: 150.0,
              attribution: 'Synthetic',
            ),
            score: 0.9,
            reasons: ['Matches your cafe preference'],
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

    // 1. TTS/STT coordination: opening voice session stops active TTS immediately
    await voice.announceTurnInstruction(
      stepKey: 'r1:0',
      instruction: 'Turn left onto NH 85',
      distanceMeters: 120,
    );
    expect(container.read(voiceProvider).isSpeaking, isTrue);

    final startCompleter = Completer<StartListeningResult>();
    fakeEngine.pendingStartCompleter = startCompleter;
    final beginFuture = voice.beginVoiceInputSession();
    await Future<void>.delayed(Duration.zero);

    expect(fakeEngine.stopSpeakingCalls, greaterThanOrEqualTo(1));
    expect(container.read(voiceProvider).isSpeaking, isFalse);
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.initializing,
    );

    // While mic is initializing/active, proactive TTS & turn guidance must NOT interrupt!
    final blockedRec = await voice.announceEligibleRecommendation(
      container.read(exploreProvider).visibleItems,
    );
    expect(blockedRec, isFalse);
    final blockedTurn = await voice.announceTurnInstruction(
      stepKey: 'r1:1',
      instruction: 'Turn right',
      distanceMeters: 100,
    );
    expect(blockedTurn, isFalse);

    // Complete mic init -> listening -> speechDetected -> processing -> recognized
    startCompleter.complete((
      started: true,
      error: null,
      permanentlyDenied: false,
    ));
    await beginFuture;
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.listening,
    );
    expect(container.read(voiceProvider).isListening, isTrue);

    fakeEngine.onSttSpeechDetected?.call();
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.speechDetected,
    );

    fakeEngine.onSttResult?.call('Find', false);
    expect(container.read(voiceProvider).liveTranscript, 'Find');
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.speechDetected,
    );

    fakeEngine.onSttProcessing?.call();
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.processing,
    );

    // 2. Final result automatically processes AND duplicate final callback is ignored!
    fakeEngine.onSttResult?.call('Find cafes', true, confidence: 0.92);
    fakeEngine.onSttResult?.call('Find cafes', true, confidence: 0.92);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(exploreCategoryCalls, 1);
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.speaking,
    );
    fakeEngine.onTtsStateChanged?.call(false);
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.recognized,
    );
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Auto Cafe'),
    );

    // 3. Silence timeout -> timeout state -> retryListening resumes listening
    await voice.retryListening();
    fakeEngine.onSttError?.call(
      'No speech detected. Tap Retry to speak again.',
      isTimeout: true,
    );
    expect(container.read(voiceProvider).inputStatus, VoiceInputStatus.timeout);
    expect(container.read(voiceProvider).isListening, isFalse);

    await voice.retryListening();
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.listening,
    );
    expect(container.read(voiceProvider).isListening, isTrue);

    // 4. Recognition error -> error state
    fakeEngine.onSttError?.call(
      'Speech service network error.',
      isTimeout: false,
    );
    expect(container.read(voiceProvider).inputStatus, VoiceInputStatus.error);
    expect(
      container.read(voiceProvider).errorMessage,
      contains('network error'),
    );

    // 5. Permission denied (temporary) -> permissionDenied state
    fakeEngine.nextStartResult = (
      started: false,
      error: 'Microphone permission denied.',
      permanentlyDenied: false,
    );
    await voice.retryListening();
    expect(
      container.read(voiceProvider).inputStatus,
      VoiceInputStatus.permissionDenied,
    );
    expect(container.read(voiceProvider).micPermanentlyDenied, isFalse);

    // 6. Session close releases microphone cleanly
    fakeEngine.nextStartResult = (
      started: true,
      error: null,
      permanentlyDenied: false,
    );
    await voice.retryListening();
    expect(container.read(voiceProvider).isListening, isTrue);
    final stopsBeforeClose = fakeEngine.stopListeningCalls;
    await voice.endVoiceInputSession();
    expect(fakeEngine.stopListeningCalls, greaterThan(stopsBeforeClose));
    expect(container.read(voiceProvider).isListening, isFalse);
    expect(container.read(voiceProvider).inputStatus, VoiceInputStatus.idle);
    expect(container.read(voiceProvider).isSessionOpen, isFalse);
  });

  test('Conversational agent & hands-free: voice destination search, ETA, route switch, start navigation, and auto-resume only while sheet open', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final fakeEngine = FakeVoiceEngineService();
    final fakeLocation = FakeLocationService(
      currentFix: UserLocation(
        latitude: 10.06,
        longitude: 76.62,
        accuracyMeters: 12.0,
        timestamp: DateTime.now(),
      ),
    );
    const fastestRoute = RoutePlan(
      routeId: 'ors-0',
      label: 'Fastest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.06, longitude: 76.62),
        RoutePoint(latitude: 10.09, longitude: 77.06),
      ],
      distanceMeters: 50200.0,
      durationSeconds: 3000.0,
      steps: [
        RouteStep(
          instruction: 'Head east on NH 85',
          distanceMeters: 500.0,
          durationSeconds: 45.0,
        ),
      ],
      attribution: '© openrouteservice by HeiGIT',
    );
    const shortestRoute = RoutePlan(
      routeId: 'ors-1',
      label: 'Shortest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.06, longitude: 76.62),
        RoutePoint(latitude: 10.08, longitude: 76.85),
        RoutePoint(latitude: 10.09, longitude: 77.06),
      ],
      distanceMeters: 47100.0,
      durationSeconds: 3300.0,
      steps: [
        RouteStep(
          instruction: 'Take northern bypass',
          distanceMeters: 400.0,
          durationSeconds: 40.0,
        ),
      ],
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
              recommendations: const [],
              limitedMode: false,
              providerUsed: 'ors+geoapify',
              attribution: 'ORS',
              route: fastestRoute,
            );
          },
      onFetchAlternatives:
          ({
            required double originLat,
            required double originLng,
            required GeocodeCandidate destination,
            required RouteOptionsModel options,
          }) async {
            return const RouteAlternativesResult(
              selectedRoute: fastestRoute,
              alternatives: [fastestRoute, shortestRoute],
              limitedMode: false,
              providerUsed: 'ors',
              attribution: 'ORS',
            );
          },
    );

    final container = ProviderContainer(
      overrides: [
        voiceEngineServiceProvider.overrideWithValue(fakeEngine),
        locationServiceProvider.overrideWithValue(fakeLocation),
        destinationRepositoryProvider.overrideWithValue(fakeDestRepo),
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

    // 1. Open voice session (auto-listens) & say "Take me to Munnar"
    await voice.beginVoiceInputSession();
    final startsAfterOpen = fakeEngine.startListeningCalls;
    await voice.submitUtterance('Take me to Munnar');

    expect(
      container.read(destinationProvider).activeDestination?.name,
      'Munnar Town',
    );
    expect(container.read(destinationProvider).alternatives, hasLength(2));
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Route preview ready to Munnar Town'),
    );

    // 2. Hands-free auto-resume: finishing TTS while sheet is open resumes listening automatically!
    fakeEngine.onTtsStateChanged?.call(false);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(fakeEngine.startListeningCalls, greaterThan(startsAfterOpen));

    // 3. Switch to alternative 2 by voice
    await voice.submitUtterance('Switch to alternative 2');
    expect(container.read(destinationProvider).routePlan?.routeId, 'ors-1');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Shortest'),
    );

    // 4. Ask ETA by voice
    await voice.submitUtterance('What is my ETA?');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('47.1 km'),
    );

    // 5. Start navigation by voice -> preserves selected Shortest route!
    await voice.submitUtterance('Start navigation');
    expect(container.read(journeyProvider).isActive, isTrue);
    expect(container.read(journeyProvider).routePlan?.routeId, 'ors-1');

    // 6. Close sheet -> TTS completion must NOT auto-resume mic in background!
    await voice.endVoiceInputSession();
    final startsAfterClose = fakeEngine.startListeningCalls;
    fakeEngine.onTtsStateChanged?.call(false);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(fakeEngine.startListeningCalls, startsAfterClose);
  });

  test('Conversational agent & hands-free: voice destination search, ETA, route switch, start navigation, and auto-resume only while sheet open', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final fakeEngine = FakeVoiceEngineService();
    final fakeLocation = FakeLocationService(
      currentFix: UserLocation(
        latitude: 10.06,
        longitude: 76.62,
        accuracyMeters: 12.0,
        timestamp: DateTime.now(),
      ),
    );
    const fastestRoute = RoutePlan(
      routeId: 'ors-0',
      label: 'Fastest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.06, longitude: 76.62),
        RoutePoint(latitude: 10.09, longitude: 77.06),
      ],
      distanceMeters: 50200.0,
      durationSeconds: 3000.0,
      steps: [
        RouteStep(
          instruction: 'Head east on NH 85',
          distanceMeters: 500.0,
          durationSeconds: 45.0,
        ),
      ],
      attribution: '© openrouteservice by HeiGIT',
    );
    const shortestRoute = RoutePlan(
      routeId: 'ors-1',
      label: 'Shortest',
      provider: 'ors',
      geometryPoints: [
        RoutePoint(latitude: 10.06, longitude: 76.62),
        RoutePoint(latitude: 10.08, longitude: 76.85),
        RoutePoint(latitude: 10.09, longitude: 77.06),
      ],
      distanceMeters: 47100.0,
      durationSeconds: 3300.0,
      steps: [
        RouteStep(
          instruction: 'Take northern bypass',
          distanceMeters: 400.0,
          durationSeconds: 40.0,
        ),
      ],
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
              recommendations: const [],
              limitedMode: false,
              providerUsed: 'ors+geoapify',
              attribution: 'ORS',
              route: fastestRoute,
            );
          },
      onFetchAlternatives:
          ({
            required double originLat,
            required double originLng,
            required GeocodeCandidate destination,
            required RouteOptionsModel options,
          }) async {
            return const RouteAlternativesResult(
              selectedRoute: fastestRoute,
              alternatives: [fastestRoute, shortestRoute],
              limitedMode: false,
              providerUsed: 'ors',
              attribution: 'ORS',
            );
          },
    );

    final container = ProviderContainer(
      overrides: [
        voiceEngineServiceProvider.overrideWithValue(fakeEngine),
        locationServiceProvider.overrideWithValue(fakeLocation),
        destinationRepositoryProvider.overrideWithValue(fakeDestRepo),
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

    // 1. Open voice session (auto-listens) & say "Take me to Munnar"
    await voice.beginVoiceInputSession();
    final startsAfterOpen = fakeEngine.startListeningCalls;
    await voice.submitUtterance('Take me to Munnar');

    expect(
      container.read(destinationProvider).activeDestination?.name,
      'Munnar Town',
    );
    expect(container.read(destinationProvider).alternatives, hasLength(2));
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Route preview ready to Munnar Town'),
    );

    // 2. Hands-free auto-resume: finishing TTS while sheet is open resumes listening automatically!
    fakeEngine.onTtsStateChanged?.call(false);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(fakeEngine.startListeningCalls, greaterThan(startsAfterOpen));

    // 3. Switch to alternative 2 by voice
    await voice.submitUtterance('Switch to alternative 2');
    expect(container.read(destinationProvider).routePlan?.routeId, 'ors-1');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Shortest'),
    );

    // 4. Ask ETA by voice
    await voice.submitUtterance('What is my ETA?');
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('47.1 km'),
    );

    // 5. Start navigation by voice -> preserves selected Shortest route!
    await voice.submitUtterance('Start navigation');
    expect(container.read(journeyProvider).isActive, isTrue);
    expect(container.read(journeyProvider).routePlan?.routeId, 'ors-1');

    // 6. Close sheet -> TTS completion must NOT auto-resume mic in background!
    await voice.endVoiceInputSession();
    final startsAfterClose = fakeEngine.startListeningCalls;
    fakeEngine.onTtsStateChanged?.call(false);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(fakeEngine.startListeningCalls, startsAfterClose);
  });

  test('Hybrid Gemini voice brain: urgent commands stay local, natural speech calls backend tool action, offline falls back cleanly', () async {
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
    var exploreRestaurantCalls = 0;
    final fakeExploreRepo = FakeRecommendationRepository(({
      required double latitude,
      required double longitude,
      String? focusCategory,
      String? tripPurpose,
      bool isMore = false,
    }) async {
      if (focusCategory == 'restaurant') {
        exploreRestaurantCalls += 1;
      }
      return RecommendationFeed(
        mode: 'explore',
        generatedAt: DateTime.now().toUtc(),
        recommendations: const [
          RecommendationItem(
            place: CanonicalPlace(
              placeId: 'p-dosa',
              provider: 'geoapify',
              name: 'Malabar Spice Kitchen',
              category: 'restaurant',
              latitude: 10.062,
              longitude: 76.623,
              distanceMeters: 420,
              attribution: 'Geoapify',
            ),
            score: 0.91,
            reasons: ['Matches your preference'],
          ),
        ],
        limitedMode: false,
        providerUsed: 'geoapify',
        attribution: 'Geoapify',
      );
    });

    final converseCalls = <String>[];
    VoiceAgentPlan? nextPlan;
    final fakeVoiceRepo = _FakeVoiceRepository((utterance, recentTurns) async {
      converseCalls.add(utterance);
      return nextPlan;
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
          (ref) =>
              VoiceNotifier(ref, fakeEngine, voiceRepository: fakeVoiceRepo),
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

    // 1. Urgent local fast-path ("Mute voice") must bypass backend completely
    await voice.submitUtterance('Mute voice');
    expect(converseCalls, isEmpty);
    expect(container.read(voiceProvider).isMuted, isTrue);
    await voice.submitUtterance('Unmute voice');
    expect(converseCalls, isEmpty);
    expect(container.read(voiceProvider).isMuted, isFalse);

    // 2. Natural conversational utterance -> calls Gemini backend -> executes shared explore service!
    nextPlan = const VoiceAgentPlan(
      action: 'find_category',
      reply: 'Looking for restaurants nearby.',
      category: 'restaurant',
      providerUsed: 'gemini',
      fallbackUsed: false,
    );
    await voice.submitUtterance(
      'I am really starving, anywhere good around here?',
    );
    expect(converseCalls, hasLength(1));
    expect(exploreRestaurantCalls, 1);
    expect(
      container.read(voiceProvider).lastAssistantReply,
      contains('Malabar Spice Kitchen'),
    );

    // 3. Ambiguous utterance -> backend returns clarify -> speaks clarification without guessing
    nextPlan = const VoiceAgentPlan(
      action: 'clarify',
      reply: 'Would you like to add Malabar Spice Kitchen as a stop?',
      providerUsed: 'gemini',
      fallbackUsed: false,
    );
    await voice.submitUtterance('Go ahead and do that for me please');
    expect(converseCalls, hasLength(2));
    expect(
      container.read(voiceProvider).lastAssistantReply,
      'Would you like to add Malabar Spice Kitchen as a stop?',
    );

    // 4. Offline / null fallback -> still handled gracefully by local parser
    nextPlan = null;
    await voice.submitUtterance(
      'Can you please find a nearby cafe for me right now?',
    );
    expect(converseCalls, hasLength(3));
    expect(container.read(voiceProvider).lastAssistantReply, isNotEmpty);
  });
}

class _FakeVoiceRepository extends VoiceRepository {
  _FakeVoiceRepository(this._handler) : super(Dio());

  final Future<VoiceAgentPlan?> Function(
    String utterance,
    List<VoiceTurnEntry> recentTurns,
  )
  _handler;

  @override
  Future<VoiceAgentPlan?> converse({
    required String utterance,
    required String mode,
    String? destinationName,
    int? remainingDistanceM,
    int? remainingDurationS,
    String? nextInstruction,
    List<String> plannedStops = const [],
    List<String> preferredCategories = const [],
    String? dietaryPreference,
    String? budgetPreference,
    List<RecommendationItem> visibleRecommendations = const [],
    List<VoiceTurnEntry> recentTurns = const [],
    String? lastMentionedPlaceId,
  }) {
    return _handler(utterance, recentTurns);
  }
}

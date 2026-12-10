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
import 'package:routewise/data/repositories/health_repository.dart';
import 'package:routewise/data/repositories/journey_repository.dart';
import 'package:routewise/data/repositories/recommendation_repository.dart';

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
    'Phase 6: Mic FAB opens VoiceAssistantSheet, shows transcript & spoken reply, filters feed, and stops speaking',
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
                placeId: 'p-cafe-1',
                provider: 'local_fixture',
                name: 'Town Corner Cafe',
                category: 'cafe',
                latitude: 10.061,
                longitude: 76.621,
                distanceMeters: 220.0,
                attribution: 'Synthetic',
              ),
              score: 0.88,
              reasons: ['Matches your cafe preference'],
            ),
          ],
          limitedMode: false,
          providerUsed: 'local_fixture',
          attribution: 'Synthetic',
        );
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthRepositoryProvider.overrideWithValue(_OkHealthRepo()),
            locationServiceProvider.overrideWithValue(fakeLocation),
            recommendationRepositoryProvider.overrideWithValue(fakeExploreRepo),
            journeyRepositoryProvider.overrideWithValue(
              FakeJourneyRepository(),
            ),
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

      // Tap Mic FAB -> opens push-to-talk VoiceAssistantSheet
      expect(find.byKey(const Key('voice_mic_fab')), findsOneWidget);
      await tester.tap(find.byKey(const Key('voice_mic_fab')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('voice_assistant_sheet')), findsOneWidget);

      // Submit a voice/text request ("Find cafes")
      await tester.enterText(
        find.byKey(const Key('voice_text_input')),
        'Find cafes',
      );
      await tester.tap(find.byKey(const Key('voice_send_button')));
      await tester.pumpAndSettle();

      // Visible transcript + spoken reply + Stop speaking control
      expect(find.text('You: Find cafes'), findsOneWidget);
      expect(find.textContaining('Town Corner Cafe'), findsWidgets);
      expect(
        find.byKey(const Key('sheet_stop_speaking_button')),
        findsOneWidget,
      );

      // Tap Stop speaking -> silences TTS immediately
      await tester.tap(find.byKey(const Key('sheet_stop_speaking_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sheet_stop_speaking_button')), findsNothing);

      // Permanently denied mic permission shows Open App Settings recovery button
      fakeEngine.nextStartResult = (
        started: false,
        error: 'Microphone permission is permanently denied.',
        permanentlyDenied: true,
      );
      await tester.tap(find.byKey(const Key('voice_ptt_button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('voice_open_settings_button')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('voice_open_settings_button')));
      await tester.pumpAndSettle();
      expect(fakeEngine.openAppSettingsCalls, 1);
    },
  );

  testWidgets(
    'Automatic voice sheet: auto-starts listening on open, shows states/timeout/retry, and releases mic on close',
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
                placeId: 'p-cafe-auto',
                provider: 'local_fixture',
                name: 'Auto Listen Cafe',
                category: 'cafe',
                latitude: 10.061,
                longitude: 76.621,
                distanceMeters: 180.0,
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

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            healthRepositoryProvider.overrideWithValue(_OkHealthRepo()),
            locationServiceProvider.overrideWithValue(fakeLocation),
            recommendationRepositoryProvider.overrideWithValue(fakeExploreRepo),
            journeyRepositoryProvider.overrideWithValue(
              FakeJourneyRepository(),
            ),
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

      // 1. Phase 4: Default hands-free listening starts automatically on launch!
      expect(fakeEngine.startListeningCalls, greaterThanOrEqualTo(1));
      expect(
        find.byKey(const Key('voice_hands_free_status_pill')),
        findsOneWidget,
      );

      // Opening voice sheet attaches interactive session with live Listening state
      final callsBeforeSheet = fakeEngine.startListeningCalls;
      await tester.tap(find.byKey(const Key('voice_mic_fab')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('voice_assistant_sheet')), findsOneWidget);
      expect(fakeEngine.startListeningCalls, greaterThan(callsBeforeSheet));
      expect(find.text('Listening...'), findsOneWidget);

      // 2. Speech detected UI state
      fakeEngine.onSttSpeechDetected?.call();
      await tester.pump();
      expect(find.text('Speech detected...'), findsOneWidget);

      // 3. Timeout shows "No speech detected" + Retry button, and Retry restarts mic
      fakeEngine.onSttError?.call(
        'No speech detected. Tap Retry to speak again.',
        isTimeout: true,
      );
      await tester.pumpAndSettle();
      expect(find.text('No speech detected'), findsOneWidget);
      expect(find.byKey(const Key('voice_retry_button')), findsOneWidget);

      final callsBeforeRetry = fakeEngine.startListeningCalls;
      await tester.tap(find.byKey(const Key('voice_retry_button')));
      await tester.pumpAndSettle();
      expect(fakeEngine.startListeningCalls, greaterThan(callsBeforeRetry));
      expect(find.text('Listening...'), findsOneWidget);

      // 4. Closing sheet automatically releases microphone resources
      final stopsBeforeClose = fakeEngine.stopListeningCalls;
      Navigator.of(
        tester.element(find.byKey(const Key('voice_assistant_sheet'))),
      ).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('voice_assistant_sheet')), findsNothing);
      expect(fakeEngine.stopListeningCalls, greaterThan(stopsBeforeClose));
    },
  );
}

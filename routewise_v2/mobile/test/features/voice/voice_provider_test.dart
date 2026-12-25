import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:routewise_v2/features/travel/travel_models.dart';
import 'package:routewise_v2/features/travel/travel_providers.dart';
import 'package:routewise_v2/features/voice/voice_intent_parser.dart';
import 'package:routewise_v2/features/voice/voice_provider.dart';

class _FakeVoiceAdapter implements VoicePlatformAdapter {
  final List<String> spoken = [];
  bool stoppedSpeaking = false;
  bool micGranted = true;

  @override
  void bindCallbacks({
    required void Function(String text, bool isFinal) onTranscript,
    required void Function(bool listening) onListeningChanged,
    required void Function() onSpeechFinished,
    required void Function(String message) onError,
  }) {}

  @override
  Future<bool> requestMicPermission() async => micGranted;

  @override
  Future<bool> speak(String text) async {
    spoken.add(text);
    return false;
  }

  @override
  Future<void> startListening() async {}

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> stopSpeaking() async {
    stoppedSpeaking = true;
  }
}

void main() {
  group('VoiceIntentParser', () {
    test('parses core RouteWise travel commands deterministically', () {
      final p1 = VoiceIntentParser.parse('Find a vegetarian restaurant nearby');
      expect(p1.type, VoiceIntentType.findCategory);
      expect(p1.category, 'food');
      expect(p1.dietaryFilter, 'vegetarian');

      final p2 = VoiceIntentParser.parse('Show fuel stations on my route');
      expect(p2.type, VoiceIntentType.findCategory);
      expect(p2.category, 'fuel');

      expect(
        VoiceIntentParser.parse('How far is this place?').type,
        VoiceIntentType.askDistance,
      );
      expect(
        VoiceIntentParser.parse('Add this place as a stop').type,
        VoiceIntentType.addStop,
      );
      expect(
        VoiceIntentParser.parse('Skip this stop').type,
        VoiceIntentType.skipStop,
      );
      expect(
        VoiceIntentParser.parse('Continue to my destination').type,
        VoiceIntentType.continueToDestination,
      );
      expect(
        VoiceIntentParser.parse('Show me other recommendations').type,
        VoiceIntentType.showOtherRecommendations,
      );
    });
  });

  group('VoiceController confirmation gate & proactive announcements', () {
    test(
      'requires explicit confirmation before adding a stop (Rule R12)',
      () async {
        final fakeAdapter = _FakeVoiceAdapter();
        const rec = RecommendationItemModel(
          place: PlaceModel(
            placeId: 'p_stop_1',
            name: 'Malabar Spice Kitchen',
            latitude: 9.96,
            longitude: 76.29,
          ),
          canonicalCategory: 'food',
          unmapped: false,
          gpsDistanceMeters: 850,
          detourDurationSeconds: 240,
          finalScore: 0.84,
          baseScore: 0.80,
          explanation: '+4 min detour, rated 4.6',
          eligibleForAnnouncement: true,
        );

        final container = ProviderContainer(
          overrides: [
            voicePlatformAdapterProvider.overrideWithValue(fakeAdapter),
            preferencesProvider.overrideWith(_StaticPreferencesController.new),
          ],
        );
        addTearDown(container.dispose);

        // Seed active recommendations in travel session
        container
            .read(travelSessionProvider.notifier)
            .state = const TravelSessionState(
          recommendations: [rec],
          bestRecommendation: rec,
          selectedPlaceId: 'p_stop_1',
        );

        // Asking to add stop must set pendingAction and NOT mutate immediately
        await container
            .read(voiceProvider.notifier)
            .handleCommand('Add this place as a stop');
        final afterAsk = container.read(voiceProvider);
        expect(afterAsk.pendingAction, isNotNull);
        expect(afterAsk.pendingAction!.type, PendingVoiceActionType.addStop);
        expect(
          afterAsk.assistantReply,
          contains('Confirm adding Malabar Spice Kitchen'),
        );

        // Saying "no" cancels without mutating
        await container.read(voiceProvider.notifier).handleCommand('no');
        expect(container.read(voiceProvider).pendingAction, isNull);

        // Proactive announcement speaks once and deduplicates repeat place_id
        await container
            .read(voiceProvider.notifier)
            .maybeAnnounceProactively(container.read(travelSessionProvider));
        final countAfterFirst = fakeAdapter.spoken.length;
        await container
            .read(voiceProvider.notifier)
            .maybeAnnounceProactively(container.read(travelSessionProvider));
        expect(fakeAdapter.spoken.length, countAfterFirst);
      },
    );
  });
}

class _StaticPreferencesController extends PreferencesController {
  @override
  Future<UserPreferencesModel> build() async => const UserPreferencesModel();
}

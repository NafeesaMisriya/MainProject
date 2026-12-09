import 'package:flutter_test/flutter_test.dart';

import 'package:routewise/features/voice/domain/voice_intent_parser.dart';

void main() {
  const parser = VoiceIntentParser();

  test('parses category discovery intents', () {
    final cafe = parser.parse('Find cafes nearby');
    expect(cafe.type, VoiceIntentType.findCategory);
    expect(cafe.category, 'cafe');

    final fuel = parser.parse('Any petrol station around here?');
    expect(fuel.type, VoiceIntentType.findCategory);
    expect(fuel.category, 'fuel');

    final scenic = parser.parse('Show scenic viewpoints');
    expect(scenic.type, VoiceIntentType.findCategory);
    expect(scenic.category, 'tourist_attraction');
  });

  test('parses trip purpose, closer, more, and reset intents', () {
    final purpose = parser.parse('I need a quick stop');
    expect(purpose.type, VoiceIntentType.findPurpose);
    expect(purpose.tripPurpose, 'quick_stop');

    expect(parser.parse('Something closer').type, VoiceIntentType.findCloser);
    expect(parser.parse('Show more options').type, VoiceIntentType.showMore);
    expect(
      parser.parse('Back to all nearby').type,
      VoiceIntentType.resetFilter,
    );
  });

  test(
    'parses ordinals, deictic references, why, repeat, stop, and maps handoff',
    () {
      final addSecond = parser.parse('Add the second one as a stop');
      expect(addSecond.type, VoiceIntentType.addStopOrNavigate);
      expect(addSecond.ordinalIndex, 1);

      final navDeictic = parser.parse('Navigate there');
      expect(navDeictic.type, VoiceIntentType.addStopOrNavigate);
      expect(navDeictic.usesDeicticReference, isTrue);

      final whyFirst = parser.parse('Why the first place?');
      expect(whyFirst.type, VoiceIntentType.whyPlace);
      expect(whyFirst.ordinalIndex, 0);

      expect(parser.parse('Say that again').type, VoiceIntentType.repeatLast);
      expect(parser.parse('Stop speaking').type, VoiceIntentType.stopSpeaking);
      expect(parser.parse('Skip this stop').type, VoiceIntentType.skipStop);
      expect(
        parser.parse('Open in Google Maps').type,
        VoiceIntentType.openInMaps,
      );
    },
  );

  test('returns unknown without guessing on ambiguous gibberish', () {
    final unknown = parser.parse('purple elephant umbrella');
    expect(unknown.type, VoiceIntentType.unknown);
    expect(unknown.category, isNull);
    expect(unknown.ordinalIndex, isNull);
  });
}

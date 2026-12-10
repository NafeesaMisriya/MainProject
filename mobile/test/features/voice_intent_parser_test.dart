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

  test('parses conversational Siri-like navigation, ETA, route switching, and help commands', () {
    final toMunnar = parser.parse('Take me to Munnar please');
    expect(toMunnar.type, VoiceIntentType.navigateToDestination);
    expect(toMunnar.destinationQuery, 'munnar');

    final toMall = parser.parse('Directions to Lulu Mall Kochi');
    expect(toMall.type, VoiceIntentType.navigateToDestination);
    expect(toMall.destinationQuery, 'lulu mall kochi');

    expect(
      parser.parse('Start navigation').type,
      VoiceIntentType.startNavigation,
    );
    expect(parser.parse("Let's go").type, VoiceIntentType.startNavigation);
    expect(
      parser.parse('Stop navigation').type,
      VoiceIntentType.clearDestination,
    );
    expect(parser.parse('What is my ETA?').type, VoiceIntentType.tripStatus);
    expect(parser.parse('How far is it?').type, VoiceIntentType.tripStatus);
    expect(
      parser.parse('What is my next turn?').type,
      VoiceIntentType.nextTurn,
    );
    expect(parser.parse('Where am I?').type, VoiceIntentType.whereAmI);

    final shortest = parser.parse('Switch to the shortest route');
    expect(shortest.type, VoiceIntentType.selectRouteOption);
    expect(shortest.routePreference, 'shortest');

    final noTolls = parser.parse('Avoid tolls');
    expect(noTolls.type, VoiceIntentType.selectRouteOption);
    expect(noTolls.avoidTolls, isTrue);

    final alt2 = parser.parse('Switch to alternative 2');
    expect(alt2.type, VoiceIntentType.selectRouteOption);
    expect(alt2.alternativeIndex, 1);

    final saveFirst = parser.parse('Bookmark the first one');
    expect(saveFirst.type, VoiceIntentType.savePlace);
    expect(saveFirst.ordinalIndex, 0);

    expect(parser.parse('What can you do?').type, VoiceIntentType.help);
  });
}

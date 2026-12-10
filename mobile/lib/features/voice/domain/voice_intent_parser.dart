import 'package:flutter/foundation.dart';

enum VoiceIntentType {
  findCategory,
  findPurpose,
  showMore,
  findCloser,
  resetFilter,
  whyPlace,
  repeatLast,
  addStopOrNavigate,
  navigateToDestination,
  startNavigation,
  clearDestination,
  tripStatus,
  nextTurn,
  whereAmI,
  selectRouteOption,
  savePlace,
  recommendGeneral,
  leastDetour,
  askDetourOrDistance,
  askPlaceDetails,
  endSession,
  resumeListening,
  dismissPlace,
  help,
  skipStop,
  completeStop,
  openInMaps,
  stopSpeaking,
  muteVoice,
  unmuteVoice,
  unknown,
}

@immutable
class ParsedVoiceIntent {
  const ParsedVoiceIntent({
    required this.type,
    required this.rawTranscript,
    this.category,
    this.tripPurpose,
    this.ordinalIndex,
    this.usesDeicticReference = false,
    this.destinationQuery,
    this.routePreference,
    this.avoidTolls,
    this.avoidHighways,
    this.alternativeIndex,
    this.detailTopic,
  });

  final VoiceIntentType type;
  final String rawTranscript;
  final String? category;
  final String? tripPurpose;

  /// 0-based index when user says "first" / "second" / "third".
  final int? ordinalIndex;

  /// True when user says "that one", "this one", "there", or "it".
  final bool usesDeicticReference;

  /// Free-text destination extracted from e.g. "Take me to Munnar".
  final String? destinationQuery;

  /// Route preference ('fastest' | 'shortest' | 'easiest') for route switching.
  final String? routePreference;
  final bool? avoidTolls;
  final bool? avoidHighways;

  /// 0-based alternative index (e.g. "alternative 2" -> 1).
  final int? alternativeIndex;

  /// Requested detail topic ('highlights' | 'rating' | 'budget' | 'dishes' | 'hours' | 'general').
  final String? detailTopic;
}

/// Deterministic, zero-cost intent & entity parser for RouteWise voice commands (Rule 4).
class VoiceIntentParser {
  const VoiceIntentParser();

  static const Map<String, String> _categorySynonyms = <String, String>{
    'cafe': 'cafe',
    'cafes': 'cafe',
    'coffee': 'cafe',
    'tea': 'cafe',
    'chai': 'cafe',
    'bakery': 'cafe',
    'snack': 'cafe',
    'snacks': 'cafe',
    'restaurant': 'restaurant',
    'restaurants': 'restaurant',
    'food': 'restaurant',
    'eat': 'restaurant',
    'hungry': 'restaurant',
    'starving': 'restaurant',
    'dining': 'restaurant',
    'lunch': 'restaurant',
    'dinner': 'restaurant',
    'breakfast': 'restaurant',
    'fuel': 'fuel',
    'petrol': 'fuel',
    'petrol pump': 'fuel',
    'gas': 'fuel',
    'gas station': 'fuel',
    'diesel': 'fuel',
    'ev charging': 'fuel',
    'charging': 'fuel',
    'viewpoint': 'tourist_attraction',
    'viewpoints': 'tourist_attraction',
    'scenic': 'tourist_attraction',
    'attraction': 'tourist_attraction',
    'attractions': 'tourist_attraction',
    'sightseeing': 'tourist_attraction',
    'places to visit': 'tourist_attraction',
    'tourist': 'tourist_attraction',
    'waterfall': 'tourist_attraction',
    'park': 'park',
    'parks': 'park',
    'pharmacy': 'pharmacy',
    'medicine': 'pharmacy',
    'medical': 'pharmacy',
    'chemist': 'pharmacy',
    'hospital': 'hospital',
    'clinic': 'hospital',
    'doctor': 'hospital',
    'atm': 'atm',
    'bank': 'atm',
    'cash': 'atm',
    'hotel': 'hotel',
    'hotels': 'hotel',
    'stay': 'hotel',
    'lodging': 'hotel',
    'room': 'hotel',
    'parking': 'parking',
    'restroom': 'restroom',
    'toilet': 'restroom',
    'washroom': 'restroom',
  };

  static const Map<String, String> _purposeSynonyms = <String, String>{
    'quick stop': 'quick_stop',
    'pit stop': 'quick_stop',
    'short break': 'quick_stop',
    'meal': 'meal',
    'hungry': 'meal',
    'sightseeing': 'sightseeing',
    'explore sights': 'sightseeing',
    'emergency': 'emergency',
    'urgent': 'emergency',
  };

  ParsedVoiceIntent parse(String raw) {
    final cleaned = raw.trim();
    final lower = cleaned.toLowerCase().replaceAll(RegExp(r'[^\w\s]'), ' ');
    final normalized = lower.replaceAll(RegExp(r'\s+'), ' ').trim();

    if (normalized.isEmpty) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.unknown,
        rawTranscript: cleaned,
      );
    }

    final ordinal = _extractOrdinal(normalized);
    final deictic = _hasDeicticReference(normalized);

    // 1. Goodbye / stop listening / resume listening & mute/unmute/stop speaking
    if (normalized == 'goodbye' ||
        normalized == 'bye' ||
        normalized.contains('goodbye') ||
        normalized.contains('bye bye') ||
        normalized.contains('end session') ||
        normalized.contains('close voice') ||
        normalized.contains('stop listening') ||
        normalized.contains('pause listening') ||
        normalized == 'that s all' ||
        normalized == 'thats all' ||
        normalized == 'i m done' ||
        normalized == 'im done') {
      return ParsedVoiceIntent(
        type: VoiceIntentType.endSession,
        rawTranscript: cleaned,
      );
    }
    if (normalized.contains('resume listening') ||
        normalized.contains('start listening')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.resumeListening,
        rawTranscript: cleaned,
      );
    }
    if (normalized.contains('skip this place') ||
        normalized.contains('skip that place') ||
        normalized.contains('dismiss this place') ||
        normalized.contains('dismiss that place') ||
        normalized.contains('not interested')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.dismissPlace,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: true,
      );
    }
    if (normalized.contains('what are its highlights') ||
        normalized.contains('highlights')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.askPlaceDetails,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: ordinal == null ? true : deictic,
        detailTopic: 'highlights',
      );
    }
    if (normalized.contains('what is the rating') ||
        normalized.contains('how is it rated') ||
        normalized.contains('its rating') ||
        normalized.contains('reviews')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.askPlaceDetails,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: ordinal == null ? true : deictic,
        detailTopic: 'rating',
      );
    }
    if (normalized.contains('what is the budget') ||
        normalized.contains('price range') ||
        normalized.contains('how expensive') ||
        normalized.contains('price level') ||
        normalized.contains('is it expensive')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.askPlaceDetails,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: ordinal == null ? true : deictic,
        detailTopic: 'budget',
      );
    }
    if (normalized.contains('popular dishes') ||
        normalized.contains('what dishes') ||
        normalized.contains('specialities') ||
        normalized.contains('specialties') ||
        normalized.contains('on the menu') ||
        normalized == 'menu') {
      return ParsedVoiceIntent(
        type: VoiceIntentType.askPlaceDetails,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: ordinal == null ? true : deictic,
        detailTopic: 'dishes',
      );
    }
    if (normalized.contains('is it open') ||
        normalized.contains('opening hours') ||
        normalized.contains('open now')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.askPlaceDetails,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: ordinal == null ? true : deictic,
        detailTopic: 'hours',
      );
    }
    if (normalized.contains('show all recommendations') ||
        normalized.contains('all recommendations') ||
        normalized.contains('what places are nearby') ||
        normalized.contains('what is nearby') ||
        normalized.contains('whats nearby') ||
        normalized.contains('what s nearby') ||
        normalized.contains('what do you recommend') ||
        normalized.contains('any recommendations') ||
        normalized.contains('any suggestions') ||
        normalized.contains('suggest some places') ||
        normalized.contains('places around here') ||
        normalized.contains('places on my way') ||
        normalized.contains('places along the way') ||
        normalized.contains('anything interesting ahead') ||
        normalized.contains('tell me about nearby places') ||
        normalized.contains('what else is nearby')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.recommendGeneral,
        rawTranscript: cleaned,
      );
    }
    if (normalized == 'tell me more' ||
        normalized.contains('details about this place')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.askPlaceDetails,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: ordinal == null ? true : deictic,
        detailTopic: 'general',
      );
    }
    if (normalized.contains('tell me about') ||
        normalized.contains('about this place')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.whyPlace,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: ordinal == null ? true : deictic,
      );
    }
    if (normalized.contains('how far is the next recommendation') ||
        normalized.contains('next recommendation')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.askDetourOrDistance,
        rawTranscript: cleaned,
        ordinalIndex: ordinal ?? 0,
        usesDeicticReference: deictic,
      );
    }
    if (normalized.contains('unmute') ||
        normalized.contains('enable voice') ||
        normalized.contains('turn on voice')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.unmuteVoice,
        rawTranscript: cleaned,
      );
    }
    if (normalized.contains('mute voice') ||
        normalized.contains('mute alerts') ||
        normalized.contains('disable voice') ||
        normalized.contains('turn off voice')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.muteVoice,
        rawTranscript: cleaned,
      );
    }
    if (normalized == 'stop' ||
        normalized == 'quiet' ||
        normalized == 'mute' ||
        normalized.contains('stop speaking') ||
        normalized.contains('be quiet') ||
        normalized.contains('shut up')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.stopSpeaking,
        rawTranscript: cleaned,
      );
    }

    // 2. Repeat last response
    if (normalized == 'repeat' ||
        normalized.contains('say that again') ||
        normalized.contains('repeat that') ||
        normalized.contains('what did you say')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.repeatLast,
        rawTranscript: cleaned,
      );
    }

    // 3. Open active leg in Google Maps (Rule 11)
    if (normalized.contains('google maps') ||
        normalized.contains('open in maps') ||
        normalized.contains('open maps') ||
        normalized.contains('hand off')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.openInMaps,
        rawTranscript: cleaned,
      );
    }

    // 4. Skip / complete active stop
    if (normalized.contains('skip stop') ||
        normalized.contains('skip this stop') ||
        normalized == 'skip') {
      return ParsedVoiceIntent(
        type: VoiceIntentType.skipStop,
        rawTranscript: cleaned,
      );
    }
    if (normalized.contains('complete stop') ||
        normalized.contains('done with stop') ||
        normalized.contains('finished stop') ||
        normalized.contains('mark stop done')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.completeStop,
        rawTranscript: cleaned,
      );
    }

    // 4b. Start / stop / clear navigation
    if (normalized.contains('start navigation') ||
        normalized.contains('begin navigation') ||
        normalized.contains('start trip') ||
        normalized.contains('begin trip') ||
        normalized.contains('start route') ||
        normalized.contains('start driving') ||
        normalized.contains('take that route') ||
        normalized.contains('use that route') ||
        normalized == 'lets go' ||
        normalized == 'let s go' ||
        normalized == 'let us go') {
      return ParsedVoiceIntent(
        type: VoiceIntentType.startNavigation,
        rawTranscript: cleaned,
      );
    }
    if (normalized.contains('stop navigation') ||
        normalized.contains('cancel navigation') ||
        normalized.contains('end navigation') ||
        normalized.contains('cancel trip') ||
        normalized.contains('end trip') ||
        normalized.contains('stop trip') ||
        normalized.contains('clear destination') ||
        normalized.contains('cancel route')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.clearDestination,
        rawTranscript: cleaned,
      );
    }

    // 4c-0. Recommendation detour / distance follow-up
    if (normalized.contains('least detour') ||
        normalized.contains('smallest detour') ||
        normalized.contains('shortest detour') ||
        normalized.contains('minimum detour')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.leastDetour,
        rawTranscript: cleaned,
      );
    }
    if (normalized.contains('detour') ||
        normalized.contains('how far is it from here') ||
        normalized.contains('how far is that')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.askDetourOrDistance,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference:
            deictic || normalized.contains('that') || normalized.contains('it'),
      );
    }

    // 4c. Live trip status, ETA, next turn, and current location
    if (normalized.contains('eta') ||
        normalized.contains('how far') ||
        normalized.contains('how long') ||
        normalized.contains('how much time') ||
        normalized.contains('time left') ||
        normalized.contains('distance left') ||
        normalized.contains('remaining distance') ||
        normalized.contains('when will i arrive') ||
        normalized.contains('when will i reach') ||
        normalized.contains('when do we arrive') ||
        normalized.contains('arrival time')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.tripStatus,
        rawTranscript: cleaned,
      );
    }
    if (normalized.contains('next turn') ||
        normalized.contains('where do i turn') ||
        normalized.contains('next instruction') ||
        normalized.contains('next maneuver') ||
        normalized.contains('upcoming turn')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.nextTurn,
        rawTranscript: cleaned,
      );
    }
    if (normalized.contains('where am i') ||
        normalized.contains('my location') ||
        normalized.contains('current location')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.whereAmI,
        rawTranscript: cleaned,
      );
    }

    // 4d. Route preferences & alternative route selection by voice
    final routePrefIntent = _tryParseRouteOption(normalized, cleaned, ordinal);
    if (routePrefIntent != null) {
      return routePrefIntent;
    }

    // 4e. Save / bookmark a recommendation
    if (normalized.contains('save ') ||
        normalized.contains('bookmark') ||
        normalized == 'save') {
      return ParsedVoiceIntent(
        type: VoiceIntentType.savePlace,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference:
            deictic ||
            normalized.contains('this') ||
            normalized.contains('that'),
      );
    }

    // 4f. Unified recommendation queries ("What's interesting nearby?", "matching my preferences", "worth visiting on this route")
    if (normalized.contains('interesting nearby') ||
        normalized.contains('worth visiting') ||
        normalized.contains('worth stopping') ||
        normalized.contains('matching my preferences') ||
        normalized.contains('my preferences') ||
        normalized.contains('recommend something') ||
        normalized.contains('any good places')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.recommendGeneral,
        rawTranscript: cleaned,
      );
    }

    // 4g. Assistant help / capabilities
    if (normalized == 'help' ||
        normalized.contains('what can you do') ||
        normalized.contains('what can i say') ||
        normalized.contains('voice commands')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.help,
        rawTranscript: cleaned,
      );
    }

    // 5. Add stop / navigate to recommendation OR free-text destination
    if (normalized.contains('add stop') ||
        normalized.contains('as a stop') ||
        normalized.contains('stop at')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.addStopOrNavigate,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: deictic,
      );
    }
    if (normalized.contains('navigate') ||
        normalized.contains('take me') ||
        normalized.contains('go to') ||
        normalized.contains('directions to') ||
        normalized.contains('drive to') ||
        normalized.contains('route to')) {
      if (ordinal != null || deictic) {
        return ParsedVoiceIntent(
          type: VoiceIntentType.addStopOrNavigate,
          rawTranscript: cleaned,
          ordinalIndex: ordinal,
          usesDeicticReference: deictic,
        );
      }
      final destQuery = _extractDestinationQuery(normalized);
      if (destQuery != null && destQuery.length >= 2) {
        return ParsedVoiceIntent(
          type: VoiceIntentType.navigateToDestination,
          rawTranscript: cleaned,
          destinationQuery: destQuery,
        );
      }
      return ParsedVoiceIntent(
        type: VoiceIntentType.addStopOrNavigate,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: deictic,
      );
    }

    // 6. "Why" / "Tell me about" / "What about the second one?" explanation (AC-08)
    if (normalized == 'why' ||
        normalized.startsWith('why ') ||
        normalized.contains('why did you') ||
        normalized.contains('tell me about') ||
        normalized.contains('tell me more') ||
        normalized.contains('more details') ||
        normalized.contains('what about') ||
        normalized.contains('about the') ||
        normalized.contains('explain')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.whyPlace,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference:
            deictic ||
            normalized.contains('tell me more') ||
            normalized.contains('more details'),
      );
    }

    // 7. Reset focus filter / show nearby places back to general proactive feed
    if (normalized.contains('all nearby') ||
        normalized.contains('show nearby') ||
        normalized.contains('nearby places') ||
        normalized.contains('what is nearby') ||
        normalized.contains('whats nearby') ||
        normalized.contains('clear filter') ||
        normalized.contains('reset filter') ||
        normalized.contains('show everything') ||
        normalized.contains('back to explore') ||
        normalized.contains('all along route')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.resetFilter,
        rawTranscript: cleaned,
      );
    }

    // 8. Closer / nearest (unless a specific category like "nearest petrol pump" was requested)
    String? matchedCategory;
    for (final entry in _categorySynonyms.entries) {
      final pattern = RegExp('\\b${RegExp.escape(entry.key)}\\b');
      if (pattern.hasMatch(normalized)) {
        matchedCategory = entry.value;
        break;
      }
    }
    if ((normalized.contains('closer') ||
            normalized.contains('closest') ||
            normalized.contains('nearest')) &&
        matchedCategory == null) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.findCloser,
        rawTranscript: cleaned,
      );
    }

    // 9. More options
    if (normalized == 'more' ||
        normalized.contains('show more') ||
        normalized.contains('more options') ||
        normalized.contains('more places') ||
        normalized.contains('anything else') ||
        normalized.contains('other options')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.showMore,
        rawTranscript: cleaned,
      );
    }

    // 10. Trip purpose match
    for (final entry in _purposeSynonyms.entries) {
      if (normalized.contains(entry.key)) {
        return ParsedVoiceIntent(
          type: VoiceIntentType.findPurpose,
          rawTranscript: cleaned,
          tripPurpose: entry.value,
        );
      }
    }

    // 11. Category match
    for (final entry in _categorySynonyms.entries) {
      final pattern = RegExp('\\b${RegExp.escape(entry.key)}\\b');
      if (pattern.hasMatch(normalized)) {
        return ParsedVoiceIntent(
          type: VoiceIntentType.findCategory,
          rawTranscript: cleaned,
          category: entry.value,
        );
      }
    }

    // 12. Pure ordinal or deictic follow-up (e.g. "the second one" after a clarification)
    if (ordinal != null || deictic) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.unknown,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: deictic,
      );
    }

    return ParsedVoiceIntent(
      type: VoiceIntentType.unknown,
      rawTranscript: cleaned,
    );
  }

  ParsedVoiceIntent? _tryParseRouteOption(
    String normalized,
    String raw,
    int? ordinal,
  ) {
    String? pref;
    if (normalized.contains('shortest route') ||
        normalized.contains('shortest path') ||
        normalized.contains('shortest way') ||
        normalized == 'shortest') {
      pref = 'shortest';
    } else if (normalized.contains('easiest route') ||
        normalized.contains('easiest path') ||
        normalized.contains('fewer turns') ||
        normalized == 'easiest') {
      pref = 'easiest';
    } else if (normalized.contains('fastest route') ||
        normalized.contains('fastest path') ||
        normalized.contains('quickest route') ||
        normalized == 'fastest') {
      pref = 'fastest';
    }

    bool? avoidTolls;
    if (normalized.contains('avoid toll') || normalized.contains('no toll')) {
      avoidTolls = true;
    } else if (normalized.contains('allow toll') ||
        normalized.contains('include toll')) {
      avoidTolls = false;
    }

    bool? avoidHighways;
    if (normalized.contains('avoid highway') ||
        normalized.contains('no highway')) {
      avoidHighways = true;
    } else if (normalized.contains('allow highway') ||
        normalized.contains('include highway')) {
      avoidHighways = false;
    }

    int? altIndex;
    final altNumMatch = RegExp(
      r'\b(?:alternative|route|path)\s+(1|2|3|one|two|three)\b',
    ).firstMatch(normalized);
    if (altNumMatch != null) {
      final token = altNumMatch.group(1);
      altIndex = switch (token) {
        '1' || 'one' => 0,
        '2' || 'two' => 1,
        '3' || 'three' => 2,
        _ => null,
      };
    } else if ((normalized.contains('route') || normalized.contains('path')) &&
        ordinal != null) {
      altIndex = ordinal;
    } else if (normalized.contains('another route') ||
        normalized.contains('other route') ||
        normalized.contains('switch route') ||
        normalized.contains('next route') ||
        normalized.contains('alternate route')) {
      altIndex = 1;
    }

    if (pref != null ||
        avoidTolls != null ||
        avoidHighways != null ||
        altIndex != null) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.selectRouteOption,
        rawTranscript: raw,
        routePreference: pref,
        avoidTolls: avoidTolls,
        avoidHighways: avoidHighways,
        alternativeIndex: altIndex,
      );
    }
    return null;
  }

  String? _extractDestinationQuery(String normalized) {
    final match = RegExp(
      r'\b(?:take me to|navigate to|directions to|drive to|go to|route to|head to)\s+(.+)$',
    ).firstMatch(normalized);
    if (match == null) return null;
    var query = (match.group(1) ?? '').trim();
    query = query.replaceAll(RegExp(r'\b(please|now|right now)$'), '').trim();
    if (query.isEmpty ||
        const {'there', 'here', 'it', 'that', 'this'}.contains(query)) {
      return null;
    }
    return query;
  }

  int? _extractOrdinal(String text) {
    if (RegExp(r'\b(fourth|4th|number four)\b').hasMatch(text)) return 3;
    if (RegExp(r'\b(third|3rd|number three)\b').hasMatch(text)) return 2;
    if (RegExp(r'\b(second|2nd|number two)\b').hasMatch(text)) return 1;
    if (RegExp(r'\b(first|1st|number one)\b').hasMatch(text)) return 0;
    return null;
  }

  bool _hasDeicticReference(String text) {
    return RegExp(r'\b(that one|this one|there|that place|this place|it)\b')
        .hasMatch(text);
  }
}

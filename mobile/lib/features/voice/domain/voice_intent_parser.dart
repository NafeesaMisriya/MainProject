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
  });

  final VoiceIntentType type;
  final String rawTranscript;
  final String? category;
  final String? tripPurpose;

  /// 0-based index when user says "first" / "second" / "third".
  final int? ordinalIndex;

  /// True when user says "that one", "this one", "there", or "it".
  final bool usesDeicticReference;
}

/// Deterministic, zero-cost intent & entity parser for RouteWise voice commands (Rule 4).
class VoiceIntentParser {
  const VoiceIntentParser();

  static const Map<String, String> _categorySynonyms = <String, String>{
    'cafe': 'cafe',
    'cafes': 'cafe',
    'coffee': 'cafe',
    'tea': 'cafe',
    'bakery': 'cafe',
    'restaurant': 'restaurant',
    'restaurants': 'restaurant',
    'food': 'restaurant',
    'eat': 'restaurant',
    'dining': 'restaurant',
    'lunch': 'restaurant',
    'dinner': 'restaurant',
    'breakfast': 'restaurant',
    'fuel': 'fuel',
    'petrol': 'fuel',
    'gas': 'fuel',
    'diesel': 'fuel',
    'ev charging': 'fuel',
    'viewpoint': 'tourist_attraction',
    'viewpoints': 'tourist_attraction',
    'scenic': 'tourist_attraction',
    'attraction': 'tourist_attraction',
    'attractions': 'tourist_attraction',
    'waterfall': 'tourist_attraction',
    'park': 'park',
    'parks': 'park',
    'pharmacy': 'pharmacy',
    'medicine': 'pharmacy',
    'medical': 'pharmacy',
    'hospital': 'hospital',
    'clinic': 'hospital',
    'atm': 'atm',
    'bank': 'atm',
    'hotel': 'hotel',
    'hotels': 'hotel',
    'stay': 'hotel',
    'lodging': 'hotel',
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

    // 1. Mute / unmute voice alerts & stop speaking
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

    // 5. Add stop / navigate there (Rule 5: never silently replaces original destination)
    if (normalized.contains('add stop') ||
        normalized.contains('as a stop') ||
        normalized.contains('stop at') ||
        normalized.contains('navigate') ||
        normalized.contains('take me') ||
        normalized.contains('go to')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.addStopOrNavigate,
        rawTranscript: cleaned,
        ordinalIndex: ordinal,
        usesDeicticReference: deictic,
      );
    }

    // 6. "Why" / "Tell me about" / "Tell me more" explanation (AC-08)
    if (normalized == 'why' ||
        normalized.startsWith('why ') ||
        normalized.contains('why did you') ||
        normalized.contains('tell me about') ||
        normalized.contains('tell me more') ||
        normalized.contains('more details') ||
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

    // 8. Closer / nearest
    if (normalized.contains('closer') ||
        normalized.contains('closest') ||
        normalized.contains('nearest')) {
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

/// Deterministic voice command intent types supported locally without an LLM.
enum VoiceIntentType {
  findCategory,
  askDistance,
  addStop,
  skipStop,
  removeStop,
  continueToDestination,
  showOtherRecommendations,
  stopSpeaking,
  confirmYes,
  confirmNo,
  unknown,
}

/// Structured parsed command from a spoken or typed user utterance.
class ParsedVoiceIntent {
  const ParsedVoiceIntent({
    required this.type,
    required this.rawText,
    this.category,
    this.dietaryFilter,
  });

  final VoiceIntentType type;
  final String rawText;
  final String? category;
  final String? dietaryFilter;
}

/// Fast, deterministic intent parser for RouteWise travel voice commands.
abstract final class VoiceIntentParser {
  static ParsedVoiceIntent parse(String rawInput) {
    final text = rawInput.trim().toLowerCase();
    if (text.isEmpty) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.unknown,
        rawText: rawInput,
      );
    }

    if (_matchesAny(text, const [
      'yes',
      'confirm',
      'go ahead',
      'do it',
      'okay add',
      'ok add',
    ])) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.confirmYes,
        rawText: rawInput,
      );
    }
    if (_matchesAny(text, const [
      'no',
      'cancel',
      'never mind',
      'dont add',
      "don't add",
    ])) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.confirmNo,
        rawText: rawInput,
      );
    }
    if (_matchesAny(text, const [
      'stop speaking',
      'be quiet',
      'silence',
      'mute voice',
      'shut up',
    ])) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.stopSpeaking,
        rawText: rawInput,
      );
    }
    if (text.contains('add') &&
        (text.contains('stop') ||
            text.contains('this place') ||
            text.contains('it'))) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.addStop,
        rawText: rawInput,
      );
    }
    if (text.contains('skip') && text.contains('stop')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.skipStop,
        rawText: rawInput,
      );
    }
    if ((text.contains('remove') || text.contains('delete')) &&
        text.contains('stop')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.removeStop,
        rawText: rawInput,
      );
    }
    if (text.contains('continue') && text.contains('destination')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.continueToDestination,
        rawText: rawInput,
      );
    }
    if (text.contains('how far') ||
        text.contains('distance') ||
        text.contains('detour')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.askDistance,
        rawText: rawInput,
      );
    }
    if (text.contains('other recommendation') ||
        text.contains('more recommendation') ||
        text.contains('show all') ||
        text.contains('what else') ||
        text.contains('other places')) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.showOtherRecommendations,
        rawText: rawInput,
      );
    }

    final dietary = text.contains('vegetarian') || text.contains('veg ')
        ? 'vegetarian'
        : (text.contains('vegan') ? 'vegan' : null);

    final category = _extractCategory(text);
    if (category != null || dietary != null) {
      return ParsedVoiceIntent(
        type: VoiceIntentType.findCategory,
        rawText: rawInput,
        category: category ?? 'food',
        dietaryFilter: dietary,
      );
    }

    return ParsedVoiceIntent(type: VoiceIntentType.unknown, rawText: rawInput);
  }

  static String? _extractCategory(String text) {
    if (text.contains('fuel') ||
        text.contains('petrol') ||
        text.contains('gas station')) {
      return 'fuel';
    }
    if (text.contains('cafe') ||
        text.contains('coffee') ||
        text.contains('bakery')) {
      return 'cafes';
    }
    if (text.contains('restaurant') ||
        text.contains('food') ||
        text.contains('eat') ||
        text.contains('dinner') ||
        text.contains('lunch')) {
      return 'food';
    }
    if (text.contains('waterfall') ||
        text.contains('park') ||
        text.contains('nature') ||
        text.contains('viewpoint') ||
        text.contains('beach')) {
      return 'nature';
    }
    if (text.contains('attraction') ||
        text.contains('tourist') ||
        text.contains('heritage') ||
        text.contains('museum') ||
        text.contains('sightseeing')) {
      return 'travel';
    }
    if (text.contains('shop') ||
        text.contains('mall') ||
        text.contains('market')) {
      return 'shopping';
    }
    if (text.contains('rest stop') ||
        text.contains('hotel') ||
        text.contains('pharmacy')) {
      return 'rest_stop';
    }
    return null;
  }

  static bool _matchesAny(String text, List<String> phrases) {
    for (final phrase in phrases) {
      if (text == phrase || text.startsWith('$phrase ')) {
        return true;
      }
    }
    return false;
  }
}

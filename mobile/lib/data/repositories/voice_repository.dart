import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/network/api_client.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/features/voice/domain/voice_intent_parser.dart';

@immutable
class VoiceTurnEntry {
  const VoiceTurnEntry({required this.role, required this.text});

  final String role;
  final String text;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'role': role,
    'text': text,
  };
}

@immutable
class VoiceAgentPlan {
  const VoiceAgentPlan({
    required this.action,
    required this.reply,
    this.category,
    this.tripPurpose,
    this.ordinalIndex,
    this.usesDeicticReference = false,
    this.destinationQuery,
    this.routePreference,
    this.avoidTolls,
    this.avoidHighways,
    this.alternativeIndex,
    this.providerUsed = 'fallback',
    this.fallbackUsed = false,
  });

  final String action;
  final String reply;
  final String? category;
  final String? tripPurpose;
  final int? ordinalIndex;
  final bool usesDeicticReference;
  final String? destinationQuery;
  final String? routePreference;
  final bool? avoidTolls;
  final bool? avoidHighways;
  final int? alternativeIndex;
  final String providerUsed;
  final bool fallbackUsed;

  factory VoiceAgentPlan.fromJson(Map<String, dynamic> json) {
    return VoiceAgentPlan(
      action: (json['action'] as String? ?? 'reply_only').trim(),
      reply: (json['reply'] as String? ?? '').trim(),
      category: json['category'] as String?,
      tripPurpose: json['trip_purpose'] as String?,
      ordinalIndex: (json['ordinal_index'] as num?)?.toInt(),
      usesDeicticReference: json['uses_deictic_reference'] as bool? ?? false,
      destinationQuery: json['destination_query'] as String?,
      routePreference: json['route_preference'] as String?,
      avoidTolls: json['avoid_tolls'] as bool?,
      avoidHighways: json['avoid_highways'] as bool?,
      alternativeIndex: (json['alternative_index'] as num?)?.toInt(),
      providerUsed: (json['provider_used'] as String? ?? 'fallback').trim(),
      fallbackUsed: json['fallback_used'] as bool? ?? false,
    );
  }

  /// Maps structured backend action into a shared [ParsedVoiceIntent], or `null`
  /// when the assistant returned a direct conversational `clarify` / `reply_only`.
  ParsedVoiceIntent? toParsedIntent(String rawTranscript) {
    final type = _actionToIntentType(action);
    if (type == null) return null;
    return ParsedVoiceIntent(
      type: type,
      rawTranscript: rawTranscript,
      category: category,
      tripPurpose: tripPurpose,
      ordinalIndex: ordinalIndex,
      usesDeicticReference: usesDeicticReference,
      destinationQuery: destinationQuery,
      routePreference: routePreference,
      avoidTolls: avoidTolls,
      avoidHighways: avoidHighways,
      alternativeIndex: alternativeIndex,
    );
  }

  static VoiceIntentType? _actionToIntentType(String action) {
    switch (action) {
      case 'find_category':
        return VoiceIntentType.findCategory;
      case 'find_purpose':
        return VoiceIntentType.findPurpose;
      case 'show_more':
        return VoiceIntentType.showMore;
      case 'find_closer':
        return VoiceIntentType.findCloser;
      case 'reset_filter':
        return VoiceIntentType.resetFilter;
      case 'why_place':
        return VoiceIntentType.whyPlace;
      case 'repeat_last':
        return VoiceIntentType.repeatLast;
      case 'add_stop_or_navigate':
        return VoiceIntentType.addStopOrNavigate;
      case 'navigate_to_destination':
        return VoiceIntentType.navigateToDestination;
      case 'start_navigation':
        return VoiceIntentType.startNavigation;
      case 'clear_destination':
        return VoiceIntentType.clearDestination;
      case 'trip_status':
        return VoiceIntentType.tripStatus;
      case 'next_turn':
        return VoiceIntentType.nextTurn;
      case 'where_am_i':
        return VoiceIntentType.whereAmI;
      case 'select_route_option':
        return VoiceIntentType.selectRouteOption;
      case 'save_place':
        return VoiceIntentType.savePlace;
      case 'recommend_general':
        return VoiceIntentType.recommendGeneral;
      case 'least_detour':
        return VoiceIntentType.leastDetour;
      case 'ask_detour_or_distance':
        return VoiceIntentType.askDetourOrDistance;
      case 'end_session':
        return VoiceIntentType.endSession;
      case 'help':
        return VoiceIntentType.help;
      case 'skip_stop':
        return VoiceIntentType.skipStop;
      case 'complete_stop':
        return VoiceIntentType.completeStop;
      case 'stop_speaking':
        return VoiceIntentType.stopSpeaking;
      case 'mute_voice':
        return VoiceIntentType.muteVoice;
      case 'unmute_voice':
        return VoiceIntentType.unmuteVoice;
      case 'clarify':
      case 'reply_only':
      default:
        return null;
    }
  }
}

/// Calls the optional card-free Gemini Free-Tier backend voice brain (`POST /api/v1/voice/converse`)
/// with a strict short timeout and graceful null fallback when offline or unavailable.
class VoiceRepository {
  const VoiceRepository(this._dio);

  final Dio _dio;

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
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/v1/voice/converse',
        options: Options(
          sendTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
        ),
        data: <String, dynamic>{
          'utterance': utterance,
          'mode': mode,
          if (destinationName != null && destinationName.isNotEmpty)
            'destination_name': destinationName,
          'remaining_distance_m': ?remainingDistanceM,
          'remaining_duration_s': ?remainingDurationS,
          if (nextInstruction != null && nextInstruction.isNotEmpty)
            'next_instruction': nextInstruction,
          'planned_stops': plannedStops.take(10).toList(growable: false),
          'preferred_categories': preferredCategories
              .take(15)
              .toList(growable: false),
          if (dietaryPreference != null && dietaryPreference.isNotEmpty)
            'dietary_preference': dietaryPreference,
          if (budgetPreference != null && budgetPreference.isNotEmpty)
            'budget_preference': budgetPreference,
          'visible_recommendations': visibleRecommendations
              .take(6)
              .map(
                (item) => <String, dynamic>{
                  'id': item.place.placeId,
                  'name': item.place.name,
                  'category': item.place.category,
                  if (item.place.distanceMeters != null)
                    'distance_m': item.place.distanceMeters!.round(),
                  if (item.detourDistanceMeters != null)
                    'detour_distance_m': item.detourDistanceMeters!.round(),
                  if (item.detourMinutes != null)
                    'detour_duration_s': (item.detourMinutes! * 60).round(),
                  if (item.reasons.isNotEmpty)
                    'reason': item.reasons.join('. '),
                },
              )
              .toList(growable: false),
          'recent_turns': recentTurns
              .take(6)
              .map((t) => t.toJson())
              .toList(growable: false),
          if (lastMentionedPlaceId != null && lastMentionedPlaceId.isNotEmpty)
            'last_mentioned_place_id': lastMentionedPlaceId,
        },
      );
      final data = response.data;
      if (data == null) return null;
      final plan = VoiceAgentPlan.fromJson(data);
      if (plan.fallbackUsed) return null;
      return plan;
    } on DioException {
      return null;
    } catch (_) {
      return null;
    }
  }
}

final voiceRepositoryProvider = Provider<VoiceRepository>((ref) {
  return VoiceRepository(ref.watch(apiDioProvider));
});

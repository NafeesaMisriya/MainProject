import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/voice/voice_services.dart';
import 'package:routewise/data/models/recommendation.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';
import 'package:routewise/features/explore/providers/explore_provider.dart';
import 'package:routewise/features/journey/providers/journey_provider.dart';
import 'package:routewise/features/location/providers/location_provider.dart';
import 'package:routewise/features/preferences/providers/preferences_provider.dart';
import 'package:routewise/features/voice/domain/voice_intent_parser.dart';

enum PendingClarificationAction { addStopOrNavigate, whyPlace }

@immutable
class VoiceState {
  const VoiceState({
    this.isListening = false,
    this.isSpeaking = false,
    this.isMuted = false,
    this.liveTranscript = '',
    this.lastAssistantReply = '',
    this.lastMentionedPlaceId,
    this.lastMentionedAt,
    this.pendingAction,
    this.errorMessage,
    this.micPermanentlyDenied = false,
  });

  final bool isListening;
  final bool isSpeaking;
  final bool isMuted;
  final String liveTranscript;
  final String lastAssistantReply;
  final String? lastMentionedPlaceId;
  final DateTime? lastMentionedAt;
  final PendingClarificationAction? pendingAction;
  final String? errorMessage;
  final bool micPermanentlyDenied;

  VoiceState copyWith({
    bool? isListening,
    bool? isSpeaking,
    bool? isMuted,
    String? liveTranscript,
    String? lastAssistantReply,
    String? lastMentionedPlaceId,
    bool clearLastMentioned = false,
    DateTime? lastMentionedAt,
    PendingClarificationAction? pendingAction,
    bool clearPendingAction = false,
    String? errorMessage,
    bool clearError = false,
    bool? micPermanentlyDenied,
  }) {
    return VoiceState(
      isListening: isListening ?? this.isListening,
      isSpeaking: isSpeaking ?? this.isSpeaking,
      isMuted: isMuted ?? this.isMuted,
      liveTranscript: liveTranscript ?? this.liveTranscript,
      lastAssistantReply: lastAssistantReply ?? this.lastAssistantReply,
      lastMentionedPlaceId: clearLastMentioned
          ? null
          : (lastMentionedPlaceId ?? this.lastMentionedPlaceId),
      lastMentionedAt: clearLastMentioned
          ? null
          : (lastMentionedAt ?? this.lastMentionedAt),
      pendingAction: clearPendingAction
          ? null
          : (pendingAction ?? this.pendingAction),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      micPermanentlyDenied: micPermanentlyDenied ?? this.micPermanentlyDenied,
    );
  }
}

/// Two-way voice controller calling the exact same Explore, Destination,
/// and Journey services as touch controls (Rules 3, 4, 5, 6, 11).
class VoiceNotifier extends StateNotifier<VoiceState> {
  VoiceNotifier(
    this._ref,
    this._engine, {
    this.parser = const VoiceIntentParser(),
    DateTime Function()? clock,
    this.contextTtl = const Duration(seconds: 120),
  }) : _clock = clock ?? DateTime.now,
       super(const VoiceState()) {
    _engine.setCallbacks(
      onSttResult: (transcript, isFinal, {confidence}) {
        if (!mounted) return;
        state = state.copyWith(
          liveTranscript: transcript,
          isListening: !isFinal,
          clearError: true,
        );
        if (isFinal && transcript.trim().isNotEmpty) {
          submitUtterance(transcript, confidence: confidence);
        }
      },
      onSttError: (message) {
        if (!mounted) return;
        state = state.copyWith(isListening: false, errorMessage: message);
      },
      onSttStopped: () {
        if (!mounted) return;
        state = state.copyWith(isListening: false);
      },
      onTtsStateChanged: (speaking) {
        if (!mounted) return;
        state = state.copyWith(isSpeaking: speaking);
      },
    );
  }

  final Ref _ref;
  final VoiceEngineService _engine;
  final VoiceIntentParser parser;
  final DateTime Function() _clock;
  final Duration contextTtl;
  final Set<String> _announcedPlaceIds = <String>{};
  DateTime? _lastAutoAnnouncementAt;

  Duration _autoAnnouncementCooldown(String alertFrequency) {
    switch (alertFrequency.toLowerCase()) {
      case 'high':
        return const Duration(seconds: 30);
      case 'low':
        return const Duration(seconds: 180);
      default:
        return const Duration(seconds: 90);
    }
  }

  Future<void> toggleMute() async {
    final nextMuted = !state.isMuted;
    if (nextMuted) {
      await _engine.stopSpeaking();
    }
    if (!mounted) return;
    state = state.copyWith(
      isMuted: nextMuted,
      isSpeaking: nextMuted ? false : state.isSpeaking,
    );
  }

  /// Automatically announces the top newly eligible recommendation via TTS
  /// with per-place deduplication, frequency cooldown, mute/settings respect,
  /// and zero interference with active listening or speech.
  Future<bool> announceEligibleRecommendation(
    List<RecommendationItem> items, {
    bool isDestinationMode = false,
    double? speedKmh,
  }) async {
    if (items.isEmpty) return false;
    final prefs = _ref.read(preferencesProvider).preferences;
    if (!prefs.voiceAlertsEnabled || state.isMuted) return false;
    if (state.isListening || state.isSpeaking) return false;

    final now = _clock();
    final cooldown = _autoAnnouncementCooldown(prefs.alertFrequency);
    if (_lastAutoAnnouncementAt != null &&
        now.difference(_lastAutoAnnouncementAt!) < cooldown) {
      return false;
    }

    final candidate = items
        .where((it) => !_announcedPlaceIds.contains(it.place.placeId))
        .firstOrNull;
    if (candidate == null) return false;

    _announcedPlaceIds.add(candidate.place.placeId);
    _lastAutoAnnouncementAt = now;

    final place = candidate.place;
    final cat = place.category.replaceAll('_', ' ');
    final distOrDetour =
        candidate.detourPreviewLabel ?? place.formattedDistance;
    final isDriving = speedKmh != null && speedKmh >= 20.0;
    final message = isDriving
        ? '${isDestinationMode ? 'Along your route' : 'Nearby'}: ${place.name}, $distOrDetour.'
        : '${isDestinationMode ? 'Recommended along your route' : 'Recommended nearby'}: ${place.name}, $cat, $distOrDetour.'
              '${candidate.reasons.isNotEmpty ? ' ${candidate.reasons.first}.' : ''}';

    await _reply(message, mentionedPlaceId: place.placeId);
    return true;
  }

  /// Speaks a concise summary when the user taps a recommendation card.
  Future<void> announceSelectedPlace(RecommendationItem item) async {
    final prefs = _ref.read(preferencesProvider).preferences;
    if (!prefs.voiceAlertsEnabled || state.isMuted || state.isListening) {
      return;
    }
    if (state.isSpeaking) {
      await _engine.stopSpeaking();
    }
    final place = item.place;
    final distOrDetour = item.detourPreviewLabel ?? place.formattedDistance;
    final reason = item.reasons.isNotEmpty ? ' ${item.reasons.first}.' : '';
    await _reply(
      '${place.name}, ${place.category.replaceAll('_', ' ')}, $distOrDetour.$reason',
      mentionedPlaceId: place.placeId,
    );
  }

  Future<void> toggleListening() async {
    if (state.isListening) {
      await _engine.stopListening();
      state = state.copyWith(isListening: false);
      return;
    }
    await stopSpeaking();
    state = state.copyWith(
      isListening: true,
      liveTranscript: '',
      micPermanentlyDenied: false,
      clearError: true,
    );
    final res = await _engine.startListening();
    if (!mounted) return;
    if (!res.started) {
      state = state.copyWith(
        isListening: false,
        micPermanentlyDenied: res.permanentlyDenied,
        errorMessage: res.error ?? 'Microphone unavailable.',
      );
    }
  }

  Future<bool> openAppSettings() async {
    return _engine.openAppSettings();
  }

  Future<void> stopSpeaking() async {
    await _engine.stopSpeaking();
    if (!mounted) return;
    state = state.copyWith(isSpeaking: false);
  }

  Future<void> _reply(
    String message, {
    String? mentionedPlaceId,
    PendingClarificationAction? pendingAction,
    bool clearPending = true,
  }) async {
    state = state.copyWith(
      lastAssistantReply: message,
      lastMentionedPlaceId: mentionedPlaceId,
      lastMentionedAt: mentionedPlaceId != null ? _clock() : null,
      pendingAction: pendingAction,
      clearPendingAction: clearPending && pendingAction == null,
      clearError: true,
    );
    final voiceEnabled = _ref
        .read(preferencesProvider)
        .preferences
        .voiceAlertsEnabled;
    if (voiceEnabled && !state.isMuted && message.trim().isNotEmpty) {
      state = state.copyWith(isSpeaking: true);
      final ok = await _engine.speak(message);
      if (!ok && mounted) {
        state = state.copyWith(isSpeaking: false);
      }
    }
  }

  List<RecommendationItem> _activeVisibleItems() {
    final destState = _ref.read(destinationProvider);
    final exploreState = _ref.read(exploreProvider);
    if (destState.isActive) {
      return destState.items
          .where(
            (i) => !exploreState.dismissedPlaceIds.contains(i.place.placeId),
          )
          .toList();
    }
    return exploreState.visibleItems;
  }

  RecommendationItem? _resolveTargetItem(
    ParsedVoiceIntent intent,
    List<RecommendationItem> items,
  ) {
    if (items.isEmpty) return null;
    if (intent.ordinalIndex != null) {
      final idx = intent.ordinalIndex!;
      if (idx >= 0 && idx < items.length) return items[idx];
      return null;
    }
    if (intent.usesDeicticReference) {
      // Check short-lived conversation context TTL (never guess stale/missing refs)
      final lastId = state.lastMentionedPlaceId;
      final lastAt = state.lastMentionedAt;
      if (lastId != null &&
          lastAt != null &&
          _clock().difference(lastAt) <= contextTtl) {
        final match = items.where((i) => i.place.placeId == lastId).firstOrNull;
        if (match != null) return match;
      }
      // Also check currently selected card on the map
      final selectedId = _ref.read(destinationProvider).isActive
          ? _ref.read(destinationProvider).selectedPlaceId
          : _ref.read(exploreProvider).selectedPlaceId;
      if (selectedId != null) {
        final match = items
            .where((i) => i.place.placeId == selectedId)
            .firstOrNull;
        if (match != null) return match;
      }
      if (items.length == 1) return items.first;
      return null; // Ambiguous -> caller must ask short clarification!
    }
    if (items.length == 1) return items.first;
    return null;
  }

  /// Processes a spoken or typed utterance through the single shared service layer.
  /// AC-18: Low-confidence transcripts (< 0.5) execute NO action and ask to repeat.
  Future<void> submitUtterance(String transcript, {double? confidence}) async {
    final cleaned = transcript.trim();
    if (cleaned.isEmpty) return;

    state = state.copyWith(
      liveTranscript: cleaned,
      isListening: false,
      clearError: true,
    );

    if (confidence != null && confidence < 0.5) {
      await _reply(
        'I was not confident about what I heard. Could you please repeat that?',
      );
      return;
    }

    final parsed = parser.parse(cleaned);
    final destState = _ref.read(destinationProvider);
    final destNotifier = _ref.read(destinationProvider.notifier);
    final exploreNotifier = _ref.read(exploreProvider.notifier);
    final journeyState = _ref.read(journeyProvider);
    final journeyNotifier = _ref.read(journeyProvider.notifier);

    // Handle follow-up to a pending clarification (e.g. user replied "the second one")
    if (state.pendingAction != null &&
        parsed.type == VoiceIntentType.unknown &&
        (parsed.ordinalIndex != null || parsed.usesDeicticReference)) {
      final resumedType =
          state.pendingAction == PendingClarificationAction.addStopOrNavigate
          ? VoiceIntentType.addStopOrNavigate
          : VoiceIntentType.whyPlace;
      await _executeIntent(
        ParsedVoiceIntent(
          type: resumedType,
          rawTranscript: cleaned,
          ordinalIndex: parsed.ordinalIndex,
          usesDeicticReference: parsed.usesDeicticReference,
        ),
        destState: destState,
        destNotifier: destNotifier,
        exploreNotifier: exploreNotifier,
        journeyState: journeyState,
        journeyNotifier: journeyNotifier,
      );
      return;
    }

    await _executeIntent(
      parsed,
      destState: destState,
      destNotifier: destNotifier,
      exploreNotifier: exploreNotifier,
      journeyState: journeyState,
      journeyNotifier: journeyNotifier,
    );
  }

  Future<void> _executeIntent(
    ParsedVoiceIntent parsed, {
    required DestinationState destState,
    required DestinationNotifier destNotifier,
    required ExploreNotifier exploreNotifier,
    required JourneyControllerState journeyState,
    required JourneyNotifier journeyNotifier,
  }) async {
    switch (parsed.type) {
      case VoiceIntentType.stopSpeaking:
        await stopSpeaking();
        state = state.copyWith(lastAssistantReply: 'Stopped speaking.');
        return;

      case VoiceIntentType.muteVoice:
        await stopSpeaking();
        state = state.copyWith(
          isMuted: true,
          lastAssistantReply: 'Voice announcements muted.',
        );
        return;

      case VoiceIntentType.unmuteVoice:
        state = state.copyWith(isMuted: false);
        await _reply('Voice announcements unmuted.');
        return;

      case VoiceIntentType.repeatLast:
        final prev = state.lastAssistantReply;
        if (prev.isEmpty) {
          await _reply('Nothing to repeat yet. Ask me to find places nearby.');
        } else {
          await _reply(prev, mentionedPlaceId: state.lastMentionedPlaceId);
        }
        return;

      case VoiceIntentType.findCategory:
        final cat = parsed.category!;
        if (destState.isActive) {
          await destNotifier.applyFocusCategory(cat);
        } else {
          await exploreNotifier.applyFocusCategory(cat);
        }
        final items = _activeVisibleItems();
        if (items.isEmpty) {
          await _reply(
            'I did not find any ${cat.replaceAll('_', ' ')} options right now.',
          );
        } else {
          final top = items.first;
          final dist = top.detourPreviewLabel ?? top.place.formattedDistance;
          await _reply(
            'Found ${items.length} ${cat.replaceAll('_', ' ')} options. Top pick: ${top.place.name}, $dist.',
            mentionedPlaceId: top.place.placeId,
          );
        }
        return;

      case VoiceIntentType.findPurpose:
        final purpose = parsed.tripPurpose!;
        if (destState.isActive) {
          await destNotifier.applyTripPurpose(purpose);
        } else {
          await exploreNotifier.applyTripPurpose(purpose);
        }
        final items = _activeVisibleItems();
        if (items.isEmpty) {
          await _reply(
            'No matching places found for ${purpose.replaceAll('_', ' ')} right now.',
          );
        } else {
          final top = items.first;
          await _reply(
            'Showing ${purpose.replaceAll('_', ' ')} options. First is ${top.place.name}.',
            mentionedPlaceId: top.place.placeId,
          );
        }
        return;

      case VoiceIntentType.showMore:
        if (destState.isActive) {
          await destNotifier.refreshManual();
        } else {
          await exploreNotifier.loadMore();
        }
        final items = _activeVisibleItems();
        if (items.isEmpty) {
          await _reply('No additional places are available right now.');
        } else {
          await _reply(
            'Showing ${items.length} recommendations. Top result is ${items.first.place.name}.',
            mentionedPlaceId: items.first.place.placeId,
          );
        }
        return;

      case VoiceIntentType.findCloser:
        final items = _activeVisibleItems();
        if (items.isEmpty) {
          await _reply('No nearby places loaded yet to compare distance.');
          return;
        }
        final sorted = List<RecommendationItem>.from(items)
          ..sort(
            (a, b) => (a.place.distanceMeters ?? double.infinity).compareTo(
              b.place.distanceMeters ?? double.infinity,
            ),
          );
        final closest = sorted.first;
        if (destState.isActive) {
          destNotifier.selectPlace(closest.place.placeId);
        } else {
          exploreNotifier.selectPlace(closest.place.placeId);
        }
        await _reply(
          'Closest option is ${closest.place.name}, ${closest.place.formattedDistance}.',
          mentionedPlaceId: closest.place.placeId,
        );
        return;

      case VoiceIntentType.resetFilter:
        if (destState.isActive) {
          await destNotifier.clearFocus();
          await _reply('Returned to all recommendations along your route.');
        } else {
          await exploreNotifier.clearFocus();
          await _reply('Returned to all nearby Explore recommendations.');
        }
        return;

      case VoiceIntentType.whyPlace:
        final items = _activeVisibleItems();
        final target = _resolveTargetItem(parsed, items);
        if (target == null) {
          if (items.isEmpty) {
            await _reply('No recommendations are shown right now.');
          } else {
            final first = items[0].place.name;
            final second = items.length > 1 ? items[1].place.name : null;
            final prompt = second != null
                ? 'Which place did you mean? First is $first, second is $second.'
                : 'Which place did you mean?';
            await _reply(
              prompt,
              pendingAction: PendingClarificationAction.whyPlace,
              clearPending: false,
            );
          }
          return;
        }
        final reasonText = target.reasons.isNotEmpty
            ? target.reasons.join('. ')
            : 'It matches your current preferences.';
        await _reply(
          '${target.place.name}: $reasonText. ${target.place.ratingLabel}.',
          mentionedPlaceId: target.place.placeId,
        );
        return;

      case VoiceIntentType.addStopOrNavigate:
        final loc = _ref.read(locationProvider).location;
        if (loc == null) {
          await _reply('Location is unavailable right now.');
          return;
        }
        final items = _activeVisibleItems();
        final target = _resolveTargetItem(parsed, items);
        if (target == null) {
          if (items.isEmpty) {
            await _reply('There are no recommendations available to select.');
          } else {
            final first = items[0].place.name;
            final second = items.length > 1 ? items[1].place.name : null;
            final prompt = second != null
                ? 'Which place would you like? First is $first, second is $second.'
                : 'Which place did you mean?';
            await _reply(
              prompt,
              pendingAction: PendingClarificationAction.addStopOrNavigate,
              clearPending: false,
            );
          }
          return;
        }

        final hadActiveJourney = journeyState.isActive;
        final origName = journeyState.journey?.originalDestination.name;
        await journeyNotifier.addIntermediateStop(
          place: target.place,
          currentLocation: loc,
        );
        if (hadActiveJourney && origName != null) {
          await _reply(
            'Added ${target.place.name} as a stop. Your destination $origName is unchanged.',
            mentionedPlaceId: target.place.placeId,
          );
        } else {
          await _reply(
            'Starting advisory guidance to ${target.place.name}.',
            mentionedPlaceId: target.place.placeId,
          );
        }
        return;

      case VoiceIntentType.skipStop:
        final loc = _ref.read(locationProvider).location;
        final activeStop = journeyState.journey?.remainingStops.firstOrNull;
        if (loc == null || activeStop == null) {
          await _reply('There is no active intermediate stop to skip.');
          return;
        }
        await journeyNotifier.skipStop(activeStop.stopId, loc);
        final nextName =
            _ref.read(journeyProvider).journey?.activeTarget?.name ??
            journeyState.journey!.originalDestination.name;
        await _reply('Skipped ${activeStop.name}. Continuing to $nextName.');
        return;

      case VoiceIntentType.completeStop:
        final loc = _ref.read(locationProvider).location;
        final activeStop = journeyState.journey?.remainingStops.firstOrNull;
        if (loc == null || activeStop == null) {
          await _reply('There is no active intermediate stop to complete.');
          return;
        }
        await journeyNotifier.completeStop(activeStop.stopId, loc);
        final nextName =
            _ref.read(journeyProvider).journey?.activeTarget?.name ??
            journeyState.journey!.originalDestination.name;
        await _reply(
          'Marked ${activeStop.name} done. Continuing to $nextName.',
        );
        return;

      case VoiceIntentType.openInMaps:
        if (!journeyState.isActive) {
          await _reply('Start a route or choose a stop first to open in Maps.');
          return;
        }
        final ok = await journeyNotifier.openActiveLegInGoogleMaps();
        await _reply(
          ok
              ? 'Opening the current leg in Google Maps. RouteWise will keep your trip.'
              : 'Could not open Google Maps on this device.',
        );
        return;

      case VoiceIntentType.unknown:
        await _reply(
          'I did not catch that clearly. Try saying "find cafes", "something closer", "why the first one", or "add the first one as a stop".',
        );
        return;
    }
  }
}

final voiceProvider = StateNotifierProvider<VoiceNotifier, VoiceState>((ref) {
  return VoiceNotifier(ref, ref.watch(voiceEngineServiceProvider));
});
